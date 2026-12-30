import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import BreezeCore

// MARK: - CoverMeshColors

/// 9-slot palette extracted from an album artwork via 64×64 OKLab 3D K-Means++ clustering,
/// faithful monochrome channel, skin-tone deweighting, anti-olive yellow calibration,
/// vertical composition alignment, and OKLab 2-cluster immersive edge mode extraction.
public struct CoverMeshColors: Codable, Hashable, Sendable {
    public var meshPrimarySRGB: SRGBColor
    public var meshSecondarySRGB: SRGBColor
    public var meshTertiarySRGB: SRGBColor

    public var dominantAccentSRGB: SRGBColor
    public var secondaryAccentSRGB: SRGBColor
    public var tertiaryAccentSRGB: SRGBColor

    public var immersiveTopSRGB: SRGBColor
    public var immersiveBottomSRGB: SRGBColor
    public var immersiveBottomDeepSRGB: SRGBColor

    public init(
        meshPrimarySRGB: SRGBColor,
        meshSecondarySRGB: SRGBColor,
        meshTertiarySRGB: SRGBColor = SRGBColor(rgbHex: 0x191B38),
        dominantAccentSRGB: SRGBColor,
        secondaryAccentSRGB: SRGBColor,
        tertiaryAccentSRGB: SRGBColor = SRGBColor(rgbHex: 0x8B7CFF),
        immersiveTopSRGB: SRGBColor = SRGBColor(rgbHex: 0x1C273A),
        immersiveBottomSRGB: SRGBColor = SRGBColor(rgbHex: 0x162031),
        immersiveBottomDeepSRGB: SRGBColor = SRGBColor(rgbHex: 0x101927)
    ) {
        self.meshPrimarySRGB = meshPrimarySRGB
        self.meshSecondarySRGB = meshSecondarySRGB
        self.meshTertiarySRGB = meshTertiarySRGB
        self.dominantAccentSRGB = dominantAccentSRGB
        self.secondaryAccentSRGB = secondaryAccentSRGB
        self.tertiaryAccentSRGB = tertiaryAccentSRGB
        self.immersiveTopSRGB = immersiveTopSRGB
        self.immersiveBottomSRGB = immersiveBottomSRGB
        self.immersiveBottomDeepSRGB = immersiveBottomDeepSRGB
    }

    // MARK: - SwiftUI Color Convenience Properties

    public var meshPrimary: Color { meshPrimarySRGB.swiftUIColor }
    public var meshSecondary: Color { meshSecondarySRGB.swiftUIColor }
    public var meshTertiary: Color { meshTertiarySRGB.swiftUIColor }

    public var dominantAccent: Color { dominantAccentSRGB.swiftUIColor }
    public var secondaryAccent: Color { secondaryAccentSRGB.swiftUIColor }
    public var tertiaryAccent: Color { tertiaryAccentSRGB.swiftUIColor }

    public var immersiveTopColor: Color { immersiveTopSRGB.swiftUIColor }
    public var immersiveBottomColor: Color { immersiveBottomSRGB.swiftUIColor }
    public var immersiveBottomDeepColor: Color { immersiveBottomDeepSRGB.swiftUIColor }

    /// Brand fallback palette used when dynamic cover extraction is disabled or unavailable.
    public static let defaultStatic = CoverMeshColors(
        meshPrimarySRGB: SRGBColor(rgbHex: 0x0E1A2F),
        meshSecondarySRGB: SRGBColor(rgbHex: 0x13233F),
        meshTertiarySRGB: SRGBColor(rgbHex: 0x191B38),
        dominantAccentSRGB: BreezeColorPalette.darkAbyss.brandPrimarySRGB,
        secondaryAccentSRGB: BreezeColorPalette.darkAbyss.cyanAccentSRGB,
        tertiaryAccentSRGB: BreezeColorPalette.darkAbyss.violetAccentSRGB
    )

    /// Quantized signature hash matching Android's 5-bit-per-channel palette signature bucketing.
    public var quantizedSignature: UInt64 {
        let mp = UInt64(meshPrimarySRGB.quantizedRGBKey)
        let ms = UInt64(meshSecondarySRGB.quantizedRGBKey)
        let mt = UInt64(meshTertiarySRGB.quantizedRGBKey)
        let ap = UInt64(dominantAccentSRGB.quantizedRGBKey)
        let asec = UInt64(secondaryAccentSRGB.quantizedRGBKey)
        let at = UInt64(tertiaryAccentSRGB.quantizedRGBKey)
        return ((mp &* 31 &+ ms) &* 31) &+ ((mt &* 31 &+ ap) &* 17) &+ (asec &* 31 &+ at)
    }

    /// Interpolates all 9 slots perceptually in OKLab color space.
    public func lerpOKLab(to target: CoverMeshColors, t: Double) -> CoverMeshColors {
        let u = OKLabColorMath.clamp01(t)
        if u <= 0 { return self }
        if u >= 1 || self == target { return target }
        return CoverMeshColors(
            meshPrimarySRGB: meshPrimarySRGB.lerpOKLab(to: target.meshPrimarySRGB, t: u),
            meshSecondarySRGB: meshSecondarySRGB.lerpOKLab(to: target.meshSecondarySRGB, t: u),
            meshTertiarySRGB: meshTertiarySRGB.lerpOKLab(to: target.meshTertiarySRGB, t: u),
            dominantAccentSRGB: dominantAccentSRGB.lerpOKLab(to: target.dominantAccentSRGB, t: u),
            secondaryAccentSRGB: secondaryAccentSRGB.lerpOKLab(to: target.secondaryAccentSRGB, t: u),
            tertiaryAccentSRGB: tertiaryAccentSRGB.lerpOKLab(to: target.tertiaryAccentSRGB, t: u),
            immersiveTopSRGB: immersiveTopSRGB.lerpOKLab(to: target.immersiveTopSRGB, t: u),
            immersiveBottomSRGB: immersiveBottomSRGB.lerpOKLab(to: target.immersiveBottomSRGB, t: u),
            immersiveBottomDeepSRGB: immersiveBottomDeepSRGB.lerpOKLab(to: target.immersiveBottomDeepSRGB, t: u)
        )
    }
}

