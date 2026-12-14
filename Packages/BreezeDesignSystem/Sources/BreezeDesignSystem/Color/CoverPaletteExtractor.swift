import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import BreezeCore

// MARK: - CoverMeshColors

/// 9-slot palette extracted from an album artwork via 48×48 downsampling,
/// diagonal 3-region RGB averaging, 24-bin HSV hue histogram, and immersive edge sampling.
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

/// Thread-safe cover artwork color extractor implementing 48×48 `CGContext` downsampling,
/// diagonal 3-region RGB averaging, 24-bin HSV hue histogram extraction, and 0ms O(1) LRU lookup.
public final class CoverPaletteExtractor: @unchecked Sendable {
    public static let shared = CoverPaletteExtractor()

    public static let sampleDimension = 48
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

    /// Extracts diagonal 3-region mesh colors, 24-bin HSV hue histogram accents, and immersive edge colors.
    public static func extractFromRGBA8Bytes(_ rgbaBytes: [UInt8], width: Int, height: Int) -> CoverMeshColors? {
        guard width > 0, height > 0, rgbaBytes.count >= width * height * 4 else { return nil }

        var r1: Int64 = 0, g1: Int64 = 0, b1: Int64 = 0, count1: Int64 = 0
        var r2: Int64 = 0, g2: Int64 = 0, b2: Int64 = 0, count2: Int64 = 0
        var r3: Int64 = 0, g3: Int64 = 0, b3: Int64 = 0, count3: Int64 = 0

        let topBandLimit = max(1, Int(Double(height) * 0.22))
        let bottomBandStart = min(max(Int(Double(height) * 0.72), 0), height - 1)
        var topR: Int64 = 0, topG: Int64 = 0, topB: Int64 = 0, topCnt: Int64 = 0
        var botR: Int64 = 0, botG: Int64 = 0, botB: Int64 = 0, botCnt: Int64 = 0
        var botLR: Int64 = 0, botLG: Int64 = 0, botLB: Int64 = 0, botLCnt: Int64 = 0
        var botRR: Int64 = 0, botRG: Int64 = 0, botRB: Int64 = 0, botRCnt: Int64 = 0

        var hueWeights = [Double](repeating: 0, count: 24)
        var hueSatSum = [Double](repeating: 0, count: 24)
        var hueValSum = [Double](repeating: 0, count: 24)

        let diagThird1 = (width + height) / 3
        let diagThird2 = ((width + height) * 2) / 3
        let halfW = max(Double(width) * 0.5, 1.0)
        let halfWInt = width / 2

        for y in 0 ..< height {
            let rowOffset = y * width
            for x in 0 ..< width {
                let byteIdx = (rowOffset + x) * 4
                let r = Int64(rgbaBytes[byteIdx])
                let g = Int64(rgbaBytes[byteIdx + 1])
                let b = Int64(rgbaBytes[byteIdx + 2])

                let diag = x + y
                if diag < diagThird1 {
                    r1 += r; g1 += g; b1 += b; count1 += 1
                } else if diag < diagThird2 {
                    r2 += r; g2 += g; b2 += b; count2 += 1
                } else {
                    r3 += r; g3 += g; b3 += b; count3 += 1
                }

                if y < topBandLimit {
                    topR += r; topG += g; topB += b; topCnt += 1
                }
                if y >= bottomBandStart {
                    botR += r; botG += g; botB += b; botCnt += 1
                    if x < halfWInt {
                        botLR += r; botLG += g; botLB += b; botLCnt += 1
                    } else {
                        botRR += r; botRG += g; botRB += b; botRCnt += 1
                    }
                }

                let (hue, sat, val) = rgbBytesToHSV(r: Int(r), g: Int(g), b: Int(b))
                if sat >= 0.16 && val >= 0.18 && val <= 0.97 {
                    let bin = min(max(Int(hue / 15.0), 0), 23)
                    let centerBias = 1.0 - 0.28 * (abs(Double(x) - halfW) / halfW)
                    let weight = (sat * sat + 0.12) * (val * 0.85 + 0.15) * centerBias
                    hueWeights[bin] += weight
                    hueSatSum[bin] += sat * weight
                    hueValSum[bin] += val * weight
                }
            }
        }

        // Diagonal 3-region normalized dark mesh colors
        let c1: SRGBColor = count1 > 0
            ? normalizeForDarkMesh(rAvg: Int(r1 / count1), gAvg: Int(g1 / count1), bAvg: Int(b1 / count1), hueShift: 0)
            : SRGBColor(rgbHex: 0x1A2C38)
        let c2: SRGBColor = count2 > 0
            ? normalizeForDarkMesh(rAvg: Int(r2 / count2), gAvg: Int(g2 / count2), bAvg: Int(b2 / count2), hueShift: 24)
            : SRGBColor(rgbHex: 0x1B1932)
        let c3: SRGBColor = count3 > 0
            ? normalizeForDarkMesh(rAvg: Int(r3 / count3), gAvg: Int(g3 / count3), bAvg: Int(b3 / count3), hueShift: -28)
            : SRGBColor(rgbHex: 0x162238)

        // 24-bin HSV hue histogram for 3-color vivid aurora accents
        var bestBin = -1
        var bestWeight = 0.0
        for i in 0 ..< 24 {
            if hueWeights[i] > bestWeight {
                bestWeight = hueWeights[i]
                bestBin = i
            }
        }

        let dominantAccent: SRGBColor
        let secondaryAccent: SRGBColor
        let tertiaryAccent: SRGBColor

        if bestBin != -1 {
            let domHue = (Double(bestBin) * 15.0 + 7.5).truncatingRemainder(dividingBy: 360.0)
            let domSat = min(max(hueSatSum[bestBin] / hueWeights[bestBin], 0.58), 0.88)
            let domVal = min(max(hueValSum[bestBin] / hueWeights[bestBin], 0.82), 0.96)
            dominantAccent = SRGBColor(hue: domHue, saturation: domSat, value: domVal)

            var secondBin = -1
            var secondWeight = 0.0
            for i in 0 ..< 24 {
                let dist = min(abs(i - bestBin), 24 - abs(i - bestBin))
                if dist >= 2 && hueWeights[i] > secondWeight {
                    secondWeight = hueWeights[i]
                    secondBin = i
                }
            }
            let secHue: Double = (secondBin != -1 && secondWeight > bestWeight * 0.16)
                ? (Double(secondBin) * 15.0 + 7.5).truncatingRemainder(dividingBy: 360.0)
                : (domHue + 36.0).truncatingRemainder(dividingBy: 360.0)
            let secSat: Double = (secondBin != -1 && hueWeights[secondBin] > 0)
                ? min(max(hueSatSum[secondBin] / hueWeights[secondBin], 0.55), 0.90)
                : min(max(domSat * 0.95, 0.55), 0.90)
            secondaryAccent = SRGBColor(hue: secHue, saturation: secSat, value: 0.95)

            var thirdBin = -1
            var thirdWeight = 0.0
            for i in 0 ..< 24 {
                let dist1 = min(abs(i - bestBin), 24 - abs(i - bestBin))
                let dist2 = secondBin != -1 ? min(abs(i - secondBin), 24 - abs(i - secondBin)) : 12
                if dist1 >= 2 && dist2 >= 2 && hueWeights[i] > thirdWeight {
                    thirdWeight = hueWeights[i]
                    thirdBin = i
                }
            }
            let terHue: Double = (thirdBin != -1 && thirdWeight > bestWeight * 0.10)
                ? (Double(thirdBin) * 15.0 + 7.5).truncatingRemainder(dividingBy: 360.0)
                : (domHue + 288.0).truncatingRemainder(dividingBy: 360.0)
            let terSat: Double = (thirdBin != -1 && hueWeights[thirdBin] > 0)
                ? min(max(hueSatSum[thirdBin] / hueWeights[thirdBin], 0.54), 0.88)
                : min(max(domSat * 0.92, 0.54), 0.88)
            tertiaryAccent = SRGBColor(hue: terHue, saturation: terSat, value: 0.94)
        } else {
            dominantAccent = BreezeColorPalette.darkAbyss.brandPrimarySRGB
            secondaryAccent = BreezeColorPalette.darkAbyss.cyanAccentSRGB
            tertiaryAccent = BreezeColorPalette.darkAbyss.violetAccentSRGB
        }

        // Immersive full-bleed cover edge melting colors
        let immersiveTop: SRGBColor = topCnt > 0
            ? softenImmersiveEdge(
                rAvg: Int(topR / topCnt),
                gAvg: Int(topG / topCnt),
                bAvg: Int(topB / topCnt),
                maxSat: 0.70,
                nudgeMidContrast: false
            )
            : c1

        let immersiveBot: SRGBColor = botCnt > 0
            ? softenImmersiveEdge(
                rAvg: Int(botR / botCnt),
                gAvg: Int(botG / botCnt),
                bAvg: Int(botB / botCnt),
                maxSat: 0.58,
                nudgeMidContrast: true
            )
            : c2

        let immersiveBotDeep: SRGBColor
        if botLCnt > 0 && botRCnt > 0 && botCnt > 0 {
            let leftHsv = rgbBytesToHSV(r: Int(botLR / botLCnt), g: Int(botLG / botLCnt), b: Int(botLB / botLCnt))
            let rightHsv = rgbBytesToHSV(r: Int(botRR / botRCnt), g: Int(botRG / botRCnt), b: Int(botRB / botRCnt))
            let pickLeft = leftHsv.saturation >= rightHsv.saturation
            let altR = pickLeft ? Double(botLR / botLCnt) : Double(botRR / botRCnt)
            let altG = pickLeft ? Double(botLG / botLCnt) : Double(botRG / botRCnt)
            let altB = pickLeft ? Double(botLB / botLCnt) : Double(botRB / botRCnt)
            let blendR = Int(Double(botR / botCnt) * 0.45 + altR * 0.55)
            let blendG = Int(Double(botG / botCnt) * 0.45 + altG * 0.55)
            let blendB = Int(Double(botB / botCnt) * 0.45 + altB * 0.55)
            let baseDeep = softenImmersiveEdge(rAvg: blendR, gAvg: blendG, bAvg: blendB, maxSat: 0.56, nudgeMidContrast: true)
            let deepHsv = baseDeep.toHSV()
            let shiftedH = ((deepHsv.hue + (pickLeft ? -10.0 : 10.0) + 360.0).truncatingRemainder(dividingBy: 360.0))
            let isLightBot = (0.2126 * immersiveBot.red + 0.7152 * immersiveBot.green + 0.0722 * immersiveBot.blue) >= 0.52
            let adjustedV = isLightBot
                ? min(max(deepHsv.value + 0.05, 0.68), 0.96)
                : min(max(deepHsv.value - 0.06, 0.08), 0.56)
            immersiveBotDeep = SRGBColor(
                hue: shiftedH,
                saturation: min(max(deepHsv.saturation * 0.92, 0.0), 0.55),
                value: adjustedV
            )
        } else {
            immersiveBotDeep = immersiveBot
        }

        return CoverMeshColors(
            meshPrimarySRGB: c1,
            meshSecondarySRGB: c2,
            meshTertiarySRGB: c3,
            dominantAccentSRGB: dominantAccent,
            secondaryAccentSRGB: secondaryAccent,
            tertiaryAccentSRGB: tertiaryAccent,
            immersiveTopSRGB: immersiveTop,
            immersiveBottomSRGB: immersiveBot,
            immersiveBottomDeepSRGB: immersiveBotDeep
        )
    }

