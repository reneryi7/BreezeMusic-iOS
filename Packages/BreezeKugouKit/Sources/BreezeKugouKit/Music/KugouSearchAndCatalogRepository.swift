import Foundation
import BreezeCore

// MARK: - PlaylistTrackReuseIndex (O(1) Incremental Metadata Reuse for Large Playlists)

/// Incremental track metadata reuse index matching Android `PlaylistTrackReuseIndex`:
/// avoids re-calling `/v2/get_res_privilege/lite` & `/kmr/v2/albums` for unchanged tracks during large playlist sync.
public struct PlaylistTrackReuseIndex: Sendable {
    public static let empty = PlaylistTrackReuseIndex(byFileId: [:], byHash: [:])

    private let byFileId: [Int64: Song]
    private let byHash: [String: [Song]]

    public var isEmpty: Bool { byFileId.isEmpty && byHash.isEmpty }

    public static func isReusableEnrichedTrack(_ song: Song) -> Bool {
        guard !song.availableQualities.isEmpty else { return false }
        guard !song.hash128.isEmpty || !song.hash.isEmpty else { return false }
        return song.copyrightUnavailable
            || song.fileSizeByte > 0
            || song.fileSize128 > 0
            || song.fileSize320 > 0
            || song.fileSizeFlac > 0
            || !song.hash320.isEmpty
            || !song.hashFlac.isEmpty
            || !song.hashHiRes.isEmpty
            || !song.album.isEmpty
    }

    public static func fromTracks(_ existingTracks: [Song]) -> PlaylistTrackReuseIndex {
        guard !existingTracks.isEmpty else { return .empty }
        var byFid: [Int64: Song] = [:]
        var byH: [String: [Song]] = [:]
        byFid.reserveCapacity(existingTracks.count)
        byH.reserveCapacity(existingTracks.count * 2)

        for song in existingTracks where isReusableEnrichedTrack(song) {
            if song.fileId > 0 && byFid[song.fileId] == nil {
                byFid[song.fileId] = song
            }
            for rawKey in [song.hash128, song.mp3Hash128, song.hash, song.hash320, song.hashFlac, song.hashHiRes] {
                let clean = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if clean.count >= 16 {
                    var bucket = byH[clean] ?? []
                    if bucket.count < 4 && !bucket.contains(where: { $0.id == song.id && $0.fileId == song.fileId }) {
                        bucket.append(song)
                        byH[clean] = bucket
                    }
                }
            }
        }
        return (byFid.isEmpty && byH.isEmpty) ? .empty : PlaylistTrackReuseIndex(byFileId: byFid, byHash: byH)
    }

    public func findReusableMatch(for raw: Song) -> Song? {
        guard !isEmpty else { return nil }
        let rawHashes = knownHashes(raw)
        if raw.fileId > 0, let cached = byFileId[raw.fileId], isAlbumCompatible(raw, cached) {
            let cachedHashes = knownHashes(cached)
            let identityOk = rawHashes.isEmpty
                || !rawHashes.isDisjoint(with: cachedHashes)
                || (raw.albumAudioId > 0 && raw.albumAudioId == cached.albumAudioId)
                || (!raw.title.isEmpty && raw.title.caseInsensitiveCompare(cached.title) == .orderedSame)
            if identityOk { return cached }
        }
        for h in rawHashes {
            if let candidates = byHash[h] {
                for cand in candidates where isAlbumCompatible(raw, cand) {
                    return cand
                }
            }
        }
        return nil
    }

    public func merge(raw: Song, cached: Song) -> Song {
        var copy = cached
        if !raw.id.isEmpty { copy.id = raw.id }
        if !raw.title.isEmpty && raw.title != "未知歌曲" { copy.title = raw.title }
        if !raw.artist.isEmpty && raw.artist != "未知歌手" { copy.artist = raw.artist }
        if !raw.artistId.isEmpty { copy.artistId = raw.artistId }
        if copy.album.isEmpty { copy.album = raw.album }
        if !raw.albumId.isEmpty && raw.albumId != "0" { copy.albumId = raw.albumId }
        if copy.coverUrl.isEmpty { copy.coverUrl = raw.coverUrl }
        if raw.durationMs > 0 { copy.durationMs = raw.durationMs }
        if raw.albumAudioId > 0 { copy.albumAudioId = raw.albumAudioId }
        if raw.audioId > 0 { copy.audioId = raw.audioId }
        if !raw.mixSongId.isEmpty { copy.mixSongId = raw.mixSongId }
        if raw.fileId > 0 { copy.fileId = raw.fileId }
        if raw.addTimeSec > 0 { copy.addTimeSec = raw.addTimeSec }
        copy.cloudSortOrder = raw.cloudSortOrder
        if copy.hash.isEmpty { copy.hash = raw.hash }
        if copy.hash128.isEmpty { copy.hash128 = raw.hash128.isEmpty ? raw.hash : raw.hash128 }
        return copy
    }

    private func knownHashes(_ song: Song) -> Set<String> {
        var set = Set<String>()
        for raw in [song.hash, song.hash128, song.mp3Hash128, song.hash320, song.hashFlac, song.hashHiRes] {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if clean.count >= 16 { set.insert(clean) }
        }
        return set
    }

    private func isAlbumCompatible(_ raw: Song, _ cached: Song) -> Bool {
        if raw.albumAudioId > 0 && cached.albumAudioId > 0 && raw.albumAudioId != cached.albumAudioId {
            return false
        }
        let rAid = raw.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cAid = cached.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rAid.isEmpty && rAid != "0" && !cAid.isEmpty && cAid != "0" && rAid != cAid {
            return false
        }
        return true
    }
}

// MARK: - KugouSearchAndCatalogRepository

