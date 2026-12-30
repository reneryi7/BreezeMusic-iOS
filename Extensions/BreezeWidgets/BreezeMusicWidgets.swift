import AppIntents
import BreezeCore
import BreezeDesignSystem
import SwiftUI
import UIKit
import WidgetKit

// MARK: - Timeline Entry

struct BreezeMusicWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetPlaybackSnapshot
    let config: BreezeWidgetConfig
    let appThemeMode: BreezeThemeMode
    let isEnglish: Bool
    let primaryCoverData: Data?
    let nextCover1Data: Data?
    let nextCover2Data: Data?

    static func placeholder(config: BreezeWidgetConfig = BreezeWidgetConfig()) -> BreezeMusicWidgetEntry {
        let isEnglish = BreezeLanguageManager.readSharedLanguageMode().resolveIsEnglish()
        return BreezeMusicWidgetEntry(
            date: Date(),
            snapshot: WidgetPlaybackSnapshot(
                songId: "preview_placeholder",
                title: isEnglish ? "The Wind Rises" : "起风了",
                artist: isEnglish ? "BreezeMusic" : "买辣椒也用券",
                album: isEnglish ? "Breeze Sessions" : "起风了",
                qualityBadge: "Hi-Res",
                isPlaying: true,
                isFavorite: true,
                playMode: .repeatAll,
                prevLyric: isEnglish ? "Along the quiet road at dusk" : "这一路上走走停停",
                currentLyric: isEnglish ? "Following the drifting summer breeze" : "顺着少年漂流的痕迹",
                nextLyric: isEnglish ? "Before stepping out of the station" : "迈出车站的前一刻",
                lyricTranslation: isEnglish ? "A timeless melody carried by the breeze" : "Along this road stopping and going",
                positionMs: 82_000,
                durationMs: 325_000,
                coverPrimaryHex: 0xFF3898FF,
                coverSecondaryHex: 0xFF00C4A7
            ),
            config: config,
            appThemeMode: .darkAbyss,
            isEnglish: isEnglish,
            primaryCoverData: nil,
            nextCover1Data: nil,
            nextCover2Data: nil
        )
    }

    static func liveFromBridge(configuration: BreezeWidgetConfigurationIntent? = nil) -> BreezeMusicWidgetEntry {
        let bridge = BreezeAppGroupBridge.shared
        let snapshot = bridge.loadWidgetSnapshot()
        let baseConfig = bridge.loadWidgetConfig()
        let effectiveConfig = configuration?.resolveEffectiveConfig(baseConfig: baseConfig) ?? baseConfig
        let appTheme = BreezeThemeManager.readSharedThemeMode()
        let isEnglish = BreezeLanguageManager.readSharedLanguageMode().resolveIsEnglish()

        let primaryData: Data?
        if !snapshot.cachedCoverRelativePath.isEmpty {
            primaryData = bridge.loadWidgetCoverData(relativePath: snapshot.cachedCoverRelativePath)
                ?? bridge.loadWidgetCoverData(slot: .primary)
        } else {
            primaryData = bridge.loadWidgetCoverData(slot: .primary)
        }
        let next1Data = bridge.loadWidgetCoverData(slot: .next1)
        let next2Data = bridge.loadWidgetCoverData(slot: .next2)

        return BreezeMusicWidgetEntry(
            date: Date(),
            snapshot: snapshot,
            config: effectiveConfig,
            appThemeMode: appTheme,
            isEnglish: isEnglish,
            primaryCoverData: primaryData,
            nextCover1Data: next1Data,
            nextCover2Data: next2Data
        )
    }
}

// MARK: - Timeline Providers

struct BreezeNowPlayingTimelineProvider: AppIntentTimelineProvider {
    typealias Entry = BreezeMusicWidgetEntry
    typealias Intent = BreezeWidgetConfigurationIntent

    func placeholder(in context: Context) -> BreezeMusicWidgetEntry {
        .placeholder()
    }

    func snapshot(for configuration: BreezeWidgetConfigurationIntent, in context: Context) async -> BreezeMusicWidgetEntry {
        if context.isPreview {
            let base = BreezeAppGroupBridge.shared.loadWidgetConfig()
            return .placeholder(config: configuration.resolveEffectiveConfig(baseConfig: base))
        }
        return .liveFromBridge(configuration: configuration)
    }

    func timeline(for configuration: BreezeWidgetConfigurationIntent, in context: Context) async -> Timeline<BreezeMusicWidgetEntry> {
        let entry = BreezeMusicWidgetEntry.liveFromBridge(configuration: configuration)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: entry.date)
            ?? entry.date.addingTimeInterval(900)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }
}

