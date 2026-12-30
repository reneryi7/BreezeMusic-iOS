import Foundation
import CryptoKit
import BreezeCore

// MARK: - Parsed Official Effect Payloads

/// Decoded stereo impulse response (`.irs` / `.wav`) ready for C++17 513-bin UPOLS FFT convolution.
public struct ParsedImpulseResponse: Equatable, Sendable {
    public let sampleRateHz: Int
    public let leftTaps: [Float]
    public let rightTaps: [Float]
    public let autoGainScale: Float

    public var frameCount: Int {
        min(leftTaps.count, rightTaps.count)
    }

    public init(
        sampleRateHz: Int,
        leftTaps: [Float],
        rightTaps: [Float],
        autoGainScale: Float = 1.0
    ) {
        self.sampleRateHz = sampleRateHz
        self.leftTaps = leftTaps
        self.rightTaps = rightTaps
        self.autoGainScale = autoGainScale
    }
}

/// Decoded 814-byte `ViPER4WindowsX` `.vpf` acoustic profile (widely used by official headphone calibrations).
public struct ParsedVpfProfile: Equatable, Sendable {
    public let bassEnabled: Bool
    public let bassCutoffHz: Int
    public let bassBoostStrength: Int
    public let vocalClarityStrength: Int
    public let virtualizerStrength: Int
    public let soundstageDepthStrength: Int
    public let tenBandLevelsMb: [Int]
    public let reverbMode: ReverbMode
    public let reverbWetMix: Int
    public let preampGainDb: Float

    public init(
        bassEnabled: Bool,
        bassCutoffHz: Int,
        bassBoostStrength: Int,
        vocalClarityStrength: Int,
        virtualizerStrength: Int,
        soundstageDepthStrength: Int,
        tenBandLevelsMb: [Int],
        reverbMode: ReverbMode,
        reverbWetMix: Int,
        preampGainDb: Float
    ) {
        self.bassEnabled = bassEnabled
        self.bassCutoffHz = bassCutoffHz
        self.bassBoostStrength = bassBoostStrength
        self.vocalClarityStrength = vocalClarityStrength
        self.virtualizerStrength = virtualizerStrength
        self.soundstageDepthStrength = soundstageDepthStrength
        self.tenBandLevelsMb = tenBandLevelsMb
        self.reverbMode = reverbMode
        self.reverbWetMix = reverbWetMix
        self.preampGainDb = preampGainDb
    }
}

/// Validated official sound effect asset (either `.irs`/`.wav` impulse response or `.vpf` acoustic profile).
public struct LoadedOfficialEffectAsset: Equatable, Sendable {
    public let effectId: String
    public let impulseResponse: ParsedImpulseResponse?
    public let vpfProfile: ParsedVpfProfile?

    public var hasPlayablePayload: Bool {
        impulseResponse != nil || vpfProfile != nil
    }

    public init(
        effectId: String,
        impulseResponse: ParsedImpulseResponse? = nil,
        vpfProfile: ParsedVpfProfile? = nil
    ) {
        self.effectId = effectId
        self.impulseResponse = impulseResponse
        self.vpfProfile = vpfProfile
    }
}

// MARK: - Manual Redirect Blocker

private final class OfficialAssetNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Strictly block automatic redirects so every hop is domain-validated manually
        completionHandler(nil)
    }
}

// MARK: - OfficialEffectAssetStore

