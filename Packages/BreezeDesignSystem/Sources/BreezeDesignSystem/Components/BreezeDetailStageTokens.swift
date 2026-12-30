import BreezeCore
import CoreGraphics
import Foundation
import Observation
import SwiftUI

// MARK: - 1. Pure Math & Palette Derivation (1:1 Android DetailPageVisualTokens & AlbumJewelCaseArtwork)

/// Derived iridescent vinyl/CD optical palette anchored on the cover's dominant OKLab accent.
public struct BreezeIridescentDiscPalette: Equatable, Sendable {
    public let coreDeep: SRGBColor
    public let coreRich: SRGBColor
    public let prismWarm: SRGBColor
    public let prismCool: SRGBColor
    public let prismSecondary: SRGBColor
    public let prismTertiary: SRGBColor
    public let pearlSpecular: SRGBColor
    public let labelOuter: SRGBColor
    public let labelInner: SRGBColor

    public init(
        coreDeep: SRGBColor,
        coreRich: SRGBColor,
        prismWarm: SRGBColor,
        prismCool: SRGBColor,
        prismSecondary: SRGBColor,
        prismTertiary: SRGBColor,
        pearlSpecular: SRGBColor,
        labelOuter: SRGBColor,
        labelInner: SRGBColor
    ) {
        self.coreDeep = coreDeep
        self.coreRich = coreRich
        self.prismWarm = prismWarm
        self.prismCool = prismCool
        self.prismSecondary = prismSecondary
        self.prismTertiary = prismTertiary
        self.pearlSpecular = pearlSpecular
        self.labelOuter = labelOuter
        self.labelInner = labelInner
    }
}

/// Pure formatting, contrast, deduplication, and optical palette derivation helpers for detail stages.
public enum BreezeDetailStageMath: Sendable {
    /// Formats comment/count badges compactly (`0` -> `""`, `<1000` -> `"128"`, `<10000` -> `"1.2k"`, `>=10000` -> `"1.2w"`).
    public static func formatCompactBadgeCount(_ count: Int) -> String {
        guard count > 0 else { return "" }
        if count < 1_000 {
            return "\(count)"
        }
        if count < 10_000 {
            let value = Double(count) / 1_000.0
            return value >= 9.95 ? "1.0w" : String(format: "%.1fk", value)
        }
        if count < 1_000_000 {
            let value = Double(count) / 10_000.0
            return String(format: "%.1fw", value)
        }
        return "99w+"
    }

    /// Formats total track durations into a concise Chinese/English label (`"42 分钟"` / `"1 小时 18 分"`).
    public static func formatTotalDurationLabel(durationsMs: [Int64], isEnglish: Bool = false) -> String {
        let totalMs = durationsMs.reduce(Int64(0)) { $0 + max(Int64(0), $1) }
        guard totalMs > 0 else { return "" }
        let totalMinutes = max(1, Int(totalMs / 60_000))
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if isEnglish {
            if hours > 0 && mins > 0 { return "\(hours)h \(mins)m" }
            if hours > 0 { return "\(hours)h" }
            return "\(mins)m"
        } else {
            if hours > 0 && mins > 0 { return "\(hours) 小时 \(mins) 分" }
            if hours > 0 { return "\(hours) 小时" }
            return "\(mins) 分钟"
        }
    }

    /// Relative luminance approximation in `[0, 1]` for sRGB WCAG foreground contrast selection.
    public static func relativeLuminance(_ c: SRGBColor) -> Double {
        let lin = OKLabColorMath.srgbToLinear(c)
        return 0.2126 * lin.red + 0.7152 * lin.green + 0.0722 * lin.blue
    }

    /// Resolves crisp ink color (`white` or deep slate) on an arbitrary accent background.
    public static func resolveContrastInkSRGB(on accent: SRGBColor) -> SRGBColor {
        relativeLuminance(accent) > 0.56 ? SRGBColor(rgbHex: 0x0E1626) : .white
    }

    /// Adjusts overly bright light-mode accents or overly dim dark-mode accents for legible typography.
    public static func resolveReadableAccent(_ accent: SRGBColor, isDark: Bool) -> SRGBColor {
        let lum = relativeLuminance(accent)
        if !isDark && lum > 0.44 {
            return SRGBColor(
                red: accent.red * 0.72,
                green: accent.green * 0.72,
                blue: accent.blue * 0.72,
                alpha: 1.0
            )
        }
        if isDark && lum < 0.22 {
            return SRGBColor(
                red: accent.red + (1.0 - accent.red) * 0.42,
                green: accent.green + (1.0 - accent.green) * 0.42,
                blue: accent.blue + (1.0 - accent.blue) * 0.42,
                alpha: 1.0
            )
        }
        return accent
    }

    /// Extracts up to `maxCount` distinct artwork URLs that do not duplicate `primaryCoverURL`
    /// after normalizing scheme, query string, and Kugou CDN size segments (`/150/`, `/240/`, `/400/`, `/{size}/`).
    public static func collectDistinctPeekCoverURLs(
        candidateURLs: [String],
        primaryCoverURL: String,
        maxCount: Int = 2
    ) -> [String] {
        guard maxCount > 0 else { return [] }

        func dedupKey(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "" }
            var base = trimmed.components(separatedBy: "?").first ?? trimmed
            if let range = base.range(of: "://") {
                base = String(base[range.upperBound...])
            }
            let parts = base.split(separator: "/", omittingEmptySubsequences: false).map { seg -> String in
                let s = String(seg)
                if s == "{size}" || (s.count >= 2 && s.count <= 4 && s.allSatisfy(\.isNumber)) {
                    return ""
                }
                return s
            }.filter { !$0.isEmpty }
            return parts.joined(separator: "/").lowercased()
        }

        var seen = Set<String>()
        let primaryKey = dedupKey(primaryCoverURL)
        if !primaryKey.isEmpty {
            seen.insert(primaryKey)
        }

