import Foundation
import BreezeCore

// MARK: - KugouDiscoverAndRankRepository

/// Repository aligned 1:1 with Android `MusicRepoDiscoverAndRankApi.kt`, `KugouDailyHistoryApi.kt`,
/// and `MusicRepoFmAndRecommendApi.kt`:
/// 1. Daily Recommend (`POST /everyday_song_recommend` android/ios + `POST /everydayrec.service/everyday_style_recommend`,
///    7-day official history `POST /everyday/api/v1/get_history` 4-combo probe + 10-day local snapshots);
/// 2. Personal FM & 5-engine AI Recall (`POST /v2/personal_recommend`, `POST /recommend`, `POST /concepts/v1/ai/recommend_song`,
///    `POST /singlecardrec.service/v1/single_card_recommend`, `POST /everydayrec.service/everyday_style_recommend`);
/// 3. Official 65-chart Top Ranks (`GET /ocean/v6/rank/list` apiver=20 + CDN `version=20809` fallback,
///    5 categories `官方热榜 / 地区语种 / 特色热榜 / 全球权威 / 曲风流派`, shell/audiobook filtering,
///    bounded-3 Top-3 preview backfill, `/ocean/v6/rank/vol`, 3-channel `/api/v3/rank/song` -> `/openapi/kmr/v2/rank/audio` -> M-site);
/// 4. New Song Express (`POST /musicadservice/container/v1/newsong_publish` + 4-language chart interleave +
///    `/kmr/v2/albums` & `/kmr/v2/audio` publish-date/language enrichment + 7-day strict recency window).
public actor KugouDiscoverAndRankRepository {
    public static let dailyRecommendTargetCount = 30
    public static let maxLocalDailySnapshotDays = 10
    public static let maxPastDailyHistoryDays = 6
    private static let dailySnapshotFilePrefix = "daily_recommend_snapshots_v1_"
    private static let highFreqRankVolTtlMs: Int64 = 3 * 60 * 1_000
    private static let standardRankVolTtlMs: Int64 = 30 * 60 * 1_000

    private static let nonPlayableShellRankIds: Set<Int> = [33911, 67149, 82754, 44687, 195303, 141931]
    private static let nonPlayableShellCustomTypes: Set<Int> = [5, 8, 16, 17, 18]
    private static let priorityRankOrder: [Int] = [
        6666, 8888, 74534, 119413, 90379, 31308, 82831, 52144, 24971, 33165, 33162, 4681, 4673, 38623
    ]
    private static let discoveryStyleTagGroups: [String] = [
        "1", "2", "3", "4", "5", "6", "7", "8", "9", "10"
    ]

    private let transport: KugouTransport
    private let sessionManager: KugouSessionManager
    private let snapshotStore: AtomicFileStore

    private var rankSongTrendCache: [String: [String: RankSongTrend]] = [:]
    private var rankLatestVolMap: [String: Int] = [:]
    private var rankLatestVolFetchedAtMap: [String: Int64] = [:]
    private var rankApiTypeMap: [Int: Int] = [:]
    private var rankHighFreqIds: Set<Int> = [119413, 90379]
    private var albumPublishDateCache: [String: String] = [:]
    private var albumLanguageCache: [String: String] = [:]
    private var personalFmCursor: Int = 0
    private var tasteSeedsCache: [Song] = []
    private var lastPersonalFmSong: Song?

    // Optional catalog lookup hooks wired by KugouClient without retain cycles
    private var privilegeEnricher: (@Sendable ([Song]) async -> [Song])?
    private var searchSongsHandler: (@Sendable (String, Int, Int) async -> [Song])?
    private var searchAlbumsHandler: (@Sendable (String, Int, Int) async -> [AlbumItem])?
    private var albumSongsHandler: (@Sendable (String) async -> [Song])?

    public init(
        transport: KugouTransport,
        sessionManager: KugouSessionManager,
        snapshotStore: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Discover"))
    ) {
        self.transport = transport
        self.sessionManager = sessionManager
        self.snapshotStore = snapshotStore
    }

    public func setCatalogHandlers(
        enrichPrivilege: (@Sendable ([Song]) async -> [Song])?,
        searchSongs: (@Sendable (String, Int, Int) async -> [Song])?,
        searchAlbums: (@Sendable (String, Int, Int) async -> [AlbumItem])?,
        albumSongs: (@Sendable (String) async -> [Song])?
    ) {
        self.privilegeEnricher = enrichPrivilege
        self.searchSongsHandler = searchSongs
        self.searchAlbumsHandler = searchAlbums
        self.albumSongsHandler = albumSongs
    }

    // MARK: - Static Protocol Classifiers (Public for Direct Unit Testing)

    public static func isExcludedNonPlayableRank(
        rankId: Int,
        rankName: String,
        customType: Int = 0,
        apiRankTypeRaw: Int = 1,
        hasPreviewSongs: Bool = true,
        jumpUrl: String = ""
    ) -> Bool {
        let cleanName = rankName.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanName.isEmpty { return true }
        if cleanName.contains("听书") || cleanName.contains("有声书") { return true }
        if nonPlayableShellRankIds.contains(rankId) { return true }
        if nonPlayableShellCustomTypes.contains(customType) { return true }
        if apiRankTypeRaw == 0 && !hasPreviewSongs && !jumpUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    /// Aligned 1:1 with Android `mapOfficialRankCategory`:
    /// `1 -> 官方热榜`, `2 -> 地区语种`, `3 -> 特色热榜`, `4 -> 全球权威`, `5 -> 曲风流派`.
    public static func mapOfficialRankCategory(classify: Int, rankName: String) -> String {
        switch classify {
        case 1: return "官方热榜"
        case 2: return "地区语种"
        case 3: return "特色热榜"
        case 4: return "全球权威"
        case 5: return "曲风流派"
        default:
            if rankName.contains("飙升") || rankName.contains("TOP") || rankName.contains("内地榜") {
                return "官方热榜"
            }
            if rankName.localizedCaseInsensitiveContains("Billboard")
                || rankName.contains("英国")
                || rankName.contains("公信榜")
                || rankName.localizedCaseInsensitiveContains("Melon")
                || rankName.localizedCaseInsensitiveContains("Beatport") {
                return "全球权威"
            }
            if rankName.contains("香港") || rankName.contains("台湾")
                || rankName.localizedCaseInsensitiveContains("KKBOX")
                || rankName.contains("欧美榜") || rankName.contains("韩国榜") || rankName.contains("日本榜") {
                return "地区语种"
            }
            if rankName.contains("摇滚") || rankName.contains("民谣") || rankName.contains("电音")
                || rankName.contains("说唱") || rankName.contains("ACG") || rankName.contains("爵士")
                || rankName.contains("古典") || rankName.contains("纯音乐") || rankName.contains("国潮") {
                return "曲风流派"
            }
            return "特色热榜"
        }
    }

    // MARK: - Daily Recommend (POST /everyday_song_recommend + 7-Day History + 10-Day Local Snapshots)

    public func fetchDailyRecommend(forceRefresh: Bool = false) async throws -> [Song] {
        let lockedCtx = await sessionManager.context()
        let session = lockedCtx?.session
        let todayKey = KugouSongParser.chinaTodayDateKey()
        let uid = session?.userId ?? "guest"

        if !forceRefresh,
           let cached = loadDailySnapshots(userId: uid).first(where: { $0.dateKey == todayKey }),
           cached.songs.count >= 20 {
            return cached.songs
        }

        var songs: [Song] = []

        if let session {
            // Channel 1a: POST /everyday_song_recommend body={platform:"android", userid}
            if let resp = try? await transport.call(
                path: "/everyday_song_recommend",
                session: session,
                body: .object([
                    "platform": .string("android"),
                    "userid": .string(session.userId)
                ]),
                method: "POST",
                headers: ["x-router": "everydayrec.service.kugou.com"],
                idempotent: true
            ) {
                if resp.code == 20010 || resp.code == 20018 {
                    try resp.throwIfInvalidSession()
                }
                songs = parseDailyRecommendSongs(resp.data)
            }

            // Channel 1b: POST /everyday_song_recommend?platform=ios
            if songs.isEmpty,
               let resp = try? await transport.call(
                path: "/everyday_song_recommend",
                session: session,
                query: ["platform": "ios"],
                method: "POST",
                headers: ["x-router": "everydayrec.service.kugou.com"],
                idempotent: true
               ) {
                songs = parseDailyRecommendSongs(resp.data)
            }
        }

        // Channel 2: POST /everydayrec.service/everyday_style_recommend
        if songs.isEmpty {
            if let styleResp = try? await transport.call(
                path: "/everydayrec.service/everyday_style_recommend",
                session: session,
                query: ["tagids": ""],
                body: .object([:]),
                method: "POST",
                idempotent: true
            ) {
                songs = parseDailyRecommendSongs(styleResp.data)
            }
        }

        // Fallback for guest / newly created account
        if songs.isEmpty, let searchFn = searchSongsHandler {
            songs = await searchFn("热歌", 1, Self.dailyRecommendTargetCount)
        }

        if let lockedCtx, !(await sessionManager.isCurrent(lockedCtx)) {
            return []
        }

        if !songs.isEmpty, let enrichFn = privilegeEnricher {
            songs = await enrichFn(songs)
        }

        let aligned = Array(KugouSongParser.deduplicateSongs(songs).prefix(Self.dailyRecommendTargetCount))
        if !aligned.isEmpty {
            recordTasteSeeds(aligned)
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

    /// Probes up to 6 past days via `POST /everyday/api/v1/get_history` (4-combo probe + missing-day probe)
    /// and merges with persisted local snapshots (aligned 1:1 with Android `KugouDailyHistoryApi.kt`).
    public func fetchDailyHistoryEntries() async -> [DailyHistoryEntry] {
        let lockedCtx = await sessionManager.context()
        let uid = lockedCtx?.session.userId ?? "guest"
        let today = Self.chinaTodayComponents()
        let todayCompact = Self.formatCompactDate(today)

        var serverEntries: [DailyHistoryEntry] = []
        if let lockedCtx {
            _ = try? await sessionManager.authenticated(expectedContext: lockedCtx) { session in
                func requestList(platform: String, emptyJsonBody: Bool) async -> KugouApiResponse? {
                    try? await self.transport.call(
                        path: "/everyday/api/v1/get_history",
                        session: session,
                        query: ["mode": "list", "platform": platform],
                        body: emptyJsonBody ? .object([:]) : nil,
                        method: "POST",
                        headers: ["x-router": "everydayrec.service.kugou.com"],
                        idempotent: true
                    )
                }

                let attempts: [(String, Bool)] = [("ios", false), ("android", false), ("ios", true), ("android", true)]
                var sawInvalidSession = false
                var lastInvalidCode = 20010
                var lastInvalidMsg = ""

                for (plat, withBody) in attempts {
                    if Task.isCancelled { break }
                    if withBody && !serverEntries.isEmpty { break }
                    guard let resp = await requestList(platform: plat, emptyJsonBody: withBody) else { continue }
                    if let code = resp.code, KugouProtocolConstants.sessionExpiredErrorCodes.contains(code) {
                        sawInvalidSession = true
                        lastInvalidCode = code
                        lastInvalidMsg = resp.errorMessage()
                        continue
                    }
                    let before = serverEntries.count
                    Self.collectDailyHistoryEntriesRecursive(resp.data, into: &serverEntries)
                    if serverEntries.count == before {
                        Self.collectDailyHistoryEntriesRecursive(resp.body, into: &serverEntries)
                    }
                    let pastDistinct = Set(serverEntries.compactMap { entry -> String? in
                        guard let parsed = Self.extractIsoDateString(from: entry.dateLabel, fallbackYear: today.year)
                                ?? Self.extractIsoDateString(from: entry.historyName, fallbackYear: today.year),
                              parsed < Self.formatIsoDate(today) else { return nil }
                        return parsed
                    }).count
                    if pastDistinct >= Self.maxPastDailyHistoryDays { break }
                }

                if serverEntries.isEmpty && sawInvalidSession {
                    throw KugouApiError.apiFailure(code: lastInvalidCode, message: lastInvalidMsg.isEmpty ? "登录态需刷新" : lastInvalidMsg)
                }
            }
            if !(await sessionManager.isCurrent(lockedCtx)) {
                return []
            }
        }

        let todayIso = Self.formatIsoDate(today)
        var byIsoDate: [String: DailyHistoryEntry] = [:]
        var unmatched: [DailyHistoryEntry] = []

        for entry in serverEntries {
            if let iso = Self.extractIsoDateString(from: entry.dateLabel, fallbackYear: today.year)
                ?? Self.extractIsoDateString(from: entry.historyName, fallbackYear: today.year) {
                if iso < todayIso, byIsoDate[iso] == nil {
                    let compact = iso.replacingOccurrences(of: "-", with: "")
                    byIsoDate[iso] = DailyHistoryEntry(
                        historyName: entry.historyName.trimmingCharacters(in: .whitespacesAndNewlines),
                        dateLabel: iso,
                        displayTitle: Self.formatChineseHistoryDisplayTitle(isoDate: iso, todayIso: todayIso),
                        compactDate: compact
                    )
                }
            } else if !entry.historyName.isEmpty {
                unmatched.append(entry)
            }
        }

        // Merge local persisted snapshots
        for snap in loadDailySnapshots(userId: uid) where !snap.songs.isEmpty {
            let compact = snap.dateKey.filter(\.isNumber)
            guard compact.count == 8, compact != todayCompact else { continue }
            guard let iso = Self.extractIsoDateString(from: snap.dateKey, fallbackYear: today.year),
                  iso < todayIso else { continue }
            if byIsoDate[iso] == nil {
                byIsoDate[iso] = DailyHistoryEntry(
                    historyName: "local_\(compact)",
                    dateLabel: iso,
                    displayTitle: Self.formatChineseHistoryDisplayTitle(isoDate: iso, todayIso: todayIso),
                    compactDate: compact
                )
            }
        }

        // Probe missing past days within 6-day window using real server history_name prefix
        if let lockedCtx, byIsoDate.count < Self.maxPastDailyHistoryDays, !serverEntries.isEmpty {
            let prefix = Self.extractDailyHistoryNamePrefix(serverEntries)
            let missingIsoDates = Self.pastIsoDates(days: Self.maxPastDailyHistoryDays).filter { byIsoDate[$0] == nil }
            if !missingIsoDates.isEmpty {
                let probed: [(String, DailyHistoryEntry)] = (try? await sessionManager.authenticated(expectedContext: lockedCtx) { session in
                    var found: [(String, DailyHistoryEntry)] = []
                    await withTaskGroup(of: (String, DailyHistoryEntry, [Song])?.self) { group in
                        for iso in missingIsoDates {
                            let compact = iso.replacingOccurrences(of: "-", with: "")
                            let probeName = prefix.map { "\($0)\(compact)" } ?? ""
                            group.addTask {
                                func probePlatform(_ platform: String) async -> [Song] {
                                    var q: [String: String] = [
                                        "mode": "song",
                                        "platform": platform,
                                        "date": compact
                                    ]
                                    if !probeName.isEmpty { q["history_name"] = probeName }
                                    guard let resp = try? await self.transport.call(
                                        path: "/everyday/api/v1/get_history",
                                        session: session,
                                        query: q,
                                        method: "POST",
                                        headers: ["x-router": "everydayrec.service.kugou.com"],
                                        idempotent: true
                                    ) else { return [] }
                                    if let code = resp.code, KugouProtocolConstants.sessionExpiredErrorCodes.contains(code) {
                                        return []
                                    }
                                    let fromData = KugouSongParser.parseSongs(resp.data)
                                    return fromData.isEmpty ? KugouSongParser.parseSongs(resp.body) : fromData
                                }

                                var rawSongs = await probePlatform("ios")
                                if rawSongs.isEmpty { rawSongs = await probePlatform("android") }
                                guard !rawSongs.isEmpty else { return nil }
                                let entry = DailyHistoryEntry(
                                    historyName: probeName.isEmpty ? compact : probeName,
                                    dateLabel: iso,
                                    displayTitle: Self.formatChineseHistoryDisplayTitle(isoDate: iso, todayIso: todayIso),
                                    compactDate: compact
                                )
                                return (iso, entry, rawSongs)
                            }
                        }
                        for await result in group {
                            guard let (iso, entry, songs) = result else { continue }
                            var finalSongs = songs
                            if let enrichFn = self.privilegeEnricher {
                                finalSongs = await enrichFn(songs)
                            }
                            if await self.sessionManager.isCurrent(lockedCtx) {
                                await self.saveDailySnapshot(
                                    DailyRecommendSnapshot(
                                        dateKey: iso,
                                        historyName: entry.historyName,
                                        displayTitle: entry.displayTitle,
                                        songs: finalSongs
                                    ),
                                    userId: uid
                                )
                            }
                            found.append((iso, entry))
                        }
                    }
                    return found
                }) ?? []
                if !(await sessionManager.isCurrent(lockedCtx)) { return [] }
                for (iso, entry) in probed where byIsoDate[iso] == nil {
                    byIsoDate[iso] = entry
                }
            }
        }

        if byIsoDate.isEmpty && !unmatched.isEmpty {
            var seen = Set<String>()
            return Array(unmatched.filter { seen.insert($0.historyName).inserted }.prefix(Self.maxPastDailyHistoryDays))
        }

        return byIsoDate.keys.sorted(by: >).prefix(Self.maxPastDailyHistoryDays).compactMap { byIsoDate[$0] }
    }

    public func fetchDailyHistorySongs(entry: DailyHistoryEntry) async throws -> [Song] {
        let lockedCtx = await sessionManager.context()
        let uid = lockedCtx?.session.userId ?? "guest"
        let today = Self.chinaTodayComponents()
        let isoDate = Self.extractIsoDateString(from: entry.dateLabel, fallbackYear: today.year)
            ?? Self.extractIsoDateString(from: entry.historyName, fallbackYear: today.year)
            ?? entry.dateLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let compactDate: String = {
            let fromCompact = entry.compactDate.filter(\.isNumber)
            if fromCompact.count == 8 { return fromCompact }
            let fromIso = isoDate.filter(\.isNumber)
            if fromIso.count == 8 { return fromIso }
            return ""
        }()

        // Local snapshot entry: instant zero-network hit
        if entry.historyName.hasPrefix("local_"), compactDate.count == 8 {
            if let local = loadDailySnapshots(userId: uid).first(where: {
                $0.dateKey.replacingOccurrences(of: "-", with: "") == compactDate
            }) {
                return local.songs
            }
        }

        if let lockedCtx {
            let hNameTrimmed = entry.historyName.trimmingCharacters(in: .whitespacesAndNewlines)
            let primaryDate = compactDate.isEmpty ? isoDate : compactDate

            let cloudSongs: [Song] = (try? await sessionManager.authenticated(expectedContext: lockedCtx) { session in
                var sawInvalidSession = false
                var lastInvalidCode = 20010
                var lastInvalidMsg = ""

                func requestModeSong(
                    platform: String,
                    hName: String,
                    dateVal: String,
                    emptyJsonBody: Bool
                ) async -> [Song] {
                    var q: [String: String] = ["mode": "song", "platform": platform]
                    if !hName.isEmpty { q["history_name"] = hName }
                    if !dateVal.isEmpty { q["date"] = dateVal }
                    guard let resp = try? await self.transport.call(
                        path: "/everyday/api/v1/get_history",
                        session: session,
                        query: q,
                        body: emptyJsonBody ? .object([:]) : nil,
                        method: "POST",
                        headers: ["x-router": "everydayrec.service.kugou.com"],
                        idempotent: true
                    ) else { return [] }
                    if let code = resp.code, KugouProtocolConstants.sessionExpiredErrorCodes.contains(code) {
                        sawInvalidSession = true
                        lastInvalidCode = code
                        lastInvalidMsg = resp.errorMessage()
                        return []
                    }
                    let fromData = self.parseDailyRecommendSongs(resp.data)
                    return fromData.isEmpty ? self.parseDailyRecommendSongs(resp.body) : fromData
                }

                var candidates: [(String, String, String)] = [
                    ("ios", hNameTrimmed, primaryDate),
                    ("android", hNameTrimmed, primaryDate)
                ]
                if !isoDate.isEmpty && isoDate != primaryDate {
                    candidates.append(("ios", hNameTrimmed, isoDate))
                    candidates.append(("android", hNameTrimmed, isoDate))
                }
                if !compactDate.isEmpty && compactDate != hNameTrimmed {
                    candidates.append(("ios", compactDate, compactDate))
                    candidates.append(("android", "", compactDate))
                }

                var resolved: [Song] = []
                for (plat, hVal, dVal) in candidates {
                    if Task.isCancelled { break }
                    resolved = await requestModeSong(platform: plat, hName: hVal, dateVal: dVal, emptyJsonBody: false)
                    if !resolved.isEmpty { break }
                }
                if resolved.isEmpty && !primaryDate.isEmpty {
                    resolved = await requestModeSong(platform: "ios", hName: hNameTrimmed, dateVal: primaryDate, emptyJsonBody: true)
                    if resolved.isEmpty {
                        resolved = await requestModeSong(platform: "android", hName: hNameTrimmed, dateVal: primaryDate, emptyJsonBody: true)
                    }
                }
                if resolved.isEmpty && sawInvalidSession {
                    throw KugouApiError.apiFailure(code: lastInvalidCode, message: lastInvalidMsg.isEmpty ? "登录态需刷新" : lastInvalidMsg)
                }
                return resolved
            }) ?? []

            if !(await sessionManager.isCurrent(lockedCtx)) {
                return []
            }

            if !cloudSongs.isEmpty {
                var enriched = cloudSongs
                if let enrichFn = privilegeEnricher {
                    enriched = await enrichFn(cloudSongs)
                }
                saveDailySnapshot(
                    DailyRecommendSnapshot(
                        dateKey: isoDate.isEmpty ? entry.dateLabel : isoDate,
                        historyName: entry.historyName,
                        displayTitle: entry.displayTitle,
                        songs: enriched
                    ),
                    userId: uid
                )
                return enriched
            }
        }

        if let local = loadDailySnapshots(userId: uid).first(where: {
            $0.dateKey == entry.dateLabel
                || $0.dateKey == isoDate
                || $0.historyName == entry.historyName
                || (!compactDate.isEmpty && $0.dateKey.replacingOccurrences(of: "-", with: "") == compactDate)
        }) {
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

    // MARK: - Personal FM, Guess You Like & 5-Engine AI Recall (Aligned with MusicRepoFmAndRecommendApi.kt)

    public func fetchPersonalFm(
        size: Int = 20,
        mode: PersonalFmMode = .balanced,
        anchorSong: Song? = nil
    ) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let dev = await sessionManager.deviceIdentity()
        let batchIdx = personalFmCursor
        personalFmCursor += 1
        let clientTimeMs = Int64(Date().timeIntervalSince1970 * 1000)
        let uidNum = Int64(session?.userId ?? "") ?? 0
        let effectiveApiMode = mode == .discovery ? "small" : "normal"
        let reqPoolId: Int
        switch mode {
        case .familiar: reqPoolId = 1
        case .discovery: reqPoolId = 2
        case .balanced: reqPoolId = batchIdx % 3
        }

        let effectiveAnchor = (mode == .discovery) ? nil : (anchorSong ?? lastPersonalFmSong)

        var bodyDict: [String: KugouJSON] = [
            "appid": .int(Int64(KugouSigner.appID)),
            "clienttime": .int(clientTimeMs),
            "mid": .string(dev.mid),
            "action": .string("play"),
            "recommend_source_locked": .int(mode == .familiar ? 1 : 0),
            "song_pool_id": .int(Int64(reqPoolId)),
            "callerid": .int(0),
            "m_type": .int(1),
            "platform": .string("ios"),
            "area_code": .int(1),
            "remain_songcnt": .int(0),
            "clientver": .int(Int64(KugouSigner.clientVersion)),
            "is_overplay": .int(0),
            "mode": .string(effectiveApiMode),
            "fakem": .string("ca981cfc583a4c37f28d2d49000013c16a0a"),
            "key": .string(KugouSigner.paramsKey(clientTime: clientTimeMs))
        ]
        if let anchor = effectiveAnchor {
            if !anchor.hash.isEmpty {
                bodyDict["hash"] = .string(anchor.hash.lowercased())
            }
            let sid = anchor.audioId > 0 ? anchor.audioId : anchor.albumAudioId
            if sid > 0 {
                bodyDict["songid"] = .int(sid)
            }
        }
        if let session {
            bodyDict["userid"] = .int(uidNum)
            bodyDict["kguid"] = .int(uidNum)
            bodyDict["token"] = .string(session.token)
            bodyDict["vip_type"] = .int(6)
        }

        if let resp = try? await transport.callAdvanced(
            path: "/v2/personal_recommend",
            session: session,
            body: .object(bodyDict),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "persnfm.service.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ) {
            try resp.throwIfInvalidSession()
            let parsed = KugouSongParser.parseSongs(resp.data)
            let rawSongs = parsed.isEmpty ? KugouSongParser.parseSongs(resp.body) : parsed
            let playable = rawSongs.filter(\.hasCopyright)
            if !playable.isEmpty {
                let deduped = KugouSongParser.deduplicateSongs(playable)
                lastPersonalFmSong = deduped.last
                if let enrichFn = privilegeEnricher {
                    return await enrichFn(deduped)
                }
                return deduped
            }
        }

        return try await fetchGuessYouLike(minSize: size, userSeeds: anchorSong.map { [$0] } ?? [], noveltyMode: mode == .discovery)
    }

    /// Sends Personal FM like / dislike / skip feedback signal to Kugou personal FM service.
    @discardableResult
    public func submitPersonalFmFeedback(
        song: Song,
        isDislike: Bool,
        mode: PersonalFmMode = .balanced
    ) async -> Bool {
        guard let session = await sessionManager.context()?.session else { return false }
        let dev = await sessionManager.deviceIdentity()
        let clientTimeSec = Int64(Date().timeIntervalSince1970)
        let uidNum = Int64(session.userId) ?? 0
        let sid = song.audioId > 0 ? song.audioId : song.albumAudioId
        var bodyDict: [String: KugouJSON] = [
            "appid": .int(Int64(KugouSigner.appID)),
            "clientver": .int(Int64(KugouSigner.clientVersion)),
            "clienttime": .int(clientTimeSec),
            "mid": .string(dev.mid),
            "userid": .int(uidNum),
            "kguid": .int(uidNum),
            "token": .string(session.token),
            "action": .string(isDislike ? "dislike" : "like"),
            "song_pool_id": .int(Int64(mode.poolId)),
            "hash": .string(song.hash.lowercased()),
            "key": .string(KugouSigner.paramsKey(clientTime: clientTimeSec)),
            "platform": .string("ios"),
            "area_code": .int(1)
        ]
        if sid > 0 { bodyDict["songid"] = .int(sid) }
        do {
            let resp = try await transport.callAdvanced(
                path: "/v2/personal_recommend",
                session: session,
                body: .object(bodyDict),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                headers: ["x-router": "persnfm.service.kugou.com"],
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
        let cardId = noveltyMode ? "4" : String((batch % 3) + 1)
        let styleTags: String = {
            if noveltyMode {
                let g1 = Self.discoveryStyleTagGroups[batch % Self.discoveryStyleTagGroups.count]
                let g2 = Self.discoveryStyleTagGroups[(batch + 3) % Self.discoveryStyleTagGroups.count]
                return "\(g1),\(g2)"
            }
            return ""
        }()

        async let aiSongs = (try? recallConceptAiSongs(page: noveltyMode ? ((batch % 6) + 3) : ((batch % 5) + 1))) ?? []
        async let seedSongs = noveltyMode ? [] : ((try? recallAiSeedRecommend(seedSongs: Array(seeds.prefix(10)))) ?? [])
        async let cardSongs = (try? recallLegacySingleCard(cardId: cardId, seedSongs: noveltyMode ? [] : Array(seeds.prefix(6)))) ?? []
        async let styleSongs = (try? recallEverydayStyleSongs(tagIds: styleTags)) ?? []

        let combined = await (aiSongs + seedSongs + cardSongs + styleSongs).filter(\.hasCopyright)
        let deduped = Array(KugouSongParser.deduplicateSongs(combined).prefix(max(minSize, 20)))
        if !deduped.isEmpty, let enrichFn = privilegeEnricher {
            return await enrichFn(deduped)
        }
        return deduped
    }

    public func recordTasteSeeds(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        tasteSeedsCache = Array(KugouSongParser.deduplicateSongs(songs + tasteSeedsCache).prefix(80))
    }

    /// Engine 2: Collaborative filtering similar-style recall (`POST /recommend`, `x-router: songlistairec.kugou.com`).
    public func recallAiSeedRecommend(seedSongs: [Song]) async throws -> [Song] {
        let seedIds = Array(
            Set(seedSongs.compactMap { s -> Int64? in
                if s.albumAudioId > 0 { return s.albumAudioId }
                if s.audioId > 0 { return s.audioId }
                return nil
            }).prefix(10)
        )
        guard !seedIds.isEmpty else { return [] }

        let session = await sessionManager.context()?.session
        let dev = await sessionManager.deviceIdentity()
        let clientTimeMs = Int64(Date().timeIntervalSince1970 * 1000)
        let uidNum = Int64(session?.userId ?? "") ?? 0
        let recSource: [KugouJSON] = seedIds.map { .object(["ID": .int($0)]) }

        let body: KugouJSON = .object([
            "platform": .string("ios"),
            "clientver": .int(Int64(KugouSigner.clientVersion)),
            "clienttime": .int(clientTimeMs),
            "userid": .int(uidNum),
            "client_playlist": .array([]),
            "source_type": .int(2),
            "playlist_ver": .int(2),
            "area_code": .int(1),
            "appid": .int(Int64(KugouSigner.appID)),
            "key": .string(KugouSigner.paramsKey(clientTime: clientTimeMs)),
            "mid": .string(dev.mid),
            "recommend_source": .array(recSource)
        ])
        let resp = try await transport.callAdvanced(
            path: "/recommend",
            session: session,
            body: body,
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["x-router": "songlistairec.kugou.com"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let parsed = KugouSongParser.parseSongs(resp.data)
        return (parsed.isEmpty ? KugouSongParser.parseSongs(resp.body) : parsed).filter(\.hasCopyright)
    }

    /// Engine 3: Concept Edition native AI personalized recall (`POST /concepts/v1/ai/recommend_song`).
    public func recallConceptAiSongs(page: Int = 1) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let body: KugouJSON = .object([
            "apiver": .int(2),
            "source": .int(2),
            "pagesize": .int(30),
            "page": .int(Int64(max(1, page)))
        ])
        let resp = try await transport.callAdvanced(
            path: "/concepts/v1/ai/recommend_song",
            session: session,
            body: body,
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let parsed = KugouSongParser.parseSongs(resp.data)
        return (parsed.isEmpty ? KugouSongParser.parseSongs(resp.body) : parsed).filter(\.hasCopyright)
    }

    /// Engine 4: Single-card recommendation (`POST /singlecardrec.service/v1/single_card_recommend`).
    public func recallLegacySingleCard(cardId: String, seedSongs: [Song] = []) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let dev = await sessionManager.deviceIdentity()
        let clientTimeMs = Int64(Date().timeIntervalSince1970 * 1000)
        let uidNum = Int64(session?.userId ?? "") ?? 0

        let clientPlaylist: [KugouJSON] = seedSongs.prefix(6).compactMap { s in
            guard !s.hash.isEmpty else { return nil }
            var item: [String: KugouJSON] = ["hash": .string(s.hash.lowercased())]
            let aid = s.albumAudioId > 0 ? s.albumAudioId : s.audioId
            if aid > 0 { item["album_audio_id"] = .int(aid) }
            return .object(item)
        }

        let body: KugouJSON = .object([
            "appid": .int(Int64(KugouSigner.appID)),
            "clientver": .int(Int64(KugouSigner.clientVersion)),
            "platform": .string("android"),
            "clienttime": .int(clientTimeMs),
            "userid": .int(uidNum),
            "key": .string(KugouSigner.paramsKey(clientTime: clientTimeMs)),
            "fakem": .string("60f7ebf1f812edbac3c63a7310001701760f"),
            "area_code": .int(1),
            "mid": .string(dev.mid),
            "uuid": .string("-"),
            "client_playlist": .array(clientPlaylist),
            "u_info": .string("a0c35cd40af564444b5584c2754dedec")
        ])

        let resp = try await transport.callAdvanced(
            path: "/singlecardrec.service/v1/single_card_recommend",
            session: session,
            query: [
                "card_id": cardId,
                "fakem": "60f7ebf1f812edbac3c63a7310001701760f",
                "area_code": "1",
                "platform": "ios"
            ],
            body: body,
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let parsed = KugouSongParser.parseSongs(resp.data)
        return (parsed.isEmpty ? KugouSongParser.parseSongs(resp.body) : parsed).filter(\.hasCopyright)
    }

    /// Engine 5: Style daily recommend (`POST /everydayrec.service/everyday_style_recommend`).
    public func recallEverydayStyleSongs(tagIds: String) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let resp = try await transport.callAdvanced(
            path: "/everydayrec.service/everyday_style_recommend",
            session: session,
            query: ["tagids": tagIds],
            body: .object([:]),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        )
        let parsed = parseDailyRecommendSongs(resp.data)
        return (parsed.isEmpty ? parseDailyRecommendSongs(resp.body) : parsed).filter(\.hasCopyright)
    }

    // MARK: - 65 Official Top Ranks (ocean/v6 + CDN fallback + Shell Filter + Bounded-3 Top-3 Backfill)

    public func fetchRankList() async throws -> [RankItem] {
        let session = await sessionManager.context()?.session
        let minuteStamp = String(Int64(Date().timeIntervalSince1970 / 60))
        let todayKey = KugouSongParser.chinaTodayDateKey()

        // Primary channel: HTTPS signed gateway /ocean/v6/rank/list (apiver=20, clientver=20809 -> all 65 official charts)
        var rawRanks: [RankItem] = []
        if let gwResp = try? await transport.callAdvanced(
            path: "/ocean/v6/rank/list",
            session: session,
            query: [
                "plat": "2",
                "withsong": "1",
                "parentid": "0",
                "showtype": "2",
                "apiver": "20",
                "clientver": "20809",
                "area_code": "1"
            ],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ), gwResp.success {
            let infoArr = gwResp.data.obj("data")?.objects("info") ?? gwResp.data.objects("info")
            rawRanks = parseRankItems(from: infoArr, todayKeySuffix: todayKey)
        }

        // Fallback channel: HTTPS CDN /api/v3/rank/list (version=20809, apiver=25)
        if rawRanks.isEmpty {
            if let cdnResp = try? await transport.callAdvanced(
                path: "/api/v3/rank/list",
                query: [
                    "version": "20809",
                    "plat": "2",
                    "showtype": "2",
                    "withsong": "1",
                    "parentid": "0",
                    "apiver": "25",
                    "area_code": "1",
                    "_t": minuteStamp
                ],
                host: "https://mobilecdnbj.kugou.com",
                method: "GET",
                sign: false,
                includeDefaultParams: false,
                idempotent: true
            ), cdnResp.success {
                let infoArr = cdnResp.data.obj("data")?.objects("info")
                    ?? cdnResp.data.objects("info")
                    + cdnResp.body.objects("info")
                rawRanks = parseRankItems(from: infoArr, todayKeySuffix: todayKey)
            }
        }

        let sortedRaw = rawRanks.sorted { lhs, rhs in
            let lPri = Self.rankSortOrderKey(lhs)
            let rPri = Self.rankSortOrderKey(rhs)
            if lPri != rPri { return lPri < rPri }
            return lhs.rankId < rhs.rankId
        }
        let baseList = sortedRaw.isEmpty ? Self.defaultRanks() : sortedRaw

        // Bounded-3 concurrency Top-3 preview backfill for up to 8 playable ranks lacking previews
        let missingItems = Array(baseList.filter { $0.topSongsPreview.isEmpty }.prefix(8))
        guard !missingItems.isEmpty else { return baseList }

        var patchedById: [Int: RankItem] = [:]
        await withTaskGroup(of: (Int, RankItem)?.self) { group in
            var active = 0
            for item in missingItems {
                if active >= 3 {
                    if let res = await group.next(), let (rid, updated) = res {
                        patchedById[rid] = updated
                    }
                    active -= 1
                }
                active += 1
                group.addTask {
                    guard let liveTop = try? await self.fetchRankSongs(
                        rankId: item.rankId,
                        page: 1,
                        pageSize: 5,
                        volId: nil,
                        apiRankType: item.apiRankType,
                        enrichPrivilege: false
                    ), !liveTop.isEmpty else { return nil }
                    let previewLines = liveTop.prefix(3).map { s -> String in
                        if !s.artist.isEmpty && !s.title.contains(s.artist) {
                            return "\(s.title) - \(s.artist)"
                        }
                        return s.title
                    }
                    let liveCover = liveTop.first(where: { !$0.coverUrl.isEmpty })?.coverUrl ?? ""
                    var updated = item
                    updated.topSongsPreview = previewLines
                    if !liveCover.isEmpty && (item.coverUrl.isEmpty || item.coverUrl.contains("20210729")) {
                        updated.coverUrl = liveCover
                    }
                    return (item.rankId, updated)
                }
            }
            for await res in group {
                if let (rid, updated) = res {
                    patchedById[rid] = updated
                }
            }
        }

        return baseList.map { patchedById[$0.rankId] ?? $0 }
    }

    /// Fetches up to 6 years of historical chart issues/volumes (`/ocean/v6/rank/vol` -> CDN fallback).
    public func fetchRankVolumes(rankId: Int, apiRankType: Int = 1) async throws -> [RankVolumeYearGroup] {
        let session = await sessionManager.context()?.session
        let effectiveType = max(1, apiRankType == 1 ? resolveRankApiType(rankId) : apiRankType)

        if let gwResp = try? await transport.callAdvanced(
            path: "/ocean/v6/rank/vol",
            session: session,
            query: [
                "plat": "2",
                "rankid": String(rankId),
                "rank_cid": "0",
                "ranktype": String(effectiveType),
                "type": "0"
            ],
            host: KugouTransport.defaultGatewayHost,
            method: "GET",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ), gwResp.success {
            let groups = parseRankVolumeYearGroups(gwResp.data, rankId: rankId, apiRankType: effectiveType)
            if !groups.isEmpty { return groups }
        }

        let minuteStamp = String(Int64(Date().timeIntervalSince1970 / 60))
        let cdnResp = try await transport.callAdvanced(
            path: "/api/v3/rank/vol",
            query: [
                "plat": "2",
                "rankid": String(rankId),
                "ranktype": String(effectiveType),
                "with_res_tag": "0",
                "_t": minuteStamp
            ],
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        )
        return parseRankVolumeYearGroups(cdnResp.data, rankId: rankId, apiRankType: effectiveType)
    }

    public func cachedRankSongTrends(rankId: Int, volId: Int = 0) -> [String: RankSongTrend] {
        rankSongTrendCache["\(rankId)_\(max(0, volId))"] ?? [:]
    }

    /// 3-channel real-time rank songs fetcher aligned 1:1 with Android `rankSongsImpl`:
    /// 1. CDN `GET /api/v3/rank/song` (`version=20809, plat=2`, optional `volid` + latest fallback);
    /// 2. Gateway `POST /openapi/kmr/v2/rank/audio` (`kg-tid: 369`, NO `x-router` header!);
    /// 3. Mobile web `https://m.kugou.com/rank/info/` (latest issue only).
    public func fetchRankSongs(
        rankId: Int,
        page: Int = 1,
        pageSize: Int = 100,
        volId: Int? = nil,
        apiRankType: Int? = nil,
        enrichPrivilege: Bool = true
    ) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let minuteStamp = String(Int64(Date().timeIntervalSince1970 / 60))
        let effectiveRankType = max(1, apiRankType ?? resolveRankApiType(rankId))
        let targetVolId: Int
        if let volId, volId > 0 {
            targetVolId = volId
        } else {
            targetVolId = await resolveLatestRankVolId(rankId: rankId)
        }
        let trendVolKey = (volId != nil && (volId ?? 0) > 0) ? (volId ?? 0) : 0
        let reqPage = max(1, page)
        let reqSize = min(max(pageSize, 5), 100)

        // Channel 1: CDN /api/v3/rank/song
        var cdnQuery: [String: String] = [
            "version": "20809",
            "ranktype": String(effectiveRankType),
            "rankid": String(rankId),
            "page": String(reqPage),
            "pagesize": String(reqSize),
            "plat": "2",
            "area_code": "1",
            "_t": minuteStamp
        ]
        if targetVolId > 0 {
            cdnQuery["volid"] = String(targetVolId)
        }
        var cdnSongs: [Song] = []
        if let resp = try? await transport.callAdvanced(
            path: "/api/v3/rank/song",
            query: cdnQuery,
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        ), resp.success {
            captureRankSongTrends(resp.data, rankId: rankId, volId: trendVolKey, page: reqPage, pageSize: reqSize)
            cdnSongs = KugouSongParser.parseSongs(resp.data)
        }

        // Latest issue fallback without volid
        if cdnSongs.isEmpty && targetVolId > 0 && (volId == nil || (volId ?? 0) <= 0) {
            cdnQuery.removeValue(forKey: "volid")
            if let resp = try? await transport.callAdvanced(
                path: "/api/v3/rank/song",
                query: cdnQuery,
                host: "https://mobilecdnbj.kugou.com",
                method: "GET",
                sign: false,
                includeDefaultParams: false,
                idempotent: true
            ), resp.success {
                captureRankSongTrends(resp.data, rankId: rankId, volId: trendVolKey, page: reqPage, pageSize: reqSize)
                cdnSongs = KugouSongParser.parseSongs(resp.data)
            }
        }

        if !cdnSongs.isEmpty {
            if enrichPrivilege, let enrichFn = privilegeEnricher {
                return await enrichFn(cdnSongs)
            }
            return cdnSongs
        }

        // Channel 2: KMR gateway POST /openapi/kmr/v2/rank/audio (kg-tid: 369, NEVER pass x-router)
        if let gwResp = try? await transport.callAdvanced(
            path: "/openapi/kmr/v2/rank/audio",
            session: session,
            body: .object([
                "show_portrait_mv": .int(1),
                "show_type_total": .int(1),
                "filter_original_remarks": .int(1),
                "area_code": .int(1),
                "pagesize": .int(Int64(reqSize)),
                "rank_cid": .int(Int64(targetVolId)),
                "type": .int(1),
                "page": .int(Int64(reqPage)),
                "rank_id": .int(Int64(rankId))
            ]),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            headers: ["kg-tid": "369"],
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ), gwResp.success {
            captureRankSongTrends(gwResp.data, rankId: rankId, volId: trendVolKey, page: reqPage, pageSize: reqSize)
            let parsed = KugouSongParser.parseSongs(gwResp.data)
            let gwSongs = parsed.isEmpty ? KugouSongParser.parseSongs(gwResp.body) : parsed
            if !gwSongs.isEmpty {
                if enrichPrivilege, let enrichFn = privilegeEnricher {
                    return await enrichFn(gwSongs)
                }
                return gwSongs
            }
        }

        // Channel 3: Mobile web m.kugou.com/rank/info/ (latest only)
        if let volId, volId > 0 { return [] }
        if let mResp = try? await transport.callAdvanced(
            path: "/rank/info/",
            query: [
                "rankid": String(rankId),
                "page": String(reqPage),
                "json": "true",
                "_t": minuteStamp
            ],
            host: "https://m.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        ), mResp.success {
            let songsObj = mResp.data.obj("songs") ?? mResp.data
            let mSongs = KugouSongParser.parseSongs(songsObj)
            if enrichPrivilege && !mSongs.isEmpty, let enrichFn = privilegeEnricher {
                return await enrichFn(mSongs)
            }
            return mSongs
        }

        return []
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

    // MARK: - New Song Express (POST /musicadservice/container/v1/newsong_publish + 7-Day Recency Audit)

    public func fetchNewSongExpress(
        language: NewSongLanguage = .chinese,
        size: Int = 100,
        page: Int = 1
    ) async throws -> [Song] {
        let session = await sessionManager.context()?.session
        let uidNum = Int64(session?.userId ?? "") ?? 0
        let todayIso = KugouSongParser.chinaTodayDateKey()
        let windowStartIso = Self.isoDateDaysAgo(6)

        func fetchPublishContainer(rankId: Int, targetPage: Int, pageSize: Int = 40) async -> [Song] {
            guard let resp = try? await transport.callAdvanced(
                path: "/musicadservice/container/v1/newsong_publish",
                session: session,
                body: .object([
                    "rank_id": .int(Int64(rankId)),
                    "userid": .int(uidNum),
                    "page": .int(Int64(targetPage)),
                    "pagesize": .int(Int64(pageSize)),
                    "tags": .array([])
                ]),
                host: KugouTransport.defaultGatewayHost,
                method: "POST",
                sign: true,
                includeDefaultParams: true,
                idempotent: true
            ), resp.success else { return [] }
            let parsed = KugouSongParser.parseSongs(resp.data)
            return parsed.isEmpty ? KugouSongParser.parseSongs(resp.body) : parsed
        }

        struct TaggedCandidate: Sendable {
            let song: Song
            let fromPrimaryContainer: Bool
            let sourceChartRankId: Int
        }

        func interleave(_ lists: [[TaggedCandidate]]) -> [TaggedCandidate] {
            let maxLen = lists.map(\.count).max() ?? 0
            var out: [TaggedCandidate] = []
            for i in 0 ..< maxLen {
                for l in lists where i < l.count {
                    out.append(l[i])
                }
            }
            return out
        }

        let taggedCandidates: [TaggedCandidate]
        switch language {
        case .chinese:
            async let p1 = fetchPublishContainer(rankId: 21608, targetPage: 1)
            async let p2 = fetchPublishContainer(rankId: 21608, targetPage: 2)
            async let p3 = fetchPublishContainer(rankId: 21608, targetPage: 3)
            async let chart = (try? fetchRankSongs(rankId: 31308, page: 1, pageSize: 80, enrichPrivilege: false)) ?? []
            let primary = await (p1 + p2 + p3).map { TaggedCandidate(song: $0, fromPrimaryContainer: true, sourceChartRankId: 21608) }
            let chartItems = await chart.map { TaggedCandidate(song: $0, fromPrimaryContainer: false, sourceChartRankId: 31308) }
            taggedCandidates = primary + chartItems

        case .western:
            async let p1 = fetchPublishContainer(rankId: 21609, targetPage: 1)
            async let p2 = fetchPublishContainer(rankId: 21609, targetPage: 2)
            async let p3 = fetchPublishContainer(rankId: 21609, targetPage: 3)
            async let chart = (try? fetchRankSongs(rankId: 31310, page: 1, pageSize: 80, enrichPrivilege: false)) ?? []
            async let bb = (try? fetchRankSongs(rankId: 4681, page: 1, pageSize: 40, enrichPrivilege: false)) ?? []
            let primary = await (p1 + p2 + p3).map { TaggedCandidate(song: $0, fromPrimaryContainer: true, sourceChartRankId: 21609) }
            let c1 = await chart.map { TaggedCandidate(song: $0, fromPrimaryContainer: false, sourceChartRankId: 31310) }
            let c2 = await bb.map { TaggedCandidate(song: $0, fromPrimaryContainer: false, sourceChartRankId: 4681) }
            taggedCandidates = primary + c1 + c2

        case .jpkr:
            async let p1 = fetchPublishContainer(rankId: 21610, targetPage: 1)
            async let p2 = fetchPublishContainer(rankId: 21610, targetPage: 2)
            async let jpNew = (try? fetchRankSongs(rankId: 31312, page: 1, pageSize: 80, enrichPrivilege: false)) ?? []
            async let krNew = (try? fetchRankSongs(rankId: 31311, page: 1, pageSize: 80, enrichPrivilege: false)) ?? []
            async let jpOricon = (try? fetchRankSongs(rankId: 4673, page: 1, pageSize: 50, enrichPrivilege: false)) ?? []
            async let krMelon = (try? fetchRankSongs(rankId: 38623, page: 1, pageSize: 40, enrichPrivilege: false)) ?? []
            taggedCandidates = await interleave([
                (p1 + p2).map { TaggedCandidate(song: $0, fromPrimaryContainer: true, sourceChartRankId: 21610) },
                jpNew.map { TaggedCandidate(song: $0, fromPrimaryContainer: false, sourceChartRankId: 31312) },
                krNew.map { TaggedCandidate(song: $0, fromPrimaryContainer: false, sourceChartRankId: 31311) },
                jpOricon.map { TaggedCandidate(song: $0, fromPrimaryContainer: false, sourceChartRankId: 4673) },
                krMelon.map { TaggedCandidate(song: $0, fromPrimaryContainer: false, sourceChartRankId: 38623) }
            ])

        case .cantonese:
            async let p1 = fetchPublishContainer(rankId: 21611, targetPage: 1)
            async let p2 = fetchPublishContainer(rankId: 21611, targetPage: 2)
            async let p3 = fetchPublishContainer(rankId: 21611, targetPage: 3)
            async let chart = (try? fetchRankSongs(rankId: 31313, page: 1, pageSize: 80, enrichPrivilege: false)) ?? []
            let primary = await (p1 + p2 + p3).map { TaggedCandidate(song: $0, fromPrimaryContainer: true, sourceChartRankId: 21611) }
            let chartItems = await chart.map { TaggedCandidate(song: $0, fromPrimaryContainer: false, sourceChartRankId: 31313) }
            taggedCandidates = primary + chartItems
        }

        var originMap: [String: TaggedCandidate] = [:]
        var deduped: [Song] = []
        for tc in taggedCandidates {
            let key = (tc.song.hash.isEmpty ? tc.song.id : tc.song.hash).lowercased()
            if !key.isEmpty && originMap[key] == nil {
                originMap[key] = tc
                deduped.append(tc.song)
            }
        }

        // Batch enrich privilege + album publish_date & language
        var enriched = deduped
        if let enrichFn = privilegeEnricher, !enriched.isEmpty {
            enriched = await enrichFn(enriched)
        }
        enriched = await enrichSongsPublishDateByAlbums(enriched)

        func isWithinSevenDays(_ pub: String) -> Bool {
            guard pub.count == 10 else { return false }
            return pub >= windowStartIso && pub <= todayIso
        }

        var verified = enriched.filter { song in
            guard song.hasCopyright, isWithinSevenDays(song.publishDate) else { return false }
            let key = (song.hash.isEmpty ? song.id : song.hash).lowercased()
            let origin = originMap[key]
            return matchesNewSongLanguage(
                song: song,
                language: language,
                isFromPrimaryContainer: origin?.fromPrimaryContainer ?? true,
                sourceChartRankId: origin?.sourceChartRankId ?? 0
            )
        }

        // Fallback: if strict 7-day container returned empty (e.g. gateway degraded), fallback to legacy CDN newsong
        if verified.isEmpty {
            if let cdnResp = try? await transport.callAdvanced(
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
            ) {
                verified = KugouSongParser.parseSongs(cdnResp.data).filter(\.hasCopyright)
            }
        }

        let sorted = KugouSongParser.deduplicateSongs(verified).sorted { lhs, rhs in
            if lhs.publishDate != rhs.publishDate { return lhs.publishDate > rhs.publishDate }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        let pageOffset = max(0, page - 1) * 10
        let sliced = pageOffset < sorted.count ? Array(sorted.dropFirst(pageOffset)) : sorted
        return Array(sliced.prefix(max(1, size)))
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

    // MARK: - Private Publish-Date & Language Enrichment (`/kmr/v2/albums` + `/kmr/v2/audio`)

    private func enrichSongsPublishDateByAlbums(_ songs: [Song]) async -> [Song] {
        let session = await sessionManager.context()?.session
        let missingAlbumIds = Array(
            Set(songs.compactMap { s -> String? in
                guard s.publishDate.isEmpty else { return nil }
                let aid = s.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !aid.isEmpty && aid != "0" && albumPublishDateCache[aid] == nil else { return nil }
                return aid
            })
        )

        if !missingAlbumIds.isEmpty {
            let chunks = stride(from: 0, to: missingAlbumIds.count, by: 45).map {
                Array(missingAlbumIds[$0 ..< min($0 + 45, missingAlbumIds.count)])
            }
            await withTaskGroup(of: [(String, String, String)].self) { group in
                for chunk in chunks {
                    group.addTask {
                        let items: [KugouJSON] = chunk.map { aid in
                            if let num = Int64(aid) {
                                return .object(["album_id": .int(num)])
                            }
                            return .object(["album_id": .string(aid)])
                        }
                        guard let resp = try? await self.transport.callAdvanced(
                            path: "/kmr/v2/albums",
                            session: session,
                            body: .object([
                                "data": .array(items),
                                "is_buy": .int(0),
                                "fields": .string("album_id,album_name,publish_date,sizable_cover,author_name,language")
                            ]),
                            host: KugouTransport.defaultGatewayHost,
                            method: "POST",
                            headers: [
                                "x-router": "openapi.kugou.com",
                                "kg-tid": "255"
                            ],
                            sign: true,
                            includeDefaultParams: true,
                            idempotent: true
                        ) else { return [] }
                        let arr = resp.data.objects("data") + resp.body.objects("data")
                        return arr.compactMap { obj in
                            let aid = (obj.text("album_id") ?? obj.text("albumid") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !aid.isEmpty else { return nil }
                            let pub = KugouSongParser.normalizePublishDate(
                                obj.text("publish_date") ?? obj.text("publishtime") ?? obj.text("publish_time")
                            )
                            let lang = (obj.text("language") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            return (aid, pub, lang)
                        }
                    }
                }
                for await batch in group {
                    for (aid, pub, lang) in batch {
                        if !pub.isEmpty { albumPublishDateCache[aid] = pub }
                        if !lang.isEmpty { albumLanguageCache[aid] = lang }
                    }
                }
            }
        }

        let afterAlbum = songs.map { s -> Song in
            guard s.publishDate.isEmpty else { return s }
            let aid = s.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
            if let pub = albumPublishDateCache[aid], !pub.isEmpty {
                var copy = s
                copy.publishDate = pub
                return copy
            }
            return s
        }

        let stillMissingIds = Array(
            Set(afterAlbum.compactMap { s -> Int64? in
                guard s.publishDate.isEmpty && s.albumAudioId > 0 else { return nil }
                return albumPublishDateCache["aaid_\(s.albumAudioId)"] == nil ? s.albumAudioId : nil
            })
        )
        if !stillMissingIds.isEmpty {
            let chunks = stride(from: 0, to: stillMissingIds.count, by: 40).map {
                Array(stillMissingIds[$0 ..< min($0 + 40, stillMissingIds.count)])
            }
            await withTaskGroup(of: [(String, String, String)].self) { group in
                for chunk in chunks {
                    group.addTask {
                        let dataArr: [KugouJSON] = chunk.map { .object(["entity_id": .int($0)]) }
                        guard let resp = try? await self.transport.callAdvanced(
                            path: "/kmr/v2/audio",
                            session: session,
                            body: .object([
                                "data": .array(dataArr),
                                "fields": .string("base,album_info")
                            ]),
                            host: KugouTransport.defaultGatewayHost,
                            method: "POST",
                            headers: [
                                "x-router": "openapi.kugou.com",
                                "kg-tid": "36"
                            ],
                            sign: true,
                            includeDefaultParams: true,
                            idempotent: true
                        ) else { return [] }
                        let arr = resp.data.objects("data") + resp.body.objects("data")
                        return arr.compactMap { item in
                            let baseObj = item.obj("base") ?? item
                            let albObj = item.obj("album_info")
                            let aaid = baseObj.int64("album_audio_id")
                                ?? item.int64("album_audio_id")
                                ?? item.int64("entity_id")
                                ?? 0
                            guard aaid > 0 else { return nil }
                            let pub = KugouSongParser.normalizePublishDate(
                                baseObj.text("publish_date") ?? baseObj.text("publish_time")
                                    ?? albObj?.text("publish_date") ?? item.text("publish_date")
                            )
                            let lang = (baseObj.text("language") ?? albObj?.text("language") ?? item.text("language") ?? "")
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            return ("aaid_\(aaid)", pub, lang)
                        }
                    }
                }
                for await batch in group {
                    for (k, pub, lang) in batch {
                        if !pub.isEmpty { albumPublishDateCache[k] = pub }
                        if !lang.isEmpty { albumLanguageCache[k] = lang }
                    }
                }
            }
        }

        return afterAlbum.map { s -> Song in
            guard s.publishDate.isEmpty && s.albumAudioId > 0 else { return s }
            if let pub = albumPublishDateCache["aaid_\(s.albumAudioId)"], !pub.isEmpty {
                var copy = s
                copy.publishDate = pub
                return copy
            }
            return s
        }
    }

    private func matchesNewSongLanguage(
        song: Song,
        language: NewSongLanguage,
        isFromPrimaryContainer: Bool,
        sourceChartRankId: Int
    ) -> Bool {
        let rawLang = (
            albumLanguageCache[song.albumId.trimmingCharacters(in: .whitespacesAndNewlines)]
                ?? albumLanguageCache["aaid_\(song.albumAudioId)"]
                ?? song.language
        ).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let combined = "\(song.title) \(song.artist) \(song.album)"
        let hasKana = combined.unicodeScalars.contains { (0x3040 ... 0x30FF).contains($0.value) }
        let hasHangul = combined.unicodeScalars.contains { (0xAC00 ... 0xD7AF).contains($0.value) }
        let hasHan = combined.unicodeScalars.contains { (0x4E00 ... 0x9FFF).contains($0.value) }
        let hasLatin = combined.unicodeScalars.contains { (0x41 ... 0x5A).contains($0.value) || (0x61 ... 0x7A).contains($0.value) }

        switch language {
        case .chinese:
            if hasKana || hasHangul { return false }
            if !rawLang.isEmpty {
                if ["日", "韩", "英", "法", "德", "西", "俄", "泰"].contains(where: { rawLang.contains($0) }) { return false }
                if ["国", "华", "中", "普"].contains(where: { rawLang.contains($0) }) { return true }
            }
            return isFromPrimaryContainer ? true : hasHan
        case .western:
            if hasKana || hasHangul { return false }
            if !rawLang.isEmpty {
                if ["国", "华", "粤", "日", "韩", "中", "闽"].contains(where: { rawLang.contains($0) }) { return false }
                if ["英", "欧", "美", "法", "西", "德", "意", "拉丁"].contains(where: { rawLang.contains($0) }) { return true }
            }
            let artistHasLatin = song.artist.unicodeScalars.contains { (0x41 ... 0x5A).contains($0.value) || (0x61 ... 0x7A).contains($0.value) }
            let artistHasHan = song.artist.unicodeScalars.contains { (0x4E00 ... 0x9FFF).contains($0.value) }
            return isFromPrimaryContainer ? !(hasHan && !artistHasLatin) : (hasLatin && !artistHasHan)
        case .jpkr:
            if !rawLang.isEmpty {
                if rawLang.contains("日") || rawLang.contains("韩") { return true }
                if ["国", "华", "粤", "中", "闽"].contains(where: { rawLang.contains($0) }) { return false }
            }
            if hasKana || hasHangul { return true }
            if [31312, 4673, 31311, 38623].contains(sourceChartRankId) || isFromPrimaryContainer {
                return !rawLang.contains("国") && !rawLang.contains("华") && !rawLang.contains("粤")
            }
            return false
        case .cantonese:
            if hasKana || hasHangul { return false }
            if !rawLang.isEmpty {
                if rawLang.contains("粤") { return true }
                if ["日", "韩", "英", "国", "普"].contains(where: { rawLang.contains($0) }) { return false }
            }
            return (isFromPrimaryContainer || sourceChartRankId == 31313) ? true : hasHan
        }
    }

    // MARK: - Private Rank Parsing & Volume Helpers

    private func resolveRankApiType(_ rankId: Int) -> Int {
        if let cached = rankApiTypeMap[rankId], cached > 0 { return cached }
        return (rankId == 6666 || rankId == 8888) ? 2 : 1
    }

    private func resolveLatestRankVolId(rankId: Int, forceRefresh: Bool = false) async -> Int {
        let todayKey = "\(rankId)_\(KugouSongParser.chinaTodayDateKey())"
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let ttlMs = rankHighFreqIds.contains(rankId) ? Self.highFreqRankVolTtlMs : Self.standardRankVolTtlMs
        if !forceRefresh,
           let cached = rankLatestVolMap[todayKey], cached > 0,
           let fetchedAt = rankLatestVolFetchedAtMap[todayKey],
           fetchedAt == 0 || (nowMs - fetchedAt) < ttlMs {
            return cached
        }
        let minuteStamp = String(nowMs / 60_000)
        let effectiveType = resolveRankApiType(rankId)
        if let resp = try? await transport.callAdvanced(
            path: "/api/v3/rank/vol",
            query: [
                "plat": "2",
                "ranktype": String(effectiveType),
                "rankid": String(rankId),
                "with_res_tag": "0",
                "_t": minuteStamp
            ],
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        ), resp.success {
            let groups = parseRankVolumeYearGroups(resp.data, rankId: rankId, apiRankType: effectiveType)
            if let vid = groups.first?.volumes.first?.volId, vid > 0 {
                rankLatestVolMap[todayKey] = vid
                rankLatestVolFetchedAtMap[todayKey] = nowMs
                return vid
            }
        }
        return 0
    }

    private func parseRankItems(from rawArray: [KugouJSON], todayKeySuffix: String) -> [RankItem] {
        var flat: [KugouJSON] = []
        for obj in rawArray {
            let children = obj.objects("children")
            if !children.isEmpty { flat.append(contentsOf: children) }
            if obj.number("rankid") != nil { flat.append(obj) }
        }

        var ranks: [RankItem] = []
        var seen = Set<Int>()
        for obj in flat {
            guard let rankId = obj.number("rankid"), rankId > 0, seen.insert(rankId).inserted else { continue }
            let name = (obj.text("rankname") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            let customType = obj.number("custom_type") ?? 0
            let apiRankTypeRaw = obj.number("ranktype") ?? ((rankId == 6666 || rankId == 8888) ? 2 : 1)
            let jumpUrl = (obj.text("jump_url") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let previewObjs = obj.objects("songinfo") + obj.objects("songs")
            if Self.isExcludedNonPlayableRank(
                rankId: rankId,
                rankName: name,
                customType: customType,
                apiRankTypeRaw: apiRankTypeRaw,
                hasPreviewSongs: !previewObjs.isEmpty,
                jumpUrl: jumpUrl
            ) {
                continue
            }

            let apiRankType = max(1, apiRankTypeRaw)
            rankApiTypeMap[rankId] = apiRankType

            let volId = obj.number("rank_cid") ?? obj.number("volid") ?? 0
            if volId > 0 {
                let volKey = "\(rankId)_\(todayKeySuffix)"
                rankLatestVolMap[volKey] = volId
                rankLatestVolFetchedAtMap[volKey] = Int64(Date().timeIntervalSince1970 * 1000)
            }

            let rawImg = obj.text("imgurl") ?? obj.text("pic") ?? obj.text("banner7url") ?? obj.text("album_img")
            let rawBanner = obj.text("banner_9") ?? obj.text("banner7url") ?? obj.text("bannerurl") ?? rawImg
            let cover = KugouSongParser.imageUrl(rawImg, size: 400)
            let banner = KugouSongParser.imageUrl(rawBanner, size: 640)
            let rawFreq = (obj.text("update_frequency") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let freq = rawFreq.isEmpty ? "每日更新" : rawFreq
            let freqType = obj.number("update_frequency_type") ?? 0
            if freqType == 1 || freqType == 12 || freq.contains("实时") || freq.contains("小时") {
                rankHighFreqIds.insert(rankId)
            }

            let classify = obj.number("classify") ?? 0
            let category = Self.mapOfficialRankCategory(classify: classify, rankName: name)
            let totalCount = max(
                1,
                obj.obj("extra")?.obj("resp")?.number("all_total")
                    ?? obj.number("songcount")
                    ?? obj.number("count")
                    ?? (name.contains("500") ? 500 : 100)
            )
            let topSongs = previewObjs.prefix(3).compactMap { s -> String? in
                let sName = (s.text("songname") ?? s.text("name") ?? s.text("audio_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sName.isEmpty else { return nil }
                let singer = (s.text("author") ?? s.text("singername") ?? s.text("author_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !singer.isEmpty && !sName.contains(singer) { return "\(sName) - \(singer)" }
                return sName
            }

            ranks.append(
                RankItem(
                    rankId: rankId,
                    rankName: name,
                    coverUrl: cover,
                    updateFrequency: freq,
                    topSongsPreview: topSongs,
                    rankType: classify > 0 ? classify : 1,
                    category: category,
                    totalSongs: totalCount,
                    apiRankType: apiRankType,
                    intro: (obj.text("intro") ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    bannerUrl: banner,
                    isVol: (obj.number("isvol") ?? 0) == 1,
                    latestVolId: max(0, volId),
                    publishDate: KugouSongParser.normalizePublishDate(
                        obj.text("rank_id_publish_date") ?? obj.text("pub_time") ?? obj.text("update_time")
                    ),
                    isCityRank: (obj.number("is_city_rank") ?? 0) == 1,
                    playTimes: max(0, obj.int64("play_times") ?? 0)
                )
            )
        }
        return ranks
    }

    private func parseRankVolumeYearGroups(_ root: KugouJSON, rankId: Int, apiRankType: Int) -> [RankVolumeYearGroup] {
        let infoArr = root.obj("data")?.objects("info")
            ?? (root.objects("info") + root.objects("vol_list"))
        var groups: [RankVolumeYearGroup] = []
        var flatVols: [RankVolumeItem] = []

        for grp in infoArr.prefix(8) {
            let nested = grp.objects("vols")
            if !nested.isEmpty {
                let year = (grp.text("year") ?? grp.number("year").map(String.init) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let vols = nested.compactMap { v -> RankVolumeItem? in
                    guard let vid = v.number("volid") ?? v.number("rank_cid"), vid > 0 else { return nil }
                    let vName = (v.text("volname") ?? v.text("voltitle") ?? v.text("name") ?? "第\(vid)期")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let rawDate = v.text("volname2")
                        ?? v.text("voltime").map { String($0.prefix(10)) }
                        ?? v.text("date")
                        ?? v.text("publish_date")
                        ?? v.text("outer_text")?.replacingOccurrences(of: " 更新", with: "")
                        ?? ""
                    return RankVolumeItem(
                        volId: vid,
                        volName: vName,
                        year: year,
                        dateText: rawDate.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
                if !vols.isEmpty {
                    groups.append(RankVolumeYearGroup(year: year.isEmpty ? "往期" : year, volumes: vols))
                }
            } else if let vid = grp.number("volid") ?? grp.number("rank_cid"), vid > 0 {
                let year = (grp.text("year") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let vName = (grp.text("volname") ?? grp.text("voltitle") ?? grp.text("name") ?? "第\(vid)期")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let rawDate = grp.text("volname2")
                    ?? grp.text("voltime").map { String($0.prefix(10)) }
                    ?? grp.text("date")
                    ?? grp.text("publish_date")
                    ?? ""
                flatVols.append(RankVolumeItem(
                    volId: vid,
                    volName: vName,
                    year: year.isEmpty ? "最新" : year,
                    dateText: rawDate.trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            }
        }
        if groups.isEmpty && !flatVols.isEmpty {
            groups.append(RankVolumeYearGroup(year: "全部期数", volumes: flatVols))
        }
        if let latest = groups.first?.volumes.first {
            rankLatestVolMap["\(rankId)_\(KugouSongParser.chinaTodayDateKey())"] = latest.volId
            rankLatestVolFetchedAtMap["\(rankId)_\(KugouSongParser.chinaTodayDateKey())"] = Int64(Date().timeIntervalSince1970 * 1000)
        }
        return Array(groups.prefix(6))
    }

    private func captureRankSongTrends(_ root: KugouJSON, rankId: Int, volId: Int, page: Int, pageSize: Int) {
        let rawItems = root.obj("data")?.objects("info")
            ?? root.obj("data")?.objects("songlist")
            ?? (root.objects("info") + root.objects("songs"))
        guard !rawItems.isEmpty else { return }
        let cacheKey = "\(rankId)_\(max(0, volId))"
        var merged = rankSongTrendCache[cacheKey] ?? [:]
        let baseRank = max(0, page - 1) * pageSize
        for (idx, item) in rawItems.enumerated() {
            let biz = item.obj("business")
            let audioInfo = item.obj("audio_info")
            let deprecated = item.obj("deprecated")
            let song = KugouSongParser.parseSong(item)
            let rawHash = (
                item.text("hash")
                    ?? item.text("320hash")
                    ?? item.text("sqhash")
                    ?? audioInfo?.text("hash_128")
                    ?? audioInfo?.text("hash_320")
                    ?? audioInfo?.text("hash_flac")
                    ?? deprecated?.text("hash")
                    ?? song.hash
            ).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let sort = max(1, item.number("sort") ?? biz?.number("sort") ?? (baseRank + idx + 1))
            let lastSort = item.number("last_sort") ?? biz?.number("last_sort") ?? item.number("old_sort") ?? 0
            let rankCount = item.number("rank_count") ?? biz?.number("rank_count") ?? item.number("in_list_times") ?? 0
            let isFirst = (item.number("isfirst") ?? biz?.number("isfirst") ?? item.number("is_new") ?? 0) == 1
                || (lastSort == 0 && rankCount <= 1)
            let reason = (item.text("recommend_reason") ?? biz?.text("recommend_reason") ?? item.text("remark") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let trend = RankSongTrend(
                sort: sort,
                lastSort: lastSort,
                rankCount: rankCount,
                isNew: isFirst,
                recommendReason: reason
            )
            if !song.id.isEmpty { merged[song.id] = trend }
            if !rawHash.isEmpty { merged[rawHash] = trend }
        }
        if !merged.isEmpty {
            rankSongTrendCache[cacheKey] = merged
        }
    }

    private static func rankSortOrderKey(_ item: RankItem) -> Int {
        if let pIdx = priorityRankOrder.firstIndex(of: item.rankId) { return pIdx }
        switch item.category {
        case "官方热榜": return 100
        case "曲风流派": return 200
        case "特色热榜": return 300
        case "全球权威": return 400
        case "地区语种": return 500
        default: return 600
        }
    }

    private static func defaultRanks() -> [RankItem] {
        [
            RankItem(rankId: 6666, rankName: "酷狗飙升榜", coverUrl: "https://imge.kugou.com/commendpic/20210729/20210729175317789524.jpg", updateFrequency: "每天更新", topSongsPreview: ["1. 瞬 - 告五人", "2. 奢香夫人 - 凤凰传奇", "3. 离别开出花 - 就是南方凯"], rankType: 1, category: "官方热榜", totalSongs: 100, apiRankType: 2, isVol: true),
            RankItem(rankId: 8888, rankName: "酷狗TOP500", coverUrl: "https://imge.kugou.com/commendpic/20210729/20210729175249561655.jpg", updateFrequency: "每天更新", topSongsPreview: ["1. 晴天 - 周杰伦", "2. 爱在西元前 - 周杰伦", "3. 篇章 - 张韶涵"], rankType: 1, category: "官方热榜", totalSongs: 500, apiRankType: 2, isVol: true),
            RankItem(rankId: 74534, rankName: "酷狗新歌榜", coverUrl: "https://imge.kugou.com/commendpic/20210729/20210729175317789524.jpg", updateFrequency: "每天更新", rankType: 1, category: "官方热榜", totalSongs: 100, apiRankType: 1, isVol: true),
            RankItem(rankId: 119413, rankName: "在听热度榜", coverUrl: "https://imge.kugou.com/commendpic/20210729/20210729175344315250.jpg", updateFrequency: "实时更新", rankType: 1, category: "官方热榜", totalSongs: 100, apiRankType: 1),
            RankItem(rankId: 33165, rankName: "粤语金曲榜", coverUrl: "https://imge.kugou.com/commendpic/20210729/20210729175409477029.jpg", updateFrequency: "每周更新", rankType: 1, category: "官方热榜", totalSongs: 100, apiRankType: 1, isVol: true),
            RankItem(rankId: 33162, rankName: "ACG新歌榜", coverUrl: "https://imge.kugou.com/commendpic/20210729/20210729175249561655.jpg", updateFrequency: "每周更新", rankType: 5, category: "曲风流派", totalSongs: 100, apiRankType: 1, isVol: true),
            RankItem(rankId: 33166, rankName: "欧美金曲榜", coverUrl: "https://imge.kugou.com/commendpic/20210729/20210729175249561655.jpg", updateFrequency: "每周更新", rankType: 3, category: "特色热榜", totalSongs: 100, apiRankType: 1, isVol: true),
            RankItem(rankId: 4681, rankName: "美国BillBoard榜", coverUrl: "https://imge.kugou.com/commendpic/20210729/20210729175344315250.jpg", updateFrequency: "每周更新", rankType: 4, category: "全球权威", totalSongs: 100, apiRankType: 1, isVol: true),
            RankItem(rankId: 4673, rankName: "日本公信榜", coverUrl: "https://imge.kugou.com/commendpic/20210729/20210729175409477029.jpg", updateFrequency: "每周更新", rankType: 4, category: "全球权威", totalSongs: 100, apiRankType: 1, isVol: true)
        ]
    }

    // MARK: - Private Daily History & Date Helpers

    private func parseDailyRecommendSongs(_ data: KugouJSON) -> [Song] {
        let direct = KugouSongParser.parseSongs(data)
        if !direct.isEmpty { return direct }
        let songList = data.objects("song_list") + (data.obj("data")?.objects("song_list") ?? [])
        return songList.map { KugouSongParser.parseSong($0) }.filter { !$0.hash.isEmpty }
    }

    private static func chinaCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = KugouSongParser.chinaTimeZone
        return cal
    }

    private static func chinaTodayComponents(now: Date = Date()) -> (year: Int, month: Int, day: Int) {
        let c = chinaCalendar().dateComponents([.year, .month, .day], from: now)
        return (c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    private static func formatIsoDate(_ c: (year: Int, month: Int, day: Int)) -> String {
        String(format: "%04d-%02d-%02d", c.year, c.month, c.day)
    }

    private static func formatCompactDate(_ c: (year: Int, month: Int, day: Int)) -> String {
        String(format: "%04d%02d%02d", c.year, c.month, c.day)
    }

    private static func isoDateDaysAgo(_ days: Int, now: Date = Date()) -> String {
        let cal = chinaCalendar()
        let target = cal.date(byAdding: .day, value: -days, to: now) ?? now
        let c = cal.dateComponents([.year, .month, .day], from: target)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    private static func pastIsoDates(days: Int, now: Date = Date()) -> [String] {
        (1 ... max(1, days)).map { isoDateDaysAgo($0, now: now) }
    }

    private static func extractIsoDateString(from raw: String, fallbackYear: Int) -> String? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let ns = clean as NSString
        let range = NSRange(location: 0, length: ns.length)

        // 1. YYYY-MM-DD / YYYY.MM.DD / YYYY/MM/DD (reverse order)
        if let regex = try? NSRegularExpression(pattern: "(20\\d{2})[-/.](\\d{1,2})[-/.](\\d{1,2})") {
            for m in regex.matches(in: clean, range: range).reversed() {
                if let y = Int(ns.substring(with: m.range(at: 1))),
                   let mo = Int(ns.substring(with: m.range(at: 2))), (1 ... 12).contains(mo),
                   let d = Int(ns.substring(with: m.range(at: 3))), (1 ... 31).contains(d) {
                    return String(format: "%04d-%02d-%02d", y, mo, d)
                }
            }
        }
        // 2. Standalone 8-digit compact date (reverse order so MD5 hex hashes in RT_<md5>_20261122 don't match early)
        if let regex = try? NSRegularExpression(pattern: "(?:^|[^0-9])(20\\d{2})(\\d{2})(\\d{2})(?:$|[^0-9])") {
            for m in regex.matches(in: clean, range: range).reversed() {
                if let y = Int(ns.substring(with: m.range(at: 1))),
                   let mo = Int(ns.substring(with: m.range(at: 2))), (1 ... 12).contains(mo),
                   let d = Int(ns.substring(with: m.range(at: 3))), (1 ... 31).contains(d) {
                    return String(format: "%04d-%02d-%02d", y, mo, d)
                }
            }
        }
        // 3. MM-DD / MM月DD
        if let regex = try? NSRegularExpression(pattern: "(\\d{1,2})[-/.月](\\d{1,2})") {
            for m in regex.matches(in: clean, range: range).reversed() {
                if let mo = Int(ns.substring(with: m.range(at: 1))), (1 ... 12).contains(mo),
                   let d = Int(ns.substring(with: m.range(at: 2))), (1 ... 31).contains(d) {
                    let cand = String(format: "%04d-%02d-%02d", fallbackYear, mo, d)
                    let today = KugouSongParser.chinaTodayDateKey()
                    if cand > today {
                        return String(format: "%04d-%02d-%02d", fallbackYear - 1, mo, d)
                    }
                    return cand
                }
            }
        }
        return nil
    }

    private static func extractDailyHistoryNamePrefix(_ entries: [DailyHistoryEntry]) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "^(.+_)(20\\d{6})$") else { return nil }
        for entry in entries {
            let trimmed = entry.historyName.trimmingCharacters(in: .whitespacesAndNewlines)
            let ns = trimmed as NSString
            if let m = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                let prefix = ns.substring(with: m.range(at: 1))
                if !prefix.isEmpty { return prefix }
            }
        }
        return nil
    }

    private static func formatChineseHistoryDisplayTitle(isoDate: String, todayIso: String) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = KugouSongParser.chinaTimeZone
        df.dateFormat = "yyyy-MM-dd"
        guard let d = df.date(from: isoDate), let today = df.date(from: todayIso) else { return isoDate }
        let cal = chinaCalendar()
        let comps = cal.dateComponents([.month, .day, .weekday], from: d)
        let mmdd = String(format: "%02d-%02d", comps.month ?? 1, comps.day ?? 1)
        let diff = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: today)).day ?? 0
        let tag: String
        switch diff {
        case 0: tag = "今天"
        case 1: tag = "昨天"
        case 2: tag = "前天"
        default:
            let names = ["", "周日", "周一", "周二", "周三", "周四", "周五", "周六"]
            let wd = comps.weekday ?? 0
            tag = (1 ... 7).contains(wd) ? names[wd] : ""
        }
        return tag.isEmpty ? mmdd : "\(mmdd) \(tag)"
    }

    private static func collectDailyHistoryEntriesRecursive(_ node: KugouJSON, into out: inout [DailyHistoryEntry], depth: Int = 0) {
        guard depth <= 5 else { return }
        switch node {
        case .array(let arr):
            for el in arr {
                if let str = el.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
                    if str.localizedCaseInsensitiveContains("RT_") || str.range(of: "\\d{4}[-/.]?\\d{2}[-/.]?\\d{2}", options: .regularExpression) != nil {
                        out.append(DailyHistoryEntry(historyName: str, dateLabel: str, displayTitle: str, compactDate: ""))
                    }
                } else if el.objectValue != nil {
                    let hName = el.text("history_name")
                        ?? el.text("historyName")
                        ?? el.text("name")
                        ?? el.text("batch_name")
                        ?? el.text("rec_id")
                        ?? el.text("date")
                        ?? el.text("day")
                    let rawDate = el.text("date")
                        ?? el.text("day")
                        ?? el.text("rec_date")
                        ?? el.text("show_date")
                        ?? hName
                    if let hName, !hName.isEmpty {
                        let title = el.text("title") ?? el.text("show_date") ?? rawDate ?? hName
                        out.append(DailyHistoryEntry(
                            historyName: hName,
                            dateLabel: rawDate ?? hName,
                            displayTitle: title,
                            compactDate: ""
                        ))
                    } else {
                        collectDailyHistoryEntriesRecursive(el, into: &out, depth: depth + 1)
                    }
                } else if el.arrayValue != nil {
                    collectDailyHistoryEntriesRecursive(el, into: &out, depth: depth + 1)
                }
            }
        case .object(let map):
            let priorityKeys = ["history_list", "lists", "list", "history_names", "dates", "info", "data", "items", "records"]
            var visited = Set<String>()
            for k in priorityKeys {
                if let child = map[k] {
                    visited.insert(k)
                    collectDailyHistoryEntriesRecursive(child, into: &out, depth: depth + 1)
                }
            }
            if out.isEmpty {
                for (k, v) in map where !visited.contains(k) {
                    if v.arrayValue != nil || v.objectValue != nil {
                        collectDailyHistoryEntriesRecursive(v, into: &out, depth: depth + 1)
                    }
                }
            }
        default:
            break
        }
    }
}
