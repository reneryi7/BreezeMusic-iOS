import AppIntents
import BreezeCore
import BreezeKugouKit
import Foundation
import Observation

// MARK: - Unified DeepLink & AppIntent Command Router

public extension Notification.Name {
    static let breezeDeepLinkReceived = Notification.Name("com.concept.music.ios.notification.deepLink")
    static let breezeWidgetCommandsAvailable = Notification.Name("com.concept.music.ios.notification.widgetCommands")
}

/// Canonical in-app actions routed from DeepLinks (`breezemusic://...`), Siri AppIntents,
/// Quick Actions, Lock Screen Widgets, Control Center, and Share Extension.
public enum BreezeDeepLinkAction: Hashable, Sendable {
    case openPlayer
    case openRecognize
    case playDailyRecommend
    case playPersonalFm
    case importSharedContent(payloadId: String?)
    case openCarDrivingMode
    case claimDailyVip
    case togglePlayPause
    case nextTrack
    case previousTrack
    case toggleFavorite
    case cyclePlayMode

    public static func parse(url: URL) -> BreezeDeepLinkAction? {
        guard url.scheme?.lowercased() == BreezeBuildInfo.urlScheme.lowercased() else {
            return nil
        }
        let host = (url.host ?? "").lowercased()
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let route = host.isEmpty ? path : host
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        switch route {
        case "recognize", "audiomatch", "shazam":
            return .openRecognize
        case "daily", "daily-recommend":
            return .playDailyRecommend
        case "fm", "personal-fm", "radio":
            return .playPersonalFm
        case "share-import", "share", "import":
            let id = queryItems.first(where: { $0.name == "id" })?.value
            return .importSharedContent(payloadId: id)
        case "car-mode", "carmode", "driving":
            return .openCarDrivingMode
        case "vip-claim", "vip":
            return .claimDailyVip
        case "player", "nowplaying", "":
            return .openPlayer
        default:
            return .openPlayer
        }
    }

    public static func fromShortcutType(_ type: String) -> BreezeDeepLinkAction? {
        if type == BreezeBuildInfo.recognizeShortcutType {
            return .openRecognize
        }
        return nil
    }

    public static func fromWidgetCommand(_ action: BreezeWidgetControlAction) -> BreezeDeepLinkAction {
        switch action {
        case .playPause: return .togglePlayPause
        case .next: return .nextTrack
        case .previous: return .previousTrack
        case .toggleFavorite: return .toggleFavorite
        case .cycleMode: return .cyclePlayMode
        case .openRecognize: return .openRecognize
        case .openDailyRecommend: return .playDailyRecommend
        case .openPersonalFm: return .playPersonalFm
        }
    }
}

/// Centralized main-app router bridging URL schemes, AppIntents, WidgetKit Darwin commands,
/// and Share Extension payloads into the host SwiftUI app coordinator.
@Observable
@MainActor
public final class BreezeDeepLinkRouter {
    public static let shared = BreezeDeepLinkRouter()

    public private(set) var pendingAction: BreezeDeepLinkAction?
    public private(set) var lastRoutedAt: Date?

    @ObservationIgnored public var onActionDispatched: ((BreezeDeepLinkAction) -> Void)?
    @ObservationIgnored public var vipClaimExecutor: (@Sendable () async -> VipClaimResult)?

    @ObservationIgnored nonisolated(unsafe) private var widgetCommandObserverToken: UUID?
    @ObservationIgnored nonisolated(unsafe) private var sharePayloadObserverToken: UUID?

    public init() {}

    deinit {
        if let token = widgetCommandObserverToken {
            BreezeAppGroupBridge.shared.removeDarwinObserver(token: token)
        }
        if let token = sharePayloadObserverToken {
            BreezeAppGroupBridge.shared.removeDarwinObserver(token: token)
        }
    }

