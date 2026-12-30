import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import Observation
import Photos
import SwiftUI
import UIKit

// MARK: - Privacy Blur Shield (Screen Recording & App Switcher Protection)

/// Applies a live Gaussian blur & privacy shield over sensitive login/QR credentials
/// whenever screen recording/mirroring is active (`UIScreen.capturedDidChangeNotification`)
/// or the app leaves the foreground (`scenePhase != .active`).
/// Never touches deprecated global screen singleton; inspects active `UIWindowScene` screens instead.
private struct BreezeLoginPrivacyShieldModifier: ViewModifier {
    let title: String
    let detail: String

    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @State private var isScreenCaptured: Bool = Self.resolveCurrentScreenCaptured()

    private var shouldObscure: Bool {
        isScreenCaptured || scenePhase != .active
    }

    func body(content: Content) -> some View {
        ZStack {
            content
                .blur(radius: shouldObscure ? 26 : 0)
                .allowsHitTesting(!shouldObscure)
                .animation(.easeInOut(duration: 0.2), value: shouldObscure)

            if shouldObscure {
                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(palette.brandPrimary.opacity(0.16))
                            .frame(width: 72, height: 72)
                        Image(systemName: isScreenCaptured ? "video.slash.fill" : "lock.shield.fill")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(palette.brandPrimary)
                    }

                    Text(isScreenCaptured ? "检测到录屏或投屏" : title)
                        .breezeFont(.titleLarge)
                        .foregroundStyle(palette.textPrimary)

                    Text(detail)
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.ultraThinMaterial)
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
        .onAppear {
            isScreenCaptured = Self.resolveCurrentScreenCaptured()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            isScreenCaptured = Self.resolveCurrentScreenCaptured()
        }
    }

    private static func resolveCurrentScreenCaptured() -> Bool {
        let screens = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .map(\.screen)
        return screens.contains { $0.isCaptured }
    }
}

public extension View {
    /// Protects sensitive authentication screens against screen capture and multitasking snapshots.
    func breezeLoginPrivacyShield(
        title: String = "登录画面已隐私保护",
        detail: String = "为保护您的手机号、短信验证码与扫码登录凭据，停止录屏或返回微风音乐后将自动恢复显示。"
    ) -> some View {
        modifier(BreezeLoginPrivacyShieldModifier(title: title, detail: detail))
    }
}

// MARK: - QR Image Codec & .addOnly Photo Saver

private enum AccountQrCodeImageCodec {
    private static let maxQrPayloadBytes = 2 * 1024 * 1024

    /// Decodes a `data:image/...;base64,...` payload, raw base64 PNG/JPEG, or downloads a trusted HTTPS QR URL.
    static func resolveQrImage(from rawUrl: String) async -> UIImage? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            guard SecurityGuards.isSafeExternalMediaUrl(trimmed),
                  let url = URL(string: trimmed) else {
                return nil
            }
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 15
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200 ... 299).contains(http.statusCode) else {
                return nil
            }
            guard SecurityGuards.isSafeImagePayload(
                data,
                maxBytes: maxQrPayloadBytes,
                maxDimensionPx: 2048
            ) else {
                return nil
            }
            return UIImage(data: data)
        }

        guard trimmed.count <= maxQrPayloadBytes * 2 else { return nil }
        let base64Part: String
        if let commaIndex = trimmed.firstIndex(of: ",") {
            base64Part = String(trimmed[trimmed.index(after: commaIndex)...])
        } else {
            base64Part = trimmed
        }
        guard let data = Data(base64Encoded: base64Part, options: .ignoreUnknownCharacters),
              SecurityGuards.isSafeImagePayload(
                data,
                maxBytes: maxQrPayloadBytes,
                maxDimensionPx: 2048
              ) else {
            return nil
        }
        return UIImage(data: data)
    }
}

private enum AccountQrPhotoSaver {
    enum SaveError: LocalizedError {
        case permissionDisabledInApp
        case permissionDenied
        case encodeFailed
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .permissionDisabledInApp:
                return "已在「权限与隐私中心」关闭相册写入权限，请先开启后再保存二维码。"
            case .permissionDenied:
                return "未获得系统相册「仅添加照片」权限，请在系统设置中允许后重试。"
            case .encodeFailed:
                return "二维码图像编码失败，请刷新后重试。"
            case .writeFailed(let reason):
                return "保存失败：\(reason)"
            }
        }
    }

    /// Saves a QR `UIImage` using strictly `.addOnly` Photos permission (zero full-library read permission).
    @MainActor
    static func saveQrImage(
        _ image: UIImage,
        isPhotoLibraryAddEnabled: Bool
    ) async throws {
        guard isPhotoLibraryAddEnabled else {
            throw SaveError.permissionDisabledInApp
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SaveError.permissionDenied
        }
        guard let pngData = image.pngData(), !pngData.isEmpty else {
            throw SaveError.encodeFailed
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                let creationRequest = PHAssetCreationRequest.forAsset()
                creationRequest.addResource(with: .photo, data: pngData, options: nil)
            }) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(
                        throwing: SaveError.writeFailed(error?.localizedDescription ?? "未知相册写入错误")
                    )
                }
            }
        }
    }
}

// MARK: - Login Tab & ViewModel

public enum LoginTab: Int, CaseIterable, Identifiable, Sendable {
    case sms = 0
    case kugouQr = 1
    case qqQr = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .sms: return "手机验证码"
        case .kugouQr: return "酷狗扫码"
        case .qqQr: return "QQ 扫码"
        }
    }

    public var symbolName: String {
        switch self {
        case .sms: return "iphone.gen3"
        case .kugouQr: return "qrcode.viewfinder"
        case .qqQr: return "person.crop.rectangle.stack"
        }
    }
}

@Observable
@MainActor
public final class LoginViewModel {
    public let kugouClient: KugouClient
    @ObservationIgnored public let isPhotoLibraryAddEnabled: () -> Bool
    @ObservationIgnored public var onLoginSucceeded: ((KugouSession, AccountProfile) -> Void)?

    public var selectedTab: LoginTab = .kugouQr
    public var isBusy: Bool = false
    public var statusMessage: String?
    public var errorMessage: String?
    public var completed: Bool = false

    // SMS tab state
    public var mobile: String = ""
    public var smsCode: String = ""
    public var resendSeconds: Int = 0
    public var candidates: [LoginCandidate] = []
    public var isShowingCandidateSheet: Bool = false

    // Kugou QR tab state
    public var kugouQr: KugouQrCode?
    public var kugouQrImage: UIImage?
    public var kugouQrStatusText: String = "点击生成酷狗登录二维码"
    public var kugouQrScannedNickname: String?
    public var kugouQrScannedAvatarUrl: String?
    public var kugouQrExpired: Bool = false
    public var isLoadingKugouQr: Bool = false

    // QQ QR OAuth tab state
    public var qqQrSession: QqQrSession?
    public var qqQrImage: UIImage?
    public var qqQrStatusText: String = "点击生成 QQ 授权二维码"
    public var qqQrExpired: Bool = false
    public var isLoadingQqQr: Bool = false

    // QR save feedback
    public var isSavingQr: Bool = false
    public var qrSaveFeedback: String?

    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var kugouPollTask: Task<Void, Never>?
    @ObservationIgnored private var qqPollTask: Task<Void, Never>?

    public init(
        kugouClient: KugouClient,
        initialTab: LoginTab = .kugouQr,
        isPhotoLibraryAddEnabled: @escaping () -> Bool = { true },
        onLoginSucceeded: ((KugouSession, AccountProfile) -> Void)? = nil
    ) {
        self.kugouClient = kugouClient
        self.selectedTab = initialTab
        self.isPhotoLibraryAddEnabled = isPhotoLibraryAddEnabled
        self.onLoginSucceeded = onLoginSucceeded
    }

    public func stopAllBackgroundTasks() {
        countdownTask?.cancel()
        countdownTask = nil
        kugouPollTask?.cancel()
        kugouPollTask = nil
        qqPollTask?.cancel()
        qqPollTask = nil
    }

    public func selectTab(_ tab: LoginTab) {
        guard !isBusy else { return }
        selectedTab = tab
        errorMessage = nil
        qrSaveFeedback = nil

        switch tab {
        case .sms:
            kugouPollTask?.cancel()
            kugouPollTask = nil
            qqPollTask?.cancel()
            qqPollTask = nil
        case .kugouQr:
            qqPollTask?.cancel()
            qqPollTask = nil
            if kugouQr == nil || kugouQrExpired {
                Task { await createKugouQr() }
            } else if let key = kugouQr?.key {
                startPollingKugouQr(key: key)
            }
        case .qqQr:
            kugouPollTask?.cancel()
            kugouPollTask = nil
            if qqQrSession == nil || qqQrExpired {
                Task { await createQqQr() }
            } else if let session = qqQrSession {
                startPollingQqQr(initialSession: session)
            }
        }
    }

    public func handleOnAppear() {
        switch selectedTab {
        case .kugouQr where kugouQr == nil:
            Task { await createKugouQr() }
        case .qqQr where qqQrSession == nil:
            Task { await createQqQr() }
        default:
            break
        }
    }

    // MARK: - Tab 1: SMS OTP Login

    public var normalizedMobile: String {
        String(mobile.filter(\.isNumber).prefix(11))
    }

    public var normalizedSmsCode: String {
        String(smsCode.filter(\.isNumber).prefix(8))
    }

    public var canSendSms: Bool {
        !isBusy && resendSeconds == 0 && normalizedMobile.count == 11
    }

    public var canSubmitSmsLogin: Bool {
        !isBusy && normalizedMobile.count == 11 && normalizedSmsCode.count >= 4
    }

