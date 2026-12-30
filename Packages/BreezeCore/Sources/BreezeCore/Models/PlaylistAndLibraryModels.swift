import Foundation

// MARK: - Playlist

public struct Playlist: Codable, Hashable, Identifiable, Sendable {
    public struct ParsedCollectionGid: Codable, Hashable, Sendable {
        public let collectionType: String
        public let ownerUid: String
        public let ownerListId: String
        public let canonicalCore: String

        public init(
            collectionType: String,
            ownerUid: String,
            ownerListId: String,
            canonicalCore: String
        ) {
            self.collectionType = collectionType
            self.ownerUid = ownerUid
            self.ownerListId = ownerListId
            self.canonicalCore = canonicalCore
        }

        /// Legacy `collection_1_{uid}_{specialId}_0` uses the 4th segment as global `specialId`.
        public var isLegacySpecialCollection: Bool {
            collectionType == "1"
        }

        public var ownerCompositeKey: String {
            "src:\(ownerUid):\(ownerListId)"
        }
    }

    public var id: String
    public var title: String
    public var coverUrl: String
    public var trackCount: Int
    public var playCount: String
    public var description: String
    public var creatorName: String
    public var isCreatedByMe: Bool
    public var isFavorite: Bool
    public var isLiked: Bool
    public var listId: Int64
    public var globalCollectionId: String
    public var totalVersion: Int64
    public var listCreateUserid: String
    public var listCreateListid: String
    public var listCreateGid: String
    public var specialId: String
    public var isLocalOnly: Bool
    public var hasCustomCover: Bool
    public var listVersion: Int64
    public var updateTimeSec: Int64

    public init(
        id: String,
        title: String,
        coverUrl: String = "",
        trackCount: Int = 0,
        playCount: String = "",
        description: String = "",
        creatorName: String = "",
        isCreatedByMe: Bool = true,
        isFavorite: Bool = false,
        isLiked: Bool = false,
        listId: Int64 = 0,
        globalCollectionId: String = "",
        totalVersion: Int64 = 0,
        listCreateUserid: String = "",
        listCreateListid: String = "",
        listCreateGid: String = "",
        specialId: String = "",
        isLocalOnly: Bool = false,
        hasCustomCover: Bool = false,
        listVersion: Int64 = 0,
        updateTimeSec: Int64 = 0
    ) {
        self.id = id
        self.title = title
        self.coverUrl = coverUrl
        self.trackCount = trackCount
        self.playCount = playCount
        self.description = description
        self.creatorName = creatorName
        self.isCreatedByMe = isCreatedByMe
        self.isFavorite = isFavorite
        self.isLiked = isLiked
        self.listId = listId
        self.globalCollectionId = globalCollectionId
        self.totalVersion = totalVersion
        self.listCreateUserid = listCreateUserid
        self.listCreateListid = listCreateListid
        self.listCreateGid = listCreateGid
        self.specialId = specialId
        self.isLocalOnly = isLocalOnly
        self.hasCustomCover = hasCustomCover
        self.listVersion = listVersion
        self.updateTimeSec = updateTimeSec
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, coverUrl, trackCount, playCount, description, creatorName
        case isCreatedByMe, isFavorite, isLiked, listId, globalCollectionId, totalVersion
        case listCreateUserid, listCreateListid, listCreateGid, specialId, isLocalOnly, hasCustomCover
        case listVersion, updateTimeSec
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.coverUrl = try c.decodeIfPresent(String.self, forKey: .coverUrl) ?? ""
        self.trackCount = try c.decodeIfPresent(Int.self, forKey: .trackCount) ?? 0
        self.playCount = try c.decodeIfPresent(String.self, forKey: .playCount) ?? ""
        self.description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.creatorName = try c.decodeIfPresent(String.self, forKey: .creatorName) ?? ""
        self.isCreatedByMe = try c.decodeIfPresent(Bool.self, forKey: .isCreatedByMe) ?? true
        self.isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        self.isLiked = try c.decodeIfPresent(Bool.self, forKey: .isLiked) ?? false
        self.listId = try c.decodeIfPresent(Int64.self, forKey: .listId) ?? 0
        self.globalCollectionId = try c.decodeIfPresent(String.self, forKey: .globalCollectionId) ?? ""
        self.totalVersion = try c.decodeIfPresent(Int64.self, forKey: .totalVersion) ?? 0
        self.listCreateUserid = try c.decodeIfPresent(String.self, forKey: .listCreateUserid) ?? ""
        self.listCreateListid = try c.decodeIfPresent(String.self, forKey: .listCreateListid) ?? ""
        self.listCreateGid = try c.decodeIfPresent(String.self, forKey: .listCreateGid) ?? ""
        self.specialId = try c.decodeIfPresent(String.self, forKey: .specialId) ?? ""
        self.isLocalOnly = try c.decodeIfPresent(Bool.self, forKey: .isLocalOnly) ?? false
        self.hasCustomCover = try c.decodeIfPresent(Bool.self, forKey: .hasCustomCover) ?? false
        self.listVersion = try c.decodeIfPresent(Int64.self, forKey: .listVersion) ?? 0
        self.updateTimeSec = try c.decodeIfPresent(Int64.self, forKey: .updateTimeSec) ?? 0
    }

