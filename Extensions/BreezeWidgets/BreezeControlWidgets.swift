#if canImport(WidgetKit)
import AppIntents
import BreezeCore
import BreezeDesignSystem
import SwiftUI
import WidgetKit

// MARK: - iOS 18+ Control Center Widgets (Strictly Guarded for iOS 17 Compatibility)

/// Control Center & Lock Screen quick action to launch BreezeMusic Audio Recognition immediately.
@available(iOS 18.0, *)
struct BreezeRecognizeControlWidget: ControlWidget {
    static let kind: String = "com.concept.music.ios.control.recognize"

    var body: some ControlWidgetConfiguration {
        let isEnglish = BreezeLanguageManager.readSharedLanguageMode().resolveIsEnglish()
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: BreezeOpenRecognizeIntent()) {
                Label(
                    breezeText("听歌识曲", "Identify Song", isEnglish: isEnglish),
                    systemImage: "waveform.and.magnifyingglass"
                )
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: breezeText("微风听歌识曲", "Breeze Song ID", isEnglish: isEnglish)))
        .description(LocalizedStringResource(stringLiteral: breezeText("下拉控制中心或通过操作按钮一键开启免登录听歌识曲。", "Launch instant login-free audio recognition from Control Center.", isEnglish: isEnglish)))
    }
}

/// Control Center quick toggle for BreezeMusic playback.
@available(iOS 18.0, *)
struct BreezePlayPauseControlWidget: ControlWidget {
    static let kind: String = "com.concept.music.ios.control.playpause"

    var body: some ControlWidgetConfiguration {
        let isEnglish = BreezeLanguageManager.readSharedLanguageMode().resolveIsEnglish()
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: BreezeTogglePlayIntent()) {
                Label(
                    breezeText("微风播停", "Play / Pause", isEnglish: isEnglish),
                    systemImage: "playpause.fill"
                )
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: breezeText("微风播放控制", "Breeze Play / Pause", isEnglish: isEnglish)))
        .description(LocalizedStringResource(stringLiteral: breezeText("从控制中心快速播放或暂停微风音乐。", "Quickly play or pause BreezeMusic from Control Center.", isEnglish: isEnglish)))
    }
}
#endif
