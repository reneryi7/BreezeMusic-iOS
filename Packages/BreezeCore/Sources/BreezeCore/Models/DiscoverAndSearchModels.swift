import Foundation

// MARK: - Daily Recommend & Personal FM

public struct DailyHistoryEntry: Codable, Hashable, Identifiable, Sendable {
    public var historyName: String
    public var dateLabel: String
    public var displayTitle: String
    public var compactDate: String

    public var id: String { historyName.isEmpty ? compactDate : historyName }

    public init(
        historyName: String,
        dateLabel: String,
        displayTitle: String? = nil,
        compactDate: String? = nil
    ) {
        self.historyName = historyName
        self.dateLabel = dateLabel
        self.displayTitle = displayTitle ?? dateLabel
        self.compactDate = compactDate ?? dateLabel.replacingOccurrences(of: "-", with: "")
    }
}

public struct DailyRecommendSnapshot: Codable, Hashable, Identifiable, Sendable {
    public var dateKey: String
    public var historyName: String
    public var displayTitle: String
    public var songs: [Song]
    public var updatedAtMs: Int64

    public var id: String { dateKey }

    public init(
        dateKey: String,
        historyName: String = "",
        displayTitle: String = "",
        songs: [Song] = [],
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.dateKey = dateKey
        self.historyName = historyName
        self.displayTitle = displayTitle.isEmpty ? dateKey : displayTitle
        self.songs = songs
        self.updatedAtMs = updatedAtMs
    }
}

public enum PersonalFmMode: Int, Codable, Hashable, CaseIterable, Sendable {
    case balanced = 0
    case familiar = 1
    case discovery = 2

    public var poolId: Int { rawValue }

    public var label: String {
        switch self {
        case .balanced: return "平衡"
        case .familiar: return "熟悉"
        case .discovery: return "尝鲜"
        }
    }

    public var description: String {
        switch self {
        case .balanced: return "更多新歌推荐，少量收藏点缀"
        case .familiar: return "贴近常听歌手与风格，穿插少量收藏"
        case .discovery: return "探索不常听的语种与曲风"
        }
    }

    public var darkAccentHex: UInt32 {
        switch self {
        case .balanced: return 0xFF26DEBF
        case .familiar: return 0xFFF5B041
        case .discovery: return 0xFF9B7BFF
        }
    }

    public var lightAccentHex: UInt32 {
        switch self {
        case .balanced: return 0xFF10B981
        case .familiar: return 0xFFC97A00
        case .discovery: return 0xFF6848E8
        }
    }
}

public struct PersonalFmCard: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var song: Song
    public var mode: PersonalFmMode
    public var reasonBadge: String
    public var channelLabel: String

    public init(
        id: String? = nil,
        song: Song,
        mode: PersonalFmMode = .balanced,
        reasonBadge: String = "",
        channelLabel: String = ""
    ) {
        self.id = id ?? song.id
        self.song = song
        self.mode = mode
        self.reasonBadge = reasonBadge
        self.channelLabel = channelLabel
    }
}

public struct PersonalFmDislikeUndoToken: Codable, Hashable, Sendable {
    public var song: Song
    public var mode: PersonalFmMode
    public var createdAtMs: Int64

    public init(
        song: Song,
        mode: PersonalFmMode = .balanced,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.song = song
        self.mode = mode
        self.createdAtMs = createdAtMs
    }
}

// MARK: - Inspiration Playlists & Scene Curation

public enum DiscoverCurationTab: String, Codable, Hashable, CaseIterable, Sendable {
    case playlists = "PLAYLISTS"
    case scenes = "SCENES"

    public var label: String {
        switch self {
        case .playlists: return "精选"
        case .scenes: return "场景"
        }
    }

    public var subtitle: String {
        switch self {
        case .playlists: return "灵感好歌单"
        case .scenes: return "此刻氛围"
        }
    }

    public static func fromKey(_ raw: String?) -> DiscoverCurationTab {
        guard let raw else { return .playlists }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return DiscoverCurationTab(rawValue: clean) ?? .playlists
    }
}