    public var songCount: Int { trackCount }

    /// Whether this playlist is strictly device-local and never synced to cloud.
    public var isPureLocalPlaylist: Bool {
        isLocalOnly || id.hasPrefix("local_pl_")
    }

    /// Whether this playlist is Kugou's legacy system default collection (`is_def = 1`).
    public var isDefaultCollect: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines) == "默认收藏"
    }

    /// Whether an explicit custom cover has been applied to this playlist.
    public var isCustomCoverApplied: Bool {
        hasCustomCover || Self.isCustomPlaylistCoverUrl(coverUrl)
    }

    /// Resolves the numeric cloud `listid` scoped strictly to the current user's owned or liked playlists.
    public func resolveEffectiveListId() -> Int64 {
        if isPureLocalPlaylist { return 0 }
        if listId > 0 { return listId }
        if !isCreatedByMe && !isLiked { return 0 }
        if let parsed = Int64(listCreateListid.trimmingCharacters(in: .whitespacesAndNewlines)), parsed > 0 {
            return parsed
        }
        for raw in [globalCollectionId, listCreateGid, id, specialId] {
            if let parsed = Self.parseCollectionGid(raw),
               let ownerId = Int64(parsed.ownerListId), ownerId > 0 {
                return ownerId
            }
        }
        if let parsed = Int64(id.trimmingCharacters(in: .whitespacesAndNewlines)), parsed > 0 {
            return parsed
        }
        return 0
    }

    public func parsedCollectionGids() -> [ParsedCollectionGid] {
        var result: [ParsedCollectionGid] = []
        var seen = Set<String>()
        for raw in [globalCollectionId, listCreateGid, id] {
            guard let parsed = Self.parseCollectionGid(raw) else { continue }
            if seen.insert(parsed.canonicalCore).inserted {
                result.append(parsed)
            }
        }
        return result
    }

    private func ownerCompositeKeys() -> Set<String> {
        var result = Set<String>()
        for parsed in parsedCollectionGids() {
            result.insert(parsed.ownerCompositeKey)
        }
        let uid = listCreateUserid.trimmingCharacters(in: .whitespacesAndNewlines)
        let lid = listCreateListid.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.isPositiveNumericId(uid) && Self.isPositiveNumericId(lid) {
            result.insert("src:\(uid):\(lid)")
        }
        return result
    }

    private func globalSpecialIds() -> Set<String> {
        var result = Set<String>()
        let sid = specialId.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.isPositiveNumericId(sid) {
            result.insert(sid)
        }
        for parsed in parsedCollectionGids() where parsed.isLegacySpecialCollection {
            result.insert(parsed.ownerListId)
        }
        return result
    }

    /// Returns collision-free global cache keys strictly isolated by namespace.
    public func globalCacheKeys() -> Set<String> {
        if isPureLocalPlaylist {
            let cleanLocalId = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return cleanLocalId.isEmpty ? [] : [cleanLocalId]
        }
        var result = Set<String>()
        for raw in [globalCollectionId, listCreateGid, id] {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard let parsed = Self.parseCollectionGid(clean) else { continue }
            result.insert(clean)
            result.insert(parsed.canonicalCore)
            result.insert(parsed.ownerCompositeKey)
            if parsed.isLegacySpecialCollection {
                result.insert("sid:\(parsed.ownerListId)")
            }
        }
        let uid = listCreateUserid.trimmingCharacters(in: .whitespacesAndNewlines)
        let lid = listCreateListid.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.isPositiveNumericId(uid) && Self.isPositiveNumericId(lid) {
            result.insert("src:\(uid):\(lid)")
        }
        let sid = specialId.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.isPositiveNumericId(sid) {
            result.insert("sid:\(sid)")
        }
        if result.isEmpty && !isCreatedByMe && !isLiked {
            let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
            if Self.isPositiveNumericId(cleanId) {
                result.insert("sid:\(cleanId)")
            }
        }
        return result
    }

    /// Returns candidate identity keys for cover override and local track attachment lookups.
    public func candidateIdentityKeys() -> Set<String> {
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if isPureLocalPlaylist {
            return cleanId.isEmpty ? [] : [cleanId]
        }
        var result = globalCacheKeys()
        if parsedCollectionGids().isEmpty && !cleanId.isEmpty && cleanId != "0" {
            result.insert(cleanId)
        }
        if (isCreatedByMe || isLiked) && listId > 0 {
            result.insert("my_lid:\(listId)")
        }
        return result
    }

    public func matchesIdentifier(_ rawId: String?) -> Bool {
        let clean = rawId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if clean.isEmpty || clean == "0" { return false }
        let cleanLower = clean.lowercased()

        if cleanLower == "like" {
            return isLiked || id.lowercased() == "like"
        }
        if cleanLower == "history" {
            return id.lowercased() == "history"
        }
        if isPureLocalPlaylist || cleanLower.hasPrefix("local_pl_") {
            return isPureLocalPlaylist && id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == cleanLower
        }

        if let targetGid = Self.parseCollectionGid(clean) {
            let myGids = parsedCollectionGids()
            if !myGids.isEmpty {
                return myGids.contains { $0.canonicalCore == targetGid.canonicalCore }
            }
            let myOwners = ownerCompositeKeys()
            if !myOwners.isEmpty {
                return myOwners.contains(targetGid.ownerCompositeKey)
            }
            if targetGid.isLegacySpecialCollection {
                if globalSpecialIds().contains(targetGid.ownerListId) { return true }
                if !isCreatedByMe && !isLiked && id.trimmingCharacters(in: .whitespacesAndNewlines) == targetGid.ownerListId {
                    return true
                }
            }
            return false
        }

        if Self.isPositiveNumericId(clean) {
            if id.trimmingCharacters(in: .whitespacesAndNewlines) == clean { return true }
            if globalSpecialIds().contains(clean) { return true }
            if isCreatedByMe && listId > 0 && String(listId) == clean { return true }
            return false
        }

        return id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == cleanLower
            || globalCollectionId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == cleanLower
            || listCreateGid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == cleanLower
    }

    public func isSamePlaylist(as other: Playlist?) -> Bool {
        guard let other else { return false }
        if isPureLocalPlaylist || other.isPureLocalPlaylist {
            return isPureLocalPlaylist && other.isPureLocalPlaylist
                && id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                == other.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }

        let myGids = parsedCollectionGids()
        let otherGids = other.parsedCollectionGids()
        if !myGids.isEmpty && !otherGids.isEmpty {
            let otherCores = Set(otherGids.map(\.canonicalCore))
            return myGids.contains { otherCores.contains($0.canonicalCore) }
        }

        let myOwners = ownerCompositeKeys()
        let otherOwners = other.ownerCompositeKeys()
        if !myOwners.isEmpty && !otherOwners.isEmpty {
            return !myOwners.isDisjoint(with: otherOwners)
        }

        let mySids = effectiveSpecialIdsForExternalComparison()
        let otherSids = other.effectiveSpecialIdsForExternalComparison()
        if !mySids.isEmpty && !otherSids.isEmpty {
            return !mySids.isDisjoint(with: otherSids)
        }

        if listId > 0 && other.listId > 0 && listId == other.listId && isCreatedByMe == other.isCreatedByMe {
            return true
        }

        let myId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let otherId = other.id.trimmingCharacters(in: .whitespacesAndNewlines)
        if !myId.isEmpty && myId != "0" && myId.lowercased() == otherId.lowercased() {
            return true
        }

        let t1 = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let t2 = other.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let genericTitles: Set<String> = ["", "精选歌单", "未命名歌单", "我喜欢", "我喜欢的音乐"]
        if !genericTitles.contains(t1) && !isCreatedByMe && !other.isCreatedByMe && t1.lowercased() == t2.lowercased() {
            let c1 = creatorName.trimmingCharacters(in: .whitespacesAndNewlines)
            let c2 = other.creatorName.trimmingCharacters(in: .whitespacesAndNewlines)
            if c1.isEmpty || c2.isEmpty || c1.lowercased() == c2.lowercased() {
                return true
            }
        }
        return false
    }

    private func effectiveSpecialIdsForExternalComparison() -> Set<String> {
        var result = globalSpecialIds()
        if !isCreatedByMe && !isLiked && parsedCollectionGids().isEmpty {
            let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
            if Self.isPositiveNumericId(cleanId) {
                result.insert(cleanId)
            }
        }
        return result
    }

    public func sanitized() -> Playlist {
        var copy = self
        copy.trackCount = max(0, trackCount)
        copy.listVersion = max(0, listVersion)
        copy.updateTimeSec = max(0, updateTimeSec)
        copy.isLocalOnly = isLocalOnly || id.hasPrefix("local_pl_")
        copy.hasCustomCover = hasCustomCover || Self.isCustomPlaylistCoverUrl(coverUrl)
        return copy
    }

    public func sanitizeFromJson() -> Playlist {
        sanitized()
    }

    public static func isPositiveNumericId(_ raw: String?) -> Bool {
        let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !clean.isEmpty && clean != "0" && clean.allSatisfy(\.isASCII) && clean.allSatisfy(\.isNumber)
    }

    /// Parses Kugou global collection ID `collection_{type}_{ownerUid}_{ownerListId}[_{flag}]`.
    public static func parseCollectionGid(_ raw: String?) -> ParsedCollectionGid? {
        let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard clean.hasPrefix("collection_") else { return nil }
        let parts = clean.split(separator: "_", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4 else { return nil }
        let type = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let uid = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        let lid = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !type.isEmpty, type.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        guard isPositiveNumericId(uid), isPositiveNumericId(lid) else { return nil }
        return ParsedCollectionGid(
            collectionType: type,
            ownerUid: uid,
            ownerListId: lid,
            canonicalCore: "collection_\(type)_\(uid)_\(lid)"
        )
    }

    public static func extractLegacySpecialIdFromGid(_ raw: String?) -> String? {
        guard let parsed = parseCollectionGid(raw), parsed.isLegacySpecialCollection else {
            return nil
        }
        return parsed.ownerListId
    }

    public static func isCustomPlaylistCoverUrl(_ rawUrl: String?) -> Bool {
        let clean = rawUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !clean.isEmpty else { return false }
        let lower = clean.lowercased()
        if lower.contains("/custom_playlist_covers/") { return true }
        if lower.hasPrefix("custom/") || lower.contains("/custom/") { return true }
        if lower.hasPrefix("userpic/") || lower.contains("/userpic/") { return true }
        if lower.hasPrefix("ugc/") || lower.contains("/ugc/") { return true }
        return false
    }
}

