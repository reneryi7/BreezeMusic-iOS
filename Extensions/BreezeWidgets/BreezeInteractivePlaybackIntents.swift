import AppIntents
import BreezeCore
import Foundation
import WidgetKit

// MARK: - Interactive Playback & Shortcut Intents (Shared Between Main App & Widget Extension)

/// Shared interactive intents invoked from Home Screen Widgets, Lock Screen Widgets,
/// iOS 18 Control Center controls, and Dynamic Island / Lock Screen Live Activities.
/// Compiled into both `BreezeMusic` and `BreezeWidgets` so `AudioPlaybackIntent` actions
/// execute reliably in the main application process on iOS 17+.

struct BreezeTogglePlayIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "小组件播放或暂停"
    static var description = IntentDescription("从小组件或灵动岛切换微风音乐的播放与暂停状态。")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        BreezeAppGroupBridge.shared.enqueueWidgetCommand(.playPause, source: "widget_intent")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct BreezeNextTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "小组件下一首"
    static var description = IntentDescription("从小组件或灵动岛切换到微风音乐队列中的下一首歌曲。")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        BreezeAppGroupBridge.shared.enqueueWidgetCommand(.next, source: "widget_intent")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct BreezePreviousTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "小组件上一首"
    static var description = IntentDescription("从小组件或灵动岛切换到微风音乐队列中的上一首歌曲。")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        BreezeAppGroupBridge.shared.enqueueWidgetCommand(.previous, source: "widget_intent")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct BreezeToggleFavoriteIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "小组件收藏歌曲"
    static var description = IntentDescription("从小组件或灵动岛切换当前播放曲目的红心收藏状态。")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        BreezeAppGroupBridge.shared.enqueueWidgetCommand(.toggleFavorite, source: "widget_intent")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct BreezeCyclePlayModeIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "小组件切换播放模式"
    static var description = IntentDescription("在列表循环、单曲循环与随机播放间切换。")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        BreezeAppGroupBridge.shared.enqueueWidgetCommand(.cycleMode, source: "widget_intent")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct BreezeOpenRecognizeIntent: AppIntent {
    static var title: LocalizedStringResource = "小组件听歌识曲"
    static var description = IntentDescription("立即打开微风音乐并启动端侧听歌识曲。")
    static var openAppWhenRun: Bool = true
    static var isDiscoverable: Bool = false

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
