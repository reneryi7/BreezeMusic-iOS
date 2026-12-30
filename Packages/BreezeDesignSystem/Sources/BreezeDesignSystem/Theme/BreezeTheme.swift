import Foundation
import Observation
import SwiftUI
import BreezeCore

// MARK: - Theme Mode, Cover Style & Player Background Style

/// Top-level visual theme mode for BreezeMusic-iOS.
public enum BreezeThemeMode: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case darkAbyss = "DARK_ABYSS_BLUE"
    case lightWatercolor = "LIGHT_WATERCOLOR"
    case followSystem = "SYSTEM"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .darkAbyss: return "幽邃微蓝"
        case .lightWatercolor: return "水彩浸润"
        case .followSystem: return "跟随系统"
        }
    }

    public var subtitle: String {
        switch self {
        case .darkAbyss: return "深海暗夜基底，透出静谧微蓝光感"
        case .lightWatercolor: return "清透水彩晕染，纯白圆润悬浮卡片"
        case .followSystem: return "随系统日夜模式自动切换深浅主题"
        }
    }

    /// SwiftUI preferred color scheme override (`nil` delegates to iOS system appearance).
    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .darkAbyss: return .dark
        case .lightWatercolor: return .light
        case .followSystem: return nil
        }
    }

    /// Resolves whether dark mode is currently active given the host system color scheme.
    public func resolveIsDark(systemColorScheme: ColorScheme) -> Bool {
        switch self {
        case .darkAbyss: return true
        case .lightWatercolor: return false
        case .followSystem: return systemColorScheme == .dark
        }
    }

    /// Maps the app theme mode into the shared WidgetKit theme enum in `BreezeCore`.
    public var widgetThemeMode: BreezeWidgetThemeMode {
        switch self {
        case .darkAbyss: return .darkAbyss
        case .lightWatercolor: return .lightWatercolor
        case .followSystem: return .followSystem
        }
    }
}

/// Now-playing stage cover presentation style.
public enum CoverStyle: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case vinyl = "VINYL"
    case square = "SQUARE"
    case immersive = "IMMERSIVE"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .vinyl: return "黑胶封面"
        case .square: return "圆角方形"
        case .immersive: return "沉浸渐变"
        }
    }

    public var subtitle: String {
        switch self {
        case .vinyl: return "精密 S 臂唱机与丝滑黑胶转速"
        case .square: return "2.5D 棱镜流光倒角专辑方封"
        case .immersive: return "无界弥散大封面与自然边缘融色"
        }
    }
}

/// Now-playing full-screen ambient background visual style.
public enum PlayerBackgroundStyle: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case coverBlur = "COVER_BLUR"
    case fluidAurora = "FLUID_AURORA"
    case rhythmHalo = "RHYTHM_HALO"
    case nightStardust = "NIGHT_STARDUST"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .coverBlur: return "封面虚化"
        case .fluidAurora: return "流体极光"
        case .rhythmHalo: return "律动光晕"
        case .nightStardust: return "暗夜星尘"
        }
    }

    public var englishLabel: String {
        switch self {
        case .coverBlur: return "Cover Blur"
        case .fluidAurora: return "Fluid Aurora"
        case .rhythmHalo: return "Rhythm Halo"
        case .nightStardust: return "Starlight"
        }
    }

    public var subtitle: String {
        switch self {
        case .coverBlur: return "柔和色彩弥散"
        case .fluidAurora: return "动态多核流光"
        case .rhythmHalo: return "光环声浪律动"
        case .nightStardust: return "深邃微光星云"
        }
    }

    /// Parses persisted raw values including Android legacy `STARLIGHT_NEBULA`.
    public static func fromPersisted(_ raw: String?) -> PlayerBackgroundStyle {
        guard let raw else { return .fluidAurora }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "COVER_BLUR": return .coverBlur
        case "FLUID_AURORA": return .fluidAurora
        case "RHYTHM_HALO": return .rhythmHalo
        case "NIGHT_STARDUST", "STARLIGHT_NEBULA": return .nightStardust
        default: return .fluidAurora
        }
    }
}

// MARK: - Corner Radii & Shapes

/// Rounded geometric corner tokens matching BreezeMusic's soft tactile silhouette.
public enum BreezeCornerRadius: Sendable {
    public static let extraSmall: CGFloat = 10
    public static let small: CGFloat = 16
    public static let medium: CGFloat = 22
    public static let large: CGFloat = 26
    public static let extraLarge: CGFloat = 32
    public static let coverSquare: CGFloat = 28
}

// MARK: - BreezeShadowTier (Centralized Adaptive Soft Shadow Tokens)

/// Unified three-tier + docked bar soft elevation shadow system calibrated for Dark Abyss & Light Watercolor.
public enum BreezeShadowTier: String, Hashable, CaseIterable, Sendable {
    /// Subtle grounding shadow for content cards & grouped sections (virtually flat in Dark Abyss).
    case subtleCard
    /// Elevated layered shadow for floating capsules (MiniPlayerBar, floating Tab Bar, scroll-to-top).
    case floatingCapsule
    /// Deeper ambient shadow for popovers, menus, and detached floating panels.
    case elevatedOverlay
    /// Soft upward separation shadow for bottom-docked surfaces.
    case dockedBar
}