// MARK: - Playlist Version Fingerprint Sync Stamp (Android v1.6.3 Parity)

/// Lightweight persisted sync fingerprint used to skip redundant full playlist fetches when
/// cloud `listVersion`, `updateTimeSec`, and track count are unchanged.
public struct PlaylistSyncStamp: Codable, Hashable, Sendable {
    public var listVersion: Int64
    public var updateTimeSec: Int64
    public var reportedTrackCount: Int
    public var syncedTrackCount: Int
    public var hasHiddenSlots: Bool
    public var syncedAtMs: Int64

    public init(
        listVersion: Int64 = 0,
        updateTimeSec: Int64 = 0,
        reportedTrackCount: Int = 0,
        syncedTrackCount: Int = 0,
        hasHiddenSlots: Bool = false,
        syncedAtMs: Int64 = 0
    ) {
        self.listVersion = max(0, listVersion)
        self.updateTimeSec = max(0, updateTimeSec)
        self.reportedTrackCount = max(0, reportedTrackCount)
        self.syncedTrackCount = max(0, syncedTrackCount)
        self.hasHiddenSlots = hasHiddenSlots
        self.syncedAtMs = max(0, syncedAtMs)
    }

    /// Evaluates whether cached tracks for `playlist` are already up to date with cloud metadata.
    public func matchesCloudPlaylist(_ playlist: Playlist, cachedTrackCount: Int) -> Bool {
        guard cachedTrackCount > 0 else { return false }
        let hasVersionSignal = listVersion > 0 && playlist.listVersion > 0
        let hasUpdateSignal = updateTimeSec > 0 && playlist.updateTimeSec > 0
        guard hasVersionSignal || hasUpdateSignal else { return false }
        if hasVersionSignal && listVersion != playlist.listVersion {
            return false
        }
        if hasUpdateSignal && updateTimeSec != playlist.updateTimeSec {
            return false
        }
        if playlist.trackCount > 0 && reportedTrackCount > 0 && playlist.trackCount != reportedTrackCount {
            return false
        }
        if hasHiddenSlots {
            return cachedTrackCount == syncedTrackCount
        }
        return playlist.trackCount <= 0 || cachedTrackCount == playlist.trackCount || cachedTrackCount == syncedTrackCount
    }
}

