import Foundation
import Darwin

// MARK: - Color Primitives

/// Normalized sRGB color (`[0.0, 1.0]` per channel) with exact hex and 8-bit ARGB conversions.
public struct SRGBColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public static let black = SRGBColor(red: 0, green: 0, blue: 0, alpha: 1)
    public static let white = SRGBColor(red: 1, green: 1, blue: 1, alpha: 1)

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = OKLabColorMath.clamp01(red)
        self.green = OKLabColorMath.clamp01(green)
        self.blue = OKLabColorMath.clamp01(blue)
        self.alpha = OKLabColorMath.clamp01(alpha)
    }

    /// Initializes from packed `0xAARRGGBB` hex integer.
    public init(argbHex: UInt32) {
        let a = Double((argbHex >> 24) & 0xFF) / 255.0
        let r = Double((argbHex >> 16) & 0xFF) / 255.0
        let g = Double((argbHex >> 8) & 0xFF) / 255.0
        let b = Double(argbHex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: a)
    }

    /// Initializes from packed `0xRRGGBB` hex integer with explicit alpha.
    public init(rgbHex: UInt32, alpha: Double = 1.0) {
        let r = Double((rgbHex >> 16) & 0xFF) / 255.0
        let g = Double((rgbHex >> 8) & 0xFF) / 255.0
        let b = Double(rgbHex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }

    /// Packed `0xAARRGGBB` representation.
    public var argbHex: UInt32 {
        let a = UInt32((OKLabColorMath.clamp01(alpha) * 255.0 + 0.5).rounded(.down)) & 0xFF
        let r = UInt32((OKLabColorMath.clamp01(red) * 255.0 + 0.5).rounded(.down)) & 0xFF
        let g = UInt32((OKLabColorMath.clamp01(green) * 255.0 + 0.5).rounded(.down)) & 0xFF
        let b = UInt32((OKLabColorMath.clamp01(blue) * 255.0 + 0.5).rounded(.down)) & 0xFF
        return (a << 24) | (r << 16) | (g << 8) | b
    }
}

/// Linear-light RGB color (`[0.0, 1.0]` inside sRGB gamut).
public struct LinearRGBColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = OKLabColorMath.clamp01(alpha)
    }
}

/// Perceptually uniform OKLab color coordinates (Björn Ottosson specification).
public struct OKLabColor: Codable, Hashable, Sendable {
    public var l: Double
    public var a: Double
    public var b: Double
    public var alpha: Double

    public init(l: Double, a: Double, b: Double, alpha: Double = 1.0) {
        self.l = l
        self.a = a
        self.b = b
        self.alpha = OKLabColorMath.clamp01(alpha)
    }

    public var chroma: Double {
        hypot(a, b)
    }

    public var hueRadians: Double {
        atan2(b, a)
    }

    public var hueDegrees: Double {
        let deg = atan2(b, a) * (180.0 / .pi)
        return deg < 0 ? deg + 360.0 : deg
    }
}

/// Perceptually uniform cylindrical OKLCH color coordinates (`L` in `[0, 1]`, `C >= 0`, `hDeg` in `[0, 360)`).
public struct OKLCHColor: Codable, Hashable, Sendable {
    public var l: Double
    public var c: Double
    public var hDeg: Double
    public var alpha: Double

    public init(l: Double, c: Double, hDeg: Double, alpha: Double = 1.0) {
        self.l = OKLabColorMath.clamp01(l)
        self.c = c.isFinite ? max(0.0, c) : 0.0
        if hDeg.isFinite {
            let wrapped = hDeg.truncatingRemainder(dividingBy: 360.0)
            self.hDeg = wrapped < 0 ? wrapped + 360.0 : wrapped
        } else {
            self.hDeg = 0.0
        }
        self.alpha = OKLabColorMath.clamp01(alpha)
    }
}

// MARK: - OKLabColorMath

