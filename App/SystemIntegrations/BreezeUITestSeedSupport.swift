import BreezeCore
import BreezeDesignSystem
import Foundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - BreezeUITestSeedSupport (Deterministic Offline Covers & Multi-Screen Preview Data)

/// Generates deterministic local PNG album covers and seeds rich offline preview datasets
/// exclusively under `-BreezeUITestMode` so GitHub Actions Simulator screenshots render crisp
/// album art, zero empty placeholders, and zero network-blocked loading spinners.
@MainActor
public enum BreezeUITestSeedSupport {
    private static var hasSeededCurrentProcess: Bool = false

    private struct CoverThemeSpec {
        let filename: String
        let topHex: UInt32
        let midHex: UInt32
        let bottomHex: UInt32
        let orb1Hex: UInt32
        let orb2Hex: UInt32
        let ringHex: UInt32
        let styleVariant: Int
    }

    private static let coverSpecs: [CoverThemeSpec] = [
        .init(filename: "cover_01_abyss_aurora.png", topHex: 0x102854, midHex: 0x1C4E9C, bottomHex: 0x0A152B, orb1Hex: 0x38C6FF, orb2Hex: 0x00D4B4, ringHex: 0xB8E6FF, styleVariant: 0),
        .init(filename: "cover_02_coral_sunset.png", topHex: 0xFF6B5B, midHex: 0xE64B73, bottomHex: 0x3D1C3E, orb1Hex: 0xFFD166, orb2Hex: 0xFF9F80, ringHex: 0xFFF0E6, styleVariant: 1),
        .init(filename: "cover_03_iris_twilight.png", topHex: 0x4A38C2, midHex: 0x7A5CF5, bottomHex: 0x17143A, orb1Hex: 0xA98EFF, orb2Hex: 0x3CE0D0, ringHex: 0xE5DBFF, styleVariant: 2),
        .init(filename: "cover_04_jade_breeze.png", topHex: 0x0A6C6E, midHex: 0x12A594, bottomHex: 0x09242E, orb1Hex: 0x6BF2D8, orb2Hex: 0x3B9BFF, ringHex: 0xD7FFF6, styleVariant: 3),
        .init(filename: "cover_05_amber_vinyl.png", topHex: 0xB86214, midHex: 0xE59A2B, bottomHex: 0x2E1A0B, orb1Hex: 0xFFE08A, orb2Hex: 0xFF7D54, ringHex: 0xFFF4D4, styleVariant: 0),
        .init(filename: "cover_06_sakura_mist.png", topHex: 0xD95B82, midHex: 0xF294B2, bottomHex: 0x432347, orb1Hex: 0xFFD6E5, orb2Hex: 0x9C8CFF, ringHex: 0xFFF0F5, styleVariant: 1),
        .init(filename: "cover_07_ocean_cobalt.png", topHex: 0x14458C, midHex: 0x2B8CFF, bottomHex: 0x0C1C38, orb1Hex: 0x70D6FF, orb2Hex: 0x5E72EB, ringHex: 0xDCF2FF, styleVariant: 2),
        .init(filename: "cover_08_midnight_gold.png", topHex: 0x1D2238, midHex: 0x3E3B6E, bottomHex: 0x0E1220, orb1Hex: 0xF5B942, orb2Hex: 0x5EC7FF, ringHex: 0xFCE8B6, styleVariant: 3)
    ]

    /// Seeds all primary stores (`PlaybackStore`, `DiscoverViewModel`, `LibraryHomeViewModel`,
    /// `SearchViewModel`) once per process with matching offline PNG artwork.
    public static func seedAllUITestDemoData(
        into container: BreezeAppContainer,
        seedDemoPlayer: Bool
    ) {
        let coverURLs = ensureGeneratedDemoCoverURLs()
        if !hasSeededCurrentProcess {
            hasSeededCurrentProcess = true
            container.discoverViewModel.seedUITestPreviewData(coverURLs: coverURLs)
            container.libraryHomeViewModel.seedUITestPreviewData(coverURLs: coverURLs)
            container.searchViewModel.seedUITestPreviewData()
        }
        if seedDemoPlayer && container.playbackStore.currentSong == nil {
            container.playbackStore.seedUITestPreviewState(coverURLs: coverURLs)
        }
    }

