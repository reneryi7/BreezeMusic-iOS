import Foundation
import BreezeCore

// MARK: - Stream Technical Spec & Header Probe Models

public struct SongStreamSpec: Codable, Hashable, Sendable {
    public var hash: String
    public var sizeBytes: Int64
    public var bitrateKbps: Int
    public var extName: String
    public var sampleRateHz: Int
    public var bitDepth: Int

    public init(
        hash: String = "",
        sizeBytes: Int64 = 0,
        bitrateKbps: Int = 0,
        extName: String = "",
        sampleRateHz: Int = 0,
        bitDepth: Int = 0
    ) {
        self.hash = hash
        self.sizeBytes = sizeBytes
        self.bitrateKbps = bitrateKbps
        self.extName = extName
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
    }
}

public struct SongTechMeta: Codable, Hashable, Sendable {
    public var albumName: String
    public var publishDate: String
    public var company: String
    public var durationMs: Int64
    public var specs: [AudioQuality: SongStreamSpec]

    public init(
        albumName: String = "",
        publishDate: String = "",
        company: String = "",
        durationMs: Int64 = 0,
        specs: [AudioQuality: SongStreamSpec] = [:]
    ) {
        self.albumName = albumName
        self.publishDate = publishDate
        self.company = company
        self.durationMs = durationMs
        self.specs = specs
    }
}

public struct AudioStreamHeaderInfo: Equatable, Hashable, Sendable {
    public let sampleRateHz: Int
    public let bitDepth: Int
    public let channels: Int
    public let totalSamples: Int64
    public let containerFormat: String

    public init(
        sampleRateHz: Int,
        bitDepth: Int,
        channels: Int = 2,
        totalSamples: Int64 = 0,
        containerFormat: String = "FLAC"
    ) {
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
        self.channels = channels
        self.totalSamples = totalSamples
        self.containerFormat = containerFormat
    }

    public var sampleRateKhzText: String {
        String(format: "%.1f kHz", Double(sampleRateHz) / 1000.0)
    }

    public var formattedSpecText: String {
        "\(sampleRateKhzText) / \(bitDepth) bit"
    }
}

// MARK: - KugouPlaybackResolver