private struct BreezeShadowModifier: ViewModifier {
    @Environment(\.breezeIsDarkTheme) private var isDark
    let tier: BreezeShadowTier
    let tint: SRGBColor?

    func body(content: Content) -> some View {
        switch tier {
        case .subtleCard:
            content
                .shadow(
                    color: isDark ? .clear : Color(rgbHex: 0x0F1D33, alpha: 0.055),
                    radius: 12,
                    x: 0,
                    y: 4
                )
        case .floatingCapsule:
            content
                .shadow(
                    color: isDark
                        ? Color.black.opacity(0.34)
                        : Color(rgbHex: 0x0F1D33, alpha: 0.11),
                    radius: isDark ? 18 : 15,
                    x: 0,
                    y: isDark ? 8 : 6
                )
                .shadow(
                    color: isDark
                        ? (tint?.withAlpha(0.11).swiftUIColor ?? Color.black.opacity(0.18))
                        : Color(rgbHex: 0x0F1D33, alpha: 0.045),
                    radius: 4,
                    x: 0,
                    y: 2
                )
        case .elevatedOverlay:
            content
                .shadow(
                    color: isDark
                        ? Color.black.opacity(0.44)
                        : Color(rgbHex: 0x0F1D33, alpha: 0.14),
                    radius: isDark ? 24 : 20,
                    x: 0,
                    y: isDark ? 12 : 8
                )
                .shadow(
                    color: isDark
                        ? Color.black.opacity(0.24)
                        : Color(rgbHex: 0x0F1D33, alpha: 0.05),
                    radius: 5,
                    x: 0,
                    y: 2
                )
        case .dockedBar:
            content
                .shadow(
                    color: isDark
                        ? Color.black.opacity(0.26)
                        : Color(rgbHex: 0x0F1D33, alpha: 0.06),
                    radius: 10,
                    x: 0,
                    y: -2
                )
        }
    }
}

public extension View {
    /// Applies a centralized adaptive BreezeMusic soft shadow tier.
    func breezeShadow(_ tier: BreezeShadowTier, tint: SRGBColor? = nil) -> some View {
        modifier(BreezeShadowModifier(tier: tier, tint: tint))
    }
}

// MARK: - BreezeColorPalette

/// Complete semantic dark ("幽邃微蓝") and light ("水彩浸润") color palette.
/// All slots are backed by `SRGBColor` for deterministic WCAG math & OKLab interpolation,
/// with zero-overhead SwiftUI `Color` accessors.
public struct BreezeColorPalette: Hashable, Sendable {
    public let isDark: Bool

    // Brand & multi-color dopamine / watercolor accents
    public let brandPrimarySRGB: SRGBColor
    public let brandPrimaryDarkSRGB: SRGBColor
    public let brandPrimaryContainerSRGB: SRGBColor
    public let onBrandPrimaryContainerSRGB: SRGBColor
    public let brandSecondarySRGB: SRGBColor
    public let brandSecondaryContainerSRGB: SRGBColor
    public let onBrandSecondaryContainerSRGB: SRGBColor

    public let cyanAccentSRGB: SRGBColor
    public let mintAccentSRGB: SRGBColor
    public let coralAccentSRGB: SRGBColor
    public let violetAccentSRGB: SRGBColor
    public let violetDarkSRGB: SRGBColor
    public let roseAccentSRGB: SRGBColor
    public let amberAccentSRGB: SRGBColor
    public let vipGoldSRGB: SRGBColor

    // Surface hierarchy
    public let backgroundSRGB: SRGBColor
    public let surfaceSRGB: SRGBColor
    public let surfaceVariantSRGB: SRGBColor
    public let surfaceLowestSRGB: SRGBColor
    public let surfaceLowSRGB: SRGBColor
    public let cardSurfaceSRGB: SRGBColor
    public let elevatedCardSurfaceSRGB: SRGBColor
    public let surfaceHighestSRGB: SRGBColor
    public let sheetSurfaceSRGB: SRGBColor

    // Stage ambient washes (Abyssal Blue Glow / Watercolor Paper Washes)
    public let stageGlowPrimarySRGB: SRGBColor
    public let stageGlowSecondarySRGB: SRGBColor
    public let stageGlowTertiarySRGB: SRGBColor
    public let watercolorPeachSRGB: SRGBColor

    // Typography & hairlines
    public let textPrimarySRGB: SRGBColor
    public let textSecondarySRGB: SRGBColor
    public let textTertiarySRGB: SRGBColor
    public let dividerSRGB: SRGBColor
    public let outlineSRGB: SRGBColor
    public let outlineVariantSRGB: SRGBColor

    // MARK: - SwiftUI Color Convenience Properties

