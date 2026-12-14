import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import SwiftUI
import UIKit
import WebKit

// MARK: - Custom WKURLSchemeHandler (breeze-verify://appassets/...)

/// Isolated custom scheme handler serving **only** the 3 allowlisted verification bundle assets
/// (`index.html`, `verifycode.js`, `verifycode_bg_ios.wasm`) under `breeze-verify://appassets/...`
/// with strict security headers and zero `file://` access.
private final class BreezeVerificationSchemeHandler: NSObject, WKURLSchemeHandler {
    private struct AllowedAsset {
        let resourceName: String
        let fileExtension: String
        let mimeType: String
    }

    private static let allowedAssetsByPath: [String: AllowedAsset] = [
        "/index.html": AllowedAsset(
            resourceName: "index",
            fileExtension: "html",
            mimeType: "text/html; charset=utf-8"
        ),
        "/verification/index.html": AllowedAsset(
            resourceName: "index",
            fileExtension: "html",
            mimeType: "text/html; charset=utf-8"
        ),
        "/verifycode.js": AllowedAsset(
            resourceName: "verifycode",
            fileExtension: "js",
            mimeType: "application/javascript; charset=utf-8"
        ),
        "/verification/verifycode.js": AllowedAsset(
            resourceName: "verifycode",
            fileExtension: "js",
            mimeType: "application/javascript; charset=utf-8"
        ),
        "/verifycode_bg_ios.wasm": AllowedAsset(
            resourceName: "verifycode_bg_ios",
            fileExtension: "wasm",
            mimeType: "application/wasm"
        ),
        "/verification/verifycode_bg_ios.wasm": AllowedAsset(
            resourceName: "verifycode_bg_ios",
            fileExtension: "wasm",
            mimeType: "application/wasm"
        )
    ]

    private let bundle: Bundle

    init(bundle: Bundle = .main) {
        self.bundle = bundle
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            respondForbidden(task: urlSchemeTask, url: URL(string: "breeze-verify://appassets/blocked")!)
            return
        }

        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        let normalizedPath = url.path

        guard scheme == KugouProtocolConstants.verificationURLScheme,
              host == KugouProtocolConstants.verificationAssetHost,
              !normalizedPath.contains(".."),
              let asset = Self.allowedAssetsByPath[normalizedPath] else {
            respondForbidden(task: urlSchemeTask, url: url)
            return
        }

        guard let assetURL = resolveBundleAssetURL(asset),
              let data = try? Data(contentsOf: assetURL) else {
            respondNotFound(task: urlSchemeTask, url: url)
            return
        }

        let headers: [String: String] = [
            "Content-Type": asset.mimeType,
            "Content-Length": String(data.count),
            "X-Content-Type-Options": "nosniff",
            "Cache-Control": "no-store, no-cache, must-revalidate",
            "Referrer-Policy": "strict-origin-when-cross-origin",
            "Cross-Origin-Resource-Policy": "same-origin"
        ]

        guard let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) else {
            respondForbidden(task: urlSchemeTask, url: url)
            return
        }

        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        // Synchronous in-memory asset responses finish immediately; nothing pending to cancel.
    }

    private func resolveBundleAssetURL(_ asset: AllowedAsset) -> URL? {
        if let direct = bundle.url(
            forResource: asset.resourceName,
            withExtension: asset.fileExtension,
            subdirectory: "verification"
        ) {
            return direct
        }
        if let resourceRoot = bundle.resourceURL {
            let candidate = resourceRoot
                .appendingPathComponent("verification", isDirectory: true)
                .appendingPathComponent("\(asset.resourceName).\(asset.fileExtension)")
                .standardizedFileURL
            let expectedPrefix = resourceRoot
                .appendingPathComponent("verification", isDirectory: true)
                .standardizedFileURL.path
            if candidate.path.hasPrefix(expectedPrefix),
               FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private func respondForbidden(task: any WKURLSchemeTask, url: URL) {
        let headers = [
            "Content-Type": "text/plain; charset=utf-8",
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff"
        ]
        if let resp = HTTPURLResponse(url: url, statusCode: 403, httpVersion: "HTTP/1.1", headerFields: headers) {
            task.didReceive(resp)
            task.didReceive(Data())
            task.didFinish()
        }
    }

    private func respondNotFound(task: any WKURLSchemeTask, url: URL) {
        let headers = [
            "Content-Type": "text/plain; charset=utf-8",
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff"
        ]
        if let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: headers) {
            task.didReceive(resp)
            task.didReceive(Data())
            task.didFinish()
        }
    }
}

