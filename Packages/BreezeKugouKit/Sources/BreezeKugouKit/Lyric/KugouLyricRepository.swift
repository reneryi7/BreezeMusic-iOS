import Foundation
import BreezeCore

// MARK: - Lyric Candidate

public struct KugouLyricCandidate: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let accessKey: String
    public let songName: String
    public let singerName: String
    public let durationMs: Int64
    public let score: Int
    public let fmt: String

    public init(
        id: String,
        accessKey: String,
        songName: String = "",
        singerName: String = "",
        durationMs: Int64 = 0,
        score: Int = 0,
        fmt: String = "krc"
    ) {
        self.id = id
        self.accessKey = accessKey
        self.songName = songName
        self.singerName = singerName
        self.durationMs = durationMs
        self.score = score
        self.fmt = fmt
    }
}

// MARK: - KugouLyricRepository

/// Dual-channel Kugou lyric search & KRC/LRC download repository
/// aligned with Android `LyricRepository.kt` (`lyrics.kugou.com/v1/search` + `krcs.kugou.com/search`).
public actor KugouLyricRepository {
    private static let primaryLyricHost = "https://lyrics.kugou.com"
    private static let fallbackLyricHost = "https://krcs.kugou.com"

    private let transport: KugouTransport
    private let cache: BoundedLruCache<String, LyricData>

    public init(transport: KugouTransport, cacheCapacity: Int = 128) {
        self.transport = transport
        self.cache = BoundedLruCache<String, LyricData>(maxEntries: max(16, cacheCapacity))
    }

    public func clearCache() {
        cache.removeAll()
    }

    public func cachedEntryCount() -> Int {
        cache.count
    }

    /// Searches and downloads the highest-scoring KRC/LRC lyrics for `song`.
    public func fetchLyrics(for song: Song, forceRefresh: Bool = false) async throws -> LyricData {
        let cacheKey = lyricCacheKey(for: song)
        if !forceRefresh, let cached = cache.value(forKey: cacheKey), !cached.isEmpty {
            return cached
        }

        let candidates = try await searchCandidates(for: song)
        guard !candidates.isEmpty else {
            return .empty
        }

        for candidate in candidates.prefix(3) {
            try Task.checkCancellation()
            if let downloaded = try? await downloadLyric(candidate: candidate), !downloaded.isEmpty {
                cache.put(downloaded, forKey: cacheKey)
                return downloaded
            }
        }
        return .empty
    }

    /// Dual-channel lyric candidate search (`lyrics.kugou.com/v1/search` -> fallback `krcs.kugou.com/search`).
    public func searchCandidates(for song: Song) async throws -> [KugouLyricCandidate] {
        let cleanHash = KugouSongParser.cleanHash(song.hash).isEmpty
            ? KugouSongParser.cleanHash(song.hash128)
            : KugouSongParser.cleanHash(song.hash)
        let keyword = "\(song.artist) - \(song.title)".trimmingCharacters(in: .whitespacesAndNewlines)
        let durationStr = String(max(0, song.durationMs))

        var primaryQuery: [String: String] = [
            "ver": "1",
            "man": "yes",
            "client": "mobi",
            "keyword": keyword,
            "duration": durationStr
        ]
        if !cleanHash.isEmpty {
            primaryQuery["hash"] = cleanHash
        }
        if song.albumAudioId > 0 {
            primaryQuery["album_audio_id"] = String(song.albumAudioId)
        }

        var rawCandidates: [KugouLyricCandidate] = []

        // Channel 1: lyrics.kugou.com/v1/search
        if let resp = try? await transport.callAdvanced(
            path: "/v1/search",
            query: primaryQuery,
            host: Self.primaryLyricHost,
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        ) {
            rawCandidates = parseCandidates(from: resp.body)
        }

        // Channel 2: krcs.kugou.com/search fallback
        if rawCandidates.isEmpty {
            if let resp = try? await transport.callAdvanced(
                path: "/search",
                query: primaryQuery,
                host: Self.fallbackLyricHost,
                method: "GET",
                sign: false,
                includeDefaultParams: false,
                idempotent: true
            ) {
                rawCandidates = parseCandidates(from: resp.body)
            }
        }

        // Channel 3: title-only search fallback when hash/artist mismatch yields zero hits
        if rawCandidates.isEmpty && !song.title.isEmpty {
            var fallbackQuery: [String: String] = [
                "ver": "1",
                "man": "yes",
                "client": "pc",
                "keyword": song.title,
                "duration": durationStr
            ]
            if let resp = try? await transport.callAdvanced(
                path: "/v1/search",
                query: fallbackQuery,
                host: Self.primaryLyricHost,
                method: "GET",
                sign: false,
                includeDefaultParams: false,
                idempotent: true
            ) {
                rawCandidates = parseCandidates(from: resp.body)
            }
            fallbackQuery.removeAll()
        }

        return rankCandidates(rawCandidates, for: song)
    }

    /// Downloads and decodes a specific lyric candidate (prefers KRC word-by-word, falls back to LRC).
    public func downloadLyric(candidate: KugouLyricCandidate) async throws -> LyricData {
        let formats = candidate.fmt.lowercased() == "lrc" ? ["lrc"] : ["krc", "lrc"]
        for fmt in formats {
            try Task.checkCancellation()
            let resp = try await transport.callAdvanced(
                path: "/download",
                query: [
                    "ver": "1",
                    "client": "pc",
                    "id": candidate.id,
                    "accesskey": candidate.accessKey,
                    "fmt": fmt,
                    "charset": "utf8"
                ],
                host: Self.primaryLyricHost,
                method: "GET",
                sign: false,
                includeDefaultParams: false,
                idempotent: true
            )
            guard let content = resp.body.text("content") ?? resp.data.text("content"), !content.isEmpty else {
                continue
            }
            let parsed = KrcDecoder.parseAuto(text: content)
            if !parsed.isEmpty {
                return parsed
            }
        }
        return .empty
    }

    // MARK: - Private Helpers

    private func lyricCacheKey(for song: Song) -> String {
        let h = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !h.isEmpty { return "h:\(h)" }
        return "t:\(song.artist.lowercased())|\(song.title.lowercased())"
    }

    private func parseCandidates(from root: KugouJSON) -> [KugouLyricCandidate] {
        let list = root.objects("candidates") + (root.obj("data")?.objects("candidates") ?? [])
        var out: [KugouLyricCandidate] = []
        var seen = Set<String>()
        for obj in list {
            guard let id = obj.text("id"), let accessKey = obj.text("accesskey"), !id.isEmpty, !accessKey.isEmpty else {
                continue
            }
            let key = "\(id)|\(accessKey)"
            guard seen.insert(key).inserted else { continue }
            out.append(
                KugouLyricCandidate(
                    id: id,
                    accessKey: accessKey,
                    songName: obj.text("song") ?? obj.text("songname") ?? "",
                    singerName: obj.text("singer") ?? obj.text("singername") ?? "",
                    durationMs: obj.int64("duration") ?? 0,
                    score: obj.number("score") ?? 0,
                    fmt: obj.text("fmt") ?? (obj.number("krctype") == 2 ? "krc" : "krc")
                )
            )
        }
        return out
    }

    private func rankCandidates(_ candidates: [KugouLyricCandidate], for song: Song) -> [KugouLyricCandidate] {
        let targetTitle = KugouSongParser.extractBaseSongTitle(song.title)
        let targetArtist = KugouSongParser.normalizeSearchToken(song.artist)

        return candidates.sorted { lhs, rhs in
            score(lhs, targetTitle: targetTitle, targetArtist: targetArtist, targetDurationMs: song.durationMs)
                > score(rhs, targetTitle: targetTitle, targetArtist: targetArtist, targetDurationMs: song.durationMs)
        }
    }

    private func score(
        _ c: KugouLyricCandidate,
        targetTitle: String,
        targetArtist: String,
        targetDurationMs: Int64
    ) -> Int {
        var pts = c.score
        if c.fmt.lowercased() == "krc" { pts += 30 }
        let cTitle = KugouSongParser.extractBaseSongTitle(c.songName)
        if !targetTitle.isEmpty && cTitle == targetTitle { pts += 25 }
        let cArtist = KugouSongParser.normalizeSearchToken(c.singerName)
        if !targetArtist.isEmpty && !cArtist.isEmpty && (cArtist.contains(targetArtist) || targetArtist.contains(cArtist)) {
            pts += 15
        }
        if targetDurationMs > 0 && c.durationMs > 0 {
            let diff = abs(targetDurationMs - c.durationMs)
            if diff <= 2_000 { pts += 20 }
            else if diff <= 5_000 { pts += 8 }
            else if diff > 25_000 { pts -= 25 }
        }
        return pts
    }
}
