import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import BreezeRecommendation
import Foundation
import Observation
import SwiftUI

// MARK: - Discover Curation & Sorting Contracts

/// 独立「灵感歌单」三大分栏（精选 / 场景 / 音效）。
public enum InspirationCurationTab: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case featured = "FEATURED"
    case scenes = "SCENES"
    case soundEffects = "SOUND_EFFECTS"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .featured: return "精选"
        case .scenes: return "场景"
        case .soundEffects: return "音效"
        }
    }

    public var subtitle: String {
        switch self {
        case .featured: return "灵感好歌单"
        case .scenes: return "此刻氛围"
        case .soundEffects: return "官方蝰蛇音效"
        }
    }

    public init(discoverTab: DiscoverCurationTab) {
        switch discoverTab {
        case .playlists: self = .featured
        case .scenes: self = .scenes
        }
    }

    public static func fromKey(_ raw: String?) -> InspirationCurationTab {
        guard let raw else { return .featured }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch normalized {
        case "SCENES", "SCENE":
            return .scenes
        case "SOUND_EFFECTS", "EFFECT", "EFFECTS", "VIPER":
            return .soundEffects
        default:
            return .featured
        }
    }
}

/// 灵感歌单「精选」分栏排序（严格对齐酷狗协议 `1` 最热 / `3` 推荐 / `5` 最新）。
public enum InspirationPlaylistSort: Int, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case hottest = 1
    case recommended = 3
    case newest = 5

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .hottest: return "最热"
        case .recommended: return "推荐"
        case .newest: return "最新"
        }
    }

    public static func normalized(_ raw: Int) -> InspirationPlaylistSort {
        let safe = KugouDiscoverCurationAndRadioRepository.normalizeCurationSort(raw)
        return InspirationPlaylistSort(rawValue: safe) ?? .hottest
    }
}

/// 灵感歌单「场景」分栏 0ms 本地重排模式（共享 `(sceneId, tagId)` 底池，零网络往返）。
public enum InspirationSceneSort: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case hot = "hot"
    case recommended = "rec"
    case newest = "new"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .hot: return "最热"
        case .recommended: return "推荐"
        case .newest: return "最新"
        }
    }

    /// 1:1 复刻 Android `sortScenePlaylistEntries` 的稳定本地 0ms 重排逻辑。
    public func sortEntries(_ entries: [ScenePlaylistEntry]) -> [PlaylistItem] {
        guard entries.count > 1 else { return entries.map(\.playlist) }
        let sorted: [ScenePlaylistEntry]
        switch self {
        case .hot:
            sorted = entries.sorted { lhs, rhs in
                if lhs.playlist.playCount != rhs.playlist.playCount {
                    return lhs.playlist.playCount > rhs.playlist.playCount
                }
                return lhs.orderIndex < rhs.orderIndex
            }
        case .newest:
            sorted = entries.sorted { lhs, rhs in
                if lhs.createTimeSec != rhs.createTimeSec {
                    return lhs.createTimeSec > rhs.createTimeSec
                }
                return lhs.orderIndex < rhs.orderIndex
            }
        case .recommended:
            sorted = entries.sorted { $0.orderIndex < $1.orderIndex }
        }
        return sorted.map(\.playlist)
    }
}

/// 灵感歌单「精选」分栏内部模式（官方分类歌单 / 官方主题策划）。
public enum InspirationFeaturedSubMode: String, Codable, Hashable, Sendable {
    case special
    case theme
}

// MARK: - Paged Snapshots & Undo Token

public struct DiscoverPagedPlaylistSnapshot: Hashable, Sendable {
    public var items: [PlaylistItem]
    public var loadedPage: Int
    public var hasMore: Bool
    public var totalCount: Int
    public var sessionToken: String
    public var sourceChannel: String
    public var cachedAtMs: Int64
    public var failed: Bool
    public var consecutiveNoNew: Int

    public init(
        items: [PlaylistItem] = [],
        loadedPage: Int = 0,
        hasMore: Bool = false,
        totalCount: Int = 0,
        sessionToken: String = "",
        sourceChannel: String = "",
        cachedAtMs: Int64 = 0,
        failed: Bool = false,
        consecutiveNoNew: Int = 0
    ) {
        self.items = items
        self.loadedPage = loadedPage
        self.hasMore = hasMore
        self.totalCount = totalCount
        self.sessionToken = sessionToken
        self.sourceChannel = sourceChannel
        self.cachedAtMs = cachedAtMs
        self.failed = failed
        self.consecutiveNoNew = consecutiveNoNew
    }

    public func isFresh(ttlMs: Int64, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
        cachedAtMs > 0 && (nowMs - cachedAtMs) < ttlMs
    }
}

public struct DiscoverPagedScenePoolSnapshot: Hashable, Sendable {
    public var entries: [ScenePlaylistEntry]
    public var remainingGroupPages: [Int: Int]
    public var nextGroupCursor: Int
    public var hasMore: Bool
    public var cachedAtMs: Int64
    public var failed: Bool
    public var consecutiveNoNew: Int

    public init(
        entries: [ScenePlaylistEntry] = [],
        remainingGroupPages: [Int: Int] = [:],
        nextGroupCursor: Int = 0,
        hasMore: Bool = false,
        cachedAtMs: Int64 = 0,
        failed: Bool = false,
        consecutiveNoNew: Int = 0
    ) {
        self.entries = entries
        self.remainingGroupPages = remainingGroupPages
        self.nextGroupCursor = nextGroupCursor
        self.hasMore = hasMore
        self.cachedAtMs = cachedAtMs
        self.failed = failed
        self.consecutiveNoNew = consecutiveNoNew
    }

    public func isFresh(ttlMs: Int64, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
        cachedAtMs > 0 && (nowMs - cachedAtMs) < ttlMs
    }
}

/// 猜你喜欢负反馈防误触撤回凭证（包含队列恢复快照与底层 `BreezeCore.PersonalFmDislikeUndoToken`）。
public struct DiscoverFmDislikeUndoToken: Hashable, Identifiable, Sendable {
    public let id: String
    public let bridgeToken: BreezeCore.PersonalFmDislikeUndoToken
    public let isArtistDislike: Bool
    public let targetArtistName: String
    public let feedbackMessage: String
    public let previousCards: [RecommendedSongCard]
    public let previousIndex: Int
    public let wasPlayingFm: Bool

    public init(
        id: String = UUID().uuidString,
        bridgeToken: BreezeCore.PersonalFmDislikeUndoToken,
        isArtistDislike: Bool,
        targetArtistName: String = "",
        feedbackMessage: String = "",
        previousCards: [RecommendedSongCard] = [],
        previousIndex: Int = 0,
        wasPlayingFm: Bool = false
    ) {
        self.id = id
        self.bridgeToken = bridgeToken
        self.isArtistDislike = isArtistDislike
        self.targetArtistName = targetArtistName
        self.feedbackMessage = feedbackMessage
        self.previousCards = previousCards
        self.previousIndex = previousIndex
        self.wasPlayingFm = wasPlayingFm
    }
}

// MARK: - Discover Formatting & Time-of-Day Utilities

public enum DiscoverFormatters {
    public static let chinaTimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current