        var result: [String] = []
        result.reserveCapacity(maxCount)
        for raw in candidateURLs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = dedupKey(trimmed)
            if !key.isEmpty && seen.insert(key).inserted {
                result.append(trimmed)
                if result.count >= maxCount { break }
            }
        }
        return result
    }

    /// Derives the iridescent optical disc palette anchored on cover dominant hue ±36° (1:1 Android `AlbumJewelCaseArtwork.kt`).
    public static func deriveIridescentDiscPalette(
        dominant: SRGBColor,
        secondary: SRGBColor,
        tertiary: SRGBColor
    ) -> BreezeIridescentDiscPalette {
        let hsv = srgbToHSV(dominant)
        let baseH = hsv.h
        let baseS = min(max(hsv.s, 0.28), 0.94)
        let baseV = min(max(hsv.v, 0.45), 0.96)

        let coreDeep = hsvToSRGB(h: baseH, s: min(max(baseS * 1.12, 0.36), 0.96), v: 0.28)
        let coreRich = hsvToSRGB(h: baseH, s: min(max(baseS * 1.04, 0.40), 0.94), v: min(max(baseV * 0.80, 0.52), 0.78))
        let prismWarm = hsvToSRGB(h: baseH + 34.0, s: min(max(baseS * 0.78, 0.38), 0.82), v: 0.93)
        let prismCool = hsvToSRGB(h: baseH - 38.0, s: min(max(baseS * 0.72, 0.36), 0.80), v: 0.95)
        let prismSecondary = secondary.lerpOKLab(to: prismWarm, t: 0.36)
        let prismTertiary = tertiary.lerpOKLab(to: prismCool, t: 0.36)
        let pearlSpecular = dominant.lerpOKLab(to: .white, t: 0.82)
        let labelOuter = hsvToSRGB(h: baseH, s: min(max(baseS * 0.90, 0.35), 0.88), v: 0.76)
        let labelInner = hsvToSRGB(h: baseH + 18.0, s: min(max(baseS * 0.65, 0.25), 0.72), v: 0.92)

        return BreezeIridescentDiscPalette(
            coreDeep: coreDeep,
            coreRich: coreRich,
            prismWarm: prismWarm,
            prismCool: prismCool,
            prismSecondary: prismSecondary,
            prismTertiary: prismTertiary,
            pearlSpecular: pearlSpecular,
            labelOuter: labelOuter,
            labelInner: labelInner
        )
    }

    private static func srgbToHSV(_ c: SRGBColor) -> (h: Double, s: Double, v: Double) {
        let r = c.red, g = c.green, b = c.blue
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC

        var h = 0.0
        if delta > 1e-6 {
            if maxC == r {
                h = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == g {
                h = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                h = 60.0 * (((r - g) / delta) + 4.0)
            }
            if h < 0 { h += 360.0 }
        }
        let s = maxC > 1e-6 ? delta / maxC : 0.0
        return (h, s, maxC)
    }

    private static func hsvToSRGB(h: Double, s: Double, v: Double) -> SRGBColor {
        let wrappedH = ((h.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        let sat = min(max(s, 0.0), 1.0)
        let val = min(max(v, 0.0), 1.0)
        let c = val * sat
        let x = c * (1.0 - abs(((wrappedH / 60.0).truncatingRemainder(dividingBy: 2.0)) - 1.0))
        let m = val - c
        let (r1, g1, b1): (Double, Double, Double)
        switch wrappedH {
        case 0..<60: (r1, g1, b1) = (c, x, 0)
        case 60..<120: (r1, g1, b1) = (x, c, 0)
        case 120..<180: (r1, g1, b1) = (0, c, x)
        case 180..<240: (r1, g1, b1) = (0, x, c)
        case 240..<300: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        return SRGBColor(red: r1 + m, green: g1 + m, blue: b1 + m, alpha: 1.0)
    }
}

// MARK: - 2. Dynamic Cover Palette Loader & Ambient Header Wash

/// Observable cover palette holder that synchronously resolves 0ms cached palettes via `CoverPaletteExtractor`
/// and asynchronously extracts missing artwork URLs without frame stutters.
@Observable
@MainActor
public final class BreezeDetailCoverPaletteModel {
    public private(set) var dominantSRGB: SRGBColor
    public private(set) var secondarySRGB: SRGBColor
    public private(set) var tertiarySRGB: SRGBColor
    private var loadedKey: String = ""

    public init(
        fallbackDominant: SRGBColor = BreezeColorPalette.darkAbyss.brandPrimarySRGB,
        fallbackSecondary: SRGBColor = BreezeColorPalette.darkAbyss.cyanAccentSRGB,
        fallbackTertiary: SRGBColor = BreezeColorPalette.darkAbyss.violetAccentSRGB
    ) {
        self.dominantSRGB = fallbackDominant
        self.secondarySRGB = fallbackSecondary
        self.tertiarySRGB = fallbackTertiary
    }

    public var dominant: Color { dominantSRGB.swiftUIColor }
    public var secondary: Color { secondarySRGB.swiftUIColor }
    public var tertiary: Color { tertiarySRGB.swiftUIColor }

    public func readableAccent(isDark: Bool) -> Color {
        BreezeDetailStageMath.resolveReadableAccent(dominantSRGB, isDark: isDark).swiftUIColor
    }

    public func contrastInkOnDominant() -> Color {
        BreezeDetailStageMath.resolveContrastInkSRGB(on: dominantSRGB).swiftUIColor
    }

    public func loadIfNeeded(
        coverURL: String?,
        fallbackDominant: SRGBColor,
        fallbackSecondary: SRGBColor,
        fallbackTertiary: SRGBColor
    ) async {
        let trimmed = coverURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            if loadedKey != "__empty__" {
                loadedKey = "__empty__"
                withAnimation(.easeInOut(duration: 0.42)) {
                    dominantSRGB = fallbackDominant
                    secondarySRGB = fallbackSecondary
                    tertiarySRGB = fallbackTertiary
                }
            }
            return
        }

        if let cached = CoverPaletteExtractor.shared.resolveCachedSync(for: trimmed) {
            if loadedKey != trimmed {
                loadedKey = trimmed
                withAnimation(.easeInOut(duration: 0.42)) {
                    dominantSRGB = cached.dominantAccentSRGB
                    secondarySRGB = cached.secondaryAccentSRGB
                    tertiarySRGB = cached.tertiaryAccentSRGB
                }
            }
            return
        }

        guard loadedKey != trimmed else { return }
        loadedKey = trimmed

        let extracted = await CoverPaletteExtractor.shared.extractAsync(from: trimmed)
        guard !Task.isCancelled, loadedKey == trimmed else { return }
        if let extracted {
            withAnimation(.easeInOut(duration: 0.48)) {
                dominantSRGB = extracted.dominantAccentSRGB
                secondarySRGB = extracted.secondaryAccentSRGB
                tertiarySRGB = extracted.tertiaryAccentSRGB
            }
        }
    }
}

/// Full-bleed top ambient color halo backdrop that dissolves completely to transparent before the track list.
public struct BreezeDetailAmbientHeaderWash: View {
    public let dominant: Color
    public let secondary: Color
    public let tertiary: Color
    public let isDark: Bool
    public let maxHeight: CGFloat

    public init(
        dominant: Color,
        secondary: Color,
        tertiary: Color = .clear,
        isDark: Bool,
        maxHeight: CGFloat = 420
    ) {
        self.dominant = dominant
        self.secondary = secondary
        self.tertiary = tertiary
        self.isDark = isDark
        self.maxHeight = maxHeight
    }

    public var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                stops: [
                    .init(color: dominant.opacity(isDark ? 0.34 : 0.23), location: 0.0),
                    .init(color: secondary.opacity(isDark ? 0.18 : 0.13), location: 0.44),
                    .init(color: tertiary.opacity(isDark ? 0.07 : 0.04), location: 0.78),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: maxHeight)

            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let h = max(maxHeight, 1)
                ZStack {
                    RadialGradient(
                        colors: [dominant.opacity(isDark ? 0.28 : 0.18), .clear],
                        center: UnitPoint(x: 0.36, y: 0.28),
                        startRadius: 8,
                        endRadius: max(w * 0.58, h * 0.54)
                    )
                    RadialGradient(
                        colors: [secondary.opacity(isDark ? 0.20 : 0.13), .clear],
                        center: UnitPoint(x: 0.74, y: 0.26),
                        startRadius: 8,
                        endRadius: max(w * 0.48, h * 0.46)
                    )
                }
                .frame(width: w, height: h)
            }
            .frame(height: maxHeight)
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}

// MARK: - 3. Width-Decoupled Scroll-Revealed Marquee Title & Top-Bar Collapsed Play Pill

/// Width-decoupled continuous marquee title for detail navigation bars (1:1 Android `DetailScrollRevealedMarqueeTitle`):
/// - Measuring intrinsic text width independently of container bounds prevents phase resets when the top-bar
///   collapsed play pill expands or collapses beside the title;
/// - Uses 0-FPS static rendering when the title fits or `accessibilityReduceMotion` is enabled.
public struct BreezeDetailScrollRevealedMarqueeTitle: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    public let title: String
    public let isVisible: Bool
    public let color: Color
    public let fontSize: CGFloat

    @State private var containerWidth: CGFloat = 0
    @State private var textWidth: CGFloat = 0
    @State private var marqueeStartTime: TimeInterval = Date().timeIntervalSinceReferenceDate

    private let gapPt: CGFloat = 34
    private let speedPtPerSec: Double = 32
    private let dwellSeconds: Double = 1.6

    public init(
        title: String,
        isVisible: Bool,
        color: Color,
        fontSize: CGFloat = 17
    ) {
        self.title = title
        self.isVisible = isVisible
        self.color = color
        self.fontSize = fontSize
    }

    private var shouldScroll: Bool {
        isVisible && !reducedMotion && containerWidth > 20 && textWidth > containerWidth + 4
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            // Invisible natural-width probe (decoupled from container width changes)
            Text(title)
                .font(.system(size: fontSize, weight: .heavy, design: .rounded))
                .fixedSize(horizontal: true, vertical: true)
                .hidden()
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { textWidth = proxy.size.width }
                            .onChange(of: proxy.size.width) { _, w in textWidth = w }
                    }
                }

            GeometryReader { geo in
                let w = geo.size.width
                Group {
                    if shouldScroll {
                        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !shouldScroll)) { timeline in
                            let offset = marqueeOffset(at: timeline.date.timeIntervalSinceReferenceDate)
                            HStack(spacing: gapPt) {
                                titleLabel
                                titleLabel
                            }
                            .offset(x: -offset)
                        }
                        .mask {
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: .white, location: 0.04),
                                    .init(color: .white, location: 0.90),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        }
                    } else {
                        titleLabel
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(width: w, height: geo.size.height, alignment: .leading)
                .clipped()
                .onAppear { containerWidth = w }
                .onChange(of: w) { _, nextW in
                    // Update container width without resetting marqueeStartTime!
                    containerWidth = nextW
                }
            }
            .frame(height: fontSize + 8)
        }
        .opacity(isVisible ? 1.0 : 0.0)
        .offset(y: isVisible ? 0 : 6)
        .animation(.easeOut(duration: 0.22), value: isVisible)
        .onChange(of: title) { _, _ in
            marqueeStartTime = Date().timeIntervalSinceReferenceDate
        }
        .allowsHitTesting(false)
    }

    private var titleLabel: some View {
        Text(title)
            .font(.system(size: fontSize, weight: .heavy, design: .rounded))
            .foregroundStyle(color)
            .fixedSize(horizontal: true, vertical: true)
    }

    private func marqueeOffset(at now: TimeInterval) -> CGFloat {
        let cycleDistance = Double(textWidth + gapPt)
        guard cycleDistance > 1 else { return 0 }
        let travelDuration = cycleDistance / speedPtPerSec
        let fullPeriod = dwellSeconds + travelDuration
        let elapsed = max(0, now - marqueeStartTime).truncatingRemainder(dividingBy: fullPeriod)
        guard elapsed > dwellSeconds else { return 0 }
        return CGFloat((elapsed - dwellSeconds) * speedPtPerSec)
    }
}

