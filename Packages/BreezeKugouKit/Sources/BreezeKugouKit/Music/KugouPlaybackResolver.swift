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

/// Pure-Swift Kugou Concept Edition playback source resolver aligned 1:1 with Android `MusicRepoPlaybackResolver.kt`:
/// - Phase 1: `POST /v6/priv_url` JSON body (`tracker_param`, `need_climax: 1`, `viptoken`, `priv_vip_type`) with `gateway.kugou.com` -> `tracker.kugou.com` failover + `/v5/url` + `wwwapi` fallback;
/// - Phase 2: `/v2/get_res_privilege/lite` hash enrichment retry when initial hashes lack full tiers;
/// - Phase 3: Strict same-track copyright-migration replacement (`isStrictSameTrackReplacement`: same artist + same base title + same version modifiers + ±15s duration);
/// - Never caches `isFreePart == true` trial URLs in the 15-minute fresh URL cache;
/// - KTV accompaniment hash resolution with search fallback;
/// - RFC 9639 lightweight `Range: bytes=0-511` (strictly HTTP 206) hardware sample-rate & bit-depth probe.
public actor KugouPlaybackResolver {
    public static let freshUrlTtlSec: TimeInterval = 15 * 60 // 15 minutes

    public typealias PrivilegeEnricher = @Sendable ([Song]) async -> [Song]
    public typealias SongSearcher = @Sendable (_ keyword: String, _ page: Int, _ pageSize: Int) async -> [Song]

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

    private var privilegeEnricher: PrivilegeEnricher?
    private var songSearcher: SongSearcher?

    public init(transport: KugouTransport, sessionManager: KugouSessionManager) {
        self.transport = transport
        self.sessionManager = sessionManager
    }

    /// Injects Phase 2 privilege enrichment and Phase 3 / KTV search callbacks without creating actor retain cycles.
    public func setCatalogLookupHandlers(
        enrichPrivilege: @escaping PrivilegeEnricher,
        searchSongs: @escaping SongSearcher
    ) {
        self.privilegeEnricher = enrichPrivilege
        self.songSearcher = searchSongs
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
              !entry.source.isFreePart,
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

    // MARK: - Main Playback Resolution (Single-Flight + 15-Min Full-Track Cache)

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
           !cached.source.isFreePart,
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
            // Strictly never cache free-part trial streams for 15 minutes
            if !resolved.url.isEmpty && !resolved.isFreePart {
                urlCache[cacheKey] = CachedPlaybackEntry(source: resolved, cachedAt: Date(), userId: uid)
            }
            return resolved
        } catch {
            inFlightResolutions.removeValue(forKey: cacheKey)
            throw error
        }
    }

    // MARK: - Strict Same-Track Replacement Validator (Phase 3 Copyright Migration Guard)

    /// Verifies that `candidate` is strictly the same artist, same base title, same version modifiers,
    /// and within ±15s duration of `original` with valid Kugou copyright — never swapping in covers, rap remakes, or Live versions.
    public static func isStrictSameTrackReplacement(original: Song, candidate: Song) -> Bool {
        guard candidate.hasCopyright, !candidate.hash.isEmpty else { return false }
        if candidate.hash.caseInsensitiveCompare(original.hash) == .orderedSame { return false }

        let origArtist = original.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !origArtist.isEmpty, origArtist != "未知歌手", origArtist != "群星" else { return false }
        guard isSameStrictOriginalArtist(original, candidate) else { return false }

        let origBaseTitle = KugouSongParser.extractBaseSongTitle(original.title)
        let candBaseTitle = KugouSongParser.extractBaseSongTitle(candidate.title)
        guard !origBaseTitle.isEmpty, origBaseTitle == candBaseTitle else { return false }

        if KugouSongParser.isLiveVersionSong(original) != KugouSongParser.isLiveVersionSong(candidate) { return false }
        if KugouSongParser.isCoverOrRemixSong(original) != KugouSongParser.isCoverOrRemixSong(candidate) { return false }
        if KugouSongParser.isAccompanimentSong(original) != KugouSongParser.isAccompanimentSong(candidate) { return false }

        if extractStrictVersionModifiers(original.title) != extractStrictVersionModifiers(candidate.title) {
            return false
        }

        if original.durationMs >= 15_000 && candidate.durationMs >= 15_000 {
            if abs(original.durationMs - candidate.durationMs) > 15_000 {
                return false
            }
        }
        return true
    }

    private static let bracketCaptureRegex = try? NSRegularExpression(pattern: #"[（(\[【]([^）)\]】]+)[）)\]】]"#)
    private static let standardDescBracketRegex = try? NSRegularExpression(
        pattern: #"(?:主题曲|插曲|片尾曲|片头曲|推广曲|影视原声|原声|ost|电影|电视剧|网剧|动画|游戏|正式版|原版|录音室版|完整版|标准版|官方版)"#,
        options: [.caseInsensitive]
    )
    private static let variantModifierRegex = try? NSRegularExpression(
        pattern: #"(?:新版|旧版|说唱|重制|remaster|dj|remix|live|现场|演唱会|伴奏|inst|翻唱|cover|降调|加速|慢速|0\.\d+x|1\.\d+x|催泪|烟嗓|女声|男声|童声|吉他|钢琴|不插电|合唱|独唱|纯音乐|片段|铃声|氛围|剧场|粤语|国语|英文|日语|acoustic|demo|mix|edit|ver|version|edition|版)"#,
        options: [.caseInsensitive]
    )

    private static func extractStrictVersionModifiers(_ title: String) -> Set<String> {
        guard let regex = bracketCaptureRegex else { return [] }
        let ns = title as NSString
        let matches = regex.matches(in: title, range: NSRange(location: 0, length: ns.length))
        var modifiers = Set<String>()
        for m in matches where m.numberOfRanges > 1 {
            let rawInner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawInner.isEmpty else { continue }
            let innerRange = NSRange(location: 0, length: (rawInner as NSString).length)
            let hasDesc = standardDescBracketRegex?.firstMatch(in: rawInner, range: innerRange) != nil
            if hasDesc {
                let stripped = standardDescBracketRegex?.stringByReplacingMatches(
                    in: rawInner,
                    range: innerRange,
                    withTemplate: ""
                ) ?? rawInner
                let strippedRange = NSRange(location: 0, length: (stripped as NSString).length)
                let stillHasVariant = variantModifierRegex?.firstMatch(in: stripped, range: strippedRange) != nil
                if !stillHasVariant { continue }
            }
            let norm = KugouSongParser.normalizeSearchToken(rawInner)
            if !norm.isEmpty {
                modifiers.insert(norm)
            }
        }
        return modifiers
    }

    private static func isSameStrictOriginalArtist(_ a: Song, _ b: Song) -> Bool {
        let aId = a.artistId.trimmingCharacters(in: .whitespacesAndNewlines)
        let bId = b.artistId.trimmingCharacters(in: .whitespacesAndNewlines)
        let aSingers = splitCanonicalSingers(a.artist)
        let bSingers = splitCanonicalSingers(b.artist)
        if !aId.isEmpty && aId != "0" && !bId.isEmpty && bId != "0" && aSingers.count <= 1 && bSingers.count <= 1 {
            return aId == bId
        }
        guard !aSingers.isEmpty, aSingers.count == bSingers.count else { return false }
        for (sa, sb) in zip(aSingers, bSingers) {
            if sa != sb {
                let va = KugouSongParser.extractArtistNameVariants(sa)
                let vb = KugouSongParser.extractArtistNameVariants(sb)
                if va.isDisjoint(with: vb) { return false }
            }
        }
        return true
    }

    private static func splitCanonicalSingers(_ artist: String) -> [String] {
        let seps = CharacterSet(charactersIn: "、/,&，")
        return artist
            .components(separatedBy: seps)
            .map { KugouSongParser.normalizeSearchToken($0) }
            .filter { !$0.isEmpty }
            .sorted()
    }

    // MARK: - KTV Accompaniment Hash Matching (Privilege Lite + Search Fallback)

    public func matchAccompanyHash(for song: Song) async -> String {
        if KugouSongParser.isValidHash(song.accompanyHash) {
            return song.accompanyHash.lowercased()
        }
        let cleanHash = KugouSongParser.cleanHash(song.hash).lowercased()
        if !cleanHash.isEmpty {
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
        }

        // Fallback: search "<artist> <title> 伴奏" matching Android MusicRepoPlaybackResolver.matchAccompanyHashImpl
        if let searcher = songSearcher {
            let keyword = "\(song.artist) \(song.title) 伴奏".trimmingCharacters(in: .whitespacesAndNewlines)
            if !keyword.isEmpty {
                let candidates = await searcher(keyword, 1, 8)
                if let matched = candidates.first(where: {
                    $0.title.contains("伴奏")
                        || $0.title.localizedCaseInsensitiveContains("instrumental")
                        || KugouSongParser.isValidHash($0.accompanyHash)
                }) {
                    let acc = KugouSongParser.cleanHash(matched.accompanyHash)
                    if !acc.isEmpty { return acc.lowercased() }
                    let h320 = KugouSongParser.cleanHash(matched.hash320)
                    if !h320.isEmpty { return h320.lowercased() }
                    let hBase = KugouSongParser.cleanHash(matched.hash)
                    if !hBase.isEmpty { return hBase.lowercased() }
                }
            }
        }
        return ""
    }

    // MARK: - RFC 9639 Lightweight Stream Header Probe (HTTP 206 Partial Content Only)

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
            guard resp.httpCode == 206, resp.data.count >= 12 else { return nil }
            return Self.parseStreamHeader(resp.data)
        } catch {
            return nil
        }
    }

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

    // MARK: - Quality Deduction & Fake Hi-Res Sanitization (Aligned with Android deduceQualityImpl)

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
        let durationSec = max(Double(durationMs) / 1000.0, 1.0)
        let computedKbps: Int = (fileSizeBytes > 0 && durationMs >= 15_000)
            ? Int((Double(fileSizeBytes) * 8.0) / durationSec / 1000.0)
            : 0

        let reportedKbps: Int
        if let br = bitrateRaw, br > 0 {
            reportedKbps = br > 50_000 ? Int(br / 1000) : Int(br)
        } else {
            reportedKbps = 0
        }

        // 1. Exact known spec fileSize match (±64KB) prevents 24bit/48kHz Hi-Res <-> 16bit SQ confusion
        if fileSizeBytes > 0 && !knownSpecs.isEmpty {
            if let matched = knownSpecs.first(where: { $0.value.sizeBytes > 0 && abs($0.value.sizeBytes - fileSizeBytes) <= 65_536 }) {
                let kbps = matched.value.bitrateKbps > 0
                    ? matched.value.bitrateKbps
                    : (computedKbps > 0 ? computedKbps : reportedKbps)
                return (matched.key, kbps)
            }
        }

        // 2. Explicit server response quality tag
        let respQ = responseQuality?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if !respQ.isEmpty {
            switch respQ {
            case "high", "hires", "hi-res", "res":
                let k = (400 ... 6500).contains(computedKbps) ? computedKbps
                    : ((400 ... 6500).contains(reportedKbps) ? reportedKbps : 2304)
                return (.hiRes, k)
            case "flac", "sq", "lossless":
                let k = (350 ... 1850).contains(computedKbps) ? computedKbps
                    : ((350 ... 1850).contains(reportedKbps) ? reportedKbps : 920)
                return (.lossless, k)
            case "320", "hq":
                return (.high, (220 ... 400).contains(reportedKbps) ? reportedKbps : 320)
            case "128":
                return (.standard, (64 ... 200).contains(reportedKbps) ? reportedKbps : 128)
            default:
                break
            }
        }

        let lowerUrl = url.lowercased()
        let extLower = (extName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "")
        let isExplicitLossy = extLower.contains("mp3") || extLower.contains("m4a") || extLower.contains("aac") || extLower.contains("ogg")
            || lowerUrl.hasSuffix(".mp3") || lowerUrl.contains(".mp3?")
            || lowerUrl.hasSuffix(".m4a") || lowerUrl.contains(".m4a?")
            || lowerUrl.hasSuffix(".ogg") || lowerUrl.contains(".ogg?")
        let isExplicitFlac = extLower.contains("flac") || extLower.contains("wav") || extLower.contains("ape")
            || lowerUrl.contains(".flac") || lowerUrl.contains(".wav")

        let finalKbps: Int
        if (isExplicitFlac || fileSizeBytes >= 7_500_000) && (350 ... 6500).contains(computedKbps) {
            finalKbps = computedKbps
        } else if (64 ... 450).contains(reportedKbps) && isExplicitLossy {
            finalKbps = reportedKbps
        } else if (64 ... 6500).contains(computedKbps) {
            finalKbps = computedKbps
        } else if reportedKbps > 0 {
            finalKbps = reportedKbps
        } else {
            finalKbps = 0
        }

        if isExplicitLossy {
            if requestedQuality == .standard { return (.standard, finalKbps > 0 ? finalKbps : 128) }
            if requestedQuality == .high && finalKbps >= 190 { return (.high, finalKbps) }
            return finalKbps >= 220 ? (.high, finalKbps) : (.standard, finalKbps > 0 ? finalKbps : 128)
        }

        if isExplicitFlac {
            let sqSize = knownSpecs[.lossless]?.sizeBytes ?? 0
            let resSize = knownSpecs[.hiRes]?.sizeBytes ?? 0
            if resSize > 0 && fileSizeBytes > 0 && abs(fileSizeBytes - resSize) < abs(fileSizeBytes - sqSize) {
                return (.hiRes, max(finalKbps, 1150))
            }
            if sqSize > 0 && fileSizeBytes > 0 && fileSizeBytes <= sqSize + 65_536 {
                return (.lossless, max(finalKbps, 850))
            }
            if requestedQuality == .hiRes { return (.hiRes, max(finalKbps, 1150)) }
            if requestedQuality == .lossless { return (.lossless, max(finalKbps, 850)) }
            return (finalKbps >= 1150 || reportedKbps >= 1150)
                ? (.hiRes, max(finalKbps, 1150))
                : (.lossless, max(finalKbps, 850))
        }

        if requestedQuality == .hiRes && (finalKbps >= 400 || fileSizeBytes >= 7_500_000) {
            return (.hiRes, max(finalKbps, 1150))
        }
        if requestedQuality == .lossless && (finalKbps >= 350 || fileSizeBytes >= 4_500_000) {
            return (.lossless, max(finalKbps, 850))
        }
        if (finalKbps >= 1150 || reportedKbps >= 1150) && fileSizeBytes >= 10_000_000 {
            return (.hiRes, max(finalKbps, 1150))
        }
        if finalKbps >= 500 || fileSizeBytes >= 7_500_000 {
            return (.lossless, max(finalKbps, 850))
        }
        if finalKbps >= 220 {
            return (.high, finalKbps)
        }
        return (.standard, finalKbps >= 64 ? finalKbps : 128)
    }

    // MARK: - Climax Chorus Range Extractor (Object/Array + Seconds -> Milliseconds Conversion)

    public static func extractClimaxRange(from dataObj: KugouJSON) -> (startMs: Int64, endMs: Int64) {
        let climaxObj = dataObj.obj("climax_info")
            ?? dataObj.objects("climax_info").first
            ?? dataObj.obj("trans_param")?.obj("climax_info")
            ?? dataObj.objects("trans_param").first?.obj("climax_info")

        if let climaxObj {
            let rawStart = climaxObj.int64("start_time") ?? climaxObj.int64("starttime") ?? 0
            let rawEnd = climaxObj.int64("end_time") ?? climaxObj.int64("endtime") ?? 0
            let rawDur = climaxObj.int64("timelength") ?? 0

            let startMs = (1 ... 600).contains(rawStart) ? (rawStart * 1000) : rawStart
            let endMs: Int64
            if (1 ... 600).contains(rawEnd) {
                endMs = rawEnd * 1000
            } else if rawEnd > 600 {
                endMs = rawEnd
            } else if rawDur > 0 {
                endMs = startMs + ((1 ... 120).contains(rawDur) ? (rawDur * 1000) : rawDur)
            } else {
                endMs = 0
            }
            if startMs > 0 && endMs > startMs + 5_000 {
                return (startMs, endMs)
            }
        }

        let rawFallbackStart = dataObj.int64("climax_start") ?? 0
        let rawFallbackEnd = dataObj.int64("climax_end") ?? 0
        let s = (1 ... 600).contains(rawFallbackStart) ? rawFallbackStart * 1000 : rawFallbackStart
        let e = (1 ... 600).contains(rawFallbackEnd) ? rawFallbackEnd * 1000 : rawFallbackEnd
        return (s > 0 && e > s + 5_000) ? (s, e) : (0, 0)
    }

    // MARK: - 3-Phase Private Resolution Pipeline

    private func performResolution(
        song: Song,
        preferredQuality: AudioQuality,
        useAccompaniment: Bool,
        context: AccountContext?
    ) async throws -> ResolvedPlaybackSource {
        let dev = await sessionManager.deviceIdentity()
        var activeSession = context?.session
        var didAttemptSessionRefresh = false

        var effectiveSong = song
        if useAccompaniment {
            let accHash = await matchAccompanyHash(for: song)
            if !accHash.isEmpty {
                effectiveSong.hash = accHash
                effectiveSong.hash128 = accHash
                effectiveSong.hash320 = accHash
                effectiveSong.hashFlac = ""
                effectiveSong.hashHiRes = ""
            } else {
                throw KugouApiError(message: "该歌曲暂无伴奏资源")
            }
        }

        var latestKnownNoCopyright = effectiveSong.copyrightUnavailable

        func attemptResolveWithAutoRefresh(targetSong: Song) async throws -> ResolvedPlaybackSource? {
            var sawInvalidSession = false
            let first = try await resolveSingleSongInternal(
                song: targetSong,
                session: activeSession,
                device: dev,
                preferredQuality: preferredQuality,
                sawInvalidSession: &sawInvalidSession
            )
            if let first, !first.url.isEmpty, !first.isFreePart {
                return first
            }
            if sawInvalidSession, !didAttemptSessionRefresh, let stale = activeSession {
                didAttemptSessionRefresh = true
                if let refreshed = try? await sessionManager.refreshSessionSingleFlight(for: stale),
                   !refreshed.token.isEmpty {
                    activeSession = refreshed
                    var ignored = false
                    if let retry = try await resolveSingleSongInternal(
                        song: targetSong,
                        session: activeSession,
                        device: dev,
                        preferredQuality: preferredQuality,
                        sawInvalidSession: &ignored
                    ), !retry.url.isEmpty {
                        return retry
                    }
                }
            }
            return first
        }

        // Phase 1: Direct Concept VIP POST /v6/priv_url + /v5/url fallback
        if let direct = try await attemptResolveWithAutoRefresh(targetSong: effectiveSong),
           !direct.url.isEmpty {
            return direct
        }

        // Phase 2: Enrich missing hashes via /v2/get_res_privilege/lite and retry
        if !useAccompaniment, let enricher = privilegeEnricher {
            if let enriched = (await enricher([effectiveSong])).first {
                latestKnownNoCopyright = enriched.copyrightUnavailable
                let hasNewHashes = enriched.hash.caseInsensitiveCompare(effectiveSong.hash) != .orderedSame
                    || enriched.hash128.caseInsensitiveCompare(effectiveSong.hash128) != .orderedSame
                    || enriched.hash320.caseInsensitiveCompare(effectiveSong.hash320) != .orderedSame
                    || enriched.hashFlac.caseInsensitiveCompare(effectiveSong.hashFlac) != .orderedSame
                    || enriched.hashHiRes.caseInsensitiveCompare(effectiveSong.hashHiRes) != .orderedSame

                if enriched.hasCopyright && hasNewHashes {
                    if let retried = try await attemptResolveWithAutoRefresh(targetSong: enriched),
                       !retried.url.isEmpty {
                        return retried
                    }
                }
            }
        }

        // Phase 3: Strict same-track copyright-migration replacement (same artist/title/version/±15s)
        if !useAccompaniment,
           let searcher = songSearcher,
           !effectiveSong.title.isEmpty, effectiveSong.title != "未知歌曲",
           !effectiveSong.artist.isEmpty, effectiveSong.artist != "未知歌手", effectiveSong.artist != "群星" {
            let cleanTitle = KugouSongParser.extractBaseSongTitle(effectiveSong.title)
            let queryKw = "\(effectiveSong.artist) \(cleanTitle.isEmpty ? effectiveSong.title : cleanTitle)"
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let candidates = await searcher(queryKw, 1, 8)
            let strictMatches = candidates
                .filter { Self.isStrictSameTrackReplacement(original: effectiveSong, candidate: $0) }
                .prefix(3)
            for alt in strictMatches {
                try Task.checkCancellation()
                var ignored = false
                if let resolved = (try? await resolveSingleSongInternal(
                    song: alt,
                    session: activeSession,
                    device: dev,
                    preferredQuality: preferredQuality,
                    sawInvalidSession: &ignored
                )) ?? nil, !resolved.url.isEmpty {
                    return resolved
                }
            }
        }

        if latestKnownNoCopyright {
            throw KugouApiError(message: "该歌曲在酷狗暂无播放版权或已下架")
        }
        throw KugouApiError(message: "该歌曲暂未获取到可用播放链接")
    }

    private func resolveSingleSongInternal(
        song: Song,
        session: KugouSession?,
        device: DeviceIdentity,
        preferredQuality: AudioQuality,
        sawInvalidSession: inout Bool
    ) async throws -> ResolvedPlaybackSource? {
        let cachedSpecs = cachedTechMeta(for: song)?.specs ?? [:]

        // Channel 1: POST /v6/priv_url (exact Android JSON body & tracker_param)
        let privResult = try await resolveVipPrivPostV6(
            song: song,
            session: session,
            device: device,
            preferredQuality: preferredQuality,
            cachedSpecs: cachedSpecs,
            sawInvalidSession: &sawInvalidSession
        )
        if let privResult, !privResult.url.isEmpty, !privResult.isFreePart {
            return privResult
        }

        // Channel 2: /v5/url descending quality waterfall + free-part fallback
        return try await resolveV5Fallback(
            song: song,
            session: session,
            device: device,
            preferredQuality: preferredQuality,
            cachedSpecs: cachedSpecs,
            previewFallback: privResult,
            sawInvalidSession: &sawInvalidSession
        )
    }

    private func resolveVipPrivPostV6(
        song: Song,
        session: KugouSession?,
        device: DeviceIdentity,
        preferredQuality: AudioQuality,
        cachedSpecs: [AudioQuality: SongStreamSpec],
        sawInvalidSession: inout Bool
    ) async throws -> ResolvedPlaybackSource? {
        let effectiveDfid = device.dfid.isEmpty ? "-" : device.dfid
        let tierOrder = Self.qualityWaterfall(startingAt: preferredQuality)

        var seenHashes = Set<String>()
        var candidateTiers: [(hash: String, tier: AudioQuality)] = []
        for tier in tierOrder {
            let h = resolveHashForTier(tier, song: song, cachedSpecs: cachedSpecs)
            if !h.isEmpty && seenHashes.insert(h).inserted {
                candidateTiers.append((h, tier))
            }
        }
        let primaryHash = KugouSongParser.cleanHash(song.hash).lowercased()
        if !primaryHash.isEmpty && seenHashes.insert(primaryHash).inserted {
            candidateTiers.append((primaryHash, preferredQuality))
        }

        let userId = (session?.userId.isEmpty == false) ? session!.userId : "0"
        let token = session?.token ?? ""
        let effectiveVipToken = (session?.vipToken?.isEmpty == false) ? session!.vipToken! : token
        let vipLevel: Int64 = token.isEmpty ? 0 : 6
        let privVipType = token.isEmpty ? "0" : "6"

        var bestPreviewFallback: ResolvedPlaybackSource?

        for (targetHash, tierQuality) in candidateTiers {
            try Task.checkCancellation()
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let nowSecStr = String(nowMs / 1000)
            let trackerKey = KugouSigner.signKey(hash: targetHash, mid: device.mid, userId: userId)

            let targetQualities: [KugouJSON]
            switch tierQuality {
            case .standard: targetQualities = [.string("128"), .string("320")]
            case .high: targetQualities = [.string("320"), .string("128")]
            case .lossless: targetQualities = [.string("flac"), .string("320"), .string("128")]
            case .hiRes, .viperAtmos: targetQualities = [.string("high"), .string("flac"), .string("320"), .string("128")]
            }

            let body: KugouJSON = .object([
                "area_code": .string("1"),
                "behavior": .string("play"),
                "qualities": .array(targetQualities),
                "resource": .object([
                    "album_audio_id": .int(max(0, song.albumAudioId)),
                    "collect_list_id": .string("3"),
                    "collect_time": .int(nowMs),
                    "hash": .string(targetHash),
                    "id": .int(0),
                    "page_id": .int(1),
                    "type": .string("audio")
                ]),
                "token": .string(token),
                "tracker_param": .object([
                    "all_m": .int(1),
                    "auth": .string(""),
                    "is_free_part": .int(0),
                    "key": .string(trackerKey),
                    "module_id": .int(0),
                    "need_climax": .int(1),
                    "need_xcdn": .int(1),
                    "open_time": .string(""),
                    "pid": .string("411"),
                    "pidversion": .string("3001"),
                    "priv_vip_type": .string(privVipType),
                    "viptoken": .string(effectiveVipToken)
                ]),
                "userid": .string(userId),
                "vip": .int(vipLevel),
                "vip_type": .int(vipLevel),
                "vip_token": .string(effectiveVipToken),
                "key": .string(trackerKey)
            ])
            let bodyStr = body.toJSONString(sortedKeys: true)

            var query: [String: String] = [
                "appid": String(KugouSigner.appID),
                "clientver": String(KugouSigner.clientVersion),
                "mid": device.mid,
                "dfid": effectiveDfid,
                "clienttime": nowSecStr,
                "token": token,
                "userid": userId
            ]
            query["signature"] = KugouSigner.signAndroidParams(query, body: bodyStr)

            let reqHeaders: [String: String] = [
                "x-router": "tracker.kugou.com",
                "dfid": effectiveDfid,
                "mid": device.mid,
                "clienttime": nowSecStr,
                "Content-Type": "application/json; charset=utf-8"
            ]

            let gwResp = try? await transport.callAdvanced(
                path: "/v6/priv_url",
                session: session,
                query: query,
                rawBodyString: bodyStr,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: reqHeaders,
                sign: false,
                includeDefaultParams: false,
                device: device,
                idempotent: true
            )
            if let gwResp, gwResp.isInvalidSession { sawInvalidSession = true }

            let resp: KugouApiResponse?
            if let gwResp, Self.extractPlayUrl(from: gwResp.data) != nil {
                resp = gwResp
            } else {
                let directResp = try? await transport.callAdvanced(
                    path: "/v6/priv_url",
                    session: session,
                    query: query,
                    rawBodyString: bodyStr,
                    host: "https://tracker.kugou.com",
                    method: "POST",
                    headers: reqHeaders,
                    sign: false,
                    includeDefaultParams: false,
                    device: device,
                    idempotent: true
                )
                if let directResp, directResp.isInvalidSession { sawInvalidSession = true }
                resp = directResp
            }

            guard let resp,
                  let source = extractPlaybackSource(
                    from: resp,
                    requestedQuality: tierQuality,
                    resolvedHash: targetHash,
                    song: song,
                    cachedSpecs: cachedSpecs,
                    forceFreePart: false
                  ) else {
                continue
            }

            if source.isFreePart {
                if bestPreviewFallback == nil {
                    bestPreviewFallback = source
                }
                continue
            }
            return source
        }

        return bestPreviewFallback
    }

    private func resolveV5Fallback(
        song: Song,
        session: KugouSession?,
        device: DeviceIdentity,
        preferredQuality: AudioQuality,
        cachedSpecs: [AudioQuality: SongStreamSpec],
        previewFallback: ResolvedPlaybackSource?,
        sawInvalidSession: inout Bool
    ) async throws -> ResolvedPlaybackSource? {
        let effectiveDfid = device.dfid.isEmpty ? "-" : device.dfid
        let userId = (session?.userId.isEmpty == false) ? session!.userId : "0"
        let token = session?.token ?? ""
        let vipToken = (session?.vipToken?.isEmpty == false) ? session!.vipToken! : token
        let vipType = token.isEmpty ? "0" : "6"
        let nowSecStr = String(Int64(Date().timeIntervalSince1970))

        var candidates: [(hash: String, qualityParam: String, tier: AudioQuality)] = []
        var seenPairs = Set<String>()
        for tier in Self.qualityWaterfall(startingAt: preferredQuality) {
            let h = resolveHashForTier(tier, song: song, cachedSpecs: cachedSpecs)
            let qParam: String
            switch tier {
            case .hiRes, .viperAtmos: qParam = "high"
            case .lossless: qParam = "flac"
            case .high: qParam = "320"
            case .standard: qParam = "128"
            }
            if !h.isEmpty && seenPairs.insert("\(h)|\(qParam)").inserted {
                candidates.append((h, qParam, tier))
            }
        }
        let primaryHash = KugouSongParser.cleanHash(song.hash).lowercased()
        if !primaryHash.isEmpty && seenPairs.insert("\(primaryHash)|128").inserted {
            candidates.append((primaryHash, "128", .standard))
        }

        let trackerHeaders: [String: String] = [
            "x-router": "tracker.kugou.com",
            "dfid": effectiveDfid,
            "mid": device.mid,
            "clienttime": nowSecStr
        ]

        func queryV5(hashLower: String, qualityParam: String, freePart: Bool) async -> KugouApiResponse? {
            let key = KugouSigner.signKey(hash: hashLower, mid: device.mid, userId: userId)
            var query: [String: String] = [
                "album_id": song.albumId.isEmpty ? "0" : song.albumId,
                "area_code": "1",
                "hash": hashLower,
                "ssa_flag": "is_fromtrack",
                "version": String(KugouSigner.clientVersion),
                "page_id": "967177915",
                "quality": qualityParam,
                "album_audio_id": String(max(0, song.albumAudioId)),
                "behavior": "play",
                "pid": "411",
                "cmd": "26",
                "pidversion": "3001",
                "ppage_id": "356753938,823673182,967485191",
                "cdnBackup": "1",
                "clientver": String(KugouSigner.clientVersion),
                "appid": String(KugouSigner.appID),
                "mid": device.mid,
                "dfid": effectiveDfid,
                "clienttime": nowSecStr,
                "userid": userId,
                "token": token,
                "vip_type": vipType,
                "vip_token": vipToken,
                "key": key
            ]
            if !token.isEmpty {
                query["vipType"] = vipType
                query["vipToken"] = vipToken
            }
            if freePart {
                query["is_free_part"] = "1"
                query["IsFreePart"] = "1"
            }
            query["signature"] = KugouSigner.signAndroidParams(query)

            if let r1 = try? await transport.callAdvanced(
                path: "/v5/url",
                session: session,
                query: query,
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: trackerHeaders,
                sign: false,
                includeDefaultParams: false,
                device: device,
                idempotent: true
            ) {
                if r1.isInvalidSession { sawInvalidSession = true }
                if Self.extractPlayUrl(from: r1.data) != nil { return r1 }
            }

            if let r2 = try? await transport.callAdvanced(
                path: "/v5/url",
                session: session,
                query: query,
                host: "https://tracker.kugou.com",
                method: "GET",
                headers: trackerHeaders,
                sign: false,
                includeDefaultParams: false,
                device: device,
                idempotent: true
            ) {
                if r2.isInvalidSession { sawInvalidSession = true }
                if Self.extractPlayUrl(from: r2.data) != nil { return r2 }
            }
            return nil
        }

        for item in candidates {
            try Task.checkCancellation()
            if let resp = await queryV5(hashLower: item.hash, qualityParam: item.qualityParam, freePart: false),
               let source = extractPlaybackSource(
                from: resp,
                requestedQuality: item.tier,
                resolvedHash: item.hash,
                song: song,
                cachedSpecs: cachedSpecs,
                forceFreePart: false
               ) {
                return source
            }
        }

        if let previewFallback, !previewFallback.url.isEmpty {
            return previewFallback
        }

        // Free-part preview fallback (/v5/url free_part=1 -> wwwapi.kugou.com/yy/index.php)
        let defaultHash = KugouSongParser.cleanHash(song.hash128).isEmpty
            ? primaryHash
            : KugouSongParser.cleanHash(song.hash128).lowercased()
        guard !defaultHash.isEmpty else { return nil }

        if let freeResp = await queryV5(hashLower: defaultHash, qualityParam: "128", freePart: true),
           let source = extractPlaybackSource(
            from: freeResp,
            requestedQuality: .standard,
            resolvedHash: defaultHash,
            song: song,
            cachedSpecs: cachedSpecs,
            forceFreePart: true
           ) {
            return source
        }

        if let webResp = try? await transport.callAdvanced(
            path: "/yy/index.php",
            session: nil,
            query: [
                "r": "play/getdata",
                "hash": defaultHash,
                "album_id": song.albumId.isEmpty ? "0" : song.albumId,
                "album_audio_id": String(max(0, song.albumAudioId)),
                "mid": device.mid,
                "dfid": effectiveDfid,
                "platid": "4"
            ],
            host: "https://wwwapi.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            device: device,
            idempotent: true
        ),
           let source = extractPlaybackSource(
            from: webResp,
            requestedQuality: .standard,
            resolvedHash: defaultHash,
            song: song,
            cachedSpecs: cachedSpecs,
            forceFreePart: true
           ) {
            return source
        }

        return nil
    }

    private static func normalizeStreamUrl(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        let normalized: String
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            normalized = trimmed
        } else if trimmed.hasPrefix("//") {
            normalized = "https:\(trimmed)"
        } else {
            return nil
        }
        return SecurityGuards.isSafeExternalMediaUrl(normalized) ? normalized : nil
    }

    private static func extractPlayUrl(from obj: KugouJSON) -> String? {
        if let u = normalizeStreamUrl(obj.text("url") ?? obj.text("play_url") ?? obj.text("playUrl")) { return u }
        if let arr = obj.arr("url") {
            for el in arr {
                if let u = normalizeStreamUrl(el.stringValue) { return u }
            }
        }
        for tp in obj.objects("trans_param") {
            if let u = normalizeStreamUrl(tp.text("url")) { return u }
        }
        if let tp = obj.obj("trans_param"), let u = normalizeStreamUrl(tp.text("url")) { return u }
        if let u = normalizeStreamUrl(obj.text("backup_url") ?? obj.text("backupUrl")) { return u }
        for key in ["backup_url", "backupUrl"] {
            if let arr = obj.arr(key) {
                for el in arr {
                    if let u = normalizeStreamUrl(el.stringValue) { return u }
                }
            }
        }
        return nil
    }

    private func extractPlaybackSource(
        from resp: KugouApiResponse,
        requestedQuality: AudioQuality,
        resolvedHash: String,
        song: Song,
        cachedSpecs: [AudioQuality: SongStreamSpec],
        forceFreePart: Bool
    ) -> ResolvedPlaybackSource? {
        let dataObj = resp.data.obj("data") ?? resp.data
        guard let rawUrl = Self.extractPlayUrl(from: dataObj) ?? Self.extractPlayUrl(from: resp.body) else {
            return nil
        }

        let fileSize = dataObj.int64("file_size") ?? dataObj.int64("fileSize") ?? dataObj.int64("filesize")
            ?? resp.body.int64("fileSize") ?? 0
        let bitRate = dataObj.int64("bitrate") ?? dataObj.int64("bitRate") ?? resp.body.int64("bitRate")
        let extName = dataObj.text("extname") ?? dataObj.text("extName") ?? resp.body.text("extName")
        let respDurRaw = dataObj.int64("timeLength") ?? dataObj.int64("timelength") ?? resp.body.int64("timeLength") ?? 0
        let respDurMs = (1 ... 10_000).contains(respDurRaw) ? (respDurRaw * 1000) : respDurRaw
        let effectiveDurMs = song.durationMs > 0 ? song.durationMs : respDurMs
        let respQuality = dataObj.text("quality") ?? dataObj.obj("ext_info")?.text("quality") ?? resp.body.text("quality")

        let privStatus = dataObj.number("priv_status") ?? -1
        let hasFailProcess = !(dataObj.arr("fail_process")?.isEmpty ?? true)
        let isFreePart = forceFreePart
            || dataObj.obj("ext_info")?.number("is_free_part") == 1
            || dataObj.number("is_free_part") == 1
            || dataObj.number("IsFreePart") == 1
            || privStatus == 0
            || privStatus == 5
            || hasFailProcess
            || (fileSize > 0 && fileSize < 200 * 1024)
            || (resp.body.number("status") == 2)
            || (song.durationMs >= 100_000 && respDurMs >= 1_000 && respDurMs <= 65_000 && respDurMs < song.durationMs / 2)

        let deduced = Self.deduceQuality(
            url: rawUrl,
            bitrateRaw: bitRate,
            fileSizeBytes: fileSize,
            durationMs: effectiveDurMs,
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
        case .viperAtmos, .hiRes: return [.hiRes, .lossless, .high, .standard]
        case .lossless: return [.lossless, .high, .standard]
        case .high: return [.high, .standard]
        case .standard: return [.standard, .high]
        }
    }

    private func playbackCacheKey(song: Song, quality: AudioQuality, useAccompaniment: Bool, userId: String) -> String {
        let base = song.hash.isEmpty ? song.id : song.hash.lowercased()
        return "\(userId)|\(base)|\(quality.apiValue)|\(useAccompaniment ? "acc" : "org")"
    }
}