    public var brandPrimary: Color { brandPrimarySRGB.swiftUIColor }
    public var brandPrimaryDark: Color { brandPrimaryDarkSRGB.swiftUIColor }
    public var brandPrimaryContainer: Color { brandPrimaryContainerSRGB.swiftUIColor }
    public var onBrandPrimaryContainer: Color { onBrandPrimaryContainerSRGB.swiftUIColor }
    public var brandSecondary: Color { brandSecondarySRGB.swiftUIColor }
    public var brandSecondaryContainer: Color { brandSecondaryContainerSRGB.swiftUIColor }
    public var onBrandSecondaryContainer: Color { onBrandSecondaryContainerSRGB.swiftUIColor }

    public var cyanAccent: Color { cyanAccentSRGB.swiftUIColor }
    public var mintAccent: Color { mintAccentSRGB.swiftUIColor }
    public var coralAccent: Color { coralAccentSRGB.swiftUIColor }
    public var violetAccent: Color { violetAccentSRGB.swiftUIColor }
    public var violetDark: Color { violetDarkSRGB.swiftUIColor }
    public var roseAccent: Color { roseAccentSRGB.swiftUIColor }
    public var amberAccent: Color { amberAccentSRGB.swiftUIColor }
    public var vipGold: Color { vipGoldSRGB.swiftUIColor }

    public var background: Color { backgroundSRGB.swiftUIColor }
    public var surface: Color { surfaceSRGB.swiftUIColor }
    public var surfaceVariant: Color { surfaceVariantSRGB.swiftUIColor }
    public var surfaceLowest: Color { surfaceLowestSRGB.swiftUIColor }
    public var surfaceLow: Color { surfaceLowSRGB.swiftUIColor }
    public var cardSurface: Color { cardSurfaceSRGB.swiftUIColor }
    public var elevatedCardSurface: Color { elevatedCardSurfaceSRGB.swiftUIColor }
    public var surfaceHighest: Color { surfaceHighestSRGB.swiftUIColor }
    public var sheetSurface: Color { sheetSurfaceSRGB.swiftUIColor }

    public var stageGlowPrimary: Color { stageGlowPrimarySRGB.swiftUIColor }
    public var stageGlowSecondary: Color { stageGlowSecondarySRGB.swiftUIColor }
    public var stageGlowTertiary: Color { stageGlowTertiarySRGB.swiftUIColor }
    public var watercolorPeach: Color { watercolorPeachSRGB.swiftUIColor }

    public var textPrimary: Color { textPrimarySRGB.swiftUIColor }
    public var textSecondary: Color { textSecondarySRGB.swiftUIColor }
    public var textTertiary: Color { textTertiarySRGB.swiftUIColor }
    public var divider: Color { dividerSRGB.swiftUIColor }
    public var outline: Color { outlineSRGB.swiftUIColor }
    public var outlineVariant: Color { outlineVariantSRGB.swiftUIColor }

    // MARK: - Canonical Presets

    /// 幽邃微蓝深色色系（Deep Abyssal Blue-Slate Dark Palette）
    public static let darkAbyss = BreezeColorPalette(
        isDark: true,
        brandPrimarySRGB: SRGBColor(rgbHex: 0x2B8CFF),
        brandPrimaryDarkSRGB: SRGBColor(rgbHex: 0x1B66CC),
        brandPrimaryContainerSRGB: SRGBColor(rgbHex: 0x16325B),
        onBrandPrimaryContainerSRGB: SRGBColor(rgbHex: 0xD8EAFF),
        brandSecondarySRGB: SRGBColor(rgbHex: 0x00C4A7),
        brandSecondaryContainerSRGB: SRGBColor(rgbHex: 0x172D3E),
        onBrandSecondaryContainerSRGB: SRGBColor(rgbHex: 0xDCEBFA),
        cyanAccentSRGB: SRGBColor(rgbHex: 0x00C4A7),
        mintAccentSRGB: SRGBColor(rgbHex: 0x00B894),
        coralAccentSRGB: SRGBColor(rgbHex: 0xFF6B5B),
        violetAccentSRGB: SRGBColor(rgbHex: 0x6C5CE7),
        violetDarkSRGB: SRGBColor(rgbHex: 0x5341D6),
        roseAccentSRGB: SRGBColor(rgbHex: 0xFF6B8B),
        amberAccentSRGB: SRGBColor(rgbHex: 0xF59E0B),
        vipGoldSRGB: SRGBColor(rgbHex: 0xE5A93B),
        backgroundSRGB: SRGBColor(rgbHex: 0x0A0E17),
        surfaceSRGB: SRGBColor(rgbHex: 0x121926),
        surfaceVariantSRGB: SRGBColor(rgbHex: 0x1A2336),
        surfaceLowestSRGB: SRGBColor(rgbHex: 0x080C14),
        surfaceLowSRGB: SRGBColor(rgbHex: 0x111826),
        cardSurfaceSRGB: SRGBColor(rgbHex: 0x141C2B),
        elevatedCardSurfaceSRGB: SRGBColor(rgbHex: 0x1C263B),
        surfaceHighestSRGB: SRGBColor(rgbHex: 0x24314A),
        sheetSurfaceSRGB: SRGBColor(rgbHex: 0x111826),
        stageGlowPrimarySRGB: SRGBColor(rgbHex: 0x162844),
        stageGlowSecondarySRGB: SRGBColor(rgbHex: 0x102038),
        stageGlowTertiarySRGB: SRGBColor(rgbHex: 0x0A1526, alpha: 0.0),
        watercolorPeachSRGB: SRGBColor(rgbHex: 0xFFCCBC),
        textPrimarySRGB: SRGBColor(rgbHex: 0xEEF3FA),
        textSecondarySRGB: SRGBColor(rgbHex: 0x94A3B8),
        textTertiarySRGB: SRGBColor(rgbHex: 0x64748B),
        dividerSRGB: SRGBColor(rgbHex: 0xFFFFFF, alpha: 0.08),
        outlineSRGB: SRGBColor(rgbHex: 0x2D3B55),
        outlineVariantSRGB: SRGBColor(rgbHex: 0x1F2B40)
    )

