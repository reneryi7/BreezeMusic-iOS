import SwiftUI
import CoreGraphics
import BreezeCore

#if canImport(UIKit)
import UIKit
#endif

/// Core visual identity color tokens shared across the main app and WidgetKit extensions.
public enum BreezeThemeTokens: Sendable {
    public static let deepBreezeBackground = Color(red: 0.031, green: 0.055, blue: 0.102)
    public static let watercolorLightBackground = Color(red: 0.949, green: 0.965, blue: 0.988)
    public static let brandAccent = Color(red: 0.106, green: 0.431, blue: 0.953)

    public static let deepBreezeBackgroundSRGB = SRGBColor(rgbHex: 0x0A0E17)
    public static let watercolorLightBackgroundSRGB = SRGBColor(rgbHex: 0xF2F6FC)
    public static let brandPrimaryDarkSRGB = SRGBColor(rgbHex: 0x2B8CFF)
    public static let brandPrimaryLightSRGB = SRGBColor(rgbHex: 0x1A73E8)
}

/// Entrypoint namespace for BreezeDesignSystem.
public enum BreezeDesignSystemModule: Sendable {
    public static let moduleName = "BreezeDesignSystem"
    public static let appDisplayName = BreezeBuildInfo.appDisplayName
    public static let minimumIOSVersion = BreezeCoreModule.minimumIOSVersion
}

// MARK: - SRGBColor <-> SwiftUI.Color & Color Space Helpers

public extension SRGBColor {
    /// Converts this normalized sRGB value into a SwiftUI `Color` in the standard sRGB space.
    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    /// Returns a copy of this color with an updated opacity clamped to `[0, 1]`.
    func withAlpha(_ newAlpha: Double) -> SRGBColor {
        SRGBColor(red: red, green: green, blue: blue, alpha: newAlpha)
    }

    /// Porter-Duff Source-Over alpha compositing of `self` over `background`.
    func composited(over background: SRGBColor) -> SRGBColor {
        let fgA = OKLabColorMath.clamp01(alpha)
        let bgA = OKLabColorMath.clamp01(background.alpha)
        let outA = fgA + bgA * (1.0 - fgA)
        guard outA > 1e-6 else {
            return SRGBColor(red: 0, green: 0, blue: 0, alpha: 0)
        }
        let invFg = 1.0 - fgA
        let r = (red * fgA + background.red * bgA * invFg) / outA
        let g = (green * fgA + background.green * bgA * invFg) / outA
        let b = (blue * fgA + background.blue * bgA * invFg) / outA
        return SRGBColor(red: r, green: g, blue: b, alpha: outA)
    }

    /// Linear sRGB channel interpolation (for lightweight surface mixes matching Android `lerp`).
    func lerpSRGB(to target: SRGBColor, t: Double) -> SRGBColor {
        let u = OKLabColorMath.clamp01(t)
        return SRGBColor(
            red: red + (target.red - red) * u,
            green: green + (target.green - green) * u,
            blue: blue + (target.blue - blue) * u,
            alpha: alpha + (target.alpha - alpha) * u
        )
    }

    /// Perceptual OKLab interpolation delegating to `OKLabColorMath`.
    func lerpOKLab(to target: SRGBColor, t: Double) -> SRGBColor {
        OKLabColorMath.lerpOklab(from: self, to: target, t: t)
    }

    /// Converts sRGB `[0, 1]` to HSV `(hue: 0..<360, saturation: 0...1, value: 0...1)`.
    func toHSV() -> (hue: Double, saturation: Double, value: Double) {
        let r = OKLabColorMath.clamp01(red)
        let g = OKLabColorMath.clamp01(green)
        let b = OKLabColorMath.clamp01(blue)
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC

        let saturation = maxC <= 1e-5 ? 0.0 : delta / maxC
        var hueRaw = 0.0
        if delta > 1e-5 {
            if maxC == r {
                hueRaw = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == g {
                hueRaw = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                hueRaw = 60.0 * (((r - g) / delta) + 4.0)
            }
        }
        let hue = hueRaw < 0.0 ? hueRaw + 360.0 : hueRaw
        return (hue, saturation, maxC)
    }

    /// Constructs an `SRGBColor` from HSV coordinates (`hue` in degrees, `saturation` and `value` in `[0, 1]`).
    init(hue: Double, saturation: Double, value: Double, alpha: Double = 1.0) {
        let cleanH = ((hue.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        let cleanS = OKLabColorMath.clamp01(saturation)
        let cleanV = OKLabColorMath.clamp01(value)
        let c = cleanV * cleanS
        let hDiv60 = cleanH / 60.0
        let x = c * (1.0 - abs(hDiv60.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = cleanV - c

        let sector = min(max(Int(hDiv60), 0), 5)
        let (r1, g1, b1): (Double, Double, Double)
        switch sector {
        case 0: (r1, g1, b1) = (c, x, 0)
        case 1: (r1, g1, b1) = (x, c, 0)
        case 2: (r1, g1, b1) = (0, c, x)
        case 3: (r1, g1, b1) = (0, x, c)
        case 4: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        self.init(red: r1 + m, green: g1 + m, blue: b1 + m, alpha: alpha)
    }

    /// Converts to a 4-component float vector `(r, g, b, a)` suitable for Metal uniform passing.
    var simdFloat4: SIMD4<Float> {
        SIMD4<Float>(Float(red), Float(green), Float(blue), Float(alpha))
    }

    /// Quantized 24-bit signature key (5-bit per channel) matching Android palette signature bucketing.
    var quantizedRGBKey: UInt32 {
        argbHex & 0xFFF8F8F8
    }
}

public extension Color {
    /// Creates a SwiftUI `Color` from a `BreezeCore.SRGBColor`.
    init(srgb: SRGBColor) {
        self.init(.sRGB, red: srgb.red, green: srgb.green, blue: srgb.blue, opacity: srgb.alpha)
    }

    /// Creates a SwiftUI `Color` from a `0xRRGGBB` hex literal.
    init(rgbHex: UInt32, alpha: Double = 1.0) {
        self.init(srgb: SRGBColor(rgbHex: rgbHex, alpha: alpha))
    }

    /// Creates a SwiftUI `Color` from a `0xAARRGGBB` hex literal.
    init(argbHex: UInt32) {
        self.init(srgb: SRGBColor(argbHex: argbHex))
    }

    #if canImport(UIKit)
    /// Resolves this SwiftUI `Color` into a normalized `SRGBColor` via `UIColor`.
    var resolvedSRGB: SRGBColor {
        let uiColor = UIColor(self)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return SRGBColor(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
        }
        if let cgColor = uiColor.cgColor.converted(
            to: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            intent: .defaultIntent,
            options: nil
        ), let comps = cgColor.components, comps.count >= 3 {
            let alpha = comps.count >= 4 ? Double(comps[3]) : Double(cgColor.alpha)
            return SRGBColor(red: Double(comps[0]), green: Double(comps[1]), blue: Double(comps[2]), alpha: alpha)
        }
        return .black
    }
    #endif
}
