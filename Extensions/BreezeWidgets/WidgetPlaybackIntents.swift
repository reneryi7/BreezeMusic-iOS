import AppIntents
import BreezeCore
import Foundation
import WidgetKit

// MARK: - Widget Configuration Enums (Long-Press Home Screen Customization)

/// Visual style override selectable directly from the iOS Home Screen widget editor.
enum BreezeWidgetStyleOption: String, AppEnum {
    case followApp
    case liquidEditorial
    case watercolorGallery

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "小组件视觉风格")
    }

    static var caseDisplayRepresentations: [BreezeWidgetStyleOption: DisplayRepresentation] {
        [
            .followApp: DisplayRepresentation(title: "跟随小组件工坊"),
            .liquidEditorial: DisplayRepresentation(title: "液态杂志", subtitle: "全出血海报 · 流体柔雾玻璃"),
            .watercolorGallery: DisplayRepresentation(title: "轻盈水彩画廊", subtitle: "宣纸云团 · 倾角明信片叠卡")
        ]
    }
}

/// Curated 5-preset palette selector matching BreezeMusic Widget Studio.
enum BreezeWidgetPresetOption: String, AppEnum {
    case followApp
    case frostEditorial
    case midnightPoster
    case paperGallery
    case mistTranslucent
    case sunsetPostcard

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "精选配色预设")
    }

    static var caseDisplayRepresentations: [BreezeWidgetPresetOption: DisplayRepresentation] {
        [
            .followApp: DisplayRepresentation(title: "跟随应用默认"),
            .frostEditorial: DisplayRepresentation(title: "冰雾杂志", subtitle: "跟随系统 · 动态取色"),
            .midnightPoster: DisplayRepresentation(title: "暗夜海报", subtitle: "深邃丝绒 · 高对比"),
            .paperGallery: DisplayRepresentation(title: "宣纸水彩", subtitle: "浅色桌搭 · 明信片"),
            .mistTranslucent: DisplayRepresentation(title: "清透浮雾", subtitle: "轻盈透壁纸 · 极简"),
            .sunsetPostcard: DisplayRepresentation(title: "晚霞诗笺", subtitle: "暖调水彩 · 暗夜墨韵")
        ]
    }

    var presetId: String? {
        switch self {
        case .followApp: return nil
        case .frostEditorial: return "frost_editorial"
        case .midnightPoster: return "midnight_poster"
        case .paperGallery: return "paper_gallery"
        case .mistTranslucent: return "mist_translucent"
        case .sunsetPostcard: return "sunset_postcard"
        }
    }
}

enum BreezeWidgetTriStateOption: String, AppEnum {
    case followApp
    case enabled
    case disabled

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "显示选项")
    }

    static var caseDisplayRepresentations: [BreezeWidgetTriStateOption: DisplayRepresentation] {
        [
            .followApp: DisplayRepresentation(title: "跟随应用设置"),
            .enabled: DisplayRepresentation(title: "开启"),
            .disabled: DisplayRepresentation(title: "关闭")
        ]
    }
}

// MARK: - Widget Configuration Intent

/// Allows users to long-press any BreezeMusic Home Screen widget to customize style,
/// curated presets, and lyrics visibility independently per widget instance.
struct BreezeWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "微风音乐小组件样式"
    static var description = IntentDescription("自定义当前小组件的视觉风格、精选预设与歌词展示。")

    @Parameter(title: "精选预设", default: .followApp)
    var preset: BreezeWidgetPresetOption

    @Parameter(title: "视觉风格", default: .followApp)
    var style: BreezeWidgetStyleOption

    @Parameter(title: "显示实时歌词", default: .followApp)
    var showLyric: BreezeWidgetTriStateOption

    @Parameter(title: "显示音质徽标", default: .followApp)
    var showQualityBadge: BreezeWidgetTriStateOption

    init() {}

    init(
        preset: BreezeWidgetPresetOption = .followApp,
        style: BreezeWidgetStyleOption = .followApp,
        showLyric: BreezeWidgetTriStateOption = .followApp,
        showQualityBadge: BreezeWidgetTriStateOption = .followApp
    ) {
        self.preset = preset
        self.style = style
        self.showLyric = showLyric
        self.showQualityBadge = showQualityBadge
    }

    /// Merges per-widget AppIntent overrides on top of the shared App Group studio config.
    func resolveEffectiveConfig(baseConfig: BreezeWidgetConfig) -> BreezeWidgetConfig {
        var resolved = baseConfig

        if let presetId = preset.presetId,
           let matched = BreezeWidgetPreset.allPresets.first(where: { $0.id == presetId }) {
            resolved = matched.config
        }

        switch style {
        case .followApp:
            break
        case .liquidEditorial:
            resolved.style = .liquidEditorial
        case .watercolorGallery:
            resolved.style = .watercolorGallery
        }

        switch showLyric {
        case .followApp:
            break
        case .enabled:
            resolved.showLyric = true
        case .disabled:
            resolved.showLyric = false
        }

        switch showQualityBadge {
        case .followApp:
            break
        case .enabled:
            resolved.showQualityBadge = true
        case .disabled:
            resolved.showQualityBadge = false
        }

        return resolved
    }
}