    /// 水彩浸润浅色色系（Watercolor Wash Light Palette — WCAG AA calibrated accents）
    public static let lightWatercolor = BreezeColorPalette(
        isDark: false,
        brandPrimarySRGB: SRGBColor(rgbHex: 0x1A73E8),
        brandPrimaryDarkSRGB: SRGBColor(rgbHex: 0x1B66CC),
        brandPrimaryContainerSRGB: SRGBColor(rgbHex: 0xD8EAFF),
        onBrandPrimaryContainerSRGB: SRGBColor(rgbHex: 0x062958),
        brandSecondarySRGB: SRGBColor(rgbHex: 0x3B78A8),
        brandSecondaryContainerSRGB: SRGBColor(rgbHex: 0xDCEBFA),
        onBrandSecondaryContainerSRGB: SRGBColor(rgbHex: 0x0A2E4D),
        cyanAccentSRGB: SRGBColor(rgbHex: 0x00796B),
        mintAccentSRGB: SRGBColor(rgbHex: 0x00897B),
        coralAccentSRGB: SRGBColor(rgbHex: 0xD9483B),
        violetAccentSRGB: SRGBColor(rgbHex: 0x5B47D6),
        violetDarkSRGB: SRGBColor(rgbHex: 0x4735BA),
        roseAccentSRGB: SRGBColor(rgbHex: 0xD63B64),
        amberAccentSRGB: SRGBColor(rgbHex: 0xB45309),
        vipGoldSRGB: SRGBColor(rgbHex: 0xB87900),
        backgroundSRGB: SRGBColor(rgbHex: 0xF2F6FC),
        surfaceSRGB: SRGBColor(rgbHex: 0xFFFFFF),
        surfaceVariantSRGB: SRGBColor(rgbHex: 0xE6EFFA),
        surfaceLowestSRGB: SRGBColor(rgbHex: 0xFFFFFF),
        surfaceLowSRGB: SRGBColor(rgbHex: 0xF8FBFF),
        cardSurfaceSRGB: SRGBColor(argbHex: 0xF7FFFFFF),
        elevatedCardSurfaceSRGB: SRGBColor(rgbHex: 0xEBF3FC),
        surfaceHighestSRGB: SRGBColor(rgbHex: 0xDCE8F8),
        sheetSurfaceSRGB: SRGBColor(rgbHex: 0xF8FBFF),
        stageGlowPrimarySRGB: SRGBColor(rgbHex: 0x64B5F6),
        stageGlowSecondarySRGB: SRGBColor(rgbHex: 0xB39DDB),
        stageGlowTertiarySRGB: SRGBColor(rgbHex: 0x4DD0E1),
        watercolorPeachSRGB: SRGBColor(rgbHex: 0xFFCCBC),
        textPrimarySRGB: SRGBColor(rgbHex: 0x0F1D33),
        textSecondarySRGB: SRGBColor(rgbHex: 0x526580),
        textTertiarySRGB: SRGBColor(rgbHex: 0x6C7E98),
        dividerSRGB: SRGBColor(rgbHex: 0x2B8CFF, alpha: 0.10),
        outlineSRGB: SRGBColor(rgbHex: 0xCBD8EA),
        outlineVariantSRGB: SRGBColor(rgbHex: 0xDCE6F4)
    )

    public static func resolved(isDark: Bool) -> BreezeColorPalette {
        isDark ? .darkAbyss : .lightWatercolor
    }
}

// MARK: - BreezeTypography (SF Pro + Dynamic Type + Tabular Digits)

/// Semantic text styles aligned with BreezeMusic's 15-level typographic hierarchy,
/// dynamically scaling with iOS Dynamic Type (`UIFontMetrics` via `Font.TextStyle`).
public enum BreezeTextStyle: String, CaseIterable, Sendable {
    case displayLarge
    case displayMedium
    case displaySmall
    case headlineLarge
    case headlineMedium
    case headlineSmall
    case titleLarge
    case titleMedium
    case titleSmall
    case bodyLarge
    case bodyMedium
    case bodySmall
    case labelLarge
    case labelMedium
    case labelSmall