// MARK: - CoverPaletteExtractor

/// Thread-safe cover artwork color extractor implementing 64×64 `CGContext` downsampling,
/// 4096-slot 3D RGB grid pre-bucketing, deterministic weighted OKLab K-Means++ (`K<=10`),
/// faithful monochrome channel, anti-olive yellow mesh calibration, OKLab 2-cluster edge modes,
/// and 0ms O(1) LRU lookup.
public final class CoverPaletteExtractor: @unchecked Sendable {
    public static let shared = CoverPaletteExtractor()

    public static let sampleDimension = 64
    public static let defaultCacheCapacity = 96
    private static let failureCooldownSeconds: TimeInterval = 60.0

    private let memoryCache: BoundedLruCache<String, CoverMeshColors>
    private let failureCache: BoundedLruCache<String, TimeInterval>
    private let inFlightLock = NSLock()
    private var inFlightTasks: [String: Task<CoverMeshColors?, Never>] = [:]

    public init(maxEntries: Int = CoverPaletteExtractor.defaultCacheCapacity) {
        self.memoryCache = BoundedLruCache<String, CoverMeshColors>(maxEntries: max(1, maxEntries))
        self.failureCache = BoundedLruCache<String, TimeInterval>(maxEntries: 128)
    }

    // MARK: - Cache Operations (0ms Synchronous Hit Path)

    /// Performs an O(1) synchronous lookup matching both the raw key and normalized 150px Kugou thumbnail key.
    public func resolveCachedSync(for key: String?) -> CoverMeshColors? {
        guard let rawKey = key?.trimmingCharacters(in: .whitespacesAndNewlines), !rawKey.isEmpty else {
            return nil
        }
        if let hit = memoryCache.value(forKey: rawKey) {
            return hit
        }
        let normalized = Self.normalizeThumbnailKey(rawKey, sizeToken: "150")
        if !normalized.isEmpty, normalized != rawKey, let hit = memoryCache.value(forKey: normalized) {
            return hit
        }
        return nil
    }

    /// Explicitly stores a computed palette under both its raw key and normalized thumbnail key.
    public func store(_ palette: CoverMeshColors, for key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        memoryCache.setValue(palette, forKey: trimmed)
        failureCache.removeValue(forKey: trimmed)
        let normalized = Self.normalizeThumbnailKey(trimmed, sizeToken: "150")
        if !normalized.isEmpty, normalized != trimmed {
            memoryCache.setValue(palette, forKey: normalized)
            failureCache.removeValue(forKey: normalized)
        }
    }

    /// Removes all cached palettes and failure cool-downs (e.g., on memory warning).
    public func clearCache() {
        memoryCache.removeAll()
        failureCache.removeAll()
    }

    /// Current number of cached cover palettes.
    public var cachedCount: Int {
        memoryCache.count
    }

