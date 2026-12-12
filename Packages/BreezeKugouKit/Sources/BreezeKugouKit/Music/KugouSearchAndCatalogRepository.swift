import Foundation
import BreezeCore

// MARK: - KugouSearchAndCatalogRepository

/// Search, catalog browsing, metadata enrichment, and version-folding engine aligned with:
/// - `MusicRepoSearchApi.kt` & `KugouSearchVersionAndLyricApi.kt`
/// - `MusicRepoCatalogApi.kt` & `MusicRepoMetadataEnricher.kt`
///
/// Key capabilities:
/// - Complex search with automatic `SearchIntent` inference, delisted track purge, and official-original priority ranking;
/// - O(N) exact song version folding (`groupSongsByOriginalVersion`) with strict artist boundary matching
///   to prevent near-homonym artists from ever being collapsed together;
/// - Multi-engine lyric search (`searchByLyric` + `fuseLyricSearchIntoSongs`), hot keywords & live suggestions;
/// - Artist & Album detail/tracks/albums with unlimited pagination, artist follow/unfollow (`rsaEncryptPKCS1`);
/// - Batch metadata enrichment (`enrichSongsPrivilegeLite`, `enrichSongsAlbumNamesBatch`, `resolveSongAlbumMeta`,
///   `batchFetchSongLanguageAndTags`, `songDetail`, `fetchSongDetail` with RFC 9639 header probe).
public actor KugouSearchAndCatalogRepository {
    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let playbackResolver: KugouPlaybackResolver

    private var albumNameCache: [String: String] = [:]
    private var albumPublishDateCache: [String: String] = [:]
    private var albumCompanyCache: [String: String] = [:]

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
        let ranked = Self.rankSearchSongsOriginalFirst(cleanSongs, keyword: cleanKw)
        return SearchResult(songs: ranked, total: total, page: page, pageSize: pageSize)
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

    // MARK: - O(N) Exact Version Folding With Strict Artist Boundary

    /// Groups alternate versions (Live, Acoustic, Remaster, DJ, etc.) under the same studio original track in O(N) time.
    /// Strictly matches BOTH normalized base song title AND canonical primary artist name boundary so different artists
    /// sharing a similar name (e.g. `"周杰"` vs `"周杰伦"`) or covering the same title are NEVER wrongly collapsed.
    public static func groupSongsByOriginalVersion(_ songs: [Song]) -> [SearchSongVersionGroup] {
        guard !songs.isEmpty else { return [] }
        var groupIndexByKey: [String: Int] = [:]
        groupIndexByKey.reserveCapacity(songs.count)
        var primaries: [Song] = []
        var versionsByGroup: [[Song]] = []

        for song in songs {
            let baseTitle = KugouSongParser.extractBaseSongTitle(song.title)
            let primaryArtist = Self.canonicalStrictPrimaryArtistKey(song.artist)
            guard !baseTitle.isEmpty, !primaryArtist.isEmpty else {
                primaries.append(song)
                versionsByGroup.append([])
                continue
            }

            let foldKey = "\(baseTitle)\u{0000}\(primaryArtist)"
            if let existingIdx = groupIndexByKey[foldKey] {
                let currentPrimary = primaries[existingIdx]
                // Promote studio original over derivative if a cleaner original appears later
                if Self.versionCanonicalWeight(song) > Self.versionCanonicalWeight(currentPrimary) {
                    primaries[existingIdx] = song
                    versionsByGroup[existingIdx].insert(currentPrimary, at: 0)
                } else {
                    versionsByGroup[existingIdx].append(song)
                }
            } else {
                let idx = primaries.count
                groupIndexByKey[foldKey] = idx
                primaries.append(song)
                versionsByGroup.append([])
            }
        }

        return primaries.indices.map { i in
            SearchSongVersionGroup(primary: primaries[i], versions: versionsByGroup[i])
        }
    }

    private static func canonicalStrictPrimaryArtistKey(_ rawArtist: String) -> String {
        guard let first = KugouSongParser.splitArtists(rawArtist).first else { return "" }
        // Strip parenthetical English/alias suffix strictly after main name, then exact normalize
        let stripped: String
        if let openIdx = first.firstIndex(where: { $0 == "(" || $0 == "（" }), openIdx > first.startIndex {
            stripped = String(first[..<openIdx])
        } else {
            stripped = first
        }
        return KugouSongParser.normalizeSearchToken(stripped)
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

    // MARK: - Complex Search, Multi-Engine Lyric Search, Hot & Suggest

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
            if cleanKw.count >= 4 && (Self.isLikelyLyricQuery(cleanKw) && exactTitleHits == 0 || (rankedSongs.count < 5 && exactTitleHits == 0)) {
                if let lyricSongs = try? await searchByLyric(keyword: cleanKw, page: 1, pageSize: 20).songs, !lyricSongs.isEmpty {
                    rankedSongs = KugouSongParser.deduplicateSongs(lyricSongs + rankedSongs)
                }
            }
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

    /// Dedicated multi-engine lyric search (`/v1/search/lyric` + original-song scoring).
    public func searchByLyric(keyword: String, page: Int = 1, pageSize: Int = 30) async throws -> SearchResult {
        let cleanKw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKw.isEmpty else { return SearchResult() }
        let session = await sessionManager.context()?.session

        let resp = try await transport.callAdvanced(
            path: "/v1/search/lyric",
            session: session,
            query: [
                "keyword": cleanKw,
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

        let rawItems = resp.data.objects("lists") + resp.data.objects("info")
        var songs: [Song] = []
        for obj in rawItems {
            var song = KugouSongParser.parseSong(obj)
            let lyricSnippet = KugouSongParser.stripHtmlTags(
                obj.text("lyric") ?? obj.text("matched_lyric") ?? obj.text("highlight_lyric") ?? ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            if !lyricSnippet.isEmpty {
                song.matchedLyricSnippet = lyricSnippet
            }
            if song.hasCopyright && (!song.hash.isEmpty || !song.id.isEmpty) {
                songs.append(song)
            }
        }
        let ranked = Self.rankSearchSongsOriginalFirst(KugouSongParser.deduplicateSongs(songs), keyword: cleanKw)
        let total = resp.data.number("total") ?? ranked.count
        return SearchResult(songs: ranked, total: total, page: page, pageSize: pageSize)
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

    // MARK: - Metadata Enricher (`privilege_lite`, Album Names, Language/Tags, Technical SongDetail)

    /// Batch enriches tracks with exact HQ/SQ/Hi-Res hashes, file sizes, bitrates, covers, and copyright status via `/v2/get_res_privilege/lite`.
    public func enrichSongsPrivilegeLite(_ songs: [Song]) async -> [Song] {
        guard !songs.isEmpty else { return [] }
        let session = await sessionManager.context()?.session
        var updatedByHash: [String: Song] = [:]

        let chunks = stride(from: 0, to: songs.count, by: 50).map { Array(songs[$0 ..< min($0 + 50, songs.count)]) }
        for chunk in chunks {
            if Task.isCancelled { break }
            let resources: [KugouJSON] = chunk.compactMap { s in
                let h = KugouSongParser.cleanHash(s.hash).lowercased()
                guard !h.isEmpty else { return nil }
                return .object([
                    "hash": .string(h),
                    "type": .string("audio"),
                    "album_id": .int(Int64(s.albumId) ?? 0),
                    "album_audio_id": .int(s.albumAudioId)
                ])
            }
            guard !resources.isEmpty else { continue }
            guard let resp = try? await transport.callAdvanced(
                path: "/v2/get_res_privilege/lite",
                session: session,
                body: .object([
                    "appid": .int(Int64(KugouSigner.appID)),
                    "area_code": .string("1"),
                    "behavior": .string("play"),
                    "clientver": .string(String(KugouSigner.clientVersion)),
                    "need_hash_offset": .int(1),
                    "relate": .int(1),
                    "resource": .array(resources)
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "media.store.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            ) else { continue }

            let items = resp.data.arr("data") ?? resp.body.arr("data") ?? []
            for item in items {
                guard let reqHash = item.text("hash")?.lowercased(), !reqHash.isEmpty else { continue }
                let orig = chunk.first { $0.hash.lowercased() == reqHash } ?? KugouSongParser.parseSong(item)
                var enriched = orig
                var specs: [AudioQuality: SongStreamSpec] = [:]

                let goods = item.objects("relate_goods")
                for g in goods {
                    let level = g.number("level") ?? 0
                    let gHash = KugouSongParser.cleanHash(g.text("hash")).lowercased()
                    let info = g.obj("info")
                    let fSize = info?.int64("filesize") ?? g.int64("filesize") ?? 0
                    let br = info?.number("bitrate") ?? g.number("bitrate") ?? 0
                    let ext = info?.text("extname") ?? g.text("extname") ?? ""
                    guard !gHash.isEmpty else { continue }

                    switch level {
                    case 1, 2:
                        if enriched.hash128.isEmpty { enriched.hash128 = gHash }
                        if fSize > 0 { enriched.fileSize128 = fSize }
                        specs[.standard] = SongStreamSpec(hash: gHash, sizeBytes: fSize, bitrateKbps: br, extName: ext)
                    case 4:
                        enriched.hash320 = gHash
                        if fSize > 0 { enriched.fileSize320 = fSize }
                        specs[.high] = SongStreamSpec(hash: gHash, sizeBytes: fSize, bitrateKbps: br, extName: ext)
                    case 5:
                        enriched.hashFlac = gHash
                        enriched.isLossless = true
                        if fSize > 0 { enriched.fileSizeFlac = fSize }
                        specs[.lossless] = SongStreamSpec(hash: gHash, sizeBytes: fSize, bitrateKbps: br, extName: ext)
                    case 6:
                        enriched.hashHiRes = gHash
                        enriched.isHiRes = true
                        enriched.isLossless = true
                        specs[.hiRes] = SongStreamSpec(hash: gHash, sizeBytes: fSize, bitrateKbps: br, extName: ext)
                    default:
                        break
                    }
                }

                if let cover = item.obj("trans_param")?.text("union_cover") ?? item.obj("info")?.text("image"),
                   enriched.coverUrl.isEmpty {
                    enriched.coverUrl = KugouSongParser.imageUrl(cover)
                }
                if let albName = item.text("albumname") ?? item.obj("info")?.text("album_name"),
                   enriched.album.isEmpty {
                    enriched.album = KugouSongParser.cleanResolvedAlbumName(albName)
                }
                if let lang = item.obj("trans_param")?.text("language"), enriched.language.isEmpty {
                    enriched.language = lang
                }
                var qSet = Set(enriched.availableQualities)
                for q in specs.keys { qSet.insert(q) }
                enriched.availableQualities = Array(qSet).sorted()
                updatedByHash[reqHash] = enriched

                if !specs.isEmpty {
                    await playbackResolver.recordSongTechMeta(
                        keys: [enriched.id, enriched.hash, enriched.hash128, enriched.hash320, enriched.hashFlac, enriched.hashHiRes],
                        meta: SongTechMeta(albumName: enriched.album, durationMs: enriched.durationMs, specs: specs)
                    )
                }
            }
        }

        return songs.map { s in
            updatedByHash[s.hash.lowercased()] ?? s
        }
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

    // MARK: - Private Parsers

    private static func isLikelyLyricQuery(_ kw: String) -> Bool {
        kw.count >= 6 && (kw.contains(" ") || kw.unicodeScalars.filter { (0x4E00 ... 0x9FFF).contains($0.value) }.count >= 7)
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
