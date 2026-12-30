import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import DataDetection
import Foundation
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Clipboard Parse Result

public struct SmartClipboardDetectionResult: Hashable, Sendable {
    public let rawText: String
    public let isKugouShareSignal: Bool
    public let offlineDescriptor: ParsedKugouShareDescriptor?
    public let candidateUrls: [String]
    public let detectedAt: Date

    public init(
        rawText: String,
        isKugouShareSignal: Bool,
        offlineDescriptor: ParsedKugouShareDescriptor?,
        candidateUrls: [String],
        detectedAt: Date = Date()
    ) {
        self.rawText = rawText
        self.isKugouShareSignal = isKugouShareSignal
        self.offlineDescriptor = offlineDescriptor
        self.candidateUrls = candidateUrls
        self.detectedAt = detectedAt
    }
}

// MARK: - SmartClipboardMonitor (Zero-Prompt iOS 16+ Pasteboard Pattern Detection)

/// Zero-prompt clipboard link detector for iOS 17+.
///
/// Privacy design:
/// - On foreground activation, calls **only** `UIPasteboard.general.detectPatterns(for: [\UIPasteboard.DetectedValues.probableWebURL, \UIPasteboard.DetectedValues.links])`
///   which never reads clipboard text and triggers **zero** iOS system permission prompts.
/// - Only when a probable URL pattern is detected does a subtle top banner appear containing
///   Apple's native `UIPasteControl`. When the user taps it, iOS grants one-tap zero-prompt access
///   and forwards the sanitized text into `KugouShareLinkParser`.
@Observable
@MainActor
public final class SmartClipboardMonitor {
    public static let shared = SmartClipboardMonitor()

    public private(set) var isPromptBannerVisible: Bool = false
    public private(set) var lastDetectedResult: SmartClipboardDetectionResult?
    public private(set) var lastStatusMessage: String?

    /// Callback invoked when the user taps `UIPasteControl` and a valid text/URL is extracted.
    @ObservationIgnored public var onKugouShareTextPasted: ((SmartClipboardDetectionResult) -> Void)?

    @ObservationIgnored private var lastInspectedChangeCount: Int = -1
    @ObservationIgnored private var dismissedChangeCount: Int = -1

    public init() {}

    /// Silently inspects clipboard patterns on foreground activation without reading clipboard text.
    public func inspectClipboardOnForeground(permissionEnabled: Bool) {
        guard permissionEnabled else {
            dismissPrompt(markAsDismissed: false)
            return
        }

        let pasteboard = UIPasteboard.general
        let currentChangeCount = pasteboard.changeCount
        guard currentChangeCount != lastInspectedChangeCount,
              currentChangeCount != dismissedChangeCount else {
            return
        }
        lastInspectedChangeCount = currentChangeCount

        // Zero-prompt pattern probe (iOS 15+ KeyPath API): never accesses `pasteboard.string`.
        // Probe both `.probableWebURL` (standalone URLs) and `.links` (embedded URLs inside Kugou share text).
        let targetPatterns: Set<PartialKeyPath<UIPasteboard.DetectedValues>> = [
            \UIPasteboard.DetectedValues.probableWebURL,
            \UIPasteboard.DetectedValues.links
        ]
        pasteboard.detectPatterns(for: targetPatterns) { [weak self] result in
            let monitor = self
            let hasProbableURL: Bool
            if case .success(let patterns) = result,
               patterns.contains(\UIPasteboard.DetectedValues.probableWebURL)
                || patterns.contains(\UIPasteboard.DetectedValues.links) {
                hasProbableURL = true
            } else {
                hasProbableURL = false
            }
            Task { @MainActor [weak monitor] in
                guard let monitor,
                      monitor.lastInspectedChangeCount == currentChangeCount,
                      monitor.dismissedChangeCount != currentChangeCount else { return }
                if hasProbableURL {
                    monitor.lastStatusMessage = nil
                    monitor.isPromptBannerVisible = true
                } else {
                    monitor.isPromptBannerVisible = false
                }
            }
        }
    }

    /// Processes clipboard text delivered directly by Apple's native `UIPasteControl` (zero system alert).
    public func handleAuthorizedPaste(rawText: String) {
        dismissPrompt(markAsDismissed: true)

        guard let cleaned = SecurityGuards.sanitizeClipboardText(rawText) else {
            lastStatusMessage = "剪贴板中未包含可识别的链接文本"
            return
        }

        let candidateUrls = KugouShareLinkParser.extractCandidateUrls(from: cleaned)
        let isKugouSignal = KugouShareLinkParser.containsKugouShareSignal(cleaned) || !candidateUrls.isEmpty
        let offlineDescriptor = KugouShareLinkParser.parseShareTextDirectly(cleaned)

        let detection = SmartClipboardDetectionResult(
            rawText: cleaned,
            isKugouShareSignal: isKugouSignal,
            offlineDescriptor: offlineDescriptor,
            candidateUrls: candidateUrls
        )
        lastDetectedResult = detection

        if isKugouSignal || offlineDescriptor != nil {
            lastStatusMessage = nil
            onKugouShareTextPasted?(detection)
        } else {
            lastStatusMessage = "剪贴板中的链接不是酷狗音乐分享口令"
        }
    }

    public func dismissPrompt(markAsDismissed: Bool = true) {
        isPromptBannerVisible = false
        if markAsDismissed {
            dismissedChangeCount = UIPasteboard.general.changeCount
        }
    }

    public func clearStatusMessage() {
        lastStatusMessage = nil
    }
}

// MARK: - Native UIPasteControl SwiftUI Bridge (Zero System Paste Permission Alert)