// MARK: - Playlist Sorting

public enum PlaylistSortMode: String, Codable, Hashable, CaseIterable, Sendable {
    case defaultOrder = "DEFAULT"
    case addedNewest = "ADDED_NEWEST"
    case addedOldest = "ADDED_OLDEST"
    case titleAZ = "TITLE_AZ"
    case artistAZ = "ARTIST_AZ"
    case durationDesc = "DURATION_DESC"

    public var label: String {
        switch self {
        case .defaultOrder: return "默认排序"
        case .addedNewest: return "从新到旧"
        case .addedOldest: return "从旧到新"
        case .titleAZ: return "歌名 A-Z"
        case .artistAZ: return "歌手名"
        case .durationDesc: return "时长最长"
        }
    }
}

// MARK: - Local-Only Playlists Store Models

public struct LocalOnlyPlaylistRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var description: String
    public var coverUrl: String
    public var createdAtMs: Int64
    public var updatedAtMs: Int64
    public var songs: [Song]

    public init(
        id: String = "",
        title: String = "",
        description: String = "",
        coverUrl: String = "",
        createdAtMs: Int64 = 0,
        updatedAtMs: Int64 = 0,
        songs: [Song] = []
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.coverUrl = coverUrl
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
        self.songs = songs
    }

    public func toPlaylist() -> Playlist {
        let cleanSongs = songs.map { $0.sanitized() }
        let resolvedCover = coverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (cleanSongs.first { !$0.coverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }?.coverUrl ?? "")
            : coverUrl
        return Playlist(
            id: id,
            title: title,
            coverUrl: resolvedCover,
            trackCount: cleanSongs.count,
            description: description,
            creatorName: "本机歌单",
            isCreatedByMe: true,
            isFavorite: false,
            isLiked: false,
            listId: 0,
            isLocalOnly: true
        )
    }

    public func sanitized() -> LocalOnlyPlaylistRecord {
        LocalOnlyPlaylistRecord(
            id: id,
            title: title,
            description: description,
            coverUrl: coverUrl,
            createdAtMs: max(0, createdAtMs),
            updatedAtMs: max(0, updatedAtMs),
            songs: songs.map { $0.sanitized() }
        )
    }
}

