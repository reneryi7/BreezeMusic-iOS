import Foundation
import BreezeCore

// MARK: - KugouDiscoverAndRankRepository

/// Repository covering:
/// 1. Daily Recommend (30-track alignment + 7-day official history probe + 10-day local snapshot persistence);
/// 2. Personal FM (`balanced` / `familiar` / `discovery`), Guess You Like, Scene Recommend, Like/Dislike feedback,
///    and multi-channel recall feeds consumed by `BreezeRecommendation`;
/// 3. Official 65-chart Top Ranks (5 categories + 6-year volume archive + song ranking trends + unlimited pagination);
/// 4. New Song Express (4 languages + 14-day period date grouping).
public actor KugouDiscoverAndRankRepository {
    public static let dailyRecommendTargetCount = 30
    public static let maxLocalDailySnapshotDays = 10
    private static let dailySnapshotFilePrefix = "daily_recommend_snapshots_v1_"

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let snapshotStore: AtomicFileStore

    private var rankSongTrendCache: [String: [String: RankSongTrend]] = [:]
    private var rankLatestVolMap: [String: Int] = [:]
    private var personalFmCursor: Int = 0
    private var tasteSeedsCache: [Song] = []

    public init(
        transport: KugouTransport,
        sessionManager: KugouSessionManager,
        snapshotStore: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Discover"))
    ) {
        self.transport = transport
        self.sessionManager = sessionManager
        self.snapshotStore = snapshotStore
    }

    // MARK: - Daily Recommend (30 Tracks + 7-Day History Probe + 10-Day Local Snapshots)

    public func fetchDailyRecommend(forceRefresh: Bool = false) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let todayKey = KugouSongParser.chinaTodayDateKey()
        let uid = session?.userId ?? "guest"

        if !forceRefresh,
           let cached = loadDailySnapshots(userId: uid).first(where: { $0.dateKey == todayKey }),
           cached.songs.count >= 20 {
            return cached.songs
        }

        let resp = try await transport.callAdvanced(
            path: "/everydayrec.service/everyday_song_recommend",
            session: session,
            query: ["platform": "android"],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        try resp.throwIfInvalidSession()

        var songs = parseDailyRecommendSongs(resp.data)
        if songs.count < Self.dailyRecommendTargetCount {
            // Backfill via /everydayrec.service/everyday_style_recommend so daily playlist stays aligned to 30 tracks
            if let extra = try? await recallEverydayStyleSongs(tagIds: "1") {
                songs = KugouSongParser.deduplicateSongs(songs + extra)
            }
        }
        let aligned = Array(songs.prefix(Self.dailyRecommendTargetCount))
        if !aligned.isEmpty {
            saveDailySnapshot(
                DailyRecommendSnapshot(
                    dateKey: todayKey,
                    historyName: "everyday_\(todayKey.replacingOccurrences(of: "-", with: ""))",
                    displayTitle: "今日推荐",
                    songs: aligned
                ),
                userId: uid
            )
        }
        return aligned
    }

    /// Probes up to 7 days of official daily recommend history and merges with up to 10 days of persisted local snapshots.
    public func fetchDailyHistoryEntries() async -> [DailyHistoryEntry] {
        let session = await sessionManager.context()?.session
        let uid = session?.userId ?? "guest"
        var entriesByDate: [String: DailyHistoryEntry] = [:]

        // 1. Official remote 7-day history list
        if let resp = try? await transport.callAdvanced(
            path: "/everydayrec.service/everyday_history_recommend",
            session: session,
            query: ["mode": "list"],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ) {
            let rawItems = resp.data.objects("list") + resp.data.objects("history_list")
            for item in rawItems.prefix(7) {
                let hName = item.text("history_name") ?? item.text("name") ?? ""
                let rawDate = item.text("date") ?? item.text("day") ?? extractDateFromHistoryName(hName)
                guard !rawDate.isEmpty else { continue }
                entriesByDate[rawDate] = DailyHistoryEntry(
                    historyName: hName.isEmpty ? "everyday_\(rawDate.replacingOccurrences(of: "-", with: ""))" : hName,
                    dateLabel: rawDate,
                    displayTitle: item.text("title") ?? rawDate
                )
            }
        }

        // 2. Merge up to 10 days of persisted local snapshots
        for snap in loadDailySnapshots(userId: uid) where !snap.songs.isEmpty {
            if entriesByDate[snap.dateKey] == nil {
                entriesByDate[snap.dateKey] = DailyHistoryEntry(
                    historyName: snap.historyName,
                    dateLabel: snap.dateKey,
                    displayTitle: snap.displayTitle
                )
            }
        }

        return entriesByDate.values.sorted { $0.dateLabel > $1.dateLabel }
    }

    public func fetchDailyHistorySongs(entry: DailyHistoryEntry) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let uid = session?.userId ?? "guest"

        if !entry.historyName.isEmpty,
           let resp = try? await transport.callAdvanced(
            path: "/everydayrec.service/everyday_history_recommend",
            session: session,
            query: ["history_name": entry.historyName],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
           ) {
            let remoteSongs = parseDailyRecommendSongs(resp.data)
            if !remoteSongs.isEmpty {
                saveDailySnapshot(
                    DailyRecommendSnapshot(
                        dateKey: entry.dateLabel,
                        historyName: entry.historyName,
                        displayTitle: entry.displayTitle,
                        songs: remoteSongs
                    ),
                    userId: uid
                )
                return remoteSongs
            }
        }

        if let local = loadDailySnapshots(userId: uid).first(where: { $0.dateKey == entry.dateLabel || $0.historyName == entry.historyName }) {
            return local.songs
        }
        return []
    }

    public func loadDailySnapshots(userId: String) -> [DailyRecommendSnapshot] {
        let file = "\(Self.dailySnapshotFilePrefix)\(SecurityGuards.sanitizeStagingToken(userId, fallback: "guest")).json"
        return snapshotStore.readCodable([DailyRecommendSnapshot].self, fromRelativePath: file) ?? []
    }

    private func saveDailySnapshot(_ snapshot: DailyRecommendSnapshot, userId: String) {
        var existing = loadDailySnapshots(userId: userId).filter { $0.dateKey != snapshot.dateKey }
        existing.insert(snapshot, at: 0)
        existing.sort { $0.dateKey > $1.dateKey }
        let trimmed = Array(existing.prefix(Self.maxLocalDailySnapshotDays))
        let file = "\(Self.dailySnapshotFilePrefix)\(SecurityGuards.sanitizeStagingToken(userId, fallback: "guest")).json"
        try? snapshotStore.writeCodable(trimmed, toRelativePath: file)
    }

    // MARK: - Personal FM, Guess You Like & Multi-Channel Recall (For BreezeRecommendation)

    public func fetchPersonalFm(
        size: Int = 20,
        mode: PersonalFmMode = .balanced,
        anchorSong: Song? = nil
    ) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let poolId = mode.poolId
        var query: [String: String] = [
            "area_code": "1",
            "mode": mode == .familiar ? "familiar" : (mode == .discovery ? "novelty" : "normal"),
            "pool_id": String(poolId),
            "size": String(min(max(size, 5), 50))
        ]
        if let anchor = anchorSong, !anchor.hash.isEmpty {
            query["hash"] = anchor.hash.lowercased()
            if anchor.albumAudioId > 0 {
                query["album_audio_id"] = String(anchor.albumAudioId)
            }
        }

        let resp = try await transport.callAdvanced(
            path: "/personal_fm/v1/song/get_personal_fm",
            session: session,
            query: query,
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        try resp.throwIfInvalidSession()

        let songs = KugouSongParser.parseSongs(resp.data).filter(\.hasCopyright)
        if !songs.isEmpty {
            return KugouSongParser.deduplicateSongs(songs)
        }
        return try await fetchGuessYouLike(minSize: size, userSeeds: anchorSong.map { [$0] } ?? [])
    }

    /// Sends Personal FM like / dislike / skip feedback signal to Kugou personal FM service.
    @discardableResult
    public func submitPersonalFmFeedback(
        song: Song,
        isDislike: Bool,
        mode: PersonalFmMode = .balanced
    ) async -> Bool {
        guard let session = await sessionManager.context()?.session else { return false }
        let mixId = song.albumAudioId > 0 ? String(song.albumAudioId) : song.mixSongId
        let body: KugouJSON = .object([
            "hash": .string(song.hash.lowercased()),
            "album_audio_id": .string(mixId),
            "action": .string(isDislike ? "dislike" : "like"),
            "pool_id": .int(Int64(mode.poolId)),
            "userid": .string(session.userId)
        ])
        do {
            let resp = try await transport.callAdvanced(
                path: "/personal_fm/v1/song/feedback",
                session: session,
                body: body,
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                sign: true,
                includeDefaultParams: true
            )
            return resp.success
        } catch {
            return false
        }
    }

    public func fetchGuessYouLike(
        batchIndex: Int? = nil,
        minSize: Int = 20,
        userSeeds: [Song] = [],
        noveltyMode: Bool = false
    ) async throws -> [Song] {
        let batch = batchIndex ?? {
            let cur = personalFmCursor
            personalFmCursor += 1
            return cur
        }()
        let seeds = userSeeds.isEmpty ? tasteSeedsCache : userSeeds
        let mode: PersonalFmMode = noveltyMode ? .discovery : (batch % 2 == 0 ? .balanced : .familiar)

        async let aiSongs = (try? recallConceptAiSongs(page: (batch % 5) + 1)) ?? []
        async let seedSongs = (try? recallAiSeedRecommend(seedSongs: Array(seeds.prefix(5)))) ?? []
        async let styleSongs = (try? recallEverydayStyleSongs(tagIds: mode == .discovery ? "3,4" : "1,2")) ?? []

        let combined = await (aiSongs + seedSongs + styleSongs).filter(\.hasCopyright)
        return Array(KugouSongParser.deduplicateSongs(combined).prefix(max(minSize, 20)))
    }

    public func recordTasteSeeds(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        tasteSeedsCache = Array(KugouSongParser.deduplicateSongs(songs + tasteSeedsCache).prefix(80))
    }

    public func recallAiSeedRecommend(seedSongs: [Song]) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let mixIds = seedSongs.compactMap { $0.albumAudioId > 0 ? String($0.albumAudioId) : nil }.prefix(10)
        var query: [String: String] = ["area_code": "1", "pagesize": "30"]
        if !mixIds.isEmpty {
            query["album_audio_id"] = mixIds.joined(separator: ",")
        }
        let resp = try await transport.callAdvanced(
            path: "/ai_recommend/v1/get_ai_recommend",
            session: session,
            query: query,
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        return KugouSongParser.parseSongs(resp.data).filter(\.hasCopyright)
    }

    public func recallConceptAiSongs(page: Int = 1) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let resp = try await transport.callAdvanced(
            path: "/everydayrec.service/everyday_song_recommend",
            session: session,
            query: ["platform": "android", "page": String(max(1, page))],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        return parseDailyRecommendSongs(resp.data).filter(\.hasCopyright)
    }

    public func recallEverydayStyleSongs(tagIds: String) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let resp = try await transport.callAdvanced(
            path: "/everydayrec.service/everyday_style_recommend",
            session: session,
            query: ["tagids": tagIds, "platform": "android"],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        return parseDailyRecommendSongs(resp.data).filter(\.hasCopyright)
    }

    public func recallLegacySingleCard(cardId: String, seedSongs: [Song] = []) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        var query: [String: String] = ["card_id": cardId, "pagesize": "30"]
        if let first = seedSongs.first, first.albumAudioId > 0 {
            query["album_audio_id"] = String(first.albumAudioId)
        }
        let resp = try await transport.callAdvanced(
            path: "/v1/personal_recommend/card",
            session: session,
            query: query,
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        return KugouSongParser.parseSongs(resp.data).filter(\.hasCopyright)
    }

    // MARK: - 65 Official Top Ranks (5 Categories + 6-Year Volume Archive + Song Trends)

    /// Fetches all official Kugou charts (~65 ranks across 5 categories: 官方热榜 / 特色分类 / 全球权威 / 曲风语种 / 城市热歌).
    public func fetchRankList() async throws -> [RankItem] {
        let session = await sessionManager.context()?.session
        let resp = try await transport.callAdvanced(
            path: "/api/v3/rank/list",
            session: session,
            query: [
                "version": "9108",
                "plat": "0",
                "showtype": "2",
                "parentid": "0",
                "apiver": "6",
                "area_code": "1",
                "withsong": "1",
                "with_res_tag": "0"
            ],
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        )

        let infoArr = resp.data.objects("info") + resp.body.objects("info")
        var ranks: [RankItem] = []
        var seen = Set<Int>()
        for obj in infoArr {
            guard let rankId = obj.number("rankid"), rankId > 0, seen.insert(rankId).inserted else { continue }
            let name = obj.text("rankname") ?? "酷狗榜单"
            let rawImg = obj.text("imgurl") ?? obj.text("banner7url") ?? obj.text("bannerurl")
            let banner = KugouSongParser.imageUrl(obj.text("banner7url") ?? obj.text("bannerurl") ?? rawImg, size: 640)
            let cover = KugouSongParser.imageUrl(rawImg, size: 400)
            let freq = obj.text("update_frequency") ?? "每日更新"
            let rankType = obj.number("ranktype") ?? 1
            let classify = obj.number("classify") ?? 1
            let category = Self.mapRankCategory(classify: classify, rankName: name)
            let isVol = (obj.number("isvol") ?? 0) == 1
            let isCity = category == "城市热歌" || name.contains("城市")
            let topSongs = obj.objects("songinfo").compactMap { $0.text("songname") }

            ranks.append(
                RankItem(
                    rankId: rankId,
                    rankName: name,
                    coverUrl: cover,
                    updateFrequency: freq,
                    topSongsPreview: Array(topSongs.prefix(3)),
                    rankType: rankType,
                    category: category,
                    totalSongs: obj.number("songcount") ?? 100,
                    apiRankType: max(1, rankType),
                    intro: obj.text("intro") ?? "",
                    bannerUrl: banner,
                    isVol: isVol,
                    latestVolId: obj.number("volid") ?? 0,
                    publishDate: KugouSongParser.normalizePublishDate(obj.text("pub_time") ?? obj.text("update_time")),
                    isCityRank: isCity,
                    playTimes: obj.int64("play_times") ?? 0
                )
            )
        }
        return ranks
    }

    /// Fetches up to 6 years of historical chart issues/volumes for `rankId`.
    public func fetchRankVolumes(rankId: Int, apiRankType: Int = 1) async throws -> [RankVolumeYearGroup] {
        let resp = try await transport.callAdvanced(
            path: "/api/v3/rank/vol",
            query: [
                "plat": "0",
                "rankid": String(rankId),
                "ranktype": String(max(1, apiRankType)),
                "version": "9108"
            ],
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        )

        let rawGroups = resp.data.objects("info") + resp.body.objects("info")
        var groups: [RankVolumeYearGroup] = []
        for grp in rawGroups.prefix(6) {
            let year = grp.text("year") ?? ""
            let vols = grp.objects("vols").compactMap { v -> RankVolumeItem? in
                guard let vid = v.number("volid"), vid > 0 else { return nil }
                return RankVolumeItem(
                    volId: vid,
                    volName: v.text("volname") ?? "第 \(vid) 期",
                    year: year,
                    dateText: KugouSongParser.normalizePublishDate(v.text("date") ?? v.text("pub_time"))
                )
            }
            if !vols.isEmpty {
                groups.append(RankVolumeYearGroup(year: year, volumes: vols))
                if let latest = vols.first {
                    rankLatestVolMap["\(rankId)_\(apiRankType)"] = latest.volId
                }
            }
        }
        return groups
    }

    public func cachedRankSongTrends(rankId: Int, volId: Int = 0) -> [String: RankSongTrend] {
        rankSongTrendCache["\(rankId)_\(max(0, volId))"] ?? [:]
    }

    /// Fetches a single page of songs for `rankId` (optionally pinned to a historical `volId`),
    /// capturing rank movement trends (`RankSongTrend`) into cache.
    public func fetchRankSongs(
        rankId: Int,
        page: Int = 1,
        pageSize: Int = 100,
        volId: Int? = nil,
        apiRankType: Int? = nil
    ) async throws -> [Song] {
        var query: [String: String] = [
            "rankid": String(rankId),
            "ranktype": String(max(1, apiRankType ?? 1)),
            "page": String(max(1, page)),
            "pagesize": String(min(max(pageSize, 10), 100)),
            "plat": "0",
            "version": "9108",
            "area_code": "1"
        ]
        if let volId, volId > 0 {
            query["volid"] = String(volId)
        }

        let resp = try await transport.callAdvanced(
            path: "/api/v3/rank/song",
            query: query,
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        )

        let rawItems = resp.data.objects("info") + resp.data.objects("songs")
        let trendCacheKey = "\(rankId)_\(max(0, volId ?? 0))"
        var trends = rankSongTrendCache[trendCacheKey] ?? [:]

        var songs: [Song] = []
        songs.reserveCapacity(rawItems.count)
        let offset = (max(1, page) - 1) * pageSize
        for (idx, item) in rawItems.enumerated() {
            let song = KugouSongParser.parseSong(item)
            guard !song.hash.isEmpty || !song.id.isEmpty else { continue }
            songs.append(song)

            let currentSort = item.number("sort") ?? (offset + idx + 1)
            let lastSort = item.number("last_sort") ?? item.number("old_sort") ?? 0
            let rankCount = item.number("rank_count") ?? item.number("in_list_times") ?? 0
            let isNew = (item.number("is_new") == 1) || (lastSort == 0 && rankCount <= 1)
            let reason = item.text("recommend_reason") ?? item.text("remark") ?? ""
            trends[song.id] = RankSongTrend(
                sort: currentSort,
                lastSort: lastSort,
                rankCount: rankCount,
                isNew: isNew,
                recommendReason: reason
            )
        }
        rankSongTrendCache[trendCacheKey] = trends
        return songs
    }

    public func fetchRankSongsAll(
        rankId: Int,
        maxSongs: Int = 500,
        pageSize: Int = 100,
        volId: Int? = nil,
        apiRankType: Int? = nil
    ) async throws -> [Song] {
        var collected: [Song] = []
        var page = 1
        while collected.count < maxSongs {
            try Task.checkCancellation()
            let batch = try await fetchRankSongs(
                rankId: rankId,
                page: page,
                pageSize: pageSize,
                volId: volId,
                apiRankType: apiRankType
            )
            if batch.isEmpty { break }
            let beforeCount = collected.count
            collected = KugouSongParser.deduplicateSongs(collected + batch)
            if collected.count == beforeCount || batch.count < min(pageSize, 20) {
                break
            }
            page += 1
            if page > 10 { break }
        }
        return Array(collected.prefix(maxSongs))
    }

    // MARK: - New Song Express (4 Languages + Date Period Grouping)

    public func fetchNewSongExpress(
        language: NewSongLanguage = .chinese,
        size: Int = 100,
        page: Int = 1
    ) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let resp = try await transport.callAdvanced(
            path: "/api/v3/rank/newsong",
            session: session,
            query: [
                "version": "9108",
                "plat": "0",
                "with_cover": "1",
                "pagesize": String(min(max(size, 20), 200)),
                "type": String(language.rawValue),
                "area_code": "1",
                "page": String(max(1, page))
            ],
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        )
        return KugouSongParser.parseSongs(resp.data).filter(\.hasCopyright)
    }

    /// Groups New Song Express tracks by release date into chronological `NewSongPeriodGroup` buckets.
    public static func groupNewSongsByPublishDate(
        _ songs: [Song],
        referenceDate: Date = Date()
    ) -> [NewSongPeriodGroup] {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = KugouSongParser.chinaTimeZone
        df.dateFormat = "yyyy-MM-dd"
        let today = df.string(from: referenceDate)
        let yesterday = df.string(from: referenceDate.addingTimeInterval(-86_400))

        var buckets: [String: [Song]] = [:]
        var orderedKeys: [String] = []
        for song in songs {
            let key = song.publishDate.isEmpty ? "近期发行" : song.publishDate
            if buckets[key] == nil {
                orderedKeys.append(key)
            }
            buckets[key, default: []].append(song)
        }

        let sortedKeys = orderedKeys.sorted { lhs, rhs in
            if lhs == "近期发行" { return false }
            if rhs == "近期发行" { return true }
            return lhs > rhs
        }

        return sortedKeys.map { key in
            let list = buckets[key] ?? []
            let label: String
            if key == today { label = "今日首发" }
            else if key == yesterday { label = "昨日新歌" }
            else { label = key }
            return NewSongPeriodGroup(
                key: key,
                label: label,
                subtitle: "共 \(list.count) 首",
                songs: list
            )
        }
    }

    // MARK: - Private Helpers

    private func parseDailyRecommendSongs(_ data: KugouJSON) -> [Song] {
        let direct = KugouSongParser.parseSongs(data)
        if !direct.isEmpty { return direct }
        let songList = data.objects("song_list") + (data.obj("data")?.objects("song_list") ?? [])
        return songList.map { KugouSongParser.parseSong($0) }.filter { !$0.hash.isEmpty }
    }

    private func extractDateFromHistoryName(_ name: String) -> String {
        let digits = name.filter(\.isNumber)
        guard digits.count >= 8 else { return "" }
        let d8 = String(digits.prefix(8))
        return "\(d8.prefix(4))-\(d8.dropFirst(4).prefix(2))-\(d8.suffix(2))"
    }

    private static func mapRankCategory(classify: Int, rankName: String) -> String {
        if rankName.contains("城市") || rankName.contains("区域") { return "城市热歌" }
        switch classify {
        case 1: return "官方热榜"
        case 2: return "特色分类"
        case 3: return "全球权威"
        case 4: return "曲风语种"
        case 5: return "城市热歌"
        default: return "特色分类"
        }
    }
}