/// Top-bar collapsed play pill revealed smoothly once the hero play button scrolls offscreen.
public struct BreezeDetailTopBarCollapsedPlayPill: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    public let isVisible: Bool
    public let accentSRGB: SRGBColor
    public let label: String
    public let action: () -> Void

    public init(
        isVisible: Bool,
        accentSRGB: SRGBColor,
        label: String = "播放",
        action: @escaping () -> Void
    ) {
        self.isVisible = isVisible
        self.accentSRGB = accentSRGB
        self.label = label
        self.action = action
    }

    public var body: some View {
        if isVisible {
            let ink = BreezeDetailStageMath.resolveContrastInkSRGB(on: accentSRGB).swiftUIColor
            Button {
                BreezeHaptics.mediumImpact()
                action()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10.5, weight: .black))
                    Text(label)
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                }
                .foregroundStyle(ink)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(accentSRGB.swiftUIColor, in: Capsule())
                .shadow(color: accentSRGB.swiftUIColor.opacity(0.32), radius: 7, x: 0, y: 3)
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
            .transition(
                reducedMotion
                    ? .opacity
                    : .scale(scale: 0.86, anchor: .trailing).combined(with: .opacity)
            )
        }
    }
}

// MARK: - 4. Detail Hero Action Buttons (64pt Play Orb, Flank Pill w/ Badge, Wide Primary Play, Shuffle)

/// 64pt centered luminous gradient play orb button (1:1 Android `DetailCenterPlayOrbButton`).
public struct BreezeDetailCenterPlayOrbButton: View {
    public let dominantSRGB: SRGBColor
    public let secondarySRGB: SRGBColor
    public let isEnabled: Bool
    public let size: CGFloat
    public let accessibilityLabel: String
    public let action: () -> Void

    public init(
        dominantSRGB: SRGBColor,
        secondarySRGB: SRGBColor,
        isEnabled: Bool = true,
        size: CGFloat = 64,
        accessibilityLabel: String = "播放全部",
        action: @escaping () -> Void
    ) {
        self.dominantSRGB = dominantSRGB
        self.secondarySRGB = secondarySRGB
        self.isEnabled = isEnabled
        self.size = size
        self.accessibilityLabel = accessibilityLabel
        self.action = action
    }

    public var body: some View {
        let ink = BreezeDetailStageMath.resolveContrastInkSRGB(on: dominantSRGB).swiftUIColor
        Button {
            BreezeHaptics.mediumImpact()
            action()
        } label: {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                dominantSRGB.swiftUIColor,
                                dominantSRGB.lerpOKLab(to: secondarySRGB, t: 0.45).swiftUIColor
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: size, height: size)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.42), .clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .shadow(color: dominantSRGB.swiftUIColor.opacity(0.42), radius: 14, x: 0, y: 7)

                Image(systemName: "play.fill")
                    .font(.system(size: size * 0.37, weight: .bold))
                    .foregroundStyle(ink)
                    .offset(x: 2)
            }
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1.0 : 0.46)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// Flanking soft translucent action pill with optional compact numeric corner badge (1:1 Android `DetailSoftFlankPillButton`).
public struct BreezeDetailSoftFlankPillButton: View {
    @Environment(\.breezeThemePalette) private var palette

    public let icon: String
    public let label: String
    public let badgeCount: Int
    public let tint: Color
    public let isActive: Bool
    public let isEnabled: Bool
    public let action: () -> Void

    public init(
        icon: String,
        label: String,
        badgeCount: Int = 0,
        tint: Color,
        isActive: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.label = label
        self.badgeCount = badgeCount
        self.tint = tint
        self.isActive = isActive
        self.isEnabled = isEnabled
        self.action = action
    }

    public var body: some View {
        let badgeText = BreezeDetailStageMath.formatCompactBadgeCount(badgeCount)
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            HStack(spacing: 5.5) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isActive ? tint : palette.textPrimary)
                Text(label)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(isActive ? tint : palette.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: true)
            }
            .padding(.horizontal, 15)
            .frame(minWidth: 88, minHeight: 42)
            .background(
                isActive
                    ? tint.opacity(palette.isDark ? 0.22 : 0.14)
                    : palette.textPrimary.opacity(palette.isDark ? 0.09 : 0.065),
                in: Capsule()
            )
            .overlay(alignment: .topTrailing) {
                if !badgeText.isEmpty {
                    Text(badgeText)
                        .font(.system(size: 9.5, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(tint, in: Capsule())
                        .offset(x: 4, y: -5)
                }
            }
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.92))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1.0 : 0.48)
    }
}

/// Wide luminous gradient play button for Album / Liked / Recent / Daily stages.
public struct BreezeDetailWidePrimaryPlayButton: View {
    public let label: String
    public let accentSRGB: SRGBColor
    public let secondaryAccentSRGB: SRGBColor
    public let isEnabled: Bool
    public let height: CGFloat
    public let action: () -> Void