struct BreezeLockScreenTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> BreezeMusicWidgetEntry {
        .placeholder()
    }

    func getSnapshot(in context: Context, completion: @escaping (BreezeMusicWidgetEntry) -> Void) {
        completion(context.isPreview ? .placeholder() : .liveFromBridge())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BreezeMusicWidgetEntry>) -> Void) {
        let entry = BreezeMusicWidgetEntry.liveFromBridge()
        let nextRefresh = entry.date.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

// MARK: - WCAG AA Widget Palette Resolver (Aligned 1:1 With Android BreezeWidgetModels.kt)

struct BreezeResolvedWidgetPalette {
    let isDarkSurface: Bool
    let cardBase: Color
    let cardGradientEnd: Color
    let glowPrimary: Color
    let glowSecondary: Color
    let glowTertiary: Color
    let hairlineHighlight: Color
    let primaryText: Color
    let secondaryText: Color
    let lyricActiveText: Color
    let lyricDimText: Color
    let accentPrimary: Color
    let accentSecondary: Color
    let playButtonStart: Color
    let playButtonEnd: Color
    let playButtonIcon: Color
    let controlIconTint: Color
    let controlSecondaryTint: Color
    let controlButtonBg: Color
    let badgeBg: Color
    let badgeText: Color
    let favoriteActive: Color

    static func resolve(
        config: BreezeWidgetConfig,
        appThemeMode: BreezeThemeMode,
        systemColorScheme: ColorScheme,
        coverPrimaryHex: UInt32?,
        coverSecondaryHex: UInt32?
    ) -> BreezeResolvedWidgetPalette {
        let isSystemDark = systemColorScheme == .dark
        let isAppDark = appThemeMode.resolveIsDark(systemColorScheme: systemColorScheme)
        let isDarkSurface: Bool
        switch config.themeMode {
        case .followApp: isDarkSurface = isAppDark
        case .followSystem: isDarkSurface = isSystemDark
        case .darkAbyss: isDarkSurface = true
        case .lightWatercolor: isDarkSurface = false
        }

        let isWatercolor = config.style == .watercolorGallery
        let useCoverSeed = config.dynamicCoverColor && coverPrimaryHex != nil

        let effectiveSeed: SRGBColor
        if let primaryHex = coverPrimaryHex, useCoverSeed {
            effectiveSeed = SRGBColor(argbHex: primaryHex).withAlpha(1.0)
        } else if isWatercolor {
            effectiveSeed = BreezeColorPalette.darkAbyss.coralAccentSRGB
        } else {
            effectiveSeed = BreezeColorPalette.darkAbyss.brandPrimarySRGB
        }

        let effectiveSecondary: SRGBColor
        if let secondaryHex = coverSecondaryHex, useCoverSeed {
            effectiveSecondary = SRGBColor(argbHex: secondaryHex).withAlpha(1.0)
        } else if isWatercolor {
            effectiveSecondary = BreezeColorPalette.lightWatercolor.watercolorPeachSRGB
        } else {
            effectiveSecondary = BreezeColorPalette.darkAbyss.violetAccentSRGB
        }

        let effectiveTertiary: SRGBColor = isWatercolor
            ? BreezeColorPalette.darkAbyss.violetAccentSRGB
            : BreezeColorPalette.darkAbyss.cyanAccentSRGB

        let baseSurface = isDarkSurface
            ? SRGBColor(rgbHex: 0x101624)
            : SRGBColor(rgbHex: 0xFAFBFD)
        let roles = CoverColorRolesEngine.resolveRoles(
            seed: effectiveSeed,
            isDark: isDarkSurface,
            baseSurface: baseSurface
        )
        let secondaryPalette = CoverTonalPalette(seed: effectiveSecondary)

        if isDarkSurface {
            let cardBaseSRGB = isWatercolor
                ? SRGBColor(rgbHex: 0x141827).lerpSRGB(to: roles.palette.toneSRGB(18), t: useCoverSeed ? 0.36 : 0.18)
                : SRGBColor(rgbHex: 0x0E1422).lerpSRGB(to: roles.palette.toneSRGB(18), t: useCoverSeed ? 0.32 : 0.12)
            let cardEndSRGB = isWatercolor
                ? SRGBColor(rgbHex: 0x1B2034).lerpSRGB(to: secondaryPalette.toneSRGB(16), t: useCoverSeed ? 0.30 : 0.14)
                : SRGBColor(rgbHex: 0x161F33).lerpSRGB(to: secondaryPalette.toneSRGB(16), t: useCoverSeed ? 0.26 : 0.12)

            let playStartSRGB: SRGBColor = useCoverSeed
                ? roles.palette.toneSRGB(80)
                : (isWatercolor ? SRGBColor(rgbHex: 0xFF8676) : SRGBColor(rgbHex: 0xF3F7FF))
            let playEndSRGB: SRGBColor = useCoverSeed
                ? roles.palette.toneSRGB(72).lerpSRGB(to: secondaryPalette.toneSRGB(76), t: 0.30)
                : (isWatercolor ? SRGBColor(rgbHex: 0xEC5C52) : SRGBColor(rgbHex: 0xDAE6FA))
            let playIconSRGB: SRGBColor = useCoverSeed
                ? roles.palette.toneSRGB(12)
                : (isWatercolor ? .white : SRGBColor(rgbHex: 0x101829))

            let lyricHighlightSRGB: SRGBColor = useCoverSeed
                ? roles.stageLyricPrimarySRGB
                : (isWatercolor ? SRGBColor(rgbHex: 0xFFC1B6) : SRGBColor(rgbHex: 0xEAF2FF))
            let accentMainSRGB: SRGBColor = useCoverSeed
                ? roles.primarySRGB
                : (isWatercolor ? SRGBColor(rgbHex: 0xFF9688) : SRGBColor(rgbHex: 0x8AB9FF))
            let accentAltSRGB: SRGBColor = useCoverSeed
                ? secondaryPalette.toneSRGB(78)
                : (isWatercolor ? SRGBColor(rgbHex: 0xCBBBFD) : SRGBColor(rgbHex: 0x8BE2D9))

            let badgeBgSRGB = (useCoverSeed ? roles.palette.tone30SRGB : SRGBColor(rgbHex: 0x21375E)).withAlpha(0.56)
            let badgeTextSRGB = useCoverSeed ? roles.palette.tone90SRGB : SRGBColor(rgbHex: 0xC8E0FF)

            return BreezeResolvedWidgetPalette(
                isDarkSurface: true,
                cardBase: cardBaseSRGB.swiftUIColor,
                cardGradientEnd: cardEndSRGB.swiftUIColor,
                glowPrimary: (useCoverSeed ? roles.palette.tone50SRGB : (isWatercolor ? SRGBColor(rgbHex: 0x7B3E4B) : SRGBColor(rgbHex: 0x2F559A))).swiftUIColor,
                glowSecondary: (useCoverSeed ? secondaryPalette.tone40SRGB : SRGBColor(rgbHex: 0x3A3278)).swiftUIColor,
                glowTertiary: (useCoverSeed ? effectiveTertiary : SRGBColor(rgbHex: 0x1A546E)).swiftUIColor,
                hairlineHighlight: Color.white.opacity(0.16),
                primaryText: Color(rgbHex: 0xF7FAFF),
                secondaryText: Color(rgbHex: 0xC0CCE0),
                lyricActiveText: lyricHighlightSRGB.swiftUIColor,
                lyricDimText: Color(rgbHex: 0xA0AEC6, alpha: 0.78),
                accentPrimary: accentMainSRGB.swiftUIColor,
                accentSecondary: accentAltSRGB.swiftUIColor,
                playButtonStart: playStartSRGB.swiftUIColor,
                playButtonEnd: playEndSRGB.swiftUIColor,
                playButtonIcon: playIconSRGB.swiftUIColor,
                controlIconTint: Color(rgbHex: 0xF5F8FF),
                controlSecondaryTint: Color(rgbHex: 0xD5E0F2),
                controlButtonBg: Color.white.opacity(0.14),
                badgeBg: badgeBgSRGB.swiftUIColor,
                badgeText: badgeTextSRGB.swiftUIColor,
                favoriteActive: Color(rgbHex: 0xFF5E84)
            )
        } else {
            let cardBaseSRGB = isWatercolor
                ? SRGBColor(rgbHex: 0xFFFDFA).lerpSRGB(to: roles.palette.tone95SRGB, t: useCoverSeed ? 0.46 : 0.36)
                : SRGBColor(rgbHex: 0xF8FBFF).lerpSRGB(to: roles.palette.tone95SRGB, t: useCoverSeed ? 0.40 : 0.18)
            let cardEndSRGB = isWatercolor
                ? SRGBColor(rgbHex: 0xF9F6F2).lerpSRGB(to: secondaryPalette.tone95SRGB, t: useCoverSeed ? 0.38 : 0.28)
                : SRGBColor(rgbHex: 0xEEF4FC).lerpSRGB(to: secondaryPalette.tone95SRGB, t: useCoverSeed ? 0.34 : 0.20)

            let playStartSRGB: SRGBColor = useCoverSeed
                ? roles.palette.toneSRGB(42)
                : (isWatercolor ? SRGBColor(rgbHex: 0xE86352) : SRGBColor(rgbHex: 0x1C2B45))
            let playEndSRGB: SRGBColor = useCoverSeed
                ? roles.palette.toneSRGB(36).lerpSRGB(to: secondaryPalette.toneSRGB(42), t: 0.30)
                : (isWatercolor ? SRGBColor(rgbHex: 0xD64B3E) : SRGBColor(rgbHex: 0x2B4168))

            let accentMainSRGB: SRGBColor = useCoverSeed
                ? roles.primarySRGB
                : (isWatercolor ? SRGBColor(rgbHex: 0xC94135) : BreezeColorPalette.lightWatercolor.brandPrimarySRGB)
            let accentAltSRGB: SRGBColor = useCoverSeed
                ? secondaryPalette.tone40SRGB
                : (isWatercolor ? BreezeColorPalette.lightWatercolor.violetDarkSRGB : SRGBColor(rgbHex: 0x4F5EE8))

            let badgeBgSRGB = roles.primaryContainerSRGB.withAlpha(0.86).composited(over: cardBaseSRGB)
            let badgeTextSRGB = useCoverSeed ? roles.onPrimaryContainerSRGB : SRGBColor(rgbHex: 0x12468A)

            return BreezeResolvedWidgetPalette(
                isDarkSurface: false,
                cardBase: cardBaseSRGB.swiftUIColor,
                cardGradientEnd: cardEndSRGB.swiftUIColor,
                glowPrimary: (useCoverSeed ? roles.palette.tone80SRGB : (isWatercolor ? BreezeColorPalette.lightWatercolor.watercolorPeachSRGB : BreezeColorPalette.lightWatercolor.stageGlowPrimarySRGB)).swiftUIColor,
                glowSecondary: (useCoverSeed ? secondaryPalette.tone80SRGB : BreezeColorPalette.lightWatercolor.stageGlowSecondarySRGB).swiftUIColor,
                glowTertiary: (isWatercolor ? SRGBColor(rgbHex: 0xFFE1D2) : BreezeColorPalette.lightWatercolor.stageGlowTertiarySRGB).swiftUIColor,
                hairlineHighlight: Color.white.opacity(0.92),
                primaryText: BreezeColorPalette.lightWatercolor.textPrimary,
                secondaryText: Color(rgbHex: 0x4E607A),
                lyricActiveText: accentMainSRGB.swiftUIColor,
                lyricDimText: Color(rgbHex: 0x5D708C, alpha: 0.72),
                accentPrimary: accentMainSRGB.swiftUIColor,
                accentSecondary: accentAltSRGB.swiftUIColor,
                playButtonStart: playStartSRGB.swiftUIColor,
                playButtonEnd: playEndSRGB.swiftUIColor,
                playButtonIcon: .white,
                controlIconTint: Color(rgbHex: 0x17263D),
                controlSecondaryTint: Color(rgbHex: 0x4B607D),
                controlButtonBg: useCoverSeed ? roles.palette.tone90SRGB.withAlpha(0.88).swiftUIColor : .white,
                badgeBg: badgeBgSRGB.swiftUIColor,
                badgeText: badgeTextSRGB.swiftUIColor,
                favoriteActive: Color(rgbHex: 0xFF4B75)
            )
        }
    }

    func qualityBadgeColors(for badge: String, forceDark: Bool = false) -> (background: Color, foreground: Color) {
        let upper = badge.uppercased()
        let effectiveDark = forceDark || isDarkSurface
        if upper.contains("HI-RES") || upper.contains("DSD") {
            if effectiveDark {
                return (Color(argbHex: 0x28F6C867), Color(rgbHex: 0xF6CE72))
            } else {
                return (Color(rgbHex: 0xFFF4DA), Color(rgbHex: 0x946511))
            }
        }
        if forceDark && !isDarkSurface {
            return (Color.white.opacity(0.18), Color.white)
        }
        return (badgeBg, badgeText)
    }
}

// MARK: - Home Screen Widget Definition (2×2 / 4×2 / 4×4)

struct BreezeNowPlayingWidget: Widget {
    static let kind: String = "com.concept.music.ios.widget.nowplaying"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: Self.kind,
            intent: BreezeWidgetConfigurationIntent.self,
            provider: BreezeNowPlayingTimelineProvider()
        ) { entry in
            BreezeNowPlayingWidgetRootView(entry: entry)
        }
        .configurationDisplayName(BreezeBuildInfo.appDisplayName)
        .description("液态杂志与轻盈水彩画廊双风格，支持桌面实时播控、红心收藏与双语歌词。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - Lock Screen Widget Definition (Rectangular + Circular Recognize)

struct BreezeLockScreenWidget: Widget {
    static let kind: String = "com.concept.music.ios.widget.lockscreen"

    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: Self.kind,
            provider: BreezeLockScreenTimelineProvider()
        ) { entry in
            BreezeLockScreenWidgetRootView(entry: entry)
        }
        .configurationDisplayName("微风锁屏歌词与识曲")
        .description("锁屏矩形查看正在播放与实时歌词，圆形快捷标一键启动听歌识曲。")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular])
    }
}