    public var basePointSize: CGFloat {
        switch self {
        case .displayLarge: return 42
        case .displayMedium: return 36
        case .displaySmall: return 32
        case .headlineLarge: return 28
        case .headlineMedium: return 22
        case .headlineSmall: return 20
        case .titleLarge: return 18
        case .titleMedium: return 15
        case .titleSmall: return 14
        case .bodyLarge: return 14
        case .bodyMedium: return 13
        case .bodySmall: return 12
        case .labelLarge: return 13
        case .labelMedium: return 12
        case .labelSmall: return 11
        }
    }

    public var weight: Font.Weight {
        switch self {
        case .displayLarge: return .black
        case .displayMedium, .displaySmall, .headlineLarge, .headlineMedium, .headlineSmall:
            return .bold
        case .titleLarge, .labelLarge:
            return .semibold
        case .titleMedium, .titleSmall, .labelMedium, .labelSmall:
            return .medium
        case .bodyLarge, .bodyMedium, .bodySmall:
            return .regular
        }
    }

    public var relativeTextStyle: Font.TextStyle {
        switch self {
        case .displayLarge, .displayMedium, .displaySmall: return .largeTitle
        case .headlineLarge: return .title
        case .headlineMedium: return .title2
        case .headlineSmall: return .title3
        case .titleLarge: return .headline
        case .titleMedium, .titleSmall: return .subheadline
        case .bodyLarge: return .body
        case .bodyMedium: return .callout
        case .bodySmall: return .footnote
        case .labelLarge: return .subheadline
        case .labelMedium: return .caption
        case .labelSmall: return .caption2
        }
    }

    public var lineSpacing: CGFloat {
        switch self {
        case .displayLarge, .displayMedium, .displaySmall: return 4
        case .headlineLarge: return 5
        case .headlineMedium, .headlineSmall, .titleLarge: return 3.5
        case .titleMedium, .titleSmall, .bodyLarge, .bodyMedium: return 3
        case .bodySmall, .labelLarge, .labelMedium: return 2
        case .labelSmall: return 1.5
        }
    }
}

/// System SF Pro typography tokens supporting Dynamic Type & tabular monospaced digits.
public enum BreezeTypography: Sendable {
    public static func font(
        _ style: BreezeTextStyle,
        design: Font.Design = .default,
        monospacedDigits: Bool = true
    ) -> Font {
        let base = Font.system(size: style.basePointSize, weight: style.weight, design: design)
        return monospacedDigits ? base.monospacedDigit() : base
    }

    /// Fixed-anchor scaled font using `@ScaledMetric` point size for pixel-accurate editorial titles & timestamps.
    public static func scaledFont(
        pointSize: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default,
        monospacedDigits: Bool = true
    ) -> Font {
        let base = Font.system(size: pointSize, weight: weight, design: design)
        return monospacedDigits ? base.monospacedDigit() : base
    }

    public static let displayLarge: Font = font(.displayLarge)
    public static let displayMedium: Font = font(.displayMedium)
    public static let displaySmall: Font = font(.displaySmall)
    public static let headlineLarge: Font = font(.headlineLarge)
    public static let headlineMedium: Font = font(.headlineMedium)
    public static let headlineSmall: Font = font(.headlineSmall)
    public static let titleLarge: Font = font(.titleLarge)
    public static let titleMedium: Font = font(.titleMedium)
    public static let titleSmall: Font = font(.titleSmall)
    public static let bodyLarge: Font = font(.bodyLarge)
    public static let bodyMedium: Font = font(.bodyMedium)
    public static let bodySmall: Font = font(.bodySmall)
    public static let labelLarge: Font = font(.labelLarge)
    public static let labelMedium: Font = font(.labelMedium)
    public static let labelSmall: Font = font(.labelSmall)
}

private struct BreezeTypographyModifier: ViewModifier {
    let style: BreezeTextStyle
    let design: Font.Design
    let monospacedDigits: Bool

    @ScaledMetric private var scaledSize: CGFloat

    init(style: BreezeTextStyle, design: Font.Design, monospacedDigits: Bool) {
        self.style = style
        self.design = design
        self.monospacedDigits = monospacedDigits
        _scaledSize = ScaledMetric(wrappedValue: style.basePointSize, relativeTo: style.relativeTextStyle)
    }

    func body(content: Content) -> some View {
        let font = BreezeTypography.scaledFont(
            pointSize: scaledSize,
            weight: style.weight,
            design: design,
            monospacedDigits: monospacedDigits
        )
        return content
            .font(font)
            .lineSpacing(style.lineSpacing)
    }
}

public extension View {
    /// Applies a BreezeMusic Dynamic Type typography style with optional monospaced digits.
    func breezeFont(
        _ style: BreezeTextStyle,
        design: Font.Design = .default,
        monospacedDigits: Bool = true
    ) -> some View {
        modifier(BreezeTypographyModifier(style: style, design: design, monospacedDigits: monospacedDigits))
    }
}

// MARK: - BreezeThemeManager (@Observable @MainActor)