/// Secure downloader, binary parser, and bounded ≤20 MB LRU disk cache for Kugou official
/// `.irs`/`.wav` impulse responses and 814-byte `ViPER4WindowsX` `.vpf` profiles.
/// Aligned 1:1 with Android `OfficialEffectAssetStore.kt`:
/// - Strict per-hop `*.kugou.com` allowlist & SSRF private-IP rejection (max 5 hops);
/// - 2 MB hard single-asset size ceiling enforced while streaming;
/// - Validate-before-write atomic disk caching (prevents captive-portal HTML poisoning & auto-heals corrupt cache);
/// - Bounded 20 MB LRU eviction trimming down to 80% watermark.
public actor OfficialEffectAssetStore {
    public static let maxSingleAssetBytes: Int = 2 * 1024 * 1024
    public static let maxCacheTotalBytes: Int64 = 20 * 1024 * 1024
    public static let maxIrFramesRaw: Int = 192_000
    public static let maxRedirectHops: Int = 5
    private static let vpfMagicBytes: [UInt8] = Array("ViPER4WindowsX".utf8)

    private let cacheDirectory: URL
    private let urlSession: URLSession
    private let isNetworkAllowed: @Sendable () async -> Bool
    private let allowLoopbackForTest: Bool

    public init(
        cacheDirectory: URL? = nil,
        urlSession: URLSession? = nil,
        isNetworkAllowed: @escaping @Sendable () async -> Bool = { true },
        allowLoopbackForTest: Bool = false
    ) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = base.appendingPathComponent("BreezeMusic/OfficialSoundEffects", isDirectory: true)
        }
        if let urlSession {
            self.urlSession = urlSession
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 30
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.urlSession = URLSession(
                configuration: config,
                delegate: OfficialAssetNoRedirectDelegate(),
                delegateQueue: nil
            )
        }
        self.isNetworkAllowed = isNetworkAllowed
        self.allowLoopbackForTest = allowLoopbackForTest
    }

    // MARK: - Strict Domain & SSRF Validation

    public static func isAllowedOfficialAssetUrl(
        _ rawUrl: String,
        allowLoopbackForTest: Bool = false
    ) -> Bool {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        if allowLoopbackForTest {
            let lower = host.lowercased()
            if lower == "127.0.0.1" || lower == "localhost" {
                return true
            }
        }
        guard !SecurityGuards.isDisallowedNonPublicHost(host) else {
            return false
        }
        return SecurityGuards.matchesDomainOrSubdomain(host: host, rootDomain: "kugou.com")
    }

    // MARK: - High-Level Loader

    public func loadOfficialAsset(
        effectId: String,
        irsUrls: [String],
        vpfUrls: [String]
    ) async -> LoadedOfficialEffectAsset? {
        let cleanId = effectId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return nil }

        var parsedIr: ParsedImpulseResponse?
        for url in irsUrls {
            if Task.isCancelled { return nil }
            guard Self.isAllowedOfficialAssetUrl(url, allowLoopbackForTest: allowLoopbackForTest) else { continue }
            if let candidate = await loadAndValidateAsset(url: url, parser: { data in
                guard let ir = Self.parseRiffWaveImpulseResponse(data), ir.frameCount > 0 else { return nil }
                return ir
            }) {
                parsedIr = candidate
                break
            }
        }

        var parsedVpf: ParsedVpfProfile?
        if parsedIr == nil {
            for url in vpfUrls {
                if Task.isCancelled { return nil }
                guard Self.isAllowedOfficialAssetUrl(url, allowLoopbackForTest: allowLoopbackForTest) else { continue }
                if let candidate = await loadAndValidateAsset(url: url, parser: { data in
                    Self.parseViperVpfProfile(data)
                }) {
                    parsedVpf = candidate
                    break
                }
            }
        }

        let loaded = LoadedOfficialEffectAsset(
            effectId: cleanId,
            impulseResponse: parsedIr,
            vpfProfile: parsedVpf
        )
        return loaded.hasPlayablePayload ? loaded : nil
    }

    public func clearCache() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files {
            try? fm.removeItem(at: file)
        }
    }

    public func cacheSizeBytes() -> Int64 {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return 0
        }
        return files.reduce(Int64(0)) { acc, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return acc + Int64(max(0, size))
        }
    }

    // MARK: - Validate-Before-Write Bounded Disk Cache

    public func loadAndValidateAsset<T: Sendable>(
        url: String,
        parser: @Sendable (Data) -> T?
    ) async -> T? {
        let cacheFile = cacheFileURL(for: url)
        if let cachedData = readCachedData(at: cacheFile) {
            if let parsed = parser(cachedData) {
                return parsed
            }
            // Corrupt or truncated cache entry: purge immediately to self-heal
            try? FileManager.default.removeItem(at: cacheFile)
        }

        guard let downloaded = await downloadBoundedBytes(rawUrl: url) else {
            return nil
        }
        guard let parsed = parser(downloaded) else {
            return nil
        }
        writeValidatedData(downloaded, to: cacheFile)
        return parsed
    }

    private func cacheFileURL(for url: String) -> URL {
        let digest = SHA256.hash(data: Data(url.utf8))
        let hexPrefix = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        let lower = url.lowercased()
        let ext: String
        if lower.hasSuffix(".vpf") {
            ext = ".vpf"
        } else if lower.hasSuffix(".wav") {
            ext = ".wav"
        } else {
            ext = ".irs"
        }
        return cacheDirectory.appendingPathComponent(hexPrefix + ext)
    }

    private func readCachedData(at fileURL: URL) -> Data? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path),
              let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.intValue,
              fileSize >= 32,
              fileSize <= Self.maxSingleAssetBytes,
              let data = try? Data(contentsOf: fileURL),
              data.count >= 32 else {
            return nil
        }
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL.path)
        return data
    }

    private func writeValidatedData(_ data: Data, to fileURL: URL) {
        let fm = FileManager.default
        do {
            if !fm.fileExists(atPath: cacheDirectory.path) {
                try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            }
            try data.write(to: fileURL, options: [.atomic])
            trimCacheIfNeeded()
        } catch {
            // Best-effort disk caching; decoded asset remains usable in memory
        }
    }

    private func trimCacheIfNeeded() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        ) else {
            return
        }
        var entries: [(url: URL, size: Int64, mtime: Date)] = []
        var totalBytes: Int64 = 0
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true else {
                continue
            }
            let sz = Int64(max(0, values.fileSize ?? 0))
            let mtime = values.contentModificationDate ?? .distantPast
            entries.append((url, sz, mtime))
            totalBytes += sz
        }
        guard totalBytes > Self.maxCacheTotalBytes else { return }
        let watermark = (Self.maxCacheTotalBytes * 80) / 100
        for entry in entries.sorted(by: { $0.mtime < $1.mtime }) {
            if totalBytes <= watermark { break }
            if (try? fm.removeItem(at: entry.url)) != nil {
                totalBytes -= entry.size
            }
        }
    }

    // MARK: - Hop-by-Hop Validated Bounded Downloader

    private func downloadBoundedBytes(rawUrl: String) async -> Data? {
        guard await isNetworkAllowed() else { return nil }
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isAllowedOfficialAssetUrl(trimmed, allowLoopbackForTest: allowLoopbackForTest) else {
            return nil
        }

        // Prefer HTTPS upgrade first for ATS compliance on iOS, falling back to original HTTP if TLS fails
        var candidates: [String] = []
        if trimmed.lowercased().hasPrefix("http://") && !allowLoopbackForTest {
            let upgraded = "https://" + trimmed.dropFirst("http://".count)
            candidates.append(upgraded)
        }
        candidates.append(trimmed)

        for startUrl in candidates {
            if Task.isCancelled { return nil }
            if let bytes = await executeHopValidatedDownload(startUrl: startUrl) {
                return bytes
            }
        }
        return nil
    }

    private func executeHopValidatedDownload(startUrl: String) async -> Data? {
        var currentUrlString = startUrl
        var hop = 0
        while hop <= Self.maxRedirectHops {
            if Task.isCancelled { return nil }
            guard Self.isAllowedOfficialAssetUrl(currentUrlString, allowLoopbackForTest: allowLoopbackForTest),
                  let currentURL = URL(string: currentUrlString) else {
                return nil
            }
            var request = URLRequest(url: currentURL)
            request.httpMethod = "GET"
            request.cachePolicy = .reloadIgnoringLocalCacheData

            do {
                let (data, response) = try await urlSession.data(for: request)
                guard let httpResp = response as? HTTPURLResponse else { return nil }
                let code = httpResp.statusCode
                if code == 301 || code == 302 || code == 303 || code == 307 || code == 308 {
                    guard let location = httpResp.value(forHTTPHeaderField: "Location")?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                          !location.isEmpty,
                          let resolvedURL = URL(string: location, relativeTo: currentURL)?.absoluteURL else {
                        return nil
                    }
                    let resolvedStr = resolvedURL.absoluteString
                    guard Self.isAllowedOfficialAssetUrl(resolvedStr, allowLoopbackForTest: allowLoopbackForTest) else {
                        return nil
                    }
                    currentUrlString = resolvedStr
                    hop += 1
                    continue
                }
                guard (200 ... 299).contains(code) else { return nil }
                if httpResp.expectedContentLength > Int64(Self.maxSingleAssetBytes) {
                    return nil
                }
                guard data.count >= 32, data.count <= Self.maxSingleAssetBytes else {
                    return nil
                }
                return data
            } catch {
                return nil
            }
        }
        return nil
    }

    // MARK: - RIFF WAVE (.irs / .wav) Binary Parser

    /// Parses standard RIFF WAVE impulse responses (16/24/32-bit PCM & 32-bit IEEE Float,
    /// including `WAVE_FORMAT_EXTENSIBLE 0xFFFE`, 1–2 channels, 8kHz–384kHz, capped at 192,000 frames).
    public static func parseRiffWaveImpulseResponse(_ data: Data) -> ParsedImpulseResponse? {
        let count = data.count
        guard count >= 44, count <= maxSingleAssetBytes else { return nil }

        return data.withUnsafeBytes { rawBuf -> ParsedImpulseResponse? in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return nil }
            // Verify "RIFF" + "WAVE"
            guard base[0] == 0x52, base[1] == 0x49, base[2] == 0x46, base[3] == 0x46,
                  base[8] == 0x57, base[9] == 0x41, base[10] == 0x56, base[11] == 0x45 else {
                return nil
            }

            func readUInt16LE(_ off: Int) -> UInt16 {
                UInt16(base[off]) | (UInt16(base[off + 1]) << 8)
            }
            func readInt16LE(_ off: Int) -> Int16 {
                Int16(bitPattern: readUInt16LE(off))
            }
            func readUInt32LE(_ off: Int) -> UInt32 {
                UInt32(base[off])
                    | (UInt32(base[off + 1]) << 8)
                    | (UInt32(base[off + 2]) << 16)
                    | (UInt32(base[off + 3]) << 24)
            }
            func readInt32LE(_ off: Int) -> Int32 {
                Int32(bitPattern: readUInt32LE(off))
            }
            func readFloat32LE(_ off: Int) -> Float {
                Float(bitPattern: readUInt32LE(off))
            }

            var offset = 12
            var audioFormat = -1
            var channels = 0
            var sampleRate = 0
            var bitsPerSample = 0
            var dataOffset = -1
            var dataSize = 0

            while offset + 8 <= count {
                let c0 = base[offset]
                let c1 = base[offset + 1]
                let c2 = base[offset + 2]
                let c3 = base[offset + 3]
                let rawChunkSize = readInt32LE(offset + 4)
                guard rawChunkSize >= 0 else { return nil }
                let chunkSize = Int(rawChunkSize)
                let payloadStart = offset + 8
                let available = count - payloadStart
                guard available >= 0 else { break }
                let safeSize = min(chunkSize, available)

                // "fmt "
                if c0 == 0x66 && c1 == 0x6D && c2 == 0x74 && c3 == 0x20 && safeSize >= 16 {
                    audioFormat = Int(readUInt16LE(payloadStart))
                    channels = Int(readUInt16LE(payloadStart + 2))
                    sampleRate = Int(readInt32LE(payloadStart + 4))
                    bitsPerSample = Int(readUInt16LE(payloadStart + 14))
                    if audioFormat == 0xFFFE && safeSize >= 40 {
                        audioFormat = Int(readUInt16LE(payloadStart + 24))
                    }
                } else if c0 == 0x64 && c1 == 0x61 && c2 == 0x74 && c3 == 0x61 {
                    // "data"
                    dataOffset = payloadStart
                    dataSize = safeSize
                    if audioFormat >= 0 { break }
                }

                let paddedSize = chunkSize + (chunkSize & 1)
                let nextOffset = payloadStart + paddedSize
                if nextOffset <= offset { break }
                offset = nextOffset
            }

            guard dataOffset >= 0, dataSize > 0,
                  (1 ... 2).contains(channels),
                  (8_000 ... 384_000).contains(sampleRate) else {
                return nil
            }

            let bytesPerSample: Int
            switch (audioFormat, bitsPerSample) {
            case (3, 32): bytesPerSample = 4
            case (1, 16): bytesPerSample = 2
            case (1, 24): bytesPerSample = 3
            case (1, 32): bytesPerSample = 4
            default: return nil
            }

            let frameBytes = bytesPerSample * channels
            let totalFrames = min(dataSize / frameBytes, maxIrFramesRaw)
            guard totalFrames > 0 else { return nil }

            var left = [Float](repeating: 0, count: totalFrames)
            var right = [Float](repeating: 0, count: totalFrames)

            func readSample(at p: Int) -> Float {
                let raw: Float
                if audioFormat == 3 {
                    raw = readFloat32LE(p)
                } else if bitsPerSample == 16 {
                    raw = Float(readInt16LE(p)) / 32768.0
                } else if bitsPerSample == 24 {
                    let b0 = Int32(base[p])
                    let b1 = Int32(base[p + 1])
                    let b2 = Int32(Int8(bitPattern: base[p + 2]))
                    let v = (b2 << 16) | (b1 << 8) | b0
                    raw = Float(v) / 8388608.0
                } else {
                    raw = Float(readInt32LE(p)) / 2147483648.0
                }
                return raw.isFinite ? min(max(raw, -4.0), 4.0) : 0.0
            }

            var pos = dataOffset
            var energyL = 0.0
            var energyR = 0.0
            for i in 0 ..< totalFrames {
                let sL = readSample(at: pos)
                let sR = channels == 2 ? readSample(at: pos + bytesPerSample) : sL
                left[i] = sL
                right[i] = sR
                energyL += Double(sL) * Double(sL)
                energyR += Double(sR) * Double(sR)
                pos += frameBytes
            }

            let meanEnergy = 0.5 * (energyL + energyR)
            let autoGain: Float
            if meanEnergy > 1e-12 && meanEnergy.isFinite {
                let rms = sqrt(meanEnergy)
                autoGain = Float(min(max(0.85 / rms, 0.25), 4.0))
            } else {
                autoGain = 1.0
            }

            return ParsedImpulseResponse(
                sampleRateHz: sampleRate,
                leftTaps: left,
                rightTaps: right,
                autoGainScale: autoGain
            )
        }
    }

    // MARK: - 814-Byte ViPER4WindowsX (.vpf) Binary Parser

    /// Parses Kugou official 814-byte `ViPER4WindowsX` `.vpf` profiles and smoothly maps
    /// their 18-band EQ curve to BreezeMusic's 10-band 64-bit Parametric EQ (in millibels).
    public static func parseViperVpfProfile(_ data: Data) -> ParsedVpfProfile? {
        guard data.count >= 814, data.count <= maxSingleAssetBytes else { return nil }

        return data.withUnsafeBytes { rawBuf -> ParsedVpfProfile? in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return nil }
            for i in 0 ..< vpfMagicBytes.count {
                if base[i] != vpfMagicBytes[i] {
                    return nil
                }
            }

            func readUInt32LE(_ off: Int) -> UInt32 {
                UInt32(base[off])
                    | (UInt32(base[off + 1]) << 8)
                    | (UInt32(base[off + 2]) << 16)
                    | (UInt32(base[off + 3]) << 24)
            }
            func readInt32LE(_ off: Int) -> Int32 {
                Int32(bitPattern: readUInt32LE(off))
            }
            func safeFloat(_ off: Int, fallback: Float = 0) -> Float {
                let v = Float(bitPattern: readUInt32LE(off))
                return v.isFinite ? v : fallback
            }

            let bassEnabled = readInt32LE(550) != 0
            let rawBassFreq = Int(readInt32LE(558))
            let bassFreqHz = (35 ... 140).contains(rawBassFreq) ? min(max(rawBassFreq, 40), 120) : 60
            let bassGainRaw = min(max(safeFloat(562, fallback: 0), 0), 6)
            let bassBoost = bassEnabled ? min(max(Int((bassGainRaw * 230.0).rounded()), 0), 820) : 0

            let clarityEnabled = readInt32LE(566) != 0
            let clarityGainRaw = min(max(safeFloat(574, fallback: 0), 0), 4)
            let vocalClarity = clarityEnabled ? min(max(Int((clarityGainRaw * 320.0).rounded()), 0), 760) : 0

            let surroundEnabled = readInt32LE(578) != 0 || readInt32LE(582) != 0
            let surroundWidthRaw = min(max(safeFloat(586, fallback: 0), 0), 8)
            let surroundDepthRaw = min(max(safeFloat(590, fallback: 0), 0), 8)
            let virt = (surroundEnabled && surroundWidthRaw > 1.05)
                ? min(max(Int(((surroundWidthRaw - 1.0) * 140.0).rounded()), 0), 760)
                : 0
            let depth = (surroundEnabled && surroundDepthRaw > 1.05)
                ? min(max(Int(((surroundDepthRaw - 1.0) * 125.0).rounded()), 0), 720)
                : 0

            let eqEnabled = readInt32LE(638) != 0
            var eq18Db = [Float](repeating: 0, count: 18)
            if eqEnabled {
                for i in 0 ..< 18 {
                    let mult = safeFloat(642 + i * 4, fallback: 0)
                    if mult >= 0.12 && mult <= 4.5 {
                        let db = Float(20.0 * log10(Double(mult)))
                        eq18Db[i] = min(max(db, -10.0), 10.0)
                    }
                }
            }

            let tenBandMb: [Int]
            if eqEnabled {
                let mappedDb: [Float] = [
                    eq18Db[0] * 0.85,
                    eq18Db[0] * 0.6 + eq18Db[1] * 0.4,
                    eq18Db[2] * 0.65 + eq18Db[3] * 0.35,
                    eq18Db[4] * 0.6 + eq18Db[5] * 0.4,
                    eq18Db[6] * 0.6 + eq18Db[7] * 0.4,
                    eq18Db[8] * 0.6 + eq18Db[9] * 0.4,
                    eq18Db[10] * 0.6 + eq18Db[11] * 0.4,
                    eq18Db[12] * 0.6 + eq18Db[13] * 0.4,
                    eq18Db[14] * 0.6 + eq18Db[15] * 0.4,
                    eq18Db[16] * 0.65 + eq18Db[17] * 0.35
                ]
                tenBandMb = mappedDb.map { min(max(Int(($0 * 100.0).rounded()), -1000), 1000) }
            } else {
                tenBandMb = Array(repeating: 0, count: 10)
            }

            let reverbEnabled = readInt32LE(718) != 0
            let reverbRoom = min(max(safeFloat(754, fallback: 0), 0), 1)
            let reverbWetRaw = min(max(safeFloat(766, fallback: 0), 0), 1)
            let reverbMode: ReverbMode
            if !reverbEnabled || reverbWetRaw < 0.08 {
                reverbMode = .none
            } else if reverbRoom < 0.45 {
                reverbMode = .smallRoom
            } else if reverbRoom < 0.72 {
                reverbMode = .mediumRoom
            } else {
                reverbMode = .mediumHall
            }
            let reverbWetMix = reverbMode == .none
                ? 0
                : min(max(Int((reverbWetRaw * 320.0).rounded()), 80), 360)

            let outputMult = safeFloat(810, fallback: 1.0)
            let preampDb: Float
            if outputMult >= 0.35 && outputMult <= 2.2 {
                preampDb = min(max(Float(20.0 * log10(Double(outputMult))), -4.0), 3.0)
            } else {
                preampDb = 0
            }

            return ParsedVpfProfile(
                bassEnabled: bassEnabled,
                bassCutoffHz: bassFreqHz,
                bassBoostStrength: bassBoost,
                vocalClarityStrength: vocalClarity,
                virtualizerStrength: virt,
                soundstageDepthStrength: depth,
                tenBandLevelsMb: tenBandMb,
                reverbMode: reverbMode,
                reverbWetMix: reverbWetMix,
                preampGainDb: preampDb
            )
        }
    }
}