public struct PersistedLocalPlaylistStore: Codable, Hashable, Sendable {
    public var version: Int
    public var localPlaylists: [LocalOnlyPlaylistRecord]
    public var cloudPlaylistLocalTracks: [String: [Song]]
    public var cloudPlaylistMergedOrders: [String: [String]]

    public init(
        version: Int = 1,
        localPlaylists: [LocalOnlyPlaylistRecord] = [],
        cloudPlaylistLocalTracks: [String: [Song]] = [:],
        cloudPlaylistMergedOrders: [String: [String]] = [:]
    ) {
        self.version = version
        self.localPlaylists = localPlaylists
        self.cloudPlaylistLocalTracks = cloudPlaylistLocalTracks
        self.cloudPlaylistMergedOrders = cloudPlaylistMergedOrders
    }

    public func sanitized() -> PersistedLocalPlaylistStore {
        var cleanTracks: [String: [Song]] = [:]
        for (key, tracks) in cloudPlaylistLocalTracks {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty, !tracks.isEmpty else { continue }
            cleanTracks[trimmedKey] = tracks.map { $0.sanitized() }
        }
        var cleanOrders: [String: [String]] = [:]
        for (key, order) in cloudPlaylistMergedOrders {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            let filtered = order.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard !trimmedKey.isEmpty, !filtered.isEmpty else { continue }
            cleanOrders[trimmedKey] = filtered
        }
        return PersistedLocalPlaylistStore(
            version: max(1, version),
            localPlaylists: localPlaylists.map { $0.sanitized() },
            cloudPlaylistLocalTracks: cleanTracks,
            cloudPlaylistMergedOrders: cleanOrders
        )
    }
}

// MARK: - Artist, Album, Rank, Grade & Cover Override