    public func sendSmsCode() async {
        let phone = normalizedMobile
        guard phone.count == 11 else {
            errorMessage = "请输入 11 位中国大陆手机号"
            return
        }
        isBusy = true
        errorMessage = nil
        statusMessage = "正在发送短信验证码…"
        defer { isBusy = false }

        do {
            try await kugouClient.auth.sendSmsCode(mobile: phone)
            statusMessage = "验证码已发送至 \(Self.maskedPhone(phone))，请注意查收"
            BreezeHaptics.success()
            startResendCountdown()
        } catch {
            statusMessage = nil
            errorMessage = error.localizedDescription
            BreezeHaptics.error()
        }
    }

    public func submitSmsLogin(selectedUserId: String? = nil) async {
        let phone = normalizedMobile
        let code = normalizedSmsCode
        guard phone.count == 11, code.count >= 4 else {
            errorMessage = "请完整填写手机号与短信验证码"
            return
        }
        isBusy = true
        errorMessage = nil
        statusMessage = selectedUserId == nil ? "正在校验验证码…" : "正在登录所选酷狗账号…"
        defer { isBusy = false }

        do {
            let result = try await kugouClient.auth.loginByMobile(
                mobile: phone,
                code: code,
                selectedUserId: selectedUserId
            )
            switch result {
            case .chooseAccount(let accountList):
                candidates = accountList
                isShowingCandidateSheet = true
                statusMessage = "该手机号绑定了 \(accountList.count) 个酷狗账号，请选择要登录的账号"
                BreezeHaptics.selection()
            case .success(let session, let profile):
                candidates = []
                isShowingCandidateSheet = false
                finishLogin(session: session, profile: profile)
            }
        } catch {
            statusMessage = nil
            errorMessage = error.localizedDescription
            BreezeHaptics.error()
        }
    }