// MARK: - Root Views

private struct BreezeNowPlayingWidgetRootView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var systemColorScheme
    let entry: BreezeMusicWidgetEntry

    var body: some View {
        let palette = BreezeResolvedWidgetPalette.resolve(
            config: entry.config,
            appThemeMode: entry.appThemeMode,
            systemColorScheme: systemColorScheme,
            coverPrimaryHex: entry.snapshot.coverPrimaryHex,
            coverSecondaryHex: entry.snapshot.coverSecondaryHex
        )
        let primaryImage = entry.primaryCoverData.flatMap { UIImage(data: $0) }
        let next1Image = entry.nextCover1Data.flatMap { UIImage(data: $0) }
        let next2Image = entry.nextCover2Data.flatMap { UIImage(data: $0) }

        Group {
            switch family {
            case .systemSmall:
                BreezeSmall2x2WidgetView(
                    entry: entry,
                    palette: palette,
                    primaryImage: primaryImage,
                    next1Image: next1Image,
                    next2Image: next2Image
                )
            case .systemMedium:
                BreezeMedium4x2WidgetView(
                    entry: entry,
                    palette: palette,
                    primaryImage: primaryImage,
                    next1Image: next1Image,
                    next2Image: next2Image
                )
            default:
                BreezeLarge4x4WidgetView(
                    entry: entry,
                    palette: palette,
                    primaryImage: primaryImage,
                    next1Image: next1Image,
                    next2Image: next2Image
                )
            }
        }
        .widgetURL(URL(string: "breezemusic://player"))
        .containerBackground(for: .widget) {
            BreezeWidgetCardBackdrop(
                style: entry.config.style,
                palette: palette,
                primaryImage: primaryImage,
                alphaFactor: Double(entry.config.sanitizedBackgroundAlpha),
                isStage4x4: family == .systemLarge,
                skipBackdropForFullBleedSmall: family == .systemSmall && entry.config.style == .liquidEditorial
            )
        }
    }
}

