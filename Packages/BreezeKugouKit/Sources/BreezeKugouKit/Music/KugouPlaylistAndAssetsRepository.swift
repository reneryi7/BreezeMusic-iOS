import Foundation
import BreezeCore

// MARK: - Playlist Fetch & Add Result Models

public struct PlaylistSongsFetchResult: Hashable, Sendable {
    public let songs: [Song]
    public let reportedTotal: Int
    public let rawSlotCount: Int
    public let shieldedCount: Int
    public let isComplete: Bool
    public let listVersion: Int64

    public init(
        songs: [Song] = [],
        reportedTotal: Int = 0,
        rawSlotCount: Int = 0,
        shieldedCount: Int = 0,
        isComplete: Bool = true,
        listVersion: Int64 = 0
    ) {
        self.songs = songs
        self.reportedTotal = reportedTotal
        self.rawSlotCount = rawSlotCount
        self.shieldedCount = shieldedCount
        self.isComplete = isComplete
        self.listVersion = listVersion
    }
}

public struct AddPlaylistSongResult: Hashable, Sendable {
    public let success: Bool
    public let fileId: Int64
    public let listVersion: Int64

    public init(success: Bool, fileId: Int64 = 0, listVersion: Int64 = 0) {
        self.success = success
        self.fileId = fileId
        self.listVersion = listVersion
    }
}

// MARK: - KugouPlaylistAndAssetsRepository