    private func startResendCountdown() {
        countdownTask?.cancel()
        resendSeconds = 60
        countdownTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.resendSeconds > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { break }
                if self.resendSeconds > 0 {
                    self.resendSeconds -= 1
                }
            }
        }
    }

    // MARK: - Tab 2: Official Kugou QR Login

    public func createKugouQr() async {
        kugouPollTask?.cancel()
        kugouPollTask = nil
        isLoadingKugouQr = true
        kugouQrExpired = false
        kugouQrScannedNickname = nil
        kugouQrScannedAvatarUrl = nil
        qrSaveFeedback = nil
        errorMessage = nil
        kugouQrStatusText = "正在生成酷狗登录二维码…"
        defer { isLoadingKugouQr = false }

        do {
            let qr = try await kugouClient.auth.createKugouQrCode()
            kugouQr = qr
            kugouQrImage = await AccountQrCodeImageCodec.resolveQrImage(from: qr.imageUrl)
            if kugouQrImage == nil {
                kugouQrStatusText = "二维码图片解析失败，请点击重新生成"
                return
            }
            kugouQrStatusText = "请使用酷狗音乐 App 扫一扫二维码"
            startPollingKugouQr(key: qr.key)
        } catch {
            kugouQrStatusText = "获取二维码失败"
            errorMessage = error.localizedDescription
        }
    }

    private func startPollingKugouQr(key: String) {
        kugouPollTask?.cancel()
        kugouPollTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.selectedTab == .kugouQr, !self.completed {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, self.selectedTab == .kugouQr else { break }

                if let qr = self.kugouQr,
                   Int64(Date().timeIntervalSince1970 * 1000) >= qr.expiresAtMs {
                    self.kugouQrExpired = true
                    self.kugouQrStatusText = "二维码已过期，请点击重新生成"
                    break
                }

                do {
                    let poll = try await self.kugouClient.auth.pollKugouQrCode(key: key)
                    guard !Task.isCancelled else { break }
                    switch poll {
                    case .waiting:
                        self.kugouQrExpired = false
                        self.kugouQrStatusText = "等待酷狗 App 扫码确认…"
                    case .scanned(let nickname, let avatarUrl):
                        self.kugouQrScannedNickname = nickname.isEmpty ? "酷狗用户" : nickname
                        self.kugouQrScannedAvatarUrl = avatarUrl
                        self.kugouQrStatusText = "已扫码，请在酷狗 App 中点击确认登录"
                        BreezeHaptics.selection()
                    case .expired:
                        self.kugouQrExpired = true
                        self.kugouQrStatusText = "二维码已过期，请点击重新生成"
                        return
                    case .authorized(let session, let profile):
                        self.finishLogin(session: session, profile: profile)
                        return
                    }
                } catch {
                    if Task.isCancelled { break }
                    self.kugouQrStatusText = "等待扫码状态同步中（\(error.localizedDescription)）"
                }
            }
        }
    }

    // MARK: - Tab 3: Isolated QQ OAuth QR Login

    public func createQqQr() async {
        qqPollTask?.cancel()
        qqPollTask = nil
        isLoadingQqQr = true
        qqQrExpired = false
        qrSaveFeedback = nil
        errorMessage = nil
        qqQrStatusText = "正在建立独立 QQ 授权会话…"
        defer { isLoadingQqQr = false }

        do {
            let session = try await kugouClient.auth.createQqQrSession()
            qqQrSession = session
            qqQrImage = await AccountQrCodeImageCodec.resolveQrImage(from: session.imageUrl)
            if qqQrImage == nil {
                qqQrStatusText = "QQ 二维码图片解析失败，请重新生成"
                return
            }
            qqQrStatusText = "请使用手机 QQ 扫一扫二维码"
            startPollingQqQr(initialSession: session)
        } catch {
            qqQrStatusText = "获取 QQ 二维码失败"
            errorMessage = error.localizedDescription
        }
    }

    private func startPollingQqQr(initialSession: QqQrSession) {
        qqPollTask?.cancel()
        qqPollTask = Task { @MainActor [weak self] in
            var activeSession = initialSession
            while let self, !Task.isCancelled, self.selectedTab == .qqQr, !self.completed {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, self.selectedTab == .qqQr else { break }

                if Int64(Date().timeIntervalSince1970 * 1000) >= activeSession.expiresAtMs {
                    self.qqQrExpired = true
                    self.qqQrStatusText = "QQ 二维码已过期，请点击重新生成"
                    break
                }

                do {
                    let result = try await self.kugouClient.auth.pollQqQrSession(activeSession)
                    guard !Task.isCancelled else { break }
                    switch result {
                    case .waiting(let updatedCookies):
                        activeSession.cookies = updatedCookies
                        self.qqQrSession = activeSession
                        self.qqQrStatusText = "等待手机 QQ 扫码…"
                    case .scanned(let updatedCookies, let message):
                        activeSession.cookies = updatedCookies
                        self.qqQrSession = activeSession
                        self.qqQrStatusText = message.isEmpty ? "已扫码，请在手机 QQ 中点击确认授权" : message
                        BreezeHaptics.selection()
                    case .expired(let message):
                        self.qqQrExpired = true
                        self.qqQrStatusText = message.isEmpty ? "QQ 二维码已过期，请重新生成" : message
                        return
                    case .refused(let message):
                        self.qqQrExpired = true
                        self.qqQrStatusText = message.isEmpty ? "已取消 QQ 授权，请重新生成二维码" : message
                        return
                    case .failed(_, let message):
                        self.qqQrStatusText = message.isEmpty ? "QQ 扫码异常，请重试" : message
                        self.errorMessage = message
                        return
                    case .authorized(let credential):
                        self.isBusy = true
                        self.qqQrStatusText = "QQ 授权成功，正在安全换取酷狗概念版会话…"
                        defer { self.isBusy = false }
                        let (session, profile) = try await self.kugouClient.auth.loginByQqOAuth(credential: credential)
                        self.finishLogin(session: session, profile: profile)
                        return
                    }
                } catch {
                    if Task.isCancelled { break }
                    self.qqQrStatusText = "QQ 授权状态同步失败：\(error.localizedDescription)"
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Save Active QR to Photos (.addOnly)

    public func saveActiveQrToPhotos() async {
        let image: UIImage?
        switch selectedTab {
        case .kugouQr: image = kugouQrImage
        case .qqQr: image = qqQrImage
        case .sms: image = nil
        }
        guard let image else {
            qrSaveFeedback = "当前暂无可保存的二维码图像"
            return
        }
        isSavingQr = true
        qrSaveFeedback = nil
        defer { isSavingQr = false }

        do {
            try await AccountQrPhotoSaver.saveQrImage(
                image,
                isPhotoLibraryAddEnabled: isPhotoLibraryAddEnabled()
            )
            qrSaveFeedback = "二维码已保存至系统相册，可在对应 App 扫一扫中从相册识别"
            BreezeHaptics.success()
        } catch {
            qrSaveFeedback = error.localizedDescription
            BreezeHaptics.error()
        }
    }

    private func finishLogin(session: KugouSession, profile: AccountProfile) {
        stopAllBackgroundTasks()
        completed = true
        errorMessage = nil
        statusMessage = "欢迎回来，\(profile.nickname)"
        BreezeHaptics.success()
        onLoginSucceeded?(session, profile)
    }

    private static func maskedPhone(_ phone: String) -> String {
        guard phone.count >= 7 else { return phone }
        return "\(phone.prefix(3))****\(phone.suffix(4))"
    }
}

// MARK: - LoginSheetView

public struct LoginSheetView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.dismiss) private var dismiss

    @State private var viewModel: LoginViewModel
    private let onDismiss: (() -> Void)?

    public init(
        kugouClient: KugouClient,
        initialTab: LoginTab = .kugouQr,
        isPhotoLibraryAddEnabled: @escaping () -> Bool = { true },
        onLoginSucceeded: ((KugouSession, AccountProfile) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        _viewModel = State(
            initialValue: LoginViewModel(
                kugouClient: kugouClient,
                initialTab: initialTab,
                isPhotoLibraryAddEnabled: isPhotoLibraryAddEnabled,
                onLoginSucceeded: onLoginSucceeded
            )
        )
        self.onDismiss = onDismiss
    }

    public init(
        viewModel: LoginViewModel,
        onDismiss: (() -> Void)? = nil
    ) {
        _viewModel = State(initialValue: viewModel)
        self.onDismiss = onDismiss
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                BreezeStageBackground { EmptyView() }

                ScrollView {
                    VStack(spacing: 18) {
                        headerBanner
                        tabPicker
                        tabContent
                            .animation(BreezeMotion.categoryContent, value: viewModel.selectedTab)

                        if viewModel.isBusy {
                            ProgressView()
                                .tint(palette.brandPrimary)
                                .padding(.top, 4)
                        }

                        if let status = viewModel.statusMessage, !status.isEmpty {
                            feedbackBanner(text: status, isError: false)
                        }

                        if let error = viewModel.errorMessage, !error.isEmpty {
                            feedbackBanner(text: error, isError: true)
                        }
                    }
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(breezeText("登录酷狗账号", "Sign In to Kugou", isEnglish: isEnglish))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(breezeText("关闭", "Close", isEnglish: isEnglish)) {
                        closeSheet()
                    }
                }
            }
        }
        .breezeVerificationHost(coordinator: viewModel.kugouClient.verificationCoordinator)
        .breezeLoginPrivacyShield()
        .sheet(isPresented: $viewModel.isShowingCandidateSheet) {
            MultiAccountCandidateSheet(
                candidates: viewModel.candidates,
                isBusy: viewModel.isBusy,
                onSelect: { candidate in
                    Task { await viewModel.submitSmsLogin(selectedUserId: candidate.userId) }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onAppear {
            viewModel.handleOnAppear()
        }
        .onDisappear {
            viewModel.stopAllBackgroundTasks()
        }
        .onChange(of: viewModel.completed) { _, isCompleted in
            if isCompleted {
                closeSheet()
            }
        }
    }

    private func closeSheet() {
        viewModel.stopAllBackgroundTasks()
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    private var headerBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [palette.brandPrimary, palette.cyanAccent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 44, height: 44)
                Image(systemName: "music.note.house.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("微风音乐 · 酷狗概念版直连")
                    .breezeFont(.titleMedium)
                    .foregroundStyle(palette.textPrimary)
                Text("登录凭据仅存于 iOS 硬件钥匙串，支持多账号独立隔离")
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer()
        }
    }

    private var tabPicker: some View {
        let tabs: [BreezeSlidingCategoryTabItem<LoginTab>] = LoginTab.allCases.map { tab in
            BreezeSlidingCategoryTabItem(key: tab, label: tab.title, accentColor: palette.brandPrimary)
        }
        return BreezeSlidingCategoryTabs(
            tabs: tabs,
            selectedKey: viewModel.selectedTab,
            onSelectTab: { tab in
                if !viewModel.isBusy {
                    viewModel.selectTab(tab)
                }
            }
        )
        .disabled(viewModel.isBusy)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch viewModel.selectedTab {
        case .sms:
            smsLoginSection
        case .kugouQr:
            kugouQrLoginSection
        case .qqQr:
            qqQrLoginSection
        }
    }

    // MARK: - SMS Section

    private var smsLoginSection: some View {
        VStack(spacing: 14) {
            LoginCoexistenceHintCard(
                badge: "多端共存提示",
                title: "手机号直登可能影响同机官方 App 在线状态",
                detail: "手机号验证码属于移动端同端通道，受酷狗官方策略影响可能顶掉同设备官方 App。如需与官方 App 同时在线，建议优先使用「酷狗扫码」。",
                isRecommended: false,
                actionTitle: "改用酷狗扫码登录",
                actionEnabled: !viewModel.isBusy,
                onAction: { viewModel.selectTab(.kugouQr) }
            )

            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("中国大陆手机号")
                        .breezeFont(.labelMedium)
                        .foregroundStyle(palette.textSecondary)
                    HStack(spacing: 8) {
                        Text("+86")
                            .breezeFont(.titleSmall, monospacedDigits: true)
                            .foregroundStyle(palette.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 10)
                            .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        TextField("请输入 11 位手机号", text: $viewModel.mobile)
                            .keyboardType(.numberPad)
                            .textContentType(.telephoneNumber)
                            .disabled(viewModel.isBusy)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("短信验证码")
                        .breezeFont(.labelMedium)
                        .foregroundStyle(palette.textSecondary)
                    HStack(spacing: 10) {
                        TextField("输入短信验证码", text: $viewModel.smsCode)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .disabled(viewModel.isBusy)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        Button {
                            Task { await viewModel.sendSmsCode() }
                        } label: {
                            Text(viewModel.resendSeconds > 0 ? "\(viewModel.resendSeconds)s 后重发" : "发送验证码")
                                .breezeFont(.labelLarge, monospacedDigits: true)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                        }
                        .buttonStyle(.bordered)
                        .tint(palette.brandPrimary)
                        .disabled(!viewModel.canSendSms)
                    }
                }

                Button {
                    Task { await viewModel.submitSmsLogin() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.right.circle.fill")
                        Text("验证并登录")
                            .breezeFont(.titleSmall)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.brandPrimary)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .disabled(!viewModel.canSubmitSmsLogin)

                Text("请使用已注册的酷狗账号登录；如触发风控安全验证，将自动在隔离沙箱内弹出校验。")
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: BreezeCornerRadius.medium, style: .continuous))

            if !viewModel.candidates.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("该手机号关联多个酷狗账号，点击选择：")
                        .breezeFont(.labelLarge)
                        .foregroundStyle(palette.textPrimary)
                    ForEach(viewModel.candidates) { candidate in
                        Button {
                            Task { await viewModel.submitSmsLogin(selectedUserId: candidate.userId) }
                        } label: {
                            AccountCandidateRow(candidate: candidate)
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isBusy)
                    }
                }
                .padding(14)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: BreezeCornerRadius.medium, style: .continuous))
            }
        }
    }

    // MARK: - Kugou QR Section

    private var kugouQrLoginSection: some View {
        VStack(spacing: 14) {
            LoginCoexistenceHintCard(
                badge: "推荐共存",
                title: "推荐酷狗扫码 · 与官方 App 稳定共存",
                detail: "酷狗扫码使用独立跨端通道，不会强刷为移动端会话顶掉官方酷狗 App，同时完整保留概念版权益与每日自动领 VIP。",
                isRecommended: true
            )

            qrCodeCard(
                image: viewModel.kugouQrImage,
                isLoading: viewModel.isLoadingKugouQr,
                isExpired: viewModel.kugouQrExpired,
                statusText: viewModel.kugouQrStatusText,
                scannedNickname: viewModel.kugouQrScannedNickname,
                scannedAvatarUrl: viewModel.kugouQrScannedAvatarUrl,
                guideText: "支持另一台设备扫码，或点击「保存二维码」后在酷狗音乐 App 扫一扫中从相册识别，确认后返回微风音乐即可自动完成登录。",
                onRefresh: { Task { await viewModel.createKugouQr() } },
                onSave: { Task { await viewModel.saveActiveQrToPhotos() } }
            )
        }
    }

    // MARK: - QQ QR Section

    private var qqQrLoginSection: some View {
        VStack(spacing: 14) {
            LoginCoexistenceHintCard(
                badge: "独立隔离",
                title: "独立无 Cookie 会话 · QQ 扫码授权登录",
                detail: "使用完全隔离的临时会话直连官方 QQ OAuth 网关，并已关闭强制顶号策略；若仍受官方账号策略影响，建议改用「酷狗扫码」。",
                isRecommended: false,
                actionTitle: "改用酷狗扫码",
                actionEnabled: !viewModel.isBusy,
                onAction: { viewModel.selectTab(.kugouQr) }
            )

            qrCodeCard(
                image: viewModel.qqQrImage,
                isLoading: viewModel.isLoadingQqQr,
                isExpired: viewModel.qqQrExpired,
                statusText: viewModel.qqQrStatusText,
                scannedNickname: nil,
                scannedAvatarUrl: nil,
                guideText: "支持手机 QQ 扫一扫；单机使用时可点击「保存二维码」，在手机 QQ 扫一扫中从相册识别，确认授权后返回微风音乐。",
                onRefresh: { Task { await viewModel.createQqQr() } },
                onSave: { Task { await viewModel.saveActiveQrToPhotos() } }
            )
        }
    }

    private func qrCodeCard(
        image: UIImage?,
        isLoading: Bool,
        isExpired: Bool,
        statusText: String,
        scannedNickname: String?,
        scannedAvatarUrl: String?,
        guideText: String,
        onRefresh: @escaping () -> Void,
        onSave: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 224, height: 224)
                    .shadow(color: .black.opacity(0.08), radius: 12, y: 4)

                if isLoading {
                    ProgressView("生成中…")
                        .tint(palette.brandPrimary)
                } else if let image {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 196, height: 196)
                        .opacity(isExpired ? 0.25 : 1)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 42))
                            .foregroundStyle(palette.textTertiary)
                        Text("点击下方按钮重新生成")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                if isExpired && !isLoading {
                    Button(action: onRefresh) {
                        VStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise.circle.fill")
                                .font(.system(size: 32))
                            Text("二维码已过期 · 点此刷新")
                                .breezeFont(.labelLarge)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(palette.brandPrimary.opacity(0.92), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let nick = scannedNickname, !nick.isEmpty {
                HStack(spacing: 10) {
                    if let urlStr = scannedAvatarUrl, let url = URL(string: urlStr), !urlStr.isEmpty {
                        AsyncImage(url: url) { phase in
                            if let img = phase.image {
                                img.resizable().scaledToFill()
                            } else {
                                Circle().fill(palette.brandPrimary.opacity(0.15))
                            }
                        }
                        .frame(width: 30, height: 30)
                        .clipShape(Circle())
                    }
                    Text("已识别账号：\(nick)")
                        .breezeFont(.labelLarge)
                        .foregroundStyle(palette.mintAccent)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(palette.mintAccent.opacity(0.12), in: Capsule())
            }

            Text(statusText)
                .breezeFont(.titleSmall)
                .foregroundStyle(isExpired ? palette.coralAccent : palette.textPrimary)
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                Button(action: onRefresh) {
                    Label("重新生成", systemImage: "arrow.clockwise")
                        .breezeFont(.labelLarge)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(palette.brandPrimary)
                .disabled(isLoading || viewModel.isBusy)

                Button(action: onSave) {
                    if viewModel.isSavingQr {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    } else {
                        Label("保存二维码", systemImage: "square.and.arrow.down")
                            .breezeFont(.labelLarge)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.brandPrimary)
                .disabled(image == nil || isExpired || viewModel.isSavingQr || viewModel.isBusy)
            }

            if let feedback = viewModel.qrSaveFeedback {
                Text(feedback)
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.brandPrimary)
                    .multilineTextAlignment(.center)
            }

            Text(guideText)
                .breezeFont(.bodySmall)
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: BreezeCornerRadius.large, style: .continuous))
    }

    private func feedbackBanner(text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? palette.coralAccent : palette.mintAccent)
            Text(text)
                .breezeFont(.bodySmall)
                .foregroundStyle(isError ? palette.coralAccent : palette.textPrimary)
            Spacer()
        }
        .padding(12)
        .background(
            (isError ? palette.coralAccent : palette.mintAccent).opacity(0.12),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }
}