    /// Replaces `{size}` placeholders or existing size path segments in Kugou artwork URLs with `sizeToken`.
    public static func normalizeThumbnailKey(_ rawURL: String, sizeToken: String = "150") -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("{size}") {
            return trimmed.replacingOccurrences(of: "{size}", with: sizeToken)
        }
        return trimmed
    }

    // MARK: - CGImage 48×48 Downsampling Extraction

    /// Extracts a 9-slot `CoverMeshColors` palette from a `CGImage` by downsampling to at most 48×48 in sRGB.
    public func extract(from cgImage: CGImage, cacheKey: String? = nil) -> CoverMeshColors? {
        if let cacheKey, let cached = resolveCachedSync(for: cacheKey) {
            return cached
        }
        let extracted = Self.extractFromCGImage(cgImage)
        if let extracted, let cacheKey {
            store(extracted, for: cacheKey)
        }
        return extracted
    }

    /// Pure 48×48 `CGContext` sRGB downsampling and feature extraction without cache side effects.
    public static func extractFromCGImage(_ cgImage: CGImage) -> CoverMeshColors? {
        let srcW = cgImage.width
        let srcH = cgImage.height
        guard srcW > 0, srcH > 0 else { return nil }

        let targetW = min(srcW, sampleDimension)
        let targetH = min(srcH, sampleDimension)
        let bytesPerPixel = 4
        let bytesPerRow = targetW * bytesPerPixel
        var rgbaBytes = [UInt8](repeating: 0, count: targetH * bytesPerRow)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let rendered: Bool = rgbaBytes.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: targetW,
                      height: targetH,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            return true
        }

        guard rendered else { return nil }
        return extractFromRGBA8Bytes(rgbaBytes, width: targetW, height: targetH)
    }

    /// Pure pixel extraction from packed `0xAARRGGBB` 32-bit pixels (1:1 parity with Android `extractCoverMeshColorsFromPixels`).
    public static func extractFromPixels(_ argbPixels: [UInt32], width: Int, height: Int) -> CoverMeshColors? {
        guard width > 0, height > 0, argbPixels.count >= width * height else { return nil }
        var rgbaBytes = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0 ..< (width * height) {
            let p = argbPixels[i]
            let base = i * 4
            rgbaBytes[base] = UInt8((p >> 16) & 0xFF)
            rgbaBytes[base + 1] = UInt8((p >> 8) & 0xFF)
            rgbaBytes[base + 2] = UInt8(p & 0xFF)
            rgbaBytes[base + 3] = UInt8((p >> 24) & 0xFF)
        }
        return extractFromRGBA8Bytes(rgbaBytes, width: width, height: height)
    }

    /// Extracts 9-slot `CoverMeshColors` via deterministic OKLab 3D K-Means++ (`K<=10`),
    /// faithful monochrome channel, anti-olive-green yellow calibration, vertical alignment,
    /// and OKLab 2-cluster immersive edge mode extraction.
    public static func extractFromRGBA8Bytes(_ rgbaBytes: [UInt8], width: Int, height: Int) -> CoverMeshColors? {
        guard width > 0, height > 0, rgbaBytes.count >= width * height * 4 else { return nil }

        // 1. 4-bit/channel (4096-slot) 3D RGB grid pre-bucketing + top/bottom edge band sampling
        let gridSize = 4096
        var cellCounts = [Int](repeating: 0, count: gridSize)
        var cellSumR = [Int64](repeating: 0, count: gridSize)
        var cellSumG = [Int64](repeating: 0, count: gridSize)
        var cellSumB = [Int64](repeating: 0, count: gridSize)
        var cellSumY = [Double](repeating: 0, count: gridSize)

        let topBandLimit = max(1, Int(Double(height) * 0.18))
        let bottomBandStart = min(max(Int(Double(height) * 0.78), 0), height - 1)
        let denomH = Double(max(height - 1, 1))
        let topBandDenom = Double(max(topBandLimit - 1, 1))
        let bottomBandSpan = Double(max(height - 1 - bottomBandStart, 1))

        var topSamples: [EdgeOklabSample] = []
        topSamples.reserveCapacity(width * topBandLimit)
        var bottomSamples: [EdgeOklabSample] = []
        bottomSamples.reserveCapacity(width * max(1, height - bottomBandStart))
        var bottomLeftSamples: [EdgeOklabSample] = []
        var bottomRightSamples: [EdgeOklabSample] = []
        let halfW = width / 2

        var validPixelCount = 0
        for y in 0 ..< height {
            let rowOffset = y * width
            let normY = Double(y) / denomH
            let inTopBand = y < topBandLimit
            let inBottomBand = y >= bottomBandStart
            let topEdgeWeight = inTopBand ? (1.6 - 1.0 * (Double(y) / topBandDenom)) : 0.0
            let bottomEdgeWeight = inBottomBand ? (0.6 + 1.0 * (Double(y - bottomBandStart) / bottomBandSpan)) : 0.0

            for x in 0 ..< width {
                let byteIdx = (rowOffset + x) * 4
                let a = rgbaBytes[byteIdx + 3]
                if a < 24 { continue }
                let r = Int(rgbaBytes[byteIdx])
                let g = Int(rgbaBytes[byteIdx + 1])
                let b = Int(rgbaBytes[byteIdx + 2])

                let slot = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
                cellCounts[slot] += 1
                cellSumR[slot] += Int64(r)
                cellSumG[slot] += Int64(g)
                cellSumB[slot] += Int64(b)
                cellSumY[slot] += normY
                validPixelCount += 1

                if inTopBand {
                    let lab = rgbBytesToOklabFast(r: r, g: g, b: b)
                    topSamples.append(EdgeOklabSample(l: lab.l, a: lab.a, b: lab.b, weight: topEdgeWeight))
                }
                if inBottomBand {
                    let lab = rgbBytesToOklabFast(r: r, g: g, b: b)
                    let sample = EdgeOklabSample(l: lab.l, a: lab.a, b: lab.b, weight: bottomEdgeWeight)
                    bottomSamples.append(sample)
                    if x < halfW {
                        bottomLeftSamples.append(sample)
                    } else {
                        bottomRightSamples.append(sample)
                    }
                }
            }
        }

        guard validPixelCount > 0 else { return .defaultStatic }
        let totalWeight = Double(validPixelCount)

        // 2. Convert populated 3D grid cells to OKLab + O(N) 64-bin chroma histogram for p90(C)
        let chromaBins = 64
        let chromaMax = 0.36
        var chromaHist = [Int](repeating: 0, count: chromaBins)
        var cells: [OklabGridCell] = []
        cells.reserveCapacity(192)

        var meanL = 0.0
        var meanA = 0.0
        var meanB = 0.0
        var hasVividSpot = false

        for slot in 0 ..< gridSize {
            let cnt = cellCounts[slot]
            guard cnt > 0 else { continue }
            let invCnt = 1.0 / Double(cnt)
            let rAvg = Int((Double(cellSumR[slot]) * invCnt).rounded())
            let gAvg = Int((Double(cellSumG[slot]) * invCnt).rounded())
            let bAvg = Int((Double(cellSumB[slot]) * invCnt).rounded())
            let lab = rgbBytesToOklabFast(r: rAvg, g: gAvg, b: bAvg)
            let c = hypot(lab.a, lab.b)
            var hDeg = atan2(lab.b, lab.a) * (180.0 / .pi)
            if hDeg < 0 { hDeg += 360.0 }
            let w = Double(cnt)
            let area = w / totalWeight
            let avgY = cellSumY[slot] * invCnt

            cells.append(OklabGridCell(
                l: lab.l,
                a: lab.a,
                b: lab.b,
                c: c,
                hDeg: hDeg,
                weight: w,
                area: area,
                avgY: avgY
            ))

            meanL += lab.l * area
            meanA += lab.a * area
            meanB += lab.b * area

            let binIdx = min(max(Int((c / chromaMax) * Double(chromaBins - 1)), 0), chromaBins - 1)
            chromaHist[binIdx] += cnt

            if c >= 0.075 && area >= 0.008 && lab.l >= 0.16 && lab.l <= 0.94 {
                hasVividSpot = true
            }
        }

        // Compute p90(C) from 64-bin chroma histogram
        let targetP90Count = Int((Double(validPixelCount) * 0.90).rounded(.up))
        var runningCount = 0
        var p90C = 0.0
        for bin in 0 ..< chromaBins {
            runningCount += chromaHist[bin]
            if runningCount >= targetP90Count {
                p90C = (Double(bin) + 0.5) / Double(chromaBins) * chromaMax
                break
            }
        }

        // 3. Resolve immersive top/bottom edges via weighted OKLab 2-cluster mode (rejects text/badges)
        let (immersiveTop, immersiveBot, immersiveBotDeep) = buildImmersiveEdges(
            topSamples: topSamples,
            bottomSamples: bottomSamples,
            bottomLeftSamples: bottomLeftSamples,
            bottomRightSamples: bottomRightSamples
        )

        // 4. Faithful Monochrome / Low-Chroma Silver & Charcoal Channel (NEVER falls back to brand blue)
        if p90C < 0.028 && !hasVividSpot {
            let tintC = min(hypot(meanA, meanB), 0.012)
            let tintH = atan2(meanB, meanA) * (180.0 / .pi)
            let cleanH = tintH < 0 ? tintH + 360.0 : tintH
            let monoMeshPrimary = OKLabColorMath.oklchToSrgbGamutMapped(
                l: min(max(meanL * 0.36 + 0.14, 0.18), 0.28),
                c: tintC * 0.70,
                hDeg: cleanH
            )
            let monoMeshSecondary = OKLabColorMath.oklchToSrgbGamutMapped(
                l: min(max(meanL * 0.30 + 0.12, 0.16), 0.25),
                c: tintC * 0.55,
                hDeg: cleanH
            )
            let monoMeshTertiary = OKLabColorMath.oklchToSrgbGamutMapped(
                l: min(max(meanL * 0.26 + 0.10, 0.14), 0.22),
                c: tintC * 0.45,
                hDeg: cleanH
            )
            let monoDominant = OKLabColorMath.oklchToSrgbGamutMapped(
                l: meanL >= 0.55 ? 0.80 : 0.74,
                c: min(tintC * 0.85, 0.010),
                hDeg: cleanH
            )
            let monoSecondary = OKLabColorMath.oklchToSrgbGamutMapped(
                l: meanL >= 0.55 ? 0.70 : 0.64,
                c: min(tintC * 0.65, 0.009),
                hDeg: cleanH
            )
            let monoTertiary = OKLabColorMath.oklchToSrgbGamutMapped(
                l: meanL >= 0.55 ? 0.60 : 0.56,
                c: min(tintC * 0.55, 0.008),
                hDeg: cleanH
            )
            return CoverMeshColors(
                meshPrimarySRGB: monoMeshPrimary,
                meshSecondarySRGB: monoMeshSecondary,
                meshTertiarySRGB: monoMeshTertiary,
                dominantAccentSRGB: monoDominant,
                secondaryAccentSRGB: monoSecondary,
                tertiaryAccentSRGB: monoTertiary,
                immersiveTopSRGB: immersiveTop ?? monoMeshPrimary,
                immersiveBottomSRGB: immersiveBot ?? monoMeshSecondary,
                immersiveBottomDeepSRGB: immersiveBotDeep ?? monoMeshTertiary
            )
        }

        // 5. Deterministic Weighted OKLab K-Means++ (K <= 10, max 10 iterations)
        let rawClusters = runDeterministicOklabKMeans(cells: cells, totalWeight: totalWeight, maxK: 10, maxIterations: 10)
        let mergedClusters = mergeSimilarClusters(rawClusters, totalWeight: totalWeight)
        guard !mergedClusters.isEmpty else { return .defaultStatic }

        // 6. Score clusters with music-cover perceptual model & skin-tone deweighting
        let hasStrongNonSkin = mergedClusters.contains { cluster in
            !isSkinToneOklab(l: cluster.l, c: cluster.c, hDeg: cluster.hDeg)
                && cluster.c >= 0.055
                && cluster.area >= 0.025
        }

        let scoredClusters = mergedClusters.map { cluster -> ScoredOklabCluster in
            let score = scoreMusicCoverCluster(
                cluster,
                p90C: p90C,
                hasStrongNonSkin: hasStrongNonSkin
            )
            return ScoredOklabCluster(cluster: cluster, score: score)
        }.sorted { lhs, rhs in
            if abs(lhs.score - rhs.score) > 1e-7 {
                return lhs.score > rhs.score
            }
            return lhs.cluster.area > rhs.cluster.area
        }

        let p0 = scoredClusters[0]
        let p1 = pickDiverseCluster(
            from: scoredClusters,
            excluding: [p0],
            minScoreRatio: 0.14,
            minArea: 0.015,
            minHueDiffDeg: 24.0,
            minDeltaE: 0.11
        )
        let p2: ScoredOklabCluster? = {
            guard let p1 else { return nil }
            return pickDiverseCluster(
                from: scoredClusters,
                excluding: [p0, p1],
                minScoreRatio: 0.09,
                minArea: 0.010,
                minHueDiffDeg: 22.0,
                minDeltaE: 0.10
            )
        }()

        // 7. Build 3 accents & 3 dark mesh colors WITHOUT fake +36°/+288° hue fabrication
        let acc0Lch = polishAccentOklch(cluster: p0.cluster, p90C: p90C, roleBoost: 1.00)
        let acc1Lch: OKLCHColor
        let acc2Lch: OKLCHColor

        if let p1 {
            acc1Lch = polishAccentOklch(cluster: p1.cluster, p90C: p90C, roleBoost: 0.96)
            if let p2 {
                acc2Lch = polishAccentOklch(cluster: p2.cluster, p90C: p90C, roleBoost: 0.92)
            } else {
                // Dual-color cover: bridge in OKLab, or use deeper tone of primary when complementary (avoid gray mud)
                let hDiffRad = (acc0Lch.hDeg - acc1Lch.hDeg) * (.pi / 180.0)
                if cos(hDiffRad) < -0.30 {
                    acc2Lch = OKLCHColor(
                        l: min(max(acc0Lch.l * 0.86, 0.46), 0.78),
                        c: acc0Lch.c * 0.88,
                        hDeg: acc0Lch.hDeg
                    )
                } else {
                    let s0 = OKLabColorMath.oklchToSrgb(acc0Lch)
                    let s1 = OKLabColorMath.oklchToSrgb(acc1Lch)
                    let bridged = OKLabColorMath.lerpOklab(from: s0, to: s1, t: 0.50)
                    acc2Lch = OKLabColorMath.srgbToOklch(bridged)
                }
            }
        } else {
            // Single-color cover: tasteful ±7° micro-shift (or warm amber -11°/-18° for yellow to prevent olive)
            let isYellow = acc0Lch.hDeg >= 86.0 && acc0Lch.hDeg <= 118.0
            let shift1 = isYellow ? -11.0 : 7.0
            let shift2 = isYellow ? -18.0 : -7.0
            acc1Lch = OKLCHColor(
                l: min(max(acc0Lch.l + 0.05, 0.52), 0.86),
                c: acc0Lch.c * 0.90,
                hDeg: acc0Lch.hDeg + shift1
            )
            acc2Lch = OKLCHColor(
                l: min(max(acc0Lch.l - 0.07, 0.44), 0.76),
                c: acc0Lch.c * 0.84,
                hDeg: acc0Lch.hDeg + shift2
            )
        }

        let dominantAccent = OKLabColorMath.oklchToSrgb(acc0Lch)
        let secondaryAccent = OKLabColorMath.oklchToSrgb(acc1Lch)
        let tertiaryAccent = OKLabColorMath.oklchToSrgb(acc2Lch)

        // 8. Vertical composition alignment + anti-olive-green yellow calibration for dark mesh backgrounds
        let primaryIsLowerThanSecondary = (p1 != nil) && (p1!.cluster.avgY < p0.cluster.avgY - 0.10)
        let upperMeshSeed = primaryIsLowerThanSecondary ? acc1Lch : acc0Lch
        let lowerMeshSeed = primaryIsLowerThanSecondary ? acc0Lch : acc1Lch

        let meshPrimary = deriveDarkMeshColor(from: upperMeshSeed, targetL: 0.29, chromaScale: 0.62)
        let meshSecondary = deriveDarkMeshColor(from: lowerMeshSeed, targetL: 0.25, chromaScale: 0.56)
        let meshTertiary = deriveDarkMeshColor(from: acc2Lch, targetL: 0.22, chromaScale: 0.52)

        return CoverMeshColors(
            meshPrimarySRGB: meshPrimary,
            meshSecondarySRGB: meshSecondary,
            meshTertiarySRGB: meshTertiary,
            dominantAccentSRGB: dominantAccent,
            secondaryAccentSRGB: secondaryAccent,
            tertiaryAccentSRGB: tertiaryAccent,
            immersiveTopSRGB: immersiveTop ?? meshPrimary,
            immersiveBottomSRGB: immersiveBot ?? meshSecondary,
            immersiveBottomDeepSRGB: immersiveBotDeep ?? meshTertiary
        )
    }

    // MARK: - OKLab K-Means++ & Immersive Edge Helpers

    private struct OklabGridCell {
        let l: Double
        let a: Double
        let b: Double
        let c: Double
        let hDeg: Double
        let weight: Double
        let area: Double
        let avgY: Double
    }

    private struct OklabCluster {
        let l: Double
        let a: Double
        let b: Double
        let c: Double
        let hDeg: Double
        let weight: Double
        let area: Double
        let avgY: Double
    }

    private struct ScoredOklabCluster {
        let cluster: OklabCluster
        let score: Double
    }

    private struct EdgeOklabSample {
        let l: Double
        let a: Double
        let b: Double
        let weight: Double
    }

    private static let srgbByteToLinearLUT: [Double] = (0 ..< 256).map { i in
        OKLabColorMath.srgbChannelToLinear(Double(i) / 255.0)
    }

    @inline(__always)
    private static func rgbBytesToOklabFast(r: Int, g: Int, b: Int) -> (l: Double, a: Double, b: Double) {
        let lr = srgbByteToLinearLUT[min(max(r, 0), 255)]
        let lg = srgbByteToLinearLUT[min(max(g, 0), 255)]
        let lb = srgbByteToLinearLUT[min(max(b, 0), 255)]

        let lCone = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb
        let mCone = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb
        let sCone = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb

        let lp = cbrt(lCone)
        let mp = cbrt(mCone)
        let sp = cbrt(sCone)

        let labL = 0.2104542553 * lp + 0.7936177850 * mp - 0.0040720468 * sp
        let labA = 1.9779984951 * lp - 2.4285922050 * mp + 0.4505937099 * sp
        let labB = 0.0259040371 * lp + 0.7827717662 * mp - 0.8086757660 * sp
        return (labL, labA, labB)
    }

    @inline(__always)
    private static func circularHueDistanceDeg(_ h1: Double, _ h2: Double) -> Double {
        let d = abs(h1 - h2).truncatingRemainder(dividingBy: 360.0)
        return d > 180.0 ? 360.0 - d : d
    }

    @inline(__always)
    private static func isSkinToneOklab(l: Double, c: Double, hDeg: Double) -> Bool {
        hDeg >= 36.0 && hDeg <= 68.0 && c >= 0.032 && c <= 0.115 && l >= 0.46 && l <= 0.84
    }

    private static func runDeterministicOklabKMeans(
        cells: [OklabGridCell],
        totalWeight: Double,
        maxK: Int,
        maxIterations: Int
    ) -> [OklabCluster] {
        guard !cells.isEmpty else { return [] }
        let k = min(maxK, cells.count)

        var centL = [Double](repeating: 0, count: k)
        var centA = [Double](repeating: 0, count: k)
        var centB = [Double](repeating: 0, count: k)

        // Deterministic chroma-weighted K-Means++ seeding
        var chosenIndices = Set<Int>()
        var firstIdx = 0
        var bestSeedWeight = -1.0
        for i in 0 ..< cells.count {
            let cell = cells[i]
            let sw = cell.weight * (1.0 + 1.65 * (cell.c / (cell.c + 0.075)))
            if sw > bestSeedWeight {
                bestSeedWeight = sw
                firstIdx = i
            }
        }
        chosenIndices.insert(firstIdx)
        centL[0] = cells[firstIdx].l
        centA[0] = cells[firstIdx].a
        centB[0] = cells[firstIdx].b

        var minDistSq = [Double](repeating: Double.greatestFiniteMagnitude, count: cells.count)
        for cIdx in 1 ..< k {
            let prevL = centL[cIdx - 1]
            let prevA = centA[cIdx - 1]
            let prevB = centB[cIdx - 1]
            var nextIdx = -1
            var bestScore = -1.0
            for i in 0 ..< cells.count {
                let cell = cells[i]
                let dl = cell.l - prevL
                let da = cell.a - prevA
                let db = cell.b - prevB
                let d2 = dl * dl + da * da + db * db
                if d2 < minDistSq[i] {
                    minDistSq[i] = d2
                }
                if chosenIndices.contains(i) { continue }
                let seedScore = minDistSq[i] * cell.weight * (1.0 + 1.65 * (cell.c / (cell.c + 0.075)))
                if seedScore > bestScore {
                    bestScore = seedScore
                    nextIdx = i
                }
            }
            guard nextIdx >= 0 else { break }
            chosenIndices.insert(nextIdx)
            centL[cIdx] = cells[nextIdx].l
            centA[cIdx] = cells[nextIdx].a
            centB[cIdx] = cells[nextIdx].b
        }

        let activeK = chosenIndices.count
        var assignments = [Int](repeating: 0, count: cells.count)
        var sumL = [Double](repeating: 0, count: activeK)
        var sumA = [Double](repeating: 0, count: activeK)
        var sumB = [Double](repeating: 0, count: activeK)
        var sumFitW = [Double](repeating: 0, count: activeK)
        var sumRawW = [Double](repeating: 0, count: activeK)
        var sumY = [Double](repeating: 0, count: activeK)

        for _ in 0 ..< maxIterations {
            var changed = false
            for cIdx in 0 ..< activeK {
                sumL[cIdx] = 0; sumA[cIdx] = 0; sumB[cIdx] = 0
                sumFitW[cIdx] = 0; sumRawW[cIdx] = 0; sumY[cIdx] = 0
            }

            for i in 0 ..< cells.count {
                let cell = cells[i]
                var bestCluster = 0
                var bestDist = Double.greatestFiniteMagnitude
                for cIdx in 0 ..< activeK {
                    let dl = cell.l - centL[cIdx]
                    let da = cell.a - centA[cIdx]
                    let db = cell.b - centB[cIdx]
                    let d2 = dl * dl + da * da + db * db
                    if d2 < bestDist {
                        bestDist = d2
                        bestCluster = cIdx
                    }
                }
                if assignments[i] != bestCluster {
                    assignments[i] = bestCluster
                    changed = true
                }
                let fitW = cell.weight * (1.0 + 1.45 * (cell.c / (cell.c + 0.08)))
                sumL[bestCluster] += cell.l * fitW
                sumA[bestCluster] += cell.a * fitW
                sumB[bestCluster] += cell.b * fitW
                sumFitW[bestCluster] += fitW
                sumRawW[bestCluster] += cell.weight
                sumY[bestCluster] += cell.avgY * cell.weight
            }

            var maxShiftSq = 0.0
            for cIdx in 0 ..< activeK {
                guard sumFitW[cIdx] > 1e-6 else { continue }
                let nl = sumL[cIdx] / sumFitW[cIdx]
                let na = sumA[cIdx] / sumFitW[cIdx]
                let nb = sumB[cIdx] / sumFitW[cIdx]
                let dl = nl - centL[cIdx]
                let da = na - centA[cIdx]
                let db = nb - centB[cIdx]
                maxShiftSq = max(maxShiftSq, dl * dl + da * da + db * db)
                centL[cIdx] = nl
                centA[cIdx] = na
                centB[cIdx] = nb
            }
            if !changed || maxShiftSq < 1e-6 {
                break
            }
        }

        var result: [OklabCluster] = []
        result.reserveCapacity(activeK)
        for cIdx in 0 ..< activeK {
            let rw = sumRawW[cIdx]
            guard rw > 0 else { continue }
            let l = centL[cIdx]
            let a = centA[cIdx]
            let b = centB[cIdx]
            let c = hypot(a, b)
            var hDeg = atan2(b, a) * (180.0 / .pi)
            if hDeg < 0 { hDeg += 360.0 }
            result.append(OklabCluster(
                l: l,
                a: a,
                b: b,
                c: c,
                hDeg: hDeg,
                weight: rw,
                area: rw / max(totalWeight, 1.0),
                avgY: sumY[cIdx] / rw
            ))
        }
        return result
    }

    private static func mergeSimilarClusters(_ clusters: [OklabCluster], totalWeight: Double) -> [OklabCluster] {
        let working = clusters.sorted { $0.weight > $1.weight }
        var merged: [OklabCluster] = []
        var consumed = [Bool](repeating: false, count: working.count)

        for i in 0 ..< working.count {
            if consumed[i] { continue }
            var acc = working[i]
            consumed[i] = true
            for j in (i + 1) ..< working.count {
                if consumed[j] { continue }
                let other = working[j]
                let dE = sqrt(
                    (acc.l - other.l) * (acc.l - other.l) +
                    (acc.a - other.a) * (acc.a - other.a) +
                    (acc.b - other.b) * (acc.b - other.b)
                )
                let bothChromatic = acc.c >= 0.025 && other.c >= 0.025
                let hueClose = !bothChromatic || circularHueDistanceDeg(acc.hDeg, other.hDeg) < 26.0
                if dE < 0.045 && hueClose {
                    let wSum = acc.weight + other.weight
                    let nl = (acc.l * acc.weight + other.l * other.weight) / wSum
                    let na = (acc.a * acc.weight + other.a * other.weight) / wSum
                    let nb = (acc.b * acc.weight + other.b * other.weight) / wSum
                    let nc = hypot(na, nb)
                    var nh = atan2(nb, na) * (180.0 / .pi)
                    if nh < 0 { nh += 360.0 }
                    let nAvgY = (acc.avgY * acc.weight + other.avgY * other.weight) / wSum
                    acc = OklabCluster(
                        l: nl, a: na, b: nb, c: nc, hDeg: nh,
                        weight: wSum, area: wSum / max(totalWeight, 1.0), avgY: nAvgY
                    )
                    consumed[j] = true
                }
            }
            merged.append(acc)
        }
        return merged
    }

    private static func scoreMusicCoverCluster(
        _ cluster: OklabCluster,
        p90C: Double,
        hasStrongNonSkin: Bool
    ) -> Double {
        let areaTerm = pow(max(cluster.area, 1e-4), 0.46)
        let relC = p90C > 1e-4 ? min(cluster.c / p90C, 1.5) : 0.0
        let chromaTerm = 0.12 + 1.55 * (cluster.c / (cluster.c + 0.070)) + 0.45 * relC

        let lightTerm: Double
        if cluster.l < 0.16 {
            lightTerm = 0.30 + 0.70 * OKLabColorMath.smoothstep(0.05, 0.16, cluster.l)
        } else if cluster.l > 0.90 {
            lightTerm = 0.35 + 0.65 * (1.0 - OKLabColorMath.smoothstep(0.90, 0.99, cluster.l))
        } else {
            lightTerm = 1.0
        }

        let skinMult = (hasStrongNonSkin && isSkinToneOklab(l: cluster.l, c: cluster.c, hDeg: cluster.hDeg)) ? 0.56 : 1.0
        return areaTerm * chromaTerm * lightTerm * skinMult
    }

    private static func pickDiverseCluster(
        from candidates: [ScoredOklabCluster],
        excluding chosen: [ScoredOklabCluster],
        minScoreRatio: Double,
        minArea: Double,
        minHueDiffDeg: Double,
        minDeltaE: Double
    ) -> ScoredOklabCluster? {
        guard let anchor = chosen.first else { return nil }
        let threshold = anchor.score * minScoreRatio
        for item in candidates {
            guard item.score >= threshold, item.cluster.area >= minArea else { continue }
            var distinct = true
            for existing in chosen {
                let dE = sqrt(
                    (item.cluster.l - existing.cluster.l) * (item.cluster.l - existing.cluster.l) +
                    (item.cluster.a - existing.cluster.a) * (item.cluster.a - existing.cluster.a) +
                    (item.cluster.b - existing.cluster.b) * (item.cluster.b - existing.cluster.b)
                )
                let hDiff = circularHueDistanceDeg(item.cluster.hDeg, existing.cluster.hDeg)
                if dE < minDeltaE && hDiff < minHueDiffDeg {
                    distinct = false
                    break
                }
            }
            if distinct {
                return item
            }
        }
        return nil
    }

    /// Relative-chroma-preserving accent polish in OKLCH space.
    private static func polishAccentOklch(cluster: OklabCluster, p90C: Double, roleBoost: Double) -> OKLCHColor {
        let targetL = min(max(cluster.l * 0.55 + 0.34, 0.56), 0.80)
        // Preserve gentle/pastel character when cover chroma is modest; allow rich accents when vibrant
        let relStrength = OKLabColorMath.smoothstep(0.025, 0.145, max(cluster.c, p90C * 0.85))
        let targetC = min(
            max(cluster.c * (1.02 + 0.18 * relStrength), 0.032 + 0.095 * relStrength),
            0.22
        ) * roleBoost
        return OKLCHColor(l: targetL, c: targetC, hDeg: cluster.hDeg)
    }

    /// Derives rich dark velvet mesh color with anti-olive-green yellow calibration (`H in 86..118° -> up to -13° warm amber`).
    private static func deriveDarkMeshColor(from seed: OKLCHColor, targetL: Double, chromaScale: Double) -> SRGBColor {
        var h = seed.hDeg
        if h >= 86.0 && h <= 118.0 {
            let centerDist = abs(h - 102.0) / 16.0
            let shiftWeight = max(0.0, 1.0 - centerDist * centerDist)
            h -= 13.0 * shiftWeight
        }
        let c = min(max(seed.c * chromaScale, 0.014), 0.088)
        let l = min(max(targetL, 0.19), 0.34)
        return OKLabColorMath.oklchToSrgbGamutMapped(l: l, c: c, hDeg: h)
    }

    // MARK: - OKLab 2-Cluster Immersive Edge Mode (Rejects Text & Badges)

    private static func buildImmersiveEdges(
        topSamples: [EdgeOklabSample],
        bottomSamples: [EdgeOklabSample],
        bottomLeftSamples: [EdgeOklabSample],
        bottomRightSamples: [EdgeOklabSample]
    ) -> (top: SRGBColor?, bottom: SRGBColor?, bottomDeep: SRGBColor?) {
        let topMode = resolveDominantEdgeModeOklab(samples: topSamples)
        let botMode = resolveDominantEdgeModeOklab(samples: bottomSamples)

        let topColor = topMode.map { softenImmersiveEdgeOklab($0, maxChroma: 0.145, avoidMidContrastDeadZone: false) }
        let botColor = botMode.map { softenImmersiveEdgeOklab($0, maxChroma: 0.130, avoidMidContrastDeadZone: true) }

        let botDeep: SRGBColor?
        if let botColor, let botMode {
            let leftMode = resolveDominantEdgeModeOklab(samples: bottomLeftSamples)
            let rightMode = resolveDominantEdgeModeOklab(samples: bottomRightSamples)
            let altMode: OKLabColor = {
                switch (leftMode, rightMode) {
                case let (l?, r?):
                    return l.chroma >= r.chroma ? l : r
                case let (l?, nil):
                    return l
                case let (nil, r?):
                    return r
                case (nil, nil):
                    return botMode
                }
            }()
            let blended = OKLabColor(
                l: botMode.l * 0.50 + altMode.l * 0.50,
                a: botMode.a * 0.50 + altMode.a * 0.50,
                b: botMode.b * 0.50 + altMode.b * 0.50
            )
            let softBase = softenImmersiveEdgeOklab(blended, maxChroma: 0.125, avoidMidContrastDeadZone: true)
            let lch = OKLabColorMath.srgbToOklch(softBase)
            let isLight = OKLabColorMath.relativeLuminance(of: botColor) >= 0.36
            let adjustedL = isLight
                ? min(max(lch.l + 0.035, 0.72), 0.96)
                : min(max(lch.l - 0.055, 0.14), 0.44)
            botDeep = OKLabColorMath.oklchToSrgbGamutMapped(
                l: adjustedL,
                c: lch.c * 0.92,
                hDeg: lch.hDeg
            )
        } else {
            botDeep = botColor
        }
        return (topColor, botColor, botDeep)
    }

    /// 5-iteration weighted 2-cluster OKLab mode resolver for top/bottom edge bands so album title text
    /// or bright sticker badges never pollute the dominant background bleed color.
    private static func resolveDominantEdgeModeOklab(samples: [EdgeOklabSample]) -> OKLabColor? {
        guard !samples.isEmpty else { return nil }
        var sumL = 0.0, sumA = 0.0, sumB = 0.0, sumW = 0.0
        for s in samples {
            sumL += s.l * s.weight
            sumA += s.a * s.weight
            sumB += s.b * s.weight
            sumW += s.weight
        }
        guard sumW > 1e-6 else { return nil }
        let mL = sumL / sumW
        let mA = sumA / sumW
        let mB = sumB / sumW

        // Find farthest sample from mean to seed cluster 2
        var farIdx = 0
        var farDistSq = -1.0
        for i in 0 ..< samples.count {
            let s = samples[i]
            let d2 = (s.l - mL) * (s.l - mL) + (s.a - mA) * (s.a - mA) + (s.b - mB) * (s.b - mB)
            if d2 > farDistSq {
                farDistSq = d2
                farIdx = i
            }
        }
        if farDistSq < 0.0025 {
            return OKLabColor(l: mL, a: mA, b: mB)
        }

        var c0L = mL, c0A = mA, c0B = mB
        var c1L = samples[farIdx].l, c1A = samples[farIdx].a, c1B = samples[farIdx].b
        var w0 = 0.0, w1 = 0.0

        for _ in 0 ..< 5 {
            var s0L = 0.0, s0A = 0.0, s0B = 0.0; w0 = 0.0
            var s1L = 0.0, s1A = 0.0, s1B = 0.0; w1 = 0.0
            for s in samples {
                let d0 = (s.l - c0L) * (s.l - c0L) + (s.a - c0A) * (s.a - c0A) + (s.b - c0B) * (s.b - c0B)
                let d1 = (s.l - c1L) * (s.l - c1L) + (s.a - c1A) * (s.a - c1A) + (s.b - c1B) * (s.b - c1B)
                if d0 <= d1 {
                    s0L += s.l * s.weight; s0A += s.a * s.weight; s0B += s.b * s.weight; w0 += s.weight
                } else {
                    s1L += s.l * s.weight; s1A += s.a * s.weight; s1B += s.b * s.weight; w1 += s.weight
                }
            }
            if w0 > 1e-6 { c0L = s0L / w0; c0A = s0A / w0; c0B = s0B / w0 }
            if w1 > 1e-6 { c1L = s1L / w1; c1A = s1A / w1; c1B = s1B / w1 }
        }

        if w0 >= w1 {
            return OKLabColor(l: c0L, a: c0A, b: c0B)
        } else {
            return OKLabColor(l: c1L, a: c1A, b: c1B)
        }
    }

    /// Softens immersive edge colors in OKLCH while pushing out of the WCAG mid-contrast dead-zone (`Y in 0.13..0.36`).
    private static func softenImmersiveEdgeOklab(
        _ lab: OKLabColor,
        maxChroma: Double,
        avoidMidContrastDeadZone: Bool
    ) -> SRGBColor {
        let c = min(lab.chroma * 0.94, maxChroma)
        let hDeg = lab.hueDegrees
        var l = min(max(lab.l, 0.14), 0.96)
        if avoidMidContrastDeadZone {
            let trial = OKLabColorMath.oklchToSrgbGamutMapped(l: l, c: c, hDeg: hDeg)
            let lum = OKLabColorMath.relativeLuminance(of: trial)
            if lum >= 0.13 && lum <= 0.24 {
                l = max(l - 0.11, 0.16)
            } else if lum > 0.24 && lum <= 0.36 {
                l = min(l + 0.11, 0.95)
            }
        }
        return OKLabColorMath.oklchToSrgbGamutMapped(l: l, c: c, hDeg: hDeg)
    }

    // MARK: - Async Network / File URL Extraction with Request Coalescing

    /// Asynchronously fetches (or reads locally) and extracts a 64×64 downsampled palette with in-flight coalescing.
    public func extractAsync(from urlString: String, session: URLSession = .shared) async -> CoverMeshColors? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let cached = resolveCachedSync(for: trimmed) {
            return cached
        }
        let normalizedKey = Self.normalizeThumbnailKey(trimmed, sizeToken: "150")
        let effectiveKey = normalizedKey.isEmpty ? trimmed : normalizedKey

        let now = Date().timeIntervalSince1970
        if let failedAt = failureCache.value(forKey: effectiveKey) {
            if now - failedAt >= 0 && now - failedAt <= Self.failureCooldownSeconds {
                return nil
            }
            failureCache.removeValue(forKey: effectiveKey)
        }

        guard let url = URL(string: effectiveKey) else {
            failureCache.setValue(now, forKey: effectiveKey)
            return nil
        }

        let task: Task<CoverMeshColors?, Never> = inFlightLock.withLock {
            if let existing = inFlightTasks[effectiveKey] {
                return existing
            }
            let created = Task<CoverMeshColors?, Never>(priority: .utility) { [weak self] in
                defer {
                    self?.inFlightLock.withLock {
                        _ = self?.inFlightTasks.removeValue(forKey: effectiveKey)
                    }
                }
                guard let self else { return nil }
                do {
                    let data: Data
                    if url.isFileURL {
                        data = try Data(contentsOf: url, options: .mappedIfSafe)
                    } else {
                        guard SecurityGuards.isSafeExternalMediaUrl(url.absoluteString) else {
                            self.failureCache.setValue(Date().timeIntervalSince1970, forKey: effectiveKey)
                            return nil
                        }
                        var request = URLRequest(url: url)
                        request.cachePolicy = .returnCacheDataElseLoad
                        request.timeoutInterval = 10
                        let (fetched, response) = try await session.data(for: request)
                        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
                            self.failureCache.setValue(Date().timeIntervalSince1970, forKey: effectiveKey)
                            return nil
                        }
                        data = fetched
                    }

                    guard SecurityGuards.isSafeImagePayload(data, maxBytes: 16 * 1024 * 1024),
                          let cgImage = Self.decodeDownsampledThumbnail(from: data, maxPixelSize: Self.sampleDimension),
                          let extracted = Self.extractFromCGImage(cgImage) else {
                        self.failureCache.setValue(Date().timeIntervalSince1970, forKey: effectiveKey)
                        return nil
                    }
                    self.store(extracted, for: trimmed)
                    return extracted
                } catch {
                    if !Task.isCancelled {
                        self.failureCache.setValue(Date().timeIntervalSince1970, forKey: effectiveKey)
                    }
                    return nil
                }
            }
            inFlightTasks[effectiveKey] = created
            return created
        }

        return await task.value
    }

    /// Low-memory ImageIO thumbnail decoder targeting 64px directly without allocating full artwork bitmaps.
    private static func decodeDownsampledThumbnail(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