/// Full playlist management, low-traffic large-playlist sync & user assets repository aligned 1:1 with:
/// - `MusicRepoPlaylistApi.kt` & `KugouPlaylistCloudSyncApi.kt`
/// - `MusicRepoUserAssetsApi.kt` & `KugouListenRankAndPrefApi.kt`
public actor KugouPlaylistAndAssetsRepository {
    private static let kugouImageUploadSalt = "hewry678WEK23D"

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let catalogRepo: KugouSearchAndCatalogRepository

    private var collectedMetaCache: [String: Playlist] = [:]

    public init(
        transport: KugouTransport,
        sessionManager: KugouSessionManager,
        catalogRepo: KugouSearchAndCatalogRepository
    ) {
        self.transport = transport
        self.sessionManager = sessionManager
        self.catalogRepo = catalogRepo
    }

    // MARK: - Pure Static Helpers (Testable)

    /// Restores official Kugou cloud track ordering (`cloudSortOrder > 0` ascending first, then new tracks by `addTimeSec` desc -> `fileId` desc -> reverse array index).
    public static func sortCloudPlaylistTracksToOfficialOrder(_ tracks: [Song]) -> [Song] {
        guard tracks.count > 1 else { return tracks }
        return tracks.enumerated().sorted { lhs, rhs in
            let lSort = max(0, lhs.element.cloudSortOrder)
            let rSort = max(0, rhs.element.cloudSortOrder)
            if lSort != rSort { return lSort < rSort }
            if lhs.element.addTimeSec != rhs.element.addTimeSec { return lhs.element.addTimeSec > rhs.element.addTimeSec }
            if lhs.element.fileId != rhs.element.fileId { return lhs.element.fileId > rhs.element.fileId }
            return lhs.offset > rhs.offset
        }.map(\.element)
    }

    /// Stable entry-level dedup key prioritizing unique `fileId`, then `(origMixSongId, origRawHash)`, never collapsing distinct tracks that share an enriched FLAC hash.
    public static func playlistTrackDedupKey(
        song: Song,
        origFileId: Int64? = nil,
        origMixSongId: Int64? = nil,
        origRawHash: String? = nil
    ) -> String {
        let fid = origFileId ?? song.fileId
        if fid > 0 { return "fid_\(fid)" }
        let mix = origMixSongId ?? song.albumAudioId
        let rawH = (origRawHash ?? (song.hash128.isEmpty ? song.hash : song.hash128))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if mix > 0 { return rawH.isEmpty ? "mix_\(mix)" : "mix_\(mix)_\(rawH)" }
        if !rawH.isEmpty { return "raw_\(rawH)" }
        if !song.hash.isEmpty { return "h_\(song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())" }
        return "id_\(song.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    public static func playlistFileIdLookupKey(_ song: Song) -> String {
        let primary = (song.hash128.isEmpty ? song.hash : song.hash128).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !primary.isEmpty { return "h:\(primary)" }
        if song.albumAudioId > 0 { return "m:\(song.albumAudioId)" }
        let id = song.id.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? "" : "id:\(id)"
    }

    public static func computeKugouImageUploadMd5(dateStr: String) -> String {
        KugouSigner.md5("\(dateStr.trimmingCharacters(in: .whitespacesAndNewlines))\(kugouImageUploadSalt)")
    }

    public static func normalizeKugouStdMusicPicPath(_ rawCoverUrl: String?) -> String? {
        guard let rawCoverUrl else { return nil }
        let withoutQuery = rawCoverUrl
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "?", maxSplits: 1).first?
            .split(separator: "#", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !withoutQuery.isEmpty else { return nil }
        let lower = withoutQuery.lowercased()
        if lower.hasPrefix("file:") || lower.hasPrefix("content:")
            || lower.contains("singerimg") || lower.contains("/custom/")
            || lower.hasPrefix("custom/") || lower.contains("..") {
            return nil
        }
        let isStdMusic = lower.hasPrefix("stdmusic/")
            || ((lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("//"))
                && (lower.contains("kugou.com/") || lower.contains("kgimg.com/"))
                && lower.contains("/stdmusic/"))
        guard isStdMusic else { return nil }
        guard let fileName = withoutQuery.split(separator: "/").last.map(String.init),
              !fileName.isEmpty, fileName.contains(".") else { return nil }
        let ext = fileName.split(separator: ".").last?.lowercased() ?? ""
        guard ["jpg", "jpeg", "png", "webp"].contains(ext) else { return nil }
        return "stdmusic/\(fileName)"
    }

    // MARK: - User Playlists (Paginated 1..50, Dual-Route, listVersion & updateTimeSec)

    public func fetchUserPlaylists(expectedContext: AccountContext? = nil) async throws -> [Playlist] {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let pageSize = 100
            var useFallbackPath = false
            var allPlaylists: [Playlist] = []
            var seenKeys = Set<String>()

            for page in 1 ... 50 {
                try Task.checkCancellation()
                let reqBody: KugouJSON = .object([
                    "total_ver": .int(979),
                    "type": .int(2),
                    "page": .int(Int64(page)),
                    "pagesize": .int(Int64(pageSize))
                ])
                let resp: KugouApiResponse
                if !useFallbackPath {
                    let primary = try? await self.transport.call(
                        path: "/v7/get_all_list",
                        session: session,
                        query: ["plat": "1"],
                        body: reqBody,
                        method: "POST",
                        headers: ["x-router": "cloudlist.service.kugou.com"],
                        idempotent: true
                    )
                    try primary?.throwIfInvalidSession()
                    if let primary, primary.success {
                        resp = primary
                    } else {
                        let fallback = try? await self.transport.call(
                            path: "/cloudlist.service/v7/get_all_list",
                            session: session,
                            query: ["plat": "1"],
                            body: reqBody,
                            method: "POST",
                            idempotent: true
                        )
                        try fallback?.throwIfInvalidSession()
                        if let fallback, fallback.success {
                            useFallbackPath = true
                            resp = fallback
                        } else if page > 1 {
                            break
                        } else if let primary {
                            try primary.requireSuccess(fallback: "获取个人歌单失败")
                            break
                        } else if let fallback {
                            try fallback.requireSuccess(fallback: "获取个人歌单失败")
                            break
                        } else {
                            throw KugouApiError(message: "歌单列表请求失败，请检查网络后重试")
                        }
                    }
                } else {
                    guard let fallback = try? await self.transport.call(
                        path: "/cloudlist.service/v7/get_all_list",
                        session: session,
                        query: ["plat": "1"],
                        body: reqBody,
                        method: "POST",
                        idempotent: true
                    ) else { break }
                    try fallback.throwIfInvalidSession()
                    guard fallback.success else { break }
                    resp = fallback
                }

                let topTotalVer = resp.data.int64("total_ver") ?? resp.body.int64("total_ver") ?? 0
                let rawInfo = resp.data.objects("info") + resp.data.objects("list")
                if rawInfo.isEmpty { break }

                var addedInPage = 0
                for obj in rawInfo {
                    let isDef = obj.number("is_def") ?? 0
                    let rawTitle = (obj.text("name") ?? obj.text("listname") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if isDef == 1 || rawTitle == "默认收藏" || rawTitle.isEmpty { continue }

                    let listId = obj.int64("listid") ?? 0
                    let isLiked = (listId == 2) || (isDef == 2) || rawTitle == "我喜欢"
                    let isFav = (obj.text("type") == "1") || (obj.number("type") == 1)
                    let isCreatedByMe = !isFav
                    let createUid = obj.text("list_create_userid") ?? ""
                    let createLid = obj.text("list_create_listid") ?? ""
                    let createGid = KugouSongParser.decodeGcidIfNeeded(obj.text("list_create_gid") ?? "")
                    let rawGid = KugouSongParser.decodeGcidIfNeeded(obj.text("global_collection_id") ?? "")
                    let gid = (isFav && createGid.lowercased().hasPrefix("collection_"))
                        ? createGid
                        : (rawGid.isEmpty ? createGid : rawGid)
                    let specialId = obj.text("specialid") ?? ""
                    let rawPic = obj.text("pic") ?? obj.text("cover") ?? ""
                    let cover = KugouSongParser.imageUrl(rawPic)
                    let isCustomCover = !rawPic.isEmpty && (
                        obj.number("is_custom_pic") == 1
                            || obj.number("custom_pic") == 1
                            || Playlist.isCustomPlaylistCoverUrl(rawPic)
                            || Playlist.isCustomPlaylistCoverUrl(cover)
                    )
                    let itemListVer = max(0, obj.int64("list_ver") ?? obj.int64("ver") ?? 0)
                    let itemUpdateSec = max(0, obj.int64("update_time") ?? obj.int64("updatetime") ?? obj.int64("m_time") ?? 0)
                    let itemTotalVer = (obj.int64("total_ver").flatMap { $0 > 0 ? $0 : nil }) ?? topTotalVer

                    var pl = Playlist(
                        id: gid.isEmpty ? (createLid.isEmpty ? String(listId) : createLid) : gid,
                        title: rawTitle,
                        coverUrl: cover,
                        trackCount: max(0, obj.number("count") ?? 0),
                        playCount: obj.text("play_count") ?? "",
                        description: obj.text("intro") ?? "",
                        creatorName: obj.text("list_create_username") ?? "",
                        isCreatedByMe: isCreatedByMe,
                        isFavorite: isFav,
                        isLiked: isLiked,
                        listId: listId,
                        globalCollectionId: gid,
                        totalVersion: itemTotalVer,
                        listCreateUserid: createUid,
                        listCreateListid: createLid,
                        listCreateGid: createGid,
                        specialId: specialId == "0" ? "" : specialId,
                        isLocalOnly: false,
                        hasCustomCover: isCustomCover,
                        listVersion: itemListVer,
                        updateTimeSec: itemUpdateSec
                    )
                    if isFav, let cached = await self.peekCollectedMeta(for: pl) {
                        if pl.coverUrl.isEmpty { pl.coverUrl = cached.coverUrl }
                        if pl.trackCount <= 0 { pl.trackCount = cached.trackCount }
                        if pl.playCount.isEmpty { pl.playCount = cached.playCount }
                        if pl.description.isEmpty { pl.description = cached.description }
                        if pl.creatorName.isEmpty { pl.creatorName = cached.creatorName }
                        if pl.specialId.isEmpty { pl.specialId = cached.specialId }
                    }
                    let dedupKey = pl.listId > 0 ? "lid_\(pl.listId)" : "id_\(pl.id)"
                    if seenKeys.insert(dedupKey).inserted {
                        allPlaylists.append(pl)
                        await self.cachePlaylistMeta(pl)
                        addedInPage += 1
                    }
                }
                if rawInfo.count < pageSize || addedInPage == 0 { break }
            }
            return allPlaylists
        }
    }

    // MARK: - Playlist Songs (Incremental Reuse + Cloud /v4/get_list_all_file_v3 Official Order + Public Paging)

    public func fetchPlaylistSongsDetailed(
        playlist: Playlist,
        expectedContext: AccountContext? = nil,
        existingTracksHint: [Song] = [],
        onProgress: (@Sendable ([Song]) async -> Void)? = nil
    ) async throws -> PlaylistSongsFetchResult {
        let resolvedCtx: AccountContext?
        if let expectedContext {
            resolvedCtx = expectedContext
        } else {
            resolvedCtx = await sessionManager.context()
        }
        let session = resolvedCtx?.session
        let effectiveGid = KugouSongParser.decodeGcidIfNeeded(
            (playlist.isFavorite && playlist.listCreateGid.lowercased().hasPrefix("collection_"))
                ? playlist.listCreateGid
                : (!playlist.globalCollectionId.isEmpty ? playlist.globalCollectionId : (!playlist.listCreateGid.isEmpty ? playlist.listCreateGid : playlist.id))
        )

        // 1. User-owned / Liked playlist: authoritative private cloud endpoint /v4/get_list_all_file_v3 (type=0)
        if (playlist.isCreatedByMe || playlist.isLiked), let session {
            let ownListId = playlist.resolveEffectiveListId()
            if ownListId > 0 {
                if let cloud = try? await fetchCloudPlaylistTracksDetailed(
                    listId: ownListId,
                    type: 0,
                    session: session,
                    existingTracksHint: existingTracksHint,
                    onProgress: onProgress
                ), !cloud.songs.isEmpty || !effectiveGid.lowercased().hasPrefix("collection_") {
                    return cloud
                }
            }
        }

        // 2. Public collection unlimited paged fetch (/pubsongs/v2/get_other_list_file_nofilt)
        var result = try await fetchPublicPlaylistSongsAllDetailed(
            collectionId: effectiveGid,
            session: session,
            existingTracksHint: existingTracksHint,
            onProgress: onProgress
        )

        // 3. Favorited playlist authoritative backfill if public endpoint returned incomplete slots
        let accounted = max(result.songs.count + result.shieldedCount, result.rawSlotCount)
        if playlist.isFavorite && !playlist.isCreatedByMe && playlist.listId > 0, let session,
           (result.songs.isEmpty || !result.isComplete || (playlist.trackCount > 0 && accounted < playlist.trackCount)) {
            if let cloudFav = try? await fetchCloudPlaylistTracksDetailed(
                listId: playlist.listId,
                type: 1,
                session: session,
                existingTracksHint: existingTracksHint,
                onProgress: result.songs.isEmpty ? onProgress : nil
            ), !cloudFav.songs.isEmpty {
                var merged: [Song] = []
                var seen = Set<String>()
                for s in (result.songs + cloudFav.songs) {
                    if seen.insert(Self.playlistTrackDedupKey(song: s)).inserted { merged.append(s) }
                }
                result = PlaylistSongsFetchResult(
                    songs: merged,
                    reportedTotal: max(result.reportedTotal, cloudFav.reportedTotal, playlist.trackCount),
                    rawSlotCount: max(result.rawSlotCount, cloudFav.rawSlotCount),
                    shieldedCount: max(result.shieldedCount, cloudFav.shieldedCount),
                    isComplete: result.isComplete || cloudFav.isComplete,
                    listVersion: max(result.listVersion, cloudFav.listVersion)
                )
            }
        }

        return result
    }

    public func fetchPlaylistInfo(playlistId: String) async throws -> Playlist? {
        let cleanId = KugouSongParser.decodeGcidIfNeeded(playlistId.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !cleanId.isEmpty else { return nil }
        let session = await sessionManager.context()?.session

        var entryMap: [String: KugouJSON] = ["global_collection_id": .string(cleanId)]
        if let sid = Int64(cleanId), sid > 0 {
            entryMap["specialid"] = .int(sid)
        }
        let body: KugouJSON = .object([
            "data": .array([.object(entryMap)]),
            "userid": .int(Int64(session?.userId ?? "0") ?? 0),
            "token": .string(session?.token ?? "")
        ])

        var gatewayPlaylist: Playlist? = nil
        if let resp = try? await transport.callAdvanced(
            path: "/v3/get_list_info",
            session: session,
            body: body,
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "pubsongs.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ), resp.success {
            let info = resp.data.arr("data")?.first ?? resp.data.obj("data") ?? resp.data
            let title = KugouSongParser.stripHtmlEm(info.text("name") ?? info.text("listname") ?? info.text("specialname") ?? "")
            let rawPic = info.text("pic") ?? info.text("cover") ?? info.text("img") ?? info.text("imgurl") ?? info.text("flexible_cover")
            let count = info.number("count") ?? info.number("songcount") ?? info.number("song_count") ?? 0
            if !title.isEmpty || !(rawPic ?? "").isEmpty || count > 0 {
                let gid = info.text("global_collection_id") ?? info.text("list_create_gid") ?? cleanId
                let specialId = (info.text("specialid") == "0") ? "" : (info.text("specialid") ?? "")
                gatewayPlaylist = Playlist(
                    id: gid.isEmpty ? cleanId : gid,
                    title: title.isEmpty ? "精选歌单" : title,
                    coverUrl: KugouSongParser.imageUrl(rawPic),
                    trackCount: count,
                    playCount: info.text("play_count") ?? info.text("playcount") ?? "",
                    description: info.text("intro") ?? info.text("description") ?? info.text("special_desc") ?? "",
                    creatorName: info.text("nickname") ?? info.text("username") ?? info.text("list_create_username") ?? "",
                    isCreatedByMe: false,
                    isFavorite: false,
                    isLiked: false,
                    globalCollectionId: gid.isEmpty ? cleanId : gid,
                    listCreateUserid: info.text("list_create_userid") ?? info.text("userid") ?? "",
                    listCreateListid: info.text("list_create_listid") ?? info.text("listid") ?? specialId,
                    listCreateGid: gid.isEmpty ? cleanId : gid,
                    specialId: specialId
                )
            }
        }
        if let gw = gatewayPlaylist {
            cachePlaylistMeta(gw)
            if !gw.description.isEmpty && !gw.specialId.isEmpty && gw.globalCollectionId.lowercased().hasPrefix("collection_") {
                return gw
            }
        }

        // CDN fallback when a valid positive numeric specialId is available
        let numericSpecialId: String? = {
            if let sid = gatewayPlaylist?.specialId, !sid.isEmpty, Int64(sid) ?? 0 > 0 { return sid }
            if Int64(cleanId) ?? 0 > 0 { return cleanId }
            return nil
        }()
        if let sid = numericSpecialId,
           let cdnResp = try? await transport.callAdvanced(
            path: "/api/v3/special/info",
            query: ["version": "9108", "specialid": sid, "plat": "0"],
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
           ), cdnResp.success {
            let info = cdnResp.data.obj("data") ?? cdnResp.data
            let name = KugouSongParser.stripHtmlEm(info.text("specialname") ?? info.text("name") ?? "精选歌单")
            let gid = info.text("global_collection_id") ?? info.text("global_specialid") ?? info.text("gid") ?? cleanId
            let cdnPl = Playlist(
                id: gid.isEmpty ? cleanId : gid,
                title: name,
                coverUrl: KugouSongParser.imageUrl(info.text("imgurl") ?? info.text("pic") ?? info.text("cover")),
                trackCount: info.number("songcount") ?? info.number("count") ?? 0,
                playCount: info.text("playcount") ?? "",
                description: info.text("intro") ?? "",
                creatorName: info.text("nickname") ?? info.text("username") ?? "",
                isCreatedByMe: false,
                isFavorite: false,
                isLiked: false,
                globalCollectionId: gid.isEmpty ? cleanId : gid,
                listCreateUserid: info.text("suid") ?? info.text("userid") ?? "",
                listCreateListid: info.text("slid") ?? sid,
                listCreateGid: gid.isEmpty ? cleanId : gid,
                specialId: sid
            )
            if var gw = gatewayPlaylist {
                if gw.description.isEmpty { gw.description = cdnPl.description }
                if gw.coverUrl.isEmpty { gw.coverUrl = cdnPl.coverUrl }
                if gw.trackCount <= 0 { gw.trackCount = cdnPl.trackCount }
                if gw.specialId.isEmpty { gw.specialId = sid }
                cachePlaylistMeta(gw)
                return gw
            }
            cachePlaylistMeta(cdnPl)
            return cdnPl
        }
        return gatewayPlaylist
    }

    // MARK: - Playlist CRUD, Collect/Uncollect, O(1) Add Song, Lightweight Delete, Encrypted Modify & Cover Upload

    public func createPlaylist(name: String, isPrivate: Bool = false) async throws -> Int64 {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw KugouApiError(message: "歌单名称不能为空") }
        return try await sessionManager.authenticated { session in
            let nowSec = Int64(Date().timeIntervalSince1970)
            let uidNum = Int64(session.userId) ?? 0
            let body: KugouJSON = .object([
                "userid": .int(uidNum),
                "token": .string(session.token),
                "total_ver": .int(0),
                "name": .string(cleanName),
                "type": .int(0),
                "source": .int(1),
                "is_pri": .int(isPrivate ? 1 : 0),
                "list_create_userid": .int(uidNum),
                "list_create_listid": .int(0),
                "list_create_gid": .string(""),
                "from_shupinmv": .int(0)
            ])
            let query: [String: String] = [
                "last_time": String(nowSec),
                "last_area": "gztx",
                "userid": session.userId,
                "token": session.token
            ]

            if let primary = try? await self.transport.call(
                path: "/cloudlist.service/v5/add_list",
                session: session,
                query: query,
                body: body,
                method: "POST"
            ) {
                try primary.throwIfInvalidSession()
                if primary.status == 1 || primary.code == 0 {
                    return primary.data.int64("listid") ?? primary.data.obj("info")?.int64("listid") ?? 1
                }
            }

            let fallback = try await self.transport.call(
                path: "/v5/add_list",
                session: session,
                query: query,
                body: body,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"]
            )
            try fallback.requireSuccess(fallback: "创建歌单失败")
            return fallback.data.int64("listid") ?? fallback.data.obj("info")?.int64("listid") ?? 1
        }
    }

    /// Collects (favorites) a non-owned cloud playlist (`/cloudlist.service/v5/add_list` `type=1`).
    public func collectPlaylist(_ playlist: Playlist) async throws -> Bool {
        return try await sessionManager.authenticated { session in
            let nowSec = Int64(Date().timeIntervalSince1970)
            var authorUid = playlist.listCreateUserid.isEmpty ? "0" : playlist.listCreateUserid
            var authorListId = playlist.listCreateListid.isEmpty ? "0" : playlist.listCreateListid
            var gid = !playlist.globalCollectionId.isEmpty
                ? playlist.globalCollectionId
                : (!playlist.listCreateGid.isEmpty ? playlist.listCreateGid : playlist.id)

            if !gid.contains("_"), Int64(gid) ?? 0 > 0,
               let resolved = try? await self.fetchPlaylistInfo(playlistId: gid) {
                if !resolved.globalCollectionId.isEmpty { gid = resolved.globalCollectionId }
                if !resolved.listCreateUserid.isEmpty { authorUid = resolved.listCreateUserid }
                if !resolved.listCreateListid.isEmpty { authorListId = resolved.listCreateListid }
            }
            if (authorUid == "0" || authorListId == "0"), gid.contains("_") {
                let parts = gid.split(separator: "_").map(String.init)
                if parts.count >= 4 {
                    authorUid = parts[2]
                    authorListId = parts[3]
                }
            }

            let body: KugouJSON = .object([
                "userid": .int(Int64(session.userId) ?? 0),
                "token": .string(session.token),
                "total_ver": .int(0),
                "name": .string(playlist.title),
                "type": .int(1),
                "source": .int(1),
                "is_pri": .int(0),
                "list_create_userid": .int(Int64(authorUid) ?? 0),
                "list_create_listid": .int(Int64(authorListId) ?? 0),
                "list_create_gid": .string(gid),
                "from_shupinmv": .int(0)
            ])
            let query: [String: String] = [
                "last_time": String(nowSec),
                "last_area": "gztx",
                "userid": session.userId,
                "token": session.token
            ]

            var assignedListId: Int64 = 0
            if let primary = try? await self.transport.call(
                path: "/cloudlist.service/v5/add_list",
                session: session,
                query: query,
                body: body,
                method: "POST"
            ) {
                try primary.throwIfInvalidSession()
                if primary.status == 1 || primary.code == 0 {
                    assignedListId = primary.data.int64("listid") ?? primary.data.obj("info")?.int64("listid") ?? 0
                    var cached = playlist
                    cached.isFavorite = true
                    cached.isCreatedByMe = false
                    if assignedListId > 0 { cached.listId = assignedListId }
                    cached.globalCollectionId = gid
                    cached.listCreateGid = gid
                    cached.listCreateUserid = authorUid
                    cached.listCreateListid = authorListId
                    await self.cachePlaylistMeta(cached)
                    return true
                }
            }

            let fallback = try await self.transport.call(
                path: "/v5/add_list",
                session: session,
                query: query,
                body: body,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"]
            )
            try fallback.throwIfInvalidSession()
            let ok = fallback.status == 1 || fallback.code == 0
            if ok {
                assignedListId = fallback.data.int64("listid") ?? fallback.data.obj("info")?.int64("listid") ?? assignedListId
                var cached = playlist
                cached.isFavorite = true
                cached.isCreatedByMe = false
                if assignedListId > 0 { cached.listId = assignedListId }
                cached.globalCollectionId = gid
                cached.listCreateGid = gid
                await self.cachePlaylistMeta(cached)
            }
            return ok
        }
    }

    /// Uncollects a favorited playlist or deletes a user-created playlist via encrypted `POST /v2/delete_list`.
    public func deleteOrUncollectPlaylist(_ playlist: Playlist) async throws -> Bool {
        guard !playlist.isPureLocalPlaylist else { return false }
        var resolvedListId = playlist.listId > 0 ? playlist.listId : (peekCollectedMeta(for: playlist)?.listId ?? 0)
        if resolvedListId <= 0 && !playlist.isCreatedByMe {
            if let cloudLists = try? await fetchUserPlaylists() {
                if let matched = cloudLists.first(where: { $0.isFavorite && isSamePlaylist($0, playlist) }), matched.listId > 0 {
                    resolvedListId = matched.listId
                }
            }
        }
        let effectiveId = resolvedListId > 0
            ? resolvedListId
            : (Int64(playlist.listCreateListid) ?? Int64(playlist.id) ?? 0)
        guard effectiveId > 0 else { return false }
        return try await deletePlaylistInternal(listId: effectiveId, type: playlist.isCreatedByMe ? 0 : 1)
    }

    public func renamePlaylist(listId: Int64, newName: String, description: String? = nil) async throws -> Bool {
        guard listId > 0 else { return false }
        let cleanName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return false }
        return try await modifyPlaylistEncrypted(
            listId: listId,
            type: 0,
            totalVer: 0,
            name: cleanName,
            intro: description,
            pic: nil
        )
    }

    public func deletePlaylist(listId: Int64) async throws -> Bool {
        guard listId > 0 else { return false }
        return try await deletePlaylistInternal(listId: listId, type: 0)
    }

    /// O(1) single-track add via `/cloudlist.service/v6/add_song`, returning cloud-assigned `fileId` and `listVersion`
    /// so favoriting a song never needs a full playlist reload.
    public func addSongToPlaylistDetailed(listId: Int64, song: Song) async throws -> AddPlaylistSongResult {
        guard listId > 0, !song.isLocalSong, !song.hash.isEmpty else {
            return AddPlaylistSongResult(success: false)
        }
        return try await sessionManager.authenticated { session in
            let nowSec = Int64(Date().timeIntervalSince1970)
            let query: [String: String] = [
                "last_time": String(nowSec),
                "last_area": "gztx",
                "userid": session.userId,
                "token": session.token
            ]
            let body: KugouJSON = .object([
                "listid": .int(listId),
                "userid": .int(Int64(session.userId) ?? 0),
                "token": .string(session.token),
                "list_ver": .int(0),
                "type": .int(0),
                "slow_upload": .int(1),
                "scene": .string("false;null"),
                "data": .array([Self.buildAddSongItem(song, number: 1)])
            ])

            if let primary = try? await self.transport.call(
                path: "/cloudlist.service/v6/add_song",
                session: session,
                query: query,
                body: body,
                method: "POST"
            ) {
                try primary.throwIfInvalidSession()
                let parsed = Self.parseAddSongResult(primary)
                if parsed.success { return parsed }
            }

            let fallback = try await self.transport.call(
                path: "/v6/add_song",
                session: session,
                query: query,
                body: body,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"]
            )
            try fallback.throwIfInvalidSession()
            return Self.parseAddSongResult(fallback)
        }
    }

    public func addSongsToPlaylist(listId: Int64, songs: [Song]) async throws -> Int {
        guard listId > 0, !songs.isEmpty else { return 0 }
        let cloudSongs = songs.filter { !$0.isLocalSong && !$0.hash.isEmpty }
        guard !cloudSongs.isEmpty else { return 0 }

        return try await sessionManager.authenticated { session in
            var added = 0
            let chunks = stride(from: 0, to: cloudSongs.count, by: 50).map { Array(cloudSongs[$0 ..< min($0 + 50, cloudSongs.count)]) }
            for chunk in chunks {
                try Task.checkCancellation()
                let nowSec = Int64(Date().timeIntervalSince1970)
                let query: [String: String] = [
                    "last_time": String(nowSec),
                    "last_area": "gztx",
                    "userid": session.userId,
                    "token": session.token
                ]
                let dataArr = chunk.enumerated().map { idx, s in Self.buildAddSongItem(s, number: idx + 1) }
                let body: KugouJSON = .object([
                    "listid": .int(listId),
                    "userid": .int(Int64(session.userId) ?? 0),
                    "token": .string(session.token),
                    "list_ver": .int(0),
                    "type": .int(0),
                    "slow_upload": .int(1),
                    "scene": .string("false;null"),
                    "data": .array(dataArr)
                ])

                var chunkOk = false
                if let primary = try? await self.transport.call(
                    path: "/cloudlist.service/v6/add_song",
                    session: session,
                    query: query,
                    body: body,
                    method: "POST"
                ) {
                    try primary.throwIfInvalidSession()
                    chunkOk = primary.status == 1 || primary.code == 0
                }
                if !chunkOk {
                    let fallback = try await self.transport.call(
                        path: "/v6/add_song",
                        session: session,
                        query: query,
                        body: body,
                        method: "POST",
                        headers: ["x-router": "cloudlist.service.kugou.com"]
                    )
                    try fallback.throwIfInvalidSession()
                    chunkOk = fallback.status == 1 || fallback.code == 0
                }
                if chunkOk { added += chunk.count }
            }
            return added
        }
    }

    public func removeSongsFromPlaylist(listId: Int64, fileIds: [Int64]) async throws -> Bool {
        let validIds = fileIds.filter { $0 > 0 }
        guard listId > 0, !validIds.isEmpty else { return false }
        return try await sessionManager.authenticated { session in
            let dataArr: [KugouJSON] = validIds.map { .object(["fileid": .int($0)]) }
            return try await self.submitDeleteSongsPayload(listId: listId, dataArr: dataArr, session: session)
        }
    }

    /// Removes a single song from a cloud playlist, resolving its missing `fileId` via low-traffic reverse-scan when needed.
    public func removeSongFromPlaylist(listId: Int64, song: Song) async throws -> Bool {
        try await removeSongsFromPlaylistBatch(listId: listId, songs: [song])
    }

    /// Batch removes songs from a cloud playlist, resolving any missing `fileId`s via `resolveCloudPlaylistFileIdsLightweight`.
    public func removeSongsFromPlaylistBatch(listId: Int64, songs: [Song]) async throws -> Bool {
        let cloudSongs = songs.filter { !$0.isLocalSong }
        guard listId > 0, !cloudSongs.isEmpty else { return false }
        return try await sessionManager.authenticated { session in
            let missing = cloudSongs.filter { $0.fileId <= 0 }
            let resolvedMap: [String: Int64]
            if !missing.isEmpty {
                resolvedMap = await self.resolveCloudPlaylistFileIdsLightweight(
                    listId: listId,
                    targetSongs: missing,
                    session: session
                )
            } else {
                resolvedMap = [:]
            }

            var dataArr: [KugouJSON] = []
            var seen = Set<String>()
            for song in cloudSongs {
                var fid = song.fileId
                if fid <= 0, let mapped = resolvedMap[Self.playlistFileIdLookupKey(song)], mapped > 0 {
                    fid = mapped
                }
                let dedup = fid > 0 ? "f:\(fid)" : "h:\(song.hash.lowercased())|\(song.id)"
                guard seen.insert(dedup).inserted else { continue }
                var item: [String: KugouJSON] = ["fileid": .int(fid)]
                if !song.hash.isEmpty { item["hash"] = .string(song.hash.uppercased()) }
                let mixId = song.albumAudioId > 0 ? song.albumAudioId : (song.audioId > 0 ? song.audioId : (Int64(song.mixSongId) ?? 0))
                if mixId > 0 { item["mixsongid"] = .int(mixId) }
                dataArr.append(.object(item))
            }
            guard !dataArr.isEmpty else { return false }
            return try await self.submitDeleteSongsPayload(listId: listId, dataArr: dataArr, session: session)
        }
    }

    /// Cloud drag-and-drop track ordering sync (`/v4/sort_songs` encrypted AES+RSA payload).
    public func syncPlaylistTrackOrderOnCloud(listId: Int64, orderedFileIds: [Int64]) async throws -> Bool {
        let validIds = orderedFileIds.filter { $0 > 0 }
        guard listId > 0, validIds.count >= 2 else { return false }
        let orderArr: [KugouJSON] = validIds.enumerated().map { idx, fid in
            .object(["fileid": .int(fid), "sort": .int(Int64(idx + 1))])
        }
        let decoded = try await callCloudListEncrypted(
            path: "/v4/sort_songs",
            payload: .object([
                "listid": .int(listId),
                "type": .int(0),
                "data": .array(orderArr)
            ])
        )
        return decoded?.number("status") == 1 || decoded?.number("err_code") == 0
    }

    /// Uploads a 1:1 cropped custom playlist cover JPEG directly to `https://imgphp.kugou.com/imageupload/stream.php`
    /// (aligned with Android `uploadPlaylistCustomCover` + `updatePlaylistCoverOnCloud`) and writes `custom/<FileName>` via encrypted `/v1/modify_list`.
    public func uploadPlaylistCustomCover(listId: Int64, jpegData: Data) async throws -> String {
        guard listId > 0 else { throw KugouApiError(message: "无效歌单 ID") }
        guard SecurityGuards.isSafeImagePayload(jpegData, maxBytes: 5 * 1024 * 1024) else {
            throw KugouApiError(message: "自定义封面图片校验失败或体积超过 5MB", isSecurityBlocked: true)
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = KugouSongParser.chinaTimeZone
        df.dateFormat = "yyyyMMdd"
        let dateStr = df.string(from: Date())
        let md5Token = Self.computeKugouImageUploadMd5(dateStr: dateStr)

        let rawResp = try await transport.requestBinaryBytes(
            path: "/imageupload/stream.php",
            query: [
                "type": "custom",
                "extendName": ".jpg",
                "md5": md5Token,
                "jsonResponse": "1"
            ],
            rawBodyBytes: jpegData,
            host: "https://imgphp.kugou.com",
            method: "POST",
            headers: [
                "Content-Type": "application/octet-stream",
                "User-Agent": "Android15-1070-11440-46-0-DiscoveryDRADProtocol-wifi"
            ],
            sign: false,
            includeDefaultParams: false
        )
        let root = KugouJSON.parse(data: rawResp) ?? .object([:])
        let isSuccess = (root.bool("IsSuccess") == true) || (root.number("IsSuccess") == 1)
        let fileName: String = {
            if let s = root.text("FileName"), !s.isEmpty { return s }
            if let first = root.arr("FileName")?.first?.stringValue, !first.isEmpty { return first }
            return ""
        }()
        guard isSuccess, !fileName.isEmpty else {
            throw KugouApiError(message: "上传歌单封面未返回有效文件名")
        }
        let picPath = fileName.lowercased().hasPrefix("custom/") ? fileName : "custom/\(fileName)"
        _ = try? await modifyPlaylistEncrypted(listId: listId, type: 0, totalVer: 0, name: nil, intro: nil, pic: picPath)
        return KugouSongParser.imageUrl(picPath)
    }

    /// Syncs a standard catalog track cover (`stdmusic/<FileName>`) as the playlist's default cover via encrypted `/v1/modify_list_pic`.
    public func syncPlaylistDefaultCoverOnCloud(listId: Int64, coverUrl: String) async throws -> Bool {
        guard listId > 0, let picPath = Self.normalizeKugouStdMusicPicPath(coverUrl) else { return false }
        let payload: KugouJSON = .object([
            "total_ver": .int(0),
            "data": .array([
                .object([
                    "listid": .int(listId),
                    "type": .int(0),
                    "pic": .string(picPath)
                ])
            ])
        ])
        let decoded = try await callCloudListEncrypted(path: "/v1/modify_list_pic", payload: payload)
        let errCode = decoded?.number("err_code") ?? decoded?.number("error_code") ?? decoded?.number("errcode") ?? 0
        return decoded?.number("status") == 1 && errCode == 0
    }

    // MARK: - User Assets (Recent Play, Purchased Songs/Albums, Followed Artists, Cloud Listen Rank & Preference, Blacklist)

    /// Recent played songs (`POST /playhistory/v1/get_songs` cursor paging -> `/playque/devque/v1/get_latest_songs` fallback).
    public func fetchLatestListenSongs(pageSize: Int = 50) async throws -> [Song] {
        try await sessionManager.authenticated { session in
            let targetCount = max(1, pageSize)
            let maxCursorPages = targetCount > 50 ? 5 : 1
            let uidNum = Int64(session.userId) ?? 0

            var collected: [Song] = []
            var seenKeys = Set<String>()
            var cursorBp: String? = nil

            for _ in 1 ... maxCursorPages {
                try Task.checkCancellation()
                var bodyMap: [String: KugouJSON] = [
                    "userid": .int(uidNum),
                    "token": .string(session.token),
                    "source_classify": .string("app"),
                    "to_subdivide_sr": .int(1)
                ]
                if let bp = cursorBp, !bp.isEmpty { bodyMap["bp"] = .string(bp) }
                guard let resp = try? await self.transport.call(
                    path: "/playhistory/v1/get_songs",
                    session: session,
                    body: .object(bodyMap),
                    method: "POST",
                    idempotent: true
                ) else { break }
                try resp.throwIfInvalidSession()
                let pageSongs = KugouSongParser.parseSongs(resp.data)
                if pageSongs.isEmpty { break }

                var added = 0
                for s in pageSongs {
                    let k = (s.hash.isEmpty ? s.id : s.hash).lowercased()
                    if seenKeys.insert(k).inserted {
                        collected.append(s)
                        added += 1
                    }
                }
                if added == 0 || collected.count >= targetCount { break }
                let d = resp.data.obj("data") ?? resp.data
                let nextBp = (d.text("bp") ?? resp.data.text("bp") ?? resp.body.text("bp") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if nextBp.isEmpty || nextBp == cursorBp { break }
                cursorBp = nextBp
            }

            if !collected.isEmpty {
                let trimmed = Array(collected.prefix(targetCount))
                return await self.catalogRepo.enrichSongsPrivilegeLite(trimmed)
            }

            // Fallback: /playque/devque/v1/get_latest_songs
            if let fbResp = try? await self.transport.call(
                path: "/playque/devque/v1/get_latest_songs",
                session: session,
                body: .object([
                    "area_code": .string("1"),
                    "sources": .array([.string("pc"), .string("mobile"), .string("tv"), .string("car")]),
                    "userid": .int(uidNum),
                    "ret_info": .int(1),
                    "token": .string(session.token),
                    "pagesize": .int(Int64(min(max(targetCount, 1), 100)))
                ]),
                method: "POST",
                idempotent: true
            ) {
                try fbResp.throwIfInvalidSession()
                let fbSongs = KugouSongParser.parseSongs(fbResp.data)
                if !fbSongs.isEmpty {
                    return await self.catalogRepo.enrichSongsPrivilegeLite(fbSongs)
                }
            }
            return []
        }
    }

    /// Purchased songs (`POST /openapi/copyright/v1/audio/get_goods`, full pagination + `enrichSongsPrivilegeLite`).
    public func fetchUserPurchasedSongs(page: Int = 1, pageSize: Int = 50) async throws -> [PurchasedSongItem] {
        let safePageSize = min(max(pageSize, 1), 50)
        return try await sessionManager.authenticated { session in
            guard let uidNum = Int64(session.userId) else { return [] }
            var allRaw: [KugouJSON] = []
            var seenKeys = Set<String>()
            let pageRange = page <= 1 ? (1 ... 100) : (page ... page)

            for curPage in pageRange {
                try Task.checkCancellation()
                let resp = try await self.transport.callAdvanced(
                    path: "/openapi/copyright/v1/audio/get_goods",
                    session: session,
                    body: .object([
                        "appid": .int(Int64(KugouSigner.appID)),
                        "userid": .int(uidNum),
                        "token": .string(session.token),
                        "page": .int(Int64(curPage)),
                        "pagesize": .int(Int64(safePageSize)),
                        "clientver": .string(String(KugouSigner.clientVersion)),
                        "deleted": .int(0),
                        "need_audio_info": .int(1),
                        "area_code": .string("1")
                    ]),
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    sign: true,
                    includeDefaultParams: true,
                    idempotent: true
                )
                try resp.throwIfInvalidSession()
                let pageObjs = Self.extractPurchasedJsonObjects(resp.data)
                if pageObjs.isEmpty { break }

                var added = 0
                for rawObj in pageObjs {
                    let inner = rawObj.obj("audio_info") ?? rawObj.obj("song_info") ?? rawObj
                    let k = (inner.text("audio_id") ?? inner.text("songid") ?? inner.text("hash")
                        ?? rawObj.text("audio_id") ?? rawObj.text("goods_id") ?? rawObj.toJSONString()).trimmingCharacters(in: .whitespacesAndNewlines)
                    if seenKeys.insert(k).inserted {
                        allRaw.append(rawObj)
                        added += 1
                    }
                }
                if added == 0 || pageObjs.count < safePageSize { break }
            }

            var rawItems: [PurchasedSongItem] = []
            var seenItemIds = Set<String>()
            for rawObj in allRaw {
                let o = rawObj.obj("audio_info") ?? rawObj.obj("song_info") ?? rawObj
                var song = KugouSongParser.parseSong(o)
                let sid = o.text("audio_id") ?? o.text("songid") ?? o.text("mixsongid")
                    ?? rawObj.text("audio_id") ?? rawObj.text("goods_id") ?? song.id
                guard !sid.isEmpty || !song.hash.isEmpty else { continue }
                let name = o.text("songname") ?? o.text("song_name") ?? o.text("audio_name")
                    ?? rawObj.text("goods_name") ?? (song.title.isEmpty ? "已购单曲" : song.title)
                let singer = o.text("singername") ?? o.text("singer_name") ?? o.text("author_name")
                    ?? rawObj.text("singer_name") ?? (song.artist.isEmpty ? "未知歌手" : song.artist)
                let buyTime = rawObj.text("buy_time") ?? rawObj.text("create_time") ?? rawObj.text("pay_time")
                    ?? rawObj.text("add_time") ?? o.text("buy_time") ?? ""
                if song.title == "未知歌曲" && !name.isEmpty {
                    song.title = name
                    song.artist = singer
                }
                if song.id.isEmpty { song.id = sid }
                let dedup = sid.isEmpty ? song.hash : sid
                guard seenItemIds.insert(dedup).inserted else { continue }
                rawItems.append(PurchasedSongItem(
                    songId: sid.isEmpty ? song.id : sid,
                    songName: song.title.isEmpty ? name : song.title,
                    singerName: song.artist.isEmpty ? singer : song.artist,
                    buyTime: buyTime,
                    song: song
                ))
            }

            guard !rawItems.isEmpty else { return [] }
            let songsToEnrich = rawItems.compactMap(\.song)
            let enriched = await self.catalogRepo.enrichSongsPrivilegeLite(songsToEnrich)
            return rawItems.enumerated().map { idx, item in
                var copy = item
                if idx < enriched.count { copy.song = enriched[idx] }
                return copy
            }
        }
    }

    /// Purchased albums (`POST /openapi/v1/copyright/get_album_goods`, `pagesize <= 20` full pagination + bounded-3 `fetchAlbumDetail` backfill).
    public func fetchUserPurchasedAlbums(page: Int = 1, pageSize: Int = 20) async throws -> [PurchasedAlbumItem] {
        let safePageSize = min(max(pageSize, 1), 20)
        return try await sessionManager.authenticated { session in
            guard let uidNum = Int64(session.userId) else { return [] }
            var allRaw: [KugouJSON] = []
            var seenIds = Set<String>()
            let pageRange = page <= 1 ? (1 ... 100) : (page ... page)

            for curPage in pageRange {
                try Task.checkCancellation()
                let resp = try await self.transport.callAdvanced(
                    path: "/openapi/v1/copyright/get_album_goods",
                    session: session,
                    body: .object([
                        "appid": .int(Int64(KugouSigner.appID)),
                        "userid": .int(uidNum),
                        "token": .string(session.token),
                        "page": .int(Int64(curPage)),
                        "pagesize": .int(Int64(safePageSize)),
                        "clientver": .string(String(KugouSigner.clientVersion)),
                        "deleted": .int(0)
                    ]),
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    sign: true,
                    includeDefaultParams: true,
                    idempotent: true
                )
                try resp.throwIfInvalidSession()
                let pageObjs = Self.extractPurchasedJsonObjects(resp.data)
                if pageObjs.isEmpty { break }

                var added = 0
                for rawObj in pageObjs {
                    let inner = rawObj.obj("album_info") ?? rawObj.obj("goods_info") ?? rawObj
                    let k = (inner.text("album_id") ?? inner.text("albumid") ?? inner.text("AlbumID")
                        ?? rawObj.text("album_id") ?? rawObj.text("goods_id") ?? rawObj.text("id") ?? rawObj.toJSONString()).trimmingCharacters(in: .whitespacesAndNewlines)
                    if seenIds.insert(k).inserted {
                        allRaw.append(rawObj)
                        added += 1
                    }
                }
                if added == 0 || pageObjs.count < safePageSize { break }
            }

            var drafts: [PurchasedAlbumItem] = []
            var seenAlbumIds = Set<String>()
            for rawObj in allRaw {
                let o = rawObj.obj("album_info") ?? rawObj.obj("goods_info") ?? rawObj
                let aid = [
                    o.text("album_id"), o.text("albumid"), o.text("AlbumID"),
                    rawObj.text("album_id"), rawObj.text("albumid"), rawObj.text("target_id"),
                    rawObj.text("res_id"), rawObj.text("goods_id"), rawObj.text("id")
                ].compactMap { $0 }.first { !$0.isEmpty } ?? ""
                guard !aid.isEmpty, seenAlbumIds.insert(aid).inserted else { continue }
                drafts.append(PurchasedAlbumItem(
                    albumId: aid,
                    albumName: o.text("album_name") ?? o.text("AlbumName") ?? o.text("albumname") ?? o.text("name")
                        ?? rawObj.text("album_name") ?? rawObj.text("goods_name") ?? "",
                    singerName: o.text("author_name") ?? o.text("singer_name") ?? o.text("singername")
                        ?? o.text("artist_name") ?? rawObj.text("author_name") ?? rawObj.text("singer_name") ?? "",
                    coverUrl: KugouSongParser.imageUrl(
                        o.text("sizable_cover") ?? o.text("album_img") ?? o.text("img")
                            ?? o.text("imgurl") ?? o.text("cover") ?? o.text("pic") ?? rawObj.text("sizable_cover") ?? rawObj.text("cover")
                    ),
                    songCount: o.number("song_count") ?? o.number("songcount") ?? o.number("audio_count")
                        ?? rawObj.number("song_count") ?? rawObj.number("audio_count") ?? 0,
                    buyTime: rawObj.text("buy_time") ?? rawObj.text("create_time") ?? rawObj.text("pay_time")
                        ?? rawObj.text("add_time") ?? o.text("buy_time") ?? ""
                ))
            }

            // Bounded-3 concurrency detail backfill for missing album metadata
            var resultByIndex: [Int: PurchasedAlbumItem] = [:]
            await withTaskGroup(of: (Int, PurchasedAlbumItem).self) { group in
                var active = 0
                for (idx, draft) in drafts.enumerated() {
                    if active >= 3 {
                        if let (i, item) = await group.next() { resultByIndex[i] = item }
                        active -= 1
                    }
                    active += 1
                    group.addTask {
                        var item = draft
                        if item.albumName.isEmpty || item.coverUrl.isEmpty || item.singerName.isEmpty {
                            if let detail = try? await self.catalogRepo.fetchAlbumDetail(albumId: item.albumId) {
                                if item.albumName.isEmpty && !detail.name.isEmpty { item.albumName = detail.name }
                                if item.singerName.isEmpty && !detail.artist.isEmpty { item.singerName = detail.artist }
                                if item.coverUrl.isEmpty && !detail.coverUrl.isEmpty { item.coverUrl = detail.coverUrl }
                                if item.songCount <= 0 && detail.songCount > 0 { item.songCount = detail.songCount }
                            }
                        }
                        if item.albumName.isEmpty { item.albumName = "数字专辑" }
                        if item.singerName.isEmpty { item.singerName = "群星" }
                        return (idx, item)
                    }
                }
                for await (i, item) in group { resultByIndex[i] = item }
            }

            return drafts.indices.compactMap { resultByIndex[$0] }
        }
    }

    public func fetchFollowedArtists(page: Int = 1, pageSize: Int = 50) async throws -> [FollowedArtist] {
        try await sessionManager.authenticated { session in
            let resp = try await self.transport.callAdvanced(
                path: "/v4/follow_list",
                session: session,
                query: ["page": String(max(1, page)), "pagesize": String(min(max(pageSize, 10), 100))],
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: ["x-router": "relationuser.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            try resp.throwIfInvalidSession()
            let list = resp.data.objects("lists") + resp.data.objects("list") + resp.data.objects("info")
            return list.compactMap { obj in
                let sid = obj.text("singerid") ?? obj.text("author_id") ?? obj.text("userid") ?? ""
                guard !sid.isEmpty, sid != "0" else { return nil }
                return FollowedArtist(
                    id: sid,
                    name: obj.text("nickname") ?? obj.text("author_name") ?? obj.text("singername") ?? "歌手",
                    avatarUrl: KugouSongParser.imageUrl(obj.text("pic") ?? obj.text("avatar") ?? obj.text("sizable_avatar")),
                    songCount: obj.number("song_count") ?? 0,
                    fansCount: obj.int64("fansnums") ?? obj.int64("fans_count") ?? 0,
                    targetUserId: obj.text("userid") ?? ""
                )
            }
        }
    }

    public func fetchCloudListenRank(type: Int = 1) async throws -> [ListenRankItem] {
        try await sessionManager.authenticated { session in
            let resp = try await self.transport.callAdvanced(
                path: "/v1/get_user_listen_rank",
                session: session,
                query: ["type": String(type), "pagesize": "100"],
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: ["x-router": "usercenter.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            try resp.throwIfInvalidSession()
            let arr = resp.data.objects("list") + resp.data.objects("info")
            return arr.enumerated().map { idx, obj in
                let song = KugouSongParser.parseSong(obj)
                let count = obj.number("play_count") ?? obj.number("playcount") ?? obj.number("cnt") ?? 0
                return ListenRankItem(rank: idx + 1, song: song, playCount: count)
            }
        }
    }

    public func fetchUserListeningPreference(expectedContext: AccountContext? = nil) async throws -> UserListeningPreference? {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let dev = await self.sessionManager.deviceIdentity()
            let nowSec = Int64(Date().timeIntervalSince1970)
            let strG2 = KugouSigner.random(16)
            let pPayload = KugouJSON.object(["key": .string(strG2), "clienttime": .string(String(nowSec))]).toJSONString()
            let p = try KugouSigner.rsaEncryptPKCS1(pPayload, lite: true).lowercased()
            let encParams = try KugouSigner.encrypt(KugouJSON.object(["token": .string(session.token)]).toJSONString(), temporaryKey: strG2).ciphertext

            let resp = try await self.transport.callAdvanced(
                path: "/userpreferservice/v1/get_user_conf",
                session: session,
                query: [
                    "appid": String(KugouSigner.appID),
                    "clientver": String(KugouSigner.clientVersion),
                    "clienttime": String(nowSec),
                    "mid": dev.mid,
                    "dfid": dev.dfid.isEmpty ? "-" : dev.dfid,
                    "uuid": "-"
                ],
                body: .object([
                    "plat": .int(1),
                    "userid": .int(Int64(session.userId) ?? 0),
                    "p": .string(p),
                    "params": .string(encParams)
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                sign: true,
                includeDefaultParams: false,
                device: dev,
                idempotent: true
            )
            try resp.throwIfInvalidSession()
            guard resp.success else { return nil }
            let d = resp.data.obj("data") ?? resp.data
            return UserListeningPreference(
                mode: min(max(d.number("mode") ?? 0, 0), 2),
                gender: d.text("gender") ?? "",
                age: d.text("age") ?? "",
                langRaw: d.text("lang") ?? "",
                styleRaw: d.text("style") ?? "",
                songLangRaw: d.text("song_lang") ?? "",
                inactiveSingerList: d.text("inactive_singerlist") ?? "",
                rawJson: d.toJSONString()
            )
        }
    }

    public func updateUserListeningPreference(
        mode: Int? = nil,
        langRaw: String? = nil,
        styleRaw: String? = nil,
        songLangRaw: String? = nil,
        inactiveSingerList: String? = nil,
        expectedContext: AccountContext? = nil
    ) async throws -> Bool {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            var dataMap: [String: KugouJSON] = [:]
            if let mode { dataMap["mode"] = .string(String(min(max(mode, 0), 2))) }
            if let langRaw { dataMap["lang"] = .string(langRaw) }
            if let styleRaw { dataMap["style"] = .string(styleRaw) }
            if let songLangRaw { dataMap["song_lang"] = .string(songLangRaw) }
            if let inactiveSingerList { dataMap["inactive_singerlist"] = .string(inactiveSingerList) }
            guard !dataMap.isEmpty else { return false }

            let dev = await self.sessionManager.deviceIdentity()
            let nowSec = Int64(Date().timeIntervalSince1970)
            let strG2 = KugouSigner.random(16)
            let pPayload = KugouJSON.object(["key": .string(strG2), "clienttime": .string(String(nowSec))]).toJSONString()
            let p = try KugouSigner.rsaEncryptPKCS1(pPayload, lite: true).lowercased()
            let encParams = try KugouSigner.encrypt(KugouJSON.object(["token": .string(session.token)]).toJSONString(), temporaryKey: strG2).ciphertext

            let resp = try await self.transport.callAdvanced(
                path: "/userpreferservice/v1/update_user_conf",
                session: session,
                query: [
                    "appid": String(KugouSigner.appID),
                    "clientver": String(KugouSigner.clientVersion),
                    "clienttime": String(nowSec),
                    "mid": dev.mid,
                    "dfid": dev.dfid.isEmpty ? "-" : dev.dfid,
                    "uuid": "-"
                ],
                body: .object([
                    "plat": .int(1),
                    "userid": .int(Int64(session.userId) ?? 0),
                    "p": .string(p),
                    "data": .object(dataMap),
                    "params": .string(encParams)
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                sign: true,
                includeDefaultParams: false,
                device: dev
            )
            try resp.throwIfInvalidSession()
            return resp.success
        }
    }

    public func fetchContentBlacklist(
        label: String = "song",
        page: Int = 1,
        pageSize: Int = 100,
        expectedContext: AccountContext? = nil
    ) async throws -> [BlacklistEntry] {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let nowSec = Int64(Date().timeIntervalSince1970)
            let normalizedLabel = label == "singer" ? "singer" : "song"
            let source = normalizedLabel == "singer" ? 4 : 3
            let pPayload = KugouJSON.object(["clienttime": .int(nowSec), "token": .string(session.token)]).toJSONString()
            let pLower: String
            if let rawEncrypted = try? KugouSigner.rsaEncryptRaw(pPayload, useStandardKey: false) {
                pLower = rawEncrypted.lowercased()
            } else {
                pLower = try KugouSigner.rsaEncryptPKCS1(pPayload, lite: true).lowercased()
            }

            let resp = try await self.transport.call(
                path: "/v2/get_list_items",
                session: session,
                body: .object([
                    "userid": .int(Int64(session.userId) ?? 0),
                    "source": .int(Int64(source)),
                    "label": .string(normalizedLabel),
                    "p": .string(pLower),
                    "page": .int(Int64(max(1, page))),
                    "pagesize": .int(Int64(min(max(pageSize, 1), 500)))
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "relationuser.kugou.com", "KG-TID": "474"],
                idempotent: true
            )
            try resp.throwIfInvalidSession()

            let arr = resp.data.objects("items") + resp.data.objects("list") + resp.data.objects("lists")
            var entries: [BlacklistEntry] = []
            var seen = Set<String>()
            for obj in arr {
                let rawKey = normalizedLabel == "singer"
                    ? (obj.text("singer_k") ?? obj.text("k") ?? "")
                    : (obj.text("song_k") ?? obj.text("k") ?? "")
                let key = normalizedLabel == "song" ? rawKey.lowercased() : rawKey
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                let vField = normalizedLabel == "singer" ? "singer_v" : "song_v"
                let vNode = obj.obj(vField) ?? obj.obj("v") ?? obj.text(vField).flatMap { KugouJSON.parse(string: $0) }
                let name = vNode?.text("n") ?? obj.text(vField) ?? key
                let mixId = vNode?.text("m") ?? ""
                let ts = vNode?.int64("t") ?? obj.int64("t") ?? 0
                entries.append(BlacklistEntry(key: key, name: name, label: normalizedLabel, mixSongId: mixId, addedAtSec: ts))
            }
            return entries
        }
    }

    public func editContentBlacklist(
        label: String,
        key: String,
        name: String,
        mixSongId: String = "",
        isDelete: Bool = false,
        moduleId: Int = 474,
        expectedContext: AccountContext? = nil
    ) async throws -> Bool {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let normalizedLabel = label == "singer" ? "singer" : "song"
            let source = normalizedLabel == "singer" ? 4 : 3
            let nowSec = Int64(Date().timeIntervalSince1970)
            let cleanKey = normalizedLabel == "song" ? key.trimmingCharacters(in: .whitespaces).lowercased() : key.trimmingCharacters(in: .whitespaces)
            guard !cleanKey.isEmpty else { return false }

            var vMap: [String: KugouJSON] = ["n": .string(name), "t": .string(String(nowSec))]
            if normalizedLabel == "song" { vMap["m"] = .string(mixSongId) }

            let pPayload = KugouJSON.object(["clienttime": .int(nowSec), "token": .string(session.token)]).toJSONString()
            let pLower: String
            if let rawEncrypted = try? KugouSigner.rsaEncryptRaw(pPayload, useStandardKey: false) {
                pLower = rawEncrypted.lowercased()
            } else {
                pLower = try KugouSigner.rsaEncryptPKCS1(pPayload, lite: true).lowercased()
            }

            let resp = try await self.transport.call(
                path: "/v1/edit_list_items",
                session: session,
                body: .object([
                    "userid": .int(Int64(session.userId) ?? 0),
                    "source": .int(Int64(source)),
                    "label": .string(normalizedLabel),
                    "items": .array([.object(["k": .string(cleanKey), "v": .string(KugouJSON.object(vMap).toJSONString())])]),
                    "action": .string(isDelete ? "delete" : "add"),
                    "p": .string(pLower)
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "relationuser.kugou.com", "KG-TID": String(moduleId)]
            )
            try resp.throwIfInvalidSession()
            return resp.success
        }
    }

    // MARK: - Private Encrypted Cloudlist & Low-Traffic Sync Helpers

    private func cachePlaylistMeta(_ playlist: Playlist) {
        for key in playlist.globalCacheKeys() {
            collectedMetaCache[key] = playlist
        }
    }

    private func peekCollectedMeta(for playlist: Playlist) -> Playlist? {
        for key in playlist.globalCacheKeys() {
            if let hit = collectedMetaCache[key] { return hit }
        }
        return nil
    }

    private func isSamePlaylist(_ a: Playlist, _ b: Playlist) -> Bool {
        if a.listId > 0 && b.listId > 0 && a.listId == b.listId { return true }
        let keysA = Set(a.globalCacheKeys())
        let keysB = Set(b.globalCacheKeys())
        return !keysA.isDisjoint(with: keysB)
    }

    private func callCloudListEncrypted(path: String, payload: KugouJSON) async throws -> KugouJSON? {
        try await sessionManager.authenticated { session in
            let dev = await self.sessionManager.deviceIdentity()
            let nowSec = Int64(Date().timeIntervalSince1970)
            let payloadStr = payload.toJSONString(sortedKeys: true)
            let (aesKey, cipherBytes) = try KugouSigner.playlistAesEncryptBytes(payloadStr)
            let portraitJson = KugouJSON.object([
                "aes": .string(aesKey),
                "uid": .int(Int64(session.userId) ?? 0),
                "token": .string(session.token)
            ]).toJSONString(sortedKeys: true)
            let portrait = try KugouSigner.rsaEncryptPKCS1(portraitJson, lite: true).uppercased()

            let rawBytes = try await self.transport.requestBinaryBytes(
                path: path,
                session: session,
                query: [
                    "appid": String(KugouSigner.appID),
                    "clientver": String(KugouSigner.clientVersion),
                    "mid": dev.mid,
                    "clienttime": String(nowSec),
                    "key": KugouSigner.paramsKey(clientTime: nowSec),
                    "dfid": dev.dfid.isEmpty ? "-" : dev.dfid,
                    "p": portrait
                ],
                rawBodyBytes: cipherBytes,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: [
                    "x-router": "cloudlist.service.kugou.com",
                    "Content-Type": "application/json;charset=utf-8"
                ],
                sign: false,
                includeDefaultParams: false,
                device: dev
            )
            let parsed = KugouSongParser.decodeEncryptedJsonResponse(rawBytes, aesKey: aesKey)
            if let code = parsed?.number("err_code") ?? parsed?.number("error_code") ?? parsed?.number("errcode"),
               KugouProtocolConstants.sessionExpiredErrorCodes.contains(code) {
                throw KugouApiError.apiFailure(code: code, message: parsed?.text("errmsg") ?? "登录已过期")
            }
            return parsed
        }
    }

    private func modifyPlaylistEncrypted(
        listId: Int64,
        type: Int,
        totalVer: Int64,
        name: String?,
        intro: String?,
        pic: String?
    ) async throws -> Bool {
        func buildBody(ver: Int64, includeEmptyTags: Bool) -> KugouJSON {
            var map: [String: KugouJSON] = [
                "total_ver": .int(ver),
                "listid": .int(listId),
                "type": .int(Int64(type)),
                "sort": .int(0)
            ]
            if includeEmptyTags { map["tags"] = .string("") }
            if let intro { map["intro"] = .string(intro) }
            if let name, !name.isEmpty { map["name"] = .string(name) }
            if let pic, !pic.isEmpty { map["pic"] = .string(pic) }
            return .object(map)
        }

        if let first = try await callCloudListEncrypted(path: "/v1/modify_list", payload: buildBody(ver: totalVer, includeEmptyTags: false)) {
            let err = first.number("err_code") ?? first.number("error_code") ?? first.number("errcode") ?? 0
            if first.number("status") == 1 && err == 0 { return true }
        }
        if let retry = try await callCloudListEncrypted(path: "/v1/modify_list", payload: buildBody(ver: 0, includeEmptyTags: true)) {
            let err = retry.number("err_code") ?? retry.number("error_code") ?? retry.number("errcode") ?? 0
            return retry.number("status") == 1 && err == 0
        }
        return false
    }

    private func deletePlaylistInternal(listId: Int64, type: Int) async throws -> Bool {
        try await sessionManager.authenticated { session in
            let nowSec = Int64(Date().timeIntervalSince1970)
            let payloadStr = KugouJSON.object([
                "listid": .int(listId),
                "total_ver": .int(0),
                "type": .int(Int64(type)),
                "userid": .int(Int64(session.userId) ?? 0),
                "token": .string(session.token)
            ]).toJSONString(sortedKeys: true)
            let (aesKey, cipherBytes) = try KugouSigner.playlistAesEncryptBytes(payloadStr)
            let portraitJson = KugouJSON.object([
                "aes": .string(aesKey),
                "uid": .int(Int64(session.userId) ?? 0),
                "token": .string(session.token)
            ]).toJSONString(sortedKeys: true)
            let p = try KugouSigner.rsaEncryptPKCS1(portraitJson, lite: true)
            let rawBytes = try await self.transport.requestBinaryBytes(
                path: "/v2/delete_list",
                session: session,
                query: [
                    "clienttime": String(nowSec),
                    "key": KugouSigner.paramsKey(clientTime: nowSec),
                    "last_area": "gztx",
                    "clientver": String(KugouSigner.clientVersion),
                    "appid": String(KugouSigner.appID),
                    "last_time": String(nowSec),
                    "p": p
                ],
                rawBodyBytes: cipherBytes,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"],
                sign: false,
                includeDefaultParams: false
            )
            guard let json = KugouSongParser.decodeEncryptedJsonResponse(rawBytes, aesKey: aesKey) else { return false }
            let err = json.number("err_code") ?? json.number("error_code") ?? json.number("errcode") ?? 0
            if KugouProtocolConstants.sessionExpiredErrorCodes.contains(err) {
                throw KugouApiError.apiFailure(code: err, message: json.text("errmsg") ?? "登录已过期")
            }
            return json.number("status") == 1 && err == 0
        }
    }

    private func submitDeleteSongsPayload(listId: Int64, dataArr: [KugouJSON], session: KugouSession) async throws -> Bool {
        let nowSec = Int64(Date().timeIntervalSince1970)
        let query: [String: String] = [
            "last_time": String(nowSec),
            "last_area": "gztx",
            "userid": session.userId,
            "token": session.token
        ]
        let body: KugouJSON = .object([
            "listid": .int(listId),
            "userid": .int(Int64(session.userId) ?? 0),
            "token": .string(session.token),
            "type": .int(0),
            "list_ver": .int(0),
            "data": .array(dataArr)
        ])

        if let primary = try? await transport.call(
            path: "/cloudlist.service/v4/delete_songs",
            session: session,
            query: query,
            body: body,
            method: "POST"
        ) {
            try primary.throwIfInvalidSession()
            if primary.status == 1 || primary.code == 0 { return true }
        }
        let fallback = try await transport.call(
            path: "/v4/delete_songs",
            session: session,
            query: query,
            body: body,
            method: "POST",
            headers: ["x-router": "cloudlist.service.kugou.com"]
        )
        try fallback.throwIfInvalidSession()
        return fallback.status == 1 || fallback.code == 0
    }

    /// Low-traffic reverse-scan lookup for missing cloud `fileId`s (`show_cover=0`, zero privilege_lite calls, early stop).
    private func resolveCloudPlaylistFileIdsLightweight(
        listId: Int64,
        targetSongs: [Song],
        session: KugouSession,
        type: Int = 0
    ) async -> [String: Int64] {
        var remaining: [String: Song] = [:]
        for s in targetSongs {
            let k = Self.playlistFileIdLookupKey(s)
            if !k.isEmpty { remaining[k] = s }
        }
        guard !remaining.isEmpty else { return [:] }

        var resolved: [String: Int64] = [:]
        let pageSize = 300

        func fetchRawPage(_ page: Int) async -> (Int, [KugouJSON]) {
            guard let resp = try? await transport.callAdvanced(
                path: "/v4/get_list_all_file_v3",
                session: session,
                body: .object([
                    "listid": .int(listId),
                    "userid": .string(session.userId),
                    "type": .int(Int64(type)),
                    "page": .int(Int64(page)),
                    "pagesize": .int(Int64(pageSize)),
                    "area_code": .int(1),
                    "allplatform": .int(1),
                    "show_cover": .int(0),
                    "token": .string(session.token)
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            ), resp.success else { return (0, []) }
            let d = resp.data.obj("data") ?? resp.data
            let expected = d.number("count") ?? d.number("total") ?? resp.data.number("count") ?? 0
            let arr = d.objects("info") + d.objects("list") + d.objects("lists") + d.objects("songs")
            return (expected, arr)
        }

        func scan(_ items: [KugouJSON]) {
            for obj in items {
                guard !remaining.isEmpty else { return }
                guard let fid = obj.int64("fileid") ?? obj.int64("file_id"), fid > 0 else { continue }
                let rawHashes = Set([
                    obj.text("hash"), obj.text("FileHash"), obj.text("320hash"), obj.text("sqhash"), obj.text("highhash")
                ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
                let mixId = obj.int64("mixsongid") ?? obj.int64("album_audio_id") ?? obj.int64("audio_id") ?? 0
                let songId = obj.text("id") ?? obj.text("songid") ?? ""

                var matchedKeys: [String] = []
                for (k, target) in remaining {
                    let hashHit = !rawHashes.isEmpty && !target.allLowercaseHashes.isDisjoint(with: rawHashes)
                    let mixHit = mixId > 0 && (target.albumAudioId == mixId || target.audioId == mixId || target.mixSongId == String(mixId))
                    let idHit = !songId.isEmpty && target.id == songId
                    if hashHit || mixHit || idHit {
                        resolved[k] = fid
                        matchedKeys.append(k)
                    }
                }
                for k in matchedKeys { remaining.removeValue(forKey: k) }
            }
        }

        let (expectedCount, firstArr) = await fetchRawPage(1)
        scan(firstArr)
        guard !remaining.isEmpty, !firstArr.isEmpty else { return resolved }

        let effPageSize = (firstArr.count > 0 && firstArr.count < pageSize && expectedCount > firstArr.count)
            ? firstArr.count
            : pageSize
        if expectedCount > effPageSize {
            let totalPages = min(max((expectedCount + effPageSize - 1) / effPageSize, 1), 40)
            if totalPages >= 2 {
                for page in stride(from: totalPages, through: 2, by: -1) {
                    if Task.isCancelled || remaining.isEmpty { break }
                    let (_, arr) = await fetchRawPage(page)
                    scan(arr)
                }
            }
        } else if expectedCount <= 0 && firstArr.count >= effPageSize {
            for page in 2 ... 40 {
                if Task.isCancelled || remaining.isEmpty { break }
                let (_, arr) = await fetchRawPage(page)
                if arr.isEmpty { break }
                scan(arr)
                if arr.count < effPageSize { break }
            }
        }
        return resolved
    }

    private func fetchCloudPlaylistTracksDetailed(
        listId: Int64,
        type: Int,
        session: KugouSession,
        existingTracksHint: [Song],
        onProgress: (@Sendable ([Song]) async -> Void)?
    ) async throws -> PlaylistSongsFetchResult {
        let reuseIndex = PlaylistTrackReuseIndex.fromTracks(existingTracksHint)
        var allSongs: [Song] = []
        var seenTrackKeys = Set<String>()
        var resolvedListVer: Int64 = 0
        var totalReported = 0
        var totalRawSlots = 0
        var totalShielded = 0
        var anyPageFailed = false
        let pageSize = 300
        var effectivePageSize = pageSize

        for page in 1 ... 40 {
            try Task.checkCancellation()
            var resp: KugouApiResponse? = nil
            var lastTransientFailure = false

            for attempt in 0 ..< 3 {
                try Task.checkCancellation()
                do {
                    let cand = try await transport.callAdvanced(
                        path: "/v4/get_list_all_file_v3",
                        session: session,
                        body: .object([
                            "listid": .int(listId),
                            "userid": .string(session.userId),
                            "type": .int(Int64(type)),
                            "page": .int(Int64(page)),
                            "pagesize": .int(Int64(pageSize)),
                            "area_code": .int(1),
                            "allplatform": .int(1),
                            "show_cover": .int(1),
                            "token": .string(session.token)
                        ]),
                        host: KugouTransport.defaultGatewayHost,
                        method: "POST",
                        headers: ["x-router": "cloudlist.service.kugou.com"],
                        sign: true,
                        includeDefaultParams: true,
                        idempotent: true
                    )
                    try cand.throwIfInvalidSession()
                    if cand.success {
                        resp = cand
                        lastTransientFailure = false
                        break
                    }
                    let isTransient = [408, 429, 500, 502, 503, 504].contains(cand.httpCode)
                    if !isTransient {
                        resp = cand
                        lastTransientFailure = false
                        break
                    }
                    lastTransientFailure = true
                } catch let apiErr as KugouApiError where apiErr.isInvalidSession {
                    throw apiErr
                } catch {
                    lastTransientFailure = true
                }
                if attempt < 2 {
                    try? await Task.sleep(nanoseconds: attempt == 0 ? 200_000_000 : 500_000_000)
                }
            }

            guard let resp, resp.success else {
                if lastTransientFailure { anyPageFailed = true }
                break
            }

            let d = resp.data.obj("data") ?? resp.data
            let ver = d.int64("list_ver") ?? d.int64("ver") ?? resp.data.int64("list_ver") ?? 0
            if ver > resolvedListVer { resolvedListVer = ver }
            let reported = d.number("count") ?? d.number("total") ?? resp.data.number("count") ?? 0
            if reported > totalReported { totalReported = reported }
            let rawArr = d.objects("info") + d.objects("list") + d.objects("lists") + d.objects("songs")
            if rawArr.isEmpty { break }

            if page == 1 && rawArr.count > 0 && rawArr.count < pageSize && totalReported > rawArr.count {
                effectivePageSize = rawArr.count
            }
            totalRawSlots += rawArr.count

            var rawPageSongs: [Song] = []
            var origMeta: [(fid: Int64, mix: Int64, rawHash: String, addSec: Int64, sort: Int64)] = []
            for obj in rawArr {
                if KugouSongParser.isShieldedPlaylistEntry(obj) {
                    totalShielded += 1
                    continue
                }
                let fid = obj.int64("fileid") ?? obj.int64("file_id") ?? 0
                let rawAdd = obj.int64("addtime") ?? obj.int64("add_time") ?? obj.int64("collecttime") ?? obj.int64("inlist_time") ?? obj.int64("create_time") ?? 0
                let addSec: Int64 = rawAdd > 10_000_000_000 ? rawAdd / 1000 : max(0, rawAdd)
                let sortVal = max(0, obj.int64("sort") ?? obj.int64("sort_id") ?? obj.int64("order") ?? 0)
                var parsed = KugouSongParser.parseSong(obj)
                parsed.title = stripKnownAudioFileExtension(parsed.title)
                if fid > 0 { parsed.fileId = fid }
                if addSec > 0 { parsed.addTimeSec = addSec }
                if sortVal > 0 { parsed.cloudSortOrder = sortVal }
                if (!parsed.title.isEmpty && parsed.title != "未知歌曲") || !parsed.hash.isEmpty {
                    rawPageSongs.append(parsed)
                    origMeta.append((parsed.fileId, parsed.albumAudioId, parsed.hash128.isEmpty ? parsed.hash : parsed.hash128, parsed.addTimeSec, parsed.cloudSortOrder))
                }
            }

            if !rawPageSongs.isEmpty {
                let enriched = await catalogRepo.enrichPlaylistPageIncremental(rawPageSongs, reuseIndex: reuseIndex)
                var addedInPage = 0
                for (idx, s) in enriched.enumerated() {
                    let meta = idx < origMeta.count ? origMeta[idx] : (s.fileId, s.albumAudioId, s.hash, s.addTimeSec, s.cloudSortOrder)
                    var restored = s
                    restored.title = stripKnownAudioFileExtension(restored.title)
                    if meta.fid > 0 { restored.fileId = meta.fid }
                    if meta.addSec > 0 { restored.addTimeSec = meta.addSec }
                    if meta.sort > 0 { restored.cloudSortOrder = meta.sort }
                    let dedupKey = Self.playlistTrackDedupKey(song: restored, origFileId: meta.fid, origMixSongId: meta.mix, origRawHash: meta.rawHash)
                    if seenTrackKeys.insert(dedupKey).inserted {
                        allSongs.append(restored)
                        addedInPage += 1
                    }
                }
                if addedInPage > 0 {
                    await onProgress?(Self.sortCloudPlaylistTracksToOfficialOrder(allSongs))
                }
                if addedInPage == 0 && (totalReported <= 0 || totalRawSlots >= totalReported) { break }
            }
            if totalReported > 0 && totalRawSlots >= totalReported { break }
            if rawArr.count < effectivePageSize && (totalReported <= 0 || totalRawSlots >= totalReported) { break }
        }

        let ordered = Self.sortCloudPlaylistTracksToOfficialOrder(allSongs)
        return PlaylistSongsFetchResult(
            songs: ordered,
            reportedTotal: max(totalReported, ordered.count),
            rawSlotCount: totalRawSlots,
            shieldedCount: totalShielded,
            isComplete: !anyPageFailed,
            listVersion: resolvedListVer
        )
    }

    private func fetchPublicPlaylistSongsAllDetailed(
        collectionId: String,
        session: KugouSession?,
        existingTracksHint: [Song],
        onProgress: (@Sendable ([Song]) async -> Void)?
    ) async throws -> PlaylistSongsFetchResult {
        guard !collectionId.isEmpty else { return PlaylistSongsFetchResult() }
        let reuseIndex = PlaylistTrackReuseIndex.fromTracks(existingTracksHint)
        var allSongs: [Song] = []
        var seenKeys = Set<String>()
        var expectedTotal = 0
        var rawSlots = 0
        var shielded = 0
        var offset = 0
        let pageSize = 200

        for _ in 0 ..< 100 {
            try Task.checkCancellation()
            let resp = try await transport.call(
                path: "/pubsongs/v2/get_other_list_file_nofilt",
                session: session,
                query: [
                    "area_code": "1",
                    "begin_idx": String(offset),
                    "plat": "1",
                    "type": "1",
                    "mode": "1",
                    "personal_switch": "1",
                    "pagesize": String(pageSize),
                    "global_collection_id": collectionId
                ],
                idempotent: true
            )
            guard resp.success else { break }
            let d = resp.data.obj("data") ?? resp.data
            let total = d.number("total") ?? d.number("count") ?? 0
            if total > expectedTotal { expectedTotal = total }
            let rawArr = d.objects("songs") + d.objects("info") + d.objects("list")
            if rawArr.isEmpty { break }

            rawSlots += rawArr.count
            var pageSongs: [Song] = []
            var origMeta: [(fid: Int64, mix: Int64, rawHash: String)] = []
            for obj in rawArr {
                if KugouSongParser.isShieldedPlaylistEntry(obj) {
                    shielded += 1
                    continue
                }
                let s = KugouSongParser.parseSong(obj)
                if (!s.hash.isEmpty || !s.id.isEmpty) && s.title != "未知歌曲" {
                    pageSongs.append(s)
                    origMeta.append((s.fileId, s.albumAudioId, s.hash128.isEmpty ? s.hash : s.hash128))
                }
            }
            let enriched = await catalogRepo.enrichPlaylistPageIncremental(pageSongs, reuseIndex: reuseIndex)
            var added = 0
            for (idx, s) in enriched.enumerated() {
                let m = idx < origMeta.count ? origMeta[idx] : (s.fileId, s.albumAudioId, s.hash)
                let k = Self.playlistTrackDedupKey(song: s, origFileId: m.fid, origMixSongId: m.mix, origRawHash: m.rawHash)
                if seenKeys.insert(k).inserted {
                    allSongs.append(s)
                    added += 1
                }
            }
            if added > 0 { await onProgress?(allSongs) }
            let step = (d.number("pagesize").flatMap { ($0 > 0 && $0 < pageSize) ? $0 : nil }) ?? pageSize
            offset += step
            if expectedTotal > 0 && offset >= expectedTotal { break }
            if expectedTotal == 0 && rawArr.count < 30 { break }
        }

        return PlaylistSongsFetchResult(
            songs: allSongs,
            reportedTotal: max(expectedTotal, allSongs.count),
            rawSlotCount: rawSlots,
            shieldedCount: shielded,
            isComplete: true
        )
    }

    private static func buildAddSongItem(_ song: Song, number: Int) -> KugouJSON {
        let cleanTitle = stripKnownAudioFileExtension(song.title)
        let fullName = (!song.artist.isEmpty && song.artist != "未知歌手" && !cleanTitle.contains(" - "))
            ? "\(song.artist) - \(cleanTitle)"
            : cleanTitle
        let mixId = song.albumAudioId > 0
            ? song.albumAudioId
            : (song.audioId > 0 ? song.audioId : (Int64(song.mixSongId) ?? Int64(song.id) ?? 0))
        let primaryHash = (song.hash128.isEmpty ? song.hash : song.hash128).uppercased()
        return .object([
            "number": .int(Int64(number)),
            "name": .string(fullName),
            "hash": .string(primaryHash),
            "size": .int(max(0, song.fileSize128 > 0 ? song.fileSize128 : song.fileSizeByte)),
            "sort": .int(0),
            "timelen": .int(max(0, song.durationMs / 1000)),
            "bitrate": .int(Int64(song.bitrateKbps > 0 ? song.bitrateKbps : 128)),
            "album_id": .int(Int64(song.albumId) ?? 0),
            "mixsongid": .int(mixId)
        ])
    }

    private static func parseAddSongResult(_ resp: KugouApiResponse) -> AddPlaylistSongResult {
        guard resp.status == 1 || resp.code == 0 else { return AddPlaylistSongResult(success: false) }
        let d = resp.data.obj("data") ?? resp.data
        let firstItem = (d.objects("add_songs") + d.objects("info") + d.objects("list") + d.objects("data")
            + resp.data.objects("info") + resp.body.objects("info")).first
        let fid = max(0, firstItem?.int64("fileid") ?? firstItem?.int64("file_id")
            ?? d.int64("fileid") ?? d.int64("file_id") ?? resp.data.int64("fileid") ?? resp.body.int64("fileid") ?? 0)
        let ver = max(0, d.int64("list_ver") ?? d.int64("ver") ?? resp.data.int64("list_ver") ?? resp.body.int64("list_ver") ?? 0)
        return AddPlaylistSongResult(success: true, fileId: fid, listVersion: ver)
    }

    private static func extractPurchasedJsonObjects(_ root: KugouJSON) -> [KugouJSON] {
        if let topArr = root.arr("data"), !topArr.isEmpty {
            return topArr.filter { $0.objectValue != nil }
        }
        let keys = ["goods", "info", "audio_list", "list", "lists", "songs", "album_list", "albums", "goods_list", "rows", "records", "data"]
        for node in [root.obj("data"), root].compactMap({ $0 }) {
            for k in keys {
                let objs = node.objects(k)
                if !objs.isEmpty { return objs }
            }
            if let map = node.objectValue {
                for (_, v) in map {
                    if let arr = v.arrayValue {
                        let objs = arr.filter { $0.objectValue != nil }
                        if !objs.isEmpty { return objs }
                    }
                }
            }
        }
        return []
    }
}