// MARK: - Weak WKScriptMessageHandler Proxy (Prevents WKUserContentController Retain Cycle)

private final class WeakVerificationMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: (any WKScriptMessageHandler)?

    init(delegate: any WKScriptMessageHandler) {
        self.delegate = delegate
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - VerificationWKWebViewRepresentable

private struct VerificationWebViewContainer: UIViewRepresentable {
    let request: VerificationRequest
    let onAnswer: @MainActor (VerificationAnswer) -> Void
    let onError: @MainActor (String) -> Void
    let onLoaded: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            request: request,
            onAnswer: onAnswer,
            onError: onError,
            onLoaded: onLoaded
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.allowsInlineMediaPlayback = false

        let schemeHandler = BreezeVerificationSchemeHandler()
        configuration.setURLSchemeHandler(
            schemeHandler,
            forURLScheme: KugouProtocolConstants.verificationURLScheme
        )

        let userContentController = WKUserContentController()
        let weakProxy = WeakVerificationMessageHandler(delegate: context.coordinator)
        userContentController.add(weakProxy, name: KugouProtocolConstants.verificationBridgeHandlerName)
        configuration.userContentController = userContentController

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false

        context.coordinator.loadInitialVerificationPage(in: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onAnswer = onAnswer
        context.coordinator.onError = onError
        context.coordinator.onLoaded = onLoaded
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.markDisposed()
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
        uiView.configuration.userContentController.removeScriptMessageHandler(
            forName: KugouProtocolConstants.verificationBridgeHandlerName
        )
    }

    // MARK: - Coordinator (Strict Allowlist Navigation + VerificationBridge Parser)

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private static let maxBridgePayloadBytes = 16_384
        private static let trustedCaptchaDomains = ["qcloud.com", "qq.com", "gtimg.com"]

        let request: VerificationRequest
        var onAnswer: @MainActor (VerificationAnswer) -> Void
        var onError: @MainActor (String) -> Void
        var onLoaded: @MainActor () -> Void

        private var hasDeliveredAnswer = false
        private var isDisposed = false

        init(
            request: VerificationRequest,
            onAnswer: @escaping @MainActor (VerificationAnswer) -> Void,
            onError: @escaping @MainActor (String) -> Void,
            onLoaded: @escaping @MainActor () -> Void
        ) {
            self.request = request
            self.onAnswer = onAnswer
            self.onError = onError
            self.onLoaded = onLoaded
            super.init()
        }

        func markDisposed() {
            isDisposed = true
        }

        func loadInitialVerificationPage(in webView: WKWebView) {
            let safeAppId = request.txAppId.trimmingCharacters(in: .whitespacesAndNewlines)
            if request.type == 23 {
                let validDigits = (6 ... 16).contains(safeAppId.count) && safeAppId.allSatisfy({ $0.isASCII && $0.isNumber })
                guard validDigits else {
                    onError("验证码应用标识无效，请取消后重试")
                    return
                }
            }

            var components = URLComponents()
            components.scheme = KugouProtocolConstants.verificationURLScheme
            components.host = KugouProtocolConstants.verificationAssetHost
            components.path = "/index.html"
            components.queryItems = [
                URLQueryItem(name: "type", value: String(request.type)),
                URLQueryItem(name: "appid", value: safeAppId)
            ]

            guard let url = components.url else {
                onError("验证页面地址构造失败，请取消后重试")
                return
            }

            var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            urlRequest.attribution = .developer
            webView.load(urlRequest)
        }

        // MARK: - WKScriptMessageHandler (VerificationBridge)

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !isDisposed, !hasDeliveredAnswer else { return }
            guard message.name == KugouProtocolConstants.verificationBridgeHandlerName else { return }

            // Strictly require message from top-level local breeze-verify://appassets frame
            let frameOriginURL = message.frameInfo.request.url
            let originScheme = frameOriginURL?.scheme?.lowercased() ?? ""
            let originHost = frameOriginURL?.host?.lowercased() ?? ""
            guard message.frameInfo.isMainFrame,
                  originScheme == KugouProtocolConstants.verificationURLScheme,
                  originHost == KugouProtocolConstants.verificationAssetHost else {
                return
            }

            let jsonString: String
            if let str = message.body as? String {
                jsonString = str
            } else if let dict = message.body as? [String: Any],
                      let data = try? JSONSerialization.data(withJSONObject: dict),
                      let str = String(data: data, encoding: .utf8) {
                jsonString = str
            } else {
                onError("验证结果格式异常，请重试")
                return
            }

            guard jsonString.utf8.count <= Self.maxBridgePayloadBytes,
                  let data = jsonString.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                onError("验证结果无效，请重试")
                return
            }

            if obj["error"] != nil {
                onError("验证组件加载或验证失败，请取消后重试")
                return
            }

            let code = (obj["code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let sid = (obj["sid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let edt = (obj["edt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            guard !code.isEmpty, !sid.isEmpty, !edt.isEmpty else {
                onError("验证凭据不完整，请重试")
                return
            }

            hasDeliveredAnswer = true
            onAnswer(VerificationAnswer(code: code, sid: sid, edt: edt))
        }

        // MARK: - WKNavigationDelegate (Strict Domain Allowlist)

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }

            let scheme = url.scheme?.lowercased() ?? ""
            let host = url.host?.lowercased() ?? ""

            // Allowlocal verification assets under breeze-verify://appassets
            if scheme == KugouProtocolConstants.verificationURLScheme {
                let isAllowedAssetHost = host == KugouProtocolConstants.verificationAssetHost
                let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
                if isAllowedAssetHost && (!isMainFrame || url.path == "/index.html" || url.path == "/verification/index.html") {
                    decisionHandler(.allow)
                } else {
                    decisionHandler(.cancel)
                }
                return
            }

            // Allow about:blank only for internal Tencent captcha subframes
            if scheme == "about" && url.absoluteString.lowercased() == "about:blank" {
                let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
                decisionHandler(isMainFrame ? .cancel : .allow)
                return
            }

            // Strictly HTTPS-only for trusted Tencent captcha domains; block all file:// / http:// / private hosts
            guard scheme == "https",
                  !host.isEmpty,
                  !SecurityGuards.isDisallowedNonPublicHost(host) else {
                decisionHandler(.cancel)
                return
            }

            let isTrustedCaptcha = Self.trustedCaptchaDomains.contains { root in
                SecurityGuards.matchesDomainOrSubdomain(host: host, rootDomain: root)
            }
            // Main frame must stay pinned to breeze-verify://appassets/index.html
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            decisionHandler((!isMainFrame && isTrustedCaptcha) ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !isDisposed else { return }
            onLoaded()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard !isDisposed else { return }
            if (error as NSError).code == NSURLErrorCancelled { return }
            onError("验证页面加载失败，请取消后重试")
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard !isDisposed else { return }
            if (error as NSError).code == NSURLErrorCancelled { return }
            onError("安全验证连接失败，请检查网络环境后重试")
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard !isDisposed else { return }
            onError("安全验证渲染进程已重置，请取消后重试")
        }

        // MARK: - WKUIDelegate (Block Popups)

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            nil
        }
    }
}