private struct BreezeLockScreenWidgetRootView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BreezeMusicWidgetEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                BreezeLockScreenRecognizeCircularView(isEnglish: entry.isEnglish)
                    .widgetURL(URL(string: "breezemusic://recognize"))
            default:
                BreezeLockScreenRectangularNowPlayingView(snapshot: entry.snapshot, isEnglish: entry.isEnglish)
                    .widgetURL(URL(string: "breezemusic://player"))
            }
        }
        .containerBackground(.clear, for: .widget)
    }
}

// MARK: - Pure Vector Dual-Style Backdrops (Liquid Editorial & Watercolor Gallery)

private struct BreezeWidgetCardBackdrop: View {
    let style: BreezeWidgetStyle
    let palette: BreezeResolvedWidgetPalette
    let primaryImage: UIImage?
    let alphaFactor: Double
    let isStage4x4: Bool
    let skipBackdropForFullBleedSmall: Bool

    var body: some View {
        if skipBackdropForFullBleedSmall {
            palette.cardBase
        } else {
            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let h = max(geo.size.height, 1)
                let maxEdge = max(w, h)

                ZStack {
                    LinearGradient(
                        colors: [
                            palette.cardBase.opacity(alphaFactor),
                            palette.cardGradientEnd.opacity(alphaFactor)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    switch style {
                    case .liquidEditorial:
                        if let uiImage = primaryImage {
                            Image(uiImage: uiImage)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: w, height: h)
                                .blur(radius: isStage4x4 ? 26 : 18)
                                .scaleEffect(1.16)
                                .opacity(
                                    (palette.isDarkSurface
                                        ? (isStage4x4 ? 0.72 : 0.66)
                                        : (isStage4x4 ? 0.36 : 0.32)) * alphaFactor
                                )
                                .clipped()
                        }

                        // Three organic ambient fluid orbs
                        let orbAlpha = (palette.isDarkSurface ? 0.42 : 0.28) * alphaFactor
                        RadialGradient(
                            colors: [palette.glowPrimary.opacity(orbAlpha), .clear],
                            center: UnitPoint(x: 0.16, y: 0.24),
                            startRadius: 0,
                            endRadius: maxEdge * 0.72
                        )
                        RadialGradient(
                            colors: [palette.glowSecondary.opacity(orbAlpha), .clear],
                            center: UnitPoint(x: 0.86, y: 0.20),
                            startRadius: 0,
                            endRadius: maxEdge * 0.68
                        )
                        RadialGradient(
                            colors: [palette.glowTertiary.opacity(orbAlpha * 0.85), .clear],
                            center: UnitPoint(x: 0.56, y: 0.88),
                            startRadius: 0,
                            endRadius: maxEdge * 0.68
                        )

                        // Controlled legibility frost veil
                        LinearGradient(
                            colors: palette.isDarkSurface
                                ? [
                                    Color(rgbHex: 0x0A0F1D, alpha: 0.20 * alphaFactor),
                                    Color(rgbHex: 0x090F1E, alpha: 0.38 * alphaFactor),
                                    Color(rgbHex: 0x070C18, alpha: 0.52 * alphaFactor)
                                ]
                                : [
                                    Color.white.opacity(0.52 * alphaFactor),
                                    Color(rgbHex: 0xF6F9FF, alpha: 0.62 * alphaFactor),
                                    Color(rgbHex: 0xF0F5FE, alpha: 0.68 * alphaFactor)
                                ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )

                    case .watercolorGallery:
                        // Xuan-paper / ink-night base + three soft watercolor cloud washes
                        let boost = isStage4x4 ? 1.14 : 1.0
                        let washA = (palette.isDarkSurface ? 0.44 : 0.42) * alphaFactor * boost
                        let washB = (palette.isDarkSurface ? 0.30 : 0.32) * alphaFactor * boost
                        let washC = (palette.isDarkSurface ? 0.24 : 0.28) * alphaFactor * boost

                        RadialGradient(
                            colors: [palette.glowPrimary.opacity(washA), .clear],
                            center: UnitPoint(x: 0.14, y: 0.26),
                            startRadius: 0,
                            endRadius: maxEdge * 0.68
                        )
                        RadialGradient(
                            colors: [palette.glowSecondary.opacity(washB), .clear],
                            center: UnitPoint(x: 0.88, y: 0.18),
                            startRadius: 0,
                            endRadius: maxEdge * 0.62
                        )
                        RadialGradient(
                            colors: [palette.glowTertiary.opacity(washC), .clear],
                            center: UnitPoint(x: 0.62, y: 0.90),
                            startRadius: 0,
                            endRadius: maxEdge * 0.64
                        )
                    }

                    if isStage4x4 {
                        VStack(spacing: 0) {
                            Spacer()
                            LinearGradient(
                                colors: palette.isDarkSurface
                                    ? [.clear, Color(rgbHex: 0x040710, alpha: 0.30 * alphaFactor)]
                                    : [.clear, Color.white.opacity(0.58 * alphaFactor)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: h * 0.28)
                        }
                    }

                    // Top silk refraction specular highlight
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [palette.hairlineHighlight.opacity(0.80 * alphaFactor), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 2.5)
                        Spacer()
                    }
                }
            }
        }
    }
}

// MARK: - Shared Pure Vector Artwork & Control Components

private struct BreezeCoverArtworkView: View {
    let uiImage: UIImage?
    let palette: BreezeResolvedWidgetPalette
    let cornerRadius: CGFloat
    var borderOpacity: Double = 0.18

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [
                            palette.accentPrimary.opacity(palette.isDarkSurface ? 0.55 : 0.72),
                            palette.accentSecondary.opacity(palette.isDarkSurface ? 0.35 : 0.56)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note")
                        .font(.system(size: max(18, cornerRadius * 1.4), weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.92))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(borderOpacity), lineWidth: 0.75)
        )
    }
}

