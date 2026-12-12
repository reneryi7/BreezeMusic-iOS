#if canImport(WidgetKit)
import AppIntents
import BreezeCore
import SwiftUI
import WidgetKit

// MARK: - iOS 18+ Control Center Widgets (Strictly Guarded for iOS 17 Compatibility)

/// Control Center & Lock Screen quick action to launch BreezeMusic Audio Recognition immediately.
@available(iOS 18.0, *)
struct BreezeRecognizeControlWidget: ControlWidget {
    static let kind: String = "com.concept.music.ios.control.recognize"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: BreezeOpenRecognizeIntent()) {
                Label("听歌识曲", systemImage: "waveform.and.magnifyingglass")
            }
        }
        .displayName("微风听歌识曲")
        .description("下拉控制中心或通过操作按钮一键开启免登录听歌识曲。")
    }
}

/// Control Center quick toggle for BreezeMusic playback.
@available(iOS 18.0, *)
struct BreezePlayPauseControlWidget: ControlWidget {
    static let kind: String = "com.concept.music.ios.control.playpause"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: BreezeTogglePlayIntent()) {
                Label("微风播停", systemImage: "playpause.fill")
            }
        }
        .displayName("微风播放控制")
        .description("从控制中心快速播放或暂停微风音乐。")
    }
}
#endif