public struct PlaylistTagItem: Codable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var category: String

    public init(id: Int, name: String, category: String = "") {
        self.id = id
        self.name = name
        self.category = category
    }
}

/// Minute-of-day display window (`0...1439`, supports overnight wrap when `startMinute > endMinute`).
public struct TimeWindowMinutes: Codable, Hashable, Sendable {
    public var startMinute: Int
    public var endMinute: Int

    public init(startMinute: Int, endMinute: Int) {
        self.startMinute = min(max(startMinute, 0), 1439)
        self.endMinute = min(max(endMinute, 0), 1439)
    }

    public func contains(minuteOfDay: Int) -> Bool {
        let m = min(max(minuteOfDay, 0), 1439)
        if startMinute <= endMinute {
            return m >= startMinute && m <= endMinute
        }
        return m >= startMinute || m <= endMinute
    }
}

public struct ThemePlaylistItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var coverUrl: String
    public var playCount: Int64
    public var tag: String
    public var showTimeWindows: [TimeWindowMinutes]

    public init(
        id: String,
        title: String,
        subtitle: String = "",
        coverUrl: String = "",
        playCount: Int64 = 0,
        tag: String = "",
        showTimeWindows: [TimeWindowMinutes] = []
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.coverUrl = coverUrl
        self.playCount = playCount
        self.tag = tag
        self.showTimeWindows = showTimeWindows
    }
}

public struct SceneCategoryItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var subtitle: String
    public var coverUrl: String
    public var viewCountText: String
    public var songCount: Int

    public init(
        id: String,
        name: String,
        subtitle: String = "",
        coverUrl: String = "",
        viewCountText: String = "",
        songCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.coverUrl = coverUrl
        self.viewCountText = viewCountText
        self.songCount = songCount
    }
}

public struct SceneSubTagItem: Codable, Hashable, Identifiable, Sendable {
    public var tagId: Int
    public var name: String
    public var chipLabel: String
    public var groupName: String
    public var aliasTagIds: [Int]
    public var subtitle: String

    public var id: Int { tagId }

    public init(
        tagId: Int,
        name: String,
        chipLabel: String? = nil,
        groupName: String = "",
        aliasTagIds: [Int]? = nil,
        subtitle: String = ""
    ) {
        self.tagId = tagId
        self.name = name
        self.chipLabel = chipLabel ?? name
        self.groupName = groupName
        self.aliasTagIds = aliasTagIds ?? (tagId > 0 ? [tagId] : [])
        self.subtitle = subtitle
    }
}

public struct SceneSubTagCatalog: Codable, Hashable, Sendable {
    public var subTags: [SceneSubTagItem]
    public var officialAllTagIds: [Int]

    public init(
        subTags: [SceneSubTagItem] = [],
        officialAllTagIds: [Int] = []
    ) {
        self.subTags = subTags
        self.officialAllTagIds = officialAllTagIds
    }
}

public struct CurationPlaylistPage: Codable, Hashable, Sendable {
    public var items: [PlaylistItem]
    public var page: Int
    public var hasMore: Bool
    public var totalCount: Int
    public var sessionToken: String
    public var sourceChannel: String
    public var failed: Bool

    public init(
        items: [PlaylistItem] = [],
        page: Int = 1,
        hasMore: Bool = false,
        totalCount: Int = 0,
        sessionToken: String = "",
        sourceChannel: String = "",
        failed: Bool = false
    ) {
        self.items = items
        self.page = page
        self.hasMore = hasMore
        self.totalCount = totalCount
        self.sessionToken = sessionToken
        self.sourceChannel = sourceChannel
        self.failed = failed
    }
}

public struct ScenePlaylistEntry: Codable, Hashable, Identifiable, Sendable {
    public var playlist: PlaylistItem
    public var createTimeSec: Int64
    public var orderIndex: Int

    public var id: String { playlist.id }

