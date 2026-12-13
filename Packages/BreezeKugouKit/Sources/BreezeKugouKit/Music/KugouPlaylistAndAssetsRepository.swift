import Foundation
import BreezeCore

// MARK: - Playlist Fetch Result Model

public struct PlaylistSongsFetchResult: Hashable, Sendable {
    public let songs: [Song]
    public let reportedTotal: Int
    public let rawSlotCount: Int
    public let shieldedCount: Int
    public let isComplete: Bool

    public init(
        songs: [Song] = [],
        reportedTotal: Int = 0,
        rawSlotCount: Int = 0,
        shieldedCount: Int = 0,
        isComplete: Bool = true
    ) {
        self.songs = songs
        self.reportedTotal = reportedTotal
        self.rawSlotCount = rawSlotCount
        self.shieldedCount = shieldedCount
        self.isComplete = isComplete
    }
}

// MARK: - KugouPlaylistAndAssetsRepository

/// Full playlist management & user assets repository aligned with:
/// - `MusicRepoPlaylistApi.kt` & `KugouPlaylistCloudSyncApi.kt`
/// - `MusicRepoUserAssetsApi.kt` & `KugouListenRankAndPrefApi.kt`
public actor KugouPlaylistAndAssetsRepository {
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

    // MARK: - User Playlists (Created + Liked + Favorited)

    public func fetchUserPlaylists(expectedContext: AccountContext? = nil) async throws -> [Playlist] {
        try await sessionManager.authenticated(expectedContext: expectedContext) { session in
            let nowSec = Int64(Date().timeIntervalSince1970)
            let body: KugouJSON = .object([
                "userid": .int(Int64(session.userId) ?? 0),
                "token": .string(session.token),
                "total_ver": .int(0),
                "type": .int(2),
                "page": .int(1),
                "pagesize": .int(200)
            ])
            let resp = try await self.transport.callAdvanced(
                path: "/v7/get_all_list",
                session: session,
                query: ["plat": "1", "clienttime": String(nowSec)],
                body: body,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            try resp.requireSuccess(fallback: "获取个人歌单失败")

            let rawList = resp.data.objects("info") + resp.data.objects("list")
            var playlists: [Playlist] = []
            for obj in rawList {
                let listId = obj.int64("listid") ?? 0
                let isDef = obj.number("is_def") ?? 0
                let type = obj.number("type") ?? 0
                let source = obj.number("source") ?? 0
                let rawTitle = (obj.text("name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if rawTitle.isEmpty { continue }

                let isLiked = (listId == 2) || (isDef == 2) || rawTitle == "我喜欢"
                let isCreatedByMe = isLiked || (type == 0 && source != 2)
                let isFavorite = !isCreatedByMe
                let gid = obj.text("global_collection_id") ?? obj.text("list_create_gid") ?? ""
                let createGid = obj.text("list_create_gid") ?? gid
                let createUid = obj.text("list_create_userid") ?? ""
                let createLid = obj.text("list_create_listid") ?? ""
                let specialId = obj.text("specialid") ?? ""
                let cover = KugouSongParser.imageUrl(obj.text("pic") ?? obj.text("cover"))
                let count = obj.number("count") ?? 0

                let pl = Playlist(
                    id: gid.isEmpty ? String(listId) : gid,
                    title: rawTitle,
                    coverUrl: cover,
                    trackCount: max(0, count),
                    playCount: obj.text("play_count") ?? "",
                    description: obj.text("intro") ?? "",
                    creatorName: obj.text("list_create_username") ?? "",
                    isCreatedByMe: isCreatedByMe,
                    isFavorite: isFavorite,
                    isLiked: isLiked,
                    listId: listId,
                    globalCollectionId: gid,
                    totalVersion: obj.int64("total_ver") ?? 0,
                    listCreateUserid: createUid,
                    listCreateListid: createLid,
                    listCreateGid: createGid,
                    specialId: specialId == "0" ? "" : specialId,
                    isLocalOnly: false,
                    hasCustomCover: Playlist.isCustomPlaylistCoverUrl(cover)
                )
                playlists.append(pl)
                await self.cachePlaylistMeta(pl)
            }
            return playlists
        }
    }

    // MARK: - Playlist Songs (Unlimited Paging + Cloud /v4/get_list_all_file_v3 Supplement + Authoritative TrackCount)

    public func fetchPlaylistSongsDetailed(
        playlist: Playlist,
        expectedContext: AccountContext? = nil,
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

        // 1. User-owned / Liked playlist: prioritize authoritative private cloud endpoint /v4/get_list_all_file_v3 (type=0)
        if (playlist.isCreatedByMe || playlist.isLiked), let session {
            let ownListId = playlist.resolveEffectiveListId()
            if ownListId > 0 {
                if let cloud = try? await fetchCloudPlaylistTracksDetailed(
                    listId: ownListId,
                    type: 0,
                    session: session,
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
                onProgress: result.songs.isEmpty ? onProgress : nil
            ), !cloudFav.songs.isEmpty {
                let merged = KugouSongParser.deduplicateSongs(result.songs + cloudFav.songs)
                result = PlaylistSongsFetchResult(
                    songs: merged,
                    reportedTotal: max(result.reportedTotal, cloudFav.reportedTotal, playlist.trackCount),
                    rawSlotCount: max(result.rawSlotCount, cloudFav.rawSlotCount),
                    shieldedCount: max(result.shieldedCount, cloudFav.shieldedCount),
                    isComplete: result.isComplete || cloudFav.isComplete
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

        let resp = try await transport.callAdvanced(
            path: "/v3/get_list_info",
            session: session,
            body: body,
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "pubsongs.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let info = resp.data.arr("data")?.first ?? resp.data.obj("data") ?? resp.data
        let title = KugouSongParser.stripHtmlEm(info.text("name") ?? info.text("listname") ?? info.text("specialname") ?? "")
        guard !title.isEmpty else { return nil }
        let gid = info.text("global_collection_id") ?? info.text("list_create_gid") ?? cleanId
        let pl = Playlist(
            id: gid,
            title: title,
            coverUrl: KugouSongParser.imageUrl(info.text("pic") ?? info.text("cover") ?? info.text("img") ?? info.text("imgurl")),
            trackCount: info.number("count") ?? info.number("songcount") ?? 0,
            playCount: info.text("play_count") ?? info.text("playcount") ?? "",
            description: info.text("intro") ?? info.text("description") ?? "",
            creatorName: info.text("nickname") ?? info.text("username") ?? "",
            isCreatedByMe: false,
            isFavorite: false,
            isLiked: false,
            globalCollectionId: gid,
            listCreateUserid: info.text("list_create_userid") ?? "",
            listCreateListid: info.text("list_create_listid") ?? "",
            listCreateGid: gid,
            specialId: info.text("specialid") ?? ""
        )
        cachePlaylistMeta(pl)
        return pl
    }

    // MARK: - Playlist CRUD, Batch Song Add/Remove, Drag-Sort Cloud Sync & Custom 1:1 Cover Upload

    public func createPlaylist(name: String, isPrivate: Bool = false) async throws -> Int64 {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw KugouApiError(message: "歌单名称不能为空") }
        return try await sessionManager.authenticated { session in
            let body: KugouJSON = .object([
                "userid": .int(Int64(session.userId) ?? 0),
                "token": .string(session.token),
                "name": .string(cleanName),
                "type": .int(0),
                "is_pri": .int(isPrivate ? 1 : 0),
                "source": .int(1)
            ])
            let resp = try await self.transport.callAdvanced(
                path: "/v4/add_list",
                session: session,
                body: body,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"],
                sign: true,
                includeDefaultParams: true
            )
            try resp.requireSuccess(fallback: "创建歌单失败")
            return resp.data.int64("listid") ?? resp.data.obj("info")?.int64("listid") ?? 0
        }
    }

    public func renamePlaylist(listId: Int64, newName: String, description: String? = nil) async throws -> Bool {
        guard listId > 0 else { return false }
        let cleanName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return false }
        return try await sessionManager.authenticated { session in
            var bodyMap: [String: KugouJSON] = [
                "userid": .int(Int64(session.userId) ?? 0),
                "token": .string(session.token),
                "listid": .int(listId),
                "name": .string(cleanName)
            ]
            if let description {
                bodyMap["intro"] = .string(description)
            }
            let resp = try await self.transport.callAdvanced(
                path: "/v4/edit_list",
                session: session,
                body: .object(bodyMap),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"],
                sign: true,
                includeDefaultParams: true
            )
            try resp.requireSuccess(fallback: "修改歌单信息失败")
            return true
        }
    }

    public func deletePlaylist(listId: Int64) async throws -> Bool {
        guard listId > 0 else { return false }
        return try await sessionManager.authenticated { session in
            let resp = try await self.transport.callAdvanced(
                path: "/v4/delete_list",
                session: session,
                body: .object([
                    "userid": .int(Int64(session.userId) ?? 0),
                    "token": .string(session.token),
                    "listid": .int(listId)
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"],
                sign: true,
                includeDefaultParams: true
            )
            try resp.requireSuccess(fallback: "删除歌单失败")
            return true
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
                let resourceArr: [KugouJSON] = chunk.map { s in
                    .object([
                        "name": .string("\(s.artist) - \(s.title)"),
                        "hash": .string(s.hash.lowercased()),
                        "size": .int(s.fileSize128 > 0 ? s.fileSize128 : s.fileSizeByte),
                        "timelen": .int(max(0, s.durationMs)),
                        "mixsongid": .int(s.albumAudioId > 0 ? s.albumAudioId : (Int64(s.mixSongId) ?? 0))
                    ])
                }
                let resp = try await self.transport.callAdvanced(
                    path: "/v4/add_song",
                    session: session,
                    body: .object([
                        "userid": .int(Int64(session.userId) ?? 0),
                        "token": .string(session.token),
                        "listid": .int(listId),
                        "list_ver": .int(0),
                        "type": .int(0),
                        "resource": .array(resourceArr)
                    ]),
                    host: KugouTransport.defaultGatewayHost,
                    method: "POST",
                    headers: ["x-router": "cloudlist.service.kugou.com"],
                    sign: true,
                    includeDefaultParams: true
                )
                try resp.throwIfInvalidSession()
                if resp.success { added += chunk.count }
            }
            return added
        }
    }

    public func removeSongsFromPlaylist(listId: Int64, fileIds: [Int64]) async throws -> Bool {
        let validIds = fileIds.filter { $0 > 0 }
        guard listId > 0, !validIds.isEmpty else { return false }
        return try await sessionManager.authenticated { session in
            let resourceArr: [KugouJSON] = validIds.map { .object(["fileid": .int($0)]) }
            let resp = try await self.transport.callAdvanced(
                path: "/v4/delete_songs",
                session: session,
                body: .object([
                    "userid": .int(Int64(session.userId) ?? 0),
                    "token": .string(session.token),
                    "listid": .int(listId),
                    "list_ver": .int(0),
                    "type": .int(0),
                    "resource": .array(resourceArr)
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"],
                sign: true,
                includeDefaultParams: true
            )
            try resp.throwIfInvalidSession()
            return resp.success
        }
    }

    /// Cloud drag-and-drop track ordering sync (`/v4/sort_songs` encrypted AES+RSA payload).
    public func syncPlaylistTrackOrderOnCloud(listId: Int64, orderedFileIds: [Int64]) async throws -> Bool {
        let validIds = orderedFileIds.filter { $0 > 0 }
        guard listId > 0, validIds.count >= 2 else { return false }
        return try await sessionManager.authenticated { session in
            let dev = await self.sessionManager.deviceIdentity()
            let nowSec = Int64(Date().timeIntervalSince1970)
            let orderArr: [KugouJSON] = validIds.enumerated().map { idx, fid in
                .object(["fileid": .int(fid), "sort": .int(Int64(idx + 1))])
            }
            let payload = KugouJSON.object([
                "listid": .int(listId),
                "type": .int(0),
                "data": .array(orderArr)
            ]).toJSONString()

            let (aesKey, cipherBytes) = try KugouSigner.playlistAesEncryptBytes(payload)
            let pJson = KugouJSON.object([
                "aes": .string(aesKey),
                "uid": .int(Int64(session.userId) ?? 0),
                "token": .string(session.token)
            ]).toJSONString()
            let p = try KugouSigner.rsaEncryptPKCS1(pJson, lite: true).uppercased()

            let rawBytes = try await self.transport.requestBinaryBytes(
                path: "/v4/sort_songs",
                session: session,
                query: [
                    "clienttime": String(nowSec),
                    "mid": dev.mid,
                    "key": KugouSigner.paramsKey(clientTime: nowSec),
                    "clientver": String(KugouSigner.clientVersion),
                    "appid": String(KugouSigner.appID),
                    "p": p
                ],
                rawBodyBytes: cipherBytes,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: [
                    "x-router": "cloudlist.service.kugou.com",
                    "Content-Type": "application/octet-stream"
                ],
                sign: false,
                includeDefaultParams: false,
                device: dev
            )
            guard let decoded = KugouSongParser.decodeEncryptedJsonResponse(rawBytes, aesKey: aesKey) else {
                return false
            }
            return decoded.number("status") == 1 || decoded.number("err_code") == 0
        }
    }

    /// Uploads a 1:1 cropped custom playlist cover JPEG (`SecurityGuards.isSafeImagePayload` validated)
    /// and binds the returned URL to the cloud playlist (`/v4/edit_list`).
    public func uploadPlaylistCustomCover(listId: Int64, jpegData: Data) async throws -> String {
        guard listId > 0 else { throw KugouApiError(message: "无效歌单 ID") }
        guard SecurityGuards.isSafeImagePayload(jpegData, maxBytes: 5 * 1024 * 1024) else {
            throw KugouApiError(message: "自定义封面图片校验失败或体积超过 5MB", isSecurityBlocked: true)
        }
        return try await sessionManager.authenticated { session in
            let dev = await self.sessionManager.deviceIdentity()
            let nowSec = Int64(Date().timeIntervalSince1970)
            let rawResp = try await self.transport.requestBinaryBytes(
                path: "/v2/upload_pic",
                session: session,
                query: [
                    "userid": session.userId,
                    "token": session.token,
                    "listid": String(listId),
                    "clienttime": String(nowSec),
                    "md5": KugouSigner.md5(jpegData)
                ],
                rawBodyBytes: jpegData,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: [
                    "x-router": "cloudlist.service.kugou.com",
                    "Content-Type": "image/jpeg"
                ],
                sign: true,
                includeDefaultParams: true,
                device: dev
            )
            let json = KugouJSON.parse(data: rawResp) ?? .object([:])
            let uploadedUrl = KugouSongParser.imageUrl(json.obj("data")?.text("url") ?? json.text("url") ?? json.text("pic"))
            guard !uploadedUrl.isEmpty else {
                throw KugouApiError(message: "上传歌单封面未返回有效地址")
            }
            _ = try? await self.syncPlaylistDefaultCoverOnCloud(listId: listId, coverUrl: uploadedUrl)
            return uploadedUrl
        }
    }

    public func syncPlaylistDefaultCoverOnCloud(listId: Int64, coverUrl: String) async throws -> Bool {
        guard listId > 0, !coverUrl.isEmpty else { return false }
        return try await sessionManager.authenticated { session in
            let resp = try await self.transport.callAdvanced(
                path: "/v4/edit_list",
                session: session,
                body: .object([
                    "userid": .int(Int64(session.userId) ?? 0),
                    "token": .string(session.token),
                    "listid": .int(listId),
                    "pic": .string(coverUrl)
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"],
                sign: true,
                includeDefaultParams: true
            )
            try resp.throwIfInvalidSession()
            return resp.success
        }
    }

    // MARK: - User Assets (Purchased Songs/Albums, Followed Artists, Recent Play, Cloud Blacklist, Cloud Listen Rank & Preference)

    public func fetchLatestListenSongs(pageSize: Int = 50) async throws -> [Song] {
        try await sessionManager.authenticated { session in
            let resp = try await self.transport.callAdvanced(
                path: "/v1/playhistory/list",
                session: session,
                query: ["pagesize": String(min(max(pageSize, 10), 100))],
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: ["x-router": "musicapi.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            try resp.throwIfInvalidSession()
            return KugouSongParser.parseSongs(resp.data)
        }
    }

    public func fetchUserPurchasedSongs(page: Int = 1, pageSize: Int = 50) async throws -> [PurchasedSongItem] {
        try await sessionManager.authenticated { session in
            let resp = try await self.transport.callAdvanced(
                path: "/v1/get_buy_music",
                session: session,
                query: ["page": String(max(1, page)), "pagesize": String(min(max(pageSize, 10), 100))],
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: ["x-router": "usercenter.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            try resp.throwIfInvalidSession()
            let arr = resp.data.objects("list") + resp.data.objects("info")
            return arr.compactMap { obj in
                let parsed = KugouSongParser.parseSong(obj)
                let sid = obj.text("album_audio_id") ?? obj.text("song_id") ?? parsed.id
                guard !sid.isEmpty else { return nil }
                return PurchasedSongItem(
                    songId: sid,
                    songName: parsed.title,
                    singerName: parsed.artist,
                    buyTime: obj.text("buy_time") ?? obj.text("pay_time") ?? "",
                    song: parsed
                )
            }
        }
    }

    public func fetchUserPurchasedAlbums(page: Int = 1, pageSize: Int = 20) async throws -> [PurchasedAlbumItem] {
        try await sessionManager.authenticated { session in
            let resp = try await self.transport.callAdvanced(
                path: "/v1/get_buy_album",
                session: session,
                query: ["page": String(max(1, page)), "pagesize": String(min(max(pageSize, 10), 50))],
                host: KugouTransport.defaultGatewayHost,
                method: "GET",
                headers: ["x-router": "usercenter.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            try resp.throwIfInvalidSession()
            let arr = resp.data.objects("list") + resp.data.objects("info")
            return arr.compactMap { rawObj in
                let o = rawObj.obj("album_info") ?? rawObj.obj("goods_info") ?? rawObj
                guard let aid = o.text("album_id") ?? o.text("albumid") ?? rawObj.text("album_id"), !aid.isEmpty else { return nil }
                return PurchasedAlbumItem(
                    albumId: aid,
                    albumName: o.text("album_name") ?? o.text("name") ?? "数字专辑",
                    singerName: o.text("author_name") ?? o.text("singer_name") ?? "群星",
                    coverUrl: KugouSongParser.imageUrl(o.text("sizable_cover") ?? o.text("album_img") ?? o.text("cover")),
                    songCount: o.number("song_count") ?? o.number("audio_count") ?? 0,
                    buyTime: rawObj.text("buy_time") ?? rawObj.text("pay_time") ?? ""
                )
            }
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

            let body: KugouJSON = .object([
                "userid": .int(Int64(session.userId) ?? 0),
                "source": .int(Int64(source)),
                "label": .string(normalizedLabel),
                "p": .string(pLower),
                "page": .int(Int64(max(1, page))),
                "pagesize": .int(Int64(min(max(pageSize, 1), 500)))
            ])

            let resp = try await self.transport.call(
                path: "/v2/get_list_items",
                session: session,
                body: body,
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

    // MARK: - Private Paging & Cloud Sync Implementations

    private func cachePlaylistMeta(_ playlist: Playlist) {
        for key in playlist.globalCacheKeys() {
            collectedMetaCache[key] = playlist
        }
    }

    private func fetchCloudPlaylistTracksDetailed(
        listId: Int64,
        type: Int,
        session: KugouSession,
        onProgress: (@Sendable ([Song]) async -> Void)?
    ) async throws -> PlaylistSongsFetchResult {
        var allSongs: [Song] = []
        var totalReported = 0
        var totalRawSlots = 0
        var totalShielded = 0
        var page = 1
        let pageSize = 200

        while page <= 100 {
            try Task.checkCancellation()
            let resp = try await transport.callAdvanced(
                path: "/v4/get_list_all_file_v3",
                session: session,
                body: .object([
                    "userid": .int(Int64(session.userId) ?? 0),
                    "token": .string(session.token),
                    "listid": .int(listId),
                    "type": .int(Int64(type)),
                    "page": .int(Int64(page)),
                    "pagesize": .int(Int64(pageSize))
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "cloudlist.service.kugou.com"],
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            )
            try resp.throwIfInvalidSession()

            let d = resp.data.obj("data") ?? resp.data
            let reported = d.number("total") ?? d.number("count") ?? 0
            if reported > totalReported { totalReported = reported }
            let rawArr = d.objects("info") + d.objects("songs") + d.objects("list")
            if rawArr.isEmpty { break }

            totalRawSlots += rawArr.count
            var pageSongs: [Song] = []
            for obj in rawArr {
                if KugouSongParser.isShieldedPlaylistEntry(obj) {
                    totalShielded += 1
                    continue
                }
                let s = KugouSongParser.parseSong(obj)
                if !s.hash.isEmpty || !s.id.isEmpty {
                    pageSongs.append(s)
                }
            }
            let enriched = await catalogRepo.enrichSongsPrivilegeLite(pageSongs)
            let before = allSongs.count
            allSongs = KugouSongParser.deduplicateSongs(allSongs + enriched)
            if allSongs.count > before {
                await onProgress?(allSongs)
            }
            if rawArr.count < pageSize || (totalReported > 0 && totalRawSlots >= totalReported) {
                break
            }
            page += 1
        }

        return PlaylistSongsFetchResult(
            songs: allSongs,
            reportedTotal: max(totalReported, allSongs.count),
            rawSlotCount: totalRawSlots,
            shieldedCount: totalShielded,
            isComplete: true
        )
    }

    private func fetchPublicPlaylistSongsAllDetailed(
        collectionId: String,
        session: KugouSession?,
        onProgress: (@Sendable ([Song]) async -> Void)?
    ) async throws -> PlaylistSongsFetchResult {
        guard !collectionId.isEmpty else { return PlaylistSongsFetchResult() }
        var allSongs: [Song] = []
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
            for obj in rawArr {
                if KugouSongParser.isShieldedPlaylistEntry(obj) {
                    shielded += 1
                    continue
                }
                let s = KugouSongParser.parseSong(obj)
                if (!s.hash.isEmpty || !s.id.isEmpty) && s.title != "未知歌曲" {
                    pageSongs.append(s)
                }
            }
            let enriched = await catalogRepo.enrichSongsPrivilegeLite(pageSongs)
            let prev = allSongs.count
            allSongs = KugouSongParser.deduplicateSongs(allSongs + enriched)
            if allSongs.count > prev {
                await onProgress?(allSongs)
            }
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
}