/// Direction C signature tilted postcard fan stack for Watercolor Gallery widgets.
private struct BreezeWatercolorPostcardStackView: View {
    let primaryImage: UIImage?
    let next1Image: UIImage?
    let next2Image: UIImage?
    let palette: BreezeResolvedWidgetPalette
    let cardSize: CGFloat

    var body: some View {
        let radius = max(10, cardSize * 0.16)
        ZStack {
            // Back card 2 (+7.5 deg)
            BreezeCoverArtworkView(
                uiImage: next2Image,
                palette: palette,
                cornerRadius: radius,
                borderOpacity: palette.isDarkSurface ? 0.20 : 0.72
            )
            .frame(width: cardSize * 0.84, height: cardSize * 0.84)
            .opacity(next2Image == nil ? 0.42 : 0.78)
            .rotationEffect(.degrees(7.5))
            .offset(x: cardSize * 0.14, y: cardSize * 0.04)

            // Middle card 1 (-6.5 deg)
            BreezeCoverArtworkView(
                uiImage: next1Image,
                palette: palette,
                cornerRadius: radius,
                borderOpacity: palette.isDarkSurface ? 0.24 : 0.82
            )
            .frame(width: cardSize * 0.88, height: cardSize * 0.88)
            .opacity(next1Image == nil ? 0.62 : 0.90)
            .rotationEffect(.degrees(-6.5))
            .offset(x: -cardSize * 0.08, y: -cardSize * 0.02)

            // Front hero postcard with crisp paper mat border
            BreezeCoverArtworkView(
                uiImage: primaryImage,
                palette: palette,
                cornerRadius: radius,
                borderOpacity: 0
            )
            .padding(palette.isDarkSurface ? 2.5 : 3.5)
            .background(
                RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                    .fill(palette.isDarkSurface ? Color.white.opacity(0.16) : Color.white.opacity(0.95))
            )
            .frame(width: cardSize, height: cardSize)
            .rotationEffect(.degrees(-1.8))
            .shadow(
                color: Color.black.opacity(palette.isDarkSurface ? 0.34 : 0.14),
                radius: 8,
                x: 0,
                y: 4
            )
        }
        .frame(width: cardSize * 1.18, height: cardSize * 1.06)
    }
}

private struct BreezeWidgetPlayPauseButton: View {
    let size: CGFloat
    let isPlaying: Bool
    let startColor: Color
    let endColor: Color
    let iconColor: Color