    public init(
        playlist: PlaylistItem,
        createTimeSec: Int64 = 0,
        orderIndex: Int = 0
    ) {
        self.playlist = playlist
        self.createTimeSec = createTimeSec
        self.orderIndex = orderIndex
    }
}

public struct ScenePlaylistPage: Codable, Hashable, Sendable {
    public var entries: [ScenePlaylistEntry]
    public var remainingGroupPages: [Int: Int]
    public var nextGroupCursor: Int
    public var hasMore: Bool
    public var failed: Bool

    public init(
        entries: [ScenePlaylistEntry] = [],
        remainingGroupPages: [Int: Int] = [:],
        nextGroupCursor: Int = 0,
        hasMore: Bool = false,
        failed: Bool = false
    ) {
        self.entries = entries
        self.remainingGroupPages = remainingGroupPages
        self.nextGroupCursor = nextGroupCursor
        self.hasMore = hasMore
        self.failed = failed
    }
}

public struct SongRankingSummary: Codable, Hashable, Sendable {
    public var hasRanking: Bool
    public var headline: String
    public var badges: [String]
    public var rankCount: Int
    public var bestRank: Int
    public var topRankName: String

    public init(
        hasRanking: Bool,
        headline: String = "",
        badges: [String] = [],
        rankCount: Int = 0,
        bestRank: Int = 0,
        topRankName: String = ""
    ) {
        self.hasRanking = hasRanking
        self.headline = headline
        self.badges = badges
        self.rankCount = rankCount
        self.bestRank = bestRank
        self.topRankName = topRankName
    }
}

// MARK: - Official Charts, Radio & New Song Express

public struct RankItem: Codable, Hashable, Identifiable, Sendable {
    public var rankId: Int
    public var rankName: String
    public var coverUrl: String
    public var updateFrequency: String
    public var topSongsPreview: [String]
    public var rankType: Int
    public var category: String
    public var totalSongs: Int
    public var apiRankType: Int
    public var intro: String
    public var bannerUrl: String
    public var isVol: Bool
    public var latestVolId: Int
    public var publishDate: String
    public var isCityRank: Bool
    public var playTimes: Int64

    public var id: Int { rankId }

    public init(
        rankId: Int,
        rankName: String,
        coverUrl: String,
        updateFrequency: String = "每日更新",
        topSongsPreview: [String] = [],
        rankType: Int = 1,
        category: String = "官方热榜",
        totalSongs: Int = 100,
        apiRankType: Int = 1,
        intro: String = "",
        bannerUrl: String = "",
        isVol: Bool = false,
        latestVolId: Int = 0,
        publishDate: String = "",
        isCityRank: Bool = false,
        playTimes: Int64 = 0
    ) {
        self.rankId = rankId
        self.rankName = rankName
        self.coverUrl = coverUrl
        self.updateFrequency = updateFrequency
        self.topSongsPreview = topSongsPreview
        self.rankType = rankType
        self.category = category
        self.totalSongs = totalSongs
        self.apiRankType = apiRankType > 0 ? apiRankType : 1
        self.intro = intro
        self.bannerUrl = bannerUrl
        self.isVol = isVol
        self.latestVolId = max(0, latestVolId)
        self.publishDate = publishDate
        self.isCityRank = isCityRank
        self.playTimes = max(0, playTimes)
    }

    public func sanitized() -> RankItem {
        RankItem(
            rankId: rankId,
            rankName: rankName,
            coverUrl: coverUrl,
            updateFrequency: updateFrequency.isEmpty ? "每日更新" : updateFrequency,
            topSongsPreview: topSongsPreview,
            rankType: rankType,
            category: category.isEmpty ? "官方热榜" : category,
            totalSongs: max(0, totalSongs),
            apiRankType: apiRankType > 0 ? apiRankType : 1,
            intro: intro,
            bannerUrl: bannerUrl,
            isVol: isVol,
            latestVolId: max(0, latestVolId),
            publishDate: publishDate,
            isCityRank: isCityRank,
            playTimes: max(0, playTimes)
        )
    }
}

public struct RankVolumeItem: Codable, Hashable, Identifiable, Sendable {
    public var volId: Int
    public var volName: String
    public var year: String
    public var dateText: String