public struct ArtistDetail: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var avatarUrl: String
    public var coverUrl: String
    public var songCount: Int
    public var albumCount: Int
    public var mvCount: Int
    public var fansCount: Int64
    public var intro: String
    public var isFollowed: Bool
    public var targetUserId: String

    public init(
        id: String,
        name: String,
        avatarUrl: String = "",
        coverUrl: String = "",
        songCount: Int = 0,
        albumCount: Int = 0,
        mvCount: Int = 0,
        fansCount: Int64 = 0,
        intro: String = "",
        isFollowed: Bool = false,
        targetUserId: String = ""
    ) {
        self.id = id
        self.name = name
        self.avatarUrl = avatarUrl
        self.coverUrl = coverUrl
        self.songCount = songCount
        self.albumCount = albumCount
        self.mvCount = mvCount
        self.fansCount = fansCount
        self.intro = intro
        self.isFollowed = isFollowed
        self.targetUserId = targetUserId
    }
}

public struct AlbumDetail: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var artist: String
    public var artistId: String
    public var coverUrl: String
    public var songCount: Int
    public var publishDate: String
    public var intro: String
    public var company: String
    public var language: String
    public var songs: [Song]

    public init(
        id: String,
        name: String,
        artist: String = "",
        artistId: String = "",
        coverUrl: String = "",
        songCount: Int = 0,
        publishDate: String = "",
        intro: String = "",
        company: String = "",
        language: String = "",
        songs: [Song] = []
    ) {
        self.id = id
        self.name = name
        self.artist = artist
        self.artistId = artistId
        self.coverUrl = coverUrl
        self.songCount = songCount
        self.publishDate = publishDate
        self.intro = intro
        self.company = company
        self.language = language
        self.songs = songs
    }
}

public struct ListenRankItem: Codable, Hashable, Identifiable, Sendable {
    public var rank: Int
    public var song: Song
    public var playCount: Int
    public var playedMs: Int64
    public var lastPlayedAtMs: Int64

    public var id: String { "\(rank)_\(song.id)" }

    public init(
        rank: Int,
        song: Song,
        playCount: Int = 0,
        playedMs: Int64 = 0,
        lastPlayedAtMs: Int64 = 0
    ) {
        self.rank = rank
        self.song = song
        self.playCount = playCount
        self.playedMs = playedMs
        self.lastPlayedAtMs = lastPlayedAtMs
    }
}

public struct ArtistListenRankItem: Codable, Hashable, Identifiable, Sendable {
    public var rank: Int
    public var artistName: String
    public var artistId: String
    public var avatarUrl: String
    public var totalPlayCount: Int
    public var trackCount: Int
    public var topSongTitle: String
    public var songs: [Song]
    public var totalPlayedMs: Int64

    public var id: String { artistId.isEmpty ? "\(rank)_\(artistName)" : artistId }

    public init(
        rank: Int,
        artistName: String,
        artistId: String = "",
        avatarUrl: String = "",
        totalPlayCount: Int = 0,
        trackCount: Int = 0,
        topSongTitle: String = "",
        songs: [Song] = [],
        totalPlayedMs: Int64 = 0
    ) {
        self.rank = rank
        self.artistName = artistName
        self.artistId = artistId
        self.avatarUrl = avatarUrl
        self.totalPlayCount = totalPlayCount
        self.trackCount = trackCount
        self.topSongTitle = topSongTitle
        self.songs = songs
        self.totalPlayedMs = totalPlayedMs
    }
}

public struct UserListeningPreference: Codable, Hashable, Sendable {
    public var mode: Int
    public var gender: String
    public var age: String
    public var langRaw: String
    public var styleRaw: String
    public var songLangRaw: String
    public var inactiveSingerList: String
    public var rawJson: String

    public init(
        mode: Int = 0,
        gender: String = "",
        age: String = "",
        langRaw: String = "",
        styleRaw: String = "",
        songLangRaw: String = "",
        inactiveSingerList: String = "",
        rawJson: String = ""
    ) {
        self.mode = mode
        self.gender = gender
        self.age = age
        self.langRaw = langRaw
        self.styleRaw = styleRaw
        self.songLangRaw = songLangRaw
        self.inactiveSingerList = inactiveSingerList
        self.rawJson = rawJson
    }

    public var modeLabel: String {
        switch mode {
        case 1: return "偏好熟悉"
        case 2: return "更多尝鲜"
        default: return "默认平衡"
        }
    }
}

public struct FollowedArtist: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var avatarUrl: String
    public var songCount: Int
    public var fansCount: Int64
    public var targetUserId: String

    public init(
        id: String,
        name: String,
        avatarUrl: String,
        songCount: Int = 0,
        fansCount: Int64 = 0,
        targetUserId: String = ""
    ) {
        self.id = id
        self.name = name
        self.avatarUrl = avatarUrl
        self.songCount = songCount
        self.fansCount = fansCount
        self.targetUserId = targetUserId
    }
}