    public init(
        label: String,
        accentSRGB: SRGBColor,
        secondaryAccentSRGB: SRGBColor,
        isEnabled: Bool = true,
        height: CGFloat = 48,
        action: @escaping () -> Void
    ) {
        self.label = label
        self.accentSRGB = accentSRGB
        self.secondaryAccentSRGB = secondaryAccentSRGB
        self.isEnabled = isEnabled
        self.height = height
        self.action = action
    }

    public var body: some View {
        let ink = BreezeDetailStageMath.resolveContrastInkSRGB(on: accentSRGB).swiftUIColor
        Button {
            BreezeHaptics.mediumImpact()
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .bold))
                Text(label)
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(
                LinearGradient(
                    colors: [
                        accentSRGB.swiftUIColor,
                        accentSRGB.lerpOKLab(to: secondaryAccentSRGB, t: 0.52).swiftUIColor
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: Capsule()
            )
            .shadow(color: accentSRGB.swiftUIColor.opacity(0.32), radius: 10, x: 0, y: 5)
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1.0 : 0.45)
    }
}

/// Pure circular icon shuffle button paired with `BreezeDetailWidePrimaryPlayButton`.
public struct BreezeDetailShuffleIconButton: View {
    @Environment(\.breezeThemePalette) private var palette

    public let tint: Color
    public let size: CGFloat
    public let isEnabled: Bool
    public let action: () -> Void

    public init(
        tint: Color,
        size: CGFloat = 48,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.tint = tint
        self.size = size
        self.isEnabled = isEnabled
        self.action = action
    }

    public var body: some View {
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            Image(systemName: "shuffle")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(tint.opacity(palette.isDark ? 0.20 : 0.13), in: Circle())
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1.0 : 0.45)
        .accessibilityLabel("随机播放")
    }
}

// MARK: - 5. Fixed-Width Drop-Down Intro Popover (Never Shifts Cover Layout)

/// Compact clickable teaser + anchored overlay card displaying full playlist/album/rank description without shifting layout.
public struct BreezeDetailIntroTeaserRow: View {
    @Environment(\.breezeThemePalette) private var palette

    public let introText: String
    public let accentColor: Color
    public let onTap: () -> Void

    public init(introText: String, accentColor: Color, onTap: @escaping () -> Void) {
        self.introText = introText
        self.accentColor = accentColor
        self.onTap = onTap
    }

    public var body: some View {
        let cleaned = introText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty {
            Button {
                BreezeHaptics.selection()
                onTap()
            } label: {
                HStack(spacing: 4) {
                    Text(cleaned.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accentColor.opacity(0.85))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    palette.textPrimary.opacity(palette.isDark ? 0.06 : 0.045),
                    in: Capsule()
                )
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
            .frame(maxWidth: 320)
        }
    }
}

/// Overlay modal popover showing full description inside a fixed-width floating frosted card.
public struct BreezeDetailIntroAnchoredOverlay: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    @Binding public var isPresented: Bool
    public let title: String
    public let subtitle: String
    public let introText: String
    public let accentColor: Color

    public init(
        isPresented: Binding<Bool>,
        title: String,
        subtitle: String = "",
        introText: String,
        accentColor: Color
    ) {
        self._isPresented = isPresented
        self.title = title
        self.subtitle = subtitle
        self.introText = introText
        self.accentColor = accentColor
    }

    public var body: some View {
        if isPresented {
            ZStack {
                Color.black.opacity(palette.isDark ? 0.45 : 0.24)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.18)) {
                            isPresented = false
                        }
                    }

                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title)
                                .font(.system(size: 16, weight: .heavy, design: .rounded))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(2)
                            if !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(accentColor)
                            }
                        }
                        Spacer(minLength: 8)
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) {
                                isPresented = false
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(palette.textSecondary)
                                .frame(width: 30, height: 30)
                                .background(palette.elevatedCardSurface, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }

                    Divider().overlay(palette.divider)

                    ScrollView(.vertical, showsIndicators: true) {
                        Text(introText.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(.system(size: 13.5, weight: .regular))
                            .lineSpacing(4.5)
                            .foregroundStyle(palette.textPrimary.opacity(0.92))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 260)
                }
                .padding(18)
                .frame(maxWidth: 332)
                .background(palette.sheetSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(palette.textPrimary.opacity(palette.isDark ? 0.10 : 0.08), lineWidth: 0.6)
                )
                .shadow(color: Color.black.opacity(palette.isDark ? 0.52 : 0.18), radius: 24, x: 0, y: 12)
                .padding(.horizontal, 24)
                .transition(
                    reducedMotion
                        ? .opacity
                        : .scale(scale: 0.92, anchor: .top).combined(with: .opacity)
                )
            }
            .zIndex(80)
        }
    }
}

// MARK: - 6. Transparent Acrylic Jewel Case + Iridescent Optical Disc (1:1 Android AlbumJewelCaseArtwork.kt)