    public var id: Int { volId }

    public init(volId: Int, volName: String, year: String, dateText: String = "") {
        self.volId = volId
        self.volName = volName
        self.year = year
        self.dateText = dateText
    }
}

public struct RankVolumeYearGroup: Codable, Hashable, Identifiable, Sendable {
    public var year: String
    public var volumes: [RankVolumeItem]

    public var id: String { year }

    public init(year: String, volumes: [RankVolumeItem]) {
        self.year = year
        self.volumes = volumes
    }
}

public struct RankSongTrend: Codable, Hashable, Sendable {
    public var sort: Int
    public var lastSort: Int
    public var rankCount: Int
    public var isNew: Bool
    public var recommendReason: String

    public init(
        sort: Int = 0,
        lastSort: Int = 0,
        rankCount: Int = 0,
        isNew: Bool = false,
        recommendReason: String = ""
    ) {
        self.sort = sort
        self.lastSort = lastSort
        self.rankCount = rankCount
        self.isNew = isNew
        self.recommendReason = recommendReason
    }

    public var delta: Int {
        (lastSort > 0 && sort > 0) ? (lastSort - sort) : 0
    }
}

public struct FmChannel: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var coverUrl: String
    public var desc: String
    public var category: String
    public var fmType: Int
    public var listenerCountText: String

    public var description: String { desc }

    public init(
        id: String,
        name: String,
        coverUrl: String = "",
        desc: String = "",
        category: String = "推荐电台",
        fmType: Int = 2,
        listenerCountText: String = "2.6w 人正在听"
    ) {
        self.id = id
        self.name = name
        self.coverUrl = coverUrl
        self.desc = desc
        self.category = category
        self.fmType = fmType
        self.listenerCountText = listenerCountText
    }

    public func sanitized() -> FmChannel {
        FmChannel(
            id: id,
            name: name,
            coverUrl: coverUrl,
            desc: desc,
            category: category.isEmpty ? "推荐电台" : category,
            fmType: fmType,
            listenerCountText: listenerCountText.isEmpty ? "2.6w 人正在听" : listenerCountText
        )
    }
}

public struct RadioCategorySection: Codable, Hashable, Identifiable, Sendable {
    public var category: String
    public var channels: [FmChannel]

    public var id: String { category }

    public init(category: String, channels: [FmChannel]) {
        self.category = category
        self.channels = channels
    }
}

public enum NewSongLanguage: Int, Codable, Hashable, CaseIterable, Sendable {
    case chinese = 1
    case western = 2
    case jpkr = 3
    case cantonese = 4

    public var label: String {
        switch self {
        case .chinese: return "华语"
        case .western: return "欧美"
        case .jpkr: return "日韩"
        case .cantonese: return "粤语"
        }
    }

    public func localizedLabel(isEnglish: Bool) -> String {
        guard isEnglish else { return label }
        switch self {
        case .chinese: return "Chinese"
        case .western: return "Western"
        case .jpkr: return "JP/KR"
        case .cantonese: return "Canto"
        }
    }
}

public struct NewSongPeriodGroup: Codable, Hashable, Identifiable, Sendable {
    public var key: String
    public var label: String
    public var subtitle: String
    public var songs: [Song]

    public var id: String { key }

    public init(key: String, label: String, subtitle: String, songs: [Song]) {
        self.key = key
        self.label = label
        self.subtitle = subtitle
        self.songs = songs
    }
}

// MARK: - Search Models

public enum SearchTab: String, Codable, Hashable, CaseIterable, Sendable {
    case complex = "COMPLEX"
    case song = "SONG"
    case artist = "ARTIST"
    case album = "ALBUM"
    case playlist = "PLAYLIST"
    case lyric = "LYRIC"

    public var label: String {
        switch self {
        case .complex: return "综合"
        case .song: return "单曲"
        case .artist: return "歌手"
        case .album: return "专辑"
        case .playlist: return "歌单"
        case .lyric: return "歌词"
        }
    }
}