public struct ListeningGradeInfo: Codable, Hashable, Sendable {
    public var level: Int
    public var score: Int64
    public var totalListenMinutes: Int64
    public var todayListenMinutes: Int64
    public var nextLevelScore: Int64
    public var currentBaseScore: Int64
    public var progressPercent: Float
    public var totalListenSeconds: Int64
    public var nextLevelRemainMinutes: Int64
    public var rawServerDsec: Int64

    public static let levelMinThresholds: [Int64] = [
        0,          // Lv.0: 0h
        60,         // Lv.1: 1h
        300,        // Lv.2: 5h
        900,        // Lv.3: 15h
        1_800,      // Lv.4: 30h
        3_600,      // Lv.5: 60h
        7_200,      // Lv.6: 120h
        15_000,     // Lv.7: 250h
        30_000,     // Lv.8: 500h
        60_000,     // Lv.9: 1000h
        108_000,    // Lv.10: 1800h
        150_000,    // Lv.11: 2500h
        222_000,    // Lv.12: 3700h
        330_000,    // Lv.13: 5500h
        450_000,    // Lv.14: 7500h
        600_000,    // Lv.15: 10000h
        780_000,    // Lv.16: 13000h
        990_000,    // Lv.17: 16500h
        1_230_000,  // Lv.18: 20500h
        1_500_000,  // Lv.19: 25000h
        1_800_000   // Lv.20: 30000h
    ]

    public init(
        level: Int = 1,
        score: Int64 = 0,
        totalListenMinutes: Int64 = 0,
        todayListenMinutes: Int64 = 0,
        nextLevelScore: Int64 = 100,
        currentBaseScore: Int64 = 0,
        progressPercent: Float = 0,
        totalListenSeconds: Int64 = 0,
        nextLevelRemainMinutes: Int64 = 0,
        rawServerDsec: Int64 = 0
    ) {
        self.level = level
        self.score = score
        self.totalListenMinutes = totalListenMinutes
        self.todayListenMinutes = todayListenMinutes
        self.nextLevelScore = nextLevelScore
        self.currentBaseScore = currentBaseScore
        self.progressPercent = progressPercent
        self.totalListenSeconds = totalListenSeconds
        self.nextLevelRemainMinutes = nextLevelRemainMinutes
        self.rawServerDsec = rawServerDsec
    }

    public var effectiveListenMinutes: Int64 {
        totalListenSeconds > 0 ? totalListenSeconds / 60 : totalListenMinutes
    }

    public var listenDurationSeconds: Int64 {
        totalListenSeconds > 0 ? totalListenSeconds : totalListenMinutes * 60
    }

    public var displayListenTimeText: String {
        let totalMins = max(0, effectiveListenMinutes)
        if totalMins < 60 {
            return "\(totalMins) 分钟"
        }
        let hours = totalMins / 60
        let mins = totalMins % 60
        return "\(hours) 小时 \(mins) 分"
    }

    public var effectiveProgressFraction: Float {
        let raw: Float
        if progressPercent > 1 {
            raw = progressPercent / 100
        } else if progressPercent > 0 {
            raw = progressPercent
        } else {
            let computed = Self.computeLevelProgressAndRemain(
                level: level,
                totalMinutes: effectiveListenMinutes,
                totalSeconds: totalListenSeconds,
                score: score,
                nextScore: nextLevelScore,
                currentBaseScore: currentBaseScore
            )
            raw = computed.progressPercent / 100
        }
        return min(max(raw, 0.06), 0.99)
    }

    public func withUpdatedSeconds(_ newTotalSeconds: Int64) -> ListeningGradeInfo {
        let safeSec = max(0, newTotalSeconds)
        let newMins = safeSec / 60
        let deltaMins = max(0, newMins - totalListenMinutes)
        let updatedScore = score > 0 ? score + deltaMins : 0
        let computed = Self.computeLevelProgressAndRemain(
            level: level,
            totalMinutes: newMins,
            totalSeconds: safeSec,
            score: updatedScore,
            nextScore: nextLevelScore,
            currentBaseScore: currentBaseScore
        )
        return ListeningGradeInfo(
            level: level,
            score: updatedScore,
            totalListenMinutes: newMins,
            todayListenMinutes: todayListenMinutes,
            nextLevelScore: nextLevelScore,
            currentBaseScore: currentBaseScore,
            progressPercent: computed.progressPercent,
            totalListenSeconds: safeSec,
            nextLevelRemainMinutes: computed.remainMinutes,
            rawServerDsec: rawServerDsec
        )
    }