    var body: some View {
        let cornerRadius = isPlaying ? size * 0.30 : size * 0.50
        Button(intent: BreezeTogglePlayIntent()) {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [startColor, endColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: size, height: size)
                    .shadow(color: Color.black.opacity(0.18), radius: 5, x: 0, y: 2)

                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(iconColor)
                    .offset(x: isPlaying ? 0 : 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct BreezeWidgetQualityPill: View {
    let badgeText: String
    let palette: BreezeResolvedWidgetPalette
    var forceDark: Bool = false

    var body: some View {
        let colors = palette.qualityBadgeColors(for: badgeText, forceDark: forceDark)
        let effectiveDark = forceDark || palette.isDarkSurface
        Text(badgeText.uppercased())
            .font(.system(size: 8.5, weight: .heavy))
            .foregroundStyle(colors.foreground)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(colors.background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(
                        effectiveDark ? Color.white.opacity(0.28) : Color(rgbHex: 0x17263D, alpha: 0.16),
                        lineWidth: 0.65
                    )
            )
    }
}

private struct BreezeWidgetIdleActionPill: View {
    let label: String
    let urlString: String
    let isPrimary: Bool
    let palette: BreezeResolvedWidgetPalette

    var body: some View {
        Link(destination: URL(string: urlString) ?? URL(string: "breezemusic://player")!) {
            Text(label)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isPrimary ? palette.primaryText : palette.secondaryText)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            palette.isDarkSurface
                                ? Color.white.opacity(isPrimary ? 0.20 : 0.11)
                                : Color(rgbHex: 0x17263D, alpha: isPrimary ? 0.11 : 0.06)
                        )
                )
        }
    }
}

// MARK: - 2×2 Small Widget View

private struct BreezeSmall2x2WidgetView: View {
    let entry: BreezeMusicWidgetEntry
    let palette: BreezeResolvedWidgetPalette
    let primaryImage: UIImage?
    let next1Image: UIImage?
    let next2Image: UIImage?