// MARK: - VerificationWebSheet (With Screen Capture & Background Privacy Blur)

/// Native SwiftUI sheet hosting the hardened Kugou risk-control `WKWebView` with
/// automatic screen-recording (`UIScreen.capturedDidChangeNotification`) and background
/// task-switcher Gaussian blur privacy protection.
public struct VerificationWebSheet: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.scenePhase) private var scenePhase

    public let request: VerificationRequest
    public let onAnswer: @MainActor (VerificationAnswer) -> Void
    public let onCancel: @MainActor () -> Void

    @State private var isLoading: Bool = true
    @State private var errorMessage: String?
    @State private var isScreenCaptured: Bool = Self.resolveCurrentScreenCaptured()

    public init(
        request: VerificationRequest,
        onAnswer: @escaping @MainActor (VerificationAnswer) -> Void,
        onCancel: @escaping @MainActor () -> Void
    ) {
        self.request = request
        self.onAnswer = onAnswer
        self.onCancel = onCancel
    }

    private var shouldObscureForPrivacy: Bool {
        isScreenCaptured || scenePhase != .active
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                palette.sheetSurface
                    .ignoresSafeArea()

                VStack(spacing: 14) {
                    // Header security badge
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(palette.brandPrimary.opacity(0.16))
                                .frame(width: 40, height: 40)
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(palette.brandPrimary)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("酷狗安全验证")
                                .breezeFont(.titleLarge)
                                .foregroundStyle(palette.textPrimary)
                            Text(request.message.isEmpty ? "请完成安全验证以继续操作" : request.message)
                                .breezeFont(.bodySmall)
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    if let errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(palette.coralAccent)
                            Text(errorMessage)
                                .breezeFont(.bodySmall)
                                .foregroundStyle(palette.coralAccent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(palette.coralAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 16)
                    }

                    // Hardened WKWebView sandbox
                    ZStack {
                        VerificationWebViewContainer(
                            request: request,
                            onAnswer: { answer in
                                BreezeHaptics.success()
                                onAnswer(answer)
                            },
                            onError: { msg in
                                isLoading = false
                                errorMessage = msg
                                BreezeHaptics.error()
                            },
                            onLoaded: {
                                isLoading = false
                            }
                        )
                        .id(request.id)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(palette.outlineVariant, lineWidth: 0.75)
                        )

                        if isLoading && errorMessage == nil {
                            ProgressView("正在加载安全验证组件…")
                                .padding(18)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 360, maxHeight: 480)
                    .padding(.horizontal, 16)

                    Text("安全沙盒仅加载本地验证组件与官方验证码域名，验证完成后自动清空临时会话缓存。")
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.textTertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 12)
                }
                .blur(radius: shouldObscureForPrivacy ? 24 : 0)
                .animation(.easeInOut(duration: 0.2), value: shouldObscureForPrivacy)

                // Screen-recording / background switcher privacy shield
                if shouldObscureForPrivacy {
                    VStack(spacing: 14) {
                        Image(systemName: isScreenCaptured ? "video.slash.fill" : "lock.shield.fill")
                            .font(.system(size: 40, weight: .bold))
                            .foregroundStyle(palette.brandPrimary)
                        Text(isScreenCaptured ? "检测到录屏或投屏" : "安全验证已隐私保护")
                            .breezeFont(.titleLarge)
                            .foregroundStyle(palette.textPrimary)
                        Text("为保护您的账号验证码与安全凭据，停止录屏或返回微风音乐后将自动恢复画面。")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.ultraThinMaterial)
                    .ignoresSafeArea()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消验证") {
                        onCancel()
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
                isScreenCaptured = Self.resolveCurrentScreenCaptured()
            }
        }
        .interactiveDismissDisabled(false)
    }

    private static func resolveCurrentScreenCaptured() -> Bool {
        let activeScreens = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .map(\.screen)
        if !activeScreens.isEmpty {
            return activeScreens.contains { $0.isCaptured }
        }
        return false
    }
}