    public static func computeLevelProgressAndRemain(
        level: Int,
        totalMinutes: Int64,
        totalSeconds: Int64? = nil,
        score: Int64 = 0,
        nextScore: Int64 = 0,
        currentBaseScore: Int64 = 0,
        remainSecondsFromServer: Int64 = 0
    ) -> (progressPercent: Float, remainMinutes: Int64) {
        let resolvedSeconds = totalSeconds ?? (totalMinutes * 60)
        let safeMins = max(0, resolvedSeconds > 0 ? resolvedSeconds / 60 : totalMinutes)
        let maxLevelIdx = levelMinThresholds.count - 2

        if remainSecondsFromServer > 0 && resolvedSeconds > 0 {
            let remainMins = max(1, remainSecondsFromServer / 60)
            let lvIdx = min(max(level, 0), maxLevelIdx)
            let baseMin: Int64 = (currentBaseScore >= 1 && currentBaseScore <= safeMins)
                ? currentBaseScore
                : min(levelMinThresholds[lvIdx], safeMins)
            let targetMin = safeMins + remainMins
            let span = max(1, targetMin - baseMin)
            let pct = Float((Double(safeMins - baseMin) / Double(span)) * 100.0)
            return (min(max(pct, 5), 99), remainMins)
        }

        if nextScore > 100 && (score > 0 || safeMins > 0) {
            let effectiveCurrent: Int64
            if score > 0 && safeMins > score && safeMins < nextScore && (safeMins - score) <= 10_000 {
                effectiveCurrent = safeMins
            } else if score > 0 {
                effectiveCurrent = score
            } else {
                effectiveCurrent = safeMins
            }
            if nextScore > effectiveCurrent {
                let lvIdx = min(max(level, 0), maxLevelIdx)
                let base: Int64
                if currentBaseScore >= 1 && currentBaseScore <= effectiveCurrent {
                    base = currentBaseScore
                } else if levelMinThresholds[lvIdx] < effectiveCurrent {
                    base = levelMinThresholds[lvIdx]
                } else {
                    base = 0
                }
                let span = max(1, nextScore - base)
                let pct = Float((Double(effectiveCurrent - base) / Double(span)) * 100.0)
                let remainMins = max(0, nextScore - effectiveCurrent)
                return (min(max(pct, 5), 99), remainMins)
            }
        }

        let lvIdx = min(max(level, 0), maxLevelIdx)
        var lowerMin = levelMinThresholds[lvIdx]
        var upperMin = levelMinThresholds[min(lvIdx + 1, levelMinThresholds.count - 1)]

        if safeMins < lowerMin || safeMins >= upperMin {
            var matchedIdx = 0
            for i in 0 ..< (levelMinThresholds.count - 1) {
                if safeMins >= levelMinThresholds[i] {
                    matchedIdx = i
                } else {
                    break
                }
            }
            lowerMin = levelMinThresholds[matchedIdx]
            if matchedIdx + 1 < levelMinThresholds.count && safeMins < levelMinThresholds[matchedIdx + 1] {
                upperMin = levelMinThresholds[matchedIdx + 1]
            } else {
                upperMin = lowerMin + 72_000
            }
        }

        let spanSec = max(60, (upperMin - lowerMin) * 60)
        let curSec = max(lowerMin * 60, resolvedSeconds > 0 ? resolvedSeconds : safeMins * 60)
        let gainedSec = max(0, curSec - lowerMin * 60)
        let pct = Float((Double(gainedSec) / Double(spanSec)) * 100.0)
        let remainMins = max(0, upperMin * 60 - curSec) / 60
        return (min(max(pct, 5), 99), remainMins)
    }
}

public typealias UserGradeInfo = ListeningGradeInfo

/// Managed local cover override descriptor for playlists and Liked collection.
public struct PlaylistCoverOverride: Codable, Hashable, Identifiable, Sendable {
    public var playlistKey: String
    public var userId: String
    public var localFilePath: String
    public var updatedAtMs: Int64

    public var id: String { "\(userId)|\(playlistKey)" }

    public init(
        playlistKey: String,
        userId: String = "",
        localFilePath: String,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.playlistKey = playlistKey
        self.userId = userId
        self.localFilePath = localFilePath
        self.updatedAtMs = updatedAtMs
    }
}