    /// Starts listening for Darwin IPC wakeups from `BreezeWidgets` and `BreezeShareExtension`.
    public func startObservingCrossProcessBridges() {
        guard widgetCommandObserverToken == nil else { return }

        widgetCommandObserverToken = BreezeAppGroupBridge.shared.observeDarwinNotification(.widgetCommandQueued) {
            Task { @MainActor in
                BreezeDeepLinkRouter.shared.drainPendingWidgetCommands()
            }
        }

        sharePayloadObserverToken = BreezeAppGroupBridge.shared.observeDarwinNotification(.sharePayloadQueued) {
            Task { @MainActor in
                BreezeDeepLinkRouter.shared.dispatch(.importSharedContent(payloadId: nil))
            }
        }
    }

    @discardableResult
    public func handleIncomingURL(_ url: URL) -> Bool {
        guard let action = BreezeDeepLinkAction.parse(url: url) else {
            return false
        }
        dispatch(action)
        return true
    }

    public func dispatch(_ action: BreezeDeepLinkAction) {
        pendingAction = action
        lastRoutedAt = Date()
        onActionDispatched?(action)
        NotificationCenter.default.post(
            name: .breezeDeepLinkReceived,
            object: nil,
            userInfo: ["action": action]
        )
    }

    public func consumePendingAction() -> BreezeDeepLinkAction? {
        let current = pendingAction
        pendingAction = nil
        return current
    }

    /// Drains any commands queued by interactive WidgetKit / Control Center intents.
    public func drainPendingWidgetCommands() {
        let commands = BreezeAppGroupBridge.shared.drainWidgetCommands()
        guard !commands.isEmpty else { return }
        for cmd in commands {
            dispatch(.fromWidgetCommand(cmd.action))
        }
        NotificationCenter.default.post(name: .breezeWidgetCommandsAvailable, object: nil)
    }

    /// Executes daily Concept Edition VIP claim directly (used by `ClaimDailyVipAppIntent`
    /// even when the app was cold-launched in the background by Apple Shortcuts automation).
    public func executeDailyVipClaim() async -> VipClaimResult {
        if let executor = vipClaimExecutor {
            return await executor()
        }

        // Direct cold-start headless fallback enforcing AppPermissionCenter gates
        let permissions = AppPermissionCenter()
        guard permissions.isEnabled(.backgroundPlaybackAndVip) else {
            return VipClaimResult(
                outcome: .pending,
                message: "「后台播放与每日领 VIP」已在权限中心关闭，请前往设置开启"
            )
        }
        guard permissions.isEnabled(.networkAccess) else {
            return VipClaimResult(
                outcome: .failed,
                message: "网络访问权限已关闭，无法执行每日领 VIP"
            )
        }

        let client = KugouClient(networkGate: permissions.networkGate)
        guard let activeContext = await client.sessionManager.context() else {
            return VipClaimResult(outcome: .failed, message: "尚未登录酷狗账号，请先打开微风音乐完成登录")
        }
        do {
            let result = try await client.accountAndVip.ensureTodayVipClaimed(expectedContext: activeContext)
            VipBackgroundScheduler.shared.recordClaimAttempt(result: result, triggerSource: "快捷指令自动化")
            return result
        } catch {
            let failed = VipClaimResult(outcome: .failed, message: "每日领 VIP 失败：\(error.localizedDescription)")
            VipBackgroundScheduler.shared.recordClaimAttempt(result: failed, triggerSource: "快捷指令自动化")
            return failed
        }
    }
}

// MARK: - Main App Siri, Shortcuts & iPhone Action Button AppIntents

/// Launches BreezeMusic directly into zero-login on-device Audio Recognition.
public struct RecognizeSongAppIntent: AppIntent {
    public static let title: LocalizedStringResource = "听歌识曲"
    public static let description = IntentDescription("打开微风音乐并立即开始免登录端侧听歌识曲。")
    public static let openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        BreezeDeepLinkRouter.shared.dispatch(.openRecognize)
        return .result(dialog: "正在打开微风音乐听歌识曲")
    }
}