    public static func chinaCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = chinaTimeZone
        return cal
    }

    public static func todayMonthDayPair(now: Date = Date()) -> (month: String, day: String) {
        let comps = chinaCalendar().dateComponents([.month, .day], from: now)
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return (String(format: "%02d", m), String(format: "%02d", d))
    }

    public static func todaySlashLabel(now: Date = Date()) -> String {
        let pair = todayMonthDayPair(now: now)
        return "\(pair.month)/\(pair.day)"
    }

    public static func todayIsoDate(now: Date = Date()) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = chinaTimeZone
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: now)
    }

    public static func recentSevenDayRangeText(now: Date = Date()) -> String {
        let cal = chinaCalendar()
        let start = cal.date(byAdding: .day, value: -6, to: now) ?? now
        let sc = cal.dateComponents([.month, .day], from: start)
        let ec = cal.dateComponents([.month, .day], from: now)
        return String(
            format: "%02d.%02d - %02d.%02d",
            sc.month ?? 1,
            sc.day ?? 1,
            ec.month ?? 1,
            ec.day ?? 1
        )
    }

    public static func formatPlayCount(_ count: Int64) -> String {
        guard count > 0 else { return "" }
        if count >= 100_000_000 {
            return String(format: "%.1f亿", Double(count) / 100_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1f万", Double(count) / 10_000.0)
        }
        return "\(count)"
    }

    public static func timeGreeting(
        palette: BreezeColorPalette,
        now: Date = Date()
    ) -> (period: String, message: String, accent: Color) {
        let comps = chinaCalendar().dateComponents([.hour, .minute], from: now)
        let minutes = (comps.hour ?? 12) * 60 + (comps.minute ?? 0)
        switch minutes {
        case (5 * 60) ..< (8 * 60):
            return ("早晨", "晨光微熹 · 用第一缕旋律唤醒耳朵", palette.mintAccent)
        case (8 * 60) ..< (11 * 60 + 30):
            return ("上午", "清风伴读 · 轻快节拍开启元气上午", palette.cyanAccent)
        case (11 * 60 + 30) ..< (14 * 60):
            return ("午间", "午间小憩 · 卸下忙碌享片刻松弛", palette.amberAccent)
        case (14 * 60) ..< (17 * 60):
            return ("下午", "午后漫游 · 一杯咖啡与恰到好处的律动", palette.coralAccent)
        case (17 * 60) ..< (19 * 60):
            return ("傍晚", "暮色微醺 · 晚风与落日余晖皆入歌", palette.coralAccent)
        case (19 * 60) ..< (22 * 60 + 30):
            return ("晚上", "夜幕微蓝 · 卸下喧嚣沉浸私人旋律", palette.brandPrimary)
        default:
            return ("深夜", "深夜静谧 · 耳机里的温柔陪你入眠", palette.violetAccent)
        }
    }

    /// 规范化每日推荐历史日期标签 `(mmdd, tag, combined)`。
    public static func formatDailyHistoryOption(
        entry: DailyHistoryEntry?,
        now: Date = Date()
    ) -> (dateText: String, tagText: String, buttonLabel: String) {
        let cal = chinaCalendar()
        let todayComps = cal.dateComponents([.year, .month, .day], from: now)
        let todayMmDd = String(format: "%02d-%02d", todayComps.month ?? 1, todayComps.day ?? 1)
        guard let entry else {
            return (todayMmDd, "今天", "\(todayMmDd) 今天")
        }

        let digits = entry.dateLabel.filter(\.isNumber)
        let compactDigits = digits.count >= 8 ? String(digits.prefix(8)) : entry.compactDate.filter(\.isNumber)
        if compactDigits.count >= 8,
           let year = Int(compactDigits.prefix(4)),
           let month = Int(compactDigits.dropFirst(4).prefix(2)),
           let day = Int(compactDigits.dropFirst(6).prefix(2)),
           let date = cal.date(from: DateComponents(year: year, month: month, day: day)) {
            let mmdd = String(format: "%02d-%02d", month, day)
            let todayStart = cal.startOfDay(for: now)
            let targetStart = cal.startOfDay(for: date)
            let diffDays = cal.dateComponents([.day], from: targetStart, to: todayStart).day ?? 0
            let tag: String
            switch diffDays {
            case 0: tag = "今天"
            case 1: tag = "昨天"
            case 2: tag = "前天"
            default:
                let weekday = cal.component(.weekday, from: date)
                let names = ["", "周日", "周一", "周二", "周三", "周四", "周五", "周六"]
                tag = (1 ... 7).contains(weekday) ? names[weekday] : ""
            }
            let combined = tag.isEmpty ? mmdd : "\(mmdd) \(tag)"
            return (mmdd, tag, combined)
        }

        let clean = entry.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = clean.isEmpty ? entry.dateLabel : clean
        return (fallback, "", fallback)
    }

    public static func normalizedArtworkURL(_ raw: String, size: Int = 240) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("file://") {
            return URL(string: trimmed)
        }
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed)
        }
        let replaced = trimmed
            .replacingOccurrences(of: "{size}", with: String(size))
            .replacingOccurrences(of: "http://", with: "https://")
        return URL(string: replaced)
    }

    public static func isSameSong(_ lhs: Song?, _ rhs: Song?) -> Bool {
        guard let lhs, let rhs else { return false }
        if !lhs.id.isEmpty && lhs.id == rhs.id { return true }
        let h1 = lhs.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let h2 = rhs.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !h1.isEmpty && h1 == h2 { return true }
        if lhs.albumAudioId > 0 && lhs.albumAudioId == rhs.albumAudioId { return true }
        return false
    }

    public static func fmFrequencyLabel(for channelId: String) -> String {
        var acc: UInt64 = 5381
        for byte in channelId.utf8 {
            acc = ((acc << 5) &+ acc) &+ UInt64(byte)
        }
        let steps = Int(acc % 180)
        let value = 88.6 + Double(steps) * 0.1
        return String(format: "FM %.1f", value)
    }

    /// 按当前中国时段对场景分类做温和重排（与 Android `sortSceneCategoriesForTimeOfDay` 对齐）。
    public static func sortSceneCategoriesForTimeOfDay(
        _ categories: [SceneCategoryItem],
        now: Date = Date()
    ) -> [SceneCategoryItem] {
        guard categories.count > 1 else { return categories }
        let hour = chinaCalendar().component(.hour, from: now)
        let keywords: [String]
        switch hour {
        case 5 ... 10:
            keywords = ["早", "晨", "通勤", "上班", "咖啡", "唤醒", "轻快", "跑步", "开车"]
        case 11 ... 17:
            keywords = ["工作", "学习", "专注", "阅读", "午后", "咖啡", "轻音乐", "开车", "车载", "办公"]
        case 18 ... 21:
            keywords = ["下班", "运动", "健身", "跑步", "通勤", "开车", "放松", "聚会", "夕阳", "夜跑"]
        default:
            keywords = ["助眠", "眠", "夜", "深夜", "晚安", "独处", "治愈", "放松", "失眠", "emo", "寂静"]
        }
        return categories.enumerated().sorted { lhs, rhs in
            let lHay = "\(lhs.element.name) \(lhs.element.subtitle)".lowercased()
            let rHay = "\(rhs.element.name) \(rhs.element.subtitle)".lowercased()
            let lHit = keywords.firstIndex { lHay.contains($0) } ?? Int.max
            let rHit = keywords.firstIndex { rHay.contains($0) } ?? Int.max
            if lHit != rHit { return lHit < rHit }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 按接口时段窗与自然时段对主题歌单做轻柔置顶（与 Android `sortThemePlaylistsForTimeOfDay` 对齐）。
    public static func sortThemePlaylistsForTimeOfDay(
        _ themes: [ThemePlaylistItem],
        now: Date = Date()
    ) -> [ThemePlaylistItem] {
        guard themes.count > 1 else { return themes }
        let comps = chinaCalendar().dateComponents([.hour, .minute], from: now)
        let hour = comps.hour ?? 12
        let minuteOfDay = min(max(hour * 60 + (comps.minute ?? 0), 0), 1439)
        let keywords: [String]
        switch hour {
        case 5 ... 10: keywords = ["早", "晨", "通勤", "唤醒", "元气"]
        case 11 ... 17: keywords = ["工作", "学习", "午后", "咖啡", "专注"]
        case 18 ... 21: keywords = ["下班", "运动", "健身", "傍晚", "放松"]
        default: keywords = ["夜", "深夜", "助眠", "晚安", "独处", "治愈"]
        }

        func rankTuple(_ item: ThemePlaylistItem, index: Int) -> (Int, Int, Int) {
            if item.showTimeWindows.contains(where: { $0.contains(minuteOfDay: minuteOfDay) }) {
                return (0, 0, index)
            }
            let hay = "\(item.title) \(item.subtitle) \(item.tag)".lowercased()
            if let hit = keywords.firstIndex(where: { hay.contains($0) }) {
                return (1, hit, index)
            }
            return (2, Int.max, index)
        }

        return themes.enumerated().sorted { lhs, rhs in
            let l = rankTuple(lhs.element, index: lhs.offset)
            let r = rankTuple(rhs.element, index: rhs.offset)
            if l.0 != r.0 { return l.0 < r.0 }
            if l.1 != r.1 { return l.1 < r.1 }
            return l.2 < r.2
        }.map(\.element)
    }

    /// 跨大类精选快捷标签筛选（避免被单一「场景」大类占满）。
    public static func selectBalancedQuickPlaylistTags(
        _ allTags: [PlaylistTagItem],
        limit: Int = 8
    ) -> [PlaylistTagItem] {
        let preferredNames = ["国语", "粤语", "英语", "流行", "怀旧", "伤感", "轻音乐", "古风", "民谣", "摇滚"]
        let candidates = allTags.filter { $0.id != 0 && $0.id != 11292 }
        guard candidates.count > limit else { return candidates }

        var chosen: [PlaylistTagItem] = []
        var usedIds = Set<Int>()
        for name in preferredNames where chosen.count < limit {
            if let hit = candidates.first(where: { $0.name == name && !usedIds.contains($0.id) }) {
                chosen.append(hit)
                usedIds.insert(hit.id)
            }
        }
        if chosen.count < limit {
            var grouped: [String: [PlaylistTagItem]] = [:]
            var catOrder: [String] = []
            for item in candidates where !usedIds.contains(item.id) {
                let cat = item.category.isEmpty ? "全部" : item.category
                if grouped[cat] == nil { catOrder.append(cat) }
                grouped[cat, default: []].append(item)
            }
            var round = 0
            var progressed = true
            while chosen.count < limit && progressed {
                progressed = false
                for cat in catOrder where chosen.count < limit {
                    if let list = grouped[cat], round < list.count {
                        let item = list[round]
                        if usedIds.insert(item.id).inserted {
                            chosen.append(item)
                            progressed = true
                        }
                    }
                }
                round += 1
            }
        }
        return chosen
    }

    public static func rankAccentColor(for rank: RankItem, palette: BreezeColorPalette) -> Color {
        if rank.rankName.contains("飙升") || rank.rankId == 6666 { return palette.coralAccent }
        if rank.rankName.contains("TOP") || rank.rankId == 8888 { return palette.amberAccent }
        if rank.rankName.contains("在听热度") || rank.rankId == 119413 { return palette.coralAccent }
        if rank.rankName.contains("星曜") || rank.rankId == 90379 { return palette.violetAccent }
        return rankCategoryAccentColor(rank.category, palette: palette)
    }

    public static func rankCategoryAccentColor(_ category: String, palette: BreezeColorPalette) -> Color {
        switch category {
        case "官方热榜": return palette.coralAccent
        case "曲风流派", "曲风语种": return palette.violetAccent
        case "特色分类", "特色热榜": return palette.amberAccent
        case "全球权威": return palette.cyanAccent
        case "城市热歌", "地区语种": return palette.mintAccent
        default: return palette.brandPrimary
        }
    }

    public static func radioCategoryAccentColor(_ category: String, palette: BreezeColorPalette) -> Color {
        switch category {
        case "热门推荐": return palette.coralAccent
        case "语种精选": return palette.brandPrimary
        case "曲风流派": return palette.violetAccent
        case "国风二次元": return palette.roseAccent
        case "电音律动": return palette.cyanAccent
        case "心情氛围": return palette.mintAccent
        case "生活场景": return palette.amberAccent
        case "年代器乐": return palette.vipGold
        default: return palette.brandPrimary
        }
    }
}

// MARK: - Local SWR Cache Payload

private struct DiscoverHomeSwrCache: Codable, Sendable {
    var userId: String
    var dailySongs: [Song]
    var fmCards: [RecommendedSongCard]
    var ranks: [RankItem]
    var newSongsChinese: [Song]
    var updatedAtMs: Int64
}

// MARK: - DiscoverViewModel (@Observable @MainActor)

/// 「发现」全矩阵状态与业务协调器（SWR 并发加载 · 端云混合推荐 · 灵感歌单三级容灾分页 · 70席电台 · 65席巅峰榜 · 新歌速递）。
@Observable
@MainActor
public final class DiscoverViewModel {
    // MARK: - Constants

    private static let swrCacheFilePrefix = "discover_home_swr_v1_"
    private static let curationCacheTtlMs: Int64 = 5 * 60 * 1_000
    private static let curationTagsTtlMs: Int64 = 30 * 60 * 1_000
    private static let maxRetainedFmSongs = 120

    public static let officialRankCategoryOrder: [String] = [
        "官方热榜", "特色分类", "全球权威", "曲风语种", "城市热歌"
    ]

    // MARK: - Dependencies

    @ObservationIgnored public let kugouClient: KugouClient
    @ObservationIgnored public let recommendationCoordinator: BreezeRecommendationCoordinator
    @ObservationIgnored private let cacheStore: AtomicFileStore
    @ObservationIgnored public var listenStatsProvider: any RecommendationListenStatsProvider
    @ObservationIgnored public var likedSongsProvider: @MainActor () -> [Song]
    @ObservationIgnored public var recentHistoryProvider: @MainActor () -> [Song]

    // MARK: - Account & Global State

    public private(set) var accountState: AccountState = AccountState()
    public private(set) var isInitialLoading: Bool = false
    public private(set) var isRefreshing: Bool = false
    public private(set) var errorMessage: String?
    public var toastMessage: String?

    // MARK: - 1. Daily Recommend (30 Tracks + 7-Day History + 10-Day Local Snapshots + Hard-Block Filter)

    public private(set) var dailyRecommendSongs: [Song] = []
    public private(set) var dailyFilteredOutCount: Int = 0
    public private(set) var dailyRefreshing: Bool = false
    public private(set) var dailyHistoryEntries: [DailyHistoryEntry] = []
    public private(set) var selectedDailyHistory: DailyHistoryEntry?
    public private(set) var dailyHistorySongs: [Song] = []
    public private(set) var dailyHistoryLoading: Bool = false

    @ObservationIgnored private var rawTodayDailySongs: [Song] = []
    @ObservationIgnored private var rawHistoryDailySongs: [Song] = []

    // MARK: - 2. Guess You Like / Personal FM (Inline 3-Mode + Auto-Refill + Explainable Reasons)

    public private(set) var personalFmCards: [RecommendedSongCard] = []
    public private(set) var personalFmIndex: Int = 0
    public private(set) var personalFmRefreshing: Bool = false
    public private(set) var personalFmRefilling: Bool = false
    public private(set) var fmMode: RecommendationMode = .balanced
    public private(set) var autoRefillEnabled: Bool = true
    public private(set) var dislikeUndoToken: DiscoverFmDislikeUndoToken?

    public var personalFmSongs: [Song] {
        personalFmCards.map(\.song)
    }

    public var activePersonalFmCard: RecommendedSongCard? {
        guard !personalFmCards.isEmpty else { return nil }
        let safeIdx = min(max(personalFmIndex, 0), personalFmCards.count - 1)
        return personalFmCards[safeIdx]
    }

    public var activeDailySongs: [Song] {
        selectedDailyHistory == nil ? dailyRecommendSongs : dailyHistorySongs
    }

    // MARK: - 3. Inspiration Playlists (Featured / Scenes / Sound Effects + 0ms Local Scene Resort)

    public var homePreviewCurationTab: DiscoverCurationTab = .playlists
    public private(set) var previewPlaylistBatchIndex: Int = 0
    public private(set) var previewSceneBatchIndex: Int = 0

    public var inspirationTab: InspirationCurationTab = .featured
    public var featuredSubMode: InspirationFeaturedSubMode = .special
    public var selectedPlaylistTagId: Int = 0
    public var selectedPlaylistSort: InspirationPlaylistSort = .hottest
    public private(set) var recentPlaylistTagIds: [Int] = []

    public private(set) var playlistTags: [PlaylistTagItem] = [
        PlaylistTagItem(id: 0, name: "推荐", category: "精选"),
        PlaylistTagItem(id: 11292, name: "Hi-Res", category: "精选")
    ]
    public private(set) var specialPlaylists: [PlaylistItem] = []
    public private(set) var specialHasMore: Bool = false
    public private(set) var specialTotalCount: Int = 0
    public private(set) var themePlaylists: [ThemePlaylistItem] = []
    public private(set) var effectPlaylists: [PlaylistItem] = []
    public private(set) var effectHasMore: Bool = false
    public private(set) var effectTotalCount: Int = 0

    public private(set) var curationPlaylistsLoading: Bool = false
    public private(set) var curationPlaylistsLoadingMore: Bool = false
    public private(set) var curationPlaylistsFailed: Bool = false
    public private(set) var curationPlaylistsLoadMoreFailed: Bool = false

    public private(set) var sceneCategories: [SceneCategoryItem] = []
    public var selectedSceneId: String = ""
    public var selectedSceneSubTagId: Int = 0
    public var selectedSceneSort: InspirationSceneSort = .hot
    public private(set) var sceneSubTags: [SceneSubTagItem] = []
    public private(set) var sceneHasOfficialAllPool: Bool = false
    public private(set) var sceneRawEntries: [ScenePlaylistEntry] = []
    public private(set) var sceneHasMore: Bool = false
    public private(set) var curationScenesLoading: Bool = false
    public private(set) var curationScenesLoadingMore: Bool = false
    public private(set) var curationScenesFailed: Bool = false
    public private(set) var curationScenesLoadMoreFailed: Bool = false

    public private(set) var effectPlaylistsLoading: Bool = false
    public private(set) var effectPlaylistsLoadingMore: Bool = false
    public private(set) var effectPlaylistsFailed: Bool = false

    /// 0ms 本地瞬时重排的场景歌单（切换 最热 / 推荐 / 最新 绝不重新请求网络）。
    public var sortedScenePlaylists: [PlaylistItem] {
        selectedSceneSort.sortEntries(sceneRawEntries)
    }

    public var activeSceneCategory: SceneCategoryItem? {
        sceneCategories.first(where: { $0.id == selectedSceneId }) ?? sceneCategories.first
    }

    public var activeSceneSubTag: SceneSubTagItem? {
        guard selectedSceneSubTagId > 0 else { return nil }
        return sceneSubTags.first(where: { $0.tagId == selectedSceneSubTagId })
    }

    public var orderedThemePlaylists: [ThemePlaylistItem] {
        DiscoverFormatters.sortThemePlaylistsForTimeOfDay(themePlaylists)
    }

    // MARK: - 4. Radio Square (8 Categories · 70 Curated Official FM Stations)

    public private(set) var radioSections: [RadioCategorySection] = KugouRadioCatalog.groupedSections()
    public private(set) var fmChannels: [FmChannel] = KugouRadioCatalog.stations.map { $0.toFmChannel() }
    public var selectedRadioCategory: String = "全部"
    public var selectedRadioStationId: String = KugouRadioCatalog.stations.first?.id ?? "hot"
    public private(set) var radioStationSongs: [Song] = []
    public private(set) var radioStationLoading: Bool = false
    public private(set) var radioStationAppending: Bool = false
    public private(set) var loadingRadioStationId: String?

    public var radioCategories: [String] {
        let present = radioSections.map(\.category)
        return ["全部"] + present
    }

    public var currentRadioStation: FmChannel {
        fmChannels.first(where: { $0.id == selectedRadioStationId })
            ?? fmChannels.first
            ?? FmChannel(id: "hot", name: "流行风向标", desc: "全网实时热播流行金曲", category: "热门推荐")
    }

    public var filteredRadioStations: [FmChannel] {
        if selectedRadioCategory == "全部" {
            return fmChannels
        }
        return radioSections.first(where: { $0.category == selectedRadioCategory })?.channels ?? []
    }

    // MARK: - 5. Official 65 Top Ranks (5 Categories + 6-Year Volume Archive + Trends + Unlimited Paging)

    public private(set) var ranks: [RankItem] = []
    public var selectedHomeRankCategory: String = "全部"

    public var rankCategories: [String] {
        let present = Set(ranks.map { $0.category.isEmpty ? "特色分类" : $0.category })
        let ordered = Self.officialRankCategoryOrder.filter { present.contains($0) }
            + present.filter { !Self.officialRankCategoryOrder.contains($0) }.sorted()
        return ["全部"] + ordered
    }

    // MARK: - 6. New Song Express (4 Languages + Chronological Sticky Date Timeline)

    public var selectedNewSongLanguage: NewSongLanguage = .chinese
    public private(set) var currentNewSongs: [Song] = []
    public private(set) var currentNewSongGroups: [NewSongPeriodGroup] = []
    public private(set) var newSongsLoading: Bool = false
    public private(set) var collapsedNewSongDateKeys: Set<String> = []

    // MARK: - Internal Caches & Concurrency Guards

    @ObservationIgnored private var hasBootstrapped: Bool = false
    @ObservationIgnored private var isUITestPreviewSeeded: Bool = false
    @ObservationIgnored private var accountGeneration: Int64 = 0
    @ObservationIgnored nonisolated(unsafe) private var accountObserverTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var preferenceStateObserverTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var preferenceChangesObserverTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var dislikeUndoDismissTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var dislikeTasksByKey: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var personalFmRefreshGeneration: Int64 = 0
    @ObservationIgnored private var dailyHistoryGeneration: Int64 = 0
    @ObservationIgnored private var newSongGeneration: Int64 = 0
    @ObservationIgnored private var radioStationGeneration: Int64 = 0

    // 严格遵守 v1.6.1 分页锁保护：所有 loadMore 插入 lockKey 后必须在 defer 中释放
    @ObservationIgnored private var inFlightCurationLoadMoreKeys: Set<String> = []
    @ObservationIgnored private var topSpecialSnapshots: [String: DiscoverPagedPlaylistSnapshot] = [:]
    @ObservationIgnored private var soundEffectSnapshot: DiscoverPagedPlaylistSnapshot?
    @ObservationIgnored private var playlistTagsCachedAtMs: Int64 = 0
    @ObservationIgnored private var themePlaylistsCachedAtMs: Int64 = 0
    @ObservationIgnored private var themeSongsCache: [String: (songs: [Song], cachedAtMs: Int64)] = [:]
    @ObservationIgnored private var sceneCategoriesCachedAtMs: Int64 = 0
    @ObservationIgnored private var sceneSubTagCatalogCache: [String: (catalog: SceneSubTagCatalog, cachedAtMs: Int64)] = [:]
    @ObservationIgnored private var scenePoolSnapshots: [String: DiscoverPagedScenePoolSnapshot] = [:]

    @ObservationIgnored private var newSongCache: [NewSongLanguage: [Song]] = [:]
    @ObservationIgnored private var radioSongsCache: [String: [Song]] = [:]
    @ObservationIgnored private var rankSongsCache: [Int: [Song]] = [:]
    @ObservationIgnored private var rankVolumesCache: [Int: [RankVolumeYearGroup]] = [:]
    @ObservationIgnored private var rankVolumeSongsCache: [String: [Song]] = [:]
    @ObservationIgnored private var rankTrendsCache: [String: [String: RankSongTrend]] = [:]

    @ObservationIgnored private var sessionExposedFmSongKeys = BoundedLruSet<String>(maxEntries: 320)
    @ObservationIgnored private var sessionExposedFmTrackKeys = BoundedLruSet<String>(maxEntries: 320)

    // MARK: - Init & Deinit

    public init(
        kugouClient: KugouClient,
        recommendationCoordinator: BreezeRecommendationCoordinator? = nil,
        cacheStore: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/DiscoverHome")
        ),
        listenStatsProvider: any RecommendationListenStatsProvider = InMemoryListenStatsProvider(),
        likedSongsProvider: @escaping @MainActor () -> [Song] = { [] },
        recentHistoryProvider: @escaping @MainActor () -> [Song] = { [] }
    ) {
        self.kugouClient = kugouClient
        self.recommendationCoordinator = recommendationCoordinator ?? BreezeRecommendationCoordinator(cloudClient: kugouClient)
        self.cacheStore = cacheStore
        self.listenStatsProvider = listenStatsProvider
        self.likedSongsProvider = likedSongsProvider
        self.recentHistoryProvider = recentHistoryProvider
    }

    deinit {
        accountObserverTask?.cancel()
        preferenceStateObserverTask?.cancel()
        preferenceChangesObserverTask?.cancel()
        dislikeUndoDismissTask?.cancel()
        for task in dislikeTasksByKey.values {
            task.cancel()
        }
    }

    // MARK: - Lifecycle & Reactive Preference Stream Observation

    public var isLoggedIn: Bool {
        accountState.auth == .ready && accountState.currentId != nil
    }

    public func bootstrapIfNeeded() {
        if isUITestPreviewSeeded {
            isInitialLoading = false
            return
        }
        startObserving()
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        Task { [weak self] in
            guard let self else { return }
            let state = await self.kugouClient.sessionManager.currentAccountState()
            self.accountState = state
            let pref = await self.recommendationCoordinator.preferenceRepository.activateUser(
                state.currentId,
                isLoggedIn: state.auth == .ready
            )
            self.fmMode = pref.mode
            self.autoRefillEnabled = pref.autoRefillEnabled
            self.hydrateFromLocalSwrCache(userId: state.currentId)
            await self.refreshAll(forceNetwork: false)
        }
    }

    public func startObserving() {
        if accountObserverTask == nil {
            accountObserverTask = Task { [weak self] in
                guard let self else { return }
                let stream = await self.kugouClient.sessionManager.observeAccountState()
                for await nextState in stream {
                    if Task.isCancelled { break }
                    await self.handleAccountStateChange(nextState)
                }
            }
        }

        if preferenceStateObserverTask == nil {
            preferenceStateObserverTask = Task { [weak self] in
                guard let self else { return }
                let stream = await self.recommendationCoordinator.preferenceRepository.observeState()
                for await prefState in stream {
                    if Task.isCancelled { break }
                    if prefState.userId == self.accountState.currentId {
                        self.fmMode = prefState.preference.mode
                        self.autoRefillEnabled = prefState.preference.autoRefillEnabled
                    }
                }
            }
        }

        // 监听 400ms 防抖偏好变更流：自动刷新「猜你喜欢」（绝不意外起播！）并重滤每日推荐黑名单
        if preferenceChangesObserverTask == nil {
            preferenceChangesObserverTask = Task { [weak self] in
                guard let self else { return }
                let stream = await self.recommendationCoordinator.preferenceRepository.observePreferenceChanges()
                for await event in stream {
                    if Task.isCancelled { break }
                    await self.handleDebouncedPreferenceChange(event)
                }
            }
        }
    }

    private func handleAccountStateChange(_ nextState: AccountState) async {
        guard nextState.auth != .restoring else { return }
        let prevUserId = accountState.currentId
        let prevAuth = accountState.auth
        accountState = nextState

        let userChanged = prevUserId != nextState.currentId
        let loginCompleted = prevAuth != .ready && nextState.auth == .ready
        guard userChanged || loginCompleted else { return }

        if userChanged {
            accountGeneration &+= 1
            clearAccountScopedCaches()
            await recommendationCoordinator.engine.clearSessionHistory(userId: prevUserId)
        }

        let pref = await recommendationCoordinator.preferenceRepository.activateUser(
            nextState.currentId,
            isLoggedIn: nextState.auth == .ready
        )
        fmMode = pref.mode
        autoRefillEnabled = pref.autoRefillEnabled

        if userChanged {
            hydrateFromLocalSwrCache(userId: nextState.currentId)
        }

        if nextState.auth == .ready, let uid = nextState.currentId {
            let (_, changed) = await recommendationCoordinator.preferenceRepository.syncFromCloud(
                userId: uid,
                cloudClient: kugouClient
            )
            let updatedPref = await recommendationCoordinator.preferenceRepository.currentPreference(userId: uid)
            fmMode = updatedPref.mode
            autoRefillEnabled = updatedPref.autoRefillEnabled
            if changed {
                _ = await refreshPersonalFm(force: true)
            }
        }

        await refreshAll(forceNetwork: userChanged)
    }

    private func handleDebouncedPreferenceChange(_ event: PreferenceChangeEvent) async {
        guard event.userId == accountState.currentId else { return }
        fmMode = event.state.preference.mode
        autoRefillEnabled = event.state.preference.autoRefillEnabled

        switch event.reason {
        case .userActivated, .autoRefillChanged:
            return
        case .blacklistUpdated:
            await applyHardBlockFilterToCurrentLists()
            if personalFmCards.count < 6 {
                _ = await refreshPersonalFm(force: true)
            }
        case .modeChanged, .languageWeightChanged, .genreToggled, .cloudSynced:
            await applyHardBlockFilterToCurrentLists()
            // 仅刷新猜你喜欢候选列表，严禁意外起播
            _ = await refreshPersonalFm(force: true)
        }
    }

    // MARK: - SWR Hydration & Full Concurrent Refresh

    public func refreshAll(forceNetwork: Bool = true) async {
        if isUITestPreviewSeeded {
            isInitialLoading = false
            isRefreshing = false
            return
        }
        let gen = accountGeneration
        let uid = accountState.currentId
        let hasAny = !dailyRecommendSongs.isEmpty || !personalFmCards.isEmpty || !ranks.isEmpty || !currentNewSongs.isEmpty
        if !hasAny {
            isInitialLoading = true
        }
        isRefreshing = true
        errorMessage = nil

        defer {
            if accountGeneration == gen {
                isInitialLoading = false
                isRefreshing = false
            }
        }

        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor [weak self] in
                await self?.loadDailyRecommend(forceRefresh: forceNetwork)
            }
            group.addTask { @MainActor [weak self] in
                _ = await self?.refreshPersonalFm(force: forceNetwork)
            }
            group.addTask { @MainActor [weak self] in
                guard let self else { return }
                await self.selectNewSongLanguage(self.selectedNewSongLanguage, forceRefresh: forceNetwork)
            }
            group.addTask { @MainActor [weak self] in
                await self?.loadRankList(forceRefresh: forceNetwork)
            }
            group.addTask { @MainActor [weak self] in
                await self?.loadRadioCatalog(forceRefresh: forceNetwork)
            }
            group.addTask { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.loadTopSpecialPlaylistsPage(
                    categoryId: 0,
                    sort: .hottest,
                    loadMore: false,
                    forceRefresh: forceNetwork
                )
            }
            group.addTask { @MainActor [weak self] in
                _ = await self?.loadSceneCategories(forceRefresh: forceNetwork)
            }
        }

        if accountGeneration == gen {
            persistLocalSwrCache(userId: uid)
            if dailyRecommendSongs.isEmpty && personalFmCards.isEmpty && ranks.isEmpty && currentNewSongs.isEmpty {
                errorMessage = "发现页内容加载失败，请下拉刷新重试"
            }
        }
    }

    private func hydrateFromLocalSwrCache(userId: String?) {
        let file = swrCacheFileName(userId: userId)
        guard let cached = cacheStore.readCodable(DiscoverHomeSwrCache.self, fromRelativePath: file) else {
            return
        }
        if dailyRecommendSongs.isEmpty && !cached.dailySongs.isEmpty {
            rawTodayDailySongs = cached.dailySongs
            dailyRecommendSongs = cached.dailySongs
        }
        if personalFmCards.isEmpty && !cached.fmCards.isEmpty {
            personalFmCards = cached.fmCards
            recordSessionShownFm(cached.fmCards.map(\.song))
        }
        if ranks.isEmpty && !cached.ranks.isEmpty {
            ranks = cached.ranks
        }
        if currentNewSongs.isEmpty && !cached.newSongsChinese.isEmpty {
            newSongCache[.chinese] = cached.newSongsChinese
            if selectedNewSongLanguage == .chinese {
                currentNewSongs = cached.newSongsChinese
                currentNewSongGroups = KugouDiscoverAndRankRepository.groupNewSongsByPublishDate(cached.newSongsChinese)
            }
        }
    }

    private func persistLocalSwrCache(userId: String?) {
        let payload = DiscoverHomeSwrCache(
            userId: userId ?? "guest",
            dailySongs: Array(dailyRecommendSongs.prefix(30)),
            fmCards: Array(personalFmCards.prefix(30)),
            ranks: ranks,
            newSongsChinese: Array((newSongCache[.chinese] ?? currentNewSongs).prefix(60)),
            updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        try? cacheStore.writeCodable(payload, toRelativePath: swrCacheFileName(userId: userId))
    }

    private func swrCacheFileName(userId: String?) -> String {
        let token = SecurityGuards.sanitizeStagingToken(userId ?? "guest", fallback: "guest")
        return "\(Self.swrCacheFilePrefix)\(token).json"
    }

    private func clearAccountScopedCaches() {
        rawTodayDailySongs = []
        rawHistoryDailySongs = []
        dailyRecommendSongs = []
        dailyFilteredOutCount = 0
        dailyHistoryEntries = []
        selectedDailyHistory = nil
        dailyHistorySongs = []
        personalFmCards = []
        personalFmIndex = 0
        dislikeUndoToken = nil
        sessionExposedFmSongKeys.removeAll()
        sessionExposedFmTrackKeys.removeAll()
        topSpecialSnapshots.removeAll()
        soundEffectSnapshot = nil
        scenePoolSnapshots.removeAll()
        inFlightCurationLoadMoreKeys.removeAll()
        rankSongsCache.removeAll()
        rankVolumesCache.removeAll()
        rankVolumeSongsCache.removeAll()
        rankTrendsCache.removeAll()
    }

    // MARK: - 1. Daily Recommend (30 Tracks + 7-Day History / 10-Day Local Snapshots + Hard-Block Filter)

    public func loadDailyRecommend(forceRefresh: Bool = false) async {
        guard !dailyRefreshing || forceRefresh else { return }
        let gen = accountGeneration
        let uid = accountState.currentId
        dailyRefreshing = true
        defer {
            if accountGeneration == gen {
                dailyRefreshing = false
            }
        }

        do {
            let fetched = try await kugouClient.discoverAndRank.fetchDailyRecommend(forceRefresh: forceRefresh)
            guard accountGeneration == gen else { return }
            if !fetched.isEmpty {
                rawTodayDailySongs = fetched
                let filtered = await filterDailyRecommendHardBlocked(fetched, userId: uid)
                guard accountGeneration == gen else { return }
                dailyRecommendSongs = filtered
                dailyFilteredOutCount = max(0, fetched.count - filtered.count)
                persistLocalSwrCache(userId: uid)
            }
        } catch {
            if dailyRecommendSongs.isEmpty {
                let snapshots = await kugouClient.discoverAndRank.loadDailySnapshots(userId: uid ?? "guest")
                if let latest = snapshots.first, !latest.songs.isEmpty {
                    rawTodayDailySongs = latest.songs
                    let filtered = await filterDailyRecommendHardBlocked(latest.songs, userId: uid)
                    if accountGeneration == gen {
                        dailyRecommendSongs = filtered
                        dailyFilteredOutCount = max(0, latest.songs.count - filtered.count)
                    }
                }
            }
        }
    }

    public func loadDailyHistoryEntries(force: Bool = false) async {
        if isUITestPreviewSeeded && !dailyHistoryEntries.isEmpty { return }
        if !force && !dailyHistoryEntries.isEmpty { return }
        let gen = accountGeneration
        let entries = await kugouClient.discoverAndRank.fetchDailyHistoryEntries()
        guard accountGeneration == gen else { return }
        let todayKey = DiscoverFormatters.todayIsoDate()
        let pastEntries = entries.filter { $0.dateLabel != todayKey }
        dailyHistoryEntries = Array(pastEntries.prefix(KugouDiscoverAndRankRepository.maxLocalDailySnapshotDays))
    }

    public func selectDailyHistory(_ entry: DailyHistoryEntry?) async {
        dailyHistoryGeneration &+= 1
        let reqGen = dailyHistoryGeneration
        let accGen = accountGeneration
        let uid = accountState.currentId

        selectedDailyHistory = entry
        guard let entry else {
            dailyHistoryLoading = false
            return
        }

        dailyHistorySongs = []
        dailyHistoryLoading = true
        defer {
            if dailyHistoryGeneration == reqGen && accountGeneration == accGen {
                dailyHistoryLoading = false
            }
        }

        let raw = (try? await kugouClient.discoverAndRank.fetchDailyHistorySongs(entry: entry)) ?? []
        guard dailyHistoryGeneration == reqGen && accountGeneration == accGen else { return }
        rawHistoryDailySongs = raw
        let filtered = await filterDailyRecommendHardBlocked(raw, userId: uid)
        guard dailyHistoryGeneration == reqGen && accountGeneration == accGen else { return }
        dailyHistorySongs = filtered
    }

    private func filterDailyRecommendHardBlocked(_ songs: [Song], userId: String?) async -> [Song] {
        await recommendationCoordinator.engine.filterDailyRecommendHardBlocked(
            songs: songs,
            userId: userId,
            cloudDataSource: recommendationCoordinator.cloudDataSource,
            preferenceRepo: recommendationCoordinator.preferenceRepository,
            tagCache: recommendationCoordinator.tagMetadataCache
        )
    }

    private func applyHardBlockFilterToCurrentLists() async {
        let uid = accountState.currentId
        if !rawTodayDailySongs.isEmpty {
            let filtered = await filterDailyRecommendHardBlocked(rawTodayDailySongs, userId: uid)
            dailyRecommendSongs = filtered
            dailyFilteredOutCount = max(0, rawTodayDailySongs.count - filtered.count)
        }
        if selectedDailyHistory != nil && !rawHistoryDailySongs.isEmpty {
            dailyHistorySongs = await filterDailyRecommendHardBlocked(rawHistoryDailySongs, userId: uid)
        }
        if !personalFmCards.isEmpty {
            var remaining: [RecommendedSongCard] = []
            for card in personalFmCards {
                let meta = await recommendationCoordinator.tagMetadataCache.resolveFast(card.song)
                let blocked = await recommendationCoordinator.preferenceRepository.isHardBlocked(
                    song: card.song,
                    meta: meta,
                    userId: uid
                )
                if !blocked {
                    remaining.append(card)
                }
            }
            if remaining.count != personalFmCards.count {
                personalFmCards = remaining
                personalFmIndex = remaining.isEmpty ? 0 : min(personalFmIndex, remaining.count - 1)
            }
        }
    }

    // MARK: - 2. Guess You Like / Personal FM (Zero Accidental Auto-Play!)

    /// 刷新「猜你喜欢」候选列表。严格对齐 Android v1.6.0 修复：仅焕新候选列表与理由，**绝不触发自动起播**！
    @discardableResult
    public func refreshPersonalFm(force: Bool = false) async -> [RecommendedSongCard] {
        if isUITestPreviewSeeded {
            if personalFmCards.count > 1 {
                var rotated = personalFmCards
                let first = rotated.removeFirst()
                rotated.append(first)
                personalFmCards = rotated
                personalFmIndex = 0
            }
            return personalFmCards
        }
        if !force && personalFmRefreshing {
            return personalFmCards
        }
        personalFmRefreshGeneration &+= 1
        let reqGen = personalFmRefreshGeneration
        let accGen = accountGeneration
        let uid = accountState.currentId
        let activeMode = fmMode

        let previousSongs = personalFmSongs
        recordSessionShownFm(previousSongs)
        let (hardExcludeKeys, hardExcludeTrackKeys) = buildExcludeKeyPairs(previousSongs)

        personalFmRefreshing = true
        defer {
            if personalFmRefreshGeneration == reqGen && accountGeneration == accGen {
                personalFmRefreshing = false
            }
        }

        let batch = await fetchRecommendedFmBatch(
            userId: uid,
            mode: activeMode,
            size: 20,
            extraExcludeKeys: hardExcludeKeys,
            extraExcludeTrackKeys: hardExcludeTrackKeys,
            contextAnchorSong: nil,
            isAutoRefill: false
        )

        guard personalFmRefreshGeneration == reqGen && accountGeneration == accGen else {
            return personalFmCards
        }

        if !batch.cards.isEmpty {
            personalFmCards = batch.cards
            personalFmIndex = 0
            recordSessionShownFm(batch.songs)
            if let first = batch.songs.first {
                Task {
                    await recommendationCoordinator.tasteProfileRepository.markSingleTrackExposed(userId: uid, song: first)
                }
            }
            persistLocalSwrCache(userId: uid)
        }
        return personalFmCards
    }

    /// 切换「猜你喜欢」推荐模式（平衡 / 熟悉 / 尝鲜）并立即刷新候选批（不强行打断当前播放）。
    @discardableResult
    public func switchPersonalFmMode(_ targetMode: RecommendationMode) async -> [RecommendedSongCard] {
        if targetMode == fmMode && !personalFmCards.isEmpty && !personalFmRefreshing {
            return personalFmCards
        }
        if isUITestPreviewSeeded {
            fmMode = targetMode
            if personalFmCards.count > 1 {
                var rotated = personalFmCards
                let first = rotated.removeFirst()
                rotated.append(first)
                personalFmCards = rotated.map { card in
                    var copy = card
                    copy.mode = targetMode
                    return copy
                }
                personalFmIndex = 0
            }
            showToast("已切换至「\(targetMode.label)」模式")
            return personalFmCards
        }
        personalFmRefreshGeneration &+= 1
        let reqGen = personalFmRefreshGeneration
        let accGen = accountGeneration
        let uid = accountState.currentId
        let loggedIn = isLoggedIn
        let previousSongs = personalFmSongs
        recordSessionShownFm(previousSongs)

        fmMode = targetMode
        personalFmRefreshing = true
        defer {
            if personalFmRefreshGeneration == reqGen && accountGeneration == accGen {
                personalFmRefreshing = false
            }
        }

        let dataSource = recommendationCoordinator.cloudDataSource ?? KugouRecommendationCloudDataSource(cloudClient: kugouClient)
        let batch = await recommendationCoordinator.engine.switchModeAndRecommend(
            userId: uid,
            mode: targetMode,
            size: 20,
            cloudDataSource: dataSource,
            cloudClient: kugouClient,
            isLoggedIn: loggedIn,
            preferenceRepo: recommendationCoordinator.preferenceRepository,
            tasteProfileRepo: recommendationCoordinator.tasteProfileRepository,
            tagCache: recommendationCoordinator.tagMetadataCache,
            listenStats: listenStatsProvider,
            likedSongs: likedSongsProvider(),
            recentHistory: recentHistoryProvider(),
            contextAnchorSong: nil
        )

        guard personalFmRefreshGeneration == reqGen && accountGeneration == accGen else {
            return personalFmCards
        }

        if !batch.cards.isEmpty {
            personalFmCards = batch.cards
            personalFmIndex = 0
            recordSessionShownFm(batch.songs)
            persistLocalSwrCache(userId: uid)
            showToast("已切换至「\(targetMode.label)」模式")
        }
        return personalFmCards
    }

    /// 开关「猜你喜欢」默认开启的自动续杯策略。
    public func setAutoRefillEnabled(_ enabled: Bool) async {
        autoRefillEnabled = enabled
        _ = await recommendationCoordinator.preferenceRepository.setAutoRefillEnabled(
            enabled,
            userId: accountState.currentId
        )
        showToast(enabled ? "已开启猜你喜欢自动续杯" : "已关闭自动续杯，仅在当前曲目内循环")
    }

    public func setPersonalFmIndex(_ index: Int) {
        guard !personalFmCards.isEmpty else { return }
        let safe = min(max(index, 0), personalFmCards.count - 1)
        personalFmIndex = safe
        let uid = accountState.currentId
        let song = personalFmCards[safe].song
        Task {
            await recommendationCoordinator.tasteProfileRepository.markSingleTrackExposed(userId: uid, song: song)
        }
    }

    public func syncCurrentPlayingSong(_ song: Song?) {
        guard let song, !personalFmCards.isEmpty else { return }
        if let idx = personalFmCards.firstIndex(where: { DiscoverFormatters.isSameSong($0.song, song) }),
           idx != personalFmIndex {
            personalFmIndex = idx
        }
    }

    /// 同步外部（PlaybackStore）红心收藏列表，保持私人 FM 卡片红心态与全局曲库单一真源一致。
    public func syncLikedSongs(_ likedSongs: [Song]) {
        guard !personalFmCards.isEmpty else { return }
        for idx in personalFmCards.indices {
            let cardSong = personalFmCards[idx].song
            let isLiked = likedSongs.contains(where: { DiscoverFormatters.isSameSong($0, cardSong) })
            if personalFmCards[idx].isCollected != isLiked {
                personalFmCards[idx].isCollected = isLiked
                personalFmCards[idx].song.isFavorite = isLiked
            }
        }
    }

    /// 喜欢 / 取消喜欢当前猜你喜欢曲目，同步反馈桥与本地卡片红心态。
    public func toggleLikePersonalFmSong(_ song: Song) async -> Bool {
        let currentLiked = personalFmCards.first(where: { DiscoverFormatters.isSameSong($0.song, song) })?.isCollected
            ?? song.isFavorite
        let nextLiked = !currentLiked

        for idx in personalFmCards.indices where DiscoverFormatters.isSameSong(personalFmCards[idx].song, song) {
            personalFmCards[idx].isCollected = nextLiked
            personalFmCards[idx].song.isFavorite = nextLiked
        }

        await recommendationCoordinator.feedbackBridge.onFavoriteToggled(
            song: song,
            isLikedNow: nextLiked,
            isFromPersonalFm: true,
            userId: accountState.currentId
        )
        showToast(nextLiked ? "已喜欢《\(song.title)》，将持续优化推荐" : "已取消喜欢《\(song.title)》")
        return nextLiked
    }

    /// 下一首猜你喜欢（支持接近队尾时自动续杯）。
    public func skipToNextPersonalFm() async -> (song: Song, queue: [Song])? {
        if personalFmCards.isEmpty {
            let loaded = await refreshPersonalFm(force: true)
            guard let first = loaded.first else { return nil }
            return (first.song, loaded.map(\.song))
        }

        let nextIdx = personalFmIndex + 1
        if nextIdx < personalFmCards.count {
            setPersonalFmIndex(nextIdx)
            let song = personalFmCards[nextIdx].song
            let queue = personalFmSongs
            if autoRefillEnabled && personalFmCards.count - 1 - nextIdx <= 3 {
                Task { [weak self] in
                    _ = await self?.refillPersonalFmIfNeeded(anchorSong: queue.last)
                }
            }
            return (song, queue)
        }

        if !autoRefillEnabled {
            setPersonalFmIndex(0)
            guard let first = personalFmCards.first else { return nil }
            return (first.song, personalFmSongs)
        }

        let appended = await refillPersonalFmIfNeeded(anchorSong: personalFmSongs.last)
        if let firstNew = appended.first,
           let newIdx = personalFmCards.firstIndex(where: { DiscoverFormatters.isSameSong($0.song, firstNew.song) }) {
            setPersonalFmIndex(newIdx)
            return (firstNew.song, personalFmSongs)
        }

        let refreshed = await refreshPersonalFm(force: true)
        guard let first = refreshed.first else { return nil }
        return (first.song, refreshed.map(\.song))
    }

    /// 自动续杯追加新曲（受 `autoRefillEnabled` 控制，绝不覆写已播队列血缘）。
    @discardableResult
    public func refillPersonalFmIfNeeded(anchorSong: Song? = nil) async -> [RecommendedSongCard] {
        guard autoRefillEnabled, !personalFmRefilling else { return [] }
        let accGen = accountGeneration
        let uid = accountState.currentId
        let currentQueue = personalFmSongs

        personalFmRefilling = true
        defer {
            if accountGeneration == accGen {
                personalFmRefilling = false
            }
        }

        let dataSource = recommendationCoordinator.cloudDataSource ?? KugouRecommendationCloudDataSource(cloudClient: kugouClient)
        guard let batch = await recommendationCoordinator.engine.recommendAutoRefillBatch(
            userId: uid,
            mode: fmMode,
            size: 15,
            currentQueueSongs: currentQueue,
            cloudDataSource: dataSource,
            preferenceRepo: recommendationCoordinator.preferenceRepository,
            tasteProfileRepo: recommendationCoordinator.tasteProfileRepository,
            tagCache: recommendationCoordinator.tagMetadataCache,
            listenStats: listenStatsProvider,
            likedSongs: likedSongsProvider(),
            recentHistory: recentHistoryProvider(),
            contextAnchorSong: anchorSong ?? currentQueue.last
        ), accountGeneration == accGen, !batch.cards.isEmpty else {
            return []
        }

        let (curKeys, curTrackKeys) = buildExcludeKeyPairs(personalFmSongs)
        let uniqueNew = batch.cards.filter { card in
            let sk = PersonalTasteProfileRepository.normalizeSongKey(card.song)
            let tk = PersonalRecommendationEngine.normalizeTrackDedupeKey(card.song)
            if curKeys.contains(sk) { return false }
            if !tk.isEmpty && curTrackKeys.contains(tk) { return false }
            return true
        }
        guard !uniqueNew.isEmpty else { return [] }

        var merged = personalFmCards + uniqueNew
        if merged.count > Self.maxRetainedFmSongs {
            let dropCount = merged.count - Self.maxRetainedFmSongs
            merged.removeFirst(dropCount)
            personalFmIndex = max(0, min(personalFmIndex - dropCount, merged.count - 1))
        }
        personalFmCards = merged
        recordSessionShownFm(uniqueNew.map(\.song))
        persistLocalSwrCache(userId: uid)
        return uniqueNew
    }

    /// 猜你喜欢负反馈（不听这首歌 / 少推该歌手）：0ms 剔除 + 生成 4.5 秒撤回凭证 + 异步上报画像与云端黑名单。
    public func dislikePersonalFmSong(
        _ song: Song,
        isArtistDislike: Bool,
        wasPlayingFm: Bool
    ) -> (undoToken: DiscoverFmDislikeUndoToken, nextSong: Song?, remaining: [Song]) {
        let uid = accountState.currentId
        let accGen = accountGeneration
        let prevCards = personalFmCards
        let prevIndex = personalFmIndex
        let primaryArtist = PersonalTasteProfileRepository.splitNormalizedArtists(song.artist).first
            ?? song.artist.trimmingCharacters(in: .whitespacesAndNewlines)

        let remainingCards: [RecommendedSongCard]
        if isArtistDislike && !primaryArtist.isEmpty {
            let lowerTarget = primaryArtist.lowercased()
            remainingCards = prevCards.filter { card in
                if DiscoverFormatters.isSameSong(card.song, song) { return false }
                let artists = PersonalTasteProfileRepository.splitNormalizedArtistsLower(card.song.artist)
                return !artists.contains(lowerTarget)
            }
        } else {
            remainingCards = prevCards.filter { !DiscoverFormatters.isSameSong($0.song, song) }
        }

        personalFmCards = remainingCards
        let nextIdx = remainingCards.isEmpty ? 0 : min(prevIndex, remainingCards.count - 1)
        personalFmIndex = nextIdx

        let feedbackMsg: String
        if isArtistDislike {
            feedbackMsg = primaryArtist.isEmpty ? "已减少推荐该歌手的作品" : "已减少推荐歌手「\(primaryArtist)」"
        } else {
            feedbackMsg = "已减少推荐《\(song.title)》"
        }

        let optimisticBridgeToken = BreezeCore.PersonalFmDislikeUndoToken(
            song: song,
            mode: fmMode.personalFmMode
        )
        let undoToken = DiscoverFmDislikeUndoToken(
            bridgeToken: optimisticBridgeToken,
            isArtistDislike: isArtistDislike,
            targetArtistName: primaryArtist,
            feedbackMessage: feedbackMsg,
            previousCards: prevCards,
            previousIndex: prevIndex,
            wasPlayingFm: wasPlayingFm
        )
        presentDislikeUndoToken(undoToken)

        let taskKey = isArtistDislike
            ? "artist:\(primaryArtist.lowercased())"
            : "song:\(PersonalTasteProfileRepository.normalizeSongKey(song))"
        dislikeTasksByKey[taskKey]?.cancel()
        dislikeTasksByKey[taskKey] = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.accountGeneration == accGen {
                    self.dislikeTasksByKey.removeValue(forKey: taskKey)
                }
            }
            _ = await self.recommendationCoordinator.feedbackBridge.onDislikeTrack(
                song: song,
                isArtistDislike: isArtistDislike,
                isFromPersonalFm: true,
                userId: uid
            )
            if !Task.isCancelled && self.accountGeneration == accGen && self.personalFmCards.count < 4 {
                _ = await self.refillPersonalFmIfNeeded(anchorSong: self.personalFmSongs.last)
            }
        }

        let nextSong = remainingCards.isEmpty ? nil : remainingCards[nextIdx].song
        return (undoToken, nextSong, remainingCards.map(\.song))
    }

    /// 撤回刚才的「不喜欢 / 少推歌手」操作，严格取消并等待在途 dislike 任务后回滚黑名单与画像。
    public func undoPersonalFmDislike(_ token: DiscoverFmDislikeUndoToken) async -> (restoredSong: Song, restoredQueue: [Song]) {
        dislikeUndoDismissTask?.cancel()
        dislikeUndoToken = nil

        let taskKey = token.isArtistDislike
            ? "artist:\(token.targetArtistName.lowercased())"
            : "song:\(PersonalTasteProfileRepository.normalizeSongKey(token.bridgeToken.song))"
        let pendingTask = dislikeTasksByKey.removeValue(forKey: taskKey)
        pendingTask?.cancel()

        if !token.previousCards.isEmpty {
            personalFmCards = token.previousCards
            personalFmIndex = min(max(token.previousIndex, 0), token.previousCards.count - 1)
        } else {
            let restoredCard = RecommendedSongCard(
                song: token.bridgeToken.song,
                mode: RecommendationMode(personalFmMode: token.bridgeToken.mode),
                reason: RecommendationReason(label: "已恢复推荐")
            )
            personalFmCards.insert(restoredCard, at: 0)
            personalFmIndex = 0
        }

        let uid = accountState.currentId
        Task { [weak self] in
            await pendingTask?.value
            await self?.recommendationCoordinator.feedbackBridge.onUndoDislike(
                token: token.bridgeToken,
                isArtistDislike: token.isArtistDislike,
                isFromPersonalFm: true,
                userId: uid
            )
        }

        showToast("已撤回负反馈并恢复推荐")
        return (token.bridgeToken.song, personalFmSongs)
    }

    public func dismissDislikeUndoBanner() {
        dislikeUndoDismissTask?.cancel()
        dislikeUndoToken = nil
    }

    private func presentDislikeUndoToken(_ token: DiscoverFmDislikeUndoToken) {
        dislikeUndoDismissTask?.cancel()
        dislikeUndoToken = token
        dislikeUndoDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            if self?.dislikeUndoToken?.id == token.id {
                self?.dislikeUndoToken = nil
            }
        }
    }

    private func fetchRecommendedFmBatch(
        userId: String?,
        mode: RecommendationMode,
        size: Int,
        extraExcludeKeys: Set<String>,
        extraExcludeTrackKeys: Set<String>,
        contextAnchorSong: Song?,
        isAutoRefill: Bool
    ) async -> RecommendationBatchResult {
        let dataSource = recommendationCoordinator.cloudDataSource ?? KugouRecommendationCloudDataSource(cloudClient: kugouClient)
        let batch = await recommendationCoordinator.engine.recommendBatch(
            userId: userId,
            mode: mode,
            size: size,
            cloudDataSource: dataSource,
            preferenceRepo: recommendationCoordinator.preferenceRepository,
            tasteProfileRepo: recommendationCoordinator.tasteProfileRepository,
            tagCache: recommendationCoordinator.tagMetadataCache,
            listenStats: listenStatsProvider,
            likedSongs: likedSongsProvider(),
            recentHistory: recentHistoryProvider(),
            extraExcludeKeys: extraExcludeKeys,
            extraExcludeTrackKeys: extraExcludeTrackKeys,
            sessionExcludeKeys: Set(sessionExposedFmSongKeys.elementsSnapshot()),
            sessionExcludeTrackKeys: Set(sessionExposedFmTrackKeys.elementsSnapshot()),
            contextAnchorSong: contextAnchorSong,
            markShownImmediately: false,
            isAutoRefill: isAutoRefill
        )
        if !batch.isEmpty {
            return batch
        }

        // 兜底直拉酷狗私人 FM 并施加本地硬屏蔽过滤
        let fallbackRaw = (try? await kugouClient.discoverAndRank.fetchPersonalFm(size: size, mode: mode.personalFmMode)) ?? []
        var safeCards: [RecommendedSongCard] = []
        for song in fallbackRaw where !PersonalRecommendationEngine.isUnplayableCandidate(song) {
            let meta = await recommendationCoordinator.tagMetadataCache.resolveFast(song)
            let blocked = await recommendationCoordinator.preferenceRepository.isHardBlocked(
                song: song,
                meta: meta,
                userId: userId
            )
            if !blocked {
                safeCards.append(
                    RecommendedSongCard(
                        song: song,
                        mode: mode,
                        reason: RecommendationReason(label: "微风精选", category: .curated),
                        sourceLabel: "私人 FM",
                        metadata: meta,
                        isCollected: song.isFavorite
                    )
                )
            }
        }
        return RecommendationBatchResult(
            mode: mode,
            cards: safeCards,
            batchIndex: batch.batchIndex,
            isAutoRefill: isAutoRefill,
            usedFallbackPool: true
        )
    }

    private func buildExcludeKeyPairs(_ songs: [Song]) -> (songKeys: Set<String>, trackKeys: Set<String>) {
        var songKeys = Set<String>()
        var trackKeys = Set<String>()
        for song in songs {
            songKeys.insert(PersonalTasteProfileRepository.normalizeSongKey(song))
            let tk = PersonalRecommendationEngine.normalizeTrackDedupeKey(song)
            if !tk.isEmpty { trackKeys.insert(tk) }
        }
        return (songKeys, trackKeys)
    }

    private func recordSessionShownFm(_ songs: [Song]) {
        for song in songs {
            sessionExposedFmSongKeys.insert(PersonalTasteProfileRepository.normalizeSongKey(song))
            let tk = PersonalRecommendationEngine.normalizeTrackDedupeKey(song)
            if !tk.isEmpty { sessionExposedFmTrackKeys.insert(tk) }
        }
    }

    // MARK: - 3. Inspiration Playlists (3-Tier Failover + Strict defer Pagination Locks + 0ms Scene Resort)

    public func previewSpecialPlaylists(batchSize: Int = 8) -> [PlaylistItem] {
        sliceCyclicBatch(items: specialPlaylists, batchSize: batchSize, batchIndex: previewPlaylistBatchIndex)
    }

    public func previewSceneCategories(batchSize: Int = 8) -> [SceneCategoryItem] {
        sliceCyclicBatch(items: sceneCategories, batchSize: batchSize, batchIndex: previewSceneBatchIndex)
    }

    /// 首页灵感歌单极简预览换一批：优先 0ms 本地轮换，轮完一圈自动强制网络刷新。
    public func triggerHomeCurationPreviewRefresh(batchSize: Int = 8) async {
        let safeBatch = max(1, batchSize)
        switch homePreviewCurationTab {
        case .playlists:
            let total = specialPlaylists.count
            let totalBatches = total > safeBatch ? (total + safeBatch - 1) / safeBatch : 1
            if totalBatches > 1 && previewPlaylistBatchIndex + 1 < totalBatches {
                previewPlaylistBatchIndex += 1
            } else {
                previewPlaylistBatchIndex = 0
                _ = await loadTopSpecialPlaylistsPage(categoryId: 0, sort: .hottest, loadMore: false, forceRefresh: true)
            }
        case .scenes:
            let total = sceneCategories.count
            let totalBatches = total > safeBatch ? (total + safeBatch - 1) / safeBatch : 1
            if totalBatches > 1 && previewSceneBatchIndex + 1 < totalBatches {
                previewSceneBatchIndex += 1
            } else {
                previewSceneBatchIndex = 0
                _ = await loadSceneCategories(forceRefresh: true)
            }
        }
    }

    public func loadPlaylistTags(forceRefresh: Bool = false) async -> [PlaylistTagItem] {
        if isUITestPreviewSeeded && !playlistTags.isEmpty {
            return playlistTags
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if !forceRefresh,
           playlistTags.count > 2,
           playlistTagsCachedAtMs > 0,
           (nowMs - playlistTagsCachedAtMs) < Self.curationTagsTtlMs {
            return playlistTags
        }
        let fetched = (try? await kugouClient.curationAndRadio.fetchPlaylistTags()) ?? []
        if fetched.count > 2 {
            playlistTags = fetched
            playlistTagsCachedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        }
        return playlistTags
    }

    public func selectPlaylistTag(_ tagId: Int, recordRecent: Bool = true) async {
        featuredSubMode = .special
        selectedPlaylistTagId = tagId
        if recordRecent && tagId > 0 && tagId != 11292 {
            recentPlaylistTagIds = ([tagId] + recentPlaylistTagIds.filter { $0 != tagId }).prefix(6).map { $0 }
        }
        _ = await loadTopSpecialPlaylistsPage(
            categoryId: tagId,
            sort: selectedPlaylistSort,
            loadMore: false,
            forceRefresh: false
        )
    }

    public func selectPlaylistSort(_ sort: InspirationPlaylistSort) async {
        selectedPlaylistSort = sort
        featuredSubMode = .special
        _ = await loadTopSpecialPlaylistsPage(
            categoryId: selectedPlaylistTagId,
            sort: sort,
            loadMore: false,
            forceRefresh: false
        )
    }

    public func selectFeaturedSubMode(_ mode: InspirationFeaturedSubMode) async {
        featuredSubMode = mode
        switch mode {
        case .special:
            _ = await loadTopSpecialPlaylistsPage(
                categoryId: selectedPlaylistTagId,
                sort: selectedPlaylistSort,
                loadMore: false,
                forceRefresh: false
            )
        case .theme:
            _ = await loadThemePlaylists(forceRefresh: false)
        }
    }

    /// 加载灵感歌单「精选」分页，使用 `defer` 严格释放 `inFlightCurationLoadMoreKeys` 防取消泄漏。
    @discardableResult
    public func loadTopSpecialPlaylistsPage(
        categoryId: Int,
        sort: InspirationPlaylistSort,
        loadMore: Bool,
        forceRefresh: Bool = false
    ) async -> DiscoverPagedPlaylistSnapshot {
        let cacheKey = "\(categoryId)_\(sort.rawValue)"
        let existing = topSpecialSnapshots[cacheKey]
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        if !loadMore && !forceRefresh,
           let existing,
           existing.isFresh(ttlMs: Self.curationCacheTtlMs, nowMs: nowMs),
           !existing.items.isEmpty {
            applySpecialSnapshotIfActive(existing, categoryId: categoryId, sort: sort)
            return existing
        }

        let lockKey = "special_\(cacheKey)"
        if loadMore {
            guard let existing, existing.hasMore else {
                return existing ?? DiscoverPagedPlaylistSnapshot()
            }
            guard !inFlightCurationLoadMoreKeys.contains(lockKey) else {
                return existing
            }
            inFlightCurationLoadMoreKeys.insert(lockKey)
            curationPlaylistsLoadingMore = true
            curationPlaylistsLoadMoreFailed = false
        } else {
            if let existing, !existing.items.isEmpty, !forceRefresh {
                applySpecialSnapshotIfActive(existing, categoryId: categoryId, sort: sort)
            } else {
                curationPlaylistsLoading = true
                curationPlaylistsFailed = false
                curationPlaylistsLoadMoreFailed = false
            }
        }

        defer {
            if loadMore {
                inFlightCurationLoadMoreKeys.remove(lockKey)
                curationPlaylistsLoadingMore = false
            } else {
                curationPlaylistsLoading = false
            }
        }

        let targetPage = (loadMore && existing != nil) ? (existing!.loadedPage + 1) : 1
        let sessionTok = (loadMore && existing != nil) ? existing!.sessionToken : ""
        let prefChannel = (loadMore && existing != nil) ? existing!.sourceChannel : ""

        let resp: CurationPlaylistPage
        do {
            resp = try await kugouClient.curationAndRadio.fetchTopSpecialPlaylistsPage(
                categoryId: categoryId,
                sort: sort.rawValue,
                page: targetPage,
                pageSize: 30,
                sessionToken: sessionTok,
                preferredChannel: prefChannel
            )
        } catch {
            resp = CurationPlaylistPage(page: targetPage, failed: true)
        }

        let merged = mergePlaylistSnapshot(existing: existing, pageResp: resp, isAppend: loadMore)
        if !merged.items.isEmpty && !merged.failed {
            topSpecialSnapshots[cacheKey] = merged
        }
        applySpecialSnapshotIfActive(merged, categoryId: categoryId, sort: sort)
        return merged
    }

    public func loadThemePlaylists(forceRefresh: Bool = false) async -> [ThemePlaylistItem] {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if !forceRefresh,
           !themePlaylists.isEmpty,
           themePlaylistsCachedAtMs > 0,
           (nowMs - themePlaylistsCachedAtMs) < Self.curationCacheTtlMs {
            return themePlaylists
        }
        curationPlaylistsLoading = true
        defer { curationPlaylistsLoading = false }
        let fetched = (try? await kugouClient.curationAndRadio.fetchThemePlaylists()) ?? []
        if !fetched.isEmpty {
            themePlaylists = fetched
            themePlaylistsCachedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
            curationPlaylistsFailed = false
        } else if themePlaylists.isEmpty {
            curationPlaylistsFailed = true
        }
        return themePlaylists
    }

    public func loadThemePlaylistSongs(themeId: String, forceRefresh: Bool = false) async -> [Song] {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if !forceRefresh,
           let cached = themeSongsCache[themeId],
           !cached.songs.isEmpty,
           (nowMs - cached.cachedAtMs) < Self.curationCacheTtlMs {
            return cached.songs
        }
        let fetched = (try? await kugouClient.curationAndRadio.fetchThemePlaylistSongs(themeId: themeId)) ?? []
        if !fetched.isEmpty {
            themeSongsCache[themeId] = (fetched, Int64(Date().timeIntervalSince1970 * 1000))
        }
        return fetched
    }

    /// 加载灵感歌单「音效」分栏无限分页，严格使用 `defer` 释放分页锁。
    @discardableResult
    public func loadSoundEffectPlaylistsPage(
        loadMore: Bool,
        forceRefresh: Bool = false
    ) async -> DiscoverPagedPlaylistSnapshot {
        let existing = soundEffectSnapshot
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if !loadMore && !forceRefresh,
           let existing,
           existing.isFresh(ttlMs: Self.curationCacheTtlMs, nowMs: nowMs),
           !existing.items.isEmpty {
            applyEffectSnapshot(existing)
            return existing
        }

        let lockKey = "effect_sound"
        if loadMore {
            guard let existing, existing.hasMore else {
                return existing ?? DiscoverPagedPlaylistSnapshot()
            }
            guard !inFlightCurationLoadMoreKeys.contains(lockKey) else {
                return existing
            }
            inFlightCurationLoadMoreKeys.insert(lockKey)
            effectPlaylistsLoadingMore = true
        } else {
            effectPlaylistsLoading = true
            effectPlaylistsFailed = false
        }

        defer {
            if loadMore {
                inFlightCurationLoadMoreKeys.remove(lockKey)
                effectPlaylistsLoadingMore = false
            } else {
                effectPlaylistsLoading = false
            }
        }

        let targetPage = (loadMore && existing != nil) ? (existing!.loadedPage + 1) : 1
        let resp: CurationPlaylistPage
        do {
            resp = try await kugouClient.curationAndRadio.fetchSoundEffectPlaylistsPage(page: targetPage, pageSize: 30)
        } catch {
            resp = CurationPlaylistPage(page: targetPage, failed: true)
        }

        let merged = mergePlaylistSnapshot(existing: existing, pageResp: resp, isAppend: loadMore)
        if !merged.items.isEmpty && !merged.failed {
            soundEffectSnapshot = merged
        }
        applyEffectSnapshot(merged)
        return merged
    }

    public func loadSceneCategories(forceRefresh: Bool = false) async -> [SceneCategoryItem] {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if !forceRefresh,
           !sceneCategories.isEmpty,
           sceneCategoriesCachedAtMs > 0,
           (nowMs - sceneCategoriesCachedAtMs) < Self.curationTagsTtlMs {
            return sceneCategories
        }
        let fetched = (try? await kugouClient.curationAndRadio.fetchSceneRankCategories()) ?? []
        if !fetched.isEmpty {
            let ordered = DiscoverFormatters.sortSceneCategoriesForTimeOfDay(fetched)
            sceneCategories = ordered
            sceneCategoriesCachedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
            if selectedSceneId.isEmpty, let first = ordered.first {
                selectedSceneId = first.id
            }
        }
        return sceneCategories
    }

    public func selectSceneCategory(_ sceneId: String) async {
        selectedSceneId = sceneId
        selectedSceneSubTagId = 0
        curationScenesFailed = false
        curationScenesLoadMoreFailed = false

        let sceneTitle = sceneCategories.first(where: { $0.id == sceneId })?.name ?? ""
        let catalog = await loadSceneSubTagCatalog(sceneId: sceneId, sceneTitle: sceneTitle, forceRefresh: false)
        if selectedSceneId == sceneId {
            sceneSubTags = catalog.subTags
            sceneHasOfficialAllPool = !catalog.officialAllTagIds.isEmpty
        }
        _ = await loadScenePlaylistsPage(
            sceneId: sceneId,
            sceneTitle: sceneTitle,
            tagId: 0,
            loadMore: false,
            forceRefresh: false
        )
    }

    public func selectSceneSubTag(_ tagId: Int) async {
        selectedSceneSubTagId = tagId
        curationScenesFailed = false
        curationScenesLoadMoreFailed = false
        let sceneTitle = activeSceneCategory?.name ?? ""
        _ = await loadScenePlaylistsPage(
            sceneId: selectedSceneId,
            sceneTitle: sceneTitle,
            tagId: tagId,
            loadMore: false,
            forceRefresh: false
        )
    }

    /// 0ms 本地瞬时重排场景歌单（零网络请求）。
    public func selectSceneSort(_ sort: InspirationSceneSort) {
        selectedSceneSort = sort
    }

    public func loadSceneSubTagCatalog(
        sceneId: String,
        sceneTitle: String = "",
        forceRefresh: Bool = false
    ) async -> SceneSubTagCatalog {
        guard !sceneId.isEmpty else { return SceneSubTagCatalog() }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if !forceRefresh,
           let cached = sceneSubTagCatalogCache[sceneId],
           (nowMs - cached.cachedAtMs) < Self.curationTagsTtlMs,
           (!cached.catalog.subTags.isEmpty || !cached.catalog.officialAllTagIds.isEmpty) {
            return cached.catalog
        }
        let fetched = (try? await kugouClient.curationAndRadio.fetchSceneRankSubTagCatalog(
            sceneId: sceneId,
            sceneTitle: sceneTitle,
            forceRefresh: forceRefresh
        )) ?? SceneSubTagCatalog()
        if !fetched.subTags.isEmpty || !fetched.officialAllTagIds.isEmpty {
            sceneSubTagCatalogCache[sceneId] = (fetched, Int64(Date().timeIntervalSince1970 * 1000))
        }
        return fetched
    }

    /// 场景歌单多分组游标分页，共享 `(sceneId, tagId)` 缓存池，严格使用 `defer` 释放分页锁防取消泄漏。
    @discardableResult
    public func loadScenePlaylistsPage(
        sceneId: String,
        sceneTitle: String = "",
        tagId: Int = 0,
        loadMore: Bool,
        forceRefresh: Bool = false
    ) async -> DiscoverPagedScenePoolSnapshot {
        guard !sceneId.isEmpty else { return DiscoverPagedScenePoolSnapshot() }
        let poolKey = "\(sceneId)_\(tagId)"
        let existing = scenePoolSnapshots[poolKey]
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        if !loadMore && !forceRefresh,
           let existing,
           existing.isFresh(ttlMs: Self.curationCacheTtlMs, nowMs: nowMs),
           !existing.entries.isEmpty {
            applySceneSnapshotIfActive(existing, sceneId: sceneId, tagId: tagId)
            return existing
        }

        let lockKey = "scene_\(poolKey)"
        if loadMore {
            guard let existing, existing.hasMore else {
                return existing ?? DiscoverPagedScenePoolSnapshot()
            }
            guard !inFlightCurationLoadMoreKeys.contains(lockKey) else {
                return existing
            }
            inFlightCurationLoadMoreKeys.insert(lockKey)
            curationScenesLoadingMore = true
            curationScenesLoadMoreFailed = false
        } else {
            curationScenesLoading = true
            curationScenesFailed = false
            curationScenesLoadMoreFailed = false
        }

        defer {
            if loadMore {
                inFlightCurationLoadMoreKeys.remove(lockKey)
                curationScenesLoadingMore = false
            } else {
                curationScenesLoading = false
            }
        }

        let catalog = await loadSceneSubTagCatalog(sceneId: sceneId, sceneTitle: sceneTitle, forceRefresh: false)
        var accEntries = (loadMore && existing != nil) ? existing!.entries : []
        var seenIds = Set(accEntries.map(\.playlist.id))
        var groupPages: [Int: Int]? = (loadMore && existing != nil) ? existing!.remainingGroupPages : nil
        var cursor = (loadMore && existing != nil) ? existing!.nextGroupCursor : 0
        var hasMore = true
        var noNewStreak = (loadMore && existing != nil) ? existing!.consecutiveNoNew : 0
        var failed = false

        let maxRounds = loadMore ? 3 : 1
        var round = 0
        while round < maxRounds && hasMore {
            round += 1
            if Task.isCancelled { break }
            let pageResp: ScenePlaylistPage
            do {
                pageResp = try await kugouClient.curationAndRadio.fetchSceneRankPlaylistsPage(
                    sceneId: sceneId,
                    sceneTitle: sceneTitle,
                    tagId: tagId,
                    catalogOverride: catalog,
                    remainingGroupPages: groupPages,
                    nextGroupCursor: cursor,
                    orderBase: accEntries.count
                )
            } catch {
                pageResp = ScenePlaylistPage(failed: true)
            }

            if pageResp.failed {
                failed = true
                break
            }
            let added = pageResp.entries.filter { seenIds.insert($0.playlist.id).inserted }
            if !added.isEmpty {
                accEntries.append(contentsOf: added)
                noNewStreak = 0
            } else {
                noNewStreak += 1
            }
            groupPages = pageResp.remainingGroupPages
            cursor = pageResp.nextGroupCursor
            hasMore = pageResp.hasMore && noNewStreak < 3
            if !added.isEmpty { break }
        }

        let snapshot: DiscoverPagedScenePoolSnapshot
        if failed && !accEntries.isEmpty {
            var copy = existing ?? DiscoverPagedScenePoolSnapshot(entries: accEntries)
            copy.failed = true
            snapshot = copy
        } else if failed {
            snapshot = DiscoverPagedScenePoolSnapshot(failed: true)
        } else {
            snapshot = DiscoverPagedScenePoolSnapshot(
                entries: accEntries,
                remainingGroupPages: groupPages ?? [:],
                nextGroupCursor: cursor,
                hasMore: hasMore,
                cachedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
                failed: false,
                consecutiveNoNew: noNewStreak
            )
        }

        if !snapshot.entries.isEmpty && !snapshot.failed {
            scenePoolSnapshots[poolKey] = snapshot
        }
        applySceneSnapshotIfActive(snapshot, sceneId: sceneId, tagId: tagId)
        return snapshot
    }

    private func mergePlaylistSnapshot(
        existing: DiscoverPagedPlaylistSnapshot?,
        pageResp: CurationPlaylistPage,
        isAppend: Bool
    ) -> DiscoverPagedPlaylistSnapshot {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if !isAppend || existing == nil {
            if pageResp.failed {
                if var prev = existing {
                    prev.failed = true
                    return prev
                }
                return DiscoverPagedPlaylistSnapshot(failed: true)
            }
            return DiscoverPagedPlaylistSnapshot(
                items: pageResp.items,
                loadedPage: max(1, pageResp.page),
                hasMore: pageResp.hasMore,
                totalCount: max(pageResp.totalCount, pageResp.hasMore ? 0 : pageResp.items.count),
                sessionToken: pageResp.sessionToken,
                sourceChannel: pageResp.sourceChannel,
                cachedAtMs: nowMs,
                failed: false,
                consecutiveNoNew: 0
            )
        }

        let base = existing!
        if pageResp.failed {
            var copy = base
            copy.failed = true
            return copy
        }

        var seen = Set(base.items.map(\.id))
        let added = pageResp.items.filter { seen.insert($0.id).inserted }
        let merged = added.isEmpty ? base.items : (base.items + added)
        let noNewStreak = added.isEmpty ? (base.consecutiveNoNew + 1) : 0
        let effectiveHasMore = pageResp.hasMore && noNewStreak < 2
        let rawTotal = max(base.totalCount, pageResp.totalCount)
        let effectiveTotal = (!effectiveHasMore && !merged.isEmpty) ? merged.count : rawTotal

        return DiscoverPagedPlaylistSnapshot(
            items: merged,
            loadedPage: max(pageResp.page, base.loadedPage + 1),
            hasMore: effectiveHasMore,
            totalCount: effectiveTotal,
            sessionToken: pageResp.sessionToken.isEmpty ? base.sessionToken : pageResp.sessionToken,
            sourceChannel: pageResp.sourceChannel.isEmpty ? base.sourceChannel : pageResp.sourceChannel,
            cachedAtMs: nowMs,
            failed: false,
            consecutiveNoNew: noNewStreak
        )
    }

    private func applySpecialSnapshotIfActive(
        _ snapshot: DiscoverPagedPlaylistSnapshot,
        categoryId: Int,
        sort: InspirationPlaylistSort
    ) {
        if categoryId == 0 && sort == .hottest && specialPlaylists.isEmpty && !snapshot.items.isEmpty {
            specialPlaylists = snapshot.items
            specialHasMore = snapshot.hasMore
            specialTotalCount = snapshot.totalCount
        }
        guard featuredSubMode == .special,
              selectedPlaylistTagId == categoryId,
              selectedPlaylistSort == sort else {
            return
        }
        specialPlaylists = snapshot.items
        specialHasMore = snapshot.hasMore
        specialTotalCount = snapshot.totalCount
        curationPlaylistsFailed = snapshot.failed && snapshot.items.isEmpty
        curationPlaylistsLoadMoreFailed = snapshot.failed && !snapshot.items.isEmpty
    }

    private func applyEffectSnapshot(_ snapshot: DiscoverPagedPlaylistSnapshot) {
        effectPlaylists = snapshot.items
        effectHasMore = snapshot.hasMore
        effectTotalCount = snapshot.totalCount
        effectPlaylistsFailed = snapshot.failed && snapshot.items.isEmpty
    }

    private func applySceneSnapshotIfActive(
        _ snapshot: DiscoverPagedScenePoolSnapshot,
        sceneId: String,
        tagId: Int
    ) {
        guard selectedSceneId == sceneId, selectedSceneSubTagId == tagId else { return }
        sceneRawEntries = snapshot.entries
        sceneHasMore = snapshot.hasMore
        curationScenesFailed = snapshot.failed && snapshot.entries.isEmpty
        curationScenesLoadMoreFailed = snapshot.failed && !snapshot.entries.isEmpty
    }

    private func sliceCyclicBatch<T>(items: [T], batchSize: Int, batchIndex: Int) -> [T] {
        guard !items.isEmpty, batchSize > 0 else { return [] }
        if items.count <= batchSize { return items }
        let start = (max(0, batchIndex) * batchSize) % items.count
        return (0 ..< batchSize).map { offset in
            items[(start + offset) % items.count]
        }
    }

    // MARK: - 4. Radio Square (8 Categories · 70 Stations)

    public func loadRadioCatalog(forceRefresh: Bool = false) async {
        if !forceRefresh && fmChannels.contains(where: { !$0.coverUrl.isEmpty }) {
            return
        }
        let sections = await kugouClient.curationAndRadio.fetchRadioCategorySections()
        guard !sections.isEmpty else { return }
        radioSections = sections
        fmChannels = sections.flatMap(\.channels)
    }

    public func cachedRadioSongs(channelId: String) -> [Song] {
        radioSongsCache[channelId] ?? []
    }

    @discardableResult
    public func loadRadioStationSongs(
        channelId: String,
        size: Int = 20,
        forceNextBatch: Bool = false,
        append: Bool = false
    ) async -> [Song] {
        radioStationGeneration &+= 1
        let reqGen = radioStationGeneration
        selectedRadioStationId = channelId

        if !forceNextBatch && !append, let cached = radioSongsCache[channelId], !cached.isEmpty {
            radioStationSongs = cached
            radioStationLoading = false
            return cached
        }

        if append {
            radioStationAppending = true
        } else {
            radioStationLoading = true
        }
        defer {
            if radioStationGeneration == reqGen {
                radioStationLoading = false
                radioStationAppending = false
            }
        }

        let exclude = append ? radioStationSongs : (forceNextBatch ? (radioSongsCache[channelId] ?? []) : [])
        let fetched = (try? await kugouClient.curationAndRadio.fetchFmSongs(
            channelId: channelId,
            size: size,
            forceNextBatch: forceNextBatch || append,
            excludeSongs: exclude
        )) ?? []

        guard radioStationGeneration == reqGen else { return radioStationSongs }

        if append {
            var seen = Set(radioStationSongs.map { PersonalTasteProfileRepository.normalizeSongKey($0) })
            let uniqueNew = fetched.filter { seen.insert(PersonalTasteProfileRepository.normalizeSongKey($0)).inserted }
            let merged = radioStationSongs + uniqueNew
            radioStationSongs = merged
            if !merged.isEmpty {
                radioSongsCache[channelId] = merged
            }
            if !uniqueNew.isEmpty {
                showToast("已追加 \(uniqueNew.count) 首「\(currentRadioStation.name)」新曲")
            }
            return merged
        } else {
            if !fetched.isEmpty {
                radioStationSongs = fetched
                radioSongsCache[channelId] = fetched
            }
            return fetched
        }
    }

    /// 点击电台卡片即刻拉流起播并提示加载态。
    public func fetchAndPlayRadioStation(_ channel: FmChannel) async -> [Song] {
        loadingRadioStationId = channel.id
        defer {
            if loadingRadioStationId == channel.id {
                loadingRadioStationId = nil
            }
        }
        let songs = await loadRadioStationSongs(
            channelId: channel.id,
            size: 20,
            forceNextBatch: false,
            append: false
        )
        return songs
    }

    // MARK: - 5. Official 65 Top Ranks (5 Categories + 6-Year Archive + Trends + Unlimited Paging)

    public func loadRankList(forceRefresh: Bool = false) async {
        if !forceRefresh && !ranks.isEmpty { return }
        let fetched = (try? await kugouClient.discoverAndRank.fetchRankList()) ?? []
        if !fetched.isEmpty {
            ranks = fetched
            persistLocalSwrCache(userId: accountState.currentId)
        }
    }

    public func cachedRankSongs(rankId: Int, volId: Int? = nil) -> [Song] {
        if let volId, volId > 0 {
            return rankVolumeSongsCache["\(rankId)_\(volId)"] ?? []
        }
        return rankSongsCache[rankId] ?? []
    }

    public func cachedRankTrends(rankId: Int, volId: Int = 0) -> [String: RankSongTrend] {
        rankTrendsCache["\(rankId)_\(max(0, volId))"] ?? [:]
    }

    public func loadRankVolumes(rankId: Int, apiRankType: Int = 1) async -> [RankVolumeYearGroup] {
        if let cached = rankVolumesCache[rankId], !cached.isEmpty {
            return cached
        }
        let fetched = (try? await kugouClient.discoverAndRank.fetchRankVolumes(
            rankId: rankId,
            apiRankType: max(1, apiRankType)
        )) ?? []
        if !fetched.isEmpty {
            rankVolumesCache[rankId] = fetched
        }
        return fetched
    }

    /// 单页加载榜单曲目（支持榜单详情无上限增量分页与排名趋势同步）。
    public func loadRankSongsPage(
        rankId: Int,
        page: Int,
        pageSize: Int = 100,
        volId: Int? = nil,
        apiRankType: Int = 1
    ) async -> (songs: [Song], trends: [String: RankSongTrend], hasMore: Bool) {
        let fetched = (try? await kugouClient.discoverAndRank.fetchRankSongs(
            rankId: rankId,
            page: page,
            pageSize: pageSize,
            volId: volId,
            apiRankType: apiRankType
        )) ?? []
        let trends = await kugouClient.discoverAndRank.cachedRankSongTrends(
            rankId: rankId,
            volId: volId ?? 0
        )
        let trendKey = "\(rankId)_\(max(0, volId ?? 0))"
        rankTrendsCache[trendKey] = trends

        if page == 1 && !fetched.isEmpty {
            if let volId, volId > 0 {
                rankVolumeSongsCache["\(rankId)_\(volId)"] = fetched
            } else if (rankSongsCache[rankId]?.count ?? 0) <= fetched.count {
                rankSongsCache[rankId] = fetched
            }
        }
        let hasMore = fetched.count >= min(pageSize, 25)
        return (fetched, trends, hasMore)
    }

    /// 快捷全量拉取榜单前 N 首（供首页榜单卡一键播榜使用）。
    public func loadRankSongsForPlayback(
        rankId: Int,
        volId: Int? = nil,
        apiRankType: Int = 1,
        forceRefresh: Bool = false
    ) async -> [Song] {
        if !forceRefresh {
            let cached = cachedRankSongs(rankId: rankId, volId: volId)
            if !cached.isEmpty { return cached }
        }
        let songs = (try? await kugouClient.discoverAndRank.fetchRankSongsAll(
            rankId: rankId,
            maxSongs: 200,
            pageSize: 100,
            volId: volId,
            apiRankType: apiRankType
        )) ?? []
        let trends = await kugouClient.discoverAndRank.cachedRankSongTrends(rankId: rankId, volId: volId ?? 0)
        rankTrendsCache["\(rankId)_\(max(0, volId ?? 0))"] = trends
        if !songs.isEmpty {
            if let volId, volId > 0 {
                rankVolumeSongsCache["\(rankId)_\(volId)"] = songs
            } else {
                rankSongsCache[rankId] = songs
            }
        }
        return songs
    }

    // MARK: - 6. New Song Express (4 Languages + Sticky Date Timeline Collapse/Expand)

    public func selectNewSongLanguage(
        _ language: NewSongLanguage,
        forceRefresh: Bool = false
    ) async {
        selectedNewSongLanguage = language
        collapsedNewSongDateKeys.removeAll()
        newSongGeneration &+= 1
        let reqGen = newSongGeneration

        if (!forceRefresh || isUITestPreviewSeeded), let cached = newSongCache[language], !cached.isEmpty {
            currentNewSongs = cached
            currentNewSongGroups = KugouDiscoverAndRankRepository.groupNewSongsByPublishDate(cached)
            newSongsLoading = false
            return
        }

        if newSongCache[language]?.isEmpty ?? true {
            currentNewSongs = []
            currentNewSongGroups = []
        }
        newSongsLoading = true
        defer {
            if newSongGeneration == reqGen {
                newSongsLoading = false
            }
        }

        let fetched = (try? await kugouClient.discoverAndRank.fetchNewSongExpress(
            language: language,
            size: 100,
            page: 1
        )) ?? []
        guard newSongGeneration == reqGen else { return }
        if !fetched.isEmpty {
            newSongCache[language] = fetched
            currentNewSongs = fetched
            currentNewSongGroups = KugouDiscoverAndRankRepository.groupNewSongsByPublishDate(fetched)
            if language == .chinese {
                persistLocalSwrCache(userId: accountState.currentId)
            }
        }
    }

    public func toggleNewSongDateCollapsed(_ dateKey: String) {
        if collapsedNewSongDateKeys.contains(dateKey) {
            collapsedNewSongDateKeys.remove(dateKey)
        } else {
            collapsedNewSongDateKeys.insert(dateKey)
        }
    }

    public func setAllNewSongDatesCollapsed(_ collapsed: Bool) {
        if collapsed {
            collapsedNewSongDateKeys = Set(currentNewSongGroups.map(\.key))
        } else {
            collapsedNewSongDateKeys.removeAll()
        }
    }

    public var areAllNewSongDatesCollapsed: Bool {
        !currentNewSongGroups.isEmpty && currentNewSongGroups.allSatisfy { collapsedNewSongDateKeys.contains($0.key) }
    }

    // MARK: - UI Test Offline Preview Seeding

    /// 为 `-BreezeUITestMode` 离线截图与 UI 测试注入全模块中文演示数据，并锁定 `bootstrapIfNeeded()` 避免空网络覆写。
    public func seedUITestPreviewData(coverURLs: [String]) {
        func cover(at index: Int) -> String {
            guard !coverURLs.isEmpty else { return "" }
            return coverURLs[index % coverURLs.count]
        }

        let now = Date()
        let cal = DiscoverFormatters.chinaCalendar()
        let todayStr = DiscoverFormatters.todayIsoDate(now: now)
        let yesterdayStr = DiscoverFormatters.todayIsoDate(now: cal.date(byAdding: .day, value: -1, to: now) ?? now)
        let twoDaysAgoStr = DiscoverFormatters.todayIsoDate(now: cal.date(byAdding: .day, value: -2, to: now) ?? now)
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)

        isUITestPreviewSeeded = true
        hasBootstrapped = true
        isInitialLoading = false
        isRefreshing = false
        dailyRefreshing = false
        personalFmRefreshing = false
        personalFmRefilling = false
        newSongsLoading = false
        curationPlaylistsLoading = false
        curationScenesLoading = false
        errorMessage = nil

        // 1. 每日推荐（6 首，不同封面）
        let seededDaily: [Song] = [
            Song(
                id: "uitest_daily_1",
                hash: "UITESTDAILY0001",
                title: "稻香",
                artist: "周杰伦",
                album: "魔杰座",
                coverUrl: cover(at: 0),
                durationMs: 223_000,
                isLossless: true,
                isHiRes: true,
                publishDate: todayStr,
                language: "国语"
            ),
            Song(
                id: "uitest_daily_2",
                hash: "UITESTDAILY0002",
                title: "晴天",
                artist: "周杰伦",
                album: "叶惠美",
                coverUrl: cover(at: 1),
                durationMs: 269_000,
                isLossless: true,
                publishDate: todayStr,
                language: "国语"
            ),
            Song(
                id: "uitest_daily_3",
                hash: "UITESTDAILY0003",
                title: "富士山下",
                artist: "陈奕迅",
                album: "What's Going On...?",
                coverUrl: cover(at: 2),
                durationMs: 259_000,
                isLossless: true,
                isHiRes: true,
                publishDate: yesterdayStr,
                language: "粤语"
            ),
            Song(
                id: "uitest_daily_4",
                hash: "UITESTDAILY0004",
                title: "蓝莲花",
                artist: "许巍",
                album: "时光·漫步",
                coverUrl: cover(at: 3),
                durationMs: 271_000,
                isLossless: true,
                publishDate: yesterdayStr,
                language: "国语"
            ),
            Song(
                id: "uitest_daily_5",
                hash: "UITESTDAILY0005",
                title: "晚风告白",
                artist: "星予",
                album: "暮色微风",
                coverUrl: cover(at: 4),
                durationMs: 214_000,
                isLossless: true,
                isHiRes: true,
                publishDate: twoDaysAgoStr,
                language: "国语"
            ),
            Song(
                id: "uitest_daily_6",
                hash: "UITESTDAILY0006",
                title: "起风了",
                artist: "买辣椒也用券",
                album: "起风了",
                coverUrl: cover(at: 5),
                durationMs: 325_000,
                isLossless: true,
                publishDate: twoDaysAgoStr,
                language: "国语"
            )
        ]
        rawTodayDailySongs = seededDaily
        dailyRecommendSongs = seededDaily
        dailyFilteredOutCount = 0
        let threeDaysAgoStr = DiscoverFormatters.todayIsoDate(now: cal.date(byAdding: .day, value: -3, to: now) ?? now)
        dailyHistoryEntries = [
            DailyHistoryEntry(historyName: "uitest_hist_1", dateLabel: yesterdayStr, displayTitle: "昨日精选"),
            DailyHistoryEntry(historyName: "uitest_hist_2", dateLabel: twoDaysAgoStr, displayTitle: "前日精选"),
            DailyHistoryEntry(historyName: "uitest_hist_3", dateLabel: threeDaysAgoStr, displayTitle: "三日前精选")
        ]

        // 2. 猜你喜欢（4 首，带可解释推荐理由与封面）
        let seededFmCards: [RecommendedSongCard] = [
            RecommendedSongCard(
                id: "uitest_fm_1",
                song: Song(
                    id: "uitest_fm_song_1",
                    hash: "UITESTFM0001",
                    title: "夜曲",
                    artist: "周杰伦",
                    album: "十一月的萧邦",
                    coverUrl: cover(at: 1),
                    durationMs: 226_000,
                    isLossless: true,
                    isHiRes: true,
                    language: "国语"
                ),
                mode: .balanced,
                reason: RecommendationReason(
                    label: "常听歌手",
                    category: .habitualArtist,
                    detail: "根据近期常听华语流行偏爱推荐"
                ),
                score: 0.96,
                sourceLabel: "多路融合"
            ),
            RecommendedSongCard(
                id: "uitest_fm_2",
                song: Song(
                    id: "uitest_fm_song_2",
                    hash: "UITESTFM0002",
                    title: "岁月神偷",
                    artist: "金玟岐",
                    album: "完美世界",
                    coverUrl: cover(at: 3),
                    durationMs: 218_000,
                    isLossless: true,
                    language: "国语"
                ),
                mode: .balanced,
                reason: RecommendationReason(
                    label: "相似旋律",
                    category: .similarMelody,
                    detail: "温暖钢琴声线贴合晚间听感"
                ),
                score: 0.92,
                sourceLabel: "旋律召回"
            ),
            RecommendedSongCard(
                id: "uitest_fm_3",
                song: Song(
                    id: "uitest_fm_song_3",
                    hash: "UITESTFM0003",
                    title: "喜欢你",
                    artist: "Beyond",
                    album: "秘密警察",
                    coverUrl: cover(at: 5),
                    durationMs: 274_000,
                    isLossless: true,
                    isHiRes: true,
                    language: "粤语"
                ),
                mode: .balanced,
                reason: RecommendationReason(
                    label: "偏爱粤语",
                    category: .boostedLanguage,
                    detail: "经典粤语摇滚高口碑精选"
                ),
                score: 0.89,
                sourceLabel: "语种偏好"
            ),
            RecommendedSongCard(
                id: "uitest_fm_4",
                song: Song(
                    id: "uitest_fm_song_4",
                    hash: "UITESTFM0004",
                    title: "霓虹甜心",
                    artist: "马赛克乐队",
                    album: "劲歌热舞",
                    coverUrl: cover(at: 2),
                    durationMs: 243_000,
                    isLossless: true,
                    language: "国语"
                ),
                mode: .balanced,
                reason: RecommendationReason(
                    label: "轻快发现",
                    category: .discoveryNovelty,
                    detail: "复古合成器浪漫节拍尝鲜"
                ),
                score: 0.86,
                sourceLabel: "风格探索"
            )
        ]
        fmMode = .balanced
        autoRefillEnabled = true
        personalFmCards = seededFmCards
        personalFmIndex = 0

        // 3. 新歌速递（全部 4 语种缓存，华语 9 首含发布日期及 Hi-Res / SQ 标签）
        let chineseNewSongs: [Song] = [
            Song(id: "uitest_ns_zh_1", hash: "UITESTNSZH01", title: "落日微风", artist: "林俊杰", album: "微风序曲", coverUrl: cover(at: 0), durationMs: 242_000, isLossless: true, isHiRes: true, publishDate: todayStr, language: "国语"),
            Song(id: "uitest_ns_zh_2", hash: "UITESTNSZH02", title: "晴空来信", artist: "毛不易", album: "平淡日子里的光", coverUrl: cover(at: 1), durationMs: 256_000, isLossless: true, publishDate: todayStr, language: "国语"),
            Song(id: "uitest_ns_zh_3", hash: "UITESTNSZH03", title: "海岸线回响", artist: "周深", album: "深蓝纪", coverUrl: cover(at: 2), durationMs: 231_000, isLossless: true, isHiRes: true, publishDate: todayStr, language: "国语"),
            Song(id: "uitest_ns_zh_4", hash: "UITESTNSZH04", title: "星河漫游指南", artist: "G.E.M.邓紫棋", album: "启示星辰", coverUrl: cover(at: 3), durationMs: 219_000, isLossless: true, isHiRes: true, publishDate: yesterdayStr, language: "国语"),
            Song(id: "uitest_ns_zh_5", hash: "UITESTNSZH05", title: "暮色电台", artist: "告五人", album: "带你飞向日落", coverUrl: cover(at: 4), durationMs: 248_000, isLossless: true, publishDate: yesterdayStr, language: "国语"),
            Song(id: "uitest_ns_zh_6", hash: "UITESTNSZH06", title: "微光飞行", artist: "许嵩", album: "呼吸之野", coverUrl: cover(at: 5), durationMs: 237_000, isLossless: true, publishDate: yesterdayStr, language: "国语"),
            Song(id: "uitest_ns_zh_7", hash: "UITESTNSZH07", title: "盛夏未眠", artist: "郭顶", album: "飞行器的执行周期", coverUrl: cover(at: 0), durationMs: 263_000, isLossless: true, isHiRes: true, publishDate: twoDaysAgoStr, language: "国语"),
            Song(id: "uitest_ns_zh_8", hash: "UITESTNSZH08", title: "云端情书", artist: "袁娅维", album: "月亮忘记了", coverUrl: cover(at: 2), durationMs: 228_000, isLossless: true, publishDate: twoDaysAgoStr, language: "国语"),
            Song(id: "uitest_ns_zh_9", hash: "UITESTNSZH09", title: "晚安城市", artist: "房东的猫", album: "柔软岁月", coverUrl: cover(at: 4), durationMs: 245_000, isLossless: true, publishDate: twoDaysAgoStr, language: "国语")
        ]
        let westernNewSongs: [Song] = [
            Song(id: "uitest_ns_en_1", hash: "UITESTNSEN01", title: "Midnight Skyline", artist: "Aurora Lane", album: "Blue Horizon", coverUrl: cover(at: 2), durationMs: 215_000, isLossless: true, isHiRes: true, publishDate: todayStr, language: "英语"),
            Song(id: "uitest_ns_en_2", hash: "UITESTNSEN02", title: "Neon Horizon", artist: "The Velvet Tide", album: "Afterglow", coverUrl: cover(at: 3), durationMs: 232_000, isLossless: true, publishDate: todayStr, language: "英语"),
            Song(id: "uitest_ns_en_3", hash: "UITESTNSEN03", title: "Velvet Echoes", artist: "Claire Vance", album: "Paper Planes", coverUrl: cover(at: 4), durationMs: 204_000, isLossless: true, isHiRes: true, publishDate: todayStr, language: "英语"),
            Song(id: "uitest_ns_en_4", hash: "UITESTNSEN04", title: "Golden Hour Drift", artist: "Lucas Reid", album: "Sunset Tape", coverUrl: cover(at: 5), durationMs: 229_000, isLossless: true, publishDate: yesterdayStr, language: "英语"),
            Song(id: "uitest_ns_en_5", hash: "UITESTNSEN05", title: "Silver Rain", artist: "Nora Ellis", album: "Quiet Hours", coverUrl: cover(at: 0), durationMs: 241_000, isLossless: true, isHiRes: true, publishDate: yesterdayStr, language: "英语"),
            Song(id: "uitest_ns_en_6", hash: "UITESTNSEN06", title: "Coastal Lights", artist: "Owen Brooks", album: "Northern Breeze", coverUrl: cover(at: 1), durationMs: 218_000, isLossless: true, publishDate: twoDaysAgoStr, language: "英语")
        ]
        let jpkrNewSongs: [Song] = [
            Song(id: "uitest_ns_jk_1", hash: "UITESTNSJK01", title: "星降る夜に", artist: "蒼井ミナ", album: "夜空の約束", coverUrl: cover(at: 3), durationMs: 236_000, isLossless: true, isHiRes: true, publishDate: todayStr, language: "日语"),
            Song(id: "uitest_ns_jk_2", hash: "UITESTNSJK02", title: "潮風のメロディ", artist: "春日ハル", album: "青い季節", coverUrl: cover(at: 4), durationMs: 222_000, isLossless: true, publishDate: todayStr, language: "日语"),
            Song(id: "uitest_ns_jk_3", hash: "UITESTNSJK03", title: "밤하늘 산책", artist: "서하늘", album: "별빛 기록", coverUrl: cover(at: 5), durationMs: 214_000, isLossless: true, isHiRes: true, publishDate: todayStr, language: "韩语"),
            Song(id: "uitest_ns_jk_4", hash: "UITESTNSJK04", title: "透明な季節", artist: "結城レン", album: "風の手紙", coverUrl: cover(at: 0), durationMs: 248_000, isLossless: true, publishDate: yesterdayStr, language: "日语"),
            Song(id: "uitest_ns_jk_5", hash: "UITESTNSJK05", title: "파란 새벽", artist: "윤지우", album: "새벽의 온도", coverUrl: cover(at: 1), durationMs: 230_000, isLossless: true, isHiRes: true, publishDate: yesterdayStr, language: "韩语"),
            Song(id: "uitest_ns_jk_6", hash: "UITESTNSJK06", title: "光のパレード", artist: "星野ユイ", album: "Mirage", coverUrl: cover(at: 2), durationMs: 225_000, isLossless: true, publishDate: twoDaysAgoStr, language: "日语")
        ]
        let cantoneseNewSongs: [Song] = [
            Song(id: "uitest_ns_ct_1", hash: "UITESTNSCT01", title: "维港夜雨", artist: "陈奕迅", album: "海风集", coverUrl: cover(at: 5), durationMs: 251_000, isLossless: true, isHiRes: true, publishDate: todayStr, language: "粤语"),
            Song(id: "uitest_ns_ct_2", hash: "UITESTNSCT02", title: "海风细语", artist: "林家谦", album: "时光散步", coverUrl: cover(at: 0), durationMs: 229_000, isLossless: true, publishDate: todayStr, language: "粤语"),
            Song(id: "uitest_ns_ct_3", hash: "UITESTNSCT03", title: "铜锣湾月色", artist: "张敬轩", album: "城市夜航", coverUrl: cover(at: 1), durationMs: 244_000, isLossless: true, isHiRes: true, publishDate: todayStr, language: "粤语"),
            Song(id: "uitest_ns_ct_4", hash: "UITESTNSCT04", title: "旧日电影", artist: "岑宁儿", album: "光影漫记", coverUrl: cover(at: 2), durationMs: 235_000, isLossless: true, publishDate: yesterdayStr, language: "粤语"),
            Song(id: "uitest_ns_ct_5", hash: "UITESTNSCT05", title: "霓虹倒影", artist: "洪嘉豪", album: "午夜巴士", coverUrl: cover(at: 3), durationMs: 217_000, isLossless: true, isHiRes: true, publishDate: yesterdayStr, language: "粤语"),
            Song(id: "uitest_ns_ct_6", hash: "UITESTNSCT06", title: "半岛晨曦", artist: "卫兰", album: "晴朗之前", coverUrl: cover(at: 4), durationMs: 240_000, isLossless: true, publishDate: twoDaysAgoStr, language: "粤语")
        ]
        newSongCache[.chinese] = chineseNewSongs
        newSongCache[.western] = westernNewSongs
        newSongCache[.jpkr] = jpkrNewSongs
        newSongCache[.cantonese] = cantoneseNewSongs
        selectedNewSongLanguage = .chinese
        currentNewSongs = chineseNewSongs
        currentNewSongGroups = KugouDiscoverAndRankRepository.groupNewSongsByPublishDate(chineseNewSongs, referenceDate: now)

        // 4. 巅峰排行榜（4 席含前 3 首预览与多分类 Tab）
        let seededRanks: [RankItem] = [
            RankItem(
                rankId: 6666,
                rankName: "酷狗飙升榜",
                coverUrl: cover(at: 0),
                updateFrequency: "每日更新",
                topSongsPreview: ["1. 落日微风 - 林俊杰", "2. 海岸线回响 - 周深", "3. 晴空来信 - 毛不易"],
                rankType: 1,
                category: "官方热榜",
                totalSongs: 100
            ),
            RankItem(
                rankId: 8888,
                rankName: "酷狗TOP500",
                coverUrl: cover(at: 1),
                updateFrequency: "每日更新",
                topSongsPreview: ["1. 稻香 - 周杰伦", "2. 富士山下 - 陈奕迅", "3. 起风了 - 买辣椒也用券"],
                rankType: 1,
                category: "官方热榜",
                totalSongs: 500
            ),
            RankItem(
                rankId: 90379,
                rankName: "星曜热歌榜",
                coverUrl: cover(at: 3),
                updateFrequency: "每周更新",
                topSongsPreview: ["1. 星河漫游指南 - G.E.M.邓紫棋", "2. 暮色电台 - 告五人", "3. 微光飞行 - 许嵩"],
                rankType: 1,
                category: "特色分类",
                totalSongs: 100
            ),
            RankItem(
                rankId: 4681,
                rankName: "欧美热歌榜",
                coverUrl: cover(at: 2),
                updateFrequency: "每周更新",
                topSongsPreview: ["1. Midnight Skyline - Aurora Lane", "2. Velvet Echoes - Claire Vance", "3. Golden Hour Drift - Lucas Reid"],
                rankType: 1,
                category: "全球权威",
                totalSongs: 100
            )
        ]
        ranks = seededRanks
        selectedHomeRankCategory = "全部"
        for rank in seededRanks {
            rankSongsCache[rank.rankId] = seededDaily
        }

        // 5. 精选场景电台（6 席带清晰封面；若已有目录则优先为前排电台补齐封面）
        let seededRadios: [FmChannel]
        if fmChannels.isEmpty {
            seededRadios = [
                FmChannel(id: "hot", name: "流行风向标", coverUrl: cover(at: 0), desc: "全网实时热播流行金曲", category: "热门推荐"),
                FmChannel(id: "night_heal", name: "深夜微风馆", coverUrl: cover(at: 1), desc: "静谧晚安与温柔治愈旋律", category: "心情氛围"),
                FmChannel(id: "canton", name: "港乐黄金台", coverUrl: cover(at: 2), desc: "经典粤语与新派港风精选", category: "语种精选"),
                FmChannel(id: "coffee_jazz", name: "午后咖啡馆", coverUrl: cover(at: 3), desc: "慵懒爵士与轻柔原声伴读", category: "生活场景"),
                FmChannel(id: "city_drive", name: "晚风兜风电台", coverUrl: cover(at: 4), desc: "轻快律动陪伴城市夜行", category: "生活场景"),
                FmChannel(id: "indie_folk", name: "独立民谣志", coverUrl: cover(at: 5), desc: "吉他轻扫与清澈叙事吟唱", category: "曲风流派")
            ]
        } else {
            seededRadios = Array(fmChannels.prefix(6)).enumerated().map { idx, channel in
                var updated = channel
                if updated.coverUrl.isEmpty {
                    updated.coverUrl = cover(at: idx)
                }
                return updated
            }
        }
        fmChannels = seededRadios
        let groupedRadioMap = Dictionary(grouping: seededRadios, by: \.category)
        radioSections = groupedRadioMap.keys.sorted().map { cat in
            RadioCategorySection(category: cat, channels: groupedRadioMap[cat] ?? [])
        }
        for channel in seededRadios {
            radioSongsCache[channel.id] = seededDaily
        }
        selectedRadioStationId = seededRadios.first?.id ?? "hot"
        radioStationSongs = seededDaily
        radioStationLoading = false

        // 6. 灵感歌单 · 精选歌单预览（6 张带播放量与封面）
        let seededPlaylists: [PlaylistItem] = [
            PlaylistItem(
                id: "uitest_pl_1",
                name: "晚风微醺｜城市日落浪漫轻律动",
                coverUrl: cover(at: 0),
                playCount: 2_860_000,
                trackCount: 38,
                creatorName: "微风音乐编辑部",
                intro: "日落时分最温柔的城市旋律"
            ),
            PlaylistItem(
                id: "uitest_pl_2",
                name: "深夜自习室｜温柔钢琴与轻原声",
                coverUrl: cover(at: 1),
                playCount: 1_940_000,
                trackCount: 45,
                creatorName: "微风音乐编辑部",
                intro: "专注夜晚的舒缓伴读歌单"
            ),
            PlaylistItem(
                id: "uitest_pl_3",
                name: "华语黄金时代｜闭眼单曲循环经典",
                coverUrl: cover(at: 2),
                playCount: 5_420_000,
                trackCount: 50,
                creatorName: "微风音乐编辑部",
                intro: "跨越时光的华语金曲珍藏"
            ),
            PlaylistItem(
                id: "uitest_pl_4",
                name: "粤语情怀｜霓虹港乐温柔治愈集",
                coverUrl: cover(at: 3),
                playCount: 1_350_000,
                trackCount: 32,
                creatorName: "微风音乐编辑部",
                intro: "经典港风与当代粤语精选"
            ),
            PlaylistItem(
                id: "uitest_pl_5",
                name: "晨间咖啡馆｜轻爵士与慵懒节拍",
                coverUrl: cover(at: 4),
                playCount: 980_000,
                trackCount: 29,
                creatorName: "微风音乐编辑部",
                intro: "微光清晨开启元气一天"
            ),
            PlaylistItem(
                id: "uitest_pl_6",
                name: "公路兜风｜耳机里的自由微风",
                coverUrl: cover(at: 5),
                playCount: 1_720_000,
                trackCount: 42,
                creatorName: "微风音乐编辑部",
                intro: "穿过海风与晚霞的畅快节奏"
            )
        ]
        specialPlaylists = seededPlaylists
        specialHasMore = false
        specialTotalCount = seededPlaylists.count
        topSpecialSnapshots["0_\(InspirationPlaylistSort.hottest.rawValue)"] = DiscoverPagedPlaylistSnapshot(
            items: seededPlaylists,
            loadedPage: 1,
            hasMore: false,
            totalCount: seededPlaylists.count,
            cachedAtMs: nowMs
        )

        // 7. 灵感歌单 · 场景氛围（4 个场景带封面）
        let seededScenes: [SceneCategoryItem] = [
            SceneCategoryItem(
                id: "uitest_scene_night",
                name: "深夜独处",
                subtitle: "耳机里的温柔晚安",
                coverUrl: cover(at: 1),
                viewCountText: "182万人在听",
                songCount: 40
            ),
            SceneCategoryItem(
                id: "uitest_scene_coffee",
                name: "午后咖啡",
                subtitle: "轻爵士与松弛律动",
                coverUrl: cover(at: 4),
                viewCountText: "126万人在听",
                songCount: 35
            ),
            SceneCategoryItem(
                id: "uitest_scene_commute",
                name: "城市通勤",
                subtitle: "轻快节拍点亮旅途",
                coverUrl: cover(at: 0),
                viewCountText: "214万人在听",
                songCount: 48
            ),
            SceneCategoryItem(
                id: "uitest_scene_focus",
                name: "专注沉浸",
                subtitle: "高质感学习工作伴音",
                coverUrl: cover(at: 2),
                viewCountText: "159万人在听",
                songCount: 36
            )
        ]
        playlistTags = [
            PlaylistTagItem(id: 1001, name: "华语", category: "语种"),
            PlaylistTagItem(id: 1002, name: "粤语", category: "语种"),
            PlaylistTagItem(id: 1003, name: "欧美", category: "语种"),
            PlaylistTagItem(id: 2001, name: "夜晚", category: "场景"),
            PlaylistTagItem(id: 2002, name: "轻音乐", category: "风格"),
            PlaylistTagItem(id: 2003, name: "民谣", category: "风格")
        ]
        playlistTagsCachedAtMs = nowMs
        sceneCategories = seededScenes
        sceneCategoriesCachedAtMs = nowMs
        selectedSceneId = seededScenes.first?.id ?? ""
        homePreviewCurationTab = .playlists
    }

    // MARK: - Toast Helper

    public func showToast(_ message: String) {
        toastMessage = message
        let captured = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            if self?.toastMessage == captured {
                self?.toastMessage = nil
            }
        }
    }
}