/// Centralized, App-Group-persisted visual preference manager shared across the main app and WidgetKit.
/// Extension-safe: avoids app-only singleton APIs so this target compiles cleanly with `APPLICATION_EXTENSION_API_ONLY = YES`.
@Observable
@MainActor
public final class BreezeThemeManager {
    public enum StorageKey {
        public static let themeMode = "breeze_theme_mode"
        public static let dynamicCoverColor = "breeze_dynamic_cover_color"
        public static let coverStyle = "breeze_player_cover_style"
        public static let playerBackgroundStyle = "breeze_player_background_style"
        public static let landscapeCoverStyle = "breeze_player_landscape_cover_style"
        public static let landscapeBackgroundStyle = "breeze_player_landscape_background_style"
        public static let landscapeImmersiveBackgroundStyle = "breeze_player_landscape_immersive_bg_style"
        public static let keepScreenAwake = "breeze_keep_screen_awake"
    }

    public static let shared = BreezeThemeManager()

    @ObservationIgnored
    private let defaults: UserDefaults

    /// Optional host callback invoked when theme preferences change (e.g., to reload WidgetKit timelines).
    @ObservationIgnored
    public var onThemeChangedForWidgets: (@MainActor () -> Void)?

    /// Optional host callback invoked when `keepScreenAwake` toggles (main app wires this to its idle-timer policy).
    @ObservationIgnored
    public var onKeepScreenAwakeChanged: (@MainActor (Bool) -> Void)?

    public var themeMode: BreezeThemeMode {
        didSet {
            guard oldValue != themeMode else { return }
            defaults.set(themeMode.rawValue, forKey: StorageKey.themeMode)
            onThemeChangedForWidgets?()
        }
    }

    public var dynamicCoverColorEnabled: Bool {
        didSet {
            guard oldValue != dynamicCoverColorEnabled else { return }
            defaults.set(dynamicCoverColorEnabled, forKey: StorageKey.dynamicCoverColor)
            onThemeChangedForWidgets?()
        }
    }

    public var coverStyle: CoverStyle {
        didSet {
            guard oldValue != coverStyle else { return }
            defaults.set(coverStyle.rawValue, forKey: StorageKey.coverStyle)
        }
    }

    public var playerBackgroundStyle: PlayerBackgroundStyle {
        didSet {
            guard oldValue != playerBackgroundStyle else { return }
            defaults.set(playerBackgroundStyle.rawValue, forKey: StorageKey.playerBackgroundStyle)
        }
    }

    /// Independent persisted cover style for landscape / iPad dual-pane player stage (`.vinyl` or `.square`).
    public var landscapeCoverStyle: CoverStyle {
        didSet {
            let sanitized: CoverStyle = (landscapeCoverStyle == .square) ? .square : .vinyl
            if landscapeCoverStyle != sanitized {
                landscapeCoverStyle = sanitized
                return
            }
            guard oldValue != landscapeCoverStyle else { return }
            defaults.set(landscapeCoverStyle.rawValue, forKey: StorageKey.landscapeCoverStyle)
        }
    }

    /// Independent persisted ambient background style for landscape / iPad dual-pane player stage.
    public var landscapeBackgroundStyle: PlayerBackgroundStyle {
        didSet {
            guard oldValue != landscapeBackgroundStyle else { return }
            defaults.set(landscapeBackgroundStyle.rawValue, forKey: StorageKey.landscapeBackgroundStyle)
        }
    }

    /// Optional landscape background override when portrait is `.immersive` (`nil` = Cover Mist Veil).
    public var landscapeImmersiveBackgroundStyle: PlayerBackgroundStyle? {
        didSet {
            guard oldValue != landscapeImmersiveBackgroundStyle else { return }
            if let landscapeImmersiveBackgroundStyle {
                defaults.set(landscapeImmersiveBackgroundStyle.rawValue, forKey: StorageKey.landscapeImmersiveBackgroundStyle)
            } else {
                defaults.removeObject(forKey: StorageKey.landscapeImmersiveBackgroundStyle)
            }
        }
    }

    public var keepScreenAwake: Bool {
        didSet {
            guard oldValue != keepScreenAwake else { return }
            defaults.set(keepScreenAwake, forKey: StorageKey.keepScreenAwake)
            onKeepScreenAwakeChanged?(keepScreenAwake)
        }
    }

    private nonisolated static func resolveSharedOrStandardDefaults(custom: UserDefaults?) -> UserDefaults {
        if let custom {
            return custom
        }
        let groupID = BreezeBuildInfo.resolvedAppGroupIdentifier()
        if AtomicFileStore.resolveAppGroupContainerURL(identifier: groupID) != nil,
           let shared = UserDefaults(suiteName: groupID) {
            return shared
        }
        return .standard
    }