/// Opens BreezeMusic and starts playing today's Daily Recommendation playlist.
public struct PlayDailyRecommendAppIntent: AppIntent {
    public static let title: LocalizedStringResource = "播放每日推荐"
    public static let description = IntentDescription("打开微风音乐并播放今日私人定制每日推荐。")
    public static let openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        BreezeDeepLinkRouter.shared.dispatch(.playDailyRecommend)
        return .result(dialog: "正在为你播放微风每日推荐")
    }
}

/// Opens BreezeMusic and starts the Personal FM endless radio stream.
public struct PlayPersonalFmAppIntent: AppIntent {
    public static let title: LocalizedStringResource = "打开私人 FM"
    public static let description = IntentDescription("打开微风音乐并开启私人漫游 FM 电台。")
    public static let openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        BreezeDeepLinkRouter.shared.dispatch(.playPersonalFm)
        return .result(dialog: "正在为你开启微风私人 FM")
    }
}

/// Deterministic daily Concept Edition VIP claim automation intent.
/// Users can schedule this in Apple Shortcuts -> Automation (e.g., 00:25 daily, Run Immediately)
/// with `openAppWhenRun = false` for 100% silent reliable daily renewal.
public struct ClaimDailyVipAppIntent: AppIntent {
    public static let title: LocalizedStringResource = "微风每日领 VIP"
    public static let description = IntentDescription("静默执行酷狗概念版每日 VIP 签到与单日双次续期，推荐配合快捷指令定时自动化每天凌晨自动运行。")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await BreezeDeepLinkRouter.shared.executeDailyVipClaim()
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

/// Background audio playback toggle exposed to Shortcuts, Siri, and iPhone Action Button.
public struct TogglePlaybackAppIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "播放或暂停微风音乐"
    public static let description = IntentDescription("切换微风音乐当前曲目的播放与暂停状态。")
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await BreezeAppContainer.shared.ensureHeadlessPlaybackReadyIfNeeded()
        BreezeDeepLinkRouter.shared.dispatch(.togglePlayPause)
        return .result()
    }
}

// MARK: - AppShortcutsProvider (Siri Phrases & Spotlight Discovery)

public struct BreezeAppShortcutsProvider: AppShortcutsProvider {
    public static let shortcutTileColor: ShortcutTileColor = .blue

    @AppShortcutsBuilder
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RecognizeSongAppIntent(),
            phrases: [
                "用\(.applicationName)听歌识曲",
                "在\(.applicationName)识别这首歌",
                "打开\(.applicationName)听歌识曲"
            ],
            shortTitle: "听歌识曲",
            systemImageName: "waveform.and.magnifyingglass"
        )

        AppShortcut(
            intent: PlayDailyRecommendAppIntent(),
            phrases: [
                "用\(.applicationName)播放每日推荐",
                "打开\(.applicationName)每日推荐"
            ],
            shortTitle: "播放每日推荐",
            systemImageName: "sparkles"
        )

        AppShortcut(
            intent: PlayPersonalFmAppIntent(),
            phrases: [
                "用\(.applicationName)打开私人 FM",
                "播放\(.applicationName)私人漫游"
            ],
            shortTitle: "打开私人 FM",
            systemImageName: "dot.radiowaves.left.and.right"
        )

        AppShortcut(
            intent: ClaimDailyVipAppIntent(),
            phrases: [
                "用\(.applicationName)每日领 VIP",
                "\(.applicationName)领取今日 VIP"
            ],
            shortTitle: "微风每日领 VIP",
            systemImageName: "crown.fill"
        )

        AppShortcut(
            intent: TogglePlaybackAppIntent(),
            phrases: [
                "暂停或播放\(.applicationName)",
                "切换\(.applicationName)播放状态"
            ],
            shortTitle: "播停微风音乐",
            systemImageName: "playpause.fill"
        )
    }
}