/// Signature album detail hero combining a transparent acrylic jewel case (frosted ribbed hinge spine,
/// hinge crease highlight, diagonal glass specular) with a peeking cover-dominant iridescent optical disc
/// (22 concentric micro-grooves, conical rainbow specular sweep rotating with scroll, and color center label).
public struct BreezeAlbumJewelCaseArtwork<CoverContent: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    public let albumId: String
    public let dominantSRGB: SRGBColor
    public let secondarySRGB: SRGBColor
    public let tertiarySRGB: SRGBColor
    public let caseSize: CGFloat
    public let discSize: CGFloat
    public let peekDistance: CGFloat
    public let scrollOffsetPt: CGFloat
    public let onTap: () -> Void
    private let coverContent: () -> CoverContent

    @State private var peekProgress: CGFloat = 0.36

    public init(
        albumId: String,
        dominantSRGB: SRGBColor,
        secondarySRGB: SRGBColor,
        tertiarySRGB: SRGBColor,
        caseSize: CGFloat = 154,
        discSize: CGFloat = 144,
        peekDistance: CGFloat = 64,
        scrollOffsetPt: CGFloat = 0,
        onTap: @escaping () -> Void = {},
        @ViewBuilder coverContent: @escaping () -> CoverContent
    ) {
        self.albumId = albumId
        self.dominantSRGB = dominantSRGB
        self.secondarySRGB = secondarySRGB
        self.tertiarySRGB = tertiarySRGB
        self.caseSize = caseSize
        self.discSize = discSize
        self.peekDistance = peekDistance
        self.scrollOffsetPt = scrollOffsetPt
        self.onTap = onTap
        self.coverContent = coverContent
    }

    public var body: some View {
        let totalWidth = caseSize + peekDistance
        let totalHeight = caseSize + 8
        let caseCorner: CGFloat = 15
        let spineWidth = min(max(caseSize * 0.088, 11), 15)
        let maxDiscOffsetX = caseSize - discSize + peekDistance
        let minDiscOffsetX = caseSize - discSize + peekDistance * 0.24
        let discOffsetX = minDiscOffsetX + (maxDiscOffsetX - minDiscOffsetX) * min(max(peekProgress, 0), 1)
        let discPalette = BreezeDetailStageMath.deriveIridescentDiscPalette(
            dominant: dominantSRGB,
            secondary: secondarySRGB,
            tertiary: tertiarySRGB
        )
        let scrollAngle = reducedMotion ? 0.0 : Double(min(max(scrollOffsetPt, 0), 600)) * 0.075

        Button {
            BreezeHaptics.selection()
            onTap()
        } label: {
            ZStack(alignment: .leading) {
                // 1. Peeking Iridescent Optical Disc (22 concentric micro-grooves + sweep prism + label)
                Canvas { context, size in
                    let r = min(size.width, size.height) * 0.5
                    let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let fullOval = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))

                    // Soft floating drop shadow beneath disc
                    let shadowCenter = CGPoint(x: center.x + 2, y: center.y + 6)
                    let shadowR = r * 1.06
                    context.fill(
                        Path(ellipseIn: CGRect(x: shadowCenter.x - shadowR, y: shadowCenter.y - shadowR, width: shadowR * 2, height: shadowR * 2)),
                        with: .radialGradient(
                            Gradient(colors: [
                                Color.black.opacity(palette.isDark ? 0.42 : 0.24),
                                discPalette.coreDeep.swiftUIColor.opacity(palette.isDark ? 0.16 : 0.10),
                                .clear
                            ]),
                            center: shadowCenter,
                            startRadius: 0,
                            endRadius: shadowR
                        )
                    )

                    context.drawLayer { layer in
                        layer.clip(to: fullOval)

                        // 1a. Dominant-anchored deep radial base
                        layer.fill(
                            fullOval,
                            with: .radialGradient(
                                Gradient(stops: [
                                    .init(color: discPalette.coreDeep.swiftUIColor, location: 0.0),
                                    .init(color: discPalette.coreRich.swiftUIColor, location: 0.42),
                                    .init(color: discPalette.coreRich.lerpOKLab(to: discPalette.coreDeep, t: 0.35).swiftUIColor, location: 0.78),
                                    .init(color: discPalette.coreDeep.swiftUIColor, location: 1.0)
                                ]),
                                center: center,
                                startRadius: 0,
                                endRadius: r
                            )
                        )

                        // 1b. Rotating dual-bowtie iridescent conical specular sweep
                        var sweepCtx = layer
                        sweepCtx.translateBy(x: center.x, y: center.y)
                        sweepCtx.rotate(by: .degrees(-26.0 + scrollAngle))
                        sweepCtx.translateBy(x: -center.x, y: -center.y)
                        sweepCtx.fill(
                            fullOval,
                            with: .conicGradient(
                                Gradient(stops: [
                                    .init(color: discPalette.coreDeep.swiftUIColor.opacity(0.85), location: 0.00),
                                    .init(color: discPalette.coreRich.swiftUIColor.opacity(0.88), location: 0.09),
                                    .init(color: discPalette.prismWarm.swiftUIColor.opacity(0.84), location: 0.17),
                                    .init(color: discPalette.pearlSpecular.swiftUIColor.opacity(0.86), location: 0.23),
                                    .init(color: discPalette.prismCool.swiftUIColor.opacity(0.82), location: 0.29),
                                    .init(color: discPalette.coreRich.swiftUIColor.opacity(0.84), location: 0.38),
                                    .init(color: discPalette.coreDeep.swiftUIColor.opacity(0.86), location: 0.49),
                                    .init(color: discPalette.prismSecondary.swiftUIColor.opacity(0.82), location: 0.59),
                                    .init(color: discPalette.prismTertiary.swiftUIColor.opacity(0.80), location: 0.67),
                                    .init(color: discPalette.pearlSpecular.swiftUIColor.opacity(0.84), location: 0.73),
                                    .init(color: discPalette.prismWarm.swiftUIColor.opacity(0.78), location: 0.80),
                                    .init(color: discPalette.coreRich.swiftUIColor.opacity(0.84), location: 0.90),
                                    .init(color: discPalette.coreDeep.swiftUIColor.opacity(0.85), location: 1.00)
                                ]),
                                center: center
                            )
                        )

                        // 1c. Mother-of-pearl radial interference halo
                        layer.fill(
                            fullOval,
                            with: .radialGradient(
                                Gradient(stops: [
                                    .init(color: .clear, location: 0.34),
                                    .init(color: discPalette.prismCool.swiftUIColor.opacity(0.22), location: 0.58),
                                    .init(color: discPalette.prismWarm.swiftUIColor.opacity(0.18), location: 0.76),
                                    .init(color: Color.white.opacity(0.14), location: 0.94),
                                    .init(color: .clear, location: 1.0)
                                ]),
                                center: center,
                                startRadius: 0,
                                endRadius: r
                            )
                        )

                        // 1d. 22 fine concentric micro-grooves + 2 track divider rings
                        let grooveCount = 22
                        let grooveStart = r * 0.39
                        let grooveEnd = r * 0.945
                        for idx in 0..<grooveCount {
                            let gr = grooveStart + (grooveEnd - grooveStart) * (CGFloat(idx) / CGFloat(grooveCount - 1))
                            let gPath = Path(ellipseIn: CGRect(x: center.x - gr, y: center.y - gr, width: gr * 2, height: gr * 2))
                            layer.stroke(
                                gPath,
                                with: .color(idx % 2 == 0 ? Color.white.opacity(0.13) : Color.black.opacity(0.18)),
                                lineWidth: 0.55
                            )
                        }
                        for (ratio, lw, alpha) in [(CGFloat(0.57), CGFloat(1.2), 0.16), (CGFloat(0.78), CGFloat(1.1), 0.14)] {
                            let tr = r * ratio
                            layer.stroke(
                                Path(ellipseIn: CGRect(x: center.x - tr, y: center.y - tr, width: tr * 2, height: tr * 2)),
                                with: .color(Color.black.opacity(alpha)),
                                lineWidth: lw
                            )
                        }

                        // 1e. Jewel case occlusion shadow cast onto the left side of the disc
                        let occW = r * 1.12
                        layer.fill(
                            Path(CGRect(x: 0, y: 0, width: occW, height: size.height)),
                            with: .linearGradient(
                                Gradient(stops: [
                                    .init(color: Color.black.opacity(0.50), location: 0.0),
                                    .init(color: Color.black.opacity(0.24), location: 0.42),
                                    .init(color: Color.black.opacity(0.06), location: 0.72),
                                    .init(color: .clear, location: 1.0)
                                ]),
                                startPoint: .zero,
                                endPoint: CGPoint(x: occW, y: 0)
                            )
                        )

                        // 1f. Collector center label + frosted clamp ring + spindle hole
                        let labelR = r * 0.33
                        let labelPath = Path(ellipseIn: CGRect(x: center.x - labelR, y: center.y - labelR, width: labelR * 2, height: labelR * 2))
                        layer.fill(
                            labelPath,
                            with: .radialGradient(
                                Gradient(colors: [discPalette.labelInner.swiftUIColor, discPalette.labelOuter.swiftUIColor]),
                                center: CGPoint(x: center.x - labelR * 0.2, y: center.y - labelR * 0.2),
                                startRadius: 0,
                                endRadius: labelR * 1.25
                            )
                        )
                        layer.stroke(labelPath, with: .color(Color.white.opacity(0.42)), lineWidth: 0.9)

                        let innerRingR = labelR * 0.68
                        layer.stroke(
                            Path(ellipseIn: CGRect(x: center.x - innerRingR, y: center.y - innerRingR, width: innerRingR * 2, height: innerRingR * 2)),
                            with: .color(Color.white.opacity(0.24)),
                            lineWidth: 0.6
                        )

                        let clampR = r * 0.14
                        layer.fill(
                            Path(ellipseIn: CGRect(x: center.x - clampR, y: center.y - clampR, width: clampR * 2, height: clampR * 2)),
                            with: .color(Color.white.opacity(0.30))
                        )

                        let spindleR = r * 0.082
                        let spindlePath = Path(ellipseIn: CGRect(x: center.x - spindleR, y: center.y - spindleR, width: spindleR * 2, height: spindleR * 2))
                        layer.fill(spindlePath, with: .color(palette.isDark ? Color(rgbHex: 0x101318) : Color(rgbHex: 0x222731)))
                        layer.stroke(spindlePath, with: .color(Color.white.opacity(0.45)), lineWidth: 0.7)

                        // 1g. Crystal outer bevel highlight
                        let rimR = r - 0.6
                        layer.stroke(
                            Path(ellipseIn: CGRect(x: center.x - rimR, y: center.y - rimR, width: rimR * 2, height: rimR * 2)),
                            with: .linearGradient(
                                Gradient(colors: [
                                    Color.white.opacity(0.62),
                                    discPalette.prismWarm.swiftUIColor.opacity(0.35),
                                    Color.white.opacity(0.32)
                                ]),
                                startPoint: .zero,
                                endPoint: CGPoint(x: size.width, y: size.height)
                            ),
                            lineWidth: 1.2
                        )
                    }
                }
                .frame(width: discSize, height: discSize)
                .offset(x: discOffsetX)

                // 2. Transparent Acrylic Jewel Case (Ribbed Spine + Album Booklet + Glass Specular)
                HStack(spacing: 0) {
                    // 2a. Semi-transparent acrylic ribbed hinge spine (12 horizontal flutes + top/bottom hinge tabs)
                    Canvas { context, size in
                        let baseTone = palette.isDark
                            ? SRGBColor(rgbHex: 0x1A1F2B).lerpOKLab(to: dominantSRGB, t: 0.24).swiftUIColor
                            : SRGBColor(rgbHex: 0xF2F4F8).lerpOKLab(to: dominantSRGB, t: 0.14).swiftUIColor
                        context.fill(
                            Path(CGRect(origin: .zero, size: size)),
                            with: .linearGradient(
                                Gradient(stops: [
                                    .init(color: Color.white.opacity(palette.isDark ? 0.26 : 0.65), location: 0.0),
                                    .init(color: baseTone.opacity(0.96), location: 0.28),
                                    .init(color: baseTone.opacity(0.88), location: 0.76),
                                    .init(color: Color.black.opacity(palette.isDark ? 0.45 : 0.18), location: 1.0)
                                ]),
                                startPoint: .zero,
                                endPoint: CGPoint(x: size.width, y: 0)
                            )
                        )

                        let fluteCount = 12
                        let fluteStart = size.height * 0.18
                        let fluteEnd = size.height * 0.82
                        let lineStartX: CGFloat = 2
                        let lineEndX = max(lineStartX + 1, size.width - 2.5)
                        for idx in 0..<fluteCount {
                            let y = fluteStart + (fluteEnd - fluteStart) * (CGFloat(idx) / CGFloat(fluteCount - 1))
                            var lightLine = Path()
                            lightLine.move(to: CGPoint(x: lineStartX, y: y))
                            lightLine.addLine(to: CGPoint(x: lineEndX, y: y))
                            context.stroke(lightLine, with: .color(Color.white.opacity(palette.isDark ? 0.14 : 0.45)), lineWidth: 0.7)

                            var darkLine = Path()
                            darkLine.move(to: CGPoint(x: lineStartX, y: y + 0.7))
                            darkLine.addLine(to: CGPoint(x: lineEndX, y: y + 0.7))
                            context.stroke(darkLine, with: .color(Color.black.opacity(palette.isDark ? 0.22 : 0.08)), lineWidth: 0.7)
                        }

                        let tabW = size.width * 0.56
                        let tabH: CGFloat = 7
                        let tabX = (size.width - tabW) * 0.45
                        let tabColor = Color.white.opacity(palette.isDark ? 0.24 : 0.62)
                        context.fill(
                            Path(roundedRect: CGRect(x: tabX, y: 10, width: tabW, height: tabH), cornerRadius: 2),
                            with: .color(tabColor)
                        )
                        context.fill(
                            Path(roundedRect: CGRect(x: tabX, y: size.height - 10 - tabH, width: tabW, height: tabH), cornerRadius: 2),
                            with: .color(tabColor)
                        )
                    }
                    .frame(width: spineWidth, height: caseSize)

                    // 2b. Album booklet cover area
                    ZStack {
                        LinearGradient(
                            colors: [dominantSRGB.swiftUIColor, BreezeColorPalette.darkAbyss.brandPrimary],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        coverContent()
                    }
                    .frame(width: caseSize - spineWidth, height: caseSize)
                    .clipped()
                }
                .overlay {
                    // 2c. Acrylic cover glass specular, hinge crease shadow/highlight, and crystal edge rim
                    Canvas { context, size in
                        var creaseShadow = Path()
                        creaseShadow.move(to: CGPoint(x: spineWidth, y: 0))
                        creaseShadow.addLine(to: CGPoint(x: spineWidth, y: size.height))
                        context.stroke(creaseShadow, with: .color(Color.black.opacity(0.24)), lineWidth: 1.0)

                        var creaseHighlight = Path()
                        creaseHighlight.move(to: CGPoint(x: spineWidth + 1, y: 0))
                        creaseHighlight.addLine(to: CGPoint(x: spineWidth + 1, y: size.height))
                        context.stroke(creaseHighlight, with: .color(Color.white.opacity(0.28)), lineWidth: 0.8)

                        context.fill(
                            Path(CGRect(origin: .zero, size: size)),
                            with: .linearGradient(
                                Gradient(stops: [
                                    .init(color: Color.white.opacity(0.18), location: 0.00),
                                    .init(color: Color.white.opacity(0.05), location: 0.26),
                                    .init(color: .clear, location: 0.48),
                                    .init(color: .clear, location: 0.78),
                                    .init(color: Color.white.opacity(0.07), location: 1.00)
                                ]),
                                startPoint: .zero,
                                endPoint: CGPoint(x: size.width, y: size.height)
                            )
                        )

                        context.fill(
                            Path(CGRect(x: 0, y: 0, width: size.width, height: 3)),
                            with: .linearGradient(
                                Gradient(colors: [Color.white.opacity(0.32), .clear]),
                                startPoint: .zero,
                                endPoint: CGPoint(x: 0, y: 3)
                            )
                        )

                        context.fill(
                            Path(CGRect(x: size.width - 2.5, y: 0, width: 2.5, height: size.height)),
                            with: .linearGradient(
                                Gradient(colors: [.clear, Color.white.opacity(0.24)]),
                                startPoint: CGPoint(x: size.width - 2.5, y: 0),
                                endPoint: CGPoint(x: size.width, y: 0)
                            )
                        )
                    }
                    .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: caseCorner, style: .continuous))
                .shadow(
                    color: Color.black.opacity(palette.isDark ? 0.50 : 0.22),
                    radius: 16,
                    x: 0,
                    y: 8
                )
            }
            .frame(width: totalWidth, height: totalHeight, alignment: .leading)
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
        .onAppear {
            if reducedMotion {
                peekProgress = 1.0
            } else {
                peekProgress = 0.36
                withAnimation(.spring(duration: 0.56, bounce: 0.14)) {
                    peekProgress = 1.0
                }
            }
        }
        .onChange(of: albumId) { _, _ in
            if reducedMotion {
                peekProgress = 1.0
            } else {
                peekProgress = 0.36
                withAnimation(.spring(duration: 0.56, bounce: 0.14)) {
                    peekProgress = 1.0
                }
            }
        }
    }
}