    /// Generates (or reuses) 8 crisp 480×480 artistic album covers under temporary storage and returns `file://` URLs.
    public static func ensureGeneratedDemoCoverURLs() -> [String] {
        #if canImport(UIKit)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BreezeUITestCovers_v1", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var urls: [String] = []
        urls.reserveCapacity(coverSpecs.count)

        for spec in coverSpecs {
            let fileURL = dir.appendingPathComponent(spec.filename)
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                if let pngData = renderCoverPNG(spec: spec) {
                    try? pngData.write(to: fileURL, options: .atomic)
                }
            }
            if FileManager.default.fileExists(atPath: fileURL.path) {
                urls.append(fileURL.absoluteString)
            }
        }
        return urls
        #else
        return []
        #endif
    }

    #if canImport(UIKit)
    private static func uiColor(hex: UInt32, alpha: CGFloat = 1.0) -> UIColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: alpha)
    }

    private static func renderCoverPNG(spec: CoverThemeSpec) -> Data? {
        let size = CGSize(width: 480, height: 480)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let colorSpace = CGColorSpaceCreateDeviceRGB()

            // 1. Rich three-stop base gradient
            let bgColors: [CGColor] = [
                uiColor(hex: spec.topHex).cgColor,
                uiColor(hex: spec.midHex).cgColor,
                uiColor(hex: spec.bottomHex).cgColor
            ]
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors as CFArray, locations: [0.0, 0.52, 1.0]) {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }

            // 2. Dual luminous aurora orbs
            let orb1Center: CGPoint
            let orb2Center: CGPoint
            switch spec.styleVariant % 4 {
            case 0:
                orb1Center = CGPoint(x: 132, y: 128)
                orb2Center = CGPoint(x: 368, y: 344)
            case 1:
                orb1Center = CGPoint(x: 346, y: 134)
                orb2Center = CGPoint(x: 136, y: 356)
            case 2:
                orb1Center = CGPoint(x: 240, y: 136)
                orb2Center = CGPoint(x: 344, y: 364)
            default:
                orb1Center = CGPoint(x: 146, y: 248)
                orb2Center = CGPoint(x: 356, y: 170)
            }

            drawRadialGlow(
                cg: cg,
                colorSpace: colorSpace,
                center: orb1Center,
                radius: 220,
                color: uiColor(hex: spec.orb1Hex, alpha: 0.72)
            )
            drawRadialGlow(
                cg: cg,
                colorSpace: colorSpace,
                center: orb2Center,
                radius: 210,
                color: uiColor(hex: spec.orb2Hex, alpha: 0.62)
            )

            // 3. Minimalist editorial vinyl / acoustic rings
            cg.saveGState()
            let center = CGPoint(x: 240, y: 240)
            cg.setStrokeColor(uiColor(hex: spec.ringHex, alpha: 0.34).cgColor)
            cg.setLineWidth(2.4)
            cg.addArc(center: center, radius: 136, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.strokePath()

            cg.setStrokeColor(uiColor(hex: spec.ringHex, alpha: 0.20).cgColor)
            cg.setLineWidth(1.5)
            cg.addArc(center: center, radius: 178, startAngle: -0.45, endAngle: .pi * 1.35, clockwise: false)
            cg.strokePath()

            cg.setFillColor(uiColor(hex: spec.ringHex, alpha: 0.16).cgColor)
            cg.addArc(center: center, radius: 66, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.fillPath()

            // Crisp central acoustic wave bars
            cg.setFillColor(UIColor.white.withAlphaComponent(0.86).cgColor)
            let barHeights: [CGFloat] = [34, 66, 92, 54, 76, 40]
            let barWidth: CGFloat = 10
            let barSpacing: CGFloat = 10
            let totalW = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barSpacing
            let startX = center.x - totalW * 0.5
            for (idx, h) in barHeights.enumerated() {
                let bx = startX + CGFloat(idx) * (barWidth + barSpacing)
                let by = center.y - h * 0.5
                let barRect = CGRect(x: bx, y: by, width: barWidth, height: h)
                let path = UIBezierPath(roundedRect: barRect, cornerRadius: barWidth * 0.5)
                cg.addPath(path.cgPath)
                cg.fillPath()
            }

            // Subtle diagonal sheen
            let sheenColors: [CGColor] = [
                UIColor.white.withAlphaComponent(0.18).cgColor,
                UIColor.white.withAlphaComponent(0.0).cgColor
            ]
            if let sheen = CGGradient(colorsSpace: colorSpace, colors: sheenColors as CFArray, locations: [0.0, 1.0]) {
                cg.drawLinearGradient(
                    sheen,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: rect.width * 0.72, y: rect.height * 0.72),
                    options: []
                )
            }
            cg.restoreGState()
        }
        return image.pngData()
    }

    private static func drawRadialGlow(
        cg: CGContext,
        colorSpace: CGColorSpace,
        center: CGPoint,
        radius: CGFloat,
        color: UIColor
    ) {
        let colors: [CGColor] = [color.cgColor, color.withAlphaComponent(0).cgColor]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0.0, 1.0]) else {
            return
        }
        cg.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: [.drawsAfterEndLocation]
        )
    }
    #endif
}
