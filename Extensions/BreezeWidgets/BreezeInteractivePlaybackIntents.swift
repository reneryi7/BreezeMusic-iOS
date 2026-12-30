import AppIntents
import BreezeCore
import Foundation
import WidgetKit

// MARK: - Interactive Playback & Shortcut Intents (Shared Between Main App & Widget Extension)

/// Coordinates command handoff from Widget / Live Activity / Control Center intents to the main app
/// and awaits command consumption before returning `.result()`, preventing premature iOS background
/// process suspension before playback state and shared App Group snapshots settle.
private enum BreezeInteractiveIntentAwaiter {
    static let pollIntervalNanoseconds: UInt64 = 45_000_000      // 45ms
    static let maxPollIterations: Int = 26                        // ~1.17s cap
    static let postConsumeSettleNanoseconds: UInt64 = 60_000_000  // 60ms for snapshot write

    static func dispatchAndAwaitCompletion(
        action: BreezeWidgetControlAction,
        source: String = "widget_intent"
    ) async {
        let bridge = BreezeAppGroupBridge.shared
        let command = bridge.enqueueWidgetCommand(action, source: source)

        for _ in 0 ..< maxPollIterations {
            if !bridge.hasPendingWidgetCommand(id: command.id) {
                try? await Task.sleep(nanoseconds: postConsumeSettleNanoseconds)
                break
            }
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }

        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Shared interactive intents invoked from Home Screen Widgets, Lock Screen Widgets,
/// iOS 18 Control Center controls, and Dynamic Island / Lock Screen Live Activities.
/// Compiled into both `BreezeMusic` and `BreezeWidgets` so `AudioPlaybackIntent` actions
/// execute reliably in the main application process on iOS 17+.

struct BreezeTogglePlayIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "小组件播放或暂停"
    static let description = IntentDescription("从小组件或灵动岛切换微风音乐的播放与暂停状态。")
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        await BreezeInteractiveIntentAwaiter.dispatchAndAwaitCompletion(action: .playPause)
        return .result()
    }
}

struct BreezeNextTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "小组件下一首"
    static let description = IntentDescription("从小组件或灵动岛切换到微风音乐队列中的下一首歌曲。")
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        await BreezeInteractiveIntentAwaiter.dispatchAndAwaitCompletion(action: .next)
        return .result()
    }
}

struct BreezePreviousTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "小组件上一首"
    static let description = IntentDescription("从小组件或灵动岛切换到微风音乐队列中的上一首歌曲。")
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        await BreezeInteractiveIntentAwaiter.dispatchAndAwaitCompletion(action: .previous)
        return .result()
    }
}

struct BreezeToggleFavoriteIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "小组件收藏歌曲"
    static let description = IntentDescription("从小组件或灵动岛切换当前播放曲目的红心收藏状态。")
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        await BreezeInteractiveIntentAwaiter.dispatchAndAwaitCompletion(action: .toggleFavorite)
        return .result()
    }
}

struct BreezeCyclePlayModeIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "小组件切换播放模式"
    static let description = IntentDescription("在列表循环、单曲循环与随机播放间切换。")
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        await BreezeInteractiveIntentAwaiter.dispatchAndAwaitCompletion(action: .cycleMode)
        return .result()
    }
}

struct BreezeOpenRecognizeIntent: AppIntent {
    static let title: LocalizedStringResource = "小组件听歌识曲"
    static let description = IntentDescription("立即打开微风音乐并启动端侧听歌识曲。")
    static let openAppWhenRun: Bool = true
    static let isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        BreezeAppGroupBridge.shared.enqueueWidgetCommand(
            .openRecognize,
            source: "widget_recognize",
            applyOptimisticUpdate: false
        )
        return .result()
    }
}
