import Foundation
import BreezeCore

// MARK: - Audio Match Models

public struct AudioMatchCandidate: Codable, Hashable, Identifiable, Sendable {
    public let song: Song
    public let confidencePercent: Int
    public let rawDist: Float
    public let versionSuffix: String
    public let hitScore: Int

    public var id: String {
        song.hash.isEmpty ? "\(song.id)_\(versionSuffix)" : song.hash.lowercased()
    }

    public init(
        song: Song,
        confidencePercent: Int = 0,
        rawDist: Float = 0,
        versionSuffix: String = "",
        hitScore: Int = 0
    ) {
        self.song = song
        self.confidencePercent = confidencePercent
        self.rawDist = rawDist
        self.versionSuffix = versionSuffix
        self.hitScore = hitScore
    }
}

public struct AudioMatchResponse: Codable, Hashable, Sendable {
    public let candidates: [AudioMatchCandidate]
    public let serverTimeMs: Int
    public let pcmSeconds: Int

    public init(
        candidates: [AudioMatchCandidate] = [],
        serverTimeMs: Int = 0,
        pcmSeconds: Int = 0
    ) {
        self.candidates = candidates
        self.serverTimeMs = serverTimeMs
        self.pcmSeconds = pcmSeconds
    }
}

// MARK: - KugouAudioMatchRepository