// MARK: - SwiftUI Coordinator Host Modifier

private struct BreezeVerificationHostModifier: ViewModifier {
    let coordinator: VerificationCoordinator
    let isEnabled: Bool
    @State private var activeRequest: VerificationRequest?
    @State private var presentedRequestId: String?
    @State private var didActuallyPresentSheet: Bool = false

    func body(content: Content) -> some View {
        content
            .task(id: ObjectIdentifier(coordinator)) {
                let stream = await coordinator.observeRequests()
                for await request in stream {
                    if Task.isCancelled { break }
                    if let request {
                        guard isEnabled else { continue }
                        didActuallyPresentSheet = false
                        activeRequest = request
                        presentedRequestId = request.id
                    } else {
                        presentedRequestId = nil
                        didActuallyPresentSheet = false
                        activeRequest = nil
                    }
                }
            }
            .onChange(of: isEnabled) { _, nowEnabled in
                if !nowEnabled && !didActuallyPresentSheet {
                    presentedRequestId = nil
                    activeRequest = nil
                }
            }
            .sheet(item: $activeRequest, onDismiss: {
                let wasVisible = didActuallyPresentSheet
                didActuallyPresentSheet = false
                if let pendingId = presentedRequestId {
                    presentedRequestId = nil
                    if wasVisible {
                        Task { await coordinator.cancel(requestId: pendingId) }
                    }
                }
            }) { req in
                VerificationWebSheet(
                    request: req,
                    onAnswer: { answer in
                        presentedRequestId = nil
                        didActuallyPresentSheet = false
                        activeRequest = nil
                        Task { await coordinator.submit(requestId: req.id, answer: answer) }
                    },
                    onCancel: {
                        presentedRequestId = nil
                        didActuallyPresentSheet = false
                        activeRequest = nil
                        Task { await coordinator.cancel(requestId: req.id) }
                    }
                )
                .onAppear {
                    didActuallyPresentSheet = true
                }
            }
    }
}

public extension View {
    /// Attaches a `VerificationCoordinator` observer that automatically presents
    /// `VerificationWebSheet` whenever Kugou risk-control verification is triggered.
    func breezeVerificationHost(
        coordinator: VerificationCoordinator,
        isEnabled: Bool = true
    ) -> some View {
        modifier(BreezeVerificationHostModifier(coordinator: coordinator, isEnabled: isEnabled))
    }
}