private struct LoginCoexistenceHintCard: View {
    @Environment(\.breezeThemePalette) private var palette

    let badge: String
    let title: String
    let detail: String
    let isRecommended: Bool
    var actionTitle: String? = nil
    var actionEnabled: Bool = true
    var onAction: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(badge)
                    .breezeFont(.labelSmall)
                    .foregroundStyle(isRecommended ? palette.brandPrimary : palette.onBrandSecondaryContainer)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        isRecommended ? palette.brandPrimary.opacity(0.16) : palette.brandSecondaryContainer,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                Text(title)
                    .breezeFont(.titleSmall)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(2)
            }

            Text(detail)
                .breezeFont(.bodySmall)
                .foregroundStyle(palette.textSecondary)

            if let actionTitle, let onAction {
                HStack {
                    Spacer()
                    Button(actionTitle, action: onAction)
                        .breezeFont(.labelLarge)
                        .foregroundStyle(palette.brandPrimary)
                        .disabled(!actionEnabled)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isRecommended ? palette.brandPrimary.opacity(0.10) : palette.cardSurface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }
}

private struct AccountCandidateRow: View {
    @Environment(\.breezeThemePalette) private var palette
    let candidate: LoginCandidate

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(palette.brandPrimary.opacity(0.14))
                    .frame(width: 42, height: 42)
                if let url = URL(string: candidate.avatarUrl), !candidate.avatarUrl.isEmpty {
                    AsyncImage(url: url) { phase in
                        if let img = phase.image {
                            img.resizable().scaledToFill()
                        } else {
                            Image(systemName: "person.fill").foregroundStyle(palette.brandPrimary)
                        }
                    }
                    .frame(width: 42, height: 42)
                    .clipShape(Circle())
                } else {
                    Image(systemName: "person.fill")
                        .foregroundStyle(palette.brandPrimary)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.nickname)
                    .breezeFont(.titleSmall)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Text("酷狗 ID：\(candidate.userId)")
                    .breezeFont(.bodySmall, monospacedDigits: true)
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.textTertiary)
        }
        .padding(12)
        .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct MultiAccountCandidateSheet: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.dismiss) private var dismiss

    let candidates: [LoginCandidate]
    let isBusy: Bool
    let onSelect: (LoginCandidate) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("检测到该手机号绑定了多个酷狗账号，请选择本次要登录的账号：")
                        .breezeFont(.bodyMedium)
                        .foregroundStyle(palette.textSecondary)

                    ForEach(candidates) { candidate in
                        Button {
                            onSelect(candidate)
                        } label: {
                            AccountCandidateRow(candidate: candidate)
                        }
                        .buttonStyle(.plain)
                        .disabled(isBusy)
                    }
                }
                .padding(20)
            }
            .navigationTitle("选择登录账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - AccountManagementViewModel & AccountManagementView

@Observable
@MainActor
public final class AccountManagementViewModel {
    public let kugouClient: KugouClient
    @ObservationIgnored public var onAccountChanged: (() -> Void)?

    public var accountState: AccountState = AccountState()
    public var gradeInfo: ListeningGradeInfo?
    public var isLoadingGrade: Bool = false
    public var gradeError: String?

    public var onlineDevices: [LoginDeviceInfo] = []
    public var isLoadingDevices: Bool = false
    public var devicesError: String?
    public var kickingDeviceId: String?

    public var toastMessage: String?

    @ObservationIgnored private var observerTask: Task<Void, Never>?

    public init(
        kugouClient: KugouClient,
        onAccountChanged: (() -> Void)? = nil
    ) {
        self.kugouClient = kugouClient
        self.onAccountChanged = onAccountChanged
    }

    public var isLoggedIn: Bool {
        accountState.auth == .ready && !(accountState.currentId ?? "").isEmpty
    }

    public func startObserving() {
        guard observerTask == nil else { return }
        observerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let stream = await self.kugouClient.sessionManager.observeAccountState()
            var lastActiveId: String? = nil
            var lastAuth: AuthState = .guest
            for await state in stream {
                if Task.isCancelled { break }
                self.accountState = state
                let activeChanged = state.currentId != lastActiveId || state.auth != lastAuth
                lastActiveId = state.currentId
                lastAuth = state.auth
                if state.auth == .ready && !(state.currentId ?? "").isEmpty {
                    if activeChanged {
                        await self.refreshCurrentAccountInsights()
                    }
                } else {
                    self.gradeInfo = nil
                    self.onlineDevices = []
                    self.devicesError = nil
                    self.gradeError = nil
                }
            }
        }
    }

    public func stopObserving() {
        observerTask?.cancel()
        observerTask = nil
    }

    public func refreshCurrentAccountInsights() async {
        guard isLoggedIn else { return }
        async let gradeTask: Void = loadListeningGrade()
        async let devicesTask: Void = loadOnlineDevices()
        _ = await (gradeTask, devicesTask)
    }

    public func loadListeningGrade() async {
        guard isLoggedIn else { return }
        isLoadingGrade = true
        gradeError = nil
        defer { isLoadingGrade = false }

        do {
            let info = try await kugouClient.accountAndVip.fetchUserGradeInfo()
            gradeInfo = info
        } catch {
            gradeError = error.localizedDescription
        }
    }

    public func loadOnlineDevices() async {
        guard isLoggedIn else { return }
        isLoadingDevices = true
        devicesError = nil
        defer { isLoadingDevices = false }

        do {
            let devices = try await kugouClient.loginDevices.fetchOnlineDevices()
            onlineDevices = devices
        } catch {
            devicesError = error.localizedDescription
        }
    }

    public func switchAccount(toUserId userId: String) async {
        let context = await kugouClient.sessionManager.switchAccount(toUserId: userId)
        await kugouClient.csccReporter.onAccountChanged()
        BreezeHaptics.selection()
        if context != nil {
            toastMessage = "已切换至当前账号"
            await refreshCurrentAccountInsights()
        } else {
            toastMessage = "该账号凭证已失效，请重新登录"
        }
        onAccountChanged?()
    }

    public func removeAccount(userId: String) async {
        await kugouClient.sessionManager.removeAccount(userId: userId)
        await kugouClient.csccReporter.onAccountChanged()
        BreezeHaptics.warning()
        toastMessage = "已从本机移除该账号凭据"
        onAccountChanged?()
    }

    public func kickOutDevice(_ device: LoginDeviceInfo) async {
        guard !device.isCurrentDevice && device.canKickOut else {
            toastMessage = "为防止误踢，无法远程下线当前正在使用的设备"
            BreezeHaptics.error()
            return
        }
        kickingDeviceId = device.id
        defer { kickingDeviceId = nil }

        do {
            _ = try await kugouClient.loginDevices.kickOutDevice(device)
            onlineDevices.removeAll { $0.id == device.id }
            toastMessage = "已安全下线「\(device.deviceName.isEmpty ? device.mid : device.deviceName)」"
            BreezeHaptics.success()
        } catch {
            toastMessage = "远程下线失败：\(error.localizedDescription)"
            BreezeHaptics.error()
        }
    }
}