/// Zero-login client-side acoustic fingerprint recognition repository ported 100% from `KugouAudioMatchApi.kt`:
/// - Direct `POST /fingerprint.service/v1/music_trackid_mulit` with 8kHz / Mono / 16-bit Signed LE raw PCM (`application/octet-stream`);
/// - Supports progressive streaming segments sharing the same `fpid`;
/// - Acoustic hit-count false-positive gate (`MIN_VALID_TOTAL_HIT=32`, `MIN_VALID_FP_HIT=12`, `MIN_VALID_PEAK_HIT=22`)
///   and calibrated acoustic confidence curve;
/// - Automatic missing-hash search fallback (top 3 candidates) + batch `privilege_lite` enrichment.
public actor KugouAudioMatchRepository {
    public static let minValidTotalHit = 32
    public static let minValidFpHit = 12
    public static let minValidPeakHit = 22
    public static let minPcmBytes = 8_000

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let catalogRepo: KugouSearchAndCatalogRepository

    public init(
        transport: KugouTransport,
        sessionManager: KugouSessionManager,
        catalogRepo: KugouSearchAndCatalogRepository
    ) {
        self.transport = transport
        self.sessionManager = sessionManager
        self.catalogRepo = catalogRepo
    }

    /// Submits 8kHz/Mono/Int16-LE PCM bytes for acoustic fingerprint matching (works without login).
    public func recognizeAudioPcm(
        _ pcmData: Data,
        fpid: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        enrichMetadata: Bool = true
    ) async throws -> AudioMatchResponse {
        try Task.checkCancellation()
        guard pcmData.count >= Self.minPcmBytes else {
            return AudioMatchResponse()
        }

        let session = await sessionManager.context()?.session
        let useId = (session?.userId.isEmpty == false) ? session!.userId : "0"
        let query: [String: String] = [
            "fpid": String(fpid),
            "area_code": "1",
            "include_unpublish": "1",
            "useid": useId,
            "multi_result": "1"
        ]

        let rawResponse = try await transport.requestBinaryBytes(
            path: "/fingerprint.service/v1/music_trackid_mulit",
            session: session,
            query: query,
            rawBodyBytes: pcmData,
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: [
                "Content-Type": "application/octet-stream",
                "User-Agent": "KuGou/11490 (Android)"
            ],
            sign: true,
            includeDefaultParams: true
        )

        let rawText = String(decoding: rawResponse, as: UTF8.self)
        let parsed = try Self.parseAudioMatchResponseJson(rawText)
        guard !parsed.candidates.isEmpty, enrichMetadata else {
            return parsed
        }

        // 1. Hydrate top 3 candidates lacking a playable hash via lightweight song search fallback
        var hydrated = parsed.candidates
        for idx in 0 ..< min(3, hydrated.count) {
            try Task.checkCancellation()
            let cand = hydrated[idx]
            let s = cand.song
            let hasHash = KugouSongParser.isValidHash(s.hash)
                || KugouSongParser.isValidHash(s.hash128)
                || KugouSongParser.isValidHash(s.hash320)
                || KugouSongParser.isValidHash(s.hashFlac)
            if hasHash { continue }

            let kw = "\(s.title) \(s.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
            if let searched = try? await catalogRepo.searchSongs(keyword: kw, page: 1, pageSize: 5).songs,
               let matched = searched.first(where: { $0.title.localizedCaseInsensitiveContains(s.title) }) ?? searched.first {
                var patched = matched
                if patched.coverUrl.isEmpty { patched.coverUrl = s.coverUrl }
                if patched.album.isEmpty { patched.album = s.album }
                hydrated[idx] = AudioMatchCandidate(
                    song: patched,
                    confidencePercent: cand.confidencePercent,
                    rawDist: cand.rawDist,
                    versionSuffix: cand.versionSuffix,
                    hitScore: cand.hitScore
                )
            }
        }

        // 2. Batch privilege_lite enrichment for HQ / SQ / Hi-Res hashes & high-res covers
        let enrichedSongs = await catalogRepo.enrichSongsPrivilegeLite(hydrated.map(\.song))
        let finalCandidates: [AudioMatchCandidate]
        if enrichedSongs.count == hydrated.count {
            finalCandidates = hydrated.enumerated().map { idx, c in
                AudioMatchCandidate(
                    song: enrichedSongs[idx],
                    confidencePercent: c.confidencePercent,
                    rawDist: c.rawDist,
                    versionSuffix: c.versionSuffix,
                    hitScore: c.hitScore
                )
            }
        } else {
            finalCandidates = hydrated
        }

        return AudioMatchResponse(
            candidates: finalCandidates,
            serverTimeMs: parsed.serverTimeMs,
            pcmSeconds: parsed.pcmSeconds
        )
    }

    // MARK: - Pure Static Parsers & Confidence Curve (Testable Offline)

    public static func computeAcousticHitConfidence(fpHit: Int, peakHit: Int, totalHit: Int) -> Int {
        let strength: Double = (fpHit > 0 || peakHit > 0)
            ? (Double(fpHit) * 1.4 + Double(peakHit) * 0.6)
            : (Double(totalHit) * 0.85)
        guard strength > 0 else { return 0 }
        let normalized = strength / (strength + 52.0)
        return min(max(Int((28.0 + normalized * 82.0).rounded()), 35), 99)
    }

    public static func parseAudioMatchResponseJson(_ rawJson: String) throws -> AudioMatchResponse {
        let trimmed = rawJson.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return AudioMatchResponse() }
        guard let root = KugouJSON.parse(string: trimmed), case .object = root else {
            throw KugouApiError(message: "听歌识曲响应解析失败")
        }

        let status = root.number("status") ?? 0
        let errorCode = root.number("error_code") ?? root.number("errcode") ?? 0
        let serverTimeMs = root.number("server_time") ?? 0
        let pcmSeconds = root.number("pcm_second") ?? 0

        if status != 1 && errorCode != 0 {
            let msg = root.text("error") ?? root.text("errmsg") ?? root.text("msg")
                ?? "听歌识曲服务暂时不可用（错误码 \(errorCode)）"
            throw KugouApiError(code: errorCode, message: msg)
        }

        // Key protocol quirk: server returns `"data": {}` (object) on no match, `"data": [...]` (array) on hit
        guard let dataArr = root.arr("data") else {
            return AudioMatchResponse(candidates: [], serverTimeMs: serverTimeMs, pcmSeconds: pcmSeconds)
        }

        var rawCandidates: [AudioMatchCandidate] = []
        for el in dataArr {
            if let cand = parseAudioMatchItem(el) {
                rawCandidates.append(cand)
            }
        }

        let sorted = rawCandidates.sorted { lhs, rhs in
            if lhs.confidencePercent != rhs.confidencePercent { return lhs.confidencePercent > rhs.confidencePercent }
            return lhs.hitScore > rhs.hitScore
        }

        var deduped: [AudioMatchCandidate] = []
        var seen = Set<String>()
        for cand in sorted {
            let key = cand.song.hash.isEmpty
                ? "\(cand.song.title.lowercased())|\(cand.song.artist.lowercased())|\(cand.versionSuffix.lowercased())"
                : cand.song.hash.lowercased()
            if seen.insert(key).inserted {
                deduped.append(cand)
            }
        }

        return AudioMatchResponse(
            candidates: deduped,
            serverTimeMs: serverTimeMs,
            pcmSeconds: pcmSeconds
        )
    }

    public static func parseAudioMatchItem(_ item: KugouJSON) -> AudioMatchCandidate? {
        guard var map = item.objectValue else { return nil }
        let rawName = (item.text("songname") ?? item.text("song_name") ?? item.text("audio_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = (item.text("songNameSuffix") ?? item.text("song_name_suffix") ?? item.text("suffix") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawArtist = (item.text("singername") ?? item.text("singer_name") ?? item.text("author_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawName.isEmpty || !rawArtist.isEmpty else { return nil }

        let rawDist = Float(item.double("dist") ?? item.double("score") ?? item.double("similary") ?? 0.0)
        let fpHit = item.number("FpHit") ?? item.number("fp_hit") ?? 0
        let peakHit = item.number("PeakHit") ?? item.number("peak_hit") ?? 0
        let totalHit = item.number("hit") ?? (fpHit + peakHit)
        let source = (item.text("source") ?? "").lowercased()
        let hasAcousticCounters = item.has("hit") || item.has("FpHit") || item.has("fp_hit") || item.has("PeakHit") || item.has("peak_hit")
        let hasExplicitScore = item.has("dist") || item.has("score") || item.has("similary")

        // False-positive acoustic gate
        if rawDist <= 0 {
            if hasAcousticCounters {
                let passes = totalHit >= minValidTotalHit && (fpHit >= minValidFpHit || peakHit >= minValidPeakHit)
                if !passes { return nil }
            } else if hasExplicitScore || source == "related" {
                return nil
            }
        }

        if map["timelength"] == nil {
            if let t128 = map["timelength_128"] { map["timelength"] = t128 }
            else if let t320 = map["timelength_320"] { map["timelength"] = t320 }
        }
        if let firstAlbum = item.arr("album")?.first ?? item.obj("album_info") {
            if map["album_name"] == nil, let an = firstAlbum.text("albumname") ?? firstAlbum.text("album_name") ?? firstAlbum.text("name") {
                map["album_name"] = .string(an)
            }
            if map["album_id"] == nil, let aid = firstAlbum.text("albumid") ?? firstAlbum.text("album_id") ?? firstAlbum.text("id"), aid != "0" {
                map["album_id"] = .string(aid)
            }
            if map["union_cover"] == nil && map["sizable_cover"] == nil,
               let cov = firstAlbum.text("sizable_cover") ?? firstAlbum.text("union_cover") ?? firstAlbum.text("img") {
                map["union_cover"] = .string(cov)
            }
        }
        if !rawName.isEmpty && !suffix.isEmpty && !rawName.localizedCaseInsensitiveContains(suffix) {
            let formatted = (suffix.hasPrefix("(") || suffix.hasPrefix("（")) ? suffix : "(\(suffix))"
            map["songname"] = .string("\(rawName) \(formatted)")
        }

        let parsedSong = KugouSongParser.parseSong(.object(map))
        guard !parsedSong.title.isEmpty, parsedSong.title != "未知歌曲" else { return nil }

        let confidence: Int
        if rawDist > 0 && rawDist <= 1.0 {
            confidence = min(max(Int((rawDist * 100.0).rounded()), 1), 100)
        } else if rawDist > 1.0 {
            confidence = min(max(Int(rawDist.rounded()), 1), 100)
        } else if totalHit > 0 || fpHit > 0 || peakHit > 0 {
            confidence = computeAcousticHitConfidence(fpHit: fpHit, peakHit: peakHit, totalHit: totalHit)
        } else {
            confidence = 0
        }

        return AudioMatchCandidate(
            song: parsedSong,
            confidencePercent: confidence,
            rawDist: rawDist,
            versionSuffix: suffix,
            hitScore: totalHit
        )
    }
}