    // MARK: - Async Network / File URL Extraction with Request Coalescing

    /// Asynchronously fetches (or reads locally) and extracts a 48×48 downsampled palette with in-flight coalescing.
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

    /// Low-memory ImageIO thumbnail decoder targeting 48px directly without allocating full artwork bitmaps.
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

    // MARK: - Pure Math Helpers

    private static func rgbBytesToHSV(r: Int, g: Int, b: Int) -> (hue: Double, saturation: Double, value: Double) {
        let rf = Double(r) / 255.0
        let gf = Double(g) / 255.0
        let bf = Double(b) / 255.0
        let maxC = max(rf, max(gf, bf))
        let minC = min(rf, min(gf, bf))
        let delta = maxC - minC
        var hRaw = 0.0
        if delta > 1e-5 {
            if maxC == rf {
                hRaw = 60.0 * (((gf - bf) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == gf {
                hRaw = 60.0 * (((bf - rf) / delta) + 2.0)
            } else {
                hRaw = 60.0 * (((rf - gf) / delta) + 4.0)
            }
        }
        let h = hRaw < 0.0 ? hRaw + 360.0 : hRaw
        let s = maxC <= 1e-5 ? 0.0 : delta / maxC
        return (h, s, maxC)
    }

    private static func normalizeForDarkMesh(rAvg: Int, gAvg: Int, bAvg: Int, hueShift: Double) -> SRGBColor {
        let hsv = rgbBytesToHSV(r: rAvg, g: gAvg, b: bAvg)
        let h = ((hsv.hue + hueShift + 360.0).truncatingRemainder(dividingBy: 360.0))
        let s = min(max(hsv.saturation, 0.38), 0.74)
        let v = min(max(hsv.value, 0.15), 0.28)
        return SRGBColor(hue: h, saturation: s, value: v)
    }

    private static func softenImmersiveEdge(
        rAvg: Int,
        gAvg: Int,
        bAvg: Int,
        maxSat: Double,
        nudgeMidContrast: Bool
    ) -> SRGBColor {
        let hsv = rgbBytesToHSV(r: rAvg, g: gAvg, b: bAvg)
        let h = hsv.hue
        let s = min(max(hsv.saturation * 0.94, 0.0), maxSat)
        var v = min(max(hsv.value, 0.10), 0.95)
        if nudgeMidContrast {
            let candidate = SRGBColor(hue: h, saturation: s, value: v)
            let lum = OKLabColorMath.relativeLuminance(of: candidate)
            if lum >= 0.21 && lum <= 0.28 {
                v = max(v - 0.14, 0.12)
            } else if lum > 0.28 && lum <= 0.35 {
                v = min(v + 0.12, 0.95)
            }
        }
        return SRGBColor(hue: h, saturation: s, value: v)
    }
}