/// Pure-Swift Kugou Concept Edition playback source resolver aligned with `MusicRepoPlaybackResolver.kt`:
/// - Multi-tier quality waterfall (`viper_atmos` / `high` Hi-Res / `flac` SQ / `320` HQ / `128` Standard) + KTV accompaniment;
/// - Single-flight deduplication (`inFlightResolutions`) preventing redundant concurrent gateway hits;
/// - 15-minute fresh URL memory cache (invalidated on account switch);
/// - Fake Hi-Res / mislabeled tier sanitization via bitrate + file size + container inspection (`deduceQuality`);
/// - RFC 9639 lightweight `Range: bytes=0-511` (strictly requiring HTTP 206) hardware sample-rate & bit-depth probe;
/// - Free-part preview fallback & detection.
public actor KugouPlaybackResolver {
    public static let freshUrlTtlSec: TimeInterval = 15 * 60 // 15 minutes

    private struct CachedPlaybackEntry {
        let source: ResolvedPlaybackSource
        let cachedAt: Date
        let userId: String
    }

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private var urlCache: [String: CachedPlaybackEntry] = [:]
    private var inFlightResolutions: [String: Task<ResolvedPlaybackSource, Error>] = [:]
    private var techMetaCache: [String: SongTechMeta] = [:]
    private let maxTechMetaEntries = 1024

    public init(transport: KugouTransport, sessionManager: KugouSessionManager) {
        self.transport = transport
        self.sessionManager = sessionManager
    }

    // MARK: - Cache Management & Tech Meta Accessors

    public func clearUrlCache() {
        urlCache.removeAll()
    }

    public func peekCachedPlayback(
        song: Song,
        preferredQuality: AudioQuality,
        useAccompaniment: Bool = false
    ) async -> ResolvedPlaybackSource? {
        let uid = await sessionManager.context()?.session.userId ?? "guest"
        let key = playbackCacheKey(song: song, quality: preferredQuality, useAccompaniment: useAccompaniment, userId: uid)
        guard let entry = urlCache[key],
              entry.userId == uid,
              Date().timeIntervalSince(entry.cachedAt) < Self.freshUrlTtlSec else {
            return nil
        }
        return entry.source
    }

    public func recordSongTechMeta(keys: [String], meta: SongTechMeta) {
        if techMetaCache.count > maxTechMetaEntries {
            techMetaCache.removeAll(keepingCapacity: true)
        }
        for rawKey in keys {
            let k = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !k.isEmpty else { continue }
            if var existing = techMetaCache[k] {
                if !meta.albumName.isEmpty { existing.albumName = meta.albumName }
                if !meta.publishDate.isEmpty { existing.publishDate = meta.publishDate }
                if !meta.company.isEmpty { existing.company = meta.company }
                if meta.durationMs > 0 { existing.durationMs = meta.durationMs }
                for (q, spec) in meta.specs {
                    existing.specs[q] = spec
                }
                techMetaCache[k] = existing
            } else {
                techMetaCache[k] = meta
            }
        }
    }

    public func cachedTechMeta(for song: Song) -> SongTechMeta? {
        let candidates = [song.id, song.hash, song.hash128, song.hash320, song.hashFlac, song.hashHiRes]
        for raw in candidates {
            let k = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !k.isEmpty, let meta = techMetaCache[k] {
                return meta
            }
        }
        return nil
    }

    // MARK: - Main Playback Resolution (Single-Flight + 15-Min Cache)

    public func resolvePlayback(
        song: Song,
        preferredQuality: AudioQuality? = nil,
        useAccompaniment: Bool = false,
        bypassCache: Bool = false
    ) async throws -> ResolvedPlaybackSource {
        try Task.checkCancellation()

        if song.isLocalSong && !song.localUri.isEmpty {
            return ResolvedPlaybackSource(
                url: song.localUri,
                actualQuality: song.actualPlayQuality ?? song.highestQuality,
                bitrateKbps: song.bitrateKbps,
                fileSizeByte: song.fileSizeByte,
                isLocalFile: true,
                cacheKey: "local_\(song.id)"
            )
        }

        let targetQuality = preferredQuality ?? song.highestQuality
        let ctx = await sessionManager.context()
        let uid = ctx?.session.userId ?? "guest"
        let cacheKey = playbackCacheKey(song: song, quality: targetQuality, useAccompaniment: useAccompaniment, userId: uid)

        if !bypassCache,
           let cached = urlCache[cacheKey],
           cached.userId == uid,
           Date().timeIntervalSince(cached.cachedAt) < Self.freshUrlTtlSec {
            return cached.source
        }

        if let existingTask = inFlightResolutions[cacheKey] {
            return try await existingTask.value
        }

        let task = Task<ResolvedPlaybackSource, Error> {
            try await self.performResolution(
                song: song,
                preferredQuality: targetQuality,
                useAccompaniment: useAccompaniment,
                context: ctx
            )
        }
        inFlightResolutions[cacheKey] = task

        do {
            let resolved = try await task.value
            inFlightResolutions.removeValue(forKey: cacheKey)
            if !resolved.url.isEmpty {
                urlCache[cacheKey] = CachedPlaybackEntry(source: resolved, cachedAt: Date(), userId: uid)
            }
            return resolved
        } catch {
            inFlightResolutions.removeValue(forKey: cacheKey)
            throw error
        }
    }

    // MARK: - KTV Accompaniment Hash Matching

    public func matchAccompanyHash(for song: Song) async -> String {
        if KugouSongParser.isValidHash(song.accompanyHash) {
            return song.accompanyHash.lowercased()
        }
        let cleanHash = KugouSongParser.cleanHash(song.hash).lowercased()
        guard !cleanHash.isEmpty else { return "" }
        let session = await sessionManager.context()?.session
        if let resp = try? await transport.callAdvanced(
            path: "/v2/get_res_privilege/lite",
            session: session,
            body: .object([
                "appid": .int(Int64(KugouSigner.appID)),
                "area_code": .string("1"),
                "behavior": .string("play"),
                "clientver": .string(String(KugouSigner.clientVersion)),
                "need_hash_offset": .int(1),
                "relate": .int(1),
                "resource": .array([
                    .object([
                        "hash": .string(cleanHash),
                        "type": .string("audio"),
                        "album_id": .int(Int64(song.albumId) ?? 0),
                        "album_audio_id": .int(song.albumAudioId)
                    ])
                ])
            ]),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "media.store.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ) {
            if let first = resp.data.arr("data")?.first ?? resp.body.arr("data")?.first {
                let candidates = [
                    first.text("accompany_hash"),
                    first.obj("info")?.text("accompany_hash"),
                    first.obj("trans_param")?.text("accompany_hash")
                ]
                for c in candidates {
                    if let c, KugouSongParser.isValidHash(c) {
                        return c.lowercased()
                    }
                }
            }
        }
        return ""
    }

    // MARK: - RFC 9639 Lightweight Stream Header Probe (HTTP 206 Partial Content Only)

    /// Performs a lightweight 512-byte HTTP Range probe (`Range: bytes=0-511`) strictly requiring `HTTP 206`
    /// to extract true hardware sample rate & bit depth (FLAC STREAMINFO / OGG Vorbis / MP3 frame header).
    public func probeAudioStreamHeader(url: String) async -> AudioStreamHeaderInfo? {
        guard !url.isEmpty, SecurityGuards.isSafeExternalMediaUrl(url) else { return nil }
        do {
            try Task.checkCancellation()
            let resp = try await transport.requestRawData(
                url: url,
                headers: [
                    "Range": "bytes=0-511",
                    "User-Agent": KugouTransport.defaultUserAgent
                ],
                maxBytes: 4096,
                allowRedirects: true,
                maxRedirects: 4,
                validateHop: { hopURL in
                    SecurityGuards.isSafeExternalMediaUrl(hopURL.absoluteString)
                }
            )
            // Strictly require HTTP 206 Partial Content; ignore full-stream 200 responses
            guard resp.httpCode == 206, resp.data.count >= 12 else { return nil }
            return Self.parseStreamHeader(resp.data)
        } catch {
            return nil
        }
    }

    /// Pure byte-level audio container stream header parser ported directly from `AudioMetadataEmbedder.parseStreamHeader`:
    /// - FLAC (RFC 9639 Section 8.2): `"fLaC"` + mandatory STREAMINFO block (20-bit sampleRate, 3-bit channels, 5-bit bps, 36-bit totalSamples);
    /// - OGG Vorbis: `"OggS"` + `\x01vorbis` identification header;
    /// - MP3: skips ID3v2 synchsafe tag and parses first valid MPEG Audio Frame sync header.
    public static func parseStreamHeader(_ data: Data) -> AudioStreamHeaderInfo? {
        let bytes = Array(data)
        guard bytes.count >= 12 else { return nil }

        // 1. FLAC ("fLaC" + STREAMINFO >= 42 bytes)
        if bytes.count >= 42,
           bytes[0] == 0x66, bytes[1] == 0x4C, bytes[2] == 0x61, bytes[3] == 0x43 {
            let blockType = bytes[4] & 0x7F
            if blockType == 0 {
                let b18 = Int(bytes[18])
                let b19 = Int(bytes[19])
                let b20 = Int(bytes[20])
                let b21 = Int(bytes[21])
                let sampleRateHz = (b18 << 12) | (b19 << 4) | ((b20 & 0xF0) >> 4)
                let channels = ((b20 & 0x0E) >> 1) + 1
                let bitDepth = (((b20 & 0x01) << 4) | ((b21 & 0xF0) >> 4)) + 1
                let totalSamples: Int64 =
                    (Int64(bytes[21] & 0x0F) << 32)
                    | (Int64(bytes[22]) << 24)
                    | (Int64(bytes[23]) << 16)
                    | (Int64(bytes[24]) << 8)
                    | Int64(bytes[25])
                if (8_000 ... 384_000).contains(sampleRateHz) && (8 ... 32).contains(bitDepth) {
                    return AudioStreamHeaderInfo(
                        sampleRateHz: sampleRateHz,
                        bitDepth: bitDepth,
                        channels: min(max(channels, 1), 8),
                        totalSamples: totalSamples,
                        containerFormat: "FLAC"
                    )
                }
            }
        }

        // 2. OGG Vorbis ("OggS" + "\x01vorbis")
        if bytes[0] == 0x4F, bytes[1] == 0x67, bytes[2] == 0x67, bytes[3] == 0x53, bytes.count >= 36 {
            let vorbisSig: [UInt8] = [0x01, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73]
            for i in 20 ... (bytes.count - 16) {
                if bytes[i] == vorbisSig[0],
                   bytes[i + 1] == vorbisSig[1],
                   bytes[i + 2] == vorbisSig[2],
                   bytes[i + 3] == vorbisSig[3],
                   bytes[i + 4] == vorbisSig[4],
                   bytes[i + 5] == vorbisSig[5],
                   bytes[i + 6] == vorbisSig[6] {
                    let ch = min(max(Int(bytes[i + 11]), 1), 8)
                    let sr = Int(bytes[i + 12])
                        | (Int(bytes[i + 13]) << 8)
                        | (Int(bytes[i + 14]) << 16)
                        | (Int(bytes[i + 15]) << 24)
                    if (8_000 ... 192_000).contains(sr) {
                        return AudioStreamHeaderInfo(
                            sampleRateHz: sr,
                            bitDepth: 16,
                            channels: ch,
                            containerFormat: "OGG"
                        )
                    }
                }
            }
        }

        // 3. MP3 (skip optional ID3v2 header, locate MPEG sync 0xFF 0xE0)
        var startIdx = 0
        if bytes.count >= 10,
           bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33,
           (bytes[6] & 0x80) == 0, (bytes[7] & 0x80) == 0, (bytes[8] & 0x80) == 0, (bytes[9] & 0x80) == 0 {
            let tagSize = (Int(bytes[6] & 0x7F) << 21)
                | (Int(bytes[7] & 0x7F) << 14)
                | (Int(bytes[8] & 0x7F) << 7)
                | Int(bytes[9] & 0x7F)
            startIdx = tagSize <= (bytes.count - 10) ? (10 + tagSize) : bytes.count
        }
        if startIdx >= 0 && bytes.count - startIdx >= 4 {
            for i in startIdx ... (bytes.count - 4) {
                let b0 = bytes[i]
                let b1 = bytes[i + 1]
                if b0 == 0xFF && (b1 & 0xE0) == 0xE0 {
                    let versionBits = (b1 >> 3) & 0x03
                    let layerBits = (b1 >> 1) & 0x03
                    let b2 = bytes[i + 2]
                    let bitrateIdx = (b2 >> 4) & 0x0F
                    let srIdx = (b2 >> 2) & 0x03
                    if versionBits != 1 && layerBits != 0 && (1 ... 14).contains(bitrateIdx) && (0 ... 2).contains(srIdx) {
                        let baseSr: Int
                        switch srIdx {
                        case 0: baseSr = 44_100
                        case 1: baseSr = 48_000
                        default: baseSr = 32_000
                        }
                        let sr: Int
                        switch versionBits {
                        case 3: sr = baseSr
                        case 2: sr = baseSr / 2
                        default: sr = baseSr / 4
                        }
                        let ch = ((bytes[i + 3] >> 6) & 0x03) == 3 ? 1 : 2
                        return AudioStreamHeaderInfo(
                            sampleRateHz: sr,
                            bitDepth: 16,
                            channels: ch,
                            containerFormat: "MP3"
                        )
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Quality Deduction & Fake Hi-Res Sanitization

    /// Deduces true `AudioQuality` and `bitrateKbps` from stream URL, declared bitrate, file size, duration, and container,
    /// sanitizing fake Hi-Res / mislabeled lossless responses (e.g., an MP3 128k stream returned under a `high` request).
    public static func deduceQuality(
        url: String,
        bitrateRaw: Int64?,
        fileSizeBytes: Int64,
        durationMs: Int64,
        extName: String?,
        requestedQuality: AudioQuality? = nil,
        knownSpecs: [AudioQuality: SongStreamSpec] = [:],
        responseQuality: String? = nil
    ) -> (quality: AudioQuality, bitrateKbps: Int) {
        let lowerUrl = url.lowercased()
        let cleanExt = (extName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "")
        let urlLooksFlac = cleanExt == "flac" || lowerUrl.contains(".flac")
        let urlLooksMp3 = cleanExt == "mp3" || lowerUrl.contains(".mp3")
        let urlLooksOgg = cleanExt == "ogg" || lowerUrl.contains(".ogg")
        let urlLooksM4a = cleanExt == "m4a" || lowerUrl.contains(".m4a")

        var explicitKbps = 0
        if let br = bitrateRaw, br > 0 {
            explicitKbps = br > 10_000 ? Int(br / 1000) : Int(br)
        }
        let estimatedKbps: Int = (durationMs >= 10_000 && fileSizeBytes > 0)
            ? Int((fileSizeBytes * 8) / durationMs)
            : 0
        let effectiveKbps = explicitKbps >= 32 ? explicitKbps : estimatedKbps

        // Fake Hi-Res / Fake Lossless guard: MP3 / OGG / M4A lossy containers can NEVER be SQ or Hi-Res
        if urlLooksMp3 || urlLooksOgg || urlLooksM4a {
            let snapped = effectiveKbps >= 240 ? 320 : (effectiveKbps >= 96 ? 128 : max(128, effectiveKbps))
            return (snapped >= 256 ? .high : .standard, snapped)
        }

        // Viper Atmos detection
        if requestedQuality == .viperAtmos || responseQuality?.lowercased() == "viper_atmos" {
            if urlLooksFlac || effectiveKbps >= 1400 {
                return (.viperAtmos, max(effectiveKbps, 2400))
            }
        }

        // True Hi-Res check: must be FLAC/lossless AND bitrate/size supports >= 1350 kbps (24-bit/44.1kHz+ FLAC)
        if urlLooksFlac || effectiveKbps >= 650 {
            let isLikelyHiRes =
                (requestedQuality == .hiRes && (effectiveKbps >= 1350 || (knownSpecs[.hiRes]?.sizeBytes ?? 0) == fileSizeBytes))
                || effectiveKbps >= 1450
            if isLikelyHiRes {
                return (.hiRes, max(effectiveKbps, 1450))
            }
            return (.lossless, max(effectiveKbps, 850))
        }

        if effectiveKbps >= 240 || requestedQuality == .high {
            return (.high, effectiveKbps >= 200 ? effectiveKbps : 320)
        }
        return (.standard, effectiveKbps >= 64 ? effectiveKbps : 128)
    }

    // MARK: - Private Resolution Pipeline

    private func performResolution(
        song: Song,
        preferredQuality: AudioQuality,
        useAccompaniment: Bool,
        context: AccountContext?
    ) async throws -> ResolvedPlaybackSource {
        let dev = await sessionManager.deviceIdentity()
        let session = context?.session
        let cachedSpecs = cachedTechMeta(for: song)?.specs ?? [:]

        // KTV Accompaniment mode
        if useAccompaniment {
            let accHash = await matchAccompanyHash(for: song)
            if !accHash.isEmpty {
                if let res = try await queryUrlEndpoint(
                    hash: accHash,
                    quality: .high,
                    song: song,
                    session: session,
                    device: dev,
                    cachedSpecs: cachedSpecs,
                    freePart: false
                ) {
                    return res
                }
            }
        }

        // Build descending quality waterfall from preferredQuality down to .standard
        let waterfall: [AudioQuality] = Self.qualityWaterfall(startingAt: preferredQuality)

        for tier in waterfall {
            try Task.checkCancellation()
            let hash = resolveHashForTier(tier, song: song, cachedSpecs: cachedSpecs)
            guard !hash.isEmpty else { continue }

            // Channel 1: Concept Edition /v6/priv_url (supports Hi-Res, ViperAtmos, SQ, 320K, 128K)
            if let v6 = try await queryPrivUrlV6(
                hash: hash,
                quality: tier,
                song: song,
                session: session,
                device: dev,
                cachedSpecs: cachedSpecs
            ) {
                return v6
            }

            // Channel 2: /v5/url fallback
            if let v5 = try await queryUrlEndpoint(
                hash: hash,
                quality: tier,
                song: song,
                session: session,
                device: dev,
                cachedSpecs: cachedSpecs,
                freePart: false
            ) {
                return v5
            }
        }

        // Channel 3: Free-part preview fallback (isFreePart = true)
        let defaultHash = KugouSongParser.cleanHash(song.hash128).isEmpty
            ? KugouSongParser.cleanHash(song.hash)
            : KugouSongParser.cleanHash(song.hash128)
        if !defaultHash.isEmpty,
           let preview = try await queryUrlEndpoint(
            hash: defaultHash,
            quality: .standard,
            song: song,
            session: session,
            device: dev,
            cachedSpecs: cachedSpecs,
            freePart: true
           ) {
            return preview
        }

        throw KugouApiError(message: "该歌曲暂未获取到可用播放链接")
    }

    private func queryPrivUrlV6(
        hash: String,
        quality: AudioQuality,
        song: Song,
        session: KugouSession?,
        device: DeviceIdentity,
        cachedSpecs: [AudioQuality: SongStreamSpec]
    ) async throws -> ResolvedPlaybackSource? {
        let uid = session?.userId ?? "0"
        let cleanHash = hash.lowercased()
        let key = KugouSigner.signKey(hash: cleanHash, mid: device.mid, userId: uid)

        let query: [String: String] = [
            "hash": cleanHash,
            "quality": quality.apiValue,
            "album_id": song.albumId.isEmpty ? "0" : song.albumId,
            "album_audio_id": String(max(0, song.albumAudioId)),
            "behavior": "play",
            "cmd": "26",
            "version": String(KugouSigner.clientVersion),
            "pid": "411",
            "pidversion": "3001",
            "vipType": session != nil ? "6" : "0",
            "key": key,
            "module": "",
            "IsFreePart": "0"
        ]

        let resp: KugouApiResponse
        do {
            resp = try await transport.callAdvanced(
                path: "/v6/priv_url",
                session: session,
                query: query,
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: ["x-router": "tracker.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                device: device,
                idempotent: true
            )
        } catch {
            if error is CancellationError { throw error }
            return nil
        }

        if resp.isInvalidSession, let session {
            _ = try? await sessionManager.refreshSessionSingleFlight(for: session)
            return nil
        }

        return extractPlaybackSource(
            from: resp,
            requestedQuality: quality,
            resolvedHash: cleanHash,
            song: song,
            cachedSpecs: cachedSpecs,
            forceFreePart: false
        )
    }

    private func queryUrlEndpoint(
        hash: String,
        quality: AudioQuality,
        song: Song,
        session: KugouSession?,
        device: DeviceIdentity,
        cachedSpecs: [AudioQuality: SongStreamSpec],
        freePart: Bool
    ) async throws -> ResolvedPlaybackSource? {
        let uid = session?.userId ?? "0"
        let cleanHash = hash.lowercased()
        let key = KugouSigner.signKey(hash: cleanHash, mid: device.mid, userId: uid)

        let query: [String: String] = [
            "hash": cleanHash,
            "quality": quality.apiValue,
            "album_id": song.albumId.isEmpty ? "0" : song.albumId,
            "album_audio_id": String(max(0, song.albumAudioId)),
            "behavior": "play",
            "cmd": "26",
            "version": String(KugouSigner.clientVersion),
            "pid": "411",
            "pidversion": "3001",
            "key": key,
            "free_part": freePart ? "1" : "0"
        ]

        let resp: KugouApiResponse
        do {
            resp = try await transport.callAdvanced(
                path: "/v5/url",
                session: session,
                query: query,
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: ["x-router": "tracker.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                device: device,
                idempotent: true
            )
        } catch {
            if error is CancellationError { throw error }
            return nil
        }

        return extractPlaybackSource(
            from: resp,
            requestedQuality: quality,
            resolvedHash: cleanHash,
            song: song,
            cachedSpecs: cachedSpecs,
            forceFreePart: freePart
        )
    }

    private func extractPlaybackSource(
        from resp: KugouApiResponse,
        requestedQuality: AudioQuality,
        resolvedHash: String,
        song: Song,
        cachedSpecs: [AudioQuality: SongStreamSpec],
        forceFreePart: Bool
    ) -> ResolvedPlaybackSource? {
        let dataObj = resp.data
        let urlList = (dataObj.arr("url") ?? resp.body.arr("url") ?? [])
            .compactMap(\.stringValue)
            .filter { !$0.isEmpty }
        let backupList = (dataObj.arr("backupUrl") ?? resp.body.arr("backupUrl") ?? [])
            .compactMap(\.stringValue)
            .filter { !$0.isEmpty }

        guard let rawUrl = (urlList + backupList).first(where: { SecurityGuards.isSafeExternalMediaUrl($0) }) else {
            return nil
        }

        let fileSize = dataObj.int64("fileSize") ?? resp.body.int64("fileSize") ?? 0
        let bitRate = dataObj.int64("bitRate") ?? resp.body.int64("bitRate")
        let extName = dataObj.text("extName") ?? resp.body.text("extName")
        let timeLengthSec = dataObj.int64("timeLength") ?? resp.body.int64("timeLength") ?? 0
        let respQuality = dataObj.text("quality") ?? resp.body.text("quality")

        // Free-part preview detection: explicit flag OR stream duration <= 65s while track is >= 110s
        let isFreePart = forceFreePart
            || (dataObj.number("is_free_part") == 1)
            || (resp.body.number("status") == 2)
            || (song.durationMs >= 110_000 && timeLengthSec > 0 && timeLengthSec <= 65)

        let deduced = Self.deduceQuality(
            url: rawUrl,
            bitrateRaw: bitRate,
            fileSizeBytes: fileSize,
            durationMs: song.durationMs,
            extName: extName,
            requestedQuality: requestedQuality,
            knownSpecs: cachedSpecs,
            responseQuality: respQuality
        )

        let normalizedHashKey = resolvedHash.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalizedQualityKey = deduced.quality.apiValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let unifiedCacheKey = "kg_v2_\(normalizedHashKey.isEmpty ? "UNKNOWN" : normalizedHashKey)_\(normalizedQualityKey.isEmpty ? "128" : normalizedQualityKey)_\(isFreePart ? "trial" : "full")"

        let climax = Self.extractClimaxRange(from: dataObj)
        return ResolvedPlaybackSource(
            url: rawUrl,
            actualQuality: deduced.quality,
            bitrateKbps: deduced.bitrateKbps,
            fileSizeByte: fileSize,
            climaxStartMs: climax.startMs,
            climaxEndMs: climax.endMs,
            isFreePart: isFreePart,
            resolvedHash: resolvedHash,
            isLocalFile: false,
            cacheKey: unifiedCacheKey,
            headers: ["User-Agent": KugouTransport.defaultUserAgent]
        )
    }

    private func resolveHashForTier(
        _ tier: AudioQuality,
        song: Song,
        cachedSpecs: [AudioQuality: SongStreamSpec]
    ) -> String {
        if let specHash = cachedSpecs[tier]?.hash, KugouSongParser.isValidHash(specHash) {
            return specHash.lowercased()
        }
        let songHash = song.hash(for: tier)
        if KugouSongParser.isValidHash(songHash) {
            return songHash.lowercased()
        }
        return KugouSongParser.cleanHash(song.hash).lowercased()
    }

    private static func qualityWaterfall(startingAt quality: AudioQuality) -> [AudioQuality] {
        switch quality {
        case .viperAtmos: return [.viperAtmos, .hiRes, .lossless, .high, .standard]
        case .hiRes: return [.hiRes, .lossless, .high, .standard]
        case .lossless: return [.lossless, .high, .standard]
        case .high: return [.high, .standard]
        case .standard: return [.standard]
        }
    }

    private static func extractClimaxRange(from dataObj: KugouJSON) -> (startMs: Int64, endMs: Int64) {
        if let climaxArr = dataObj.arr("climax_info") ?? dataObj.obj("trans_param")?.arr("climax_info"),
           let first = climaxArr.first {
            let s = first.int64("start_time") ?? 0
            let e = first.int64("end_time") ?? 0
            if e > s { return (s, e) }
        }
        let s = dataObj.int64("climax_start") ?? 0
        let e = dataObj.int64("climax_end") ?? 0
        return e > s ? (s, e) : (0, 0)
    }

    private func playbackCacheKey(song: Song, quality: AudioQuality, useAccompaniment: Bool, userId: String) -> String {
        let base = song.hash.isEmpty ? song.id : song.hash.lowercased()
        return "\(userId)|\(base)|\(quality.apiValue)|\(useAccompaniment ? "acc" : "org")"
    }
}