public enum SearchIntent: String, Codable, Hashable, CaseIterable, Sendable {
    case song = "SONG"
    case artist = "ARTIST"
    case album = "ALBUM"
    case playlist = "PLAYLIST"
}

public struct AlbumItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var artist: String
    public var coverUrl: String
    public var songCount: Int
    public var publishDate: String
    public var intro: String
    public var company: String

    public init(
        id: String,
        name: String,
        artist: String,
        coverUrl: String,
        songCount: Int = 0,
        publishDate: String = "",
        intro: String = "",
        company: String = ""
    ) {
        self.id = id
        self.name = name
        self.artist = artist
        self.coverUrl = coverUrl
        self.songCount = songCount
        self.publishDate = publishDate
        self.intro = intro
        self.company = company
    }
}

public struct PlaylistItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var coverUrl: String
    public var playCount: Int64
    public var trackCount: Int
    public var creatorName: String
    public var intro: String

    public init(
        id: String,
        name: String,
        coverUrl: String,
        playCount: Int64 = 0,
        trackCount: Int = 0,
        creatorName: String = "",
        intro: String = ""
    ) {
        self.id = id
        self.name = name
        self.coverUrl = coverUrl
        self.playCount = playCount
        self.trackCount = trackCount
        self.creatorName = creatorName
        self.intro = intro
    }
}

public struct ArtistItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var avatarUrl: String
    public var songCount: Int
    public var albumCount: Int
    public var intro: String

    public init(
        id: String,
        name: String,
        avatarUrl: String,
        songCount: Int = 0,
        albumCount: Int = 0,
        intro: String = ""
    ) {
        self.id = id
        self.name = name
        self.avatarUrl = avatarUrl
        self.songCount = songCount
        self.albumCount = albumCount
        self.intro = intro
    }
}

public struct SearchResult: Codable, Hashable, Sendable {
    public var songs: [Song]
    public var total: Int
    public var page: Int
    public var pageSize: Int

    public init(
        songs: [Song] = [],
        total: Int = 0,
        page: Int = 1,
        pageSize: Int = 50
    ) {
        self.songs = songs
        self.total = total
        self.page = page
        self.pageSize = pageSize
    }

    public var hasMore: Bool {
        !songs.isEmpty && page * pageSize < total
    }
}

public struct ComplexSearchResult: Codable, Hashable, Sendable {
    public var songs: [Song]
    public var albums: [AlbumItem]
    public var playlists: [PlaylistItem]
    public var artists: [ArtistItem]
    public var intent: SearchIntent
    public var primaryArtist: ArtistItem?

    public init(
        songs: [Song] = [],
        albums: [AlbumItem] = [],
        playlists: [PlaylistItem] = [],
        artists: [ArtistItem] = [],
        intent: SearchIntent = .song,
        primaryArtist: ArtistItem? = nil
    ) {
        self.songs = songs
        self.albums = albums
        self.playlists = playlists
        self.artists = artists
        self.intent = intent
        self.primaryArtist = primaryArtist
    }
}

public struct SearchSongVersionGroup: Codable, Hashable, Identifiable, Sendable {
    public var primary: Song
    public var versions: [Song]

    public var id: String { primary.id }

    public init(primary: Song, versions: [Song] = []) {
        self.primary = primary
        self.versions = versions
    }
}

public struct SearchHotKeyword: Codable, Hashable, Identifiable, Sendable {
    public var keyword: String
    public var badge: String
    public var reason: String

    public var id: String { keyword }

    public init(keyword: String, badge: String = "", reason: String = "") {
        self.keyword = keyword
        self.badge = badge
        self.reason = reason
    }
}

public struct SearchSuggestionItem: Codable, Hashable, Identifiable, Sendable {
    public var keyword: String
    public var subtitle: String
    public var category: String

    public var id: String { "\(category)|\(keyword)" }

    public init(keyword: String, subtitle: String = "", category: String = "") {
        self.keyword = keyword
        self.subtitle = subtitle
        self.category = category
    }
}