// MARK: - 7. Three Special Editorial Stages (Liked Vertical Gallery, Recent Echo Stack, Daily 3-Card Stage)

/// Visual style for the two special library playlists (`liked` vertical gallery stack / `recent` horizontal echo stack).
public enum BreezeSpecialPlaylistStageKind: Sendable {
    case likedVerticalGallery
    case recentHorizontalEcho
}

/// Editorial stacked cover stage for "我喜欢" (vertical 3-card gallery fan) and "最近播放" (horizontal symmetric echo stack).
public struct BreezeSpecialEditorialStageArtwork<PlateContent: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    public let kind: BreezeSpecialPlaylistStageKind
    public let primaryCoverURL: String
    public let peekCoverURLs: [String]
    public let hasCustomCover: Bool
    public let accentColor: Color
    public let secondaryAccentColor: Color
    public let dominantGlowColor: Color
    public let coverSize: CGFloat
    public let scrollOffsetPt: CGFloat
    public let onTapPrimary: () -> Void
    private let renderCover: (_ url: String, _ size: CGFloat, _ cornerRadius: CGFloat) -> PlateContent

    public init(
        kind: BreezeSpecialPlaylistStageKind,
        primaryCoverURL: String,
        peekCoverURLs: [String],
        hasCustomCover: Bool = false,
        accentColor: Color,
        secondaryAccentColor: Color,
        dominantGlowColor: Color? = nil,
        coverSize: CGFloat = 180,
        scrollOffsetPt: CGFloat = 0,
        onTapPrimary: @escaping () -> Void = {},
        @ViewBuilder renderCover: @escaping (_ url: String, _ size: CGFloat, _ cornerRadius: CGFloat) -> PlateContent
    ) {
        self.kind = kind
        self.primaryCoverURL = primaryCoverURL
        self.peekCoverURLs = peekCoverURLs
        self.hasCustomCover = hasCustomCover
        self.accentColor = accentColor
        self.secondaryAccentColor = secondaryAccentColor
        self.dominantGlowColor = dominantGlowColor ?? accentColor
        self.coverSize = coverSize
        self.scrollOffsetPt = scrollOffsetPt
        self.onTapPrimary = onTapPrimary
        self.renderCover = renderCover
    }

    public var body: some View {
        let isLiked = kind == .likedVerticalGallery
        let t = reducedMotion ? 0.0 : Double(min(max(scrollOffsetPt, 0), 420)) / 420.0
        let effectivePeeks = (isLiked && hasCustomCover) ? [] : peekCoverURLs
        let stageW = isLiked ? coverSize + 12 : coverSize * 1.38
        let stageH = isLiked ? coverSize + 20 : coverSize + 8

        ZStack(alignment: isLiked ? .bottom : .center) {
            // Ambient glow behind the stack
            RadialGradient(
                colors: [
                    dominantGlowColor.opacity(palette.isDark ? 0.34 : 0.22),
                    accentColor.opacity(palette.isDark ? 0.16 : 0.10),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: 0.56),
                startRadius: 10,
                endRadius: max(stageW, stageH) * 0.72
            )
            .allowsHitTesting(false)

            if isLiked {
                // Back-most vertical gallery card (#2)
                peekPlate(
                    url: effectivePeeks.count > 1 ? effectivePeeks[1] : nil,
                    size: coverSize * 0.74,
                    cornerRadius: 21,
                    dimAlpha: 0.44,
                    fallbackAlpha: palette.isDark ? 0.26 : 0.20
                )
                .frame(maxHeight: .infinity, alignment: .top)
                .offset(y: CGFloat(7.0 * t))
                .scaleEffect(CGFloat(1.0 - 0.05 * t))
                .opacity(1.0 - 0.28 * t)

                // Mid vertical gallery card (#1)
                peekPlate(
                    url: effectivePeeks.first,
                    size: coverSize * 0.87,
                    cornerRadius: 24,
                    dimAlpha: 0.24,
                    fallbackAlpha: palette.isDark ? 0.40 : 0.30
                )
                .frame(maxHeight: .infinity, alignment: .top)
                .offset(y: 10 + CGFloat(3.5 * t))
                .scaleEffect(CGFloat(1.0 - 0.05 * t))
                .opacity(1.0 - 0.20 * t)
            } else {
                // Symmetric horizontal echo stack (left & right wing covers without tilt)
                let sideSize = coverSize * 0.78
                let sideOffset = coverSize * 0.30

                peekPlate(
                    url: effectivePeeks.first,
                    size: sideSize,
                    cornerRadius: 23,
                    dimAlpha: 0.34,
                    fallbackAlpha: palette.isDark ? 0.32 : 0.24
                )
                .offset(x: -sideOffset + CGFloat(14.0 * t))
                .scaleEffect(CGFloat(1.0 - 0.06 * t))
                .opacity(1.0 - 0.26 * t)

                peekPlate(
                    url: effectivePeeks.count > 1 ? effectivePeeks[1] : nil,
                    size: sideSize,
                    cornerRadius: 23,
                    dimAlpha: 0.34,
                    fallbackAlpha: palette.isDark ? 0.28 : 0.20
                )
                .offset(x: sideOffset - CGFloat(14.0 * t))
                .scaleEffect(CGFloat(1.0 - 0.06 * t))
                .opacity(1.0 - 0.26 * t)
            }

            // Foreground primary cover
            Button {
                BreezeHaptics.selection()
                onTapPrimary()
            } label: {
                ZStack {
                    if primaryCoverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        specialEmptyFallbackCanvas(isLiked: isLiked)
                    } else {
                        renderCover(primaryCoverURL, coverSize, 26)
                            .overlay(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.14), location: 0.0),
                                        .init(color: Color.white.opacity(0.02), location: 0.28),
                                        .init(color: .clear, location: 0.64),
                                        .init(color: Color.black.opacity(0.10), location: 1.0)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                .allowsHitTesting(false)
                            )
                            .overlay(alignment: .top) {
                                LinearGradient(
                                    colors: [Color.white.opacity(0.28), .clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: 2.8)
                                .allowsHitTesting(false)
                            }
                    }
                }
                .frame(width: coverSize, height: coverSize)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(
                    color: Color.black.opacity((palette.isDark ? 0.46 : 0.20) * (1.0 - 0.14 * t)),
                    radius: 18,
                    x: 0,
                    y: 9
                )
                .scaleEffect(CGFloat(1.0 - 0.06 * t))
                .opacity(1.0 - 0.14 * t)
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
        }
        .frame(width: stageW, height: stageH)
    }

    private func peekPlate(
        url: String?,
        size: CGFloat,
        cornerRadius: CGFloat,
        dimAlpha: Double,
        fallbackAlpha: Double
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return ZStack {
            LinearGradient(
                colors: [
                    accentColor.opacity(fallbackAlpha),
                    secondaryAccentColor.opacity(fallbackAlpha * 0.68)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let url, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                renderCover(url, size, cornerRadius)
                    .overlay(
                        (palette.isDark ? Color(rgbHex: 0x0C1018).opacity(dimAlpha) : Color.white.opacity(dimAlpha * 0.72))
                            .allowsHitTesting(false)
                    )
            }
        }
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [Color.white.opacity(palette.isDark ? 0.20 : 0.34), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 2.2)
            .allowsHitTesting(false)
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .shadow(color: Color.black.opacity(palette.isDark ? 0.30 : 0.12), radius: 10, x: 0, y: 5)
    }

    private func specialEmptyFallbackCanvas(isLiked: Bool) -> some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let center = CGPoint(x: w * 0.5, y: h * 0.5)
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: accentColor, location: 0.0),
                        .init(color: secondaryAccentColor, location: 0.52),
                        .init(color: isLiked ? Color(rgbHex: 0x881337) : Color(rgbHex: 0x0F3B6C), location: 1.0)
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: w, y: h)
                )
            )

            let highlightCenter = CGPoint(x: w * 0.20, y: h * 0.18)
            context.fill(
                Path(ellipseIn: CGRect(x: highlightCenter.x - w * 0.62, y: highlightCenter.y - w * 0.62, width: w * 1.24, height: w * 1.24)),
                with: .radialGradient(
                    Gradient(colors: [(isLiked ? Color(rgbHex: 0xFFD6CE) : Color(rgbHex: 0xCCFBF1)).opacity(0.54), .clear]),
                    center: highlightCenter,
                    startRadius: 0,
                    endRadius: w * 0.62
                )
            )

            if isLiked {
                let hc = CGPoint(x: center.x, y: center.y + h * 0.02)
                let outerHeart = sculptedHeartPath(center: hc, heartSize: w * 0.48)
                let innerHeart = sculptedHeartPath(center: hc, heartSize: w * 0.39)
                context.fill(outerHeart, with: .color(Color.white.opacity(0.24)))
                context.fill(
                    innerHeart,
                    with: .linearGradient(
                        Gradient(colors: [Color.white.opacity(0.98), Color(rgbHex: 0xFFE4E6).opacity(0.90)]),
                        startPoint: CGPoint(x: center.x - w * 0.2, y: center.y - h * 0.2),
                        endPoint: CGPoint(x: center.x + w * 0.2, y: center.y + h * 0.2)
                    )
                )
            } else {
                let dialR = w * 0.22
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - dialR * 1.24, y: center.y - dialR * 1.24, width: dialR * 2.48, height: dialR * 2.48)),
                    with: .color(Color.white.opacity(0.22))
                )
                var arc = Path()
                arc.addArc(center: center, radius: dialR, startAngle: .degrees(-120), endAngle: .degrees(170), clockwise: false)
                context.stroke(arc, with: .color(Color.white.opacity(0.92)), style: StrokeStyle(lineWidth: 3, lineCap: .round))

                var hand1 = Path()
                hand1.move(to: center)
                hand1.addLine(to: CGPoint(x: center.x, y: center.y - dialR * 0.52))
                context.stroke(hand1, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round))

                var hand2 = Path()
                hand2.move(to: center)
                hand2.addLine(to: CGPoint(x: center.x + dialR * 0.42, y: center.y + dialR * 0.24))
                context.stroke(hand2, with: .color(Color(rgbHex: 0xE0F2FE)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
            }
        }
    }

    private func sculptedHeartPath(center: CGPoint, heartSize: CGFloat) -> Path {
        let w = heartSize
        let h = heartSize * 0.92
        let cx = center.x
        let topY = center.y - h * 0.44
        let bottomY = center.y + h * 0.50
        var path = Path()
        path.move(to: CGPoint(x: cx, y: topY + h * 0.26))
        path.addCurve(
            to: CGPoint(x: cx - w * 0.50, y: topY + h * 0.34),
            control1: CGPoint(x: cx - w * 0.04, y: topY - h * 0.06),
            control2: CGPoint(x: cx - w * 0.52, y: topY - h * 0.06)
        )
        path.addCurve(
            to: CGPoint(x: cx, y: bottomY),
            control1: CGPoint(x: cx - w * 0.48, y: topY + h * 0.66),
            control2: CGPoint(x: cx - w * 0.14, y: bottomY - h * 0.14)
        )
        path.addCurve(
            to: CGPoint(x: cx + w * 0.50, y: topY + h * 0.34),
            control1: CGPoint(x: cx + w * 0.14, y: bottomY - h * 0.14),
            control2: CGPoint(x: cx + w * 0.48, y: topY + h * 0.66)
        )
        path.addCurve(
            to: CGPoint(x: cx, y: topY + h * 0.26),
            control1: CGPoint(x: cx + w * 0.52, y: topY - h * 0.06),
            control2: CGPoint(x: cx + w * 0.04, y: topY - h * 0.06)
        )
        path.closeSubpath()
        return path
    }
}

