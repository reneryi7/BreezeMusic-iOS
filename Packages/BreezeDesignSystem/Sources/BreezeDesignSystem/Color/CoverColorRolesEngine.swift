import Darwin
import Foundation
import SwiftUI
import BreezeCore

// MARK: - CIE L* Tone <-> Relative Luminance Helpers

private enum TonalLuminanceMath {
    static let toneToLuminanceLUT: [Double] = (0 ... 100).map { tone in
        if tone <= 0 { return 0.0 }
        if tone >= 100 { return 1.0 }
        if tone > 8 {
            let f = (Double(tone) + 16.0) / 116.0
            return OKLabColorMath.clamp01(f * f * f)
        }
        return OKLabColorMath.clamp01(Double(tone) / 903.296)
    }

    static func toneToRelativeLuminance(_ tone: Int) -> Double {
        let clamped = min(max(tone, 0), 100)
        return toneToLuminanceLUT[clamped]
    }

    static func relativeLuminanceToTone(_ y: Double) -> Double {
        let clamped = OKLabColorMath.clamp01(y)
        if clamped > 0.008856 {
            return min(max(116.0 * cbrt(clamped) - 16.0, 0.0), 100.0)
        }
        return min(max(903.296 * clamped, 0.0), 100.0)
    }

    static func hsvRelativeLuminance(hue: Double, saturation: Double, value: Double) -> Double {
        let color = SRGBColor(hue: hue, saturation: saturation, value: value)
        return OKLabColorMath.relativeLuminance(of: color)
    }
}

// MARK: - CoverTonalPalette (13-Level CIE L* Tone 0..100)

/// 13-level tonal palette (`Tone 0 ... 100`) preserving the cover seed's hue (`ΔHue = 0°`)
/// while aligning each tone to CIE L* relative perceptual luminance.
public struct CoverTonalPalette: Hashable, Sendable {
    public static let standardTones: [Int] = [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 95, 99, 100]

    public let seedSRGB: SRGBColor
    public let hue: Double
    public let seedSaturation: Double

    // Pre-resolved canonical 13 tones
    public let tone0SRGB: SRGBColor
    public let tone10SRGB: SRGBColor
    public let tone20SRGB: SRGBColor
    public let tone30SRGB: SRGBColor
    public let tone40SRGB: SRGBColor
    public let tone50SRGB: SRGBColor
    public let tone60SRGB: SRGBColor
    public let tone70SRGB: SRGBColor
    public let tone80SRGB: SRGBColor
    public let tone90SRGB: SRGBColor
    public let tone95SRGB: SRGBColor
    public let tone99SRGB: SRGBColor
    public let tone100SRGB: SRGBColor

    public var seed: Color { seedSRGB.swiftUIColor }
    public var tone0: Color { tone0SRGB.swiftUIColor }
    public var tone10: Color { tone10SRGB.swiftUIColor }
    public var tone20: Color { tone20SRGB.swiftUIColor }
    public var tone30: Color { tone30SRGB.swiftUIColor }
    public var tone40: Color { tone40SRGB.swiftUIColor }
    public var tone50: Color { tone50SRGB.swiftUIColor }
    public var tone60: Color { tone60SRGB.swiftUIColor }
    public var tone70: Color { tone70SRGB.swiftUIColor }
    public var tone80: Color { tone80SRGB.swiftUIColor }
    public var tone90: Color { tone90SRGB.swiftUIColor }
    public var tone95: Color { tone95SRGB.swiftUIColor }
    public var tone99: Color { tone99SRGB.swiftUIColor }
    public var tone100: Color { tone100SRGB.swiftUIColor }

    public init(seed: SRGBColor) {
        let hsv = seed.toHSV()
        self.init(seed: seed, hue: hsv.hue, seedSaturation: hsv.saturation)
    }