    public init(userDefaults: UserDefaults? = nil) {
        let store = Self.resolveSharedOrStandardDefaults(custom: userDefaults)
        self.defaults = store

        if let rawTheme = store.string(forKey: StorageKey.themeMode),
           let parsedTheme = BreezeThemeMode(rawValue: rawTheme) {
            self.themeMode = parsedTheme
        } else {
            self.themeMode = .darkAbyss
        }

        if store.object(forKey: StorageKey.dynamicCoverColor) != nil {
            self.dynamicCoverColorEnabled = store.bool(forKey: StorageKey.dynamicCoverColor)
        } else {
            self.dynamicCoverColorEnabled = true
        }

        if let rawCover = store.string(forKey: StorageKey.coverStyle),
           let parsedCover = CoverStyle(rawValue: rawCover) {
            self.coverStyle = parsedCover
        } else {
            self.coverStyle = .vinyl
        }

        if let rawBg = store.string(forKey: StorageKey.playerBackgroundStyle) {
            self.playerBackgroundStyle = PlayerBackgroundStyle.fromPersisted(rawBg)
        } else {
            self.playerBackgroundStyle = .fluidAurora
        }

        if let rawLandCover = store.string(forKey: StorageKey.landscapeCoverStyle),
           let parsedLandCover = CoverStyle(rawValue: rawLandCover),
           parsedLandCover == .vinyl || parsedLandCover == .square {
            self.landscapeCoverStyle = parsedLandCover
        } else {
            self.landscapeCoverStyle = (self.coverStyle == .square) ? .square : .vinyl
        }

        if let rawLandBg = store.string(forKey: StorageKey.landscapeBackgroundStyle) {
            self.landscapeBackgroundStyle = PlayerBackgroundStyle.fromPersisted(rawLandBg)
        } else {
            self.landscapeBackgroundStyle = self.playerBackgroundStyle
        }

        if let rawLandImmBg = store.string(forKey: StorageKey.landscapeImmersiveBackgroundStyle),
           !rawLandImmBg.isEmpty {
            self.landscapeImmersiveBackgroundStyle = PlayerBackgroundStyle.fromPersisted(rawLandImmBg)
        } else {
            self.landscapeImmersiveBackgroundStyle = nil
        }

        self.keepScreenAwake = store.bool(forKey: StorageKey.keepScreenAwake)
    }

    /// Resolves the active `BreezeColorPalette` given the current SwiftUI system color scheme.
    public func resolvedPalette(systemColorScheme: ColorScheme) -> BreezeColorPalette {
        BreezeColorPalette.resolved(isDark: themeMode.resolveIsDark(systemColorScheme: systemColorScheme))
    }

    /// Reads the persisted `BreezeThemeMode` synchronously from App Group storage (for WidgetKit extensions).
    public nonisolated static func readSharedThemeMode(userDefaults: UserDefaults? = nil) -> BreezeThemeMode {
        let store = resolveSharedOrStandardDefaults(custom: userDefaults)
        guard let raw = store.string(forKey: StorageKey.themeMode),
              let parsed = BreezeThemeMode(rawValue: raw) else {
            return .darkAbyss
        }
        return parsed
    }

    /// Reads the persisted dynamic cover color toggle synchronously from App Group storage (for WidgetKit extensions).
    public nonisolated static func readSharedDynamicCoverColorEnabled(userDefaults: UserDefaults? = nil) -> Bool {
        let store = resolveSharedOrStandardDefaults(custom: userDefaults)
        guard store.object(forKey: StorageKey.dynamicCoverColor) != nil else {
            return true
        }
        return store.bool(forKey: StorageKey.dynamicCoverColor)
    }
}

// MARK: - Global Stage Background Canvas

/// Full-bleed atmospheric stage canvas for top-level pages (Deep Abyssal Blue / Enriched Watercolor Wash).
public struct BreezeStageBackground<Content: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    private let content: () -> Content

    public init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    public var body: some View {
        ZStack {
            BreezeStageBackdropCanvas(palette: palette)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            content()
        }
    }
}

/// Shared atmospheric backdrop renderer used by both `BreezeStageBackground` and `BreezeSeamlessTopBar`
/// so scrolled top navigation slices match the underlying stage pixel-for-pixel with zero darkening band.
public struct BreezeStageBackdropCanvas: View {
    public let palette: BreezeColorPalette

    public init(palette: BreezeColorPalette) {
        self.palette = palette
    }

    public var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .color(palette.background))

            let w = max(size.width, 1)
            let h = max(size.height, 1)

            if palette.isDark {
                let topCenter = CGPoint(x: w * 0.22, y: h * 0.10)
                context.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(colors: [palette.stageGlowPrimary.opacity(0.50), .clear]),
                        center: topCenter,
                        startRadius: 0,
                        endRadius: max(w * 0.90, 1)
                    )
                )
                let bottomCenter = CGPoint(x: w * 0.82, y: h * 0.78)
                context.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(colors: [palette.stageGlowSecondary.opacity(0.42), .clear]),
                        center: bottomCenter,
                        startRadius: 0,
                        endRadius: max(w * 1.05, 1)
                    )
                )
            } else {
                // Enriched ~1.6x watercolor atmosphere matching Android v1.7.0+ while preserving crisp white cards
                context.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(colors: [palette.stageGlowPrimary.opacity(0.28), .clear]),
                        center: CGPoint(x: w * 0.18, y: h * 0.10),
                        startRadius: 0,
                        endRadius: max(w * 0.90, 1)
                    )
                )
                context.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(colors: [palette.stageGlowSecondary.opacity(0.22), .clear]),
                        center: CGPoint(x: w * 0.88, y: h * 0.36),
                        startRadius: 0,
                        endRadius: max(w * 0.80, 1)
                    )
                )
                context.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: palette.stageGlowTertiary.opacity(0.24), location: 0.0),
                            .init(color: palette.watercolorPeach.opacity(0.16), location: 0.5),
                            .init(color: .clear, location: 1.0)
                        ]),
                        center: CGPoint(x: w * 0.32, y: h * 0.78),
                        startRadius: 0,
                        endRadius: max(w * 1.04, 1)
                    )
                )
            }
        }
    }
}