public struct AccountManagementView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish

    @State private var viewModel: AccountManagementViewModel
    @State private var isShowingLoginSheet: Bool = false
    @State private var loginInitialTab: LoginTab = .kugouQr
    @State private var pendingRemoveAccount: SavedAccount?
    @State private var pendingKickDevice: LoginDeviceInfo?
    @State private var isShowingVipSheet: Bool = false

    private let isPhotoLibraryAddEnabled: () -> Bool
    private let isBackgroundVipEnabled: () -> Bool

    public init(
        kugouClient: KugouClient,
        isPhotoLibraryAddEnabled: @escaping () -> Bool = { true },
        isBackgroundVipEnabled: @escaping () -> Bool = { true },
        onAccountChanged: (() -> Void)? = nil
    ) {
        _viewModel = State(
            initialValue: AccountManagementViewModel(
                kugouClient: kugouClient,
                onAccountChanged: onAccountChanged
            )
        )
        self.isPhotoLibraryAddEnabled = isPhotoLibraryAddEnabled
        self.isBackgroundVipEnabled = isBackgroundVipEnabled
    }

    public init(
        viewModel: AccountManagementViewModel,
        isPhotoLibraryAddEnabled: @escaping () -> Bool = { true },
        isBackgroundVipEnabled: @escaping () -> Bool = { true }
    ) {
        _viewModel = State(initialValue: viewModel)
        self.isPhotoLibraryAddEnabled = isPhotoLibraryAddEnabled
        self.isBackgroundVipEnabled = isBackgroundVipEnabled
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            BreezeSettingsPageContainer(
                title: breezeText("账号与设备管理", "Account & Devices", isEnglish: isEnglish),
                showsBackButton: true,
                trailing: {
                    HStack(spacing: 10) {
                        if viewModel.isLoggedIn {
                            Button {
                                BreezeHaptics.lightImpact()
                                isShowingVipSheet = true
                            } label: {
                                Image(systemName: "crown.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(palette.vipGold)
                                    .frame(width: 34, height: 34)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                            .accessibilityLabel(breezeText("概念版 VIP 中心", "Concept VIP Center", isEnglish: isEnglish))
                        }

                        Button {
                            BreezeHaptics.lightImpact()
                            loginInitialTab = .kugouQr
                            isShowingLoginSheet = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                    .font(.system(size: 13, weight: .bold))
                                Text(breezeText("添加", "Add", isEnglish: isEnglish))
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                            }
                            .foregroundStyle(palette.brandPrimary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(palette.brandPrimary.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                        .accessibilityLabel(breezeText("添加账号", "Add Account", isEnglish: isEnglish))
                    }
                }
            ) {
                accountsSection

                if viewModel.isLoggedIn {
                    listeningGradeSection
                    onlineDevicesSection
                }
            }
            .refreshable {
                await viewModel.refreshCurrentAccountInsights()
            }

            if let toast = viewModel.toastMessage {
                Text(toast)
                    .breezeFont(.labelLarge)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.82), in: Capsule())
                    .padding(.bottom, 22)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: toast) {
                        try? await Task.sleep(for: .seconds(2.6))
                        if viewModel.toastMessage == toast {
                            withAnimation(.easeOut(duration: 0.2)) {
                                viewModel.toastMessage = nil
                            }
                        }
                    }
            }
        }
        .sheet(isPresented: $isShowingLoginSheet) {
            LoginSheetView(
                kugouClient: viewModel.kugouClient,
                initialTab: loginInitialTab,
                isPhotoLibraryAddEnabled: isPhotoLibraryAddEnabled,
                onLoginSucceeded: { _, _ in
                    viewModel.onAccountChanged?()
                    Task { await viewModel.refreshCurrentAccountInsights() }
                }
            )
        }
        .sheet(isPresented: $isShowingVipSheet) {
            VipCenterSheetView(
                kugouClient: viewModel.kugouClient,
                isBackgroundVipEnabled: isBackgroundVipEnabled,
                onRequestLogin: {
                    isShowingVipSheet = false
                    loginInitialTab = .kugouQr
                    isShowingLoginSheet = true
                }
            )
        }
        .alert(
            "移除本机账号？",
            isPresented: Binding(
                get: { pendingRemoveAccount != nil },
                set: { if !$0 { pendingRemoveAccount = nil } }
            ),
            presenting: pendingRemoveAccount
        ) { account in
            Button("移除", role: .destructive) {
                Task { await viewModel.removeAccount(userId: account.userId) }
            }
            Button("取消", role: .cancel) {}
        } message: { account in
            Text("将清除本机钥匙串中保存的「\(account.nickname)」登录凭据与 VIP 自动签配置，其他已保存账号不受影响。")
        }
        .alert(
            "远程下线该设备？",
            isPresented: Binding(
                get: { pendingKickDevice != nil },
                set: { if !$0 { pendingKickDevice = nil } }
            ),
            presenting: pendingKickDevice
        ) { device in
            Button("确认下线", role: .destructive) {
                Task { await viewModel.kickOutDevice(device) }
            }
            Button("取消", role: .cancel) {}
        } message: { device in
            Text("确定将「\(device.deviceName.isEmpty ? device.mid : device.deviceName)」从当前酷狗账号在线会话中远程下线吗？")
        }
        .onAppear {
            viewModel.startObserving()
        }
        .onDisappear {
            viewModel.stopObserving()
        }
        .breezeLoginPrivacyShield(
            title: "账号管理已隐私保护",
            detail: "为保护您的酷狗账号、登录会话与在线设备详情，停止录屏或返回微风音乐后将自动恢复显示。"
        )
    }

    // MARK: - Section 1: Saved Multi-Accounts (Borderless Card)

    private var accountsSection: some View {
        BreezeSettingsSectionCard(
            title: "已保存的酷狗账号 (\(viewModel.accountState.accounts.count))",
            symbolName: "person.2.fill",
            accentColor: palette.brandPrimary
        ) {
            if viewModel.accountState.accounts.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 36))
                        .foregroundStyle(palette.brandPrimary)
                    Text("尚未登录酷狗账号")
                        .breezeFont(.titleMedium)
                        .foregroundStyle(palette.textPrimary)
                    Text("支持多账号独立保存与无缝切换，支持酷狗扫码、QQ 扫码与短信验证码。")
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .multilineTextAlignment(.center)
                    Button {
                        loginInitialTab = .kugouQr
                        isShowingLoginSheet = true
                    } label: {
                        Text("立即登录酷狗账号")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                            .background(palette.brandPrimary, in: Capsule())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                ForEach(Array(viewModel.accountState.accounts.enumerated()), id: \.element.id) { idx, account in
                    let isCurrent = account.userId == viewModel.accountState.currentId
                    savedAccountRow(account: account, isCurrent: isCurrent)
                    if idx < viewModel.accountState.accounts.count - 1 {
                        BreezeSettingsRowDivider()
                    }
                }
            }
        }
    }

    private func savedAccountRow(account: SavedAccount, isCurrent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(palette.brandPrimary.opacity(0.15))
                        .frame(width: 48, height: 48)
                    if let url = URL(string: account.avatarUrl), !account.avatarUrl.isEmpty {
                        AsyncImage(url: url) { phase in
                            if let img = phase.image {
                                img.resizable().scaledToFill()
                            } else {
                                Image(systemName: "person.fill").foregroundStyle(palette.brandPrimary)
                            }
                        }
                        .frame(width: 48, height: 48)
                        .clipShape(Circle())
                    } else {
                        Image(systemName: "person.fill")
                            .foregroundStyle(palette.brandPrimary)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(account.nickname)
                            .breezeFont(.titleMedium)
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        if isCurrent {
                            Text("当前使用")
                                .breezeFont(.labelSmall)
                                .foregroundStyle(palette.brandPrimary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(palette.brandPrimary.opacity(0.16), in: Capsule())
                        }

                        if account.needsLogin {
                            Text("凭证失效")
                                .breezeFont(.labelSmall)
                                .foregroundStyle(palette.coralAccent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(palette.coralAccent.opacity(0.16), in: Capsule())
                        }
                    }

                    Text("酷狗 ID：\(account.userId)")
                        .breezeFont(.bodySmall, monospacedDigits: true)
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer()
            }

            if account.needsLogin {
                Text("登录会话已过期，请重新登录以恢复歌单同步与每日概念版 VIP 权益。")
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.coralAccent)
            }

            HStack(spacing: 10) {
                if !isCurrent {
                    Button("切换账号") {
                        Task { await viewModel.switchAccount(toUserId: account.userId) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(palette.brandPrimary)
                }

                Button("重新登录") {
                    loginInitialTab = .kugouQr
                    isShowingLoginSheet = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button(isCurrent ? "退出登录" : "移除", role: .destructive) {
                    pendingRemoveAccount = account
                }
                .font(.footnote.weight(.semibold))
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: - Section 2: Dual-Channel Listening Grade (Lv.0-Lv.20)

    private var listeningGradeSection: some View {
        BreezeSettingsSectionCard(
            title: "听歌成长进度 (Lv.0–Lv.20)",
            symbolName: "waveform.badge.magnifyingglass",
            accentColor: palette.cyanAccent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("双通道听歌等级")
                        .breezeFont(.titleMedium)
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Button {
                        Task { await viewModel.loadListeningGrade() }
                    } label: {
                        if viewModel.isLoadingGrade {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("校准", systemImage: "arrow.clockwise")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(palette.brandPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(palette.brandPrimary.opacity(0.14), in: Capsule())
                        }
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                    .disabled(viewModel.isLoadingGrade)
                }

                if let grade = viewModel.gradeInfo {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Lv.\(min(max(grade.level, 0), 20))")
                            .font(.system(size: 28, weight: .black, design: .rounded))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [palette.brandPrimary, palette.cyanAccent],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("累计听歌 \(grade.displayListenTimeText)")
                                .breezeFont(.labelLarge, monospacedDigits: true)
                                .foregroundStyle(palette.textPrimary)
                            if grade.level >= 20 {
                                Text("已达成最高 Lv.20 殿堂等级")
                                    .breezeFont(.labelSmall)
                                    .foregroundStyle(palette.vipGold)
                            } else if grade.nextLevelRemainMinutes > 0 {
                                Text("距 Lv.\(grade.level + 1) 还需约 \(Self.formatRemainMinutes(grade.nextLevelRemainMinutes))")
                                    .breezeFont(.labelSmall, monospacedDigits: true)
                                    .foregroundStyle(palette.textSecondary)
                            }
                        }
                    }

                    // Progress bar (Lv.0–Lv.20)
                    GeometryReader { proxy in
                        let fraction = CGFloat(grade.level >= 20 ? 1.0 : grade.effectiveProgressFraction)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(palette.elevatedCardSurface)
                                .frame(height: 10)
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [palette.brandPrimary, palette.cyanAccent, palette.mintAccent],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(12, proxy.size.width * fraction), height: 10)
                        }
                    }
                    .frame(height: 10)

                    HStack {
                        Text("今日听歌 \(max(0, grade.todayListenMinutes)) 分钟")
                            .breezeFont(.labelSmall, monospacedDigits: true)
                            .foregroundStyle(palette.textSecondary)
                        Spacer()
                        Text("概念版 3116 + 标准版 1005 双通道实时校准")
                            .breezeFont(.labelSmall)
                            .foregroundStyle(palette.textTertiary)
                    }
                } else if viewModel.isLoadingGrade {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在同步酷狗双通道听歌等级…")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                    }
                    .padding(.vertical, 8)
                } else {
                    Text(viewModel.gradeError ?? "暂未获取到听歌等级数据，点击右上角「校准」重试。")
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                }
            }
        }
    }

    // MARK: - Section 3: Encrypted Online Devices List (Borderless Card)

    private var onlineDevicesSection: some View {
        BreezeSettingsSectionCard(
            title: "已登录在线设备 (\(viewModel.onlineDevices.count))",
            symbolName: "laptopcomputer.and.iphone",
            accentColor: palette.mintAccent,
            footerNote: "实时聚合概念版与标准版加密通道在线终端。为防自锁，当前设备严禁下线；其他非本机设备支持点击按钮安全远程下线。"
        ) {
            HStack {
                Text("跨端会话状态")
                    .breezeFont(.labelMedium)
                    .foregroundStyle(palette.textSecondary)
                Spacer()
                Button {
                    Task { await viewModel.loadOnlineDevices() }
                } label: {
                    if viewModel.isLoadingDevices {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("刷新", systemImage: "arrow.clockwise")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.mintAccent)
                    }
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isLoadingDevices)
            }

            if viewModel.isLoadingDevices && viewModel.onlineDevices.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加密查询全平台在线设备…")
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                }
                .padding(.vertical, 10)
            } else if let err = viewModel.devicesError, viewModel.onlineDevices.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 26))
                        .foregroundStyle(palette.textTertiary)
                    Text(err)
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .multilineTextAlignment(.center)
                    Button {
                        Task { await viewModel.loadOnlineDevices() }
                    } label: {
                        Text("重新加载")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(palette.brandPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(palette.brandPrimary.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            } else if viewModel.onlineDevices.isEmpty {
                Text("暂未查询到其他已登录终端")
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(Array(viewModel.onlineDevices.enumerated()), id: \.element.id) { idx, device in
                    onlineDeviceRow(device)
                    if idx < viewModel.onlineDevices.count - 1 {
                        BreezeSettingsRowDivider()
                    }
                }
            }
        }
    }

    private func onlineDeviceRow(_ device: LoginDeviceInfo) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(device.isCurrentDevice ? palette.brandPrimary.opacity(0.16) : palette.elevatedCardSurface)
                    .frame(width: 42, height: 42)
                Image(systemName: Self.deviceSymbol(for: device))
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(device.isCurrentDevice ? palette.brandPrimary : palette.textSecondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                // 1. Full device name + current badge
                HStack(spacing: 6) {
                    Text(device.deviceName.isEmpty ? "未知设备" : device.deviceName)
                        .breezeFont(.titleSmall)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(2)

                    if device.isCurrentDevice {
                        Text("本机")
                            .breezeFont(.labelSmall)
                            .foregroundStyle(palette.brandPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(palette.brandPrimary.opacity(0.16), in: Capsule())
                    }
                }

                // 2. Platform + version
                HStack(spacing: 6) {
                    Text(device.platform.isEmpty ? "MID: \(device.mid.prefix(12))" : device.platform)
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                    if !device.clientVer.isEmpty {
                        Text("v\(device.clientVer)")
                            .breezeFont(.labelSmall, monospacedDigits: true)
                            .foregroundStyle(palette.textTertiary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }

                // 3. Dedicated concrete active time line (never truncated by platform name)
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                        .font(.system(size: 11))
                        .foregroundStyle(device.isCurrentDevice ? palette.brandPrimary : palette.textTertiary)
                    Text(Self.formatActiveTimeLabel(device))
                        .breezeFont(.labelSmall, monospacedDigits: true)
                        .foregroundStyle(device.isCurrentDevice ? palette.brandPrimary : palette.textSecondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)

            if !device.isCurrentDevice && device.canKickOut {
                if viewModel.kickingDeviceId == device.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button("下线") {
                        pendingKickDevice = device
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(palette.coralAccent)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private static func formatRemainMinutes(_ mins: Int64) -> String {
        if mins < 60 { return "\(mins) 分钟" }
        let hours = mins / 60
        let rem = mins % 60
        return rem == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rem) 分"
    }

    private static func formatActiveTimeLabel(_ device: LoginDeviceInfo) -> String {
        let raw = device.loginTime.trimmingCharacters(in: .whitespacesAndNewlines)
        let formattedEpoch: String
        if device.loginTimestampSec >= 946_684_800 && device.loginTimestampSec <= 4_102_444_800 {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
            df.dateFormat = "yyyy-MM-dd HH:mm"
            formattedEpoch = df.string(from: Date(timeIntervalSince1970: TimeInterval(device.loginTimestampSec)))
        } else {
            formattedEpoch = ""
        }

        let concrete: String
        if !raw.isEmpty && raw != "当前在线" && raw != "近期活跃" && raw.contains(where: \.isNumber) {
            concrete = raw
        } else {
            concrete = formattedEpoch
        }

        if device.isCurrentDevice {
            return concrete.isEmpty ? "当前在线" : "当前在线 · 最近活跃 \(concrete)"
        }
        if !concrete.isEmpty {
            return "最近活跃：\(concrete)"
        }
        return raw.isEmpty ? "状态：在线中" : "状态：\(raw)"
    }

    private static func deviceSymbol(for device: LoginDeviceInfo) -> String {
        let joined = "\(device.deviceType) \(device.deviceName) \(device.platform)".lowercased()
        if joined.contains("ipad") || joined.contains("tablet") || joined.contains("平板") {
            return "ipad"
        }
        if joined.contains("mac") {
            return "laptopcomputer"
        }
        if joined.contains("win") || joined.contains("desktop") || joined.contains("pc") {
            return "desktopcomputer"
        }
        if joined.contains("car") || joined.contains("车") {
            return "car.fill"
        }
        if joined.contains("tv") || joined.contains("电视") {
            return "tv"
        }
        if joined.contains("web") || joined.contains("h5") {
            return "globe"
        }
        return "iphone"
    }
}

// MARK: - VipCenterViewModel & VipCenterSheetView

@Observable
@MainActor
public final class VipCenterViewModel {
    public let kugouClient: KugouClient
    public let scheduler: VipBackgroundScheduler
    @ObservationIgnored public let isBackgroundVipEnabled: () -> Bool

    public var accountState: AccountState = AccountState()
    public var vipStatus: VipStatus = VipStatus()
    public var monthRecords: [VipDayRecord] = []
    public var deviceIdentity: DeviceIdentity = DeviceIdentity(guid: "-", mid: "-", dev: "-", dfid: "-")

    public var isLoading: Bool = false
    public var isClaiming: Bool = false
    public var isRefreshingDfid: Bool = false
    public var showFullDeviceIds: Bool = false

    public var lastClaimResult: VipClaimResult?
    public var errorMessage: String?
    public var toastMessage: String?

    public init(
        kugouClient: KugouClient,
        scheduler: VipBackgroundScheduler? = nil,
        isBackgroundVipEnabled: @escaping () -> Bool = { true }
    ) {
        self.kugouClient = kugouClient
        self.scheduler = scheduler ?? .shared
        self.isBackgroundVipEnabled = isBackgroundVipEnabled
    }

    public var isLoggedIn: Bool {
        accountState.auth == .ready && !(accountState.currentId ?? "").isEmpty
    }

    public var currentAccount: SavedAccount? {
        accountState.current
    }

    public var autoClaimEnabled: Bool {
        (currentAccount?.autoClaim ?? false) && isBackgroundVipEnabled()
    }

    public var chinaTodayKey: String {
        VipBackgroundScheduler.chinaTodayDateKey()
    }

    public var isTodayClaimed: Bool {
        if monthRecords.contains(where: { $0.day == chinaTodayKey && $0.received }) {
            return true
        }
        if currentAccount?.completedDay == chinaTodayKey {
            return true
        }
        return scheduler.isTodayAlreadyCompleted
    }

    public func loadAll() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        accountState = await kugouClient.sessionManager.currentAccountState()
        deviceIdentity = await kugouClient.sessionManager.deviceIdentity()

        if deviceIdentity.dfid.isEmpty || deviceIdentity.dfid == "-" {
            deviceIdentity = await kugouClient.warmUpDeviceIdentity()
        }

        guard isLoggedIn else {
            vipStatus = VipStatus()
            monthRecords = []
            return
        }

        async let statusTask: Result<VipStatus, Error> = {
            do { return .success(try await self.kugouClient.accountAndVip.fetchVipStatus()) }
            catch { return .failure(error) }
        }()
        async let recordsTask: Result<[VipDayRecord], Error> = {
            do { return .success(try await self.kugouClient.accountAndVip.fetchMonthVipRecords()) }
            catch { return .failure(error) }
        }()

        let (statusRes, recordsRes) = await (statusTask, recordsTask)
        switch statusRes {
        case .success(let status):
            vipStatus = status
        case .failure(let error):
            errorMessage = error.localizedDescription
        }

        if case .success(let records) = recordsRes {
            monthRecords = records
        }
    }

    public func claimTodayNow() async {
        guard isLoggedIn else { return }
        isClaiming = true
        errorMessage = nil
        defer { isClaiming = false }

        do {
            let result = try await kugouClient.accountAndVip.ensureTodayVipClaimed()
            lastClaimResult = result
            scheduler.recordClaimAttempt(result: result, triggerSource: "VIP 中心立即补签")
            toastMessage = result.message
            if result.outcome == .success || result.outcome == .alreadyDone {
                BreezeHaptics.success()
            } else {
                BreezeHaptics.warning()
            }
            await loadAll()
        } catch {
            errorMessage = error.localizedDescription
            BreezeHaptics.error()
        }
    }

    public func setAutoClaimEnabled(_ enabled: Bool) async {
        guard let userId = accountState.currentId else { return }
        if enabled && !isBackgroundVipEnabled() {
            toastMessage = "请先在「权限与隐私中心」开启后台播放与每日 VIP 守护权限"
            BreezeHaptics.warning()
            return
        }
        await kugouClient.sessionManager.updateAutoClaim(userId: userId, enabled: enabled)
        accountState = await kugouClient.sessionManager.currentAccountState()
        if enabled {
            scheduler.scheduleNextRefresh()
            toastMessage = "已开启每日自动领 VIP 守护"
        } else {
            scheduler.cancelScheduledRefresh()
            toastMessage = "已关闭每日自动领 VIP"
        }
        BreezeHaptics.selection()
    }

    public func refreshDeviceCredential() async {
        isRefreshingDfid = true
        defer { isRefreshingDfid = false }
        deviceIdentity = await kugouClient.warmUpDeviceIdentity()
        if !deviceIdentity.dfid.isEmpty && deviceIdentity.dfid != "-" {
            toastMessage = "概念版设备指纹 DFID 已激活（尾号 \(deviceIdentity.dfid.suffix(6))）"
            BreezeHaptics.success()
        } else {
            toastMessage = "设备指纹激活未完成，请检查网络后重试"
            BreezeHaptics.error()
        }
    }

    public func copyToPasteboard(label: String, value: String) {
        guard !value.isEmpty && value != "-" else {
            toastMessage = "\(label) 暂未生成"
            return
        }
        UIPasteboard.general.string = value
        toastMessage = "已复制 \(label)"
        BreezeHaptics.selection()
    }
}

public struct VipCenterSheetView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var viewModel: VipCenterViewModel
    private let onRequestLogin: (() -> Void)?

    @MainActor
    public init(
        kugouClient: KugouClient,
        scheduler: VipBackgroundScheduler? = nil,
        isBackgroundVipEnabled: @escaping () -> Bool = { true },
        onRequestLogin: (() -> Void)? = nil
    ) {
        _viewModel = State(
            initialValue: VipCenterViewModel(
                kugouClient: kugouClient,
                scheduler: scheduler ?? .shared,
                isBackgroundVipEnabled: isBackgroundVipEnabled
            )
        )
        self.onRequestLogin = onRequestLogin
    }

    public init(
        viewModel: VipCenterViewModel,
        onRequestLogin: (() -> Void)? = nil
    ) {
        _viewModel = State(initialValue: viewModel)
        self.onRequestLogin = onRequestLogin
    }

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                BreezeStageBackground { EmptyView() }

                ScrollView {
                    VStack(spacing: 16) {
                        vipHeroCard
                        if viewModel.isLoggedIn {
                            autoClaimGuardianCard
                        }
                        monthlyCalendarCard
                        threeTierSafeguardCard
                        deviceCredentialCard
                    }
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 42)
                    .frame(maxWidth: .infinity)
                }
                .refreshable {
                    await viewModel.loadAll()
                }

                if let toast = viewModel.toastMessage {
                    Text(toast)
                        .breezeFont(.labelLarge)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.84), in: Capsule())
                        .padding(.bottom, 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: toast) {
                            try? await Task.sleep(for: .seconds(2.6))
                            if viewModel.toastMessage == toast {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    viewModel.toastMessage = nil
                                }
                            }
                        }
                }
            }
            .navigationTitle("概念版 VIP 权益中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if viewModel.isLoggedIn {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await viewModel.loadAll() }
                        } label: {
                            if viewModel.isLoading {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .disabled(viewModel.isLoading || viewModel.isClaiming)
                    }
                }
            }
        }
        .breezeVerificationHost(coordinator: viewModel.kugouClient.verificationCoordinator)
        .task {
            await viewModel.loadAll()
        }
    }

    // MARK: - 1. VIP Hero Status Card

    private var vipHeroCard: some View {
        let heroColors: [Color] = palette.isDark
            ? [Color(red: 0.17, green: 0.14, blue: 0.10), Color(red: 0.10, green: 0.12, blue: 0.18)]
            : [Color(red: 1.00, green: 0.96, blue: 0.85), Color(red: 0.95, green: 0.97, blue: 1.00)]
        let primaryText = palette.isDark ? Color.white : Color(red: 0.14, green: 0.10, blue: 0.04)
        let subText = palette.isDark ? Color.white.opacity(0.78) : Color(red: 0.36, green: 0.28, blue: 0.13)

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(palette.vipGold)
                    Text("概念版 VIP 会员")
                        .breezeFont(.titleLarge)
                        .foregroundStyle(palette.vipGold)
                }
                Spacer()
                if viewModel.isLoggedIn {
                    Text(viewModel.isTodayClaimed ? "今日已签" : "待补签")
                        .breezeFont(.labelSmall)
                        .foregroundStyle(viewModel.isTodayClaimed ? palette.mintAccent : palette.vipGold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            (viewModel.isTodayClaimed ? palette.mintAccent : palette.vipGold).opacity(0.16),
                            in: Capsule()
                        )
                }
            }

            if !viewModel.isLoggedIn {
                Text("登录酷狗账号后，每日可免费领取 1 天概念版 VIP 权益并畅享无损与母带音质。")
                    .breezeFont(.bodyMedium)
                    .foregroundStyle(subText)
            } else {
                let todayRecord = viewModel.monthRecords.first { $0.day == viewModel.chinaTodayKey }
                let todayHeadline: String = {
                    if let rec = todayRecord, rec.received {
                        return rec.type == "svip" ? "今日已领：概念版 VIP 权益" : "今日已领：畅听 VIP 权益"
                    }
                    if viewModel.isTodayClaimed {
                        return "今日概念版 VIP 双次续期已完成"
                    }
                    return viewModel.isLoading ? "正在同步概念版 VIP 状态…" : "今日尚未领取，点击下方立即补签"
                }()

                Text(todayHeadline)
                    .breezeFont(.titleSmall)
                    .foregroundStyle(primaryText)

                if !viewModel.vipStatus.benefits.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(viewModel.vipStatus.benefits) { benefit in
                            HStack(spacing: 7) {
                                Image(systemName: benefit.active ? "checkmark.seal.fill" : "circle.dashed")
                                    .font(.system(size: 13))
                                    .foregroundStyle(benefit.active ? palette.vipGold : subText.opacity(0.6))
                                Text(benefit.displayText())
                                    .breezeFont(.bodySmall, monospacedDigits: true)
                                    .foregroundStyle(subText)
                            }
                        }
                    }
                }
            }

            if let result = viewModel.lastClaimResult {
                Text(result.message)
                    .breezeFont(.labelMedium)
                    .foregroundStyle(
                        (result.outcome == .success || result.outcome == .alreadyDone)
                        ? palette.mintAccent
                        : palette.coralAccent
                    )
            }

            if let error = viewModel.errorMessage {
                Text(error)
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.coralAccent)
            }

            Button {
                if viewModel.isLoggedIn {
                    Task { await viewModel.claimTodayNow() }
                } else {
                    onRequestLogin?()
                }
            } label: {
                HStack(spacing: 8) {
                    if viewModel.isClaiming {
                        ProgressView()
                            .tint(Color(red: 0.16, green: 0.12, blue: 0.04))
                    } else {
                        Image(systemName: viewModel.isLoggedIn ? "gift.fill" : "person.badge.key.fill")
                    }
                    Text(viewModel.isLoggedIn ? "一键立即补签今日 VIP" : "立即登录领取")
                        .breezeFont(.titleSmall)
                }
                .foregroundStyle(Color(red: 0.16, green: 0.12, blue: 0.04))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Color(red: 1.0, green: 0.79, blue: 0.16), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isClaiming)
        }
        .padding(18)
        .background(
            LinearGradient(colors: heroColors, startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: BreezeCornerRadius.large, style: .continuous)
        )
    }

    // MARK: - 2. Daily Auto-Claim Guardian Card

    private var autoClaimGuardianCard: some View {
        let record = viewModel.scheduler.record

        return VStack(alignment: .leading, spacing: 12) {
            BreezeSettingsToggleRow(
                title: "每日自动领 VIP 守护",
                subtitle: "冷启动、切回前台与后台定时窗口自动完成双次续期",
                isOn: Binding(
                    get: { viewModel.autoClaimEnabled },
                    set: { enabled in
                        Task { await viewModel.setAutoClaimEnabled(enabled) }
                    }
                ),
                accentColor: palette.brandPrimary
            )

            Divider().overlay(palette.divider)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("最近守护记录")
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.textTertiary)
                    Text(record.lastMessage.isEmpty ? "尚未执行今日签到" : record.lastMessage)
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textPrimary)
                    if record.lastAttemptEpochMs > 0 {
                        Text("\(record.lastTriggerSource.isEmpty ? "自动守护" : record.lastTriggerSource) · \(Self.formatEpochMs(record.lastAttemptEpochMs))")
                            .breezeFont(.labelSmall, monospacedDigits: true)
                            .foregroundStyle(palette.textTertiary)
                    }
                }
                Spacer()
                if let nextDate = viewModel.scheduler.nextScheduledDate {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("下次后台窗口")
                            .breezeFont(.labelSmall)
                            .foregroundStyle(palette.textTertiary)
                        Text(Self.formatShortTime(nextDate))
                            .breezeFont(.labelMedium, monospacedDigits: true)
                            .foregroundStyle(palette.brandPrimary)
                    }
                }
            }
        }
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: BreezeCornerRadius.medium, style: .continuous))
    }

    // MARK: - 3. Monthly Calendar & Records Card

    private var monthlyCalendarCard: some View {
        let calendar = Self.chinaCalendar()
        let now = Date()
        let year = calendar.component(.year, from: now)
        let month = calendar.component(.month, from: now)
        let todayDay = calendar.component(.day, from: now)
        let totalDays = calendar.range(of: .day, in: .month, for: now)?.count ?? 30
        let monthPrefix = String(format: "%04d-%02d-", year, month)

        let claimedMap: [Int: String] = viewModel.monthRecords.reduce(into: [:]) { acc, item in
            guard item.received, item.day.hasPrefix(monthPrefix) else { return }
            if let dayInt = Int(item.day.suffix(2)) {
                acc[dayInt] = item.type
            }
        }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(year)年\(month)月 · 领取日历")
                    .breezeFont(.titleMedium)
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Text("已领 \(claimedMap.count) / \(totalDays) 天")
                    .breezeFont(.labelMedium, monospacedDigits: true)
                    .foregroundStyle(palette.brandPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(palette.brandPrimary.opacity(0.14), in: Capsule())
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(1 ... totalDays, id: \.self) { day in
                    let type = claimedMap[day]
                    let isToday = day == todayDay
                    let cellBg: Color = {
                        if type == "svip" { return palette.vipGold.opacity(palette.isDark ? 0.32 : 0.24) }
                        if type != nil { return palette.brandPrimary.opacity(palette.isDark ? 0.28 : 0.20) }
                        if isToday { return palette.cyanAccent.opacity(palette.isDark ? 0.26 : 0.16) }
                        return palette.elevatedCardSurface
                    }()
                    let cellFg: Color = {
                        if type == "svip" { return palette.vipGold }
                        if type != nil { return palette.brandPrimary }
                        if isToday { return palette.cyanAccent }
                        return palette.textSecondary.opacity(0.7)
                    }()

                    Text("\(day)")
                        .breezeFont(.labelMedium, monospacedDigits: true)
                        .fontWeight((type != nil || isToday) ? .bold : .medium)
                        .foregroundStyle(cellFg)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(cellBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }

            HStack(spacing: 14) {
                calendarLegendDot(color: palette.vipGold, label: "概念 VIP")
                calendarLegendDot(color: palette.brandPrimary, label: "畅听 VIP")
                calendarLegendDot(color: palette.cyanAccent, label: "今日")
            }

            if !viewModel.monthRecords.isEmpty {
                Divider().overlay(palette.divider)
                VStack(alignment: .leading, spacing: 6) {
                    Text("近期领取记录")
                        .breezeFont(.labelMedium)
                        .foregroundStyle(palette.textSecondary)
                    ForEach(Array(viewModel.monthRecords.sorted(by: { $0.day > $1.day }).prefix(5))) { rec in
                        HStack {
                            Text(rec.day)
                                .breezeFont(.bodySmall, monospacedDigits: true)
                                .foregroundStyle(palette.textPrimary)
                            Spacer()
                            Text(rec.received ? (rec.type == "svip" ? "已领概念 VIP" : "已领畅听 VIP") : "未领取")
                                .breezeFont(.labelSmall)
                                .foregroundStyle(rec.received ? palette.mintAccent : palette.textTertiary)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: BreezeCornerRadius.medium, style: .continuous))
    }

    private func calendarLegendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label)
                .breezeFont(.labelSmall)
                .foregroundStyle(palette.textSecondary)
        }
    }

    // MARK: - 4. Three-Tier iOS Daily VIP Safeguard Card

    private var threeTierSafeguardCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "shield.checkered")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(palette.brandPrimary)
                Text("iOS 三重保底领 VIP 机制")
                    .breezeFont(.titleMedium)
                    .foregroundStyle(palette.textPrimary)
            }

            safeguardRow(
                tier: "第一重",
                title: "前台冷启动与激活零延迟补签",
                detail: "每次打开或切回微风音乐时自动检查中国时区当日签到状态，未完成即秒级静默双次续期。",
                accent: palette.mintAccent
            )
            safeguardRow(
                tier: "第二重",
                title: "系统 BGAppRefreshTask 后台定时刷新",
                detail: "每 6 小时向 iOS 系统申请后台静默刷新窗口，由系统择机完成续期，零额外耗电。",
                accent: palette.brandPrimary
            )
            safeguardRow(
                tier: "第三重",
                title: "Apple「快捷指令」每日 100% 准点自动化",
                detail: "已内置 AppIntent「微风每日领 VIP」，按以下 3 步配置后可实现每天准点自动续期：",
                accent: palette.vipGold
            )

            VStack(alignment: .leading, spacing: 8) {
                ForEach(VipBackgroundScheduler.shortcutAutomationGuide) { step in
                    HStack(alignment: .top, spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(palette.brandPrimary.opacity(0.14))
                                .frame(width: 26, height: 26)
                            Image(systemName: step.symbolName)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(palette.brandPrimary)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(step.id). \(step.title)")
                                .breezeFont(.labelLarge)
                                .foregroundStyle(palette.textPrimary)
                            Text(step.detail)
                                .breezeFont(.bodySmall)
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                }
            }
            .padding(12)
            .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: BreezeCornerRadius.medium, style: .continuous))
    }

    private func safeguardRow(tier: String, title: String, detail: String, accent: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(tier)
                .breezeFont(.labelSmall)
                .foregroundStyle(accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(accent.opacity(0.14), in: Capsule())

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .breezeFont(.labelLarge)
                    .foregroundStyle(palette.textPrimary)
                Text(detail)
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)
            }
        }
    }

    // MARK: - 5. Device Fingerprint & Auth Credential Card

    private var deviceCredentialCard: some View {
        let isDfidHealthy = !viewModel.deviceIdentity.dfid.isEmpty && viewModel.deviceIdentity.dfid != "-"

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "touchid")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(palette.brandPrimary)
                    Text("设备标识与鉴权凭证")
                        .breezeFont(.titleMedium)
                        .foregroundStyle(palette.textPrimary)
                }
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        viewModel.showFullDeviceIds.toggle()
                    }
                } label: {
                    Text(viewModel.showFullDeviceIds ? "隐藏明文" : (isDfidHealthy ? "凭证有效" : "待激活"))
                        .breezeFont(.labelSmall)
                        .foregroundStyle(isDfidHealthy ? palette.mintAccent : palette.vipGold)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            (isDfidHealthy ? palette.mintAccent : palette.vipGold).opacity(0.15),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 8) {
                credentialRow(label: "DFID 指纹", value: viewModel.deviceIdentity.dfid, accent: palette.brandPrimary)
                Divider().overlay(palette.divider)
                credentialRow(label: "MID 终端码", value: viewModel.deviceIdentity.mid, accent: palette.cyanAccent)
                Divider().overlay(palette.divider)
                credentialRow(label: "GUID 标识", value: viewModel.deviceIdentity.guid, accent: palette.vipGold)
            }
            .padding(12)
            .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Button {
                Task { await viewModel.refreshDeviceCredential() }
            } label: {
                HStack(spacing: 6) {
                    if viewModel.isRefreshingDfid {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "checkmark.shield")
                    }
                    Text("校验并激活官方 DFID 凭证")
                        .breezeFont(.labelLarge)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
            }
            .buttonStyle(.bordered)
            .tint(palette.brandPrimary)
            .disabled(viewModel.isRefreshingDfid)
        }
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: BreezeCornerRadius.medium, style: .continuous))
    }

    private func credentialRow(label: String, value: String, accent: Color) -> some View {
        Button {
            viewModel.copyToPasteboard(label: label, value: value)
        } label: {
            HStack {
                Text(label)
                    .breezeFont(.labelMedium)
                    .foregroundStyle(accent)
                Spacer()
                Text(Self.displayCredential(value, showFull: viewModel.showFullDeviceIds))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "doc.on.doc")
                    .font(.caption2)
                    .foregroundStyle(palette.textTertiary)
            }
        }
        .buttonStyle(.plain)
    }

    private static func displayCredential(_ raw: String, showFull: Bool) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty && trimmed != "-" else { return "未注册" }
        if showFull || trimmed.count <= 10 { return trimmed }
        return "\(trimmed.prefix(4))••••\(trimmed.suffix(4))"
    }

    private static func chinaCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal
    }

    private static func formatEpochMs(_ ms: Int64) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        df.dateFormat = "MM-dd HH:mm"
        return df.string(from: Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0))
    }

    private static func formatShortTime(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        df.dateFormat = "HH:mm"
        return df.string(from: date)
    }
}