/// High-precision sRGB <-> Linear RGB <-> OKLab conversion, perceptual color interpolation,
/// WCAG 2.1 relative luminance & contrast math, and adaptive foreground calibration.
public enum OKLabColorMath: Sendable {
    @inline(__always)
    public static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(max(value, 0.0), 1.0)
    }

    // MARK: - IEC 61966-2-1 sRGB Transfer Functions

    /// Converts a single sRGB channel `[0, 1]` to linear light `[0, 1]`.
    public static func srgbChannelToLinear(_ channel: Double) -> Double {
        let c = clamp01(channel)
        if c <= 0.04045 {
            return c / 12.92
        }
        return pow((c + 0.055) / 1.055, 2.4)
    }

    /// Converts a single linear-light channel `[0, 1]` to sRGB `[0, 1]`.
    public static func linearChannelToSrgb(_ channel: Double) -> Double {
        let v = clamp01(channel)
        if v <= 0.0031308 {
            return 12.92 * v
        }
        return 1.055 * pow(v, 1.0 / 2.4) - 0.055
    }

    public static func srgbToLinear(_ color: SRGBColor) -> LinearRGBColor {
        LinearRGBColor(
            red: srgbChannelToLinear(color.red),
            green: srgbChannelToLinear(color.green),
            blue: srgbChannelToLinear(color.blue),
            alpha: color.alpha
        )
    }

    public static func linearToSrgb(_ linear: LinearRGBColor) -> SRGBColor {
        SRGBColor(
            red: linearChannelToSrgb(linear.red),
            green: linearChannelToSrgb(linear.green),
            blue: linearChannelToSrgb(linear.blue),
            alpha: linear.alpha
        )
    }

    // MARK: - Linear RGB <-> OKLab (Björn Ottosson Official Matrices)

    public static func linearRgbToOklab(_ linear: LinearRGBColor) -> OKLabColor {
        let r = linear.red
        let g = linear.green
        let b = linear.blue

        let lCone = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
        let mCone = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
        let sCone = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b

        let lPrime = cbrt(lCone)
        let mPrime = cbrt(mCone)
        let sPrime = cbrt(sCone)

        let labL = 0.2104542553 * lPrime + 0.7936177850 * mPrime - 0.0040720468 * sPrime
        let labA = 1.9779984951 * lPrime - 2.4285922050 * mPrime + 0.4505937099 * sPrime
        let labB = 0.0259040371 * lPrime + 0.7827717662 * mPrime - 0.8086757660 * sPrime

        return OKLabColor(l: labL, a: labA, b: labB, alpha: linear.alpha)
    }

    /// Converts OKLab back to Linear RGB with luminance-preserving gamut pullback when outside `[0, 1]`.
    public static func oklabToLinearRgb(_ lab: OKLabColor, clampGamut: Bool = true) -> LinearRGBColor {
        guard lab.l.isFinite, lab.a.isFinite, lab.b.isFinite else {
            return LinearRGBColor(red: 0, green: 0, blue: 0, alpha: lab.alpha)
        }

        let lPrime = lab.l + 0.3963377774 * lab.a + 0.2158037573 * lab.b
        let mPrime = lab.l - 0.1055613458 * lab.a - 0.0638541728 * lab.b
        let sPrime = lab.l - 0.0894841775 * lab.a - 1.2914855480 * lab.b

        let lCone = lPrime * lPrime * lPrime
        let mCone = mPrime * mPrime * mPrime
        let sCone = sPrime * sPrime * sPrime

        var linR =  4.0767416621 * lCone - 3.3077115913 * mCone + 0.2309699292 * sCone
        var linG = -1.2684380046 * lCone + 2.6097574011 * mCone - 0.3413193965 * sCone
        var linB = -0.0041960863 * lCone - 0.7034186147 * mCone + 1.7076147010 * sCone

        if clampGamut && (linR < 0 || linG < 0 || linB < 0 || linR > 1 || linG > 1 || linB > 1) {
            let y = clamp01(0.2126 * linR + 0.7152 * linG + 0.0722 * linB)
            var scale = 1.0
            if linR < 0 { scale = y > 1e-6 ? min(scale, y / (y - linR)) : 0 }
            if linG < 0 { scale = y > 1e-6 ? min(scale, y / (y - linG)) : 0 }
            if linB < 0 { scale = y > 1e-6 ? min(scale, y / (y - linB)) : 0 }
            if linR > 1 { scale = y < 1 - 1e-6 ? min(scale, (1 - y) / (linR - y)) : 0 }
            if linG > 1 { scale = y < 1 - 1e-6 ? min(scale, (1 - y) / (linG - y)) : 0 }
            if linB > 1 { scale = y < 1 - 1e-6 ? min(scale, (1 - y) / (linB - y)) : 0 }
            scale = clamp01(scale)
            linR = clamp01(y + (linR - y) * scale)
            linG = clamp01(y + (linG - y) * scale)
            linB = clamp01(y + (linB - y) * scale)
        }

        return LinearRGBColor(red: linR, green: linG, blue: linB, alpha: lab.alpha)
    }

    public static func srgbToOklab(_ color: SRGBColor) -> OKLabColor {
        linearRgbToOklab(srgbToLinear(color))
    }

    public static func oklabToSrgb(_ lab: OKLabColor) -> SRGBColor {
        linearToSrgb(oklabToLinearRgb(lab, clampGamut: true))
    }

    // MARK: - OKLCH Constant-Hue & Gamut Boundary Math

    @inline(__always)
    public static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        guard edge1 > edge0 else { return x >= edge1 ? 1.0 : 0.0 }
        let t = clamp01((x - edge0) / (edge1 - edge0))
        return t * t * (3.0 - 2.0 * t)
    }

    /// Converts an `SRGBColor` into cylindrical `OKLCHColor` (`L`, `C`, `H°`).
    public static func srgbToOklch(_ color: SRGBColor) -> OKLCHColor {
        let lab = srgbToOklab(color)
        return OKLCHColor(l: lab.l, c: lab.chroma, hDeg: lab.hueDegrees, alpha: color.alpha)
    }

    /// Fast gamut membership test for raw `(L, a, b)` inside the sRGB linear cube `[0, 1]^3`.
    @inline(__always)
    public static func isOklabInSrgbGamut(l: Double, a: Double, b: Double) -> Bool {
        let lPrime = l + 0.3963377774 * a + 0.2158037573 * b
        let mPrime = l - 0.1055613458 * a - 0.0638541728 * b
        let sPrime = l - 0.0894841775 * a - 1.2914855480 * b
        if lPrime < 0.0 || mPrime < 0.0 || sPrime < 0.0 {
            return false
        }
        let lCone = lPrime * lPrime * lPrime
        let mCone = mPrime * mPrime * mPrime
        let sCone = sPrime * sPrime * sPrime
        let linR =  4.0767416621 * lCone - 3.3077115913 * mCone + 0.2309699292 * sCone
        let linG = -1.2684380046 * lCone + 2.6097574011 * mCone - 0.3413193965 * sCone
        let linB = -0.0041960863 * lCone - 0.7034186147 * mCone + 1.7076147010 * sCone
        return linR >= -1e-4 && linR <= 1.0001
            && linG >= -1e-4 && linG <= 1.0001
            && linB >= -1e-4 && linB <= 1.0001
    }

    /// Binary-searches the maximum in-gamut sRGB chroma at lightness `l` along constant hue `(cosH, sinH)`.
    public static func maxSrgbChromaAtOklabL(l: Double, cosH: Double, sinH: Double) -> Double {
        guard l > 0.001 && l < 0.999 else { return 0.0 }
        var lo = 0.0
        var hi = 0.36
        for _ in 0 ..< 11 {
            let mid = (lo + hi) * 0.5
            if isOklabInSrgbGamut(l: l, a: mid * cosH, b: mid * sinH) {
                lo = mid
            } else {
                hi = mid
            }
        }
        return lo
    }

    /// Fast WCAG 2.1 relative luminance directly from `(L, a, b)` without gamma encode/decode round-trip.
    @inline(__always)
    public static func oklabRelativeLuminanceFast(l: Double, a: Double, b: Double) -> Double {
        let lPrime = l + 0.3963377774 * a + 0.2158037573 * b
        let mPrime = l - 0.1055613458 * a - 0.0638541728 * b
        let sPrime = l - 0.0894841775 * a - 1.2914855480 * b
        let lCone = lPrime * lPrime * lPrime
        let mCone = mPrime * mPrime * mPrime
        let sCone = sPrime * sPrime * sPrime
        let linR = clamp01( 4.0767416621 * lCone - 3.3077115913 * mCone + 0.2309699292 * sCone)
        let linG = clamp01(-1.2684380046 * lCone + 2.6097574011 * mCone - 0.3413193965 * sCone)
        let linB = clamp01(-0.0041960863 * lCone - 0.7034186147 * mCone + 1.7076147010 * sCone)
        return clamp01(0.2126 * linR + 0.7152 * linG + 0.0722 * linB)
    }

    /// Converts OKLCH to `SRGBColor` while strictly locking perceived hue (`ΔH = 0°`) by pulling chroma inside sRGB gamut.
    public static func oklchToSrgbGamutMapped(
        l: Double,
        c: Double,
        hDeg: Double,
        alpha: Double = 1.0,
        gamutMargin: Double = 0.96
    ) -> SRGBColor {
        let safeL = clamp01(l)
        let safeC = c.isFinite ? max(0.0, c) : 0.0
        if safeC <= 1e-5 {
            return oklabToSrgb(OKLabColor(l: safeL, a: 0.0, b: 0.0, alpha: alpha))
        }
        let rad = hDeg * (.pi / 180.0)
        let cosH = cos(rad)
        let sinH = sin(rad)
        let maxC = maxSrgbChromaAtOklabL(l: safeL, cosH: cosH, sinH: sinH) * clamp01(gamutMargin)
        let finalC = min(safeC, maxC)
        return oklabToSrgb(OKLabColor(l: safeL, a: finalC * cosH, b: finalC * sinH, alpha: alpha))
    }

    /// Convenience converter from `OKLCHColor` to gamut-mapped `SRGBColor`.
    public static func oklchToSrgb(_ lch: OKLCHColor) -> SRGBColor {
        oklchToSrgbGamutMapped(l: lch.l, c: lch.c, hDeg: lch.hDeg, alpha: lch.alpha)
    }

    // MARK: - Perceptual OKLab Interpolation

    /// Smoothly interpolates between two sRGB colors in OKLab space, eliminating muddy gray midpoints.
    public static func lerpOklab(from: SRGBColor, to: SRGBColor, t: Double) -> SRGBColor {
        guard t.isFinite else { return from }
        if t <= 0 { return from }
        if t >= 1 || from == to { return to }
        let lab0 = srgbToOklab(from)
        let lab1 = srgbToOklab(to)
        let mixed = OKLabColor(
            l: lab0.l + (lab1.l - lab0.l) * t,
            a: lab0.a + (lab1.a - lab0.a) * t,
            b: lab0.b + (lab1.b - lab0.b) * t,
            alpha: from.alpha + (to.alpha - from.alpha) * t
        )
        return oklabToSrgb(mixed)
    }

    // MARK: - WCAG 2.1 Relative Luminance & Contrast Ratio

    /// Computes WCAG 2.1 relative luminance `Y` in `[0.0, 1.0]`.
    public static func relativeLuminance(of color: SRGBColor) -> Double {
        let lin = srgbToLinear(color)
        return clamp01(0.2126 * lin.red + 0.7152 * lin.green + 0.0722 * lin.blue)
    }

    /// Computes WCAG 2.1 contrast ratio in `[1.0, 21.0]`.
    public static func contrastRatio(_ lhs: SRGBColor, _ rhs: SRGBColor) -> Double {
        let l1 = relativeLuminance(of: lhs)
        let l2 = relativeLuminance(of: rhs)
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    public static func meetsWCAGAA(
        _ foreground: SRGBColor,
        on background: SRGBColor,
        isLargeText: Bool = false
    ) -> Bool {
        contrastRatio(foreground, background) >= (isLargeText ? 3.0 : 4.5)
    }

    public static func meetsWCAGAAA(
        _ foreground: SRGBColor,
        on background: SRGBColor,
        isLargeText: Bool = false
    ) -> Bool {
        contrastRatio(foreground, background) >= (isLargeText ? 4.5 : 7.0)
    }

    /// Calibrates a candidate foreground color along OKLab lightness `L` to guarantee `>= minContrastRatio`
    /// against `background` while preserving perceived hue as closely as possible.
    public static func calibratedForeground(
        _ candidate: SRGBColor,
        on background: SRGBColor,
        minContrastRatio: Double = 4.5
    ) -> SRGBColor {
        if contrastRatio(candidate, background) >= minContrastRatio {
            return candidate
        }

        let bgLum = relativeLuminance(of: background)
        let preferLighter = contrastRatio(.white, background) >= contrastRatio(.black, background)
        let baseLab = srgbToOklab(candidate)

        // Binary search along OKLab L (with progressive chroma relaxation if needed)
        for chromaFactor in [1.0, 0.75, 0.45, 0.2, 0.0] {
            let scaledA = baseLab.a * chromaFactor
            let scaledB = baseLab.b * chromaFactor

            let extremeL = preferLighter ? 1.0 : 0.0
            let extremeColor = oklabToSrgb(OKLabColor(l: extremeL, a: scaledA, b: scaledB, alpha: candidate.alpha))
            guard contrastRatio(extremeColor, background) >= minContrastRatio else {
                continue
            }

            var low = preferLighter ? baseLab.l : 0.0
            var high = preferLighter ? 1.0 : baseLab.l
            var best = extremeColor

            for _ in 0 ..< 16 {
                let mid = (low + high) * 0.5
                let trial = oklabToSrgb(OKLabColor(l: mid, a: scaledA, b: scaledB, alpha: candidate.alpha))
                if contrastRatio(trial, background) >= minContrastRatio {
                    best = trial
                    if preferLighter {
                        high = mid
                    } else {
                        low = mid
                    }
                } else {
                    if preferLighter {
                        low = mid
                    } else {
                        high = mid
                    }
                }
            }
            return best
        }

        return bgLum < 0.179 ? SRGBColor(red: 1, green: 1, blue: 1, alpha: candidate.alpha)
            : SRGBColor(red: 0, green: 0, blue: 0, alpha: candidate.alpha)
    }
}