/// SwiftUI wrapper around UIKit's `UIPasteControl` backed by a `UIView` responder conforming to
/// `UIPasteConfigurationSupporting`. Tapping grants one-shot clipboard access with zero system alert.
public struct BreezePasteControlButton: UIViewRepresentable {
    public var displayMode: UIPasteControl.DisplayMode
    public var cornerStyle: UIButton.Configuration.CornerStyle
    public var baseBackgroundColor: UIColor?
    public var baseForegroundColor: UIColor?
    public var onPasteText: @MainActor (String) -> Void

    public init(
        displayMode: UIPasteControl.DisplayMode = .iconAndLabel,
        cornerStyle: UIButton.Configuration.CornerStyle = .capsule,
        baseBackgroundColor: UIColor? = nil,
        baseForegroundColor: UIColor? = nil,
        onPasteText: @escaping @MainActor (String) -> Void
    ) {
        self.displayMode = displayMode
        self.cornerStyle = cornerStyle
        self.baseBackgroundColor = baseBackgroundColor
        self.baseForegroundColor = baseForegroundColor
        self.onPasteText = onPasteText
    }

    public func makeUIView(context: Context) -> BreezePasteControlHostView {
        let hostView = BreezePasteControlHostView(
            displayMode: displayMode,
            cornerStyle: cornerStyle,
            baseBackgroundColor: baseBackgroundColor,
            baseForegroundColor: baseForegroundColor,
            onPasteText: onPasteText
        )
        return hostView
    }

    public func updateUIView(_ uiView: BreezePasteControlHostView, context: Context) {
        uiView.onPasteText = onPasteText
    }
}

public final class BreezePasteControlHostView: UIView {
    var onPasteText: @MainActor (String) -> Void
    private let pasteControl: UIPasteControl

    init(
        displayMode: UIPasteControl.DisplayMode,
        cornerStyle: UIButton.Configuration.CornerStyle,
        baseBackgroundColor: UIColor?,
        baseForegroundColor: UIColor?,
        onPasteText: @escaping @MainActor (String) -> Void
    ) {
        self.onPasteText = onPasteText

        let config = UIPasteControl.Configuration()
        config.displayMode = displayMode
        config.cornerStyle = cornerStyle
        if let bg = baseBackgroundColor {
            config.baseBackgroundColor = bg
        }
        if let fg = baseForegroundColor {
            config.baseForegroundColor = fg
        }
        self.pasteControl = UIPasteControl(configuration: config)

        super.init(frame: .zero)
        backgroundColor = .clear

        // Explicitly declare supported UTI types so UIPasteControl enables itself for text & URLs
        self.pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [
            UTType.utf8PlainText.identifier,
            UTType.plainText.identifier,
            UTType.url.identifier
        ])

        pasteControl.target = self
        pasteControl.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pasteControl)

        NSLayoutConstraint.activate([
            pasteControl.leadingAnchor.constraint(equalTo: leadingAnchor),
            pasteControl.trailingAnchor.constraint(equalTo: trailingAnchor),
            pasteControl.topAnchor.constraint(equalTo: topAnchor),
            pasteControl.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var intrinsicContentSize: CGSize {
        pasteControl.intrinsicContentSize
    }

    public override func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
        itemProviders.contains { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
        }
    }

    public override func paste(itemProviders: [NSItemProvider]) {
        for provider in itemProviders {
            if provider.canLoadObject(ofClass: String.self) {
                _ = provider.loadObject(ofClass: String.self) { [weak self] object, _ in
                    guard let text = object else { return }
                    let host = self
                    Task { @MainActor [weak host] in
                        host?.onPasteText(text)
                    }
                }
                return
            }

            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [weak self] item, _ in
                    let extracted: String?
                    if let url = item as? URL {
                        extracted = url.absoluteString
                    } else if let nsurl = item as? NSURL {
                        extracted = nsurl.absoluteString
                    } else if let str = item as? String {
                        extracted = str
                    } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                        extracted = str
                    } else {
                        extracted = nil
                    }
                    guard let extracted else { return }
                    let host = self
                    Task { @MainActor [weak host] in
                        host?.onPasteText(extracted)
                    }
                }
                return
            }
        }
    }
}

// MARK: - Top Floating Smart Clipboard Banner View

/// Subtle floating glass top banner shown when `SmartClipboardMonitor` detects a probable web URL.
public struct SmartClipboardBannerView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let monitor: SmartClipboardMonitor

    @MainActor
    public init(monitor: SmartClipboardMonitor? = nil) {
        self.monitor = monitor ?? .shared
    }

    public var body: some View {
        if monitor.isPromptBannerVisible {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(palette.brandPrimary.opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: "link.badge.plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.brandPrimary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(breezeText("检测到剪贴板链接", "Music Link Detected", isEnglish: isEnglish))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(breezeText(
                        "轻点右侧原生粘贴按钮即可零弹窗解析酷狗曲目或歌单",
                        "Tap Paste to import track or playlist without permission alerts",
                        isEnglish: isEnglish
                    ))
                    .font(.caption2)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                BreezePasteControlButton(
                    displayMode: .iconAndLabel,
                    cornerStyle: .capsule,
                    baseBackgroundColor: UIColor(palette.brandPrimary),
                    baseForegroundColor: .white
                ) { pastedText in
                    BreezeHaptics.lightImpact()
                    monitor.handleAuthorizedPaste(rawText: pastedText)
                }
                .frame(width: 84, height: 32)

                Button {
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.resolved(BreezeMotion.floatingPopupExit, reducedMotion: reduceMotion)) {
                        monitor.dismissPrompt(markAsDismissed: true)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(palette.textSecondary.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(breezeText("忽略剪贴板链接", "Dismiss clipboard banner", isEnglish: isEnglish))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .breezeFrostedSurface(variant: .floatingCapsule, cornerRadius: 20)
            .padding(.horizontal, 16)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