/// Seamless scroll-aware top navigation container (1:1 Android `ConceptScrollAwareTopBarContainer`):
/// - Renders a same-source top slice of `BreezeStageBackdropCanvas` clipped to the top bar when scrolled,
///   completely eliminating tinted/darkened header bars on both Deep Abyssal Blue and Light Watercolor themes;
/// - Adds a delicate `0.6pt` hairline divider once scrolled off top.
public struct BreezeSeamlessTopBar<Content: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    public let isScrolled: Bool
    public let matchStageBackdrop: Bool
    public let showScrolledDivider: Bool
    public let stageReferenceHeight: CGFloat
    private let content: () -> Content

    public init(
        isScrolled: Bool,
        matchStageBackdrop: Bool = true,
        showScrolledDivider: Bool = true,
        stageReferenceHeight: CGFloat = 844,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.isScrolled = isScrolled
        self.matchStageBackdrop = matchStageBackdrop
        self.showScrolledDivider = showScrolledDivider
        self.stageReferenceHeight = max(stageReferenceHeight, 480)
        self.content = content
    }

    public var body: some View {
        let dividerColor = palette.isDark
            ? Color.white.opacity(0.08)
            : palette.brandPrimary.opacity(0.10)

        content()
            .frame(maxWidth: .infinity)
            .background(alignment: .top) {
                if matchStageBackdrop {
                    GeometryReader { geo in
                        BreezeStageBackdropCanvas(palette: palette)
                            .frame(width: max(geo.size.width, 1), height: stageReferenceHeight)
                    }
                    .ignoresSafeArea(edges: .top)
                    .clipped()
                    .opacity(isScrolled ? 1.0 : 0.0)
                    .animation(.easeOut(duration: 0.18), value: isScrolled)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                if showScrolledDivider {
                    Rectangle()
                        .fill(dividerColor)
                        .frame(height: 0.6)
                        .opacity(isScrolled ? 1.0 : 0.0)
                        .animation(.easeOut(duration: 0.18), value: isScrolled)
                        .allowsHitTesting(false)
                }
            }
    }
}

// MARK: - SwiftUI Environment Keys & Theme Root Modifier

private struct BreezeThemePaletteKey: EnvironmentKey {
    static let defaultValue: BreezeColorPalette = .darkAbyss
}

private struct BreezeIsDarkThemeKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

public extension EnvironmentValues {
    var breezeThemePalette: BreezeColorPalette {
        get { self[BreezeThemePaletteKey.self] }
        set { self[BreezeThemePaletteKey.self] = newValue }
    }

    var breezeIsDarkTheme: Bool {
        get { self[BreezeIsDarkThemeKey.self] }
        set { self[BreezeIsDarkThemeKey.self] = newValue }
    }
}

private struct BreezeThemeRootModifier: ViewModifier {
    @Environment(\.colorScheme) private var systemColorScheme
    let themeManager: BreezeThemeManager
    let languageManager: BreezeLanguageManager
    let darkThemeOverride: Bool?

    @MainActor
    init(
        themeManager: BreezeThemeManager = .shared,
        languageManager: BreezeLanguageManager = .shared,
        darkThemeOverride: Bool? = nil
    ) {
        self.themeManager = themeManager
        self.languageManager = languageManager
        self.darkThemeOverride = darkThemeOverride
    }

    func body(content: Content) -> some View {
        let isDark = darkThemeOverride ?? themeManager.themeMode.resolveIsDark(systemColorScheme: systemColorScheme)
        let palette = BreezeColorPalette.resolved(isDark: isDark)

        content
            .environment(themeManager)
            .environment(languageManager)
            .environment(\.breezeThemePalette, palette)
            .environment(\.breezeIsDarkTheme, isDark)
            .environment(\.breezeIsEnglishUI, languageManager.isEnglish)
            .environment(\.breezeLanguageMode, languageManager.languageMode)
            .preferredColorScheme(darkThemeOverride.map { $0 ? .dark : .light } ?? themeManager.themeMode.preferredColorScheme)
            .tint(palette.brandPrimary)
    }
}

public extension View {
    /// Injects `BreezeThemeManager`, `BreezeLanguageManager`, `BreezeColorPalette`, bilingual environment flags,
    /// and preferred color scheme down the SwiftUI hierarchy.
    @MainActor
    func breezeTheme(
        manager: BreezeThemeManager? = nil,
        languageManager: BreezeLanguageManager? = nil,
        darkThemeOverride: Bool? = nil
    ) -> some View {
        modifier(
            BreezeThemeRootModifier(
                themeManager: manager ?? .shared,
                languageManager: languageManager ?? .shared,
                darkThemeOverride: darkThemeOverride
            )
        )
    }
}