/// Search, catalog browsing, metadata enrichment, and version-folding engine aligned 1:1 with:
/// - `MusicRepoSearchApi.kt` & `KugouSearchVersionAndLyricApi.kt`
/// - `MusicRepoCatalogApi.kt` & `MusicRepoMetadataEnricher.kt`
public actor KugouSearchAndCatalogRepository {
    private static let maxPrivilegeCacheEntries = 5_000

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let playbackResolver: KugouPlaybackResolver

    private var albumNameCache: [String: String] = [:]
    private var albumPublishDateCache: [String: String] = [:]
    private var albumCompanyCache: [String: String] = [:]
    private var albumLanguageCache: [String: String] = [:]

    // 5,000-entry bounded cache of primary request hash -> privilege_lite object (NEVER polluted by relate_goods)
    private var privilegeLiteObjCache: [String: KugouJSON] = [:]
    private var privilegeLiteCacheOrder: [String] = []

    public init(
        transport: KugouTransport,
        sessionManager: KugouSessionManager,
        playbackResolver: KugouPlaybackResolver
    ) {
        self.transport = transport
        self.sessionManager = sessionManager
        self.playbackResolver = playbackResolver
    }

    // MARK: - Song Search & Complex Search (Official Original Priority + Delisted Purge)

    public func searchSongs(keyword: String, page: Int = 1, pageSize: Int = 50) async throws -> SearchResult {
        let cleanKw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKw.isEmpty else { return SearchResult(songs: [], total: 0, page: page, pageSize: pageSize) }
        let session = await sessionManager.context()?.session

        let resp = try await transport.callAdvanced(
            path: "/v3/search/song",
            session: session,
            query: [
                "keyword": cleanKw,
                "page": String(max(1, page)),
                "pagesize": String(min(max(pageSize, 10), 100)),
                "platform": "AndroidFilter",
                "iscorrection": "1",
                "privilege_filter": "0",
                "filter": "10",
                "area_code": "1"
            ],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            headers: ["x-router": "complexsearch.kugou.com", "kg-tid": "1"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )

        let rawSongs = KugouSongParser.parseSongs(resp.data)
        let total = resp.data.number("total") ?? rawSongs.count
        let cleanSongs = rawSongs.filter(\.hasCopyright)
        var ranked = Self.rankSearchSongsOriginalFirst(cleanSongs, keyword: cleanKw)
        if page == 1 {
            let normKw = KugouSongParser.normalizeSearchToken(cleanKw)
            let exactHits = ranked.prefix(8).filter {
                KugouSongParser.normalizeSearchToken($0.title) == normKw || KugouSongParser.extractBaseSongTitle($0.title) == normKw
            }.count
            ranked = await fuseLyricSearchIntoSongs(
                keyword: cleanKw,
                primarySongs: ranked,
                songTitleExactHits: exactHits,
                hasDirectArtistHit: false
            )
        }
        return SearchResult(songs: ranked, total: max(total, ranked.count), page: page, pageSize: pageSize)
    }

    /// Official-original-first ranking heuristic prioritizing exact title + studio original recordings over Live/Cover/DJ/Remix.
    public static func rankSearchSongsOriginalFirst(_ songs: [Song], keyword: String) -> [Song] {
        let normKw = KugouSongParser.normalizeSearchToken(keyword)
        guard !normKw.isEmpty, songs.count > 1 else { return songs }

        let scored = songs.enumerated().map { idx, song -> (song: Song, score: Int, idx: Int) in
            var sc = max(0, 40 - idx)
            let normTitle = KugouSongParser.normalizeSearchToken(song.title)
            let baseTitle = KugouSongParser.extractBaseSongTitle(song.title)
            let artistVariants = KugouSongParser.extractArtistNameVariants(song.artist)

            if normTitle == normKw || baseTitle == normKw { sc += 120 }
            else if baseTitle.hasPrefix(normKw) { sc += 60 }
            else if normTitle.contains(normKw) { sc += 30 }

            if artistVariants.contains(normKw) { sc += 50 }
            if song.isOriginal || song.versionTag == "原唱" { sc += 90 }
            if song.isHiRes { sc += 12 } else if song.isLossless { sc += 8 }
            if song.heatLevel > 0 { sc += min(song.heatLevel / 5, 25) }

            // Demote derivative variants unless the user explicitly searched for them
            let kwLower = keyword.lowercased()
            if KugouSongParser.isAccompanimentSong(song) && !kwLower.contains("伴奏") { sc -= 110 }
            if KugouSongParser.isCoverOrRemixSong(song) && !kwLower.contains("dj") && !kwLower.contains("翻唱") && !kwLower.contains("remix") {
                sc -= 95
            }
            if KugouSongParser.isLiveVersionSong(song) && !kwLower.contains("live") && !kwLower.contains("现场") {
                sc -= 45
            }
            return (song, sc, idx)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.idx < rhs.idx
            }
            .map(\.song)
    }

    // MARK: - O(N) Exact Version Folding With Strict Artist Boundary & Live/Cover Isolation

    /// Groups alternate studio/accompaniment versions under the same original artist in O(N) time (aligned 1:1 with Android `groupSearchSongsWithInlineVersions`):
    /// - Live / Cover / Remix tracks stay independent (NEVER collapsed into studio originals);
    /// - Single-artist fast-path compares valid `artistId` first, then variant sets;
    /// - Multi-artist collaborations require exact equal singer counts and bidirectional variant-set coverage;
    /// - Studio vocal original is always promoted above accompaniment / non-original variants.
    public static func groupSongsByOriginalVersion(_ songs: [Song]) -> [SearchSongVersionGroup] {
        guard !songs.isEmpty else { return [] }
        var primaries: [Song] = []
        var subVersions: [[Song]] = []
        var bucketsByBaseTitle: [String: [Int]] = [:]
        primaries.reserveCapacity(songs.count)
        subVersions.reserveCapacity(songs.count)

        for song in songs where song.hasCopyright {
            if KugouSongParser.isLiveVersionSong(song) || KugouSongParser.isCoverOrRemixSong(song) {
                primaries.append(song)
                subVersions.append([])
                continue
            }
            let baseTitle = KugouSongParser.extractBaseSongTitle(song.title)
            var matchedIdx: Int? = nil
            if !baseTitle.isEmpty, let indices = bucketsByBaseTitle[baseTitle] {
                for bIdx in indices {
                    if isSameOriginalArtist(primaries[bIdx], song) {
                        matchedIdx = bIdx
                        break
                    }
                }
            }

            if let idx = matchedIdx {
                let currentPrimary = primaries[idx]
                let songIsAcc = KugouSongParser.isAccompanimentSong(song)
                let primaryIsAcc = KugouSongParser.isAccompanimentSong(currentPrimary)
                let shouldPromote = (primaryIsAcc && !songIsAcc)
                    || (song.isOriginal && !currentPrimary.isOriginal && !songIsAcc)
                    || (!songIsAcc && !primaryIsAcc && versionCanonicalWeight(song) > versionCanonicalWeight(currentPrimary))

                if shouldPromote {
                    if isEligibleSameBucketVersion(primary: song, candidate: currentPrimary, candidateIsAcc: primaryIsAcc) {
                        let decoratedOld = decorateSubVersionDisplayTag(primary: song, candidate: currentPrimary)
                        var updatedSubs: [Song] = []
                        var seenKeys = Set<String>()
                        let oldKey = (decoratedOld.hash.isEmpty ? decoratedOld.id : decoratedOld.hash).lowercased()
                        if seenKeys.insert(oldKey).inserted { updatedSubs.append(decoratedOld) }
                        for sub in subVersions[idx] {
                            let dec = decorateSubVersionDisplayTag(primary: song, candidate: sub)
                            let k = (dec.hash.isEmpty ? dec.id : dec.hash).lowercased()
                            if seenKeys.insert(k).inserted { updatedSubs.append(dec) }
                        }
                        primaries[idx] = song
                        subVersions[idx] = updatedSubs
                    }
                } else if isEligibleSameBucketVersion(primary: currentPrimary, candidate: song, candidateIsAcc: songIsAcc) {
                    let decorated = decorateSubVersionDisplayTag(primary: currentPrimary, candidate: song)
                    let existingHashes = Set(subVersions[idx].flatMap(\.allLowercaseHashes))
                    if decorated.allLowercaseHashes.isDisjoint(with: existingHashes) {
                        subVersions[idx].append(decorated)
                    }
                }
            } else {
                let newIdx = primaries.count
                primaries.append(song)
                subVersions.append([])
                if !baseTitle.isEmpty {
                    bucketsByBaseTitle[baseTitle, default: []].append(newIdx)
                }
            }
        }

        return primaries.indices.map { i in
            SearchSongVersionGroup(primary: primaries[i], versions: subVersions[i])
        }
    }

    public static func isSameOriginalArtist(_ primary: Song, _ candidate: Song) -> Bool {
        let pRaw = primary.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cRaw = candidate.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pRaw.isEmpty, !cRaw.isEmpty, pRaw != "未知歌手", pRaw != "群星", cRaw != "未知歌手", cRaw != "群星" else {
            return false
        }
        let pSingers = KugouSongParser.splitArtists(pRaw).filter { $0 != "未知歌手" && $0 != "群星" }
        let cSingers = KugouSongParser.splitArtists(cRaw).filter { $0 != "未知歌手" && $0 != "群星" }
        guard !pSingers.isEmpty, !cSingers.isEmpty, pSingers.count == cSingers.count else { return false }

        if pSingers.count == 1 {
            let pId = primary.artistId.trimmingCharacters(in: .whitespacesAndNewlines)
            let cId = candidate.artistId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pId.isEmpty && pId != "0" && !cId.isEmpty && cId != "0" {
                return pId == cId
            }
            if pRaw.caseInsensitiveCompare(cRaw) == .orderedSame { return true }
            let pVars = KugouSongParser.extractArtistNameVariants(pRaw)
            let cVars = KugouSongParser.extractArtistNameVariants(cRaw)
            return !pVars.isEmpty && !cVars.isEmpty && !cVars.isDisjoint(with: pVars)
        }

        let pSets = pSingers.map { KugouSongParser.extractArtistNameVariants($0) }
        let cSets = cSingers.map { KugouSongParser.extractArtistNameVariants($0) }
        if pSets.contains(where: \.isEmpty) || cSets.contains(where: \.isEmpty) {
            return Set(pSingers.map { $0.lowercased() }) == Set(cSingers.map { $0.lowercased() })
        }
        let allCandMatched = cSets.allSatisfy { cSet in pSets.contains { !cSet.isDisjoint(with: $0) } }
        let allPrimMatched = pSets.allSatisfy { pSet in cSets.contains { !pSet.isDisjoint(with: $0) } }
        return allCandMatched && allPrimMatched
    }

    private static func isEligibleSameBucketVersion(primary: Song, candidate: Song, candidateIsAcc: Bool) -> Bool {
        if !primary.allLowercaseHashes.isDisjoint(with: candidate.allLowercaseHashes) { return false }
        if primary.albumAudioId > 0 && candidate.albumAudioId > 0 && primary.albumAudioId == candidate.albumAudioId && !candidateIsAcc {
            return false
        }
        return true
    }

    private static func decorateSubVersionDisplayTag(primary: Song, candidate: Song) -> Song {
        var copy = candidate
        if copy.versionTag.isEmpty {
            if KugouSongParser.isAccompanimentSong(candidate) {
                copy.versionTag = "伴奏"
            } else if !candidate.album.isEmpty && candidate.album.caseInsensitiveCompare(primary.album) != .orderedSame {
                copy.versionTag = "专辑版"
            } else if candidate.isHiRes && !primary.isHiRes {
                copy.versionTag = "Hi-Res 母带"
            } else {
                copy.versionTag = "其他版本"
            }
        }
        return copy
    }

    private static func versionCanonicalWeight(_ song: Song) -> Int {
        var w = 0
        if song.isOriginal || song.versionTag == "原唱" { w += 100 }
        if !KugouSongParser.isLiveVersionSong(song) { w += 30 }
        if !KugouSongParser.isCoverOrRemixSong(song) { w += 40 }
        if !KugouSongParser.isAccompanimentSong(song) { w += 50 }
        if song.isHiRes { w += 6 } else if song.isLossless { w += 4 }
        return w
    }

    /// Fetches official related same-singer studio/accompaniment versions via `GET /v3/album_audio/related`
    /// (`listkmrp3cdnretry.kugou.com`, `appid=1005`, `signatureStandard`).
    public func fetchSameSingerSongVersionsForSearch(
        song: Song,
        existingVersions: [Song] = [],
        pageSize: Int = 25
    ) async -> [Song] {
        let mixId: Int64 = {
            if song.albumAudioId > 0 { return song.albumAudioId }
            if song.audioId > 0 { return song.audioId }
            return Int64(song.mixSongId) ?? 0
        }()
        var candidates = existingVersions
        if mixId > 0 {
            var params: [String: String] = [
                "album_audio_id": String(mixId),
                "appid": "1005",
                "area_code": "1",
                "clientver": "12329",
                "page": "1",
                "pagesize": String(min(max(pageSize, 1), 40)),
                "show_input": "1",
                "show_type": "0",
                "sort": "1",
                "type": "0",
                "version": "1"
            ]
            params["signature"] = KugouSigner.signatureStandard(params)
            if let resp = try? await transport.callAdvanced(
                path: "/v3/album_audio/related",
                session: await sessionManager.context()?.session,
                query: params,
                host: "https://listkmrp3cdnretry.kugou.com",
                method: "GET",
                sign: false,
                includeDefaultParams: false,
                idempotent: true
            ) {
                candidates.append(contentsOf: KugouSongParser.parseSongs(resp.data))
            }
        }

        let basePrimary = KugouSongParser.extractBaseSongTitle(song.title)
        func isEligible(_ cand: Song) -> Bool {
            guard cand.hasCopyright else { return false }
            guard !KugouSongParser.isLiveVersionSong(cand), !KugouSongParser.isCoverOrRemixSong(cand) else { return false }
            let bc = KugouSongParser.extractBaseSongTitle(cand.title)
            guard !basePrimary.isEmpty && basePrimary == bc else { return false }
            guard Self.isSameOriginalArtist(song, cand) else { return false }
            return Self.isEligibleSameBucketVersion(primary: song, candidate: cand, candidateIsAcc: KugouSongParser.isAccompanimentSong(cand))
        }

        let preFiltered = KugouSongParser.deduplicateSongs(candidates.filter(isEligible))
        guard !preFiltered.isEmpty else { return [] }
        let enriched = await enrichSongsPrivilegeLite(preFiltered)
        var seenHashes = song.allLowercaseHashes
        var out: [Song] = []
        for item in enriched where isEligible(item) {
            let itemHashes = item.allLowercaseHashes
            if !itemHashes.isEmpty && !itemHashes.isDisjoint(with: seenHashes) { continue }
            seenHashes.formUnion(itemHashes)
            out.append(Self.decorateSubVersionDisplayTag(primary: song, candidate: item))
        }
        return out
    }

    // MARK: - Complex Search, Dual-Engine Lyric Search (`/v1/search/lyric` + `/v3/search/mixed`), Hot & Suggest

    public func searchComplex(keyword: String) async throws -> ComplexSearchResult {
        let cleanKw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKw.isEmpty else { return ComplexSearchResult() }
        let normKw = KugouSongParser.normalizeSearchToken(cleanKw)

        async let songsRes = (try? searchSongs(keyword: cleanKw, page: 1, pageSize: 50)) ?? SearchResult()
        async let artistsRes = (try? searchArtists(keyword: cleanKw, page: 1, pageSize: 10, allowSongFallback: false)) ?? []
        async let albumsRes = (try? searchAlbums(keyword: cleanKw, page: 1, pageSize: 15)) ?? []
        async let playlistsRes = (try? searchPlaylists(keyword: cleanKw, page: 1, pageSize: 15)) ?? []

        let (sRes, rawArtists, rawAlbums, rawPlaylists) = await (songsRes, artistsRes, albumsRes, playlistsRes)
        let exactArtist = rawArtists.first { KugouSongParser.extractArtistNameVariants($0.name).contains(normKw) }
        let exactAlbum = rawAlbums.first {
            let n = KugouSongParser.normalizeSearchToken($0.name)
            return n == normKw || KugouSongParser.extractBaseAlbumName($0.name) == normKw
        }

        let intent: SearchIntent
        if exactArtist != nil {
            intent = .artist
        } else if exactAlbum != nil && !sRes.songs.prefix(5).contains(where: { KugouSongParser.extractBaseSongTitle($0.title) == normKw }) {
            intent = .album
        } else if cleanKw.contains("歌单") {
            intent = .playlist
        } else {
            intent = .song
        }

        var rankedSongs = sRes.songs
        if intent == .song && exactArtist == nil {
            let exactTitleHits = rankedSongs.prefix(8).filter {
                KugouSongParser.normalizeSearchToken($0.title) == normKw || KugouSongParser.extractBaseSongTitle($0.title) == normKw
            }.count
            rankedSongs = await fuseLyricSearchIntoSongs(
                keyword: cleanKw,
                primarySongs: rankedSongs,
                songTitleExactHits: exactTitleHits,
                hasDirectArtistHit: false
            )
        }

        return ComplexSearchResult(
            songs: rankedSongs,
            albums: rawAlbums,
            playlists: rawPlaylists,
            artists: exactArtist.map { [$0] } ?? Array(rawArtists.prefix(3)),
            intent: intent,
            primaryArtist: exactArtist ?? rawArtists.first
        )
    }

    /// Concept Edition native mixed semantic search (`GET /v3/search/mixed`), used in dual-engine lyric fusion.
    public func searchMixedLiteSongs(keyword: String) async -> [Song] {
        let cleanKw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKw.isEmpty else { return [] }
        let session = await sessionManager.context()?.session
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        guard let resp = try? await transport.call(
            path: "/v3/search/mixed",
            session: session,
            query: [
                "keyword": cleanKw,
                "platform": "AndroidFilter",
                "tag": "em",
                "area_code": "1",
                "iscorrection": "1",
                "cursor": "0",
                "apiver": "22",
                "osversion": "15",
                "ability": "1",
                "clientver": "201",
                "vip_status": "0"
            ],
            method: "GET",
            headers: [
                "x-router": "complexsearch.kugou.com",
                "kg-clienttimems": String(nowMs)
            ],
            idempotent: true
        ) else { return [] }

        var collected: [Song] = []
        Self.collectSongsFromMixedNode(resp.data, into: &collected)
        if collected.isEmpty {
            Self.collectSongsFromMixedNode(resp.body, into: &collected)
        }
        return Array(KugouSongParser.deduplicateSongs(collected.filter(\.hasCopyright)).prefix(25))
    }

    /// Dual-engine lyric fusion (`/v1/search/lyric` + `/v3/search/mixed`) matching Android `fuseLyricSearchIntoSongs`.
    public func fuseLyricSearchIntoSongs(
        keyword: String,
        primarySongs: [Song],
        songTitleExactHits: Int = 0,
        hasDirectArtistHit: Bool = false
    ) async -> [Song] {
        let cleanKw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanKw.count >= 4, !hasDirectArtistHit else { return primarySongs }
        let shouldActivate = (Self.isLikelyLyricQuery(cleanKw) && songTitleExactHits == 0)
            || (primarySongs.count < 5 && songTitleExactHits == 0)
        guard shouldActivate else { return primarySongs }

        async let lyricTask = (try? searchByLyric(keyword: cleanKw, page: 1, pageSize: 25).songs) ?? []
        async let mixedTask = searchMixedLiteSongs(keyword: cleanKw)
        let (rawLyricHits, rawMixedHits) = await (lyricTask, mixedTask)
        let lyricHits = rawLyricHits.filter { $0.hasCopyright && !$0.matchedLyricSnippet.isEmpty }
        let mixedHits = rawMixedHits.filter(\.hasCopyright)
        guard !lyricHits.isEmpty || !mixedHits.isEmpty else { return primarySongs }

        func trackSig(_ s: Song) -> String {
            let firstArtist = KugouSongParser.splitArtists(s.artist).first?.lowercased() ?? ""
            return "\(KugouSongParser.extractBaseSongTitle(s.title))|\(firstArtist)"
        }
        var generalHashes = Set<String>()
        var generalSigs = Set<String>()
        for s in (primarySongs.prefix(18) + mixedHits.prefix(15)) {
            generalHashes.formUnion(s.allLowercaseHashes)
            let sig = trackSig(s)
            if sig.count > 2 { generalSigs.insert(sig) }
        }

        let scoredLyric = lyricHits.enumerated().map { idx, song -> (Song, Int) in
            let inGen = !song.allLowercaseHashes.isDisjoint(with: generalHashes) || generalSigs.contains(trackSig(song))
            let sc = Self.scoreLyricOriginalPriority(
                song: song,
                cleanKeyword: cleanKw,
                originalIndex: idx,
                isBodyHit: true,
                isOriginalFlag: song.isOriginal || song.versionTag == "原唱",
                inGeneralEngine: inGen
            )
            return (song, sc)
        }.sorted { $0.1 > $1.1 }.map(\.0)

        var merged: [Song] = []
        var idxByKey: [String: Int] = [:]
        for cand in (scoredLyric + mixedHits + primarySongs) {
            let key = (cand.hash.isEmpty ? cand.id : cand.hash).lowercased()
            guard !key.isEmpty else { continue }
            if let existingIdx = idxByKey[key] {
                if merged[existingIdx].matchedLyricSnippet.isEmpty && !cand.matchedLyricSnippet.isEmpty {
                    merged[existingIdx].matchedLyricSnippet = cand.matchedLyricSnippet
                }
                if merged[existingIdx].versionTag.isEmpty && !cand.versionTag.isEmpty {
                    merged[existingIdx].versionTag = cand.versionTag
                }
            } else {
                idxByKey[key] = merged.count
                merged.append(cand)
            }
        }
        return merged
    }

    /// Dedicated multi-engine lyric search (`/v1/search/lyric?tag=em` + body-line extraction + original-song scoring).
    public func searchByLyric(keyword: String, page: Int = 1, pageSize: Int = 30) async throws -> SearchResult {
        let rawKw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawKw.isEmpty else { return SearchResult() }
        let cleanKw = Self.cleanLyricKeyword(rawKw)
        let session = await sessionManager.context()?.session

        func queryLyricEndpoint(kw: String) async -> ([(Song, Bool, Bool)], Int) {
            guard let resp = try? await transport.call(
                path: "/v1/search/lyric",
                session: session,
                query: [
                    "albumhide": "0",
                    "iscorrection": "1",
                    "keyword": kw,
                    "nocollect": "0",
                    "page": String(max(1, page)),
                    "pagesize": String(min(max(pageSize, 1), 50)),
                    "platform": "AndroidFilter",
                    "tag": "em"
                ],
                method: "GET",
                headers: ["x-router": "complexsearch.kugou.com"],
                idempotent: true
            ) else { return ([], 0) }

            let dataObj = resp.data.obj("data") ?? resp.data
            let total = dataObj.number("total") ?? resp.data.number("total") ?? resp.body.number("total") ?? 0
            let lists = dataObj.objects("lists") + dataObj.objects("info") + resp.data.objects("lists")
            var out: [(Song, Bool, Bool)] = []
            for obj in lists {
                var song = KugouSongParser.parseSong(obj)
                guard song.hasCopyright, (!song.title.isEmpty || !song.hash.isEmpty) else { continue }
                let rawLyric = obj.text("lyrics") ?? obj.text("lyric") ?? obj.text("Lyric") ?? obj.text("Lyrics")
                    ?? obj.text("matched_lyric") ?? obj.text("highlight_lyric") ?? ""
                let (snippet, isBodyHit) = Self.extractMatchedLyricBodySnippet(
                    rawLyric: rawLyric,
                    keyword: kw,
                    songTitle: song.title,
                    artist: song.artist
                )
                let isOrig = song.isOriginal || obj.number("is_original") == 1 || obj.number("Original") == 1
                song.matchedLyricSnippet = isBodyHit ? snippet : ""
                song.isOriginal = isOrig
                if isOrig && song.versionTag.isEmpty { song.versionTag = "原唱" }
                out.append((song, isBodyHit, isOrig))
            }
            return (out, total)
        }

        var (triples, total) = await queryLyricEndpoint(kw: cleanKw)
        if triples.isEmpty && cleanKw.count > 14 {
            let shorter = cleanKw.split(separator: " ").first(where: { $0.count >= 5 }).map { String($0.prefix(14)) }
                ?? String(cleanKw.prefix(12))
            if shorter != cleanKw {
                let retry = await queryLyricEndpoint(kw: shorter)
                triples = retry.0
                total = max(total, retry.1)
            }
        }
        guard !triples.isEmpty else { return SearchResult(songs: [], total: 0, page: page, pageSize: pageSize) }

        let enriched = await enrichSongsPrivilegeLite(triples.map(\.0))
        var restored: [(Song, Bool, Bool)] = []
        for (idx, item) in enriched.enumerated() where item.hasCopyright {
            let orig = idx < triples.count ? triples[idx] : (item, !item.matchedLyricSnippet.isEmpty, item.isOriginal)
            var copy = item
            if copy.matchedLyricSnippet.isEmpty { copy.matchedLyricSnippet = orig.0.matchedLyricSnippet }
            if copy.versionTag.isEmpty { copy.versionTag = orig.0.versionTag }
            copy.isOriginal = copy.isOriginal || orig.2
            restored.append((copy, orig.1, copy.isOriginal))
        }

        let ranked = restored.enumerated().map { idx, tuple -> (Song, Int) in
            let sc = Self.scoreLyricOriginalPriority(
                song: tuple.0,
                cleanKeyword: cleanKw,
                originalIndex: idx,
                isBodyHit: tuple.1,
                isOriginalFlag: tuple.2,
                inGeneralEngine: false
            )
            return (tuple.0, sc)
        }.sorted { $0.1 > $1.1 }.map(\.0)

        let deduped = KugouSongParser.deduplicateSongs(ranked)
        return SearchResult(songs: deduped, total: max(total, deduped.count), page: page, pageSize: pageSize)
    }

    public func searchHot() async throws -> [SearchHotKeyword] {
        let resp = try await transport.callAdvanced(
            path: "/api/v3/search/hot",
            query: ["plat": "0", "count": "30", "version": "9108"],
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        )
        let list = resp.data.objects("info") + resp.body.objects("info")
        return list.compactMap { obj in
            guard let kw = obj.text("keyword") ?? obj.text("name"), !kw.isEmpty else { return nil }
            return SearchHotKeyword(
                keyword: kw,
                badge: obj.text("mark_text") ?? (obj.number("jumpurl") != nil ? "热" : ""),
                reason: obj.text("reason") ?? ""
            )
        }
    }

    public func searchSuggest(keyword: String) async throws -> [SearchSuggestionItem] {
        let clean = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let resp = try await transport.callAdvanced(
            path: "/v3/search/tip",
            query: ["keyword": clean, "plat": "0", "version": "9108"],
            host: "https://searchtip.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        )
        var results: [SearchSuggestionItem] = []
        var seen = Set<String>()
        for group in resp.data.arr("data") ?? resp.body.arr("data") ?? [] {
            let category = group.text("LableName") ?? ""
            for rec in group.objects("RecordDatas") {
                guard let hint = rec.text("HintInfo"), !hint.isEmpty, seen.insert(hint.lowercased()).inserted else { continue }
                results.append(SearchSuggestionItem(keyword: hint, subtitle: rec.text("HintInfo") ?? "", category: category))
            }
        }
        return results
    }

    public func searchAlbums(keyword: String, page: Int = 1, pageSize: Int = 30) async throws -> [AlbumItem] {
        let clean = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let resp = try await transport.callAdvanced(
            path: "/v1/search/album",
            session: await sessionManager.context()?.session,
            query: [
                "keyword": clean,
                "page": String(max(1, page)),
                "pagesize": String(min(max(pageSize, 10), 50)),
                "platform": "AndroidFilter",
                "iscorrection": "1",
                "category": "1"
            ],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            headers: ["x-router": "complexsearch.kugou.com", "kg-tid": "1"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        return parseAlbumItems(resp.data)
    }

    public func searchPlaylists(keyword: String, page: Int = 1, pageSize: Int = 30) async throws -> [PlaylistItem] {
        let clean = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let resp = try await transport.callAdvanced(
            path: "/v1/search/special",
            session: await sessionManager.context()?.session,
            query: [
                "keyword": clean,
                "page": String(max(1, page)),
                "pagesize": String(min(max(pageSize, 10), 50)),
                "platform": "AndroidFilter",
                "iscorrection": "1"
            ],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            headers: ["x-router": "complexsearch.kugou.com", "kg-tid": "1"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let list = resp.data.objects("lists") + resp.data.objects("info")
        var seen = Set<String>()
        return list.compactMap { obj in
            let gid = obj.text("global_collection_id") ?? obj.text("gid") ?? ""
            let sid = obj.text("specialid") ?? obj.text("id") ?? ""
            let id = gid.isEmpty ? sid : gid
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            return PlaylistItem(
                id: id,
                name: KugouSongParser.stripHtmlEm(obj.text("specialname") ?? obj.text("name") ?? "精选歌单"),
                coverUrl: KugouSongParser.imageUrl(obj.text("img") ?? obj.text("pic") ?? obj.text("imgurl") ?? obj.text("cover")),
                playCount: obj.int64("play_count") ?? obj.int64("playcount") ?? 0,
                trackCount: obj.number("song_count") ?? obj.number("songcount") ?? 0,
                creatorName: KugouSongParser.stripHtmlEm(obj.text("nickname") ?? obj.text("username") ?? "酷狗音乐"),
                intro: KugouSongParser.stripHtmlEm(obj.text("intro") ?? "")
            )
        }
    }

    public func searchArtists(
        keyword: String,
        page: Int = 1,
        pageSize: Int = 30,
        allowSongFallback: Bool = true
    ) async throws -> [ArtistItem] {
        let clean = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let resp = try await transport.callAdvanced(
            path: "/v1/search/author",
            session: await sessionManager.context()?.session,
            query: [
                "keyword": clean,
                "page": String(max(1, page)),
                "pagesize": String(min(max(pageSize, 10), 50)),
                "platform": "AndroidFilter",
                "iscorrection": "1"
            ],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            headers: ["x-router": "complexsearch.kugou.com", "kg-tid": "1"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let items = parseArtistItems(resp.data)
        if !items.isEmpty || !allowSongFallback { return items }
        let fallbackSongs = (try? await searchSongs(keyword: clean, page: 1, pageSize: 20).songs) ?? []
        var seen = Set<String>()
        return fallbackSongs.compactMap { s in
            guard !s.artistId.isEmpty, s.artistId != "0", seen.insert(s.artistId).inserted else { return nil }
            let name = KugouSongParser.splitArtists(s.artist).first ?? s.artist
            return ArtistItem(id: s.artistId, name: name, avatarUrl: s.coverUrl)
        }
    }

    // MARK: - Artist & Album Detail + Unlimited Pagination + Follow / Unfollow

    public func fetchArtistDetail(artistId: String) async throws -> ArtistDetail? {
        let cleanId = artistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty, cleanId != "0" else { return nil }
        let resp = try await transport.callAdvanced(
            path: "/openapi/kmr/v1/author",
            session: await sessionManager.context()?.session,
            body: .object(["author_id": .int(Int64(cleanId) ?? 0)]),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "openapi.kugou.com", "kg-tid": "36"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let d = resp.data.obj("data") ?? resp.data
        guard let name = d.text("author_name") ?? d.text("singername"), !name.isEmpty else { return nil }
        return ArtistDetail(
            id: cleanId,
            name: name,
            avatarUrl: KugouSongParser.imageUrl(d.text("sizable_avatar") ?? d.text("avatar") ?? d.text("imgurl")),
            coverUrl: KugouSongParser.imageUrl(d.text("bg_pic") ?? d.text("sizable_avatar"), size: 720),
            songCount: d.number("song_count") ?? d.number("audio_count") ?? 0,
            albumCount: d.number("album_count") ?? 0,
            mvCount: d.number("mv_count") ?? 0,
            fansCount: d.int64("fansnums") ?? d.int64("fans_count") ?? 0,
            intro: d.text("intro") ?? d.text("long_intro") ?? "",
            isFollowed: d.number("is_follow") == 1,
            targetUserId: d.text("userid") ?? ""
        )
    }

    public func fetchArtistSongs(
        artistId: String,
        sort: String = "hot",
        page: Int = 1,
        pageSize: Int = 100
    ) async throws -> [Song] {
        let cleanId = artistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return [] }
        let resp = try await transport.callAdvanced(
            path: "/v1/author_audio",
            session: await sessionManager.context()?.session,
            body: .object([
                "author_id": .int(Int64(cleanId) ?? 0),
                "page": .int(Int64(max(1, page))),
                "size": .int(Int64(min(max(pageSize, 10), 100))),
                "sort": .int(sort == "new" ? 2 : 1)
            ]),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "openapi.kugou.com", "kg-tid": "36"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        return KugouSongParser.parseSongs(resp.data)
    }

    public func fetchArtistAlbums(
        artistId: String,
        page: Int = 1,
        pageSize: Int = 50,
        sort: String = "new"
    ) async throws -> [AlbumItem] {
        let cleanId = artistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return [] }
        let resp = try await transport.callAdvanced(
            path: "/v1/author_album",
            session: await sessionManager.context()?.session,
            body: .object([
                "author_id": .int(Int64(cleanId) ?? 0),
                "page": .int(Int64(max(1, page))),
                "size": .int(Int64(min(max(pageSize, 10), 100))),
                "sort": .int(sort == "hot" ? 1 : 2)
            ]),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "openapi.kugou.com", "kg-tid": "36"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        return parseAlbumItems(resp.data)
    }

    public func fetchAlbumDetail(albumId: String) async throws -> AlbumDetail? {
        let cleanId = albumId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty, cleanId != "0" else { return nil }
        let resp = try await transport.callAdvanced(
            path: "/kmr/v2/albums",
            session: await sessionManager.context()?.session,
            body: .object([
                "data": .array([.object(["album_id": .string(cleanId)])]),
                "fields": .string("album_id,album_name,author_name,sizable_cover,publish_date,intro,publish_company,language,song_count")
            ]),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "openapi.kugou.com", "kg-tid": "255"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let first = resp.data.arr("data")?.first ?? resp.data.objects("info").first ?? resp.data
        let name = KugouSongParser.cleanResolvedAlbumName(first.text("album_name") ?? first.text("name"))
        guard !name.isEmpty else { return nil }

        let pubDate = KugouSongParser.normalizePublishDate(first.text("publish_date"))
        let company = first.text("publish_company") ?? first.text("company") ?? ""
        albumNameCache[cleanId] = name
        if !pubDate.isEmpty { albumPublishDateCache[cleanId] = pubDate }
        if !company.isEmpty { albumCompanyCache[cleanId] = company }

        return AlbumDetail(
            id: cleanId,
            name: name,
            artist: first.text("author_name") ?? first.text("singername") ?? "",
            artistId: first.text("author_id") ?? "",
            coverUrl: KugouSongParser.imageUrl(first.text("sizable_cover") ?? first.text("imgurl")),
            songCount: first.number("song_count") ?? 0,
            publishDate: pubDate,
            intro: first.text("intro") ?? "",
            company: company,
            language: first.text("language") ?? ""
        )
    }

    /// Unlimited pagination for album tracks (`/v1/album_audio/lite` + `enrichSongsPrivilegeLite`).
    public func fetchAlbumSongsAll(albumId: String) async throws -> [Song] {
        let cleanId = albumId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty, cleanId != "0" else { return [] }
        let session = await sessionManager.context()?.session
        var collected: [Song] = []
        var page = 1

        while page <= 50 {
            try Task.checkCancellation()
            let resp = try await transport.callAdvanced(
                path: "/v1/album_audio/lite",
                session: session,
                body: .object([
                    "album_id": .string(cleanId),
                    "is_buy": .string(""),
                    "page": .int(Int64(page)),
                    "pagesize": .int(100)
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "openapi.kugou.com", "kg-tid": "255"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            let batch = KugouSongParser.parseSongs(resp.data)
            if batch.isEmpty { break }
            let prevCount = collected.count
            collected = KugouSongParser.deduplicateSongs(collected + batch)
            if collected.count == prevCount || batch.count < 50 { break }
            page += 1
        }

        return await enrichSongsPrivilegeLite(collected)
    }

    /// Follow / Unfollow artist using exact PKCS#1 v1.5 RSA (`rsaEncryptPKCS1`, matching Android `MusicRepoCatalogApi.kt`).
    public func setArtistFollow(artistId: String, follow: Bool) async throws -> Bool {
        guard let targetId = Int64(artistId.trimmingCharacters(in: .whitespacesAndNewlines)), targetId > 0 else {
            return false
        }
        return try await sessionManager.authenticated { session in
            let nowSec = Int64(Date().timeIntervalSince1970)
            let enc = try KugouSigner.encrypt(
                KugouJSON.object(["singerid": .int(targetId), "token": .string(session.token)]).toJSONString()
            )
            let pRsa = try KugouSigner.rsaEncryptPKCS1(
                KugouJSON.object(["clienttime": .int(nowSec), "key": .string(enc.key)]).toJSONString(),
                lite: true
            ).uppercased()

            let path = follow ? "/followservice/v3/follow_singer" : "/followservice/v3/unfollow_singer"
            let resp = try await self.transport.callAdvanced(
                path: path,
                session: session,
                query: ["clienttime": String(nowSec)],
                body: .object([
                    "plat": .int(0),
                    "userid": .int(Int64(session.userId) ?? 0),
                    "singerid": .int(targetId),
                    "source": .int(7),
                    "p": .string(pRsa),
                    "params": .string(enc.ciphertext)
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                sign: true,
                includeDefaultParams: true
            )
            try resp.throwIfInvalidSession()
            return resp.status == 1 || resp.code == 0
        }
    }

    // MARK: - Incremental Playlist Enrichment & 5,000-Entry PrivilegeLite Enricher

    public func enrichPlaylistPageIncremental(
        _ rawSongs: [Song],
        reuseIndex: PlaylistTrackReuseIndex?
    ) async -> [Song] {
        guard !rawSongs.isEmpty else { return rawSongs }
        guard let reuseIndex, !reuseIndex.isEmpty else {
            return await enrichSongsPrivilegeLite(rawSongs)
        }
        var mergedSlots: [Song?] = Array(repeating: nil, count: rawSongs.count)
        var pendingIndices: [Int] = []
        var pendingSongs: [Song] = []
        for (i, raw) in rawSongs.enumerated() {
            if let reusable = reuseIndex.findReusableMatch(for: raw) {
                mergedSlots[i] = reuseIndex.merge(raw: raw, cached: reusable)
            } else {
                pendingIndices.append(i)
                pendingSongs.append(raw)
            }
        }
        if !pendingSongs.isEmpty {
            let enrichedPending = await enrichSongsPrivilegeLite(pendingSongs)
            for (k, origIdx) in pendingIndices.enumerated() {
                mergedSlots[origIdx] = k < enrichedPending.count ? enrichedPending[k] : pendingSongs[k]
            }
        }
        return rawSongs.indices.map { mergedSlots[$0] ?? rawSongs[$0] }
    }

    private func recordPrivilegeCache(hash: String, object: KugouJSON) {
        let key = hash.lowercased()
        guard !key.isEmpty else { return }
        if privilegeLiteObjCache[key] == nil {
            privilegeLiteCacheOrder.append(key)
            if privilegeLiteCacheOrder.count > Self.maxPrivilegeCacheEntries {
                let overflow = privilegeLiteCacheOrder.count - Self.maxPrivilegeCacheEntries
                for oldKey in privilegeLiteCacheOrder.prefix(overflow) {
                    privilegeLiteObjCache.removeValue(forKey: oldKey)
                }
                privilegeLiteCacheOrder.removeFirst(overflow)
            }
        }
        privilegeLiteObjCache[key] = object
    }

    /// Batch enriches tracks with exact HQ/SQ/Hi-Res hashes, file sizes, bitrates, covers, VIP & copyright status
    /// via `/v2/get_res_privilege/lite` (with 5,000-entry primary-hash cache, full upstream `qualities` array,
    /// and concurrent `/kmr/v2/albums` metadata hydration).
    public func enrichSongsPrivilegeLite(_ songs: [Song]) async -> [Song] {
        guard !songs.isEmpty else { return [] }
        let session = await sessionManager.context()?.session
        let dev = await sessionManager.deviceIdentity()

        let upstreamQualities: [KugouJSON] = [
            "128", "320", "flac", "high", "viper_atmos", "viper_tape", "viper_clear", "super", "multitrack"
        ].map { .string($0) }

        var enrichedByHash: [String: KugouJSON] = [:]
        var hashToSongMap: [String: Song] = [:]
        for s in songs {
            for raw in [s.hash128, s.hash320, s.hashFlac, s.hashHiRes, s.hash] {
                let h = KugouSongParser.cleanHash(raw).lowercased()
                guard !h.isEmpty else { continue }
                if hashToSongMap[h] == nil { hashToSongMap[h] = s }
                if let cached = privilegeLiteObjCache[h] {
                    enrichedByHash[h] = cached
                }
            }
        }

        // Submit 1 representative hash per uncached song (relate=1 returns all tiers)
        var seenQueryHash = Set<String>()
        var allQueryHashes: [String] = []
        for s in songs {
            let validHashes = [s.hash128, s.hash320, s.hashFlac, s.hashHiRes, s.hash]
                .map { KugouSongParser.cleanHash($0).lowercased() }
                .filter { !$0.isEmpty }
            guard let first = validHashes.first, !validHashes.contains(where: { enrichedByHash[$0] != nil }) else { continue }
            if seenQueryHash.insert(first).inserted { allQueryHashes.append(first) }
        }

        let preKnownMissingAlbumIds = Array(Set(songs.compactMap { s -> String? in
            let aid = s.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !aid.isEmpty && aid != "0" else { return nil }
            let missingName = KugouSongParser.cleanResolvedAlbumName(s.album).isEmpty && albumNameCache[aid] == nil
            let missingDate = s.publishDate.isEmpty && albumPublishDateCache[aid] == nil
            return (missingName || missingDate) ? aid : nil
        }))

        if !allQueryHashes.isEmpty || !preKnownMissingAlbumIds.isEmpty {
            let hashChunks = stride(from: 0, to: allQueryHashes.count, by: 80).map {
                Array(allQueryHashes[$0 ..< min($0 + 80, allQueryHashes.count)])
            }
            let albumChunks = stride(from: 0, to: preKnownMissingAlbumIds.count, by: 45).map {
                Array(preKnownMissingAlbumIds[$0 ..< min($0 + 45, preKnownMissingAlbumIds.count)])
            }

            let capturedHashToSong = hashToSongMap
            async let privBatchResults: [([String], [KugouJSON])] = {
                var results: [([String], [KugouJSON])] = []
                await withTaskGroup(of: ([String], [KugouJSON]).self) { group in
                    for chunk in hashChunks {
                        group.addTask {
                            let resources: [KugouJSON] = chunk.map { h in
                                let owner = capturedHashToSong[h]
                                return .object([
                                    "type": .string("audio"),
                                    "page_id": .int(1),
                                    "id": .int(0),
                                    "area_code": .int(1),
                                    "album_audio_id": .int(owner?.albumAudioId ?? 0),
                                    "album_id": .int(Int64(owner?.albumId ?? "") ?? 0),
                                    "hash": .string(h)
                                ])
                            }
                            guard let resp = try? await self.transport.callAdvanced(
                                path: "/v2/get_res_privilege/lite",
                                session: session,
                                body: .object([
                                    "appid": .int(Int64(KugouSigner.appID)),
                                    "clientver": .int(Int64(KugouSigner.clientVersion)),
                                    "mid": .string(dev.mid),
                                    "clienttime": .int(Int64(Date().timeIntervalSince1970)),
                                    "support_verify": .int(1),
                                    "area_code": .int(1),
                                    "behavior": .string("play"),
                                    "need_hash_offset": .int(1),
                                    "relate": .int(1),
                                    "qualities": .array(upstreamQualities),
                                    "resource": .array(resources)
                                ]),
                                host: KugouTransport.defaultGatewayHost,
                                method: "POST",
                                headers: ["x-router": "media.store.kugou.com"],
                                sign: true,
                                includeDefaultParams: true,
                                idempotent: true
                            ) else { return (chunk, []) }
                            let items = resp.body.objects("data") + resp.data.objects("data") + resp.data.objects("resource")
                            return (chunk, items)
                        }
                    }
                    for await r in group { results.append(r) }
                }
                return results
            }()

            async let albumBatchResults: [([String], [(String, String, String, String, String)])] = {
                var results: [([String], [(String, String, String, String, String)])] = []
                await withTaskGroup(of: ([String], [(String, String, String, String, String)]).self) { group in
                    for chunk in albumChunks {
                        group.addTask {
                            let arr: [KugouJSON] = chunk.map { aid in
                                if let num = Int64(aid) { return .object(["album_id": .int(num)]) }
                                return .object(["album_id": .string(aid)])
                            }
                            guard let resp = try? await self.transport.callAdvanced(
                                path: "/kmr/v2/albums",
                                session: session,
                                body: .object([
                                    "data": .array(arr),
                                    "is_buy": .int(0),
                                    "fields": .string("album_id,album_name,publish_date,sizable_cover,author_name,publish_company,language")
                                ]),
                                host: KugouTransport.defaultGatewayHost,
                                method: "POST",
                                headers: ["x-router": "openapi.kugou.com", "kg-tid": "255"],
                                sign: true,
                                includeDefaultParams: true,
                                idempotent: true
                            ) else { return (chunk, []) }
                            let objs = resp.data.objects("data") + resp.body.objects("data")
                            let parsed: [(String, String, String, String, String)] = objs.compactMap { obj in
                                let aid = (obj.text("album_id") ?? obj.text("albumid") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !aid.isEmpty && aid != "0" else { return nil }
                                let aName = KugouSongParser.cleanResolvedAlbumName(obj.text("album_name") ?? obj.text("albumname") ?? obj.text("name"))
                                let pub = KugouSongParser.normalizePublishDate(obj.text("publish_date") ?? obj.text("publishtime") ?? obj.text("publish_time"))
                                let comp = (obj.text("publish_company") ?? obj.text("company") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                let lang = (obj.text("language") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                return (aid, aName, pub, comp, lang)
                            }
                            return (chunk, parsed)
                        }
                    }
                    for await r in group { results.append(r) }
                }
                return results
            }()

            let (privBatches, albumBatches) = await (privBatchResults, albumBatchResults)

            for (chunk, items) in privBatches {
                // Phase 1: lock direct hash entries into BOTH batch map & global 5000-entry cache
                for item in items {
                    if let h = item.text("hash")?.lowercased(), !h.isEmpty {
                        enrichedByHash[h] = item
                        recordPrivilegeCache(hash: h, object: item)
                    }
                }
                // Phase 2: putIfAbsent relate_goods into batch map ONLY (NO global cache pollution!)
                for item in items {
                    for rg in item.objects("relate_goods") {
                        if let rgH = rg.text("hash")?.lowercased(), !rgH.isEmpty, enrichedByHash[rgH] == nil {
                            enrichedByHash[rgH] = item
                        }
                    }
                }
                if items.count == chunk.count {
                    for (idx, item) in items.enumerated() {
                        let reqH = chunk[idx]
                        if !reqH.isEmpty {
                            if enrichedByHash[reqH] == nil { enrichedByHash[reqH] = item }
                            if privilegeLiteObjCache[reqH] == nil { recordPrivilegeCache(hash: reqH, object: item) }
                        }
                    }
                }
            }

            for (chunk, entries) in albumBatches {
                var returned = Set<String>()
                for (aid, aName, pub, comp, lang) in entries {
                    returned.insert(aid)
                    if !aName.isEmpty || albumNameCache[aid] == nil { albumNameCache[aid] = aName }
                    if !pub.isEmpty || albumPublishDateCache[aid] == nil { albumPublishDateCache[aid] = pub }
                    if !comp.isEmpty { albumCompanyCache[aid] = comp }
                    if !lang.isEmpty { albumLanguageCache[aid] = lang }
                }
                if !entries.isEmpty {
                    for aid in chunk where !returned.contains(aid) {
                        if albumNameCache[aid] == nil { albumNameCache[aid] = "" }
                        if albumPublishDateCache[aid] == nil { albumPublishDateCache[aid] = "" }
                    }
                }
            }
        }

        if enrichedByHash.isEmpty {
            return await enrichSongsAlbumNamesBatch(songs)
        }

        var mapped: [Song] = []
        mapped.reserveCapacity(songs.count)
        for s in songs {
            let matchedObjs: [KugouJSON] = [s.hash128, s.hash320, s.hashFlac, s.hashHiRes, s.hash]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
                .compactMap { enrichedByHash[$0] }
            guard let privObj = matchedObjs.first else {
                mapped.append(s)
                continue
            }

            var relateGoods: [KugouJSON] = []
            var seenGoods = Set<String>()
            for obj in matchedObjs {
                for rg in obj.objects("relate_goods") {
                    let key = "\((rg.text("hash") ?? "").lowercased())_\(rg.number("level") ?? -1)"
                    if seenGoods.insert(key).inserted { relateGoods.append(rg) }
                }
            }

            let transParam = privObj.obj("trans_param")
            let ogg128Hash = KugouSongParser.cleanHash(transParam?.text("ogg_128_hash")).lowercased()
            let ogg128Size = transParam?.int64("ogg_128_filesize") ?? 0
            let ogg320Hash = KugouSongParser.cleanHash(transParam?.text("ogg_320_hash")).lowercased()
            let ogg320Size = transParam?.int64("ogg_320_filesize") ?? 0

            var stdHash = ogg128Hash.isEmpty ? s.hash128 : ogg128Hash
            var mp3StdHash = KugouSongParser.cleanHash(s.mp3Hash128).lowercased()
            var mp3StdSize = s.fileSize128
            var hqHash = s.hash320.isEmpty ? ogg320Hash : s.hash320
            var sqHash = s.hashFlac
            var resHash = s.hashHiRes
            var resSize: Int64 = (s.isHiRes && s.fileSizeByte > 0) ? s.fileSizeByte : 0
            var sqSize: Int64 = (!s.isHiRes && s.isLossless && s.fileSizeByte > 0) ? s.fileSizeByte : s.fileSizeFlac
            var hqSize: Int64 = ogg320Size > 0 ? ogg320Size : s.fileSize320
            var stdSize: Int64 = ogg128Size > 0 ? ogg128Size : s.fileSize128
            var resKbps = (s.isHiRes && s.bitrateKbps > 0) ? s.bitrateKbps : 0
            var sqKbps = (!s.isHiRes && s.isLossless && s.bitrateKbps > 0) ? s.bitrateKbps : 0
            var hqKbps = hqSize > 0 ? 320 : 0
            var stdKbps = stdSize > 0 ? 128 : 0
            var effectiveDurMs = s.durationMs
            var specs: [AudioQuality: SongStreamSpec] = [:]
            var hasLevel1OggStd = !ogg128Hash.isEmpty && ogg128Size > 0
            if hasLevel1OggStd {
                specs[.standard] = SongStreamSpec(hash: ogg128Hash, sizeBytes: ogg128Size, bitrateKbps: 128, extName: "ogg")
            }
            if !ogg320Hash.isEmpty && ogg320Size > 0 {
                specs[.high] = SongStreamSpec(hash: ogg320Hash, sizeBytes: ogg320Size, bitrateKbps: 320, extName: "ogg")
            }

            // Pass 1: find true SQ size & duration
            for rg in relateGoods {
                let info = rg.obj("info")
                let isPub = (rg.number("publish") ?? 1) != 0 && (rg.number("is_publish") ?? 1) != 0
                guard isPub else { continue }
                let durRaw = rg.int64("duration") ?? info?.int64("duration") ?? info?.int64("timelength") ?? 0
                if effectiveDurMs <= 0 && durRaw > 0 {
                    effectiveDurMs = (1 ..< 10_000).contains(durRaw) ? durRaw * 1000 : durRaw
                }
                let lvl = rg.number("level") ?? info?.number("level") ?? -1
                let qStr = (rg.text("quality") ?? rg.text("type") ?? info?.text("quality") ?? "").lowercased()
                let sz = rg.int64("size") ?? rg.int64("filesize") ?? rg.int64("file_size") ?? info?.int64("filesize") ?? info?.int64("size") ?? 0
                if (lvl == 5 || qStr == "flac" || qStr == "sq" || qStr == "lossless") && sz > sqSize {
                    sqSize = sz
                }
            }

            // Pass 2: map Concept Edition tiers (exclude suvip level=7 / viper_* / super / multitrack)
            for rg in relateGoods {
                let info = rg.obj("info")
                let rgHash = KugouSongParser.cleanHash(rg.text("hash") ?? info?.text("hash")).lowercased()
                guard !rgHash.isEmpty else { continue }
                let isPub = (rg.number("publish") ?? 1) != 0 && (rg.number("is_publish") ?? 1) != 0
                guard isPub else { continue }
                let lvl = rg.number("level") ?? info?.number("level") ?? -1
                let qStr = (rg.text("quality") ?? rg.text("type") ?? info?.text("quality") ?? "").lowercased()
                let extStr = (rg.text("extname") ?? info?.text("extname") ?? rg.text("name") ?? "").lowercased()
                let sz = rg.int64("size") ?? rg.int64("filesize") ?? rg.int64("file_size") ?? info?.int64("filesize") ?? info?.int64("size") ?? 0
                let brRaw = rg.int64("bitrate") ?? rg.int64("bitRate") ?? info?.int64("bitrate") ?? info?.int64("bitRate") ?? 0
                let reportedKbps = brRaw > 50_000 ? Int(brRaw / 1000) : Int(brRaw)
                let sizeDerivedKbps = (effectiveDurMs >= 30_000 && sz > 0) ? Int((sz * 8) / effectiveDurMs) : 0
                let bestTierKbps: Int = {
                    if (64 ... 6500).contains(reportedKbps) && reportedKbps != 999 && reportedKbps != 2000 { return reportedKbps }
                    if (64 ... 6500).contains(sizeDerivedKbps) { return sizeDerivedKbps }
                    return reportedKbps > 0 ? reportedKbps : 0
                }()

                if lvl == 7 || qStr == "super" || qStr.hasPrefix("viper") || qStr == "multitrack"
                    || extStr.contains("蝰蛇") || extStr.contains("全景")
                    || (lvl == 0 && !["128", "320", "flac", "high", "sq", "hires", "hi-res", "res"].contains(qStr)) {
                    continue
                } else if lvl == 6 || qStr == "hires" || qStr == "hi-res" || qStr == "res" || (qStr == "high" && (lvl == 6 || lvl == 0)) {
                    let isDistinct = sqSize <= 0 || sz <= 0 || sz >= Int64(Double(sqSize) * 1.08) || reportedKbps >= 1100
                    let isTrueHiRes = (sz <= 0 || sz >= 7_500_000) && (sqSize <= 0 || sz <= 0 || sz > sqSize) && isDistinct
                    if isTrueHiRes {
                        resHash = rgHash
                        if sz > resSize { resSize = sz }
                        let hiKbps = bestTierKbps >= 400 ? bestTierKbps : (sizeDerivedKbps >= 400 ? sizeDerivedKbps : 2304)
                        if hiKbps > resKbps { resKbps = hiKbps }
                        specs[.hiRes] = SongStreamSpec(hash: rgHash, sizeBytes: sz, bitrateKbps: hiKbps, extName: ["flac", "wav", "ape"].contains(extStr) ? extStr : "flac")
                    } else if sz >= 4_000_000 {
                        if sqHash.isEmpty { sqHash = rgHash }
                        if sz > sqSize { sqSize = sz }
                        if bestTierKbps > sqKbps { sqKbps = bestTierKbps }
                        if specs[.lossless] == nil {
                            specs[.lossless] = SongStreamSpec(hash: rgHash, sizeBytes: sz, bitrateKbps: bestTierKbps > 0 ? bestTierKbps : 920, extName: "flac")
                        }
                    }
                } else if lvl == 5 || qStr == "flac" || qStr == "sq" || qStr == "lossless" {
                    if sz <= 0 || sz >= 3_500_000 {
                        sqHash = rgHash
                        if sz > sqSize { sqSize = sz }
                        let flacKbps = (350 ... 1850).contains(bestTierKbps) ? bestTierKbps : ((350 ... 1850).contains(sizeDerivedKbps) ? sizeDerivedKbps : 920)
                        if flacKbps > sqKbps { sqKbps = flacKbps }
                        specs[.lossless] = SongStreamSpec(hash: rgHash, sizeBytes: sz, bitrateKbps: flacKbps, extName: ["flac", "ape", "wav"].contains(extStr) ? extStr : "flac")
                    }
                } else if lvl == 4 || qStr == "320" || qStr == "hq" || (qStr == "high" && lvl != 6 && lvl != 0) {
                    let useOgg320 = !ogg320Hash.isEmpty && ogg320Size > 0
                    hqHash = useOgg320 ? ogg320Hash : rgHash
                    hqSize = useOgg320 ? ogg320Size : (sz > 0 ? sz : hqSize)
                    hqKbps = (220 ... 400).contains(reportedKbps) ? reportedKbps : 320
                    specs[.high] = SongStreamSpec(hash: hqHash, sizeBytes: hqSize, bitrateKbps: hqKbps, extName: useOgg320 ? "ogg" : (["mp3", "ogg", "m4a", "aac"].contains(extStr) ? extStr : "mp3"))
                } else if lvl == 1 || lvl == 2 || qStr == "128" {
                    if lvl == 2 || (qStr == "128" && lvl != 1 && extStr != "ogg") {
                        if mp3StdHash.isEmpty || lvl == 2 { mp3StdHash = rgHash }
                        if sz > 0 { mp3StdSize = sz }
                    }
                    if lvl == 1 || !hasLevel1OggStd {
                        if lvl == 1 { hasLevel1OggStd = true }
                        let useOgg128 = !ogg128Hash.isEmpty && ogg128Size > 0
                        stdHash = useOgg128 ? ogg128Hash : rgHash
                        stdSize = useOgg128 ? ogg128Size : (sz > 0 ? sz : stdSize)
                        stdKbps = (64 ... 200).contains(reportedKbps) ? reportedKbps : 128
                        specs[.standard] = SongStreamSpec(hash: stdHash, sizeBytes: stdSize, bitrateKbps: stdKbps, extName: (lvl == 1 || useOgg128) ? (extStr.isEmpty ? "ogg" : extStr) : (extStr.isEmpty ? "mp3" : extStr))
                    }
                }
            }

            if !resHash.isEmpty {
                let sameAsLower = resHash.caseInsensitiveCompare(sqHash) == .orderedSame
                    || resHash.caseInsensitiveCompare(hqHash) == .orderedSame
                    || resHash.caseInsensitiveCompare(stdHash) == .orderedSame
                let notLargerThanSq = resSize > 0 && sqSize > 0 && resSize <= sqSize
                if sameAsLower || notLargerThanSq {
                    if sqHash.isEmpty && resHash.caseInsensitiveCompare(hqHash) != .orderedSame && resHash.caseInsensitiveCompare(stdHash) != .orderedSame {
                        sqHash = resHash
                    }
                    resHash = ""
                    specs.removeValue(forKey: .hiRes)
                }
            }

            let hasHiRes = !resHash.isEmpty && (resSize <= 0 || resSize >= 7_500_000)
            let hasFlac = !sqHash.isEmpty && (relateGoods.isEmpty || sqSize <= 0 || sqSize >= 3_500_000)
            let has320 = !hqHash.isEmpty || hqSize > 0 || s.quality == "320"

            var qualities: [AudioQuality] = [.standard]
            if has320 || hasFlac || hasHiRes { qualities.append(.high) }
            if hasFlac || hasHiRes { qualities.append(.lossless) }
            if hasHiRes { qualities.append(.hiRes) }

            let primaryHash = hasHiRes ? resHash : (hasFlac ? sqHash : (has320 && !hqHash.isEmpty ? hqHash : (!stdHash.isEmpty ? stdHash : s.hash)))
            let bestSize = (hasHiRes && resSize > 0) ? resSize : ((hasFlac && sqSize > 0) ? sqSize : ((has320 && hqSize > 0) ? hqSize : (stdSize > 0 ? stdSize : s.fileSizeByte)))
            let bestKbps = (hasHiRes && resKbps > 0) ? resKbps : ((hasFlac && sqKbps > 0) ? sqKbps : (has320 ? (hqKbps > 0 ? hqKbps : 320) : (stdKbps > 0 ? stdKbps : s.bitrateKbps)))

            // Strict copyrightUnavailable & VIP determination
            let topPriv = privObj.number("privilege") ?? privObj.number("Privilege") ?? -1
            let topPayType = privObj.number("pay_type") ?? privObj.number("PayType") ?? -1
            let topFailProcess = privObj.number("fail_process") ?? privObj.number("FailProcess") ?? -1
            let topPublish = privObj.number("publish") ?? privObj.number("is_publish") ?? 1
            let coreGoods = relateGoods.filter { rg in
                let info = rg.obj("info")
                let lvl = rg.number("level") ?? info?.number("level") ?? -1
                let q = (rg.text("quality") ?? rg.text("type") ?? info?.text("quality") ?? "").lowercased()
                return (1 ... 6).contains(lvl) || ["128", "320", "flac", "high", "sq", "hires", "hi-res", "res"].contains(q)
            }
            let hasPlayableCore = coreGoods.contains { rg in
                let info = rg.obj("info")
                let isPub = (rg.number("publish") ?? info?.number("publish") ?? 1) != 0 && (rg.number("is_publish") ?? info?.number("is_publish") ?? 1) != 0
                let p = rg.number("privilege") ?? info?.number("privilege") ?? -1
                return isPub && (p == 0 || p == 8 || p == 10)
            }
            let allCoreUnavailable = !coreGoods.isEmpty && coreGoods.allSatisfy { rg in
                let info = rg.obj("info")
                let isPub = (rg.number("publish") ?? info?.number("publish") ?? 1) != 0 && (rg.number("is_publish") ?? info?.number("is_publish") ?? 1) != 0
                let p = rg.number("privilege") ?? info?.number("privilege") ?? -1
                return !isPub || p == 5
            }
            let resolvedCopyrightUnavailable: Bool
            if topPublish == 0 || allCoreUnavailable { resolvedCopyrightUnavailable = true }
            else if topPriv == 5 && !hasPlayableCore { resolvedCopyrightUnavailable = true }
            else if hasPlayableCore || topPriv == 0 || topPriv == 8 || topPriv == 10 { resolvedCopyrightUnavailable = false }
            else { resolvedCopyrightUnavailable = s.copyrightUnavailable }

            let stdGoodsPriv = relateGoods.first(where: { (1 ... 2).contains($0.number("level") ?? 0) })?.number("privilege") ?? -1
            let anyTierVip = coreGoods.contains { rg in
                let info = rg.obj("info")
                let p = rg.number("privilege") ?? info?.number("privilege") ?? -1
                let pt = rg.number("pay_type") ?? info?.number("pay_type") ?? -1
                let fp = rg.number("fail_process") ?? info?.number("fail_process") ?? -1
                return p == 10 || pt == 3 || fp == 4
            }
            let isVipPriv: Bool
            if resolvedCopyrightUnavailable { isVipPriv = false }
            else if s.isVip || topPriv == 10 || topPayType == 3 || topFailProcess == 4 || stdGoodsPriv == 10 || anyTierVip || transParam?.number("pay_block_tpl") == 1 { isVipPriv = true }
            else if (topPriv == 0 || topPriv == 8) && topPayType == 0 && !anyTierVip { isVipPriv = false }
            else { isVipPriv = s.isVip }

            let resolvedIsOriginal = s.isOriginal || privObj.number("is_original") == 1 || privObj.number("IsOriginal") == 1 || transParam?.number("is_original") == 1
            let privCover = KugouSongParser.imageUrl(
                privObj.text("sizable_cover") ?? privObj.text("album_img") ?? privObj.text("union_cover")
                    ?? transParam?.text("union_cover") ?? privObj.obj("album_info")?.text("sizable_cover")
            )
            let privAlbumId = [
                privObj.text("album_id"), privObj.text("albumid"), privObj.text("AlbumID"),
                privObj.obj("album_info")?.text("album_id"), privObj.obj("album_info")?.text("id")
            ].compactMap { $0 }.first { !$0.isEmpty && $0 != "0" } ?? ""
            let resolvedAid = s.albumId.isEmpty ? privAlbumId : s.albumId
            let privAlbumName = KugouSongParser.cleanResolvedAlbumName(
                privObj.text("album_name") ?? privObj.text("albumname") ?? privObj.text("AlbumName")
                    ?? privObj.obj("album_info")?.text("album_name") ?? privObj.obj("album_info")?.text("name")
                    ?? privObj.text("remark") ?? (resolvedAid.isEmpty ? nil : albumNameCache[resolvedAid])
            )
            if !resolvedAid.isEmpty && !privAlbumName.isEmpty { albumNameCache[resolvedAid] = privAlbumName }
            let privPubDate = KugouSongParser.normalizePublishDate(
                privObj.text("publish_date") ?? privObj.text("publish_time") ?? privObj.obj("album_info")?.text("publish_date") ?? transParam?.text("publish_date")
            )
            let privLang = transParam?.text("language") ?? ""

            var enriched = s
            enriched.hash = primaryHash
            enriched.hash128 = stdHash
            enriched.mp3Hash128 = !mp3StdHash.isEmpty ? mp3StdHash : (s.mp3Hash128.isEmpty ? stdHash : s.mp3Hash128)
            enriched.hash320 = hqHash
            enriched.hashFlac = sqHash
            enriched.hashHiRes = hasHiRes ? resHash : ""
            enriched.fileSize128 = mp3StdSize > 0 ? mp3StdSize : (stdSize > 0 ? stdSize : s.fileSize128)
            enriched.fileSize320 = hqSize > 0 ? hqSize : s.fileSize320
            enriched.fileSizeFlac = sqSize > 0 ? sqSize : s.fileSizeFlac
            if KugouSongParser.cleanResolvedAlbumName(enriched.album).isEmpty && !privAlbumName.isEmpty { enriched.album = privAlbumName }
            if enriched.albumId.isEmpty { enriched.albumId = resolvedAid }
            if enriched.coverUrl.isEmpty && !privCover.isEmpty { enriched.coverUrl = privCover }
            if enriched.language.isEmpty && !privLang.isEmpty { enriched.language = privLang }
            enriched.durationMs = effectiveDurMs
            enriched.isHiRes = hasHiRes
            enriched.isLossless = hasFlac || hasHiRes
            enriched.isVip = isVipPriv
            enriched.isFreePrivilege = !resolvedCopyrightUnavailable && (!isVipPriv || stdGoodsPriv == 0 || transParam?.number("free_for_vip") == 1)
            enriched.quality = hasHiRes ? "high" : (hasFlac ? "flac" : (has320 ? "320" : "128"))
            enriched.availableQualities = qualities
            enriched.bitrateKbps = bestKbps
            enriched.fileSizeByte = bestSize
            if enriched.publishDate.isEmpty { enriched.publishDate = privPubDate }
            enriched.copyrightUnavailable = resolvedCopyrightUnavailable
            enriched.isOriginal = resolvedIsOriginal
            if let aaid = privObj.int64("album_audio_id") ?? privObj.int64("mixsongid"), aaid > 0, enriched.albumAudioId <= 0 {
                enriched.albumAudioId = aaid
                enriched.mixSongId = String(aaid)
            }

            if !specs.isEmpty {
                await playbackResolver.recordSongTechMeta(
                    keys: [enriched.id, primaryHash, stdHash, hqHash, sqHash, resHash],
                    meta: SongTechMeta(albumName: enriched.album, durationMs: effectiveDurMs, specs: specs)
                )
            }
            mapped.append(enriched)
        }

        return await enrichSongsAlbumNamesBatch(mapped)
    }

    public func enrichSongsAlbumNamesBatch(_ songs: [Song]) async -> [Song] {
        let missingIds = Array(Set(songs.compactMap { s -> String? in
            let aid = s.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !aid.isEmpty, aid != "0", albumNameCache[aid] == nil else { return nil }
            return aid
        }))

        if !missingIds.isEmpty {
            let chunks = stride(from: 0, to: missingIds.count, by: 40).map { Array(missingIds[$0 ..< min($0 + 40, missingIds.count)]) }
            let session = await sessionManager.context()?.session
            for chunk in chunks {
                if Task.isCancelled { break }
                let arr: [KugouJSON] = chunk.map { .object(["album_id": .string($0)]) }
                guard let resp = try? await transport.callAdvanced(
                    path: "/kmr/v2/albums",
                    session: session,
                    body: .object([
                        "data": .array(arr),
                        "fields": .string("album_id,album_name,publish_date,publish_company,sizable_cover")
                    ]),
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    headers: ["x-router": "openapi.kugou.com", "kg-tid": "255"],
                    sign: true,
                    includeDefaultParams: true,
                    idempotent: true
                ) else { continue }

                for obj in resp.data.arr("data") ?? resp.data.objects("info") {
                    guard let aid = obj.text("album_id"), !aid.isEmpty else { continue }
                    let name = KugouSongParser.cleanResolvedAlbumName(obj.text("album_name"))
                    if !name.isEmpty { albumNameCache[aid] = name }
                    let pub = KugouSongParser.normalizePublishDate(obj.text("publish_date"))
                    if !pub.isEmpty { albumPublishDateCache[aid] = pub }
                    if let comp = obj.text("publish_company"), !comp.isEmpty { albumCompanyCache[aid] = comp }
                }
            }
        }

        return songs.map { s in
            var copy = s
            let aid = s.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
            if copy.album.isEmpty, let name = albumNameCache[aid] { copy.album = name }
            if copy.publishDate.isEmpty, let pub = albumPublishDateCache[aid] { copy.publishDate = pub }
            return copy
        }
    }

    public func resolveSongAlbumMeta(for song: Song) async -> (albumName: String, albumId: String) {
        let enriched = (await enrichSongsAlbumNamesBatch([song])).first ?? song
        return (enriched.album, enriched.albumId)
    }

    /// Fetches complete technical audio details for a track, including live RFC 9639 Range header probe for sample rate & bit depth.
    public func fetchSongDetail(for song: Song) async -> SongDetailInfo {
        let enriched = (await enrichSongsPrivilegeLite([song])).first ?? song
        let albumEnriched = (await enrichSongsAlbumNamesBatch([enriched])).first ?? enriched
        let activeQuality = song.actualPlayQuality ?? albumEnriched.highestQuality

        var meta = await playbackResolver.cachedTechMeta(for: albumEnriched)
        let currentSpec = meta?.specs[activeQuality]

        if currentSpec == nil || (currentSpec?.sampleRateHz ?? 0) <= 0 {
            if let source = try? await playbackResolver.resolvePlayback(song: albumEnriched, preferredQuality: activeQuality),
               !source.url.isEmpty,
               let header = await playbackResolver.probeAudioStreamHeader(url: source.url) {
                var spec = currentSpec ?? SongStreamSpec(
                    hash: source.resolvedHash,
                    sizeBytes: source.fileSizeByte,
                    bitrateKbps: source.bitrateKbps,
                    extName: header.containerFormat.lowercased()
                )
                spec.sampleRateHz = header.sampleRateHz
                spec.bitDepth = header.bitDepth
                await playbackResolver.recordSongTechMeta(
                    keys: [albumEnriched.id, albumEnriched.hash, albumEnriched.hash128, albumEnriched.hash320, albumEnriched.hashFlac, albumEnriched.hashHiRes],
                    meta: SongTechMeta(specs: [activeQuality: spec])
                )
                meta = await playbackResolver.cachedTechMeta(for: albumEnriched)
            }
        }

        let spec = meta?.specs[activeQuality]
        let kbps = spec?.bitrateKbps ?? (albumEnriched.bitrateKbps > 0 ? albumEnriched.bitrateKbps : activeQuality.nominalBitrateKbps)
        let sizeBytes = spec?.sizeBytes ?? albumEnriched.fileSizeByte
        let sizeStr = sizeBytes > 0 ? String(format: "%.2f MB", Double(sizeBytes) / (1024.0 * 1024.0)) : "未知大小"
        let srText: String
        if let sr = spec?.sampleRateHz, sr > 0 {
            let depth = (spec?.bitDepth ?? 0) > 0 ? spec!.bitDepth : (activeQuality == .hiRes ? 24 : 16)
            srText = String(format: "%.1f kHz / %d bit", Double(sr) / 1000.0, depth)
        } else {
            srText = activeQuality == .hiRes ? "48.0 kHz / 24 bit" : "44.1 kHz / 16 bit"
        }

        return SongDetailInfo(
            song: albumEnriched,
            albumName: albumEnriched.album.isEmpty ? "单曲发行" : albumEnriched.album,
            singerName: albumEnriched.artist,
            publishTime: albumEnriched.publishDate.isEmpty ? "未知日期" : albumEnriched.publishDate,
            company: albumCompanyCache[albumEnriched.albumId] ?? meta?.company ?? "正版数字曲库",
            audioQuality: "\(activeQuality.label) (\(srText))",
            sampleRate: srText,
            bitRate: "\(kbps) kbps",
            fileSize: sizeStr,
            fileHash: (spec?.hash ?? albumEnriched.hash(for: activeQuality)).uppercased()
        )
    }

    // MARK: - Private Parsers & Lyric Extraction Helpers

    private static let lyricPunctuationChars = CharacterSet(charactersIn: "，,。！？!?、；;：:“”\"'《》【】[]()（）~～—…·")

    private static func cleanLyricKeyword(_ raw: String) -> String {
        let stripped = raw.unicodeScalars.map { lyricPunctuationChars.contains($0) ? " " : String($0) }.joined()
        let collapsed = stripped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : collapsed
    }

    public static func isLikelyLyricQuery(_ kw: String) -> Bool {
        let clean = kw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 5 else { return false }
        if clean.hasSuffix("歌单") || clean.hasSuffix("专辑") || clean.hasSuffix("合集") || clean.lowercased().hasSuffix("ost") {
            return false
        }
        let cjkCount = clean.unicodeScalars.filter { (0x4E00 ... 0x9FFF).contains($0.value) }.count
        let engWords = clean.split(whereSeparator: { !$0.isASCII || !$0.isLetter }).count
        let hasPause = clean.contains { " ，,。！？!?、".contains($0) }
        return cjkCount >= 6 || engWords >= 4 || (hasPause && (cjkCount >= 4 || engWords >= 3))
    }

    /// Extracts genuine vocal lyric body snippet around `<em>` or keyword match, stripping credit headers (`词/曲/编曲/制作人`).
    public static func extractMatchedLyricBodySnippet(
        rawLyric: String,
        keyword: String,
        songTitle: String = "",
        artist: String = ""
    ) -> (snippet: String, isBodyHit: Bool) {
        guard !rawLyric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return ("", false) }
        let cleanKw = cleanLyricKeyword(keyword)
        let kwTokens = Array(Set(cleanKw.split(separator: " ").map(String.init).filter { $0.count >= 2 }))
        let effectiveTokens = kwTokens.isEmpty ? (cleanKw.isEmpty ? [] : [cleanKw]) : kwTokens
        let compactKw = cleanKw.replacingOccurrences(of: " ", with: "").lowercased()
        let normTitle = songTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let creditPrefixes = [
            "词:", "词：", "作词:", "作词：", "曲:", "曲：", "作曲:", "作曲：", "编曲:", "编曲：",
            "制作人:", "制作人：", "制作:", "制作：", "混音:", "混音：", "和声:", "和声：",
            "吉他:", "吉他：", "贝斯:", "贝斯：", "录音:", "录音：", "母带:", "母带：",
            "出品:", "出品：", "发行:", "发行：", "监制:", "监制：", "原唱:", "原唱：", "演唱:", "演唱：",
            "op:", "sp:", "lyricist:", "composer:", "arranger:", "producer:"
        ]

        let rawLines = rawLyric
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let timeTagRegex = try? NSRegularExpression(pattern: "\\[\\d{1,2}:\\d{2}(?:\\.\\d{1,3})?\\]")

        var bodyLines: [(plain: String, hasEm: Bool, compact: String)] = []
        for (idx, line) in rawLines.enumerated() {
            let hasEm = line.localizedCaseInsensitiveContains("<em>")
            var plain = KugouSongParser.stripHtmlTags(line)
            if let regex = timeTagRegex {
                plain = regex.stringByReplacingMatches(in: plain, range: NSRange(location: 0, length: (plain as NSString).length), withTemplate: "")
            }
            plain = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !plain.isEmpty else { continue }
            let lower = plain.lowercased()
            let trimmedOpen = lower.trimmingCharacters(in: CharacterSet(charactersIn: "[(【"))
            let isHeader = creditPrefixes.contains(where: { trimmedOpen.hasPrefix($0) })
                || (idx == 0 && plain.contains(" - ") && ((!normTitle.isEmpty && lower.contains(normTitle)) || (!normArtist.isEmpty && lower.contains(normArtist))))
                || (idx <= 2 && (lower.contains("词：") || lower.contains("曲：") || lower.contains("编曲：") || lower.contains("制作人：")))
            if isHeader { continue }
            let compact = cleanLyricKeyword(plain).replacingOccurrences(of: " ", with: "").lowercased()
            bodyLines.append((plain, hasEm, compact))
        }
        guard !bodyLines.isEmpty else { return ("", false) }

        var bestIdx = -1
        var bestScore = -1
        for (idx, info) in bodyLines.enumerated() {
            var sc = 0
            if compactKw.count >= 2 && info.compact.contains(compactKw) { sc += 200 }
            let hits = effectiveTokens.filter { info.plain.localizedCaseInsensitiveContains($0) }.count
            if hits > 0 { sc += hits * 65 }
            if info.hasEm { sc += 90 }
            if sc > bestScore {
                bestScore = sc
                bestIdx = idx
            }
        }
        guard bestIdx >= 0 && bestScore >= 65 else { return ("", false) }

        let primary = bodyLines[bestIdx].plain
        let nextLine: String? = (bestIdx + 1 < bodyLines.count) ? bodyLines[bestIdx + 1].plain : nil
        let combined: String
        if let nl = nextLine, (2 ... 28).contains(nl.count), primary.count + nl.count + 3 <= 48 {
            combined = "\(primary) · \(nl)"
        } else {
            combined = primary
        }
        if combined.count <= 48 { return (combined, true) }
        return (String(combined.prefix(45)) + "…", true)
    }

    private static func scoreLyricOriginalPriority(
        song: Song,
        cleanKeyword: String,
        originalIndex: Int,
        isBodyHit: Bool,
        isOriginalFlag: Bool,
        inGeneralEngine: Bool
    ) -> Int {
        var score = 1000 - originalIndex * 10
        if KugouSongParser.isCoverOrRemixSong(song) { score -= 560 }
        else if KugouSongParser.isAccompanimentSong(song) { score -= 480 }
        else if KugouSongParser.isLiveVersionSong(song) { score -= 380 }
        if isOriginalFlag { score += 160 }
        if inGeneralEngine && isBodyHit { score += 320 }
        if !song.album.isEmpty && !song.album.contains("单曲") && !song.album.contains("网络") { score += 50 }
        if song.isHiRes { score += 50 } else if song.isLossless { score += 35 }
        if isBodyHit && !song.matchedLyricSnippet.isEmpty {
            score += 240
            let compactSnippet = cleanLyricKeyword(song.matchedLyricSnippet).replacingOccurrences(of: " ", with: "").lowercased()
            let compactKw = cleanLyricKeyword(cleanKeyword).replacingOccurrences(of: " ", with: "").lowercased()
            if compactKw.count >= 3 && compactSnippet.contains(compactKw) { score += 260 }
        } else {
            score -= 220
        }
        return score
    }

    private static func collectSongsFromMixedNode(_ node: KugouJSON, into out: inout [Song], depth: Int = 0) {
        guard depth <= 5 else { return }
        switch node {
        case .array(let arr):
            for el in arr { collectSongsFromMixedNode(el, into: &out, depth: depth + 1) }
        case .object(let map):
            let hasAudio = map["FileHash"] != nil || map["hash"] != nil || map["SQFileHash"] != nil
                || map["HQFileHash"] != nil || map["ResFileHash"] != nil || map["audio_info"] != nil
            let hasName = map["SongName"] != nil || map["songname"] != nil || map["song_name"] != nil || map["FileName"] != nil
            if hasAudio && hasName {
                let parsed = KugouSongParser.parseSong(node)
                if !parsed.title.isEmpty && parsed.title != "未知歌曲" && (!parsed.hash.isEmpty || !parsed.id.isEmpty) {
                    out.append(parsed)
                }
            }
            for (k, v) in map where k != "Grp" {
                if v.arrayValue != nil || v.objectValue != nil {
                    collectSongsFromMixedNode(v, into: &out, depth: depth + 1)
                }
            }
        default:
            break
        }
    }

    private func parseAlbumItems(_ root: KugouJSON) -> [AlbumItem] {
        let arr = root.objects("lists") + root.objects("info") + root.objects("data") + root.objects("albums")
        var seen = Set<String>()
        return arr.compactMap { obj in
            let id = (obj.text("albumid") ?? obj.text("album_id") ?? obj.text("AlbumID") ?? obj.text("id") ?? "").trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, id != "0", seen.insert(id).inserted else { return nil }
            return AlbumItem(
                id: id,
                name: KugouSongParser.stripHtmlEm(obj.text("albumname") ?? obj.text("album_name") ?? obj.text("name") ?? "精选专辑"),
                artist: KugouSongParser.stripHtmlEm(obj.text("singername") ?? obj.text("author_name") ?? obj.text("singer") ?? "未知歌手"),
                coverUrl: KugouSongParser.imageUrl(obj.text("img") ?? obj.text("pic") ?? obj.text("imgurl") ?? obj.text("sizable_cover")),
                songCount: obj.number("songcount") ?? obj.number("song_count") ?? 0,
                publishDate: KugouSongParser.normalizePublishDate(obj.text("publishtime") ?? obj.text("publish_date")),
                intro: KugouSongParser.stripHtmlEm(obj.text("intro") ?? ""),
                company: obj.text("publish_company") ?? obj.text("company") ?? ""
            )
        }
    }

    private func parseArtistItems(_ root: KugouJSON) -> [ArtistItem] {
        let arr = root.objects("lists") + root.objects("info") + root.objects("author") + root.objects("singer")
        var seen = Set<String>()
        return arr.compactMap { obj in
            let base = obj.obj("base")
            let id = (obj.text("AuthorID") ?? obj.text("author_id") ?? obj.text("singerid") ?? base?.text("author_id") ?? obj.text("id") ?? "").trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, id != "0", seen.insert(id).inserted else { return nil }
            guard let rawName = obj.text("AuthorName") ?? obj.text("author_name") ?? obj.text("singername") ?? base?.text("author_name") ?? obj.text("name") else {
                return nil
            }
            return ArtistItem(
                id: id,
                name: KugouSongParser.stripHtmlEm(rawName),
                avatarUrl: KugouSongParser.imageUrl(obj.text("Avatar") ?? obj.text("avatar") ?? obj.text("SizableAvatar") ?? obj.text("imgurl") ?? base?.text("sizable_avatar")),
                songCount: obj.number("AudioCount") ?? obj.number("audio_count") ?? obj.number("songcount") ?? 0,
                albumCount: obj.number("AlbumCount") ?? obj.number("album_count") ?? obj.number("albumcount") ?? 0,
                intro: KugouSongParser.stripHtmlEm(obj.text("intro") ?? "")
            )
        }
    }
}