/// Daily Recommend 3-Card Showcase Stage with symmetric ±7.5° tilted wing covers & frosted translucent calendar date stamp.
public struct BreezeDailyThreeCardStageArtwork<CoverContent: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    public let coverURLs: [String]
    public let monthAbbr: String
    public let dayText: String
    public let accentColor: Color
    public let primarySize: CGFloat
    public let wingSize: CGFloat
    public let wingOffsetX: CGFloat
    public let scrollProgress: Double
    private let renderCover: (_ url: String, _ size: CGFloat, _ cornerRadius: CGFloat) -> CoverContent

    public init(
        coverURLs: [String],
        monthAbbr: String,
        dayText: String,
        accentColor: Color,
        primarySize: CGFloat = 166,
        wingSize: CGFloat = 122,
        wingOffsetX: CGFloat = 56,
        scrollProgress: Double = 0,
        @ViewBuilder renderCover: @escaping (_ url: String, _ size: CGFloat, _ cornerRadius: CGFloat) -> CoverContent
    ) {
        self.coverURLs = coverURLs
        self.monthAbbr = monthAbbr
        self.dayText = dayText
        self.accentColor = accentColor
        self.primarySize = primarySize
        self.wingSize = wingSize
        self.wingOffsetX = wingOffsetX
        self.scrollProgress = scrollProgress
        self.renderCover = renderCover
    }

    public var body: some View {
        let p = reducedMotion ? 0.0 : min(max(scrollProgress, 0.0), 1.0)
        let fadeAlpha = max(0.0, 1.0 - 0.35 * p)
        let wingVeil = palette.isDark ? Color(rgbHex: 0x0A0F18).opacity(0.34) : Color.white.opacity(0.24)
        let primaryURL = coverURLs.first ?? ""
        let leftWingURL = coverURLs.count > 1 ? coverURLs[1] : ""
        let rightWingURL = coverURLs.count > 2 ? coverURLs[2] : ""

        ZStack {
            // Ambient glow aura
            RadialGradient(
                colors: [
                    accentColor.opacity((palette.isDark ? 0.30 : 0.20) * fadeAlpha),
                    accentColor.opacity((palette.isDark ? 0.09 : 0.05) * fadeAlpha),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: 0.54),
                startRadius: 8,
                endRadius: (primarySize + 24) * 0.78
            )
            .allowsHitTesting(false)

            // Left tilted wing card (-7.5°)
            if !leftWingURL.isEmpty {
                renderCover(leftWingURL, wingSize, 20)
                    .overlay(wingVeil.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)))
                    .frame(width: wingSize, height: wingSize)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .rotationEffect(.degrees(-7.5))
                    .offset(x: -wingOffsetX, y: 7)
                    .opacity(0.82 * fadeAlpha)
            }

            // Right tilted wing card (+7.5°)
            if !rightWingURL.isEmpty {
                renderCover(rightWingURL, wingSize, 20)
                    .overlay(wingVeil.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)))
                    .frame(width: wingSize, height: wingSize)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .rotationEffect(.degrees(7.5))
                    .offset(x: wingOffsetX, y: 7)
                    .opacity(0.82 * fadeAlpha)
            }

            // Center primary artwork + bottom protection vignette + frosted calendar glass date stamp
            ZStack(alignment: .bottomTrailing) {
                if !primaryURL.isEmpty {
                    renderCover(primaryURL, primarySize, 24)
                } else {
                    LinearGradient(
                        colors: [accentColor, BreezeColorPalette.darkAbyss.brandPrimary],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: 46, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                    )
                }

                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.38)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: primarySize * 0.42)
                .allowsHitTesting(false)

                // Frosted translucent glass calendar stamp (DEC / 30)
                VStack(spacing: -1) {
                    Text(monthAbbr.uppercased())
                        .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                        .tracking(1.0)
                        .foregroundStyle(.white.opacity(0.86))
                    Text(dayText)
                        .font(.system(size: 20, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.6)
                )
                .padding(10)
            }
            .frame(width: primarySize, height: primarySize)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(
                color: Color.black.opacity((palette.isDark ? 0.46 : 0.20) * fadeAlpha),
                radius: 18,
                x: 0,
                y: 9
            )
            .opacity(fadeAlpha)
        }
        .frame(maxWidth: .infinity)
        .frame(height: primarySize + 24)
    }
}