    var body: some View {
        let snapshot = entry.snapshot
        if entry.config.style == .liquidEditorial {
            // Direction A: Full-bleed poster cover + cinematic dark scrim + top-right heart + bottom play/next
            GeometryReader { geo in
                ZStack {
                    if let uiImage = primaryImage {
                        Image(uiImage: uiImage)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .opacity(max(0.58, Double(entry.config.sanitizedBackgroundAlpha)))
                            .clipped()
                    } else {
                        LinearGradient(
                            colors: [palette.cardBase, palette.accentPrimary.opacity(0.55), palette.cardGradientEnd],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Image(systemName: "waveform")
                            .font(.system(size: 46, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.18))
                    }

                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.10), location: 0.0),
                            .init(color: Color(rgbHex: 0x090F1A, alpha: 0.36), location: 0.52),
                            .init(color: Color(rgbHex: 0x060A14, alpha: 0.88), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    VStack {
                        HStack {
                            if entry.config.showQualityBadge && !snapshot.qualityBadge.isEmpty {
                                BreezeWidgetQualityPill(
                                    badgeText: snapshot.qualityBadge,
                                    palette: palette,
                                    forceDark: true
                                )
                            }
                            Spacer()
                            Button(intent: BreezeToggleFavoriteIntent()) {
                                Image(systemName: snapshot.isFavorite ? "heart.fill" : "heart")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(snapshot.isFavorite ? palette.favoriteActive : Color.white.opacity(0.90))
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer()

                        HStack(alignment: .bottom, spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snapshot.title)
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(snapshot.artist)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.82))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            BreezeWidgetPlayPauseButton(
                                size: 34,
                                isPlaying: snapshot.isPlaying,
                                startColor: Color.white.opacity(0.96),
                                endColor: Color(rgbHex: 0xE2ECFC),
                                iconColor: Color(rgbHex: 0x101829)
                            )

                            Button(intent: BreezeNextTrackIntent()) {
                                Image(systemName: "forward.end.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.92))
                                    .frame(width: 24, height: 34)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                }
            }
        } else {
            // Direction C: Watercolor postcard stack 2×2
            VStack(spacing: 8) {
                HStack(alignment: .top) {
                    BreezeWatercolorPostcardStackView(
                        primaryImage: primaryImage,
                        next1Image: next1Image,
                        next2Image: next2Image,
                        palette: palette,
                        cardSize: 74
                    )
                    Spacer(minLength: 2)
                    Button(intent: BreezeToggleFavoriteIntent()) {
                        Image(systemName: snapshot.isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(snapshot.isFavorite ? palette.favoriteActive : palette.controlSecondaryTint)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snapshot.title)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        Text(snapshot.artist)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    BreezeWidgetPlayPauseButton(
                        size: 36,
                        isPlaying: snapshot.isPlaying,
                        startColor: palette.playButtonStart,
                        endColor: palette.playButtonEnd,
                        iconColor: palette.playButtonIcon
                    )
                }
            }
            .padding(12)
        }
    }
}

// MARK: - 4×2 Medium Widget View

private struct BreezeMedium4x2WidgetView: View {
    let entry: BreezeMusicWidgetEntry
    let palette: BreezeResolvedWidgetPalette
    let primaryImage: UIImage?
    let next1Image: UIImage?
    let next2Image: UIImage?

    var body: some View {
        let snapshot = entry.snapshot
        let isEditorial = entry.config.style == .liquidEditorial
        let isIdle = !snapshot.hasActiveSong
        let lyricText = snapshot.currentLyric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (isIdle ? WidgetPlaybackSnapshot.defaultIdleLyric : "")
            : snapshot.currentLyric

        HStack(spacing: 13) {
            if isEditorial {
                BreezeCoverArtworkView(
                    uiImage: primaryImage,
                    palette: palette,
                    cornerRadius: 16
                )
                .frame(width: 112, height: 112)
                .shadow(color: Color.black.opacity(palette.isDarkSurface ? 0.34 : 0.12), radius: 8, x: 0, y: 4)
            } else {
                BreezeWatercolorPostcardStackView(
                    primaryImage: primaryImage,
                    next1Image: next1Image,
                    next2Image: next2Image,
                    palette: palette,
                    cardSize: 96
                )
            }

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snapshot.title)
                            .font(.system(size: 15.5, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        Text(snapshot.artist)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if isEditorial && !isIdle {
                        Button(intent: BreezeToggleFavoriteIntent()) {
                            Image(systemName: snapshot.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(snapshot.isFavorite ? palette.favoriteActive : palette.controlSecondaryTint)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                    } else if !isEditorial && !isIdle && entry.config.showQualityBadge && !snapshot.qualityBadge.isEmpty {
                        BreezeWidgetQualityPill(badgeText: snapshot.qualityBadge, palette: palette)
                    }
                }

                if entry.config.showLyric && !lyricText.isEmpty {
                    Text(lyricText)
                        .font(
                            isEditorial
                                ? .system(size: 12, weight: .bold)
                                : .system(size: 12, weight: .medium, design: .serif).italic()
                        )
                        .foregroundStyle(palette.lyricActiveText)
                        .lineLimit(1)
                        .padding(.top, 6)
                }

                Spacer(minLength: 6)

                if isIdle {
                    HStack(spacing: 8) {
                        BreezeWidgetIdleActionPill(
                            label: breezeText("▶ 继续播放", "▶ Resume", isEnglish: entry.isEnglish),
                            urlString: "breezemusic://player",
                            isPrimary: true,
                            palette: palette
                        )
                        BreezeWidgetIdleActionPill(
                            label: breezeText("每日推荐", "Daily Picks", isEnglish: entry.isEnglish),
                            urlString: "breezemusic://daily",
                            isPrimary: false,
                            palette: palette
                        )
                    }
                } else {
                    HStack(spacing: 10) {
                        if !isEditorial {
                            Button(intent: BreezeToggleFavoriteIntent()) {
                                Image(systemName: snapshot.isFavorite ? "heart.fill" : "heart")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(snapshot.isFavorite ? palette.favoriteActive : palette.controlSecondaryTint)
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                            Spacer(minLength: 0)
                        }

                        Button(intent: BreezePreviousTrackIntent()) {
                            Image(systemName: "backward.end.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(palette.controlIconTint)
                                .frame(width: 28, height: 32)
                        }
                        .buttonStyle(.plain)

                        BreezeWidgetPlayPauseButton(
                            size: 42,
                            isPlaying: snapshot.isPlaying,
                            startColor: palette.playButtonStart,
                            endColor: palette.playButtonEnd,
                            iconColor: palette.playButtonIcon
                        )

                        Button(intent: BreezeNextTrackIntent()) {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(palette.controlIconTint)
                                .frame(width: 28, height: 32)
                        }
                        .buttonStyle(.plain)

                        if isEditorial {
                            Spacer(minLength: 0)
                            if entry.config.showQualityBadge && !snapshot.qualityBadge.isEmpty {
                                BreezeWidgetQualityPill(badgeText: snapshot.qualityBadge, palette: palette)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
    }
}

// MARK: - 4×4 Large Panoramic Lyrics Stage Widget View

private struct BreezeLarge4x4WidgetView: View {
    let entry: BreezeMusicWidgetEntry
    let palette: BreezeResolvedWidgetPalette
    let primaryImage: UIImage?
    let next1Image: UIImage?
    let next2Image: UIImage?

    var body: some View {
        let snapshot = entry.snapshot
        let isEditorial = entry.config.style == .liquidEditorial
        let isIdle = !snapshot.hasActiveSong
        let cleanCurrentLyric = snapshot.currentLyric.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTranslation = snapshot.lyricTranslation.trimmingCharacters(in: .whitespacesAndNewlines)
        // Instrumental or lyric-hidden tracks automatically promote to centered large album hero
        let showHeroCentered = !isIdle && (!entry.config.showLyric || cleanCurrentLyric.isEmpty)

        VStack(spacing: 0) {
            if showHeroCentered {
                Spacer(minLength: 4)
                VStack(spacing: 12) {
                    if isEditorial {
                        BreezeCoverArtworkView(
                            uiImage: primaryImage,
                            palette: palette,
                            cornerRadius: 22
                        )
                        .frame(width: 164, height: 164)
                        .shadow(color: Color.black.opacity(palette.isDarkSurface ? 0.36 : 0.14), radius: 12, x: 0, y: 6)
                    } else {
                        BreezeWatercolorPostcardStackView(
                            primaryImage: primaryImage,
                            next1Image: next1Image,
                            next2Image: next2Image,
                            palette: palette,
                            cardSize: 152
                        )
                    }

                    VStack(spacing: 4) {
                        Text(snapshot.title)
                            .font(.system(size: 17.5, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(snapshot.artist)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(1)
                            if entry.config.showQualityBadge && !snapshot.qualityBadge.isEmpty {
                                BreezeWidgetQualityPill(badgeText: snapshot.qualityBadge, palette: palette)
                            }
                        }
                    }
                    .multilineTextAlignment(.center)
                }
                Spacer(minLength: 8)
            } else {
                // Header row: artwork + metadata
                HStack(spacing: 13) {
                    if isEditorial {
                        BreezeCoverArtworkView(
                            uiImage: primaryImage,
                            palette: palette,
                            cornerRadius: 16
                        )
                        .frame(width: 86, height: 86)
                        .shadow(color: Color.black.opacity(palette.isDarkSurface ? 0.30 : 0.12), radius: 8, x: 0, y: 4)
                    } else {
                        BreezeWatercolorPostcardStackView(
                            primaryImage: primaryImage,
                            next1Image: next1Image,
                            next2Image: next2Image,
                            palette: palette,
                            cardSize: 78
                        )
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(snapshot.title)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(2)

                        Text(snapshot.artist)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)

                        if !isIdle && (!snapshot.qualityBadge.isEmpty || !snapshot.album.isEmpty) {
                            HStack(spacing: 6) {
                                if entry.config.showQualityBadge && !snapshot.qualityBadge.isEmpty {
                                    BreezeWidgetQualityPill(badgeText: snapshot.qualityBadge, palette: palette)
                                }
                                if !snapshot.album.isEmpty {
                                    Text(snapshot.album)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(palette.lyricDimText)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !isEditorial {
                    // Watercolor Gallery poetic oversized serif quote mark
                    Text("“")
                        .font(.system(size: 38, weight: .bold, design: .serif))
                        .foregroundStyle(palette.accentPrimary.opacity(palette.isDarkSurface ? 0.52 : 0.38))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                        .padding(.bottom, -12)
                }

                // Panoramic lyrics showcase
                VStack(alignment: .leading, spacing: 5) {
                    if !snapshot.prevLyric.isEmpty && cleanTranslation.isEmpty {
                        Text(snapshot.prevLyric)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(palette.lyricDimText)
                            .lineLimit(1)
                    }

                    HStack(alignment: .center, spacing: 9) {
                        if isEditorial {
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [palette.accentPrimary, palette.accentSecondary],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(width: 4, height: cleanTranslation.isEmpty ? 34 : 44)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            let idleLyricFallback = breezeText(
                                WidgetPlaybackSnapshot.defaultIdleLyric,
                                "BreezeMusic · Tap to Listen",
                                isEnglish: entry.isEnglish
                            )
                            Text(cleanCurrentLyric.isEmpty ? idleLyricFallback : cleanCurrentLyric)
                                .font(
                                    isEditorial
                                        ? .system(size: 17.5, weight: .bold)
                                        : .system(size: 18.5, weight: .bold, design: .serif)
                                )
                                .foregroundStyle(isEditorial ? palette.lyricActiveText : palette.primaryText)
                                .lineLimit(2)

                            if !cleanTranslation.isEmpty {
                                Text(cleanTranslation)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(palette.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                    }

                    if !snapshot.nextLyric.isEmpty {
                        Text(snapshot.nextLyric)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(palette.lyricDimText)
                            .lineLimit(1)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }

            if isIdle {
                HStack(spacing: 8) {
                    BreezeWidgetIdleActionPill(
                        label: breezeText("▶ 继续播放", "▶ Resume", isEnglish: entry.isEnglish),
                        urlString: "breezemusic://player",
                        isPrimary: true,
                        palette: palette
                    )
                    BreezeWidgetIdleActionPill(
                        label: breezeText("每日推荐", "Daily Picks", isEnglish: entry.isEnglish),
                        urlString: "breezemusic://daily",
                        isPrimary: false,
                        palette: palette
                    )
                    BreezeWidgetIdleActionPill(
                        label: breezeText("私人漫游", "Personal FM", isEnglish: entry.isEnglish),
                        urlString: "breezemusic://fm",
                        isPrimary: false,
                        palette: palette
                    )
                }
                .padding(.bottom, 12)
            }

            // Bottom 5-button borderless interactive console
            HStack(spacing: 0) {
                Button(intent: BreezeCyclePlayModeIntent()) {
                    Image(systemName: playModeSymbol(snapshot.playMode))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.controlSecondaryTint)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)

                Spacer()

                Button(intent: BreezePreviousTrackIntent()) {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(palette.controlIconTint)
                        .frame(width: 38, height: 38)
                }
                .buttonStyle(.plain)

                Spacer().frame(width: 16)

                BreezeWidgetPlayPauseButton(
                    size: 50,
                    isPlaying: snapshot.isPlaying,
                    startColor: palette.playButtonStart,
                    endColor: palette.playButtonEnd,
                    iconColor: palette.playButtonIcon
                )

                Spacer().frame(width: 16)

                Button(intent: BreezeNextTrackIntent()) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(palette.controlIconTint)
                        .frame(width: 38, height: 38)
                }
                .buttonStyle(.plain)

                Spacer()

                Button(intent: BreezeToggleFavoriteIntent()) {
                    Image(systemName: snapshot.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(snapshot.isFavorite ? palette.favoriteActive : palette.controlSecondaryTint)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
    }

    private func playModeSymbol(_ mode: PlayMode) -> String {
        switch mode {
        case .repeatAll: return "repeat"
        case .repeatOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }
}

// MARK: - Lock Screen Widgets (Accessory Rectangular & Circular Recognize)

private struct BreezeLockScreenRectangularNowPlayingView: View {
    let snapshot: WidgetPlaybackSnapshot
    let isEnglish: Bool

    var body: some View {
        let lyric = snapshot.currentLyric.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleText = snapshot.hasActiveSong
            ? snapshot.title
            : breezeText("微风音乐", "BreezeMusic", isEnglish: isEnglish)
        let secondaryLine: String = {
            if !lyric.isEmpty { return lyric }
            if !snapshot.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return snapshot.artist
            }
            return breezeText("轻点继续聆听", "Tap to listen", isEnglish: isEnglish)
        }()

        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: snapshot.isPlaying ? "waveform" : "music.note")
                    .font(.system(size: 11, weight: .bold))
                    .widgetAccentable()
                Text(titleText)
                    .font(.system(size: 13.5, weight: .bold))
                    .lineLimit(1)
            }
            Text(secondaryLine)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BreezeLockScreenRecognizeCircularView: View {
    let isEnglish: Bool

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Image(systemName: "waveform.and.magnifyingglass")
                    .font(.system(size: 20, weight: .bold))
                    .widgetAccentable()
                Text(breezeText("识曲", "ID", isEnglish: isEnglish))
                    .font(.system(size: 9, weight: .bold))
            }
        }
    }
}
