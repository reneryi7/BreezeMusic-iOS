import CoreGraphics
import SwiftUI
import XCTest
import BreezeCore
@testable import BreezeDesignSystem

final class BreezeDesignSystemTests: XCTestCase {

    // MARK: - Helpers

    private func makeSolidCGImage(
        width: Int,
        height: Int,
        r: UInt8,
        g: UInt8,
        b: UInt8,
        a: UInt8 = 255
    ) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0 ..< (width * height) {
            let base = i * 4
            bytes[base] = r
            bytes[base + 1] = g
            bytes[base + 2] = b
            bytes[base + 3] = a
        }
        return createCGImage(fromRGBA8: bytes, width: width, height: height)
    }

    private func makeTriColorCGImage(width: Int, height: Int) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let base = (y * width + x) * 4
                let diag = x + y
                let t1 = (width + height) / 3
                let t2 = ((width + height) * 2) / 3
                if diag < t1 {
                    // Vivid crimson red region (top-left)
                    bytes[base] = 230; bytes[base + 1] = 45; bytes[base + 2] = 55; bytes[base + 3] = 255
                } else if diag < t2 {
                    // Vivid emerald teal region (center diagonal)
                    bytes[base] = 25; bytes[base + 1] = 200; bytes[base + 2] = 145; bytes[base + 3] = 255
                } else {
                    // Vivid royal blue region (bottom-right)
                    bytes[base] = 40; bytes[base + 1] = 115; bytes[base + 2] = 240; bytes[base + 3] = 255
                }
            }
        }
        return createCGImage(fromRGBA8: bytes, width: width, height: height)
    }

    private func createCGImage(fromRGBA8 bytes: [UInt8], width: Int, height: Int) -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let data = Data(bytes)
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else {
            fatalError("Failed to create test CGImage")
        }
        return image
    }

    private func circularHueDistance(_ h1: Double, _ h2: Double) -> Double {
        let diff = (((h1 - h2).truncatingRemainder(dividingBy: 360.0)) + 540.0).truncatingRemainder(dividingBy: 360.0) - 180.0
        return abs(diff)
    }

    // MARK: - Module Constants

    func testDesignSystemModuleConstants() {
        XCTAssertEqual(BreezeDesignSystemModule.moduleName, "BreezeDesignSystem")
        XCTAssertEqual(BreezeDesignSystemModule.appDisplayName, "微风音乐")
        XCTAssertEqual(BreezeDesignSystemModule.minimumIOSVersion, "17.0")
    }

    // MARK: - CoverPaletteExtractor Tests (48x48 Downsampling + 24-bin HSV + LRU Cache)

    func testCoverPaletteExtractorSolidChromaticImage() {
        let extractor = CoverPaletteExtractor(maxEntries: 8)
        // 128x128 solid vivid blue (exercises 48x48 CGContext downsampling)
        let blueImage = makeSolidCGImage(width: 128, height: 128, r: 30, g: 136, b: 229)

        guard let extracted = extractor.extract(from: blueImage, cacheKey: "https://imge.kugou.com/stdmusic/{size}/blue.jpg") else {
            XCTFail("Expected CoverMeshColors from solid blue CGImage")
            return
        }

        // Dominant hue should land in the blue sector (~195..225 deg)
        let domHSV = extracted.dominantAccentSRGB.toHSV()
        XCTAssertGreaterThanOrEqual(domHSV.hue, 185.0)
        XCTAssertLessThanOrEqual(domHSV.hue, 230.0)
        XCTAssertGreaterThanOrEqual(domHSV.saturation, 0.55)

        // Dark mesh values must stay clamped in [0.15, 0.28]
        for mesh in [extracted.meshPrimarySRGB, extracted.meshSecondarySRGB, extracted.meshTertiarySRGB] {
            let v = mesh.toHSV().value
            XCTAssertGreaterThanOrEqual(v, 0.14)
            XCTAssertLessThanOrEqual(v, 0.30)
        }

        // Verify 0ms synchronous cache hit via both raw template URL and normalized 150px URL
        let hitRaw = extractor.resolveCachedSync(for: "https://imge.kugou.com/stdmusic/{size}/blue.jpg")
        let hitNormalized = extractor.resolveCachedSync(for: "https://imge.kugou.com/stdmusic/150/blue.jpg")
        XCTAssertEqual(hitRaw, extracted)
        XCTAssertEqual(hitNormalized, extracted)
    }

    func testCoverPaletteExtractorAchromaticImagesFallbackToBrandAccents() {
        let whiteImage = makeSolidCGImage(width: 64, height: 64, r: 255, g: 255, b: 255)
        let blackImage = makeSolidCGImage(width: 64, height: 64, r: 0, g: 0, b: 0)

        guard let whitePal = CoverPaletteExtractor.extractFromCGImage(whiteImage),
              let blackPal = CoverPaletteExtractor.extractFromCGImage(blackImage) else {
            XCTFail("Expected valid palette for solid white and solid black images")
            return
        }

        // Achromatic covers have zero histogram weight -> fallback to Concept brand accents
        XCTAssertEqual(whitePal.dominantAccentSRGB, BreezeColorPalette.darkAbyss.brandPrimarySRGB)
        XCTAssertEqual(whitePal.secondaryAccentSRGB, BreezeColorPalette.darkAbyss.cyanAccentSRGB)
        XCTAssertEqual(whitePal.tertiaryAccentSRGB, BreezeColorPalette.darkAbyss.violetAccentSRGB)

        XCTAssertEqual(blackPal.dominantAccentSRGB, BreezeColorPalette.darkAbyss.brandPrimarySRGB)
        XCTAssertEqual(blackPal.secondaryAccentSRGB, BreezeColorPalette.darkAbyss.cyanAccentSRGB)
        XCTAssertEqual(blackPal.tertiaryAccentSRGB, BreezeColorPalette.darkAbyss.violetAccentSRGB)
    }

    func testCoverPaletteExtractorMultiColorTriRegionAndLRUEviction() {
        let extractor = CoverPaletteExtractor(maxEntries: 2)
        let triImage = makeTriColorCGImage(width: 120, height: 120)

        guard let pal = extractor.extract(from: triImage, cacheKey: "cover_1") else {
            XCTFail("Expected CoverMeshColors from tri-color CGImage")
            return
        }

        // Three distinct vivid accents should be separated by at least 25 degrees in hue
        let h1 = pal.dominantAccentSRGB.toHSV().hue
        let h2 = pal.secondaryAccentSRGB.toHSV().hue
        let h3 = pal.tertiaryAccentSRGB.toHSV().hue
        XCTAssertGreaterThanOrEqual(circularHueDistance(h1, h2), 25.0)
        XCTAssertGreaterThanOrEqual(circularHueDistance(h1, h3), 25.0)
        XCTAssertGreaterThanOrEqual(circularHueDistance(h2, h3), 25.0)

        // LRU eviction test (capacity = 2)
        extractor.store(.defaultStatic, for: "cover_2")
        // Touch cover_1 to make cover_2 least-recently-used
        XCTAssertNotNil(extractor.resolveCachedSync(for: "cover_1"))
        extractor.store(.defaultStatic, for: "cover_3")
        XCTAssertNotNil(extractor.resolveCachedSync(for: "cover_1"))
        XCTAssertNil(extractor.resolveCachedSync(for: "cover_2"))
        XCTAssertNotNil(extractor.resolveCachedSync(for: "cover_3"))
    }

    // MARK: - CoverColorRolesEngine & CommentThemePalette WCAG AA Tests

    func testCoverTonalPaletteMonotonicLuminance() {
        let extremeSeeds: [SRGBColor] = [
            .white,
            .black,
            SRGBColor(rgbHex: 0xFF0000),
            SRGBColor(rgbHex: 0xFFFF00),
            SRGBColor(rgbHex: 0x2B8CFF)
        ]

        for seed in extremeSeeds {
            let palette = CoverTonalPalette(seed: seed)
            var previousLum = -1.0
            for tone in CoverTonalPalette.standardTones {
                let lum = OKLabColorMath.relativeLuminance(of: palette.toneSRGB(tone))
                XCTAssertGreaterThanOrEqual(
                    lum + 1e-4,
                    previousLum,
                    "Tone \(tone) luminance should monotonically increase for seed 0x\(String(seed.argbHex, radix: 16))"
                )
                previousLum = lum
            }
        }
    }

    func testCoverColorRolesMeetsWCAGAAAcrossExtremeSeedsInDarkAndLightThemes() {
        let extremeSeeds: [(name: String, color: SRGBColor)] = [
            ("PureWhite", .white),
            ("PureBlack", .black),
            ("VibrantRed", SRGBColor(rgbHex: 0xFF0000)),
            ("BrightYellow", SRGBColor(rgbHex: 0xFFFF00)),
            ("NeonCyan", SRGBColor(rgbHex: 0x00FFFF)),
            ("DeepIndigo", SRGBColor(rgbHex: 0x0A0830)),
            ("MidGray", SRGBColor(rgbHex: 0x808080))
        ]

        for isDark in [true, false] {
            let baseSurface = isDark
                ? CoverColorRolesEngine.defaultDarkBaseSurface
                : CoverColorRolesEngine.defaultLightBaseSurface

            for (name, seed) in extremeSeeds {
                let roles = CoverColorRolesEngine.resolveRoles(seed: seed, isDark: isDark, baseSurface: baseSurface)
                let label = "\(name) [isDark=\(isDark)]"

                // Core WCAG AA (>= 4.5:1) legibility invariants
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(roles.primarySRGB, baseSurface),
                    4.5,
                    "primary vs baseSurface failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(roles.onPrimarySRGB, roles.primarySRGB),
                    4.5,
                    "onPrimary vs primary failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(roles.onPrimaryContainerSRGB, roles.primaryContainerSRGB),
                    4.5,
                    "onPrimaryContainer vs primaryContainer failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(roles.onPrimaryContainerSubtleSRGB, roles.primaryContainerSRGB),
                    4.5,
                    "onPrimaryContainerSubtle vs primaryContainer failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(roles.onSecondaryContainerSRGB, roles.secondaryContainerSRGB),
                    4.5,
                    "onSecondaryContainer vs secondaryContainer failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(roles.badgeForegroundSRGB, roles.badgeBackgroundSRGB),
                    4.5,
                    "badgeForeground vs badgeBackground failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(roles.toggleThumbSRGB, roles.toggleOnTrackSRGB),
                    4.5,
                    "toggleThumb vs toggleOnTrack failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(roles.stageLyricPrimarySRGB, CoverColorRolesEngine.defaultDarkStageBackdrop),
                    4.5,
                    "stageLyricPrimary vs dark stage failed WCAG AA for \(label)"
                )

                // Opaque 3-stop modal sheet surfaces must be fully opaque (alpha == 1.0)
                XCTAssertEqual(roles.sheetGradientTopSRGB.alpha, 1.0, accuracy: 1e-6)
                XCTAssertEqual(roles.sheetGradientMiddleSRGB.alpha, 1.0, accuracy: 1e-6)
                XCTAssertEqual(roles.sheetGradientBottomSRGB.alpha, 1.0, accuracy: 1e-6)
            }
        }
    }

    func testCommentThemePaletteWCAGAAAndFallbackAndBranchCollisionAvoidance() {
        let extremeSeeds: [(name: String, primary: SRGBColor, secondary: SRGBColor)] = [
            ("PureWhite", .white, .white),
            ("PureBlack", .black, .black),
            ("VibrantRed", SRGBColor(rgbHex: 0xFF0000), SRGBColor(rgbHex: 0xFF5500)),
            ("BrightYellow", SRGBColor(rgbHex: 0xFFFF00), SRGBColor(rgbHex: 0xFFD000)),
            ("ElectricBlue", SRGBColor(rgbHex: 0x0088FF), SRGBColor(rgbHex: 0x00E5FF))
        ]

        for isDark in [true, false] {
            // Disabled dynamic cover color must fall back to brand Concept Blue
            let fallback = CommentThemePalette.resolve(
                extractedPalette: .defaultStatic,
                isDark: isDark,
                dynamicCoverAccentEnabled: false
            )
            XCTAssertFalse(fallback.isDynamicActive)
            XCTAssertEqual(fallback.branchLevelColorsSRGB.count, 7)

            for (name, primary, secondary) in extremeSeeds {
                let mesh = CoverMeshColors(
                    meshPrimarySRGB: primary,
                    meshSecondarySRGB: secondary,
                    dominantAccentSRGB: primary,
                    secondaryAccentSRGB: secondary
                )
                let palette = CommentThemePalette.resolve(
                    extractedPalette: mesh,
                    isDark: isDark,
                    dynamicCoverAccentEnabled: true
                )
                let label = "Comment \(name) [isDark=\(isDark)]"

                XCTAssertTrue(palette.isDynamicActive)
                XCTAssertEqual(palette.branchLevelColorsSRGB.count, 7)
                XCTAssertEqual(palette.branchLevelColorsSRGB.first, palette.accentSRGB)

                // Reading well body text & secondary metadata must exceed WCAG AA
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(palette.primaryTextSRGB, palette.cardBgSRGB),
                    10.0,
                    "primaryText vs cardBg contrast too low for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(palette.secondaryTextSRGB, palette.cardBgSRGB),
                    4.5,
                    "secondaryText vs cardBg failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(palette.accentSRGB, palette.cardBgSRGB),
                    4.5,
                    "accent vs cardBg failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(palette.chipSelectedContentSRGB, palette.chipSelectedBgSRGB),
                    4.5,
                    "chipSelectedContent vs chipSelectedBg failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(palette.tagContentSRGB, palette.tagContainerBgSRGB),
                    4.5,
                    "tagContent vs tagContainerBg failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(palette.replyBannerContentSRGB, palette.replyBannerBgSRGB),
                    4.5,
                    "replyBannerContent vs replyBannerBg failed WCAG AA for \(label)"
                )
                XCTAssertGreaterThanOrEqual(
                    OKLabColorMath.contrastRatio(palette.primaryButtonContentSRGB, palette.primaryButtonBgSRGB),
                    4.5,
                    "primaryButtonContent vs primaryButtonBg failed WCAG AA for \(label)"
                )

                // Verify Level 2..7 branch colors avoid colliding within 28 deg of chromatic Level 1
                let l1HSV = palette.accentSRGB.toHSV()
                if l1HSV.saturation >= 0.08 {
                    for subColor in palette.branchLevelColorsSRGB.dropFirst() {
                        let dist = circularHueDistance(l1HSV.hue, subColor.toHSV().hue)
                        XCTAssertGreaterThanOrEqual(
                            dist,
                            28.0 - 0.5,
                            "Branch level color hue collided with Level 1 for \(label)"
                        )
                    }
                }
            }
        }
    }

    // MARK: - OKLab Dual-Slot Transition & 0 FPS Gate Tests

    func testOklabDualSlotTransition680msAnd120msAndInterruptionContinuity() {
        let redMesh = CoverMeshColors(
            meshPrimarySRGB: SRGBColor(rgbHex: 0x3A1014),
            meshSecondarySRGB: SRGBColor(rgbHex: 0x2B0C1A),
            dominantAccentSRGB: SRGBColor(rgbHex: 0xFF3B30),
            secondaryAccentSRGB: SRGBColor(rgbHex: 0xFF9500)
        )
        let blueMesh = CoverMeshColors(
            meshPrimarySRGB: SRGBColor(rgbHex: 0x0E1A2F),
            meshSecondarySRGB: SRGBColor(rgbHex: 0x13233F),
            dominantAccentSRGB: SRGBColor(rgbHex: 0x007AFF),
            secondaryAccentSRGB: SRGBColor(rgbHex: 0x34C759)
        )

        var transition = OklabDualSlotPaletteTransition(initialPalette: redMesh)
        XCTAssertFalse(transition.isTransitioning)

        XCTAssertTrue(transition.transition(to: blueMesh))
        XCTAssertTrue(transition.isTransitioning)

        // Advance halfway (~340ms out of 680ms)
        for _ in 0 ..< 10 {
            _ = transition.step(dt: 0.034, reducedMotion: false)
        }
        XCTAssertTrue(transition.isTransitioning)
        let midSnapshot = transition.resolvedPalette

        // Mid-transition interruption to a third palette must preserve C0 continuity from midSnapshot
        let greenMesh = CoverMeshColors(
            meshPrimarySRGB: SRGBColor(rgbHex: 0x0E2B1E),
            meshSecondarySRGB: SRGBColor(rgbHex: 0x102824),
            dominantAccentSRGB: SRGBColor(rgbHex: 0x00C4A7),
            secondaryAccentSRGB: SRGBColor(rgbHex: 0x30D158)
        )
        XCTAssertTrue(transition.transition(to: greenMesh))
        XCTAssertEqual(transition.fromPalette, midSnapshot)
        XCTAssertEqual(transition.progress, 0.0, accuracy: 1e-6)

        // Under Reduce Motion (120ms), two 70ms steps must finish and return false (0 FPS)
        XCTAssertTrue(transition.step(dt: 0.07, reducedMotion: true))
        XCTAssertFalse(transition.step(dt: 0.07, reducedMotion: true))
        XCTAssertFalse(transition.isTransitioning)
        XCTAssertEqual(transition.resolvedPalette, greenMesh)
    }

    func testAmbientBackgroundZeroFPSGating() {
        // Off-page, obscured, or inactive scene -> always 0 FPS
        XCTAssertFalse(BreezeAmbientBackgroundGate.shouldAnimateFrame(
            style: .fluidAurora, isVisible: false, isObscured: false, isSceneActive: true,
            reducedMotion: false, isPlaying: true, playMomentum: 1.0, isPaletteTransitioning: true
        ))
        XCTAssertFalse(BreezeAmbientBackgroundGate.shouldAnimateFrame(
            style: .rhythmHalo, isVisible: true, isObscured: true, isSceneActive: true,
            reducedMotion: false, isPlaying: true, playMomentum: 1.0, isPaletteTransitioning: false
        ))
        XCTAssertFalse(BreezeAmbientBackgroundGate.shouldAnimateFrame(
            style: .nightStardust, isVisible: true, isObscured: false, isSceneActive: false,
            reducedMotion: false, isPlaying: true, playMomentum: 1.0, isPaletteTransitioning: false
        ))

        // Cover blur stops immediately at 0 FPS once palette dissolve completes, even while playing
        XCTAssertFalse(BreezeAmbientBackgroundGate.shouldAnimateFrame(
            style: .coverBlur, isVisible: true, isObscured: false, isSceneActive: true,
            reducedMotion: false, isPlaying: true, playMomentum: 1.0, isPaletteTransitioning: false
        ))
        XCTAssertTrue(BreezeAmbientBackgroundGate.shouldAnimateFrame(
            style: .coverBlur, isVisible: true, isObscured: false, isSceneActive: true,
            reducedMotion: false, isPlaying: false, playMomentum: 0.0, isPaletteTransitioning: true
        ))

        // Paused & settled dynamic background -> 0 FPS
        XCTAssertFalse(BreezeAmbientBackgroundGate.shouldAnimateFrame(
            style: .fluidAurora, isVisible: true, isObscured: false, isSceneActive: true,
            reducedMotion: false, isPlaying: false, playMomentum: 0.0, isPaletteTransitioning: false
        ))

        // Reduce motion disables ambient motion once palette dissolve settles
        XCTAssertFalse(BreezeAmbientBackgroundGate.shouldAnimateFrame(
            style: .nightStardust, isVisible: true, isObscured: false, isSceneActive: true,
            reducedMotion: true, isPlaying: true, playMomentum: 1.0, isPaletteTransitioning: false
        ))
    }

    // MARK: - BreezeAdaptiveLayoutInfo Breakpoint Matrix Tests

    func testAdaptiveLayoutPhonePortraitAndLandscapeNeverEnableTabletMultiPane() {
        let portrait = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 393, height: 852),
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            idiom: .phone
        )
        XCTAssertFalse(portrait.isLargeScreenDevice)
        XCTAssertFalse(portrait.isLandscape)
        XCTAssertEqual(portrait.navigationMode, .bottomBar)
        XCTAssertFalse(portrait.useTwoColumnSongOrCardGrid)
        XCTAssertFalse(portrait.useTwoPaneDetailLayout)
        XCTAssertFalse(portrait.useMasterDetailSettings)
        XCTAssertFalse(portrait.isTabletLandscapePlayer)
        XCTAssertNil(portrait.miniPlayerMaxWidth)
        XCTAssertNil(portrait.singleColumnMaxWidth)
        XCTAssertEqual(portrait.horizontalContentPadding, 16)
        XCTAssertEqual(portrait.gridColumnCount, 1)

        // Wide iPhone Pro Max in landscape (932x430) must STILL stay pure phone navigation
        let landscape = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 932, height: 430),
            horizontalSizeClass: .regular,
            verticalSizeClass: .compact,
            idiom: .phone
        )
        XCTAssertTrue(landscape.isLandscape)
        XCTAssertFalse(landscape.isLargeScreenDevice)
        XCTAssertEqual(landscape.navigationMode, .bottomBar)
        XCTAssertFalse(landscape.useTwoColumnSongOrCardGrid)
        XCTAssertFalse(landscape.useTwoPaneDetailLayout)
        XCTAssertFalse(landscape.useMasterDetailSettings)
        XCTAssertFalse(landscape.isTabletLandscapePlayer)
        XCTAssertEqual(landscape.gridColumnCount, 1)
    }

    func testAdaptiveLayoutIPadLandscapeFullScreen() {
        let info = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 1194, height: 834),
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            idiom: .pad
        )
        XCTAssertTrue(info.isLargeScreenDevice)
        XCTAssertTrue(info.isLandscape)
        XCTAssertEqual(info.widthSizeClass, .expanded)
        XCTAssertEqual(info.navigationMode, .dualPaneHome)
        XCTAssertTrue(info.useTwoColumnSongOrCardGrid)
        XCTAssertTrue(info.useTwoPaneDetailLayout)
        XCTAssertTrue(info.useMasterDetailSettings)
        XCTAssertTrue(info.isTabletLandscapePlayer)
        XCTAssertEqual(info.miniPlayerMaxWidth, 500)
        XCTAssertEqual(info.singleColumnMaxWidth, 820)
        XCTAssertEqual(info.horizontalContentPadding, 24)
        XCTAssertEqual(info.gridColumnCount, 3)
    }

    func testAdaptiveLayoutIPadPortrait() {
        let info = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 834, height: 1194),
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            idiom: .pad
        )
        XCTAssertTrue(info.isLargeScreenDevice)
        XCTAssertFalse(info.isLandscape)
        XCTAssertEqual(info.widthSizeClass, .medium)
        XCTAssertEqual(info.navigationMode, .bottomBar)
        XCTAssertTrue(info.useTwoColumnSongOrCardGrid)
        XCTAssertFalse(info.useTwoPaneDetailLayout)
        XCTAssertFalse(info.useMasterDetailSettings)
        XCTAssertFalse(info.isTabletLandscapePlayer)
        XCTAssertEqual(info.miniPlayerMaxWidth, 460)
        XCTAssertEqual(info.singleColumnMaxWidth, 740)
        XCTAssertEqual(info.horizontalContentPadding, 20)
        XCTAssertEqual(info.gridColumnCount, 2)
    }

    func testAdaptiveLayoutIPadOneThirdSplitView() {
        // iPad 1/3 Split View (~375x1024, compact horizontal size class)
        let info = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 375, height: 1024),
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            idiom: .pad
        )
        XCTAssertTrue(info.isLargeScreenDevice)
        XCTAssertFalse(info.isLandscape)
        XCTAssertEqual(info.widthSizeClass, .compact)
        XCTAssertEqual(info.navigationMode, .bottomBar)
        XCTAssertFalse(info.useTwoColumnSongOrCardGrid)
        XCTAssertFalse(info.useTwoPaneDetailLayout)
        XCTAssertFalse(info.useMasterDetailSettings)
        XCTAssertFalse(info.isTabletLandscapePlayer)
        XCTAssertEqual(info.miniPlayerMaxWidth, 400)
        XCTAssertNil(info.singleColumnMaxWidth)
        XCTAssertEqual(info.horizontalContentPadding, 14)
        XCTAssertEqual(info.gridColumnCount, 1)
    }

    func testAdaptiveLayoutIPadShortLandscapeGuards() {
        // Wide but short Stage Manager / top-bottom window (860x420) must suppress dual-pane & landscape player
        let shortWide = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 860, height: 420),
            horizontalSizeClass: .regular,
            verticalSizeClass: .compact,
            idiom: .pad
        )
        XCTAssertEqual(shortWide.navigationMode, .bottomBar)
        XCTAssertFalse(shortWide.useTwoPaneDetailLayout)
        XCTAssertFalse(shortWide.isTabletLandscapePlayer)
        XCTAssertTrue(shortWide.useMasterDetailSettings) // width >= 760 && isLandscape
    }

    // MARK: - BreezeThemeManager Persistence Test

    @MainActor
    func testThemeManagerPersistsPreferencesAcrossInstances() {
        let suiteName = "com.concept.music.ios.tests.theme.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var widgetReloadCount = 0
        var awakeHistory: [Bool] = []

        let manager1 = BreezeThemeManager(userDefaults: defaults)
        XCTAssertEqual(manager1.themeMode, .darkAbyss)
        XCTAssertTrue(manager1.dynamicCoverColorEnabled)
        XCTAssertEqual(manager1.coverStyle, .vinyl)
        XCTAssertEqual(manager1.playerBackgroundStyle, .fluidAurora)
        XCTAssertFalse(manager1.keepScreenAwake)

        manager1.onThemeChangedForWidgets = { widgetReloadCount += 1 }
        manager1.onKeepScreenAwakeChanged = { awakeHistory.append($0) }

        manager1.themeMode = .lightWatercolor
        manager1.dynamicCoverColorEnabled = false
        manager1.coverStyle = .immersive
        manager1.playerBackgroundStyle = .rhythmHalo
        manager1.keepScreenAwake = true

        XCTAssertEqual(widgetReloadCount, 2)
        XCTAssertEqual(awakeHistory, [true])

        let manager2 = BreezeThemeManager(userDefaults: defaults)
        XCTAssertEqual(manager2.themeMode, .lightWatercolor)
        XCTAssertFalse(manager2.dynamicCoverColorEnabled)
        XCTAssertEqual(manager2.coverStyle, .immersive)
        XCTAssertEqual(manager2.playerBackgroundStyle, .rhythmHalo)
        XCTAssertTrue(manager2.keepScreenAwake)

        // Verify nonisolated shared widget readers
        XCTAssertEqual(BreezeThemeManager.readSharedThemeMode(userDefaults: defaults), .lightWatercolor)
        XCTAssertFalse(BreezeThemeManager.readSharedDynamicCoverColorEnabled(userDefaults: defaults))
    }
}