    public init(seed: SRGBColor, hue: Double, seedSaturation: Double) {
        let cleanH = ((hue.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        let cleanS = OKLabColorMath.clamp01(seedSaturation)
        self.seedSRGB = seed
        self.hue = cleanH
        self.seedSaturation = cleanS

        self.tone0SRGB = .black
        self.tone10SRGB = Self.computeTone(10, hue: cleanH, seedSaturation: cleanS)
        self.tone20SRGB = Self.computeTone(20, hue: cleanH, seedSaturation: cleanS)
        self.tone30SRGB = Self.computeTone(30, hue: cleanH, seedSaturation: cleanS)
        self.tone40SRGB = Self.computeTone(40, hue: cleanH, seedSaturation: cleanS)
        self.tone50SRGB = Self.computeTone(50, hue: cleanH, seedSaturation: cleanS)
        self.tone60SRGB = Self.computeTone(60, hue: cleanH, seedSaturation: cleanS)
        self.tone70SRGB = Self.computeTone(70, hue: cleanH, seedSaturation: cleanS)
        self.tone80SRGB = Self.computeTone(80, hue: cleanH, seedSaturation: cleanS)
        self.tone90SRGB = Self.computeTone(90, hue: cleanH, seedSaturation: cleanS)
        self.tone95SRGB = Self.computeTone(95, hue: cleanH, seedSaturation: cleanS)
        self.tone99SRGB = Self.computeTone(99, hue: cleanH, seedSaturation: cleanS)
        self.tone100SRGB = .white
    }

    /// Computes any tone `0 ... 100` preserving the locked seed hue and aligning perceptual luminance.
    public func toneSRGB(_ targetTone: Int) -> SRGBColor {
        switch targetTone {
        case ...0: return tone0SRGB
        case 10: return tone10SRGB
        case 20: return tone20SRGB
        case 30: return tone30SRGB
        case 40: return tone40SRGB
        case 50: return tone50SRGB
        case 60: return tone60SRGB
        case 70: return tone70SRGB
        case 80: return tone80SRGB
        case 90: return tone90SRGB
        case 95: return tone95SRGB
        case 99: return tone99SRGB
        case 100...: return tone100SRGB
        default:
            return Self.computeTone(targetTone, hue: hue, seedSaturation: seedSaturation)
        }
    }

    public func tone(_ targetTone: Int) -> Color {
        toneSRGB(targetTone).swiftUIColor
    }

    private static func computeTone(_ targetTone: Int, hue cleanH: Double, seedSaturation: Double) -> SRGBColor {
        let clampedTone = min(max(targetTone, 0), 100)
        if clampedTone <= 0 { return .black }
        if clampedTone >= 100 { return .white }

        let targetY = TonalLuminanceMath.toneToRelativeLuminance(clampedTone)

        // Achromatic / near-neutral covers stay neutral without saturation jumps
        if seedSaturation <= 0.04 {
            let cleanS = OKLabColorMath.clamp01(seedSaturation)
            var lowV = 0.0
            var highV = 1.0
            for _ in 0 ..< 14 {
                let midV = (lowV + highV) * 0.5
                if TonalLuminanceMath.hsvRelativeLuminance(hue: cleanH, saturation: cleanS, value: midV) < targetY {
                    lowV = midV
                } else {
                    highV = midV
                }
            }
            return SRGBColor(hue: cleanH, saturation: cleanS, value: (lowV + highV) * 0.5)
        }

        // Smooth low-chroma fidelity curve below 0.42 avoids saturation cliff at 0.04,
        // while vibrant seeds anchor into [0.48, 0.88] with soda-water dilution at high tones.
        let baseSat: Double
        if seedSaturation < 0.42 {
            let t = (seedSaturation - 0.04) / (0.42 - 0.04)
            baseSat = 0.04 + (0.48 - 0.04) * t
        } else {
            baseSat = min(max(seedSaturation, 0.48), 0.88)
        }

        let maxSatForTone: Double
        if clampedTone >= 99 {
            maxSatForTone = min(baseSat, 0.08)
        } else if clampedTone >= 95 {
            maxSatForTone = min(baseSat, 0.22)
        } else if clampedTone >= 90 {
            maxSatForTone = min(baseSat, 0.42)
        } else if clampedTone >= 80 {
            maxSatForTone = min(baseSat, 0.66)
        } else {
            maxSatForTone = baseSat
        }

        let fullValY = TonalLuminanceMath.hsvRelativeLuminance(hue: cleanH, saturation: maxSatForTone, value: 1.0)

        if targetY <= fullValY {
            var lowV = 0.0
            var highV = 1.0
            for _ in 0 ..< 14 {
                let midV = (lowV + highV) * 0.5
                let y = TonalLuminanceMath.hsvRelativeLuminance(hue: cleanH, saturation: maxSatForTone, value: midV)
                if y < targetY {
                    lowV = midV
                } else {
                    highV = midV
                }
            }
            return SRGBColor(hue: cleanH, saturation: maxSatForTone, value: (lowV + highV) * 0.5)
        } else {
            var lowS = 0.0
            var highS = maxSatForTone
            for _ in 0 ..< 14 {
                let midS = (lowS + highS) * 0.5
                let y = TonalLuminanceMath.hsvRelativeLuminance(hue: cleanH, saturation: midS, value: 1.0)
                if y < targetY {
                    highS = midS
                } else {
                    lowS = midS
                }
            }
            return SRGBColor(hue: cleanH, saturation: (lowS + highS) * 0.5, value: 1.0)
        }
    }
}

// MARK: - CoverColorRoles (Adaptive Semantic Roles + Opaque 3-Stop Sheet Gradient + Controls)

/// Adaptive dark/light semantic UI roles derived from a cover seed color with guaranteed WCAG AA legibility.
public struct CoverColorRoles: Hashable, Sendable {
    public let seedSRGB: SRGBColor
    public let palette: CoverTonalPalette
    public let isDark: Bool

    // Core M3-style tonal roles
    public let primarySRGB: SRGBColor
    public let onPrimarySRGB: SRGBColor
    public let primaryContainerSRGB: SRGBColor
    public let onPrimaryContainerSRGB: SRGBColor
    public let onPrimaryContainerSubtleSRGB: SRGBColor
    public let secondaryContainerSRGB: SRGBColor
    public let onSecondaryContainerSRGB: SRGBColor
    public let stageLyricPrimarySRGB: SRGBColor

    // Opaque 3-stop modal/sheet gradient surfaces (zero muddy translucency)
    public let sheetGradientTopSRGB: SRGBColor
    public let sheetGradientMiddleSRGB: SRGBColor
    public let sheetGradientBottomSRGB: SRGBColor

    // Interactive controls: accent, icon, toggle, slider, badge
    public let controlAccentSRGB: SRGBColor
    public let iconTintSRGB: SRGBColor
    public let toggleOnTrackSRGB: SRGBColor
    public let toggleThumbSRGB: SRGBColor
    public let sliderActiveTrackSRGB: SRGBColor
    public let sliderInactiveTrackSRGB: SRGBColor
    public let badgeBackgroundSRGB: SRGBColor
    public let badgeForegroundSRGB: SRGBColor

    // MARK: - SwiftUI Color Convenience Accessors

    public var seed: Color { seedSRGB.swiftUIColor }
    public var primary: Color { primarySRGB.swiftUIColor }
    public var onPrimary: Color { onPrimarySRGB.swiftUIColor }
    public var primaryContainer: Color { primaryContainerSRGB.swiftUIColor }
    public var onPrimaryContainer: Color { onPrimaryContainerSRGB.swiftUIColor }
    public var onPrimaryContainerSubtle: Color { onPrimaryContainerSubtleSRGB.swiftUIColor }
    public var secondaryContainer: Color { secondaryContainerSRGB.swiftUIColor }
    public var onSecondaryContainer: Color { onSecondaryContainerSRGB.swiftUIColor }
    public var stageLyricPrimary: Color { stageLyricPrimarySRGB.swiftUIColor }

    public var sheetGradientTop: Color { sheetGradientTopSRGB.swiftUIColor }
    public var sheetGradientMiddle: Color { sheetGradientMiddleSRGB.swiftUIColor }
    public var sheetGradientBottom: Color { sheetGradientBottomSRGB.swiftUIColor }

    public var sheetBackgroundGradient: LinearGradient {
        LinearGradient(
            colors: [sheetGradientTop, sheetGradientMiddle, sheetGradientBottom],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public var controlAccent: Color { controlAccentSRGB.swiftUIColor }
    public var iconTint: Color { iconTintSRGB.swiftUIColor }
    public var toggleOnTrack: Color { toggleOnTrackSRGB.swiftUIColor }
    public var toggleThumb: Color { toggleThumbSRGB.swiftUIColor }
    public var sliderActiveTrack: Color { sliderActiveTrackSRGB.swiftUIColor }
    public var sliderInactiveTrack: Color { sliderInactiveTrackSRGB.swiftUIColor }
    public var badgeBackground: Color { badgeBackgroundSRGB.swiftUIColor }
    public var badgeForeground: Color { badgeForegroundSRGB.swiftUIColor }
}

// MARK: - CoverColorRolesEngine

/// Cached cover tonal role engine & WCAG AA contrast calibrator.
public enum CoverColorRolesEngine: Sendable {
    private struct RolesCacheKey: Hashable, Sendable {
        let seedArgb: UInt32
        let surfaceArgb: UInt32
        let isDark: Bool
    }

    private struct ReadableCacheKey: Hashable, Sendable {
        let argb: UInt32
        let thresholdBits: UInt64
        let isLightMode: Bool
    }

    private static let rolesCache = BoundedLruCache<RolesCacheKey, CoverColorRoles>(maxEntries: 256)
    private static let readableCache = BoundedLruCache<ReadableCacheKey, SRGBColor>(maxEntries: 256)

    public static let defaultDarkBaseSurface = BreezeColorPalette.darkAbyss.sheetSurfaceSRGB
    public static let defaultLightBaseSurface = BreezeColorPalette.lightWatercolor.sheetSurfaceSRGB
    public static let defaultDarkStageBackdrop = BreezeColorPalette.darkAbyss.backgroundSRGB

    /// Resolves adaptive dark/light semantic `CoverColorRoles` with WCAG AA (>= 4.5:1) contrast guarantees.
    public static func resolveRoles(
        seed: SRGBColor,
        isDark: Bool,
        baseSurface: SRGBColor? = nil
    ) -> CoverColorRoles {
        let effectiveSurface = (baseSurface ?? (isDark ? defaultDarkBaseSurface : defaultLightBaseSurface))
            .withAlpha(1.0)
        let key = RolesCacheKey(
            seedArgb: seed.argbHex,
            surfaceArgb: effectiveSurface.argbHex,
            isDark: isDark
        )
        return rolesCache.getOrPut(key) {
            buildRoles(seed: seed, isDark: isDark, baseSurface: effectiveSurface)
        }
    }

    /// Resolves roles from a SwiftUI `Color` seed (requires UIKit resolution).
    #if canImport(UIKit)
    public static func resolveRoles(
        seedColor: Color,
        isDark: Bool,
        baseSurface: Color? = nil
    ) -> CoverColorRoles {
        resolveRoles(
            seed: seedColor.resolvedSRGB,
            isDark: isDark,
            baseSurface: baseSurface?.resolvedSRGB
        )
    }
    #endif

    /// Brand default roles when dynamic cover accent is turned off.
    public static func brandDefaultRoles(isDark: Bool) -> CoverColorRoles {
        let brandSeed = isDark
            ? BreezeColorPalette.darkAbyss.brandPrimarySRGB
            : BreezeColorPalette.lightWatercolor.brandPrimarySRGB
        return resolveRoles(seed: brandSeed, isDark: isDark)
    }

    /// Perceptually interpolates every color slot between two `CoverColorRoles` in OKLab space.
    public static func lerpOklab(from: CoverColorRoles, to: CoverColorRoles, t: Double) -> CoverColorRoles {
        let u = OKLabColorMath.clamp01(t)
        if u <= 0 { return from }
        if u >= 1 || from == to { return to }
        return CoverColorRoles(
            seedSRGB: from.seedSRGB.lerpOKLab(to: to.seedSRGB, t: u),
            palette: to.palette,
            isDark: to.isDark,
            primarySRGB: from.primarySRGB.lerpOKLab(to: to.primarySRGB, t: u),
            onPrimarySRGB: from.onPrimarySRGB.lerpOKLab(to: to.onPrimarySRGB, t: u),
            primaryContainerSRGB: from.primaryContainerSRGB.lerpOKLab(to: to.primaryContainerSRGB, t: u),
            onPrimaryContainerSRGB: from.onPrimaryContainerSRGB.lerpOKLab(to: to.onPrimaryContainerSRGB, t: u),
            onPrimaryContainerSubtleSRGB: from.onPrimaryContainerSubtleSRGB.lerpOKLab(to: to.onPrimaryContainerSubtleSRGB, t: u),
            secondaryContainerSRGB: from.secondaryContainerSRGB.lerpOKLab(to: to.secondaryContainerSRGB, t: u),
            onSecondaryContainerSRGB: from.onSecondaryContainerSRGB.lerpOKLab(to: to.onSecondaryContainerSRGB, t: u),
            stageLyricPrimarySRGB: from.stageLyricPrimarySRGB.lerpOKLab(to: to.stageLyricPrimarySRGB, t: u),
            sheetGradientTopSRGB: from.sheetGradientTopSRGB.lerpOKLab(to: to.sheetGradientTopSRGB, t: u),
            sheetGradientMiddleSRGB: from.sheetGradientMiddleSRGB.lerpOKLab(to: to.sheetGradientMiddleSRGB, t: u),
            sheetGradientBottomSRGB: from.sheetGradientBottomSRGB.lerpOKLab(to: to.sheetGradientBottomSRGB, t: u),
            controlAccentSRGB: from.controlAccentSRGB.lerpOKLab(to: to.controlAccentSRGB, t: u),
            iconTintSRGB: from.iconTintSRGB.lerpOKLab(to: to.iconTintSRGB, t: u),
            toggleOnTrackSRGB: from.toggleOnTrackSRGB.lerpOKLab(to: to.toggleOnTrackSRGB, t: u),
            toggleThumbSRGB: from.toggleThumbSRGB.lerpOKLab(to: to.toggleThumbSRGB, t: u),
            sliderActiveTrackSRGB: from.sliderActiveTrackSRGB.lerpOKLab(to: to.sliderActiveTrackSRGB, t: u),
            sliderInactiveTrackSRGB: from.sliderInactiveTrackSRGB.lerpOKLab(to: to.sliderInactiveTrackSRGB, t: u),
            badgeBackgroundSRGB: from.badgeBackgroundSRGB.lerpOKLab(to: to.badgeBackgroundSRGB, t: u),
            badgeForegroundSRGB: from.badgeForegroundSRGB.lerpOKLab(to: to.badgeForegroundSRGB, t: u)
        )
    }

    /// Enhances dark-surface legibility while keeping the cover seed's exact hue.
    public static func readableOnDarkSurface(_ color: SRGBColor, minLuminance: Double = 0.42) -> SRGBColor {
        let key = ReadableCacheKey(argb: color.argbHex, thresholdBits: minLuminance.bitPattern, isLightMode: false)
        return readableCache.getOrPut(key) {
            if OKLabColorMath.relativeLuminance(of: color) >= minLuminance {
                return color
            }
            let targetTone = min(max(Int(ceil(TonalLuminanceMath.relativeLuminanceToTone(minLuminance))), 71), 95)
            return CoverTonalPalette(seed: color).toneSRGB(targetTone).withAlpha(color.alpha)
        }
    }

    /// Enhances secondary subtitle legibility on dark surfaces (Tone 80..92).
    public static func readableSubtleOnDarkSurface(_ color: SRGBColor, minLuminance: Double = 0.54) -> SRGBColor {
        let key = ReadableCacheKey(
            argb: color.argbHex ^ 0x00A5A5A5,
            thresholdBits: minLuminance.bitPattern,
            isLightMode: false
        )
        return readableCache.getOrPut(key) {
            let targetTone = min(max(Int(ceil(TonalLuminanceMath.relativeLuminanceToTone(minLuminance))), 80), 92)
            return CoverTonalPalette(seed: color).toneSRGB(targetTone).withAlpha(0.94)
        }
    }

    /// Enhances foreground legibility on bright immersive cover stages (Tone 16..38).
    public static func readableOnLightSurface(_ color: SRGBColor, maxLuminance: Double = 0.16) -> SRGBColor {
        let key = ReadableCacheKey(argb: color.argbHex, thresholdBits: maxLuminance.bitPattern, isLightMode: true)
        return readableCache.getOrPut(key) {
            if OKLabColorMath.relativeLuminance(of: color) <= maxLuminance {
                return color
            }
            let targetTone = min(max(Int(floor(TonalLuminanceMath.relativeLuminanceToTone(maxLuminance))), 16), 38)
            return CoverTonalPalette(seed: color).toneSRGB(targetTone).withAlpha(color.alpha)
        }
    }

    private static func buildRoles(
        seed: SRGBColor,
        isDark: Bool,
        baseSurface: SRGBColor
    ) -> CoverColorRoles {
        let palette = CoverTonalPalette(seed: seed)
        let stageLyric = OKLabColorMath.calibratedForeground(
            palette.tone80SRGB,
            on: defaultDarkStageBackdrop,
            minContrastRatio: 5.5
        )

        if isDark {
            let primaryContainer = palette.tone30SRGB.withAlpha(0.68).composited(over: baseSurface).withAlpha(1.0)
            let secondaryContainer = palette.tone20SRGB.withAlpha(0.72).composited(over: baseSurface).withAlpha(1.0)

            let primary = OKLabColorMath.calibratedForeground(
                palette.tone80SRGB,
                on: baseSurface,
                minContrastRatio: 4.6
            )
            let onPrimary = OKLabColorMath.calibratedForeground(
                palette.tone20SRGB,
                on: primary,
                minContrastRatio: 4.6
            )
            let onPrimaryContainer = OKLabColorMath.calibratedForeground(
                palette.tone90SRGB,
                on: primaryContainer,
                minContrastRatio: 4.8
            )
            let onPrimaryContainerSubtle = OKLabColorMath.calibratedForeground(
                palette.tone80SRGB,
                on: primaryContainer,
                minContrastRatio: 4.5
            )
            let onSecondaryContainer = OKLabColorMath.calibratedForeground(
                palette.tone80SRGB,
                on: secondaryContainer,
                minContrastRatio: 4.6
            )

            // Opaque 3-stop sheet gradient (deep tonal wash composited over dark slate base)
            let sheetTop = palette.tone30SRGB.withAlpha(0.32).composited(over: baseSurface).withAlpha(1.0)
            let sheetMid = palette.tone20SRGB.withAlpha(0.22).composited(over: baseSurface).withAlpha(1.0)
            let sheetBottom = palette.tone10SRGB.withAlpha(0.38).composited(over: baseSurface).withAlpha(1.0)

            let controlAccent = primary
            let iconTint = OKLabColorMath.calibratedForeground(
                palette.tone80SRGB,
                on: sheetMid,
                minContrastRatio: 4.6
            )
            let toggleOnTrack = primary
            let toggleThumb = OKLabColorMath.calibratedForeground(
                palette.tone20SRGB,
                on: toggleOnTrack,
                minContrastRatio: 4.6
            )
            let sliderInactive = palette.tone40SRGB.withAlpha(0.35).composited(over: sheetMid).withAlpha(1.0)
            let badgeBg = secondaryContainer
            let badgeFg = OKLabColorMath.calibratedForeground(
                palette.tone90SRGB,
                on: badgeBg,
                minContrastRatio: 4.8
            )

            return CoverColorRoles(
                seedSRGB: seed,
                palette: palette,
                isDark: true,
                primarySRGB: primary,
                onPrimarySRGB: onPrimary,
                primaryContainerSRGB: primaryContainer,
                onPrimaryContainerSRGB: onPrimaryContainer,
                onPrimaryContainerSubtleSRGB: onPrimaryContainerSubtle,
                secondaryContainerSRGB: secondaryContainer,
                onSecondaryContainerSRGB: onSecondaryContainer,
                stageLyricPrimarySRGB: stageLyric,
                sheetGradientTopSRGB: sheetTop,
                sheetGradientMiddleSRGB: sheetMid,
                sheetGradientBottomSRGB: sheetBottom,
                controlAccentSRGB: controlAccent,
                iconTintSRGB: iconTint,
                toggleOnTrackSRGB: toggleOnTrack,
                toggleThumbSRGB: toggleThumb,
                sliderActiveTrackSRGB: primary,
                sliderInactiveTrackSRGB: sliderInactive,
                badgeBackgroundSRGB: badgeBg,
                badgeForegroundSRGB: badgeFg
            )
        } else {
            let primaryContainer = palette.tone90SRGB.withAlpha(0.88).composited(over: baseSurface).withAlpha(1.0)
            let secondaryContainer = palette.tone90SRGB.withAlpha(0.76).composited(over: baseSurface).withAlpha(1.0)

            let primary = OKLabColorMath.calibratedForeground(
                palette.tone40SRGB,
                on: baseSurface,
                minContrastRatio: 4.6
            )
            let onPrimary = OKLabColorMath.calibratedForeground(
                palette.tone100SRGB,
                on: primary,
                minContrastRatio: 4.6
            )
            let onPrimaryContainer = OKLabColorMath.calibratedForeground(
                palette.tone20SRGB,
                on: primaryContainer,
                minContrastRatio: 4.8
            )
            let onPrimaryContainerSubtle = OKLabColorMath.calibratedForeground(
                palette.tone30SRGB,
                on: primaryContainer,
                minContrastRatio: 4.5
            )
            let onSecondaryContainer = OKLabColorMath.calibratedForeground(
                palette.tone30SRGB,
                on: secondaryContainer,
                minContrastRatio: 4.6
            )

            // Opaque 3-stop watercolor sheet gradient
            let sheetTop = palette.tone95SRGB.withAlpha(0.72).composited(over: baseSurface).withAlpha(1.0)
            let sheetMid = palette.tone99SRGB.withAlpha(0.84).composited(over: baseSurface).withAlpha(1.0)
            let sheetBottom = baseSurface.withAlpha(1.0)

            let controlAccent = primary
            let iconTint = OKLabColorMath.calibratedForeground(
                palette.tone40SRGB,
                on: sheetTop,
                minContrastRatio: 4.6
            )
            let toggleOnTrack = primary
            let toggleThumb = OKLabColorMath.calibratedForeground(
                .white,
                on: toggleOnTrack,
                minContrastRatio: 4.6
            )
            let sliderInactive = palette.tone80SRGB.withAlpha(0.45).composited(over: sheetMid).withAlpha(1.0)
            let badgeBg = primaryContainer
            let badgeFg = OKLabColorMath.calibratedForeground(
                palette.tone20SRGB,
                on: badgeBg,
                minContrastRatio: 4.8
            )

            return CoverColorRoles(
                seedSRGB: seed,
                palette: palette,
                isDark: false,
                primarySRGB: primary,
                onPrimarySRGB: onPrimary,
                primaryContainerSRGB: primaryContainer,
                onPrimaryContainerSRGB: onPrimaryContainer,
                onPrimaryContainerSubtleSRGB: onPrimaryContainerSubtle,
                secondaryContainerSRGB: secondaryContainer,
                onSecondaryContainerSRGB: onSecondaryContainer,
                stageLyricPrimarySRGB: stageLyric,
                sheetGradientTopSRGB: sheetTop,
                sheetGradientMiddleSRGB: sheetMid,
                sheetGradientBottomSRGB: sheetBottom,
                controlAccentSRGB: controlAccent,
                iconTintSRGB: iconTint,
                toggleOnTrackSRGB: toggleOnTrack,
                toggleThumbSRGB: toggleThumb,
                sliderActiveTrackSRGB: primary,
                sliderInactiveTrackSRGB: sliderInactive,
                badgeBackgroundSRGB: badgeBg,
                badgeForegroundSRGB: badgeFg
            )
        }
    }
}

// MARK: - CommentThemePalette (Low-Chroma Reading Well for 3-Tier Comments & Resource Comments)

/// Dynamic-chrome, low-chroma neutral reading-well palette for song comments, floor replies,
/// multi-level dialogue trees, and playlist/album resource comments.
public struct CommentThemePalette: Hashable, Sendable {
    public let isDark: Bool
    public let isDynamicActive: Bool

    // 1. Stage ambient backdrop
    public let stageBaseBgSRGB: SRGBColor
    public let stageGlowPrimarySRGB: SRGBColor
    public let stageGlowPrimaryAlpha: Double
    public let stageGlowSecondarySRGB: SRGBColor
    public let stageGlowSecondaryAlpha: Double
    public let stageGlowTertiarySRGB: SRGBColor
    public let stageGlowTertiaryAlpha: Double

    // 2. Containers & neutral reading well surfaces
    public let topBarScrolledBgSRGB: SRGBColor
    public let cardBgSRGB: SRGBColor
    public let ownerCardBorderSRGB: SRGBColor
    public let elevatedSlotBgSRGB: SRGBColor
    public let composerBarBgSRGB: SRGBColor
    public let inputFieldBgSRGB: SRGBColor
    public let dividerSRGB: SRGBColor
    public let imageBorderSRGB: SRGBColor

    // Reading well body typography (WCAG AA+ guaranteed over cardBg & elevatedSlotBg)
    public let primaryTextSRGB: SRGBColor
    public let secondaryTextSRGB: SRGBColor

    // 3. Interactive high-contrast accents (WCAG AA+, falls back to brand concept blue)
    public let accentSRGB: SRGBColor
    public let accentOnDarkSRGB: SRGBColor
    public let chipSelectedBgSRGB: SRGBColor
    public let chipSelectedContentSRGB: SRGBColor
    public let tagContainerBgSRGB: SRGBColor
    public let tagContentSRGB: SRGBColor
    public let replyBannerBgSRGB: SRGBColor
    public let replyBannerContentSRGB: SRGBColor
    public let primaryButtonBgSRGB: SRGBColor
    public let primaryButtonContentSRGB: SRGBColor

    // 4. Multi-level tree branch palette (Level 1 = dynamic accent, Level 2..7 collision-free >= 28 deg)
    public let branchLevelColorsSRGB: [SRGBColor]
    public let deepDialogueBadgeAccentSRGB: SRGBColor

    // MARK: - SwiftUI Color Accessors

    public var stageBaseBg: Color { stageBaseBgSRGB.swiftUIColor }
    public var stageGlowPrimary: Color { stageGlowPrimarySRGB.swiftUIColor }
    public var stageGlowSecondary: Color { stageGlowSecondarySRGB.swiftUIColor }
    public var stageGlowTertiary: Color { stageGlowTertiarySRGB.swiftUIColor }

    public var topBarScrolledBg: Color { topBarScrolledBgSRGB.swiftUIColor }
    public var cardBg: Color { cardBgSRGB.swiftUIColor }
    public var ownerCardBorder: Color { ownerCardBorderSRGB.swiftUIColor }
    public var elevatedSlotBg: Color { elevatedSlotBgSRGB.swiftUIColor }
    public var composerBarBg: Color { composerBarBgSRGB.swiftUIColor }
    public var inputFieldBg: Color { inputFieldBgSRGB.swiftUIColor }
    public var dividerColor: Color { dividerSRGB.swiftUIColor }
    public var imageBorderColor: Color { imageBorderSRGB.swiftUIColor }

    public var primaryText: Color { primaryTextSRGB.swiftUIColor }
    public var secondaryText: Color { secondaryTextSRGB.swiftUIColor }

    public var accent: Color { accentSRGB.swiftUIColor }
    public var accentOnDark: Color { accentOnDarkSRGB.swiftUIColor }
    public var chipSelectedBg: Color { chipSelectedBgSRGB.swiftUIColor }
    public var chipSelectedContent: Color { chipSelectedContentSRGB.swiftUIColor }
    public var tagContainerBg: Color { tagContainerBgSRGB.swiftUIColor }
    public var tagContentColor: Color { tagContentSRGB.swiftUIColor }
    public var replyBannerBg: Color { replyBannerBgSRGB.swiftUIColor }
    public var replyBannerContent: Color { replyBannerContentSRGB.swiftUIColor }
    public var primaryButtonBg: Color { primaryButtonBgSRGB.swiftUIColor }
    public var primaryButtonContent: Color { primaryButtonContentSRGB.swiftUIColor }

    public var branchLevelColors: [Color] { branchLevelColorsSRGB.map(\.swiftUIColor) }
    public var deepDialogueBadgeAccent: Color { deepDialogueBadgeAccentSRGB.swiftUIColor }

    /// Returns the branch color for a 1-based comment nesting depth.
    public func branchColor(forLevel level: Int) -> Color {
        branchColorSRGB(forLevel: level).swiftUIColor
    }

    public func branchColorSRGB(forLevel level: Int) -> SRGBColor {
        guard !branchLevelColorsSRGB.isEmpty else { return accentSRGB }
        let idx = max(0, level - 1) % branchLevelColorsSRGB.count
        return branchLevelColorsSRGB[idx]
    }

    // MARK: - Canonical Constants & Resolvers

    private static let darkSheetBase = SRGBColor(rgbHex: 0x111826)
    private static let lightSheetBase = SRGBColor(rgbHex: 0xF8FBFF)
    private static let lightCardBg = SRGBColor(argbHex: 0xF8FFFFFF)
    private static let lightDefaultCardBg = SRGBColor(argbHex: 0xF7FFFFFF)
    private static let lightElevatedBase = SRGBColor(rgbHex: 0xF3F7FD)
    private static let darkDeepDialogueAccent = SRGBColor(rgbHex: 0xFBBF24)
    private static let lightDeepDialogueAccent = SRGBColor(rgbHex: 0xB45309)
    private static let branchHueCollisionThresholdDeg = 28.0

    private static let darkBranchSubCandidates: [SRGBColor] = [
        SRGBColor(rgbHex: 0x38BDF8), // L2 Sky Cyan
        SRGBColor(rgbHex: 0xA78BFA), // L3 Nebula Violet
        SRGBColor(rgbHex: 0xFBBF24), // L4 Flowing Gold
        SRGBColor(rgbHex: 0x34D399), // L5 Aurora Emerald
        SRGBColor(rgbHex: 0xF472B6), // L6 Coral Rose
        SRGBColor(rgbHex: 0xFB923C), // L7 Warm Amber
        // Overflow fallback candidates when hue distance < 28 deg
        SRGBColor(rgbHex: 0x2DD4BF),
        SRGBColor(rgbHex: 0xE879F9),
        SRGBColor(rgbHex: 0x818CF8)
    ]

    private static let lightBranchSubCandidates: [SRGBColor] = [
        SRGBColor(rgbHex: 0x0284C7),
        SRGBColor(rgbHex: 0x7C3AED),
        SRGBColor(rgbHex: 0xB45309),
        SRGBColor(rgbHex: 0x059669),
        SRGBColor(rgbHex: 0xDB2777),
        SRGBColor(rgbHex: 0xEA580C),
        SRGBColor(rgbHex: 0x0F766E),
        SRGBColor(rgbHex: 0xA21CAF),
        SRGBColor(rgbHex: 0x4338CA)
    ]

    private static func hueDistanceDegrees(_ h1: Double, _ h2: Double) -> Double {
        let diff = (((h1 - h2).truncatingRemainder(dividingBy: 360.0)) + 540.0).truncatingRemainder(dividingBy: 360.0) - 180.0
        return abs(diff)
    }

    private static func buildDynamicBranchLevelColors(accent: SRGBColor, isDark: Bool) -> [SRGBColor] {
        let candidates = isDark ? darkBranchSubCandidates : lightBranchSubCandidates
        let l1Hsv = accent.toHSV()
        let l1IsChromatic = l1Hsv.saturation >= 0.08
        var selected: [SRGBColor] = []
        selected.reserveCapacity(7)
        selected.append(accent)

        if !l1IsChromatic {
            selected.append(contentsOf: candidates.prefix(6))
            return selected
        }

        for candidate in candidates {
            if selected.count >= 7 { break }
            let candHue = candidate.toHSV().hue
            if hueDistanceDegrees(l1Hsv.hue, candHue) >= branchHueCollisionThresholdDeg {
                selected.append(candidate)
            }
        }
        if selected.count < 7 {
            for candidate in candidates {
                if selected.count >= 7 { break }
                if !selected.contains(candidate) {
                    selected.append(candidate)
                }
            }
        }
        return selected
    }

    /// Brand Concept-Blue fallback palette when dynamic cover extraction is disabled or unavailable.
    public static func defaultPalette(isDark: Bool) -> CommentThemePalette {
        let theme = BreezeColorPalette.resolved(isDark: isDark)
        if isDark {
            let cardBg = theme.cardSurfaceSRGB
            let brandBlue = theme.brandPrimarySRGB
            let primaryBtnText = OKLabColorMath.calibratedForeground(.white, on: brandBlue, minContrastRatio: 4.5)
            let tagBg = brandBlue.withAlpha(0.14).composited(over: cardBg)
            let tagText = OKLabColorMath.calibratedForeground(SRGBColor(rgbHex: 0x5CA8FF), on: tagBg, minContrastRatio: 4.5)
            let chipBg = brandBlue.withAlpha(0.18).composited(over: theme.backgroundSRGB)
            let chipContent = OKLabColorMath.calibratedForeground(SRGBColor(rgbHex: 0x5CA8FF), on: chipBg, minContrastRatio: 4.5)
            let replyBg = brandBlue.withAlpha(0.14).composited(over: darkSheetBase)
            let replyContent = OKLabColorMath.calibratedForeground(SRGBColor(rgbHex: 0x5CA8FF), on: replyBg, minContrastRatio: 4.5)

            return CommentThemePalette(
                isDark: true,
                isDynamicActive: false,
                stageBaseBgSRGB: theme.backgroundSRGB,
                stageGlowPrimarySRGB: theme.stageGlowPrimarySRGB,
                stageGlowPrimaryAlpha: 0.50,
                stageGlowSecondarySRGB: theme.stageGlowSecondarySRGB,
                stageGlowSecondaryAlpha: 0.42,
                stageGlowTertiarySRGB: SRGBColor(red: 0, green: 0, blue: 0, alpha: 0),
                stageGlowTertiaryAlpha: 0.0,
                topBarScrolledBgSRGB: theme.backgroundSRGB,
                cardBgSRGB: cardBg,
                ownerCardBorderSRGB: brandBlue.withAlpha(0.16),
                elevatedSlotBgSRGB: theme.elevatedCardSurfaceSRGB,
                composerBarBgSRGB: darkSheetBase,
                inputFieldBgSRGB: theme.elevatedCardSurfaceSRGB,
                dividerSRGB: SRGBColor.white.withAlpha(0.08),
                imageBorderSRGB: SRGBColor.white.withAlpha(0.15),
                primaryTextSRGB: theme.textPrimarySRGB,
                secondaryTextSRGB: theme.textSecondarySRGB,
                accentSRGB: OKLabColorMath.calibratedForeground(brandBlue, on: cardBg, minContrastRatio: 4.5),
                accentOnDarkSRGB: brandBlue,
                chipSelectedBgSRGB: chipBg,
                chipSelectedContentSRGB: chipContent,
                tagContainerBgSRGB: tagBg,
                tagContentSRGB: tagText,
                replyBannerBgSRGB: replyBg,
                replyBannerContentSRGB: replyContent,
                primaryButtonBgSRGB: brandBlue,
                primaryButtonContentSRGB: primaryBtnText,
                branchLevelColorsSRGB: [brandBlue] + Array(darkBranchSubCandidates.prefix(6)),
                deepDialogueBadgeAccentSRGB: darkDeepDialogueAccent
            )
        } else {
            let cardBgOpaque = lightDefaultCardBg.composited(over: theme.backgroundSRGB).withAlpha(1.0)
            let brandBlueLight = theme.brandPrimarySRGB
            let chipBg = theme.brandPrimaryContainerSRGB
            let chipContent = OKLabColorMath.calibratedForeground(brandBlueLight, on: chipBg, minContrastRatio: 4.5)
            let tagBg = brandBlueLight.withAlpha(0.14).composited(over: cardBgOpaque)
            let tagContent = OKLabColorMath.calibratedForeground(brandBlueLight, on: tagBg, minContrastRatio: 4.5)
            let replyBg = brandBlueLight.withAlpha(0.14).composited(over: lightSheetBase)
            let replyContent = OKLabColorMath.calibratedForeground(brandBlueLight, on: replyBg, minContrastRatio: 4.5)
            let primaryBtnText = OKLabColorMath.calibratedForeground(.white, on: brandBlueLight, minContrastRatio: 4.5)

            return CommentThemePalette(
                isDark: false,
                isDynamicActive: false,
                stageBaseBgSRGB: theme.backgroundSRGB,
                stageGlowPrimarySRGB: theme.stageGlowPrimarySRGB,
                stageGlowPrimaryAlpha: 0.18,
                stageGlowSecondarySRGB: theme.stageGlowSecondarySRGB,
                stageGlowSecondaryAlpha: 0.14,
                stageGlowTertiarySRGB: theme.stageGlowTertiarySRGB,
                stageGlowTertiaryAlpha: 0.12,
                topBarScrolledBgSRGB: theme.backgroundSRGB,
                cardBgSRGB: cardBgOpaque,
                ownerCardBorderSRGB: brandBlueLight.withAlpha(0.16),
                elevatedSlotBgSRGB: theme.elevatedCardSurfaceSRGB,
                composerBarBgSRGB: lightSheetBase,
                inputFieldBgSRGB: theme.elevatedCardSurfaceSRGB,
                dividerSRGB: BreezeColorPalette.darkAbyss.brandPrimarySRGB.withAlpha(0.10),
                imageBorderSRGB: BreezeColorPalette.darkAbyss.brandPrimarySRGB.withAlpha(0.12),
                primaryTextSRGB: theme.textPrimarySRGB,
                secondaryTextSRGB: theme.textSecondarySRGB,
                accentSRGB: OKLabColorMath.calibratedForeground(brandBlueLight, on: cardBgOpaque, minContrastRatio: 4.5),
                accentOnDarkSRGB: BreezeColorPalette.darkAbyss.brandPrimarySRGB,
                chipSelectedBgSRGB: chipBg,
                chipSelectedContentSRGB: chipContent,
                tagContainerBgSRGB: tagBg,
                tagContentSRGB: tagContent,
                replyBannerBgSRGB: replyBg,
                replyBannerContentSRGB: replyContent,
                primaryButtonBgSRGB: brandBlueLight,
                primaryButtonContentSRGB: primaryBtnText,
                branchLevelColorsSRGB: [brandBlueLight] + Array(lightBranchSubCandidates.prefix(6)),
                deepDialogueBadgeAccentSRGB: lightDeepDialogueAccent
            )
        }
    }

    /// Resolves the dynamic comment reading-well palette from extracted artwork colors.
    /// Falls back cleanly to Concept Blue when `dynamicCoverAccentEnabled == false` or `extractedPalette == nil`.
    public static func resolve(
        extractedPalette: CoverMeshColors?,
        isDark: Bool,
        dynamicCoverAccentEnabled: Bool
    ) -> CommentThemePalette {
        guard dynamicCoverAccentEnabled, let extractedPalette else {
            return defaultPalette(isDark: isDark)
        }

        let theme = BreezeColorPalette.resolved(isDark: isDark)
        let baseSheetBg = isDark ? darkSheetBase : lightSheetBase
        let primaryRoles = CoverColorRolesEngine.resolveRoles(
            seed: extractedPalette.dominantAccentSRGB,
            isDark: isDark,
            baseSurface: baseSheetBg
        )
        let secondaryRoles = CoverColorRolesEngine.resolveRoles(
            seed: extractedPalette.secondaryAccentSRGB,
            isDark: isDark,
            baseSurface: baseSheetBg
        )
        let primaryTonal = primaryRoles.palette
        let secondaryTonal = secondaryRoles.palette

        if isDark {
            let cardBg = primaryRoles.secondaryContainerSRGB
                .withAlpha(0.14)
                .composited(over: theme.cardSurfaceSRGB)
                .withAlpha(1.0)
            let composerBarBg = primaryRoles.secondaryContainerSRGB
                .withAlpha(0.22)
                .composited(over: darkSheetBase)
                .withAlpha(1.0)
            let elevatedSlotBg = primaryRoles.secondaryContainerSRGB
                .withAlpha(0.20)
                .composited(over: theme.elevatedCardSurfaceSRGB)
                .withAlpha(1.0)
            let accent = OKLabColorMath.calibratedForeground(
                primaryRoles.primarySRGB,
                on: cardBg,
                minContrastRatio: 4.6
            )
            let primaryText = OKLabColorMath.calibratedForeground(
                theme.textPrimarySRGB,
                on: cardBg,
                minContrastRatio: 10.0
            )
            let secondaryText = OKLabColorMath.calibratedForeground(
                theme.textSecondarySRGB,
                on: cardBg,
                minContrastRatio: 4.8
            )
            let tagBg = accent.withAlpha(0.18).composited(over: cardBg).withAlpha(1.0)
            let tagContent = OKLabColorMath.calibratedForeground(accent, on: tagBg, minContrastRatio: 4.6)
            let replyBg = primaryRoles.primaryContainerSRGB
                .withAlpha(0.80)
                .composited(over: composerBarBg)
                .withAlpha(1.0)
            let replyContent = OKLabColorMath.calibratedForeground(
                primaryRoles.onPrimaryContainerSRGB,
                on: replyBg,
                minContrastRatio: 4.6
            )
            let chipContent = OKLabColorMath.calibratedForeground(
                primaryRoles.onPrimaryContainerSRGB,
                on: primaryRoles.primaryContainerSRGB,
                minContrastRatio: 4.6
            )

            return CommentThemePalette(
                isDark: true,
                isDynamicActive: true,
                stageBaseBgSRGB: theme.backgroundSRGB.lerpSRGB(to: primaryTonal.toneSRGB(8), t: 0.14),
                stageGlowPrimarySRGB: primaryTonal.toneSRGB(24),
                stageGlowPrimaryAlpha: 0.44,
                stageGlowSecondarySRGB: secondaryTonal.toneSRGB(18),
                stageGlowSecondaryAlpha: 0.28,
                stageGlowTertiarySRGB: SRGBColor(red: 0, green: 0, blue: 0, alpha: 0),
                stageGlowTertiaryAlpha: 0.0,
                topBarScrolledBgSRGB: primaryRoles.secondaryContainerSRGB
                    .withAlpha(0.22)
                    .composited(over: theme.backgroundSRGB)
                    .withAlpha(1.0),
                cardBgSRGB: cardBg,
                ownerCardBorderSRGB: accent.withAlpha(0.20),
                elevatedSlotBgSRGB: elevatedSlotBg,
                composerBarBgSRGB: composerBarBg,
                inputFieldBgSRGB: elevatedSlotBg,
                dividerSRGB: accent.withAlpha(0.14),
                imageBorderSRGB: accent.withAlpha(0.16),
                primaryTextSRGB: primaryText,
                secondaryTextSRGB: secondaryText,
                accentSRGB: accent,
                accentOnDarkSRGB: primaryTonal.tone80SRGB,
                chipSelectedBgSRGB: primaryRoles.primaryContainerSRGB,
                chipSelectedContentSRGB: chipContent,
                tagContainerBgSRGB: tagBg,
                tagContentSRGB: tagContent,
                replyBannerBgSRGB: replyBg,
                replyBannerContentSRGB: replyContent,
                primaryButtonBgSRGB: primaryRoles.primarySRGB,
                primaryButtonContentSRGB: primaryRoles.onPrimarySRGB,
                branchLevelColorsSRGB: buildDynamicBranchLevelColors(accent: accent, isDark: true),
                deepDialogueBadgeAccentSRGB: darkDeepDialogueAccent
            )
        } else {
            let stageBaseBg = theme.backgroundSRGB.lerpSRGB(to: primaryTonal.toneSRGB(97), t: 0.24)
            let cardBg = lightCardBg.composited(over: stageBaseBg).withAlpha(1.0)
            let composerBarBg = primaryRoles.primaryContainerSRGB
                .withAlpha(0.24)
                .composited(over: lightSheetBase)
                .withAlpha(1.0)
            let elevatedSlotBg = primaryRoles.primaryContainerSRGB
                .withAlpha(0.40)
                .composited(over: lightElevatedBase)
                .withAlpha(1.0)
            let accent = OKLabColorMath.calibratedForeground(
                primaryRoles.primarySRGB,
                on: cardBg,
                minContrastRatio: 4.6
            )
            let primaryText = OKLabColorMath.calibratedForeground(
                theme.textPrimarySRGB,
                on: cardBg,
                minContrastRatio: 10.0
            )
            let secondaryText = OKLabColorMath.calibratedForeground(
                theme.textSecondarySRGB,
                on: cardBg,
                minContrastRatio: 4.8
            )
            let tagBg = accent.withAlpha(0.13).composited(over: cardBg).withAlpha(1.0)
            let tagContent = OKLabColorMath.calibratedForeground(accent, on: tagBg, minContrastRatio: 4.6)
            let replyBg = primaryRoles.primaryContainerSRGB
                .withAlpha(0.90)
                .composited(over: composerBarBg)
                .withAlpha(1.0)
            let replyContent = OKLabColorMath.calibratedForeground(
                primaryRoles.onPrimaryContainerSRGB,
                on: replyBg,
                minContrastRatio: 4.6
            )
            let chipContent = OKLabColorMath.calibratedForeground(
                primaryRoles.onPrimaryContainerSRGB,
                on: primaryRoles.primaryContainerSRGB,
                minContrastRatio: 4.6
            )

            return CommentThemePalette(
                isDark: false,
                isDynamicActive: true,
                stageBaseBgSRGB: stageBaseBg,
                stageGlowPrimarySRGB: primaryTonal.tone80SRGB,
                stageGlowPrimaryAlpha: 0.22,
                stageGlowSecondarySRGB: secondaryTonal.toneSRGB(82),
                stageGlowSecondaryAlpha: 0.14,
                stageGlowTertiarySRGB: primaryTonal.toneSRGB(88),
                stageGlowTertiaryAlpha: 0.12,
                topBarScrolledBgSRGB: primaryRoles.primaryContainerSRGB
                    .withAlpha(0.22)
                    .composited(over: theme.backgroundSRGB)
                    .withAlpha(1.0),
                cardBgSRGB: cardBg,
                ownerCardBorderSRGB: accent.withAlpha(0.16),
                elevatedSlotBgSRGB: elevatedSlotBg,
                composerBarBgSRGB: composerBarBg,
                inputFieldBgSRGB: elevatedSlotBg,
                dividerSRGB: accent.withAlpha(0.11),
                imageBorderSRGB: accent.withAlpha(0.14),
                primaryTextSRGB: primaryText,
                secondaryTextSRGB: secondaryText,
                accentSRGB: accent,
                accentOnDarkSRGB: primaryTonal.tone80SRGB,
                chipSelectedBgSRGB: primaryRoles.primaryContainerSRGB,
                chipSelectedContentSRGB: chipContent,
                tagContainerBgSRGB: tagBg,
                tagContentSRGB: tagContent,
                replyBannerBgSRGB: replyBg,
                replyBannerContentSRGB: replyContent,
                primaryButtonBgSRGB: primaryRoles.primarySRGB,
                primaryButtonContentSRGB: primaryRoles.onPrimarySRGB,
                branchLevelColorsSRGB: buildDynamicBranchLevelColors(accent: accent, isDark: false),
                deepDialogueBadgeAccentSRGB: lightDeepDialogueAccent
            )
        }
    }
}

// MARK: - Environment Keys for CoverColorRoles & CommentThemePalette

private struct BreezeCoverColorRolesKey: EnvironmentKey {
    static let defaultValue: CoverColorRoles = CoverColorRolesEngine.brandDefaultRoles(isDark: true)
}

private struct BreezeCommentThemePaletteKey: EnvironmentKey {
    static let defaultValue: CommentThemePalette = CommentThemePalette.defaultPalette(isDark: true)
}

public extension EnvironmentValues {
    var breezeCoverColorRoles: CoverColorRoles {
        get { self[BreezeCoverColorRolesKey.self] }
        set { self[BreezeCoverColorRolesKey.self] = newValue }
    }

    var breezeCommentThemePalette: CommentThemePalette {
        get { self[BreezeCommentThemePaletteKey.self] }
        set { self[BreezeCommentThemePaletteKey.self] = newValue }
    }
}
