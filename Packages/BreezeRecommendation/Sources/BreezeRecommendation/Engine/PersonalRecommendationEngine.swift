import Foundation
import BreezeCore
import BreezeKugouKit

// MARK: - Concurrency Limiter (Semaphore-equivalent for Swift Concurrency)

private actor AsyncConcurrencyGate {
    private var availablePermits: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(permits: Int) {
        self.availablePermits = max(1, permits)
    }

    func withPermit<T: Sendable>(_ operation: @Sendable () async -> T) async -> T {
        await acquire()
        defer { release() }
        return await operation()
    }

    private func acquire() async {
        if availablePermits > 0 {
            availablePermits -= 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            availablePermits += 1
        }
    }
}

// MARK: - Cloud Recall Data Source Contract

public struct RecommendationAccountToken: Equatable, Sendable {
    public let userId: String?
    public let generation: Int64?

    public init(userId: String? = nil, generation: Int64? = nil) {
        self.userId = userId
        self.generation = generation
    }
}

/// Abstract cloud recall data source so `PersonalRecommendationEngine` works seamlessly with live `KugouClient`
/// and 100% deterministic offline mocks in unit tests.
public protocol RecommendationCloudDataSource: Sendable {
    func currentAccountToken() async -> RecommendationAccountToken
    func isAccountUnchanged(since token: RecommendationAccountToken) async -> Bool
    func songTagFetcher() -> (any SongTagCloudFetcher)?

    func recallPersonalFmStream(mode: RecommendationMode, anchorSong: Song?, batchIdx: Int, subIdx: Int) async -> [Song]
    func recallAiSeedRecommend(seedSongs: [Song]) async -> [Song]
    func recallConceptAiSongs(page: Int) async -> [Song]
    func recallYouthSingleCard(cardId: Int, pageSize: Int) async -> [Song]
    func recallYouthTagBlindBox() async -> [Song]
    func recallLegacySingleCard(cardId: String, seedSongs: [Song]) async -> [Song]
    func recallEverydayStyleSongs(tagIds: String) async -> [Song]
    func recallFmStationSongs(channelId: String, size: Int) async -> [Song]
    func recallOfficialCategoryPlaylistSongs(categoryId: Int, page: Int) async -> [Song]
    func recallRankSongs(rankId: Int, page: Int, pageSize: Int) async -> [Song]
    func recallArtistSongs(artistId: String, sort: String, page: Int, pageSize: Int) async -> [Song]
    func searchArtistSongs(keyword: String, page: Int, pageSize: Int) async -> [Song]
    func recallLatestListenSongs(pageSize: Int) async -> [Song]
    func recallCloudListenRank(type: Int) async -> [Song]
    func recallDailyRecommend() async -> [Song]
    func recallHotFallbackSongs(page: Int) async -> [Song]
    func enrichSongsPrivilegeLite(_ songs: [Song]) async -> [Song]
}

/// Default production cloud recall adapter backed by `BreezeKugouKit.KugouClient`.
public struct KugouRecommendationCloudDataSource: RecommendationCloudDataSource, Sendable {
    private let cloudClient: KugouClient

    public init(cloudClient: KugouClient) {
        self.cloudClient = cloudClient
    }

    public func currentAccountToken() async -> RecommendationAccountToken {
        let ctx = await cloudClient.sessionManager.context()
        let state = await cloudClient.sessionManager.currentAccountState()
        return RecommendationAccountToken(
            userId: ctx?.session.userId ?? state.currentId,
            generation: ctx?.generation
        )
    }

    public func isAccountUnchanged(since token: RecommendationAccountToken) async -> Bool {
        let now = await currentAccountToken()
        return now == token
    }

    public func songTagFetcher() -> (any SongTagCloudFetcher)? {
        KugouSongTagCloudFetcher(cloudClient: cloudClient)
    }

    public func recallPersonalFmStream(
        mode: RecommendationMode,
        anchorSong: Song?,
        batchIdx: Int,
        subIdx: Int
    ) async -> [Song] {
        if let songs = try? await cloudClient.discoverAndRank.fetchPersonalFm(
            size: 20,
            mode: mode.personalFmMode,
            anchorSong: anchorSong
        ), !songs.isEmpty {
            return songs
        }
        let action = (subIdx == 0 && batchIdx == 0) ? "new" : "play"
        return await RecommendationPreferenceRepository.sendCloudPersonalFmAction(
            cloudClient: cloudClient,
            action: action,
            song: anchorSong,
            songPoolId: mode.code
        )
    }

    public func recallAiSeedRecommend(seedSongs: [Song]) async -> [Song] {
        (try? await cloudClient.discoverAndRank.recallAiSeedRecommend(seedSongs: seedSongs)) ?? []
    }

    public func recallConceptAiSongs(page: Int) async -> [Song] {
        (try? await cloudClient.discoverAndRank.recallConceptAiSongs(page: page)) ?? []
    }

    public func recallYouthSingleCard(cardId: Int, pageSize: Int) async -> [Song] {
        let session = await cloudClient.sessionManager.context()?.session
        guard let resp = try? await cloudClient.transport.callAdvanced(
            path: "/youth/v1/song/single_card_recommend",
            session: session,
            query: [
                "card_id": String(cardId),
                "area_code": "1",
                "platform": "ios",
                "module_id": "1",
                "ver": "v2",
                "pagesize": String(min(max(pageSize, 10), 40)),
                "clientver": "11490"
            ],
            body: .object([
                "tagid": .string(""),
                "u_info": .string(""),
                "source_mixsong": .string("")
            ]),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ), resp.success else {
            return []
        }
        let parsed = KugouSongParser.parseSongs(resp.data)
        return (parsed.isEmpty ? KugouSongParser.parseSongs(resp.body) : parsed).filter(\.hasCopyright)
    }

    public func recallYouthTagBlindBox() async -> [Song] {
        let session = await cloudClient.sessionManager.context()?.session
        guard let resp = try? await cloudClient.transport.callAdvanced(
            path: "/youth/v1/song/tag_card_recommend",
            session: session,
            query: [
                "ver": "v2",
                "area_code": "1",
                "platform": "ios",
                "module_id": "1",
                "clientver": "11490"
            ],
            body: .object([
                "tagid": .string(""),
                "u_info": .string(""),
                "source_mixsong": .string("")
            ]),
            host: KugouTransport.defaultGatewayHost,
            method: "POST",
            sign: true,
            includeDefaultParams: true,
            idempotent: true
        ), resp.success else {
            return []
        }
        let parsed = KugouSongParser.parseSongs(resp.data)
        return (parsed.isEmpty ? KugouSongParser.parseSongs(resp.body) : parsed).filter(\.hasCopyright)
    }

    public func recallLegacySingleCard(cardId: String, seedSongs: [Song]) async -> [Song] {
        (try? await cloudClient.discoverAndRank.recallLegacySingleCard(cardId: cardId, seedSongs: seedSongs)) ?? []
    }

    public func recallEverydayStyleSongs(tagIds: String) async -> [Song] {
        (try? await cloudClient.discoverAndRank.recallEverydayStyleSongs(tagIds: tagIds)) ?? []
    }

    public func recallFmStationSongs(channelId: String, size: Int) async -> [Song] {
        (try? await cloudClient.curationAndRadio.fetchFmSongs(channelId: channelId, size: size, forceNextBatch: true)) ?? []
    }

    public func recallOfficialCategoryPlaylistSongs(categoryId: Int, page: Int) async -> [Song] {
        guard categoryId > 0 else { return [] }
        // Single-shot CDN fetch with `withsong=1` (embedded songs, zero secondary requests).
        if let resp = try? await cloudClient.transport.callAdvanced(
            path: "/api/v3/category/special",
            query: [
                "version": "9108",
                "plat": "0",
                "withsong": "1",
                "sort": "1",
                "categoryid": String(categoryId),
                "page": String(max(1, page)),
                "pagesize": "12"
            ],
            host: "https://mobilecdnbj.kugou.com",
            method: "GET",
            sign: false,
            includeDefaultParams: false,
            idempotent: true
        ) {
            let specials = resp.data.objects("info") + resp.body.objects("info") + resp.data.objects("list")
            var collected: [Song] = []
            for sp in specials {
                let embedded = sp.objects("songs") + sp.objects("songlist")
                for rawSong in embedded {
                    let s = KugouSongParser.parseSong(rawSong)
                    if s.hasCopyright && (!s.hash.isEmpty || !s.id.isEmpty) {
                        collected.append(s)
                    }
                }
            }
            if !collected.isEmpty {
                return KugouSongParser.deduplicateSongs(collected)
            }
        }
        return []
    }

    public func recallRankSongs(rankId: Int, page: Int, pageSize: Int) async -> [Song] {
        (try? await cloudClient.discoverAndRank.fetchRankSongs(rankId: rankId, page: page, pageSize: pageSize)) ?? []
    }

    public func recallArtistSongs(artistId: String, sort: String, page: Int, pageSize: Int) async -> [Song] {
        (try? await cloudClient.searchAndCatalog.fetchArtistSongs(artistId: artistId, sort: sort, page: page, pageSize: pageSize)) ?? []
    }

    public func searchArtistSongs(keyword: String, page: Int, pageSize: Int) async -> [Song] {
        (try? await cloudClient.searchAndCatalog.searchSongs(keyword: keyword, page: page, pageSize: pageSize).songs) ?? []
    }

    public func recallLatestListenSongs(pageSize: Int) async -> [Song] {
        (try? await cloudClient.playlistsAndAssets.fetchLatestListenSongs(pageSize: pageSize)) ?? []
    }

    public func recallCloudListenRank(type: Int) async -> [Song] {
        let items = (try? await cloudClient.playlistsAndAssets.fetchCloudListenRank(type: type)) ?? []
        return items.map(\.song)
    }

    public func recallDailyRecommend() async -> [Song] {
        (try? await cloudClient.discoverAndRank.fetchDailyRecommend(forceRefresh: false)) ?? []
    }

    public func recallHotFallbackSongs(page: Int) async -> [Song] {
        let rankSongs = await recallRankSongs(rankId: 8888, page: max(1, page), pageSize: 30)
        if !rankSongs.isEmpty { return rankSongs }
        return await recallFmStationSongs(channelId: "hot", size: 30)
    }

    public func enrichSongsPrivilegeLite(_ songs: [Song]) async -> [Song] {
        await cloudClient.searchAndCatalog.enrichSongsPrivilegeLite(songs)
    }
}

// MARK: - Candidate Source & Ranking Models

public enum RecommendationCandidateSource: String, Codable, Hashable, CaseIterable, Sendable {
    case personalFm = "PERSONAL_FM"
    case aiCfSeed = "AI_CF_SEED"
    case youthPersonal = "YOUTH_PERSONAL"
    case conceptAi = "CONCEPT_AI"
    case singleCard = "SINGLE_CARD"
    case youthDiscovery = "YOUTH_DISCOVERY"
    case youthTagBlindBox = "YOUTH_TAG_BLIND_BOX"
    case styleRec = "STYLE_REC"
    case artistDeepCut = "ARTIST_DEEP_CUT"
    case familiarRediscovery = "FAMILIAR_REDISCOVERY"
    case targetedLangRec = "TARGETED_LANG_REC"
    case relatedSeedDiffusion = "RELATED_SEED_DIFFUSION"
    case dailyRecommend = "DAILY_RECOMMEND"
    case hotFallback = "HOT_FALLBACK"

    public var priorWeight: Double {
        switch self {
        case .personalFm: return 1.00
        case .aiCfSeed: return 0.95
        case .youthPersonal: return 0.92
        case .conceptAi: return 0.88
        case .singleCard: return 0.84
        case .youthDiscovery: return 0.90
        case .youthTagBlindBox: return 0.92
        case .styleRec: return 0.82
        case .artistDeepCut: return 0.86
        case .familiarRediscovery: return 0.96
        case .targetedLangRec: return 0.92
        case .relatedSeedDiffusion: return 0.91
        case .dailyRecommend: return 0.89
        case .hotFallback: return 0.76
        }
    }

    public var displayLabel: String {
        switch self {
        case .personalFm: return "私人 FM"
        case .aiCfSeed: return "相似扩散"
        case .youthPersonal: return "个性专属"
        case .conceptAi: return "智能精选"
        case .singleCard: return "单卡推荐"
        case .youthDiscovery: return "宝藏探索"
        case .youthTagBlindBox: return "曲风盲盒"
        case .styleRec: return "曲风探索"
        case .artistDeepCut: return "歌手遗珠"
        case .familiarRediscovery: return "久违回味"
        case .targetedLangRec: return "定向语种"
        case .relatedSeedDiffusion: return "跨语种扩散"
        case .dailyRecommend: return "每日推荐"
        case .hotFallback: return "热门精选"
        }
    }

    fileprivate var ordinalBit: UInt64 {
        let idx = Self.allCases.firstIndex(of: self) ?? 0
        return UInt64(1) << UInt64(idx & 63)
    }

    fileprivate var isPrecisionSource: Bool {
        switch self {
        case .aiCfSeed, .personalFm, .youthPersonal, .artistDeepCut, .relatedSeedDiffusion:
            return true
        default:
            return false
        }
    }
}

public struct RecommendationRecallCandidate: Sendable {
    public let song: Song
    public let source: RecommendationCandidateSource
    public let sourceRankRatio: Double
    public let channelHitCount: Int
    public let trackDedupeKey: String
    public let artistsLower: [String]?
    public let channelLanguageHint: String
    public let channelStyleHint: String
    public let songKey: String

    public init(
        song: Song,
        source: RecommendationCandidateSource,
        sourceRankRatio: Double = 1.0,
        channelHitCount: Int = 1,
        trackDedupeKey: String = "",
        artistsLower: [String]? = nil,
        channelLanguageHint: String = "",
        channelStyleHint: String = "",
        songKey: String = ""
    ) {
        self.song = song
        self.source = source
        self.sourceRankRatio = sourceRankRatio
        self.channelHitCount = max(1, channelHitCount)
        self.trackDedupeKey = trackDedupeKey
        self.artistsLower = artistsLower
        self.channelLanguageHint = channelLanguageHint
        self.channelStyleHint = channelStyleHint
        self.songKey = songKey
    }
}

public struct ScoredRecommendationCandidate: Sendable {
    public let song: Song
    public let songKey: String
    public let meta: SongTagMetadata
    public let source: RecommendationCandidateSource
    public let score: Double
    public let isFamiliarRediscovery: Bool
    public let isReducedLanguageProbe: Bool
    public let isHabitualArtist: Bool
    public let artistsLower: [String]
    public let trackDedupeKey: String
    public let isBoostedLanguage: Bool
    public let matchedExplicitStyleIds: Set<String>
    public let banditBonus: Double
    public let channelHitCount: Int
    public let reason: RecommendationReason
    public let isCollected: Bool
    public let isUnfamiliarLanguage: Bool
    public let isUnfamiliarStyle: Bool
    public let langAff: Double

    public init(
        song: Song,
        songKey: String,
        meta: SongTagMetadata,
        source: RecommendationCandidateSource,
        score: Double,
        isFamiliarRediscovery: Bool = false,
        isReducedLanguageProbe: Bool = false,
        isHabitualArtist: Bool = false,
        artistsLower: [String] = [],
        trackDedupeKey: String = "",
        isBoostedLanguage: Bool = false,
        matchedExplicitStyleIds: Set<String> = [],
        banditBonus: Double = 0.0,
        channelHitCount: Int = 1,
        reason: RecommendationReason = RecommendationReason(label: ""),
        isCollected: Bool = false,
        isUnfamiliarLanguage: Bool = false,
        isUnfamiliarStyle: Bool = false,
        langAff: Double = 0.0
    ) {
        self.song = song
        self.songKey = songKey
        self.meta = meta
        self.source = source
        self.score = score
        self.isFamiliarRediscovery = isFamiliarRediscovery
        self.isReducedLanguageProbe = isReducedLanguageProbe
        self.isHabitualArtist = isHabitualArtist
        self.artistsLower = artistsLower
        self.trackDedupeKey = trackDedupeKey
        self.isBoostedLanguage = isBoostedLanguage
        self.matchedExplicitStyleIds = matchedExplicitStyleIds
        self.banditBonus = banditBonus
        self.channelHitCount = channelHitCount
        self.reason = reason
        self.isCollected = isCollected
        self.isUnfamiliarLanguage = isUnfamiliarLanguage
        self.isUnfamiliarStyle = isUnfamiliarStyle
        self.langAff = langAff
    }
}

// MARK: - O(1) Song Identity Dedupe Index

private struct RecommendationSongIdentityIndex {
    private var idSet: Set<String> = []
    private var audioIdSet: Set<Int64> = []
    private var albumAudioIdSet: Set<Int64> = []
    private var hash32Set: Set<String> = []
    private var titleArtistAlbums: [String: Set<String>] = [:]

    static func fromSongs(_ songs: [Song]) -> RecommendationSongIdentityIndex {
        var idx = RecommendationSongIdentityIndex()
        for song in songs { idx.insert(song) }
        return idx
    }

    mutating func insert(_ song: Song) {
        let cleanId = song.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanId.isEmpty { idSet.insert(cleanId) }
        if song.audioId > 0 { audioIdSet.insert(song.audioId) }
        if song.albumAudioId > 0 { albumAudioIdSet.insert(song.albumAudioId) }
        for raw in [song.hash, song.hash128, song.hash320, song.hashFlac, song.hashHiRes] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count == 32 { hash32Set.insert(trimmed.lowercased()) }
        }
        let normTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normArtist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normTitle.isEmpty && !normArtist.isEmpty {
            let normAlbum = song.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            titleArtistAlbums["\(normTitle)\u{0000}\(normArtist)", default: []].insert(normAlbum)
        }
    }

    func contains(_ song: Song) -> Bool {
        let cleanId = song.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanId.isEmpty && idSet.contains(cleanId) { return true }
        if song.audioId > 0 && audioIdSet.contains(song.audioId) { return true }
        if song.albumAudioId > 0 && albumAudioIdSet.contains(song.albumAudioId) { return true }
        for raw in [song.hash, song.hash128, song.hash320, song.hashFlac, song.hashHiRes] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count == 32 && hash32Set.contains(trimmed.lowercased()) { return true }
        }
        let normTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normArtist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normTitle.isEmpty && !normArtist.isEmpty,
           let albums = titleArtistAlbums["\(normTitle)\u{0000}\(normArtist)"] {
            let normAlbum = song.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normAlbum.isEmpty || albums.contains("") || albums.contains(normAlbum) {
                return true
            }
        }
        return false
    }
}

// MARK: - Recall Candidate Aggregator

private final class RecallCandidateAggregator {
    final class Entry {
        var song: Song
        var source: RecommendationCandidateSource
        var sourceRankRatio: Double
        var hitChannelMask: UInt64
        var songKey: String
        let trackDedupeKey: String
        var artistsLower: [String]
        var channelLanguageHint: String
        var channelStyleHint: String

        var effectivePrior: Double {
            source.priorWeight * sourceRankRatio
        }

        init(
            song: Song,
            source: RecommendationCandidateSource,
            sourceRankRatio: Double,
            hitChannelMask: UInt64,
            songKey: String,
            trackDedupeKey: String,
            artistsLower: [String],
            channelLanguageHint: String,
            channelStyleHint: String
        ) {
            self.song = song
            self.source = source
            self.sourceRankRatio = sourceRankRatio
            self.hitChannelMask = hitChannelMask
            self.songKey = songKey
            self.trackDedupeKey = trackDedupeKey
            self.artistsLower = artistsLower
            self.channelLanguageHint = channelLanguageHint
            self.channelStyleHint = channelStyleHint
        }
    }

    private var entries: [Entry] = []
    private var bySongKey: [String: Entry] = [:]
    private var byVariantTrackKey: [String: Entry] = [:]

    init(expectedSize: Int = 128) {
        let cap = max(16, expectedSize)
        entries.reserveCapacity(cap)
        bySongKey.reserveCapacity(cap * 2)
        byVariantTrackKey.reserveCapacity(cap * 2)
    }

    func addChannel(
        songs: [Song],
        source: RecommendationCandidateSource,
        channelIndex: Int,
        channelLanguageHint: String = "",
        channelStyleHint: String = ""
    ) {
        guard !songs.isEmpty else { return }
        let channelBit = UInt64(1) << UInt64(channelIndex & 63)
        let channelSize = songs.count
        for (localIdx, song) in songs.enumerated() {
            let titleTrim = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !titleTrim.isEmpty && titleTrim != "未知歌曲" else { continue }
            let rankRatio = PersonalRecommendationEngine.computeSourceRankRatio(localIdx: localIdx, channelSize: channelSize)
            addOne(
                song: song,
                source: source,
                sourceRankRatio: rankRatio,
                channelBit: channelBit,
                channelLanguageHint: channelLanguageHint,
                channelStyleHint: channelStyleHint
            )
        }
    }

    func addOne(
        song: Song,
        source: RecommendationCandidateSource,
        sourceRankRatio: Double,
        channelBit: UInt64,
        channelLanguageHint: String = "",
        channelStyleHint: String = ""
    ) {
        let sk = PersonalTasteProfileRepository.normalizeSongKey(song)
        let artistsLower = PersonalTasteProfileRepository.splitNormalizedArtistsLower(song.artist)
        let tk = PersonalRecommendationEngine.normalizeTrackDedupeKey(song, artistsLower: artistsLower)
        let variantTk = tk.isEmpty ? "" : "\(tk)#\(PersonalRecommendationEngine.trackVariantBucket(song))"

        let existing = bySongKey[sk] ?? (variantTk.isEmpty ? nil : byVariantTrackKey[variantTk])
        if let prev = existing {
            mergeIntoExisting(
                prev: prev,
                candidate: song,
                candidateSongKey: sk,
                candidateSource: source,
                candidateRankRatio: sourceRankRatio,
                candidateArtistsLower: artistsLower,
                channelBit: channelBit,
                channelLanguageHint: channelLanguageHint,
                channelStyleHint: channelStyleHint
            )
            bySongKey[sk] = prev
            if !variantTk.isEmpty { byVariantTrackKey[variantTk] = prev }
        } else {
            let entry = Entry(
                song: song,
                source: source,
                sourceRankRatio: sourceRankRatio,
                hitChannelMask: channelBit,
                songKey: sk,
                trackDedupeKey: tk,
                artistsLower: artistsLower,
                channelLanguageHint: channelLanguageHint,
                channelStyleHint: channelStyleHint
            )
            entries.append(entry)
            bySongKey[sk] = entry
            if !variantTk.isEmpty { byVariantTrackKey[variantTk] = entry }
        }
    }

    private func mergeIntoExisting(
        prev: Entry,
        candidate: Song,
        candidateSongKey: String,
        candidateSource: RecommendationCandidateSource,
        candidateRankRatio: Double,
        candidateArtistsLower: [String],
        channelBit: UInt64,
        channelLanguageHint: String,
        channelStyleHint: String
    ) {
        prev.hitChannelMask |= channelBit
        if prev.channelLanguageHint.isEmpty && !channelLanguageHint.isEmpty {
            prev.channelLanguageHint = channelLanguageHint
        }
        if prev.channelStyleHint.isEmpty && !channelStyleHint.isEmpty {
            prev.channelStyleHint = channelStyleHint
        }

        let prevPlayable = !PersonalRecommendationEngine.isUnplayableCandidate(prev.song)
        let candPlayable = !PersonalRecommendationEngine.isUnplayableCandidate(candidate)
        if !prevPlayable && candPlayable {
            prev.song = candidate
            prev.songKey = candidateSongKey
            prev.artistsLower = candidateArtistsLower
            if prev.source != .familiarRediscovery {
                prev.source = candidateSource
                prev.sourceRankRatio = candidateRankRatio
            } else {
                prev.sourceRankRatio = max(prev.sourceRankRatio, candidateRankRatio)
            }
            return
        }
        if prevPlayable && !candPlayable {
            if candidateSource == .familiarRediscovery {
                prev.source = .familiarRediscovery
                prev.sourceRankRatio = max(prev.sourceRankRatio, candidateRankRatio)
            }
            return
        }
        if candidateSource == .familiarRediscovery && prev.source != .familiarRediscovery {
            prev.song = candidate
            prev.songKey = candidateSongKey
            prev.artistsLower = candidateArtistsLower
            prev.source = .familiarRediscovery
            prev.sourceRankRatio = candidateRankRatio
            return
        }
        if prev.source == .familiarRediscovery && candidateSource != .familiarRediscovery {
            return
        }
        if candidateSource.priorWeight * candidateRankRatio > prev.effectivePrior {
            prev.song = candidate
            prev.songKey = candidateSongKey
            prev.artistsLower = candidateArtistsLower
            prev.source = candidateSource
            prev.sourceRankRatio = candidateRankRatio
        }
    }

    func build() -> [RecommendationRecallCandidate] {
        entries.map { e in
            RecommendationRecallCandidate(
                song: e.song,
                source: e.source,
                sourceRankRatio: e.sourceRankRatio,
                channelHitCount: max(1, e.hitChannelMask.nonzeroBitCount),
                trackDedupeKey: e.trackDedupeKey,
                artistsLower: e.artistsLower,
                channelLanguageHint: e.channelLanguageHint,
                channelStyleHint: e.channelStyleHint,
                songKey: e.songKey
            )
        }
    }
}

// MARK: - PersonalRecommendationEngine

/// Next-generation hybrid on-device + cloud "Guess You Like / Personal FM" recommendation engine:
/// 1. Mode-aware multi-channel concurrent recall (Personal FM, Daily Recommend, AI CF seed diffusion,
///    cross-language 1-hop diffusion, Youth cards & genre blind box, artist deep cuts, targeted language channels,
///    familiar rediscovery pool, and hot-chart fallback);
/// 2. Per-channel relative rank normalization, multi-channel consensus weighting, and cross-version deduplication;
/// 3. Single-pass scoring pipeline (14-day half-life Discounted Thompson Sampling `BetaBanditArm` + 45-day decayed
///    long-term taste affinity + language/genre preference boosts + 4-slot ±10% adjustment - quick-skip/snippet penalty);
/// 4. Strict hard-block enforcement (blacklisted songs/artists, `inactiveSingers`, weight=0 languages/content forms,
///    unplayable tracks);
/// 5. Mode-specific quota assembly (`balanced` / `familiar` / `discovery`) + 4D MMR diversity reranking
///    (Artist gap / Album & Cover / Language streak / Genre Jaccard + Source);
/// 6. Borderless explainable reason capsules, inline 3-mode switching, auto-refill streaming batches, and clean-slate reset.
public actor PersonalRecommendationEngine {
    public static let consensusWeightStep: Double = 0.18
    public static let consensusMaxExtraHits: Int = 3
    public static let explicitStylePrimaryBoost: Double = 0.55
    public static let explicitStyleExtraBoost: Double = 0.12
    public static let discoveryBoostedQuotaRatio: Double = 0.50
    public static let balancedBoostedQuotaRatio: Double = 0.30
    public static let familiarBoostedQuotaRatio: Double = 0.20
    public static let familiarCollectedQuotaRatio: Double = 0.20
    public static let balancedCollectedQuotaRatio: Double = 0.10
    public static let discoveryUnfamiliarLangQuotaRatio: Double = 0.35
    public static let discoveryUnfamiliarStyleFloorRatio: Double = 0.20

    private static let discoveryStyleTagGroups: [String] = [
        "S11", "S6", "S5", "S7", "S3", "S10", "S2", "S20", "S12", "S8", "S9"
    ]

    private static let everydayTagToStyleId: [String: String] = [
        "S11": StylePrefTag.rock.id,
        "S6": StylePrefTag.jazz.id,
        "S5": StylePrefTag.folk.id,
        "S7": StylePrefTag.rnb.id,
        "S3": StylePrefTag.electronic.id,
        "S10": StylePrefTag.acg.id,
        "S2": StylePrefTag.guofeng.id,
        "S20": StylePrefTag.pureMusic.id,
        "S12": StylePrefTag.classical.id,
        "S8": StylePrefTag.country.id,
        "S9": StylePrefTag.dj.id
    ]

    private static let asciiVersionDashKeywords: [String] = [
        "live", "remix", "remaster", "remastered", "version", "ver",
        "edit", "acoustic", "instrumental", "karaoke", "dj", "cover",
        "ost", "radio", "demo", "unplugged", "mono", "stereo", "mix"
    ]

    private static let cjkVersionDashKeywords: [String] = [
        "伴奏", "现场", "重制", "精选", "纯音乐", "翻唱", "合唱",
        "原声", "主题曲", "插曲", "片尾曲", "片头曲", "版"
    ]

    private static let shortSnippetTitleRegex = try? NSRegularExpression(
        pattern: #"(?:\d{1,2}\s*秒[^()（）\[\]【】]{0,6}片段|片段版|高潮片段|试听片段|铃声版)"#,
        options: [.caseInsensitive]
    )

    private struct TargetedChannelOutput: Sendable {
        let langCode: String
        let styleHint: String
        let songs: [Song]
    }

    private var batchCursor: Int = 0
    private let reasonBySongKey = BoundedLruCache<String, RecommendationReason>(maxEntries: 320)
    private var sessionExposedKeysByScope: [String: BoundedLruSet<String>] = [:]
    private var sessionExposedTrackKeysByScope: [String: BoundedLruSet<String>] = [:]

    public init() {}

    // MARK: - Reason Cache Accessors

    public func reason(for song: Song) -> RecommendationReason? {
        reasonBySongKey.value(forKey: PersonalTasteProfileRepository.normalizeSongKey(song))
    }

    public func reasonLabel(for song: Song) -> String {
        reason(for: song)?.label ?? ""
    }

    public func snapshotReasons(for songs: [Song]) -> [String: RecommendationReason] {
        guard !songs.isEmpty else { return [:] }
        var out: [String: RecommendationReason] = [:]
        out.reserveCapacity(songs.count)
        for s in songs {
            let key = PersonalTasteProfileRepository.normalizeSongKey(s)
            if let r = reasonBySongKey.value(forKey: key), !r.isEmpty {
                out[key] = r
            }
        }
        return out
    }

    // MARK: - Clean-Slate Reset & Session Window Management

    /// Resets both persisted taste profile and in-engine session exposure caches / cursors.
    public func resetCleanSlate(
        userId: String?,
        tasteProfileRepo: PersonalTasteProfileRepository,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async {
        await tasteProfileRepo.resetTasteProfile(userId: userId, nowMs: nowMs)
        clearSessionHistory(userId: userId)
        reasonBySongKey.removeAll()
        batchCursor = 0
    }

    public func clearSessionHistory(userId: String? = nil) {
        if let userId {
            let prefix = "\(userId.trimmingCharacters(in: .whitespacesAndNewlines))|"
            for key in Array(sessionExposedKeysByScope.keys) where key.hasPrefix(prefix) {
                sessionExposedKeysByScope.removeValue(forKey: key)
            }
            for key in Array(sessionExposedTrackKeysByScope.keys) where key.hasPrefix(prefix) {
                sessionExposedTrackKeysByScope.removeValue(forKey: key)
            }
        } else {
            sessionExposedKeysByScope.removeAll()
            sessionExposedTrackKeysByScope.removeAll()
        }
    }

    // MARK: - Inline Mode Switch & Auto-Refill Entrypoints

    /// Switches mode inside `preferenceRepo` (with cloud sync if logged in) and immediately produces a fresh batch.
    public func switchModeAndRecommend(
        userId: String?,
        mode: RecommendationMode,
        size: Int = 20,
        cloudDataSource: any RecommendationCloudDataSource,
        cloudClient: KugouClient? = nil,
        isLoggedIn: Bool = false,
        preferenceRepo: RecommendationPreferenceRepository,
        tasteProfileRepo: PersonalTasteProfileRepository,
        tagCache: SongTagMetadataCache,
        listenStats: any RecommendationListenStatsProvider = InMemoryListenStatsProvider(),
        likedSongs: [Song] = [],
        recentHistory: [Song] = [],
        contextAnchorSong: Song? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async -> RecommendationBatchResult {
        _ = await preferenceRepo.updateMode(
            userId: userId,
            mode: mode,
            cloudClient: cloudClient,
            isLoggedIn: isLoggedIn
        )
        return await recommendBatch(
            userId: userId,
            mode: mode,
            size: size,
            cloudDataSource: cloudDataSource,
            preferenceRepo: preferenceRepo,
            tasteProfileRepo: tasteProfileRepo,
            tagCache: tagCache,
            listenStats: listenStats,
            likedSongs: likedSongs,
            recentHistory: recentHistory,
            contextAnchorSong: contextAnchorSong,
            isAutoRefill: false,
            nowMs: nowMs
        )
    }

    /// Streams the next Personal FM batch when auto-refill is enabled (`preference.autoRefillEnabled == true`).
    /// Returns `nil` when the user has disabled auto-refill.
    public func recommendAutoRefillBatch(
        userId: String?,
        mode: RecommendationMode? = nil,
        size: Int = 15,
        currentQueueSongs: [Song] = [],
        cloudDataSource: any RecommendationCloudDataSource,
        preferenceRepo: RecommendationPreferenceRepository,
        tasteProfileRepo: PersonalTasteProfileRepository,
        tagCache: SongTagMetadataCache,
        listenStats: any RecommendationListenStatsProvider = InMemoryListenStatsProvider(),
        likedSongs: [Song] = [],
        recentHistory: [Song] = [],
        contextAnchorSong: Song? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async -> RecommendationBatchResult? {
        let pref = await preferenceRepo.currentPreference(userId: userId)
        guard pref.autoRefillEnabled else { return nil }
        let activeMode = mode ?? pref.mode
        var queueKeys = Set<String>()
        var queueTrackKeys = Set<String>()
        for s in currentQueueSongs {
            queueKeys.insert(PersonalTasteProfileRepository.normalizeSongKey(s))
            let tk = Self.normalizeTrackDedupeKey(s)
            if !tk.isEmpty { queueTrackKeys.insert(tk) }
        }
        return await recommendBatch(
            userId: userId,
            mode: activeMode,
            size: size,
            cloudDataSource: cloudDataSource,
            preferenceRepo: preferenceRepo,
            tasteProfileRepo: tasteProfileRepo,
            tagCache: tagCache,
            listenStats: listenStats,
            likedSongs: likedSongs,
            recentHistory: recentHistory,
            extraExcludeKeys: queueKeys,
            extraExcludeTrackKeys: queueTrackKeys,
            contextAnchorSong: contextAnchorSong,
            isAutoRefill: true,
            nowMs: nowMs
        )
    }

    // MARK: - Full Hybrid End-to-End Recommendation Pipeline

    /// Primary hybrid on-device + cloud recommendation entrypoint returning structured `RecommendationBatchResult`.
    public func recommendBatch(
        userId: String?,
        mode: RecommendationMode,
        size: Int = 20,
        cloudDataSource: any RecommendationCloudDataSource,
        preferenceRepo: RecommendationPreferenceRepository,
        tasteProfileRepo: PersonalTasteProfileRepository,
        tagCache: SongTagMetadataCache,
        listenStats: any RecommendationListenStatsProvider = InMemoryListenStatsProvider(),
        likedSongs: [Song] = [],
        recentHistory: [Song] = [],
        extraExcludeKeys: Set<String> = [],
        extraExcludeTrackKeys: Set<String> = [],
        sessionExcludeKeys: Set<String>? = nil,
        sessionExcludeTrackKeys: Set<String>? = nil,
        contextAnchorSong: Song? = nil,
        markShownImmediately: Bool = true,
        isAutoRefill: Bool = false,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        seed: UInt64? = nil
    ) async -> RecommendationBatchResult {
        let targetSize = min(max(size, 1), 40)
        let batchIdx = batchCursor & Int.max
        batchCursor &+= 1

        let initialAccountToken = await cloudDataSource.currentAccountToken()
        let preference = await preferenceRepo.currentPreference(userId: userId)
        let blacklistMatcher = await preferenceRepo.blacklistMatcher(userId: userId)
        let snapshot = await tasteProfileRepo.buildScoringSnapshot(
            userId: userId,
            listenStats: listenStats,
            likedSongs: likedSongs,
            recentHistory: recentHistory,
            tagCache: tagCache,
            preference: preference,
            nowMs: nowMs
        )

        let scopeKey = "\(userId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "guest")|\(mode.code)"
        let effectiveSessionKeys = sessionExcludeKeys ?? Set(sessionExposedKeysByScope[scopeKey]?.elementsSnapshot() ?? [])
        let effectiveSessionTrackKeys = sessionExcludeTrackKeys ?? Set(sessionExposedTrackKeysByScope[scopeKey]?.elementsSnapshot() ?? [])

        // Cold-start seed backfill from cloud history + listen rank (skipped after explicit clean-slate reset).
        let effectiveSeeds: [Song]
        if !snapshot.topTasteSeeds.isEmpty {
            effectiveSeeds = snapshot.topTasteSeeds
        } else if snapshot.isTasteResetClean {
            effectiveSeeds = []
        } else {
            async let recentDef = cloudDataSource.recallLatestListenSongs(pageSize: 30)
            async let rankDef = cloudDataSource.recallCloudListenRank(type: 0)
            let (recentList, rankList) = await (recentDef, rankDef)
            var seen = Set<String>()
            var combined: [Song] = []
            for s in Array(rankList.prefix(20)) + recentList {
                if seen.insert(PersonalTasteProfileRepository.normalizeSongKey(s)).inserted {
                    combined.append(s)
                }
            }
            effectiveSeeds = combined
        }

        let rotatedSeeds: [Song]
        if !effectiveSeeds.isEmpty {
            let offset = (batchIdx * 7) % effectiveSeeds.count
            rotatedSeeds = Array((effectiveSeeds.dropFirst(offset) + effectiveSeeds.prefix(offset)).prefix(12))
        } else {
            rotatedSeeds = []
        }

        // Prioritize low-historical-affinity boosted languages (up to 4 concurrent).
        let boostedLangCodes = Array(
            preference.boostedLanguageCodes()
                .sorted { (snapshot.languageAffinity[$0] ?? 0.0) < (snapshot.languageAffinity[$1] ?? 0.0) }
                .prefix(4)
        )

        // Discovery auto-exploration languages (unfamiliar vocal languages not blocked/reduced/boosted).
        let discoveryAutoExploreLangs: [String]
        if mode == .discovery {
            let extraCount = boostedLangCodes.isEmpty ? 2 : (boostedLangCodes.count <= 3 ? 1 : 0)
            discoveryAutoExploreLangs = Self.resolveDiscoveryExploreLanguageCodes(
                preference: preference,
                snapshot: snapshot,
                batchIdx: batchIdx,
                maxCount: extraCount,
                excludeCodes: Set(boostedLangCodes)
            )
        } else {
            discoveryAutoExploreLangs = []
        }

        var recallLangSeen = Set<String>()
        let recallLangCodes = (boostedLangCodes + discoveryAutoExploreLangs).filter { recallLangSeen.insert($0).inserted }

        // Cross-language 1-hop diffusion seeds (round-robin across boosted language user seeds).
        let boostedUserSeeds: [Song] = {
            guard !boostedLangCodes.isEmpty && !snapshot.boostedLanguageSeeds.isEmpty else { return [] }
            var seeds: [Song] = []
            var round = 0
            while seeds.count < 6 && round < 6 {
                var addedAny = false
                for code in boostedLangCodes {
                    let list = snapshot.boostedLanguageSeeds[code] ?? []
                    if round < list.count {
                        seeds.append(list[round])
                        addedAny = true
                        if seeds.count >= 6 { break }
                    }
                }
                if !addedAny { break }
                round += 1
            }
            return seeds
        }()

        // 1. Mode-aware multi-channel concurrent recall (4-permit gate to protect playback URL bandwidth).
        let recallGate = AsyncConcurrencyGate(permits: 4)
        let pfmAnchor = Self.resolvePersonalFmPrimaryAnchor(
            mode: mode,
            contextAnchorSong: contextAnchorSong,
            rotatedSeeds: rotatedSeeds,
            blacklistMatcher: blacklistMatcher
        )
        let primaryStyleTagArg = Self.resolveEverydayStyleTagArg(
            mode: mode,
            preference: preference,
            snapshot: snapshot,
            batchIdx: batchIdx
        )
        let discoveryExtraStylePair = (mode == .discovery)
            ? Self.resolveDiscoveryUnfamiliarStyleArg(
                preference: preference,
                snapshot: snapshot,
                batchIdx: batchIdx,
                primaryTagArg: primaryStyleTagArg
            )
            : nil

        async let pfm1Task = recallGate.withPermit {
            await cloudDataSource.recallPersonalFmStream(mode: mode, anchorSong: pfmAnchor, batchIdx: batchIdx, subIdx: 0)
        }
        async let pfm2Task = recallGate.withPermit {
            let anchor2 = (mode == .discovery) ? nil : (rotatedSeeds.count > 3 ? rotatedSeeds[3] : nil)
            return await cloudDataSource.recallPersonalFmStream(mode: mode, anchorSong: anchor2, batchIdx: batchIdx, subIdx: 1)
        }
        async let cfTask: [Song] = Self.runGated(
            when: mode != .discovery && !rotatedSeeds.isEmpty,
            default: [],
            gate: recallGate
        ) {
            await cloudDataSource.recallAiSeedRecommend(seedSongs: rotatedSeeds)
        }
        async let relatedDiffusionTask: [Song] = Self.runGated(
            when: !boostedUserSeeds.isEmpty,
            default: [],
            gate: recallGate
        ) {
            await cloudDataSource.recallAiSeedRecommend(seedSongs: boostedUserSeeds)
        }
        async let conceptAiTask = recallGate.withPermit {
            let page = (mode == .discovery) ? ((batchIdx % 10) + 1) : ((batchIdx % 8) + 1)
            return await cloudDataSource.recallConceptAiSongs(page: page)
        }
        async let dailyRecTask: [Song] = Self.runGated(
            when: mode != .discovery,
            default: [],
            gate: recallGate
        ) {
            await cloudDataSource.recallDailyRecommend()
        }
        async let youthCardTask = recallGate.withPermit {
            let cardId: Int
            switch mode {
            case .familiar: cardId = (batchIdx % 2 == 0) ? 3001 : 3014
            case .discovery: cardId = (batchIdx % 2 == 0) ? 3004 : 3005
            case .balanced:
                switch batchIdx % 3 {
                case 0: cardId = 3001
                case 1: cardId = 3004
                default: cardId = 3005
                }
            }
            return await cloudDataSource.recallYouthSingleCard(cardId: cardId, pageSize: 30)
        }
        async let youthBlindBoxTask: [Song] = Self.runGated(
            when: mode != .familiar,
            default: [],
            gate: recallGate
        ) {
            await cloudDataSource.recallYouthTagBlindBox()
        }
        async let legacySingleCardTask = recallGate.withPermit {
            let cardId: String
            switch mode {
            case .familiar: cardId = "1"
            case .discovery: cardId = "4"
            case .balanced: cardId = String((batchIdx % 3) + 1)
            }
            let seeds = (mode == .discovery) ? [] : Array(rotatedSeeds.prefix(6))
            return await cloudDataSource.recallLegacySingleCard(cardId: cardId, seedSongs: seeds)
        }
        async let styleTask: [Song] = Self.runGated(
            when: !primaryStyleTagArg.isEmpty,
            default: [],
            gate: recallGate
        ) {
            await cloudDataSource.recallEverydayStyleSongs(tagIds: primaryStyleTagArg)
        }
        let extraStyleTagArg = discoveryExtraStylePair?.tagArg ?? ""
        async let discoveryExtraStyleTask: [Song] = Self.runGated(
            when: !extraStyleTagArg.isEmpty,
            default: [],
            gate: recallGate
        ) {
            await cloudDataSource.recallEverydayStyleSongs(tagIds: extraStyleTagArg)
        }
        async let artistDeepCutTask: [Song] = Self.runGated(
            when: mode != .discovery && !rotatedSeeds.isEmpty,
            default: [],
            gate: recallGate
        ) {
            await Self.recallArtistDeepCuts(seeds: rotatedSeeds, batchIdx: batchIdx, cloudDataSource: cloudDataSource)
        }
        async let targetedLangTask: [TargetedChannelOutput] = Self.recallTargetedLanguagesGated(
            langCodes: recallLangCodes,
            mode: mode,
            batchIdx: batchIdx,
            enabledStyleIds: preference.enabledStyleIds,
            cloudDataSource: cloudDataSource,
            gate: recallGate
        )

        let (pfm1, pfm2, cfSongs, relatedFromUser, conceptAiSongs, dailyRecSongs) = await (
            pfm1Task, pfm2Task, cfTask, relatedDiffusionTask, conceptAiTask, dailyRecTask
        )
        let (youthCardSongs, youthBlindBoxSongs, legacyCardSongs, styleSongs, extraStyleSongs, artistDeepCuts, targetedOutputs) = await (
            youthCardTask, youthBlindBoxTask, legacySingleCardTask, styleTask, discoveryExtraStyleTask, artistDeepCutTask, targetedLangTask
        )

        // 2. Per-channel relative rank normalization + consensus counting + cross-version deduplication.
        let aggregator = RecallCandidateAggregator(expectedSize: 320)
        aggregator.addChannel(songs: pfm1, source: .personalFm, channelIndex: 0)
        aggregator.addChannel(songs: pfm2, source: .personalFm, channelIndex: 1)
        aggregator.addChannel(songs: cfSongs, source: .aiCfSeed, channelIndex: 2)
        aggregator.addChannel(
            songs: youthCardSongs,
            source: mode == .discovery ? .youthDiscovery : .youthPersonal,
            channelIndex: 3
        )
        aggregator.addChannel(songs: youthBlindBoxSongs, source: .youthTagBlindBox, channelIndex: 4)
        aggregator.addChannel(songs: conceptAiSongs, source: .conceptAi, channelIndex: 5)
        aggregator.addChannel(songs: legacyCardSongs, source: .singleCard, channelIndex: 6)
        let primaryStyleHint = primaryStyleTagArg
            .split(separator: ",")
            .first
            .flatMap { Self.everydayTagToStyleId[String($0).trimmingCharacters(in: .whitespaces)] } ?? ""
        aggregator.addChannel(songs: styleSongs, source: .styleRec, channelIndex: 7, channelStyleHint: primaryStyleHint)
        aggregator.addChannel(songs: artistDeepCuts, source: .artistDeepCut, channelIndex: 8)
        if !dailyRecSongs.isEmpty {
            aggregator.addChannel(songs: dailyRecSongs, source: .dailyRecommend, channelIndex: 9)
        }
        if mode != .discovery && !snapshot.familiarRediscoveryCandidates.isEmpty {
            aggregator.addChannel(songs: snapshot.familiarRediscoveryCandidates, source: .familiarRediscovery, channelIndex: 10)
        }

        var nextChannelIdx = 11
        if !extraStyleSongs.isEmpty {
            aggregator.addChannel(
                songs: extraStyleSongs,
                source: .styleRec,
                channelIndex: nextChannelIdx,
                channelStyleHint: discoveryExtraStylePair?.styleId ?? ""
            )
            nextChannelIdx += 1
        }
        let singleBoostedHint = boostedLangCodes.count == 1 ? boostedLangCodes[0] : ""
        if !relatedFromUser.isEmpty {
            aggregator.addChannel(
                songs: relatedFromUser,
                source: .relatedSeedDiffusion,
                channelIndex: nextChannelIdx,
                channelLanguageHint: singleBoostedHint
            )
            nextChannelIdx += 1
        }

        var targetedSeedPool: [Song] = []
        var totalTargetedCount = 0
        for out in targetedOutputs where !out.songs.isEmpty {
            totalTargetedCount += out.songs.count
            aggregator.addChannel(
                songs: out.songs,
                source: .targetedLangRec,
                channelIndex: nextChannelIdx,
                channelLanguageHint: out.langCode,
                channelStyleHint: out.styleHint
            )
            nextChannelIdx += 1
            if targetedSeedPool.count < 8 {
                if let first = out.songs.first(where: { $0.albumAudioId > 0 || $0.audioId > 0 }) {
                    targetedSeedPool.append(first)
                }
                if out.songs.count > 3, (out.songs[3].albumAudioId > 0 || out.songs[3].audioId > 0) {
                    targetedSeedPool.append(out.songs[3])
                }
            }
        }

        // Cross-language 1-hop diffusion fallback when user has no historical seeds for boosted language.
        if mode == .discovery
            && boostedUserSeeds.isEmpty
            && !boostedLangCodes.isEmpty
            && (1 ... 44).contains(totalTargetedCount)
            && targetedSeedPool.count >= 2 {
            let expanded = await cloudDataSource.recallAiSeedRecommend(seedSongs: Array(targetedSeedPool.prefix(5)))
            if !expanded.isEmpty {
                aggregator.addChannel(
                    songs: expanded,
                    source: .relatedSeedDiffusion,
                    channelIndex: nextChannelIdx,
                    channelLanguageHint: singleBoostedHint
                )
                nextChannelIdx += 1
            }
        }

        // Deep paging backfill when repeated refreshes leave fewer than `targetSize + 6` fresh tracks.
        let preCheckStrictKeys = extraExcludeKeys.union(effectiveSessionKeys).union(snapshot.cooldownSongKeys)
        let preCheckStrictTrackKeys = extraExcludeTrackKeys.union(effectiveSessionTrackKeys)
        let initialBuilt = aggregator.build()
        let unshownCount = initialBuilt.reduce(into: 0) { count, rc in
            guard !Self.isUnplayableCandidate(rc.song) else { return }
            let sk = PersonalTasteProfileRepository.normalizeSongKey(rc.song)
            let tk = rc.trackDedupeKey.isEmpty ? Self.normalizeTrackDedupeKey(rc.song, artistsLower: rc.artistsLower) : rc.trackDedupeKey
            let excluded = preCheckStrictKeys.contains(sk) || (!tk.isEmpty && preCheckStrictTrackKeys.contains(tk))
            let collectedInDiscovery = (mode == .discovery) && (
                rc.song.isFavorite
                    || snapshot.collectedSongKeys.contains(sk)
                    || (!tk.isEmpty && snapshot.collectedTrackKeys.contains(tk))
            )
            if !excluded && !collectedInDiscovery { count += 1 }
        }

        var usedFallbackPool = false
        var dedupedCandidates = initialBuilt
        let shouldDeepRecall: Bool
        if unshownCount < targetSize + 6 {
            shouldDeepRecall = await cloudDataSource.isAccountUnchanged(since: initialAccountToken)
        } else {
            shouldDeepRecall = false
        }
        if shouldDeepRecall {
            let deepIdx = batchIdx + 1
            let fallbackLang = recallLangCodes.first
                ?? Self.resolveDiscoveryExploreLanguageCodes(preference: preference, snapshot: snapshot, batchIdx: deepIdx, maxCount: 1).first
                ?? SongLangTag.languageTags.first(where: { preference.weightFor($0) > 0 })?.code
            let extraAltStyleTag = Self.resolveEverydayStyleTagArg(mode: mode, preference: preference, snapshot: snapshot, batchIdx: deepIdx + 2)

            let resolvedFallbackLang = fallbackLang ?? ""
            async let extraPfmTask = cloudDataSource.recallPersonalFmStream(
                mode: mode,
                anchorSong: (mode == .discovery) ? nil : (rotatedSeeds.count > 5 ? rotatedSeeds[5] : nil),
                batchIdx: deepIdx,
                subIdx: 2
            )
            async let extraAiTask = cloudDataSource.recallConceptAiSongs(page: ((deepIdx + 3) % 12) + 1)
            async let extraLangTask: [TargetedChannelOutput] = Self.runIf(!resolvedFallbackLang.isEmpty, default: []) {
                await Self.recallTargetedLanguageBatch(
                    langCode: resolvedFallbackLang,
                    mode: mode,
                    batchIdx: deepIdx + 2,
                    enabledStyleIds: preference.enabledStyleIds,
                    cloudDataSource: cloudDataSource
                )
            }
            async let extraAltStyleTask: [Song] = Self.runIf(!extraAltStyleTag.isEmpty, default: []) {
                await cloudDataSource.recallEverydayStyleSongs(tagIds: extraAltStyleTag)
            }
            async let hotFallbackTask: [Song] = Self.runIf(unshownCount < 4, default: []) {
                await cloudDataSource.recallHotFallbackSongs(page: (deepIdx % 4) + 1)
            }

            let (extraPfm, extraAi, extraLangOuts, extraAltStyle, hotFallback) = await (
                extraPfmTask, extraAiTask, extraLangTask, extraAltStyleTask, hotFallbackTask
            )
            aggregator.addChannel(songs: extraPfm, source: .personalFm, channelIndex: nextChannelIdx); nextChannelIdx += 1
            aggregator.addChannel(songs: extraAi, source: .conceptAi, channelIndex: nextChannelIdx); nextChannelIdx += 1
            aggregator.addChannel(songs: extraAltStyle, source: .styleRec, channelIndex: nextChannelIdx); nextChannelIdx += 1
            for out in extraLangOuts where !out.songs.isEmpty {
                aggregator.addChannel(
                    songs: out.songs,
                    source: .targetedLangRec,
                    channelIndex: nextChannelIdx,
                    channelLanguageHint: out.langCode,
                    channelStyleHint: out.styleHint
                )
                nextChannelIdx += 1
            }
            if !hotFallback.isEmpty {
                usedFallbackPool = true
                aggregator.addChannel(songs: hotFallback, source: .hotFallback, channelIndex: nextChannelIdx)
                nextChannelIdx += 1
            }
            dedupedCandidates = aggregator.build()
        }

        if Task.isCancelled {
            return RecommendationBatchResult(mode: mode, cards: [], batchIndex: batchIdx, isAutoRefill: isAutoRefill, generatedAtMs: nowMs)
        }
        if !(await cloudDataSource.isAccountUnchanged(since: initialAccountToken)) {
            return RecommendationBatchResult(mode: mode, cards: [], batchIndex: batchIdx, isAutoRefill: isAutoRefill, generatedAtMs: nowMs)
        }

        var uniqueSongs: [Song] = []
        uniqueSongs.reserveCapacity(dedupedCandidates.count)
        var channelLanguageHints: [String: String] = [:]
        var channelStyleHints: [String: String] = [:]
        var prioritySongKeys = Set<String>()
        for rc in dedupedCandidates {
            uniqueSongs.append(rc.song)
            let pk = SongTagMetadataCache.songPrimaryKey(rc.song)
            if !rc.channelLanguageHint.isEmpty { channelLanguageHints[pk] = rc.channelLanguageHint }
            if !rc.channelStyleHint.isEmpty { channelStyleHints[pk] = rc.channelStyleHint }
            if rc.source == .targetedLangRec || rc.source == .relatedSeedDiffusion {
                prioritySongKeys.insert(pk)
            }
        }

        let metaByPrimaryKey = await tagCache.enrichAndResolveBatch(
            songs: uniqueSongs,
            remoteFetcher: cloudDataSource.songTagFetcher(),
            channelLanguageHints: channelLanguageHints,
            prioritySongKeys: prioritySongKeys,
            nowMs: nowMs
        )
        let metaResolver: (Song) -> SongTagMetadata = { s in
            let pk = SongTagMetadataCache.songPrimaryKey(s)
            var base = metaByPrimaryKey[pk] ?? SongTagMetadataCache.resolveStatelessFast(s, channelLanguageHint: channelLanguageHints[pk] ?? "", nowMs: nowMs)
            if let styleHint = channelStyleHints[pk], !styleHint.isEmpty, !base.styleIds.contains(styleHint) {
                base.styleIds.insert(styleHint)
            }
            return base
        }

        if Task.isCancelled {
            return RecommendationBatchResult(mode: mode, cards: [], batchIndex: batchIdx, isAutoRefill: isAutoRefill, generatedAtMs: nowMs)
        }
        if !(await cloudDataSource.isAccountUnchanged(since: initialAccountToken)) {
            return RecommendationBatchResult(mode: mode, cards: [], batchIndex: batchIdx, isAutoRefill: isAutoRefill, generatedAtMs: nowMs)
        }

        // 3. Single-pass scoring, hard-block filtering, mode quotas, and 4D MMR diversity reranking.
        var rng = SeededRandomNumberGenerator(seed: seed ?? UInt64(bitPattern: nowMs ^ Int64(batchIdx &* 31_337)))
        let primaryCards = rankAndSelectCards(
            candidates: dedupedCandidates,
            metaResolver: metaResolver,
            mode: mode,
            size: targetSize,
            preference: preference,
            blacklistMatcher: blacklistMatcher,
            snapshot: snapshot,
            extraExcludeKeys: extraExcludeKeys,
            extraExcludeTrackKeys: extraExcludeTrackKeys,
            sessionExcludeKeys: effectiveSessionKeys,
            sessionExcludeTrackKeys: effectiveSessionTrackKeys,
            using: &rng
        )
        let selectedSongs = primaryCards.map(\.song)
        for card in primaryCards where !card.reason.isEmpty {
            reasonBySongKey.setValue(card.reason, forKey: PersonalTasteProfileRepository.normalizeSongKey(card.song))
        }

        // Privilege enrichment + secondary safety verification (NEVER lets blacklisted/unplayable tracks slip through).
        let enrichedPrimary = await cloudDataSource.enrichSongsPrivilegeLite(selectedSongs)
        propagateEnrichedReasons(before: selectedSongs, after: enrichedPrimary)

        let inactiveLower = Set(preference.inactiveSingers.map { $0.lowercased() })
        let hardBlockCheck: (Song) -> Bool = { song in
            RecommendationPreferenceRepository.evaluateHardBlock(
                song: song,
                meta: metaResolver(song),
                preference: preference,
                blacklistMatcher: blacklistMatcher,
                inactiveSingersLower: inactiveLower
            )
        }

        let safePrimary = Self.filterSafePlayableSongs(
            enriched: enrichedPrimary,
            backupEnriched: [],
            targetSize: targetSize,
            isHardBlocked: hardBlockCheck,
            hardExcludeSongKeys: extraExcludeKeys,
            hardExcludeTrackKeys: extraExcludeTrackKeys
        )

        var allScoredCards = primaryCards
        let finalSafeSongs: [Song]
        if safePrimary.count >= targetSize {
            finalSafeSongs = safePrimary
        } else {
            var usedSongKeys = Set<String>()
            var usedTrackKeys = Set<String>()
            for s in selectedSongs + enrichedPrimary {
                usedSongKeys.insert(PersonalTasteProfileRepository.normalizeSongKey(s))
                let tk = Self.normalizeTrackDedupeKey(s)
                if !tk.isEmpty { usedTrackKeys.insert(tk) }
            }
            let remainingCandidates = dedupedCandidates.filter { rc in
                let sk = PersonalTasteProfileRepository.normalizeSongKey(rc.song)
                let tk = rc.trackDedupeKey.isEmpty ? Self.normalizeTrackDedupeKey(rc.song, artistsLower: rc.artistsLower) : rc.trackDedupeKey
                return !usedSongKeys.contains(sk) && (tk.isEmpty || !usedTrackKeys.contains(tk))
            }
            let deficit = targetSize - safePrimary.count
            let backupCards: [RecommendedSongCard]
            if !remainingCandidates.isEmpty && deficit > 0 {
                backupCards = rankAndSelectCards(
                    candidates: remainingCandidates,
                    metaResolver: metaResolver,
                    mode: mode,
                    size: min(deficit + 6, remainingCandidates.count),
                    preference: preference,
                    blacklistMatcher: blacklistMatcher,
                    snapshot: snapshot,
                    extraExcludeKeys: extraExcludeKeys.union(usedSongKeys),
                    extraExcludeTrackKeys: extraExcludeTrackKeys.union(usedTrackKeys),
                    sessionExcludeKeys: effectiveSessionKeys,
                    sessionExcludeTrackKeys: effectiveSessionTrackKeys,
                    using: &rng
                )
                for card in backupCards where !card.reason.isEmpty {
                    reasonBySongKey.setValue(card.reason, forKey: PersonalTasteProfileRepository.normalizeSongKey(card.song))
                }
                allScoredCards.append(contentsOf: backupCards)
            } else {
                backupCards = []
            }
            let backupSongs = backupCards.map(\.song)
            let backupEnriched: [Song]
            if !backupSongs.isEmpty {
                if Task.isCancelled {
                    return RecommendationBatchResult(mode: mode, cards: [], batchIndex: batchIdx, isAutoRefill: isAutoRefill, generatedAtMs: nowMs)
                }
                if !(await cloudDataSource.isAccountUnchanged(since: initialAccountToken)) {
                    return RecommendationBatchResult(mode: mode, cards: [], batchIndex: batchIdx, isAutoRefill: isAutoRefill, generatedAtMs: nowMs)
                }
                backupEnriched = await cloudDataSource.enrichSongsPrivilegeLite(backupSongs)
                propagateEnrichedReasons(before: backupSongs, after: backupEnriched)
            } else {
                backupEnriched = []
            }
            finalSafeSongs = Self.filterSafePlayableSongs(
                enriched: enrichedPrimary,
                backupEnriched: backupEnriched,
                targetSize: targetSize,
                isHardBlocked: hardBlockCheck,
                hardExcludeSongKeys: extraExcludeKeys,
                hardExcludeTrackKeys: extraExcludeTrackKeys
            )
        }

        if !(await cloudDataSource.isAccountUnchanged(since: initialAccountToken)) {
            return RecommendationBatchResult(mode: mode, cards: [], batchIndex: batchIdx, isAutoRefill: isAutoRefill, generatedAtMs: nowMs)
        }

        // Re-associate final enriched songs with their scored metadata & explainable reasons.
        var cardBySongKey: [String: RecommendedSongCard] = [:]
        var cardByTrackKey: [String: RecommendedSongCard] = [:]
        for card in allScoredCards {
            cardBySongKey[PersonalTasteProfileRepository.normalizeSongKey(card.song)] = card
            let tk = Self.normalizeTrackDedupeKey(card.song)
            if !tk.isEmpty { cardByTrackKey[tk] = card }
        }

        let finalCards: [RecommendedSongCard] = finalSafeSongs.map { song in
            let sk = PersonalTasteProfileRepository.normalizeSongKey(song)
            let tk = Self.normalizeTrackDedupeKey(song)
            let meta = metaResolver(song)
            let baseCard = cardBySongKey[sk] ?? (tk.isEmpty ? nil : cardByTrackKey[tk])
            let resolvedReason = reasonBySongKey.value(forKey: sk)
                ?? baseCard?.reason
                ?? Self.buildReason(
                    mode: mode,
                    song: song,
                    meta: meta,
                    source: .personalFm,
                    isFamiliarRediscovery: false,
                    isReducedLanguageProbe: false,
                    isBoostedLanguage: false,
                    isHabitualArtist: false,
                    matchedExplicitStyleIds: [],
                    langAff: 0.0,
                    banditBonus: 0.0,
                    channelHitCount: 1
                )
            return RecommendedSongCard(
                id: song.id,
                song: song,
                mode: mode,
                reason: resolvedReason,
                score: baseCard?.score ?? 0.0,
                sourceLabel: baseCard?.sourceLabel ?? RecommendationCandidateSource.personalFm.displayLabel,
                metadata: meta,
                isCollected: baseCard?.isCollected ?? song.isFavorite,
                isFamiliarRediscovery: baseCard?.isFamiliarRediscovery ?? false,
                isBoostedLanguage: baseCard?.isBoostedLanguage ?? false,
                isReducedLanguageProbe: baseCard?.isReducedLanguageProbe ?? false
            )
        }

        if markShownImmediately && !finalSafeSongs.isEmpty {
            await tasteProfileRepo.markRecommendedShown(userId: userId, songs: finalSafeSongs, nowMs: nowMs)
            recordSessionShown(scopeKey: scopeKey, songs: finalSafeSongs)
        }

        return RecommendationBatchResult(
            mode: mode,
            cards: finalCards,
            batchIndex: batchIdx,
            isAutoRefill: isAutoRefill,
            generatedAtMs: nowMs,
            usedFallbackPool: usedFallbackPool
        )
    }

    // MARK: - Pure Offline Ranking & 4D MMR Entrypoints (Testable Without Network)

    /// Pure deterministic ranking pipeline accepting `(Song, RecommendationCandidateSource)` pairs.
    public func rankAndSelect<R: RandomNumberGenerator>(
        candidates: [(song: Song, source: RecommendationCandidateSource)],
        metaResolver: (Song) -> SongTagMetadata = { SongTagMetadataCache.resolveStatelessFast($0) },
        mode: RecommendationMode,
        size: Int,
        preference: RecommendationPreference,
        blacklistMatcher: LocalBlacklistMatcher? = nil,
        snapshot: TasteScoringSnapshot = TasteScoringSnapshot(),
        extraExcludeKeys: Set<String> = [],
        extraExcludeTrackKeys: Set<String> = [],
        sessionExcludeKeys: Set<String> = [],
        sessionExcludeTrackKeys: Set<String> = [],
        using rng: inout R
    ) -> [RecommendedSongCard] {
        guard !candidates.isEmpty, size > 0 else { return [] }
        var channelTotals: [RecommendationCandidateSource: Int] = [:]
        for (song, source) in candidates {
            let titleTrim = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !titleTrim.isEmpty && titleTrim != "未知歌曲" else { continue }
            channelTotals[source, default: 0] += 1
        }
        var channelCursors: [RecommendationCandidateSource: Int] = [:]
        let aggregator = RecallCandidateAggregator(expectedSize: candidates.count)
        for (song, source) in candidates {
            let titleTrim = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !titleTrim.isEmpty && titleTrim != "未知歌曲" else { continue }
            let localIdx = channelCursors[source, default: 0]
            channelCursors[source] = localIdx + 1
            let rankRatio = Self.computeSourceRankRatio(localIdx: localIdx, channelSize: channelTotals[source] ?? 1)
            aggregator.addOne(song: song, source: source, sourceRankRatio: rankRatio, channelBit: source.ordinalBit)
        }
        let resolvedMatcher = blacklistMatcher ?? LocalBlacklistMatcher.fromEntries(
            songs: preference.blacklistedSongs,
            singers: preference.blacklistedSingers
        )
        return rankAndSelectCards(
            candidates: aggregator.build(),
            metaResolver: metaResolver,
            mode: mode,
            size: size,
            preference: preference,
            blacklistMatcher: resolvedMatcher,
            snapshot: snapshot,
            extraExcludeKeys: extraExcludeKeys,
            extraExcludeTrackKeys: extraExcludeTrackKeys,
            sessionExcludeKeys: sessionExcludeKeys,
            sessionExcludeTrackKeys: sessionExcludeTrackKeys,
            using: &rng
        )
    }

    /// Core single-pass ranking, hard-block filtering, mode quota assembly, and 4D MMR diversity reranking.
    public func rankAndSelectCards<R: RandomNumberGenerator>(
        candidates: [RecommendationRecallCandidate],
        metaResolver: (Song) -> SongTagMetadata,
        mode: RecommendationMode,
        size: Int,
        preference: RecommendationPreference,
        blacklistMatcher: LocalBlacklistMatcher,
        snapshot: TasteScoringSnapshot,
        extraExcludeKeys: Set<String> = [],
        extraExcludeTrackKeys: Set<String> = [],
        sessionExcludeKeys: Set<String> = [],
        sessionExcludeTrackKeys: Set<String> = [],
        using rng: inout R
    ) -> [RecommendedSongCard] {
        guard !candidates.isEmpty, size > 0 else { return [] }

        let familiarKeySet = Set(snapshot.familiarRediscoveryCandidates.map { PersonalTasteProfileRepository.normalizeSongKey($0) })
        let reducedLangCodes = preference.reducedLanguageCodes()
        let boostedLangCodes = preference.boostedLanguageCodes()
        let boostedLangSet = Set(boostedLangCodes)
        let unfamiliarLangSet = (mode == .discovery) ? Self.collectUnfamiliarLanguageSet(preference: preference, snapshot: snapshot) : []
        let enabledStyles = preference.enabledStyleIds

        // Per-batch Discounted Thompson Sampling draws (O(|arms|), zero hot-loop overhead).
        var sampledLangBandit: [String: Double] = [:]
        var sampledStyleBandit: [String: Double] = [:]
        for (fk, param) in snapshot.banditArmParams {
            if fk.hasPrefix("lang:") {
                sampledLangBandit[String(fk.dropFirst(5))] = BanditDistributionSampler.sampleBeta(
                    alpha: param.alpha,
                    beta: param.beta,
                    using: &rng
                )
            } else if fk.hasPrefix("style:") {
                sampledStyleBandit[String(fk.dropFirst(6))] = BanditDistributionSampler.sampleBeta(
                    alpha: param.alpha,
                    beta: param.beta,
                    using: &rng
                )
            }
        }
        let banditScale: Double
        switch mode {
        case .discovery: banditScale = 0.42
        case .balanced: banditScale = 0.24
        case .familiar: banditScale = 0.10
        }

        let inactiveSingersLower = Set(preference.inactiveSingers.map { $0.lowercased() })
        let hasMultiArtistInactive = inactiveSingersLower.contains { s in
            s.contains("/") || s.contains("、") || s.contains(",") || s.contains("&") || s.contains("，")
        }
        let strictExcludedKeys = snapshot.cooldownSongKeys
            .union(snapshot.recentlyPlayed7dKeys)
            .union(extraExcludeKeys)
            .union(sessionExcludeKeys)

        var langSlotDeltas: [String: Double] = [:]
        var styleSlotDeltas: [String: Double] = [:]
        if snapshot.timeSlotEnabled && !snapshot.timeSlotDeltaByFeature.isEmpty {
            for (k, v) in snapshot.timeSlotDeltaByFeature {
                if k.hasPrefix("lang:") {
                    langSlotDeltas[String(k.dropFirst(5))] = v
                } else if k.hasPrefix("style:") {
                    styleSlotDeltas[String(k.dropFirst(6))] = v
                }
            }
        }

        var scoredStrict: [ScoredRecommendationCandidate] = []
        scoredStrict.reserveCapacity(candidates.count)
        var scoredRelaxedCooldown: [ScoredRecommendationCandidate] = []
        var scoredRelaxedSession: [ScoredRecommendationCandidate] = []

        for rc in candidates {
            let song = rc.song
            let source = rc.source
            guard !Self.isUnplayableCandidate(song) else { continue }

            let meta = metaResolver(song)
            let artistsLower = rc.artistsLower ?? PersonalTasteProfileRepository.splitNormalizedArtistsLower(song.artist)

            // Absolute hard constraints (blacklists, weight=0 languages/content forms). NEVER bypassed.
            if RecommendationPreferenceRepository.evaluateHardBlock(
                song: song,
                meta: meta,
                preference: preference,
                blacklistMatcher: blacklistMatcher,
                inactiveSingersLower: inactiveSingersLower,
                precomputedArtistsLower: artistsLower,
                checkRawMultiArtist: hasMultiArtistInactive
            ) {
                continue
            }

            let sk = rc.songKey.isEmpty ? PersonalTasteProfileRepository.normalizeSongKey(song) : rc.songKey
            let trackDedupeKey = rc.trackDedupeKey.isEmpty ? Self.normalizeTrackDedupeKey(song, artistsLower: artistsLower) : rc.trackDedupeKey
            if extraExcludeKeys.contains(sk) || (!trackDedupeKey.isEmpty && extraExcludeTrackKeys.contains(trackDedupeKey)) {
                continue
            }

            let isFamiliar = (source == .familiarRediscovery) || familiarKeySet.contains(sk)
            let isCollected = isFamiliar
                || song.isFavorite
                || snapshot.collectedSongKeys.contains(sk)
                || (!trackDedupeKey.isEmpty && snapshot.collectedTrackKeys.contains(trackDedupeKey))
            let isReducedProbe = !meta.languageCode.isEmpty && reducedLangCodes.contains(meta.languageCode)

            var isHabitual = false
            var artistAff = 0.0
            var maxArtistPenalty = 0.0
            for artist in artistsLower {
                if !isHabitual && snapshot.habitualTopArtistsLower.contains(artist) { isHabitual = true }
                if let aff = snapshot.artistAffinity[artist], aff > artistAff { artistAff = aff }
                if let pen = snapshot.artistPenalty[artist], pen > maxArtistPenalty { maxArtistPenalty = pen }
            }

            let rankPrior = min(max(rc.sourceRankRatio, 0.30), 1.0)
            let cloudScore = source.priorWeight * rankPrior
            let rawConsensus = Self.consensusWeightStep * Double(min(max(rc.channelHitCount - 1, 0), Self.consensusMaxExtraHits))

            let langCode = meta.languageCode
            let langAff = langCode.isEmpty ? 0.0 : (snapshot.languageAffinity[langCode] ?? 0.0)
            let isBoostedLang = !langCode.isEmpty && boostedLangSet.contains(langCode)
            let consensusBoost = (mode == .discovery && !boostedLangSet.isEmpty && !isBoostedLang)
                ? rawConsensus * 0.50
                : rawConsensus

            var styleAff = 0.0
            var matchedExplicitStyles = Set<String>()
            if !meta.styleIds.isEmpty {
                for sid in meta.styleIds {
                    if let sAff = snapshot.styleAffinity[sid], sAff > styleAff { styleAff = sAff }
                    if enabledStyles.contains(sid) { matchedExplicitStyles.insert(sid) }
                }
            }
            let tasteScore = 0.55 * artistAff + 0.25 * langAff + 0.20 * styleAff

            // Continuous language soft weight + minority boosted-language inverse-affinity gain.
            let langWeight = langCode.isEmpty ? 50 : preference.weightForCode(langCode)
            let langMod: Double
            if langWeight > 50 {
                let boostFactor = min(max(Double(langWeight - 50) / 50.0, 0.0), 1.0)
                let minorityBoost = min(max(1.0 - langAff, 0.0), 1.0) * 0.55
                langMod = (0.85 + minorityBoost) * boostFactor
            } else if langWeight >= 1 && langWeight <= 49 {
                let reduceFactor = min(max(Double(50 - langWeight) / 50.0, 0.0), 1.0)
                langMod = (mode == .discovery)
                    ? -0.25 * (0.5 + reduceFactor)
                    : -2.80 * (0.5 + reduceFactor)
            } else {
                langMod = 0.0
            }

            let styleMod: Double
            switch matchedExplicitStyles.count {
            case 0: styleMod = 0.0
            case 1: styleMod = Self.explicitStylePrimaryBoost
            default: styleMod = Self.explicitStylePrimaryBoost + Self.explicitStyleExtraBoost
            }

            // Discounted Thompson Sampling exploration bonus.
            var banditBonus = 0.0
            if !sampledLangBandit.isEmpty || !sampledStyleBandit.isEmpty {
                var drawSum = 0.0
                var drawCnt = 0
                if !langCode.isEmpty, let draw = sampledLangBandit[langCode] {
                    drawSum += (draw - 0.5)
                    drawCnt += 1
                }
                if !sampledStyleBandit.isEmpty && !meta.styleIds.isEmpty {
                    var bestCentered = 0.0
                    var hasBest = false
                    for sid in meta.styleIds {
                        if let d = sampledStyleBandit[sid] {
                            let centered = d - 0.5
                            if !hasBest || abs(centered) > abs(bestCentered) {
                                bestCentered = centered
                                hasBest = true
                            }
                        }
                    }
                    if hasBest {
                        drawSum += bestCentered * 0.85
                        drawCnt += 1
                    }
                }
                if drawCnt > 0 {
                    banditBonus = (drawSum / Double(drawCnt)) * banditScale
                }
            }

            var contentMod = 0.0
            for flag in meta.contentFlags {
                let fw = preference.weightForCode(flag)
                if fw >= 1 && fw <= 49 { contentMod -= 1.60 }
                else if fw > 50 { contentMod += 0.45 }
            }

            var slotDelta = 0.0
            if !langSlotDeltas.isEmpty || !styleSlotDeltas.isEmpty {
                var deltaSum = 0.0
                var deltaCount = 0
                if !langCode.isEmpty, let d = langSlotDeltas[langCode] {
                    deltaSum += d; deltaCount += 1
                }
                for sid in meta.styleIds {
                    if let d = styleSlotDeltas[sid] {
                        deltaSum += d; deltaCount += 1
                    }
                }
                if deltaCount > 0 {
                    slotDelta = min(
                        max(deltaSum / Double(deltaCount), -PersonalTasteProfileRepository.timeSlotMaxDelta),
                        PersonalTasteProfileRepository.timeSlotMaxDelta
                    )
                }
            }

            let skipPenalty = maxArtistPenalty * 0.45
            let snippetPenalty = Self.isShortSnippetTrack(song) ? 1.85 : 0.0
            let jitter = (BanditDistributionSampler.nextUnitDouble(using: &rng) - 0.5) * 0.14

            let isUnfamiliarLang = (mode == .discovery)
                && !unfamiliarLangSet.isEmpty
                && !isBoostedLang
                && langWeight >= 50
                && !langCode.isEmpty
                && unfamiliarLangSet.contains(langCode)
            let isUnfamiliarStyle = (mode == .discovery)
                && !meta.styleIds.isEmpty
                && styleAff < 0.40

            let discoveryLangNovelty: Double = (
                langWeight >= 50
                    && !langCode.isEmpty
                    && langCode != SongLangTag.instrumental.code
                    && !snapshot.languageAffinity.isEmpty
            ) ? min(max(1.0 - langAff, 0.0), 1.0) * 0.48 : 0.0

            let discoveryStyleNovelty: Double = (
                !meta.styleIds.isEmpty && styleAff < 0.45 && !snapshot.styleAffinity.isEmpty
            ) ? min(max(1.0 - styleAff, 0.0), 1.0) * 0.36 : 0.0

            let effectiveStyleMod = (mode == .discovery) ? styleMod * 0.72 : styleMod

            let totalScore: Double
            switch mode {
            case .familiar:
                totalScore = 0.90 * cloudScore + consensusBoost + 1.45 * tasteScore + langMod + styleMod + contentMod + slotDelta + banditBonus - skipPenalty - snippetPenalty + jitter
            case .balanced:
                totalScore = 1.05 * cloudScore + consensusBoost + 1.10 * tasteScore + langMod + styleMod + contentMod + slotDelta + banditBonus - skipPenalty - snippetPenalty + jitter
            case .discovery:
                totalScore = 1.12 * cloudScore + consensusBoost + discoveryLangNovelty + discoveryStyleNovelty + langMod + effectiveStyleMod + contentMod + slotDelta + banditBonus - skipPenalty - snippetPenalty + jitter
            }

            let sc = ScoredRecommendationCandidate(
                song: song,
                songKey: sk,
                meta: meta,
                source: source,
                score: totalScore,
                isFamiliarRediscovery: isCollected,
                isReducedLanguageProbe: isReducedProbe,
                isHabitualArtist: isHabitual,
                artistsLower: artistsLower,
                trackDedupeKey: trackDedupeKey,
                isBoostedLanguage: isBoostedLang,
                matchedExplicitStyleIds: matchedExplicitStyles,
                banditBonus: banditBonus,
                channelHitCount: rc.channelHitCount,
                reason: RecommendationReason(label: ""),
                isCollected: isCollected,
                isUnfamiliarLanguage: isUnfamiliarLang,
                isUnfamiliarStyle: isUnfamiliarStyle,
                langAff: langAff
            )

            let inSessionHistory = sessionExcludeKeys.contains(sk)
                || (!trackDedupeKey.isEmpty && sessionExcludeTrackKeys.contains(trackDedupeKey))
            if !strictExcludedKeys.contains(sk) && !inSessionHistory {
                scoredStrict.append(sc)
            } else if !inSessionHistory {
                scoredRelaxedCooldown.append(sc)
            } else {
                scoredRelaxedSession.append(sc)
            }
        }

        let primaryPickedScored = Self.assembleByModeQuotas(
            pool: scoredStrict,
            mode: mode,
            targetSize: size,
            preference: preference,
            snapshot: snapshot,
            sampledLangBandit: sampledLangBandit,
            using: &rng
        )

        func materializeCard(_ sc: ScoredRecommendationCandidate) -> RecommendedSongCard {
            let reason = sc.reason.isEmpty
                ? Self.buildReason(
                    mode: mode,
                    song: sc.song,
                    meta: sc.meta,
                    source: sc.source,
                    isFamiliarRediscovery: sc.isFamiliarRediscovery,
                    isReducedLanguageProbe: sc.isReducedLanguageProbe,
                    isBoostedLanguage: sc.isBoostedLanguage,
                    isHabitualArtist: sc.isHabitualArtist,
                    matchedExplicitStyleIds: sc.matchedExplicitStyleIds,
                    langAff: sc.langAff,
                    banditBonus: sc.banditBonus,
                    channelHitCount: sc.channelHitCount
                )
                : sc.reason
            return RecommendedSongCard(
                id: sc.song.id,
                song: sc.song,
                mode: mode,
                reason: reason,
                score: sc.score,
                sourceLabel: sc.source.displayLabel,
                metadata: sc.meta,
                isCollected: sc.isCollected,
                isFamiliarRediscovery: sc.isFamiliarRediscovery,
                isBoostedLanguage: sc.isBoostedLanguage,
                isReducedLanguageProbe: sc.isReducedLanguageProbe
            )
        }

        var cards = primaryPickedScored.map(materializeCard)
        if cards.count >= size {
            return Array(cards.prefix(size))
        }

        // Small-sample relaxed fallback: relax old cooldown first, then older session keys;
        // NEVER relax hard blocks, extraExcludeKeys, or cross-version dedup.
        let maxCollectedTotal: Int
        switch mode {
        case .discovery:
            maxCollectedTotal = 0
        case .balanced:
            maxCollectedTotal = min(max(Int((Double(size) * Self.balancedCollectedQuotaRatio).rounded()), 0), 2)
        case .familiar:
            let cap = max(1, Int((Double(size) * Self.familiarCollectedQuotaRatio).rounded()))
            let floor = size >= 5 ? 1 : 0
            maxCollectedTotal = min(max(Int((Double(size) * Self.familiarCollectedQuotaRatio).rounded()), floor), cap)
        }
        var pickedCollectedCount = cards.filter(\.isCollected).count
        var alreadyKeys = Set(cards.map { PersonalTasteProfileRepository.normalizeSongKey($0.song) })
        var alreadyTrackKeys = Set(cards.compactMap {
            let tk = Self.normalizeTrackDedupeKey($0.song)
            return tk.isEmpty ? nil : tk
        })
        var mergedIndex = RecommendationSongIdentityIndex.fromSongs(cards.map(\.song))

        func appendFromRelaxed(_ sourcePool: [ScoredRecommendationCandidate], allowCollectedOverCap: Bool) {
            guard cards.count < size, !sourcePool.isEmpty else { return }
            let filtered = sourcePool
                .filter { cand in
                    !alreadyKeys.contains(cand.songKey)
                        && (cand.trackDedupeKey.isEmpty || !alreadyTrackKeys.contains(cand.trackDedupeKey))
                }
                .filter { cand in
                    if mode == .discovery {
                        return !cand.isCollected && !cand.isReducedLanguageProbe
                    }
                    return !cand.isReducedLanguageProbe && (allowCollectedOverCap || !cand.isCollected || pickedCollectedCount < maxCollectedTotal)
                }
                .sorted { lhs, rhs in
                    if lhs.isCollected != rhs.isCollected { return !lhs.isCollected }
                    return lhs.score > rhs.score
                }
            for cand in filtered {
                if cards.count >= size { break }
                if cand.isCollected && !allowCollectedOverCap && pickedCollectedCount >= maxCollectedTotal { continue }
                if !cand.trackDedupeKey.isEmpty && alreadyTrackKeys.contains(cand.trackDedupeKey) { continue }
                if !mergedIndex.contains(cand.song) {
                    cards.append(materializeCard(cand))
                    mergedIndex.insert(cand.song)
                    if cand.isCollected { pickedCollectedCount += 1 }
                    alreadyKeys.insert(cand.songKey)
                    if !cand.trackDedupeKey.isEmpty { alreadyTrackKeys.insert(cand.trackDedupeKey) }
                }
            }
        }

        appendFromRelaxed(scoredRelaxedCooldown, allowCollectedOverCap: false)
        appendFromRelaxed(scoredRelaxedSession, allowCollectedOverCap: false)
        if mode != .discovery && cards.count < size {
            appendFromRelaxed(scoredRelaxedCooldown, allowCollectedOverCap: true)
            appendFromRelaxed(scoredRelaxedSession, allowCollectedOverCap: true)
        }
        return Array(cards.prefix(size))
    }

    // MARK: - 4D MMR Diversity Spacing (Artist / Album+Cover / Language / Genre Jaccard + Source)

    /// 4-Dimensional Maximal Marginal Relevance diversity reranking:
    /// Jointly enforces artist spacing window (`minGap`), album/cover deduplication, language streak cap,
    /// genre Jaccard dissimilarity, and source channel alternation while preserving top relevance.
    public static func enforceMmrDiversitySpacing(
        candidates: [ScoredRecommendationCandidate],
        minGap: Int,
        mode: RecommendationMode = .balanced
    ) -> [ScoredRecommendationCandidate] {
        guard candidates.count > 2 else { return candidates }
        var remaining = candidates
        var result: [ScoredRecommendationCandidate] = []
        result.reserveCapacity(candidates.count)
        var recentArtistCounts: [String: Int] = [:]

        var minScore = Double.infinity
        var maxScore = -Double.infinity
        for c in remaining {
            if c.score < minScore { minScore = c.score }
            if c.score > maxScore { maxScore = c.score }
        }
        let spanRaw = maxScore - minScore
        let scoreSpan = spanRaw > 1e-6 ? spanRaw : 1.0
        let lambda: Double
        switch mode {
        case .discovery: lambda = 0.58
        case .balanced: lambda = 0.68
        case .familiar: lambda = 0.74
        }

        func hasArtistConflict(_ cand: ScoredRecommendationCandidate) -> Bool {
            for a in cand.artistsLower {
                if (recentArtistCounts[a] ?? 0) > 0 { return true }
            }
            return false
        }

        func styleJaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
            guard !a.isEmpty && !b.isEmpty else { return 0.0 }
            let (small, large) = a.count <= b.count ? (a, b) : (b, a)
            var inter = 0
            for sid in small where large.contains(sid) { inter += 1 }
            guard inter > 0 else { return 0.0 }
            let union = a.count + b.count - inter
            return union > 0 ? Double(inter) / Double(union) : 0.0
        }

        var currentLangStreak = 0
        var currentLangCode = ""

        while !remaining.isEmpty {
            let chosenIdx: Int
            if result.isEmpty {
                // First track: highest-scoring non-probe candidate for strong first impression.
                var bestIdx = 0
                var bestScore = -Double.infinity
                var foundNonProbe = false
                for (i, c) in remaining.enumerated() {
                    let nonProbe = !c.isReducedLanguageProbe
                    if nonProbe && !foundNonProbe {
                        foundNonProbe = true
                        bestIdx = i
                        bestScore = c.score
                    } else if nonProbe == foundNonProbe && c.score > bestScore {
                        bestIdx = i
                        bestScore = c.score
                    }
                }
                chosenIdx = bestIdx
            } else {
                let prev = result[result.count - 1]
                let prev2: ScoredRecommendationCandidate? = result.count >= 2 ? result[result.count - 2] : nil
                let prevCover = prev.song.coverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                let prevAlbum = prev.song.album.trimmingCharacters(in: .whitespacesAndNewlines)
                let prevStyles = prev.meta.styleIds
                let prev2Styles = prev2?.meta.styleIds ?? []
                let prevSource = prev.source
                let prev2Source = prev2?.source

                var bestNoArtistIdx = -1
                var bestNoArtistMmr = -Double.infinity
                var bestFallbackIdx = 0
                var bestFallbackMmr = -Double.infinity

                for (i, cand) in remaining.enumerated() {
                    let normRel = min(max((cand.score - minScore) / scoreSpan, 0.0), 1.0)
                    let artistConflict = hasArtistConflict(cand)

                    var penalty = 0.0
                    // Dimension 1: Cover / Album
                    if !prevCover.isEmpty && cand.song.coverUrl == prevCover {
                        penalty += 0.85
                    } else if !prevAlbum.isEmpty && cand.song.album == prevAlbum {
                        penalty += 0.35
                    }
                    // Dimension 2: Genre Jaccard distance
                    let sim1 = styleJaccard(cand.meta.styleIds, prevStyles)
                    if sim1 > 0.0 {
                        penalty += 0.82 * sim1
                    } else if !prev2Styles.isEmpty {
                        let sim2 = styleJaccard(cand.meta.styleIds, prev2Styles)
                        if sim2 > 0.0 { penalty += 0.14 * sim2 }
                    }
                    // Dimension 3: Language streak prevention (blocks >=3 consecutive same-language tracks)
                    let candLang = cand.meta.languageCode
                    if !candLang.isEmpty && candLang == currentLangCode {
                        if currentLangStreak >= 2 {
                            penalty += 1.10
                        } else if mode == .discovery {
                            penalty += 0.56
                        } else {
                            penalty += 0.36
                        }
                    }
                    // Dimension 4: Recall channel source diversity
                    if cand.source == prevSource {
                        penalty += (prev2Source == cand.source) ? 0.36 : 0.22
                    }
                    // Avoid reduced-language probes in top-2 positions
                    if cand.isReducedLanguageProbe && result.count < 2 {
                        penalty += 0.65
                    }

                    let mmr = lambda * normRel - penalty
                    if !artistConflict {
                        if mmr > bestNoArtistMmr {
                            bestNoArtistMmr = mmr
                            bestNoArtistIdx = i
                        }
                    } else if mmr > bestFallbackMmr {
                        bestFallbackMmr = mmr
                        bestFallbackIdx = i
                    }
                }
                chosenIdx = bestNoArtistIdx >= 0 ? bestNoArtistIdx : bestFallbackIdx
            }

            let picked = remaining.remove(at: chosenIdx)
            result.append(picked)

            let pickedLang = picked.meta.languageCode
            if !pickedLang.isEmpty && pickedLang == currentLangCode {
                currentLangStreak += 1
            } else {
                currentLangCode = pickedLang
                currentLangStreak = pickedLang.isEmpty ? 0 : 1
            }

            for a in picked.artistsLower {
                recentArtistCounts[a, default: 0] += 1
            }
            if minGap > 0 && result.count > minGap {
                let expired = result[result.count - 1 - minGap]
                for a in expired.artistsLower {
                    let nextCnt = (recentArtistCounts[a] ?? 0) - 1
                    if nextCnt <= 0 {
                        recentArtistCounts.removeValue(forKey: a)
                    } else {
                        recentArtistCounts[a] = nextCnt
                    }
                }
            }
        }
        return result
    }

    // MARK: - Daily Recommend Hard-Block Filter Utility

    /// Offline/compatibility hard-block filter for Daily Recommend tracks.
    /// Strictly drops weight=0 languages/content forms, blacklisted tracks/artists, and unplayable tracks.
    public func filterDailyRecommendHardBlocked(
        songs: [Song],
        userId: String?,
        cloudDataSource: (any RecommendationCloudDataSource)? = nil,
        preferenceRepo: RecommendationPreferenceRepository,
        tagCache: SongTagMetadataCache
    ) async -> [Song] {
        guard !songs.isEmpty else { return songs }
        let playable = songs.filter { !Self.isUnplayableCandidate($0) }
        guard !playable.isEmpty else { return [] }

        let pref = await preferenceRepo.currentPreference(userId: userId)
        let matcher = await preferenceRepo.blacklistMatcher(userId: userId)
        let hasAnyHardBlock = !pref.blockedCodes().isEmpty
            || !pref.inactiveSingers.isEmpty
            || !matcher.isEmpty
        guard hasAnyHardBlock else { return playable }

        let metaMap = await tagCache.enrichAndResolveBatch(
            songs: playable,
            remoteFetcher: cloudDataSource?.songTagFetcher()
        )
        let inactiveLower = Set(pref.inactiveSingers.map { $0.lowercased() })
        return playable.filter { song in
            let meta = metaMap[SongTagMetadataCache.songPrimaryKey(song)] ?? SongTagMetadataCache.resolveStatelessFast(song)
            return !RecommendationPreferenceRepository.evaluateHardBlock(
                song: song,
                meta: meta,
                preference: pref,
                blacklistMatcher: matcher,
                inactiveSingersLower: inactiveLower
            )
        }
    }

    // MARK: - Mode Quotas & Interleaving

    private static func assembleByModeQuotas<R: RandomNumberGenerator>(
        pool: [ScoredRecommendationCandidate],
        mode: RecommendationMode,
        targetSize: Int,
        preference: RecommendationPreference,
        snapshot: TasteScoringSnapshot,
        sampledLangBandit: [String: Double],
        using rng: inout R
    ) -> [ScoredRecommendationCandidate] {
        guard !pool.isEmpty else { return [] }

        let sortedPool = pool.sorted { $0.score > $1.score }
        let boostedLangCodes = preference.boostedLanguageCodes()
        let hasBoostedLangs = !boostedLangCodes.isEmpty

        var familiarBucket: [ScoredRecommendationCandidate] = []
        var familiarBoostedBucket: [ScoredRecommendationCandidate] = []
        var precisionBucket: [ScoredRecommendationCandidate] = []
        var freshBucket: [ScoredRecommendationCandidate] = []
        var discoveryStrictFreshBucket: [ScoredRecommendationCandidate] = []
        var probeBucket: [ScoredRecommendationCandidate] = []
        var boostedFreshByLang: [String: [ScoredRecommendationCandidate]] = [:]
        var boostedStrictByLang: [String: [ScoredRecommendationCandidate]] = [:]
        var boostedPrecisionByLang: [String: [ScoredRecommendationCandidate]] = [:]

        for c in sortedPool {
            if c.isReducedLanguageProbe {
                if !c.isCollected && !c.isFamiliarRediscovery && !c.isHabitualArtist {
                    probeBucket.append(c)
                }
            } else if c.isCollected || c.isFamiliarRediscovery {
                familiarBucket.append(c)
                if c.isBoostedLanguage { familiarBoostedBucket.append(c) }
            } else {
                freshBucket.append(c)
                if c.isBoostedLanguage {
                    boostedFreshByLang[c.meta.languageCode, default: []].append(c)
                }
                if !c.isHabitualArtist {
                    discoveryStrictFreshBucket.append(c)
                    if c.isBoostedLanguage {
                        boostedStrictByLang[c.meta.languageCode, default: []].append(c)
                    }
                }
                if c.source.isPrecisionSource || c.isHabitualArtist {
                    precisionBucket.append(c)
                    if c.isBoostedLanguage {
                        boostedPrecisionByLang[c.meta.languageCode, default: []].append(c)
                    }
                }
            }
        }

        var chosenKeys = Set<String>()
        var chosenTrackKeys = Set<String>()
        var artistCount: [String: Int] = [:]
        let maxPerArtist = (mode == .discovery) ? 1 : 2

        func canTakeArtist(_ cand: ScoredRecommendationCandidate, relaxArtistCap: Bool) -> Bool {
            guard !cand.artistsLower.isEmpty else { return true }
            let limit = relaxArtistCap ? (maxPerArtist + 1) : maxPerArtist
            for a in cand.artistsLower {
                if (artistCount[a] ?? 0) >= limit { return false }
            }
            return true
        }

        func markTaken(_ cand: ScoredRecommendationCandidate) {
            chosenKeys.insert(cand.songKey)
            if !cand.trackDedupeKey.isEmpty { chosenTrackKeys.insert(cand.trackDedupeKey) }
            for a in cand.artistsLower { artistCount[a, default: 0] += 1 }
        }

        func pickFrom(
            _ candidates: [ScoredRecommendationCandidate],
            quota: Int,
            relaxArtistCap: Bool = false
        ) -> [ScoredRecommendationCandidate] {
            guard quota > 0, !candidates.isEmpty else { return [] }
            var picked: [ScoredRecommendationCandidate] = []
            picked.reserveCapacity(quota)
            for c in candidates {
                if picked.count >= quota { break }
                if chosenKeys.contains(c.songKey) { continue }
                if !c.trackDedupeKey.isEmpty && chosenTrackKeys.contains(c.trackDedupeKey) { continue }
                if !canTakeArtist(c, relaxArtistCap: relaxArtistCap) { continue }
                markTaken(c)
                picked.append(c)
            }
            return picked
        }

        func pickBoostedAcrossLanguages(
            primaryByLang: [String: [ScoredRecommendationCandidate]]?,
            fallbackByLang: [String: [ScoredRecommendationCandidate]]?,
            totalBoostedQuota: Int,
            alreadyPickedByLang: [String: Int] = [:]
        ) -> [ScoredRecommendationCandidate] {
            guard hasBoostedLangs, totalBoostedQuota > 0, (primaryByLang != nil || fallbackByLang != nil) else {
                return []
            }
            var available: [String: Int] = [:]
            for code in boostedLangCodes {
                let pSize = primaryByLang?[code]?.count ?? 0
                let fSize = fallbackByLang?[code]?.count ?? 0
                let already = alreadyPickedByLang[code] ?? 0
                available[code] = max(0, max(pSize, fSize) - already)
            }
            let quotas = allocateBoostedLanguageQuotas(
                boostedLangCodes: boostedLangCodes,
                availableByLang: available,
                totalQuota: totalBoostedQuota,
                mode: mode,
                preference: preference,
                snapshot: snapshot,
                sampledLangBandit: sampledLangBandit
            )
            guard !quotas.isEmpty else { return [] }
            var collected: [ScoredRecommendationCandidate] = []
            var shortfall = 0
            for (code, q) in quotas {
                let primaryPicked = pickFrom(primaryByLang?[code] ?? [], quota: q, relaxArtistCap: false)
                collected.append(contentsOf: primaryPicked)
                var rem = q - primaryPicked.count
                if rem > 0, let fallback = fallbackByLang {
                    let secondaryPicked = pickFrom(fallback[code] ?? [], quota: rem, relaxArtistCap: false)
                    collected.append(contentsOf: secondaryPicked)
                    rem -= secondaryPicked.count
                }
                if rem > 0 { shortfall += rem }
            }
            if shortfall > 0 {
                for code in quotas.keys {
                    if shortfall <= 0 { break }
                    let extra = pickFrom(primaryByLang?[code] ?? [], quota: shortfall, relaxArtistCap: false)
                    collected.append(contentsOf: extra)
                    shortfall -= extra.count
                    if shortfall > 0, let fallback = fallbackByLang {
                        let extra2 = pickFrom(fallback[code] ?? [], quota: shortfall, relaxArtistCap: false)
                        collected.append(contentsOf: extra2)
                        shortfall -= extra2.count
                    }
                }
            }
            return collected
        }

        switch mode {
        case .familiar:
            let qFamCap = max(1, Int((Double(targetSize) * familiarCollectedQuotaRatio).rounded()))
            let qFamFloor = targetSize >= 5 ? 1 : 0
            let qFam = min(max(Int((Double(targetSize) * familiarCollectedQuotaRatio).rounded()), qFamFloor), qFamCap)
            let qExp = min(max(Int((Double(targetSize) * 0.10).rounded()), 0), 2)
            let qBoostTarget = hasBoostedLangs
                ? min(max(Int((Double(targetSize) * familiarBoostedQuotaRatio).rounded()), 0), targetSize)
                : 0

            let famBoosted = qBoostTarget > 0 ? pickFrom(familiarBoostedBucket, quota: min(qFam, qBoostTarget)) : []
            let famRegular = pickFrom(familiarBucket, quota: max(0, qFam - famBoosted.count))
            let famList = famBoosted + famRegular

            var alreadyBoostedByLang: [String: Int] = [:]
            for c in famBoosted { alreadyBoostedByLang[c.meta.languageCode, default: 0] += 1 }
            let remBoostQuota = min(max(0, qBoostTarget - famBoosted.count), max(0, targetSize - famList.count))
            let boostedExtra = pickBoostedAcrossLanguages(
                primaryByLang: boostedPrecisionByLang,
                fallbackByLang: boostedFreshByLang,
                totalBoostedQuota: remBoostQuota,
                alreadyPickedByLang: alreadyBoostedByLang
            )

            let remForPrecAndExp = max(0, targetSize - famList.count - boostedExtra.count)
            let effExp = min(qExp, remForPrecAndExp)
            let effPrec = max(0, remForPrecAndExp - effExp)
            let precList = boostedExtra + pickFrom(precisionBucket, quota: effPrec)
            let expList = pickFrom(discoveryStrictFreshBucket.isEmpty ? freshBucket : discoveryStrictFreshBucket, quota: effExp)

            var combined = interleaveWithSpacing(
                primary: precList,
                secondary: famList,
                tertiary: expList,
                minArtistGap: 3,
                mode: mode
            )
            if combined.count < targetSize {
                combined.append(contentsOf: pickFrom(precisionBucket + freshBucket, quota: targetSize - combined.count, relaxArtistCap: true))
            }
            if combined.count < targetSize {
                combined.append(contentsOf: pickFrom(familiarBucket, quota: targetSize - combined.count, relaxArtistCap: true))
            }
            return Array(combined.prefix(targetSize))

        case .balanced:
            let qFam = min(max(Int((Double(targetSize) * balancedCollectedQuotaRatio).rounded()), 0), 2)
            let qExp = min(max(Int((Double(targetSize) * 0.25).rounded()), 1), 5)
            let qBoostTarget = hasBoostedLangs
                ? min(max(Int((Double(targetSize) * balancedBoostedQuotaRatio).rounded()), 0), targetSize)
                : 0

            let famBoosted = qBoostTarget > 0 ? pickFrom(familiarBoostedBucket, quota: min(qFam, qBoostTarget)) : []
            let famRegular = pickFrom(familiarBucket, quota: max(0, qFam - famBoosted.count))
            let famList = famBoosted + famRegular

            var alreadyBoostedByLang: [String: Int] = [:]
            for c in famBoosted { alreadyBoostedByLang[c.meta.languageCode, default: 0] += 1 }
            let remBoostQuota = min(max(0, qBoostTarget - famBoosted.count), max(0, targetSize - famList.count))
            let boostedExtra = pickBoostedAcrossLanguages(
                primaryByLang: boostedFreshByLang,
                fallbackByLang: nil,
                totalBoostedQuota: remBoostQuota,
                alreadyPickedByLang: alreadyBoostedByLang
            )

            let remSlots = max(0, targetSize - famList.count - boostedExtra.count)
            let effExp = min(qExp, remSlots)
            let effPrec = max(0, remSlots - effExp)
            let precList = pickFrom(precisionBucket, quota: effPrec) + boostedExtra
            let expList = pickFrom(discoveryStrictFreshBucket.isEmpty ? freshBucket : discoveryStrictFreshBucket, quota: effExp)

            var combined = interleaveWithSpacing(
                primary: precList,
                secondary: famList,
                tertiary: expList,
                minArtistGap: 4,
                mode: mode
            )
            if combined.count < targetSize {
                combined.append(contentsOf: pickFrom(freshBucket, quota: targetSize - combined.count, relaxArtistCap: true))
            }
            if combined.count < targetSize {
                combined.append(contentsOf: pickFrom(familiarBucket, quota: targetSize - combined.count, relaxArtistCap: true))
            }
            return Array(combined.prefix(targetSize))

        case .discovery:
            let maxProbeSlots = targetSize >= 4 ? min(max(Int(ceil(Double(targetSize) * 0.10)), 0), 2) : 0
            var eligibleProbes: [ScoredRecommendationCandidate] = []
            eligibleProbes.reserveCapacity(probeBucket.count)
            for cand in probeBucket {
                let streak = snapshot.probeRejectStreaks[cand.meta.languageCode] ?? 0
                guard streak < 3 else { continue }
                let mult = PersonalTasteProfileRepository.computeProbeMultiplier(rejectStreak: streak)
                if BanditDistributionSampler.nextUnitDouble(using: &rng) <= mult {
                    eligibleProbes.append(cand)
                }
            }
            let probeList = pickFrom(eligibleProbes, quota: maxProbeSlots)
            let nonProbeBudget = max(1, targetSize - probeList.count)

            let boostedTarget = hasBoostedLangs
                ? min(max(Int((Double(targetSize) * discoveryBoostedQuotaRatio).rounded()), 1), nonProbeBudget)
                : 0
            let boostedPicked = pickBoostedAcrossLanguages(
                primaryByLang: boostedStrictByLang,
                fallbackByLang: boostedFreshByLang,
                totalBoostedQuota: boostedTarget
            )

            let otherFreshQuota = max(0, nonProbeBudget - boostedPicked.count)
            let otherFresh: [ScoredRecommendationCandidate]
            if hasBoostedLangs && otherFreshQuota > 0 {
                let defaultVocalLangCount = SongLangTag.languageTags.filter {
                    $0 != .instrumental && preference.weightFor($0) == PreferenceIntensity.default.weight
                }.count
                let targetDefaultFloor: Int
                switch defaultVocalLangCount {
                case 0: targetDefaultFloor = min(2, otherFreshQuota)
                case 1: targetDefaultFloor = min(Int((Double(targetSize) * 0.20).rounded()), otherFreshQuota)
                default: targetDefaultFloor = min(Int((Double(targetSize) * 0.30).rounded()), otherFreshQuota)
                }
                let nonBoostedVocal = discoveryStrictFreshBucket.filter {
                    !$0.isBoostedLanguage && $0.meta.languageCode != SongLangTag.instrumental.code
                }.sorted { lhs, rhs in
                    if lhs.isUnfamiliarLanguage != rhs.isUnfamiliarLanguage { return lhs.isUnfamiliarLanguage }
                    if lhs.isUnfamiliarStyle != rhs.isUnfamiliarStyle { return lhs.isUnfamiliarStyle }
                    return lhs.score > rhs.score
                }
                let nonBoostedInst = discoveryStrictFreshBucket.filter {
                    !$0.isBoostedLanguage && $0.meta.languageCode == SongLangTag.instrumental.code
                }
                let vocalDefaultPicked = pickFrom(nonBoostedVocal, quota: targetDefaultFloor)
                let instCap = min(2, max(0, targetDefaultFloor - vocalDefaultPicked.count))
                let instDefaultPicked = pickFrom(nonBoostedInst, quota: instCap)
                let defaultPicked = vocalDefaultPicked + instDefaultPicked
                let openPicked = pickFrom(discoveryStrictFreshBucket, quota: max(0, otherFreshQuota - defaultPicked.count))
                otherFresh = defaultPicked + openPicked
            } else if otherFreshQuota > 0 {
                var selectedExplore: [ScoredRecommendationCandidate] = []
                selectedExplore.reserveCapacity(otherFreshQuota)

                // 1) Balanced unfamiliar vocal languages round-robin
                var unfamiliarByLang: [String: [ScoredRecommendationCandidate]] = [:]
                for c in discoveryStrictFreshBucket where c.isUnfamiliarLanguage && !c.meta.languageCode.isEmpty {
                    unfamiliarByLang[c.meta.languageCode, default: []].append(c)
                }
                if !unfamiliarByLang.isEmpty && !snapshot.languageAffinity.isEmpty {
                    let langQuota = min(max(Int((Double(otherFreshQuota) * discoveryUnfamiliarLangQuotaRatio).rounded()), 1), otherFreshQuota)
                    let langOrder = unfamiliarByLang.keys.sorted { (snapshot.languageAffinity[$0] ?? 0.0) < (snapshot.languageAffinity[$1] ?? 0.0) }
                    var progressed = true
                    while selectedExplore.count < langQuota && progressed {
                        progressed = false
                        for lc in langOrder {
                            if selectedExplore.count >= langQuota { break }
                            let one = pickFrom(unfamiliarByLang[lc] ?? [], quota: 1)
                            if !one.isEmpty {
                                selectedExplore.append(contentsOf: one)
                                progressed = true
                            }
                        }
                    }
                }

                // 2) Unfamiliar genres round-robin
                let styleRemBudget = max(0, otherFreshQuota - selectedExplore.count)
                if styleRemBudget > 0 {
                    let styleQuota = min(Int((Double(otherFreshQuota) * discoveryUnfamiliarStyleFloorRatio).rounded()), styleRemBudget)
                    var unfamiliarByStyle: [String: [ScoredRecommendationCandidate]] = [:]
                    for c in discoveryStrictFreshBucket where c.isUnfamiliarStyle && c.meta.languageCode != SongLangTag.instrumental.code {
                        if let primarySid = c.meta.styleIds.min(by: { (snapshot.styleAffinity[$0] ?? 0.0) < (snapshot.styleAffinity[$1] ?? 0.0) }) {
                            unfamiliarByStyle[primarySid, default: []].append(c)
                        }
                    }
                    if !unfamiliarByStyle.isEmpty && styleQuota > 0 {
                        let styleOrder = unfamiliarByStyle.keys.sorted { (snapshot.styleAffinity[$0] ?? 0.0) < (snapshot.styleAffinity[$1] ?? 0.0) }
                        var styleAdded = 0
                        var progressed = true
                        while styleAdded < styleQuota && progressed {
                            progressed = false
                            for sid in styleOrder {
                                if styleAdded >= styleQuota { break }
                                let one = pickFrom(unfamiliarByStyle[sid] ?? [], quota: 1)
                                if !one.isEmpty {
                                    selectedExplore.append(contentsOf: one)
                                    styleAdded += one.count
                                    progressed = true
                                }
                            }
                        }
                    }
                }

                // 3) Remaining vocal & capped instrumental slots (<=2 instrumentals)
                let vocalRest = max(0, otherFreshQuota - selectedExplore.count)
                if vocalRest > 0 {
                    let vocalPool = discoveryStrictFreshBucket.filter { $0.meta.languageCode != SongLangTag.instrumental.code }
                    selectedExplore.append(contentsOf: pickFrom(vocalPool, quota: vocalRest))
                }
                let tailRest = max(0, otherFreshQuota - selectedExplore.count)
                if tailRest > 0 {
                    let alreadyInst = selectedExplore.filter { $0.meta.languageCode == SongLangTag.instrumental.code }.count
                    let instCap = min(max(0, 2 - alreadyInst), tailRest)
                    if instCap > 0 {
                        let instPool = discoveryStrictFreshBucket.filter { $0.meta.languageCode == SongLangTag.instrumental.code }
                        selectedExplore.append(contentsOf: pickFrom(instPool, quota: instCap))
                    }
                }
                otherFresh = selectedExplore
            } else {
                otherFresh = []
            }

            var ordered = (boostedPicked + otherFresh).sorted { $0.score > $1.score }
            for (idx, probe) in probeList.enumerated() {
                let insertPos = min(max((ordered.count / (probeList.count + 1)) * (idx + 1) + 2, 0), ordered.count)
                ordered.insert(probe, at: insertPos)
            }
            var diversified = enforceMmrDiversitySpacing(candidates: ordered, minGap: 5, mode: mode)
            if diversified.count < targetSize {
                diversified.append(contentsOf: pickFrom(discoveryStrictFreshBucket, quota: targetSize - diversified.count, relaxArtistCap: false))
            }
            if diversified.count < targetSize {
                diversified.append(contentsOf: pickFrom(freshBucket, quota: targetSize - diversified.count, relaxArtistCap: true))
            }
            return Array(diversified.prefix(targetSize))
        }
    }

    private static func interleaveWithSpacing(
        primary: [ScoredRecommendationCandidate],
        secondary: [ScoredRecommendationCandidate],
        tertiary: [ScoredRecommendationCandidate],
        minArtistGap: Int,
        mode: RecommendationMode
    ) -> [ScoredRecommendationCandidate] {
        var mixed: [ScoredRecommendationCandidate] = []
        mixed.reserveCapacity(primary.count + secondary.count + tertiary.count)
        var pIdx = 0, sIdx = 0, tIdx = 0
        var step = 0

        func popP() -> ScoredRecommendationCandidate? {
            guard pIdx < primary.count else { return nil }
            defer { pIdx += 1 }
            return primary[pIdx]
        }
        func popS() -> ScoredRecommendationCandidate? {
            guard sIdx < secondary.count else { return nil }
            defer { sIdx += 1 }
            return secondary[sIdx]
        }
        func popT() -> ScoredRecommendationCandidate? {
            guard tIdx < tertiary.count else { return nil }
            defer { tIdx += 1 }
            return tertiary[tIdx]
        }

        while pIdx < primary.count || sIdx < secondary.count || tIdx < tertiary.count {
            let next: ScoredRecommendationCandidate?
            switch step % 4 {
            case 0, 2: next = popP() ?? popS() ?? popT()
            case 1: next = popS() ?? popP() ?? popT()
            default: next = popT() ?? popP() ?? popS()
            }
            if let next { mixed.append(next) }
            step += 1
        }
        return enforceMmrDiversitySpacing(candidates: mixed, minGap: minArtistGap, mode: mode)
    }

    // MARK: - Explainable Borderless Reason Capsule Builder

    public static func buildReason(
        mode: RecommendationMode,
        song: Song,
        meta: SongTagMetadata,
        source: RecommendationCandidateSource,
        isFamiliarRediscovery: Bool,
        isReducedLanguageProbe: Bool,
        isBoostedLanguage: Bool,
        isHabitualArtist: Bool,
        matchedExplicitStyleIds: Set<String>,
        langAff: Double,
        banditBonus: Double,
        channelHitCount: Int
    ) -> RecommendationReason {
        let langLabel = SongLangTag.fromCode(meta.languageCode)?.label ?? ""
        let primaryStyleLabel = matchedExplicitStyleIds.sorted().first.flatMap { StylePrefTag.fromId($0)?.label }
            ?? meta.styleIds.sorted().first.flatMap { StylePrefTag.fromId($0)?.label }
            ?? ""
        let primaryArtist = PersonalTasteProfileRepository.splitNormalizedArtists(song.artist).first ?? ""

        if isFamiliarRediscovery {
            let label = (isBoostedLanguage && !langLabel.isEmpty) ? "\(langLabel) · 回味" : "久违回味"
            return RecommendationReason(label: label, category: .familiarRediscovery, detail: "重温你收藏或高完播的珍藏旋律", highlightToken: langLabel)
        }
        if isReducedLanguageProbe {
            let label = !langLabel.isEmpty ? "\(langLabel)破圈" : "跨界尝鲜"
            return RecommendationReason(label: label, category: .crossLanguageProbe, detail: "受控跨语种破圈试听", highlightToken: langLabel)
        }
        if isBoostedLanguage && !langLabel.isEmpty {
            if !matchedExplicitStyleIds.isEmpty, let st = matchedExplicitStyleIds.sorted().first.flatMap({ StylePrefTag.fromId($0)?.label }) {
                return RecommendationReason(label: "\(langLabel) · \(st)", category: .boostedLanguage, detail: "符合你偏爱的语种与曲风", highlightToken: langLabel)
            }
            if source == .relatedSeedDiffusion {
                return RecommendationReason(label: "\(langLabel) · 相似旋律", category: .similarMelody, detail: "由你的口味种子跨语种单跳扩散", highlightToken: langLabel)
            }
            let label = (mode == .discovery) ? "\(langLabel)探索" : "偏爱\(langLabel)"
            return RecommendationReason(label: label, category: .boostedLanguage, detail: "根据你的\(langLabel)偏好加权推荐", highlightToken: langLabel)
        }
        if !matchedExplicitStyleIds.isEmpty, let st = matchedExplicitStyleIds.sorted().first.flatMap({ StylePrefTag.fromId($0)?.label }) {
            return RecommendationReason(label: "偏好 \(st)", category: .preferredGenre, detail: "命中你勾选的\(st)曲风偏好", highlightToken: st)
        }
        if source == .relatedSeedDiffusion || source == .aiCfSeed {
            return RecommendationReason(label: "相似旋律扩散", category: .similarMelody, detail: "与你常听曲目的旋律和气质相近")
        }
        if source == .artistDeepCut {
            let label = primaryArtist.isEmpty ? "歌手遗珠" : "常听歌手 · \(primaryArtist)"
            return RecommendationReason(label: label, category: .artistDeepCut, detail: "深挖常听歌手的非热门佳作", highlightToken: primaryArtist)
        }
        if banditBonus >= 0.06 {
            let label = !langLabel.isEmpty ? "\(langLabel)升温" : "探索升温"
            return RecommendationReason(label: label, category: .banditWarmup, detail: "近期正向收听反馈持续走高", highlightToken: langLabel)
        }
        if channelHitCount >= 3 {
            return RecommendationReason(label: "多路精选", category: .multiChannelConsensus, detail: "多通道算法高共识命中")
        }
        if isHabitualArtist {
            let label = primaryArtist.isEmpty ? "常听偏爱" : "常听歌手 · \(primaryArtist)"
            return RecommendationReason(label: label, category: .habitualArtist, detail: "贴合你近期高频收听的歌手", highlightToken: primaryArtist)
        }
        if mode == .discovery {
            if !langLabel.isEmpty && langAff < 0.25 {
                return RecommendationReason(label: "\(langLabel)新发现", category: .discoveryNovelty, detail: "为你拓宽不常听的\(langLabel)视野", highlightToken: langLabel)
            }
            if !primaryStyleLabel.isEmpty {
                return RecommendationReason(label: "新发现 · \(primaryStyleLabel)", category: .discoveryNovelty, detail: "跨流派惊喜曲风推荐", highlightToken: primaryStyleLabel)
            }
            return RecommendationReason(label: "跨流派惊喜", category: .discoveryNovelty, detail: "跳出日常循环的新鲜好歌")
        }
        if !langLabel.isEmpty {
            return RecommendationReason(label: "\(langLabel)精选", category: .languagePick, detail: "契合你口味的\(langLabel)推荐", highlightToken: langLabel)
        }
        return RecommendationReason(label: "微风精选", category: .curated, detail: "端云混合算法精选推荐")
    }

    // MARK: - Quota Allocation, Language/Style Exploration & Normalization Utilities

    public static func allocateBoostedLanguageQuotas(
        boostedLangCodes: [String],
        availableByLang: [String: Int],
        totalQuota: Int,
        mode: RecommendationMode,
        preference: RecommendationPreference,
        snapshot: TasteScoringSnapshot,
        sampledLangBandit: [String: Double] = [:]
    ) -> [String: Int] {
        guard totalQuota > 0, !boostedLangCodes.isEmpty else { return [:] }
        let active = boostedLangCodes.filter { (availableByLang[$0] ?? 0) > 0 }
        guard !active.isEmpty else { return [:] }

        var weights: [String: Double] = [:]
        for code in active {
            let baseBoost = min(max((Double(preference.weightForCode(code)) - 50.0) / 50.0, 0.2), 1.0)
            let histAff = min(max(snapshot.languageAffinity[code] ?? 0.0, 0.0), 1.0)
            let rarityFactor: Double
            switch mode {
            case .discovery: rarityFactor = 1.70 - 1.15 * histAff
            case .balanced: rarityFactor = 1.38 - 0.72 * histAff
            case .familiar: rarityFactor = 1.12 - 0.30 * histAff
            }
            let banditDraw = min(max(sampledLangBandit[code] ?? 0.5, 0.05), 0.95)
            let banditFactor = 0.78 + 0.44 * banditDraw
            weights[code] = max(baseBoost * rarityFactor * banditFactor, 0.05)
        }

        let totalAvailable = active.reduce(0) { $0 + (availableByLang[$1] ?? 0) }
        let effectiveTotal = min(totalQuota, totalAvailable)
        guard effectiveTotal > 0 else { return [:] }

        var quotas: [String: Int] = [:]
        let sortedByWeight = active.sorted { (weights[$0] ?? 0.0) > (weights[$1] ?? 0.0) }
        var remaining = effectiveTotal

        for code in sortedByWeight {
            if remaining <= 0 { break }
            quotas[code] = 1
            remaining -= 1
        }

        if remaining > 0 {
            let weightSum = max(active.reduce(0.0) { $0 + (weights[$1] ?? 0.0) }, 1e-9)
            var remainders: [(String, Double)] = []
            var distributed = 0
            for code in active {
                let cap = availableByLang[code] ?? 0
                let cur = quotas[code] ?? 0
                let headroom = max(0, cap - cur)
                let exact = Double(remaining) * ((weights[code] ?? 0.0) / weightSum)
                let add = min(Int(exact), headroom)
                quotas[code] = cur + add
                distributed += add
                remainders.append((code, exact - Double(add)))
            }
            var leftover = max(0, remaining - distributed)
            if leftover > 0 {
                let orderedRem = remainders.sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    return (weights[lhs.0] ?? 0.0) > (weights[rhs.0] ?? 0.0)
                }
                var progressed = true
                while leftover > 0 && progressed {
                    progressed = false
                    for (code, _) in orderedRem {
                        if leftover <= 0 { break }
                        let cap = availableByLang[code] ?? 0
                        let cur = quotas[code] ?? 0
                        if cur < cap {
                            quotas[code] = cur + 1
                            leftover -= 1
                            progressed = true
                        }
                    }
                }
            }
        }
        return quotas.filter { $0.value > 0 }
    }

    public static func resolveDiscoveryExploreLanguageCodes(
        preference: RecommendationPreference,
        snapshot: TasteScoringSnapshot,
        batchIdx: Int,
        maxCount: Int = 2,
        excludeCodes: Set<String> = []
    ) -> [String] {
        guard maxCount > 0 else { return [] }
        let eligible = SongLangTag.languageTags
            .filter { $0 != .instrumental && preference.weightFor($0) >= PreferenceIntensity.default.weight }
            .map(\.code)
            .filter { !excludeCodes.contains($0) }
        guard !eligible.isEmpty else { return [] }

        let safeBatch = max(0, batchIdx)
        if snapshot.languageAffinity.isEmpty {
            return (0 ..< min(maxCount, eligible.count)).map { eligible[(safeBatch + $0) % eligible.count] }
        }
        let maxAff = snapshot.languageAffinity.values.max() ?? 0.0
        let threshold = max(0.35, maxAff * 0.45)
        let lowAff = eligible.filter { (snapshot.languageAffinity[$0] ?? 0.0) < threshold }
        let pool: [String]
        if !lowAff.isEmpty {
            pool = lowAff
        } else if eligible.count > 1 {
            let dominant = eligible.max { (snapshot.languageAffinity[$0] ?? 0.0) < (snapshot.languageAffinity[$1] ?? 0.0) }
            pool = eligible.filter { $0 != dominant }
        } else {
            pool = eligible
        }
        if pool.count <= maxCount {
            return pool.sorted { (snapshot.languageAffinity[$0] ?? 0.0) < (snapshot.languageAffinity[$1] ?? 0.0) }
        }
        let ordered = pool.sorted { lhs, rhs in
            let b1 = Int((snapshot.languageAffinity[lhs] ?? 0.0) * 10.0)
            let b2 = Int((snapshot.languageAffinity[rhs] ?? 0.0) * 10.0)
            if b1 != b2 { return b1 < b2 }
            return (eligible.firstIndex(of: lhs) ?? 0) < (eligible.firstIndex(of: rhs) ?? 0)
        }
        let offset = safeBatch % ordered.count
        return (0 ..< maxCount).map { ordered[(offset + $0) % ordered.count] }
    }

    public static func collectUnfamiliarLanguageSet(
        preference: RecommendationPreference,
        snapshot: TasteScoringSnapshot
    ) -> Set<String> {
        let eligible = SongLangTag.languageTags
            .filter { $0 != .instrumental && preference.weightFor($0) == PreferenceIntensity.default.weight }
            .map(\.code)
        guard !eligible.isEmpty else { return [] }
        if snapshot.languageAffinity.isEmpty { return Set(eligible) }
        let maxAff = snapshot.languageAffinity.values.max() ?? 0.0
        if maxAff <= 0.05 { return Set(eligible) }
        let threshold = max(0.35, maxAff * 0.45)
        let lowAff = eligible.filter { (snapshot.languageAffinity[$0] ?? 0.0) < threshold }
        if !lowAff.isEmpty { return Set(lowAff) }
        if eligible.count > 1 {
            let dominant = eligible.max { (snapshot.languageAffinity[$0] ?? 0.0) < (snapshot.languageAffinity[$1] ?? 0.0) }
            return Set(eligible.filter { $0 != dominant })
        }
        return []
    }

    public static func computeSourceRankRatio(localIdx: Int, channelSize: Int) -> Double {
        let denom = Double(max(1, channelSize)) * 1.4
        return min(max(1.0 - (Double(localIdx) / denom), 0.30), 1.0)
    }

    public static func isShortSnippetTrack(_ song: Song) -> Bool {
        if song.durationMs >= 1 && song.durationMs <= 44_999 { return true }
        guard song.title.contains("片段") || song.title.contains("铃声") else { return false }
        guard let regex = shortSnippetTitleRegex else { return false }
        let range = NSRange(song.title.startIndex ..< song.title.endIndex, in: song.title)
        return regex.firstMatch(in: song.title, options: [], range: range) != nil
    }

    public static func isUnplayableCandidate(_ song: Song) -> Bool {
        if song.copyrightUnavailable { return true }
        if song.isLocalSong { return false }
        let hasAnyHash = !song.hash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !song.hash128.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !song.mp3Hash128.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !song.hash320.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !song.hashFlac.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !song.hashHiRes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return !hasAnyHash && song.playUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func normalizeTrackTitleForDedupe(_ rawTitle: String) -> String {
        guard !rawTitle.isEmpty else { return "" }
        let baseInput = rawTitle.contains(".") ? stripKnownAudioFileExtension(rawTitle) : rawTitle
        let stripped = stripBracketSegmentsAndCollapse(baseInput, dropBrackets: true)
        let candidate = stripped.isEmpty ? stripBracketSegmentsAndCollapse(baseInput, dropBrackets: false) : stripped
        return trimVersionDashSuffix(candidate)
    }

    public static func normalizeTrackDedupeKey(_ song: Song, artistsLower: [String]? = nil) -> String {
        let normTitle = normalizeTrackTitleForDedupe(song.title)
        guard !normTitle.isEmpty else { return "" }
        let resolvedArtists = artistsLower ?? PersonalTasteProfileRepository.splitNormalizedArtistsLower(song.artist)
        guard let primaryArtist = resolvedArtists.first, !primaryArtist.isEmpty else { return "" }
        return "\(normTitle)\u{0000}\(primaryArtist)"
    }

    fileprivate static func trackVariantBucket(_ song: Song) -> Int {
        var mask = 0
        if KugouSongParser.isLiveVersionSong(song) { mask |= 1 }
        if KugouSongParser.isCoverOrRemixSong(song) { mask |= 2 }
        if KugouSongParser.isAccompanimentSong(song) { mask |= 4 }
        return mask
    }

    public static func filterSafePlayableSongs(
        enriched: [Song],
        backupEnriched: [Song] = [],
        targetSize: Int? = nil,
        isHardBlocked: (Song) -> Bool = { _ in false },
        hardExcludeSongKeys: Set<String> = [],
        hardExcludeTrackKeys: Set<String> = []
    ) -> [Song] {
        guard !enriched.isEmpty || !backupEnriched.isEmpty else { return [] }
        let cap = max(1, targetSize ?? enriched.count)
        var result: [Song] = []
        result.reserveCapacity(min(cap, enriched.count + backupEnriched.count))
        var seenSongKeys = Set<String>()
        var seenTrackKeys = Set<String>()
        var identityIndex = RecommendationSongIdentityIndex()

        func tryAdd(_ song: Song) {
            guard result.count < cap else { return }
            guard !isUnplayableCandidate(song), !isHardBlocked(song) else { return }
            let sk = PersonalTasteProfileRepository.normalizeSongKey(song)
            guard !seenSongKeys.contains(sk), !hardExcludeSongKeys.contains(sk) else { return }
            let tk = normalizeTrackDedupeKey(song)
            if !tk.isEmpty && (seenTrackKeys.contains(tk) || hardExcludeTrackKeys.contains(tk)) { return }
            if identityIndex.contains(song) { return }
            seenSongKeys.insert(sk)
            if !tk.isEmpty { seenTrackKeys.insert(tk) }
            identityIndex.insert(song)
            result.append(song)
        }

        for song in enriched { tryAdd(song) }
        if result.count < cap {
            for song in backupEnriched {
                if result.count >= cap { break }
                tryAdd(song)
            }
        }
        return result
    }

    // MARK: - Private Recall & String Helpers

    private static func runGated<T: Sendable>(
        when condition: Bool,
        default defaultValue: T,
        gate: AsyncConcurrencyGate,
        _ work: @Sendable () async -> T
    ) async -> T {
        guard condition else { return defaultValue }
        return await gate.withPermit(work)
    }

    private static func runIf<T: Sendable>(
        _ condition: Bool,
        default defaultValue: T,
        _ work: @Sendable () async -> T
    ) async -> T {
        guard condition else { return defaultValue }
        return await work()
    }

    private static func recallTargetedLanguagesGated(
        langCodes: [String],
        mode: RecommendationMode,
        batchIdx: Int,
        enabledStyleIds: Set<String>,
        cloudDataSource: any RecommendationCloudDataSource,
        gate: AsyncConcurrencyGate
    ) async -> [TargetedChannelOutput] {
        guard !langCodes.isEmpty else { return [] }
        return await withTaskGroup(of: [TargetedChannelOutput].self) { group in
            for (langIdx, langCode) in langCodes.enumerated() {
                group.addTask {
                    await gate.withPermit {
                        await Self.recallTargetedLanguageBatch(
                            langCode: langCode,
                            mode: mode,
                            batchIdx: batchIdx + langIdx,
                            enabledStyleIds: enabledStyleIds,
                            cloudDataSource: cloudDataSource
                        )
                    }
                }
            }
            var all: [TargetedChannelOutput] = []
            for await batch in group { all.append(contentsOf: batch) }
            return all
        }
    }

    private static func resolvePersonalFmPrimaryAnchor(
        mode: RecommendationMode,
        contextAnchorSong: Song?,
        rotatedSeeds: [Song],
        blacklistMatcher: LocalBlacklistMatcher
    ) -> Song? {
        guard mode != .discovery else { return nil }
        if let anchor = contextAnchorSong, !blacklistMatcher.isBlocked(anchor) {
            return anchor
        }
        return rotatedSeeds.first
    }

    private static func recallTargetedLanguageBatch(
        langCode: String,
        mode: RecommendationMode,
        batchIdx: Int,
        enabledStyleIds: Set<String>,
        cloudDataSource: any RecommendationCloudDataSource
    ) async -> [TargetedChannelOutput] {
        guard let tag = SongLangTag.fromCode(langCode) else { return [] }
        let acgEnabled = enabledStyleIds.contains(StylePrefTag.acg.id)
        var slots: [@Sendable () async -> TargetedChannelOutput] = []

        // Slot A: Official curated FM station
        var fmChannels: [String] = []
        if mode == .familiar {
            let classics = tag.curatedFmChannelIds.filter { $0.hasSuffix("_classic") }
            fmChannels.append(contentsOf: classics)
            fmChannels.append(contentsOf: tag.curatedFmChannelIds.filter { !classics.contains($0) })
        } else {
            fmChannels.append(contentsOf: tag.curatedFmChannelIds)
        }
        if tag == .japanese && acgEnabled && !fmChannels.contains("anime_hot") {
            fmChannels.append("anime_hot")
        }
        if !fmChannels.isEmpty {
            let ch = fmChannels[batchIdx % fmChannels.count]
            let styleHint = (ch == "acg" || ch == "anime_hot") ? StylePrefTag.acg.id : ""
            slots.append {
                let songs = await cloudDataSource.recallFmStationSongs(channelId: ch, size: 26)
                return TargetedChannelOutput(langCode: langCode, styleHint: styleHint, songs: songs)
            }
        }

        // Slot B: Official everyday style recommend
        var styleTags: [String] = []
        if mode == .familiar && tag.everydayTagIds.count > 1 {
            styleTags.append(tag.everydayTagIds[1])
            styleTags.append(tag.everydayTagIds[0])
        } else {
            styleTags.append(contentsOf: tag.everydayTagIds)
        }
        if tag == .japanese && acgEnabled {
            styleTags.append(StylePrefTag.acg.everydayTagId)
        }
        if !styleTags.isEmpty {
            let tagArg = styleTags[batchIdx % styleTags.count]
            let styleHint = (tagArg == StylePrefTag.acg.everydayTagId) ? StylePrefTag.acg.id : ""
            slots.append {
                let songs = await cloudDataSource.recallEverydayStyleSongs(tagIds: tagArg)
                return TargetedChannelOutput(langCode: langCode, styleHint: styleHint, songs: songs)
            }
        }

        // Slot C: Official category playlists
        if tag.playlistCategoryId > 0 {
            let page = (batchIdx % 6) + 1
            let catId = tag.playlistCategoryId
            slots.append {
                let songs = await cloudDataSource.recallOfficialCategoryPlaylistSongs(categoryId: catId, page: page)
                return TargetedChannelOutput(langCode: langCode, styleHint: "", songs: Array(songs.prefix(36)))
            }
        }

        // Slot D: Official language top charts
        if !tag.officialRankIds.isEmpty {
            let rankId = tag.officialRankIds[batchIdx % tag.officialRankIds.count]
            let page = ((batchIdx / max(1, tag.officialRankIds.count)) % 4) + 1
            let styleHint = (rankId == 33162) ? StylePrefTag.acg.id : ""
            slots.append {
                let songs = await cloudDataSource.recallRankSongs(rankId: rankId, page: page, pageSize: 30)
                return TargetedChannelOutput(langCode: langCode, styleHint: styleHint, songs: songs)
            }
        }

        guard !slots.isEmpty else { return [] }
        let chosenIndices: [Int]
        if slots.count <= 2 {
            chosenIndices = Array(slots.indices)
        } else {
            chosenIndices = [batchIdx % slots.count, (batchIdx + 1) % slots.count]
        }
        return await withTaskGroup(of: TargetedChannelOutput.self) { group in
            for idx in chosenIndices {
                let taskFn = slots[idx]
                group.addTask { await taskFn() }
            }
            var out: [TargetedChannelOutput] = []
            for await item in group { out.append(item) }
            return out
        }
    }

    private static func recallArtistDeepCuts(
        seeds: [Song],
        batchIdx: Int,
        cloudDataSource: any RecommendationCloudDataSource
    ) async -> [Song] {
        var artistIdByLower: [String: (name: String, id: String)] = [:]
        var orderedKeys: [String] = []
        for s in seeds {
            let splitNames = PersonalTasteProfileRepository.splitNormalizedArtists(s.artist)
            let trimmedId = s.artistId.trimmingCharacters(in: .whitespacesAndNewlines)
            let primaryArtistId = (!trimmedId.isEmpty && trimmedId != "0" && !trimmedId.contains(",")) ? trimmedId : ""
            for (idx, name) in splitNames.enumerated() {
                let lower = name.lowercased()
                let resolvedId = (idx == 0) ? primaryArtistId : ""
                if let prev = artistIdByLower[lower] {
                    if prev.id.isEmpty && !resolvedId.isEmpty {
                        artistIdByLower[lower] = (name, resolvedId)
                    }
                } else {
                    orderedKeys.append(lower)
                    artistIdByLower[lower] = (name, resolvedId)
                }
            }
        }
        let artists = orderedKeys.compactMap { artistIdByLower[$0] }
        guard !artists.isEmpty else { return [] }

        let safeBatch = batchIdx & Int.max
        let chosen = (0 ..< min(3, artists.count)).map { artists[(safeBatch * 3 + $0) % artists.count] }
        let deepPage = (safeBatch % 5) + 2
        let sort = (safeBatch % 2 == 0) ? "new" : "hot"

        let lists: [[Song]] = await withTaskGroup(of: (Int, [Song]).self) { group in
            for (idx, item) in chosen.enumerated() {
                group.addTask {
                    if !item.id.isEmpty && item.id != "0" {
                        let byId = await cloudDataSource.recallArtistSongs(artistId: item.id, sort: sort, page: deepPage, pageSize: 15)
                        if !byId.isEmpty { return (idx, byId) }
                    }
                    let searched = await cloudDataSource.searchArtistSongs(keyword: item.name, page: deepPage, pageSize: 15)
                    let nameLower = item.name.lowercased()
                    let exact = searched.filter { song in
                        PersonalTasteProfileRepository.splitNormalizedArtistsLower(song.artist).contains(nameLower)
                    }
                    if !exact.isEmpty { return (idx, exact) }
                    let fuzzy = searched.filter { song in
                        PersonalTasteProfileRepository.splitNormalizedArtistsLower(song.artist).contains {
                            $0.contains(nameLower) || nameLower.contains($0)
                        }
                    }
                    return (idx, fuzzy)
                }
            }
            var indexed = Array(repeating: [Song](), count: chosen.count)
            for await (idx, list) in group { indexed[idx] = list }
            return indexed
        }

        var merged: [Song] = []
        let maxLen = lists.map(\.count).max() ?? 0
        for i in 0 ..< maxLen {
            for list in lists where i < list.count {
                merged.append(list[i])
            }
        }
        return merged
    }

    public static func resolveEverydayStyleTagArg(
        mode: RecommendationMode,
        preference: RecommendationPreference,
        snapshot: TasteScoringSnapshot,
        batchIdx: Int
    ) -> String {
        let pureMusicBlocked = preference.weightFor(.instrumental) <= 0
        let djBlocked = preference.weightFor(.dj) <= 0
        func isBlockedGroup(_ tagId: String) -> Bool {
            (tagId == "S20" && pureMusicBlocked) || (tagId == "S9" && djBlocked)
        }

        let safeBatch = max(0, batchIdx)
        var userStyleSeen = Set<String>()
        let userStyleTags = preference.enabledStyleIds.sorted().compactMap { id -> String? in
            guard let tag = StylePrefTag.fromId(id)?.everydayTagId, !tag.isEmpty, !isBlockedGroup(tag) else { return nil }
            return userStyleSeen.insert(tag).inserted ? tag : nil
        }
        var boostedTagSeen = Set<String>()
        let boostedLangTags = preference.boostedLanguageCodes().flatMap { code -> [String] in
            (SongLangTag.fromCode(code)?.everydayTagIds ?? []).filter { !isBlockedGroup($0) && boostedTagSeen.insert($0).inserted }
        }

        if mode == .discovery {
            let allowed = discoveryStyleTagGroups.filter { !isBlockedGroup($0) }
            let allowedGroups = allowed.isEmpty ? ["S11", "S6", "S5", "S7"] : allowed
            let effectiveGroups: [String]
            if !snapshot.styleAffinity.isEmpty && allowedGroups.count > 3 {
                var habitSeen = Set<String>()
                let topHabitual = snapshot.styleAffinity
                    .filter { $0.value > 0.0 }
                    .sorted { $0.value > $1.value }
                    .compactMap { sid, _ -> String? in
                        guard let et = StylePrefTag.fromId(sid)?.everydayTagId, allowedGroups.contains(et) else { return nil }
                        return habitSeen.insert(et).inserted ? et : nil
                    }
                    .prefix(2)
                var filtered = allowedGroups
                for habit in topHabitual {
                    if filtered.count <= 3 { break }
                    filtered.removeAll { $0 == habit }
                }
                effectiveGroups = filtered
            } else {
                effectiveGroups = allowedGroups
            }

            if !userStyleTags.isEmpty {
                let explicitTag = userStyleTags[safeBatch % userStyleTags.count]
                let explorePool = (!boostedLangTags.isEmpty && safeBatch % 2 == 0) ? boostedLangTags : effectiveGroups
                let partner = explorePool.first(where: { $0 != explicitTag }) ?? effectiveGroups[safeBatch % effectiveGroups.count]
                return partner == explicitTag ? explicitTag : "\(explicitTag),\(partner)"
            }
            if !boostedLangTags.isEmpty {
                let langTag = boostedLangTags[safeBatch % boostedLangTags.count]
                let exploreTag = effectiveGroups[safeBatch % effectiveGroups.count]
                return exploreTag == langTag ? langTag : "\(langTag),\(exploreTag)"
            }
            let g1 = effectiveGroups[safeBatch % effectiveGroups.count]
            let g2 = effectiveGroups[(safeBatch + 2) % effectiveGroups.count]
            return g1 == g2 ? g1 : "\(g1),\(g2)"
        }

        if !userStyleTags.isEmpty {
            let first = userStyleTags[safeBatch % userStyleTags.count]
            if userStyleTags.count == 1 { return first }
            let second = userStyleTags[(safeBatch + 1) % userStyleTags.count]
            return first == second ? first : "\(first),\(second)"
        }

        var affSeen = Set<String>()
        let affinityStyleTags = snapshot.styleAffinity
            .filter { $0.value > 0.0 }
            .sorted { $0.value > $1.value }
            .compactMap { sid, _ -> String? in
                guard let et = StylePrefTag.fromId(sid)?.everydayTagId, !et.isEmpty, !isBlockedGroup(et) else { return nil }
                return affSeen.insert(et).inserted ? et : nil
            }
            .prefix(2)
        if !affinityStyleTags.isEmpty {
            return affinityStyleTags.joined(separator: ",")
        }
        return boostedLangTags.prefix(2).joined(separator: ",")
    }

    public static func resolveDiscoveryUnfamiliarStyleArg(
        preference: RecommendationPreference,
        snapshot: TasteScoringSnapshot,
        batchIdx: Int,
        primaryTagArg: String
    ) -> (tagArg: String, styleId: String)? {
        let djBlocked = preference.weightFor(.dj) <= 0
        let usedPrimary = Set(primaryTagArg.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        let allowed = discoveryStyleTagGroups.filter { id in
            !(id == "S20") && !(id == "S9" && djBlocked)
        }
        guard !allowed.isEmpty else { return nil }

        let habitualTop = Set(
            snapshot.styleAffinity
                .filter { $0.value >= 0.45 }
                .compactMap { StylePrefTag.fromId($0.key)?.everydayTagId }
        )
        let tier1 = allowed.filter { !habitualTop.contains($0) && !usedPrimary.contains($0) }
        let tier2 = allowed.filter { !usedPrimary.contains($0) }
        let pool = !tier1.isEmpty ? tier1 : (!tier2.isEmpty ? tier2 : allowed)
        let pickedTag = pool[(max(0, batchIdx) * 3 + 1) % pool.count]
        return (pickedTag, everydayTagToStyleId[pickedTag] ?? "")
    }

    private func recordSessionShown(scopeKey: String, songs: [Song]) {
        let keySet = sessionExposedKeysByScope[scopeKey] ?? {
            let s = BoundedLruSet<String>(maxEntries: 400)
            sessionExposedKeysByScope[scopeKey] = s
            return s
        }()
        let trackSet = sessionExposedTrackKeysByScope[scopeKey] ?? {
            let s = BoundedLruSet<String>(maxEntries: 400)
            sessionExposedTrackKeysByScope[scopeKey] = s
            return s
        }()
        for s in songs {
            keySet.insert(PersonalTasteProfileRepository.normalizeSongKey(s))
            let tk = Self.normalizeTrackDedupeKey(s)
            if !tk.isEmpty { trackSet.insert(tk) }
        }
    }

    private func propagateEnrichedReasons(before: [Song], after: [Song]) {
        guard !before.isEmpty, !after.isEmpty else { return }
        var byId: [String: RecommendationReason] = [:]
        var byAudioId: [Int64: RecommendationReason] = [:]
        var byHash: [String: RecommendationReason] = [:]
        var byTrackKey: [String: RecommendationReason] = [:]

        for s in before {
            guard let reason = reasonBySongKey.value(forKey: PersonalTasteProfileRepository.normalizeSongKey(s)),
                  !reason.isEmpty else { continue }
            if !s.id.isEmpty { byId[s.id] = reason }
            if s.albumAudioId > 0 { byAudioId[s.albumAudioId] = reason }
            if s.audioId > 0 { byAudioId[s.audioId] = reason }
            for h in s.allLowercaseHashes { byHash[h] = reason }
            let tk = Self.normalizeTrackDedupeKey(s)
            if !tk.isEmpty { byTrackKey[tk] = reason }
        }

        for s in after {
            let newKey = PersonalTasteProfileRepository.normalizeSongKey(s)
            if let existing = reasonBySongKey.value(forKey: newKey), !existing.isEmpty { continue }
            var matched: RecommendationReason? = (!s.id.isEmpty ? byId[s.id] : nil)
                ?? (s.albumAudioId > 0 ? byAudioId[s.albumAudioId] : nil)
                ?? (s.audioId > 0 ? byAudioId[s.audioId] : nil)
            if matched == nil {
                for h in s.allLowercaseHashes {
                    if let hit = byHash[h] { matched = hit; break }
                }
            }
            if matched == nil {
                let tk = Self.normalizeTrackDedupeKey(s)
                if !tk.isEmpty { matched = byTrackKey[tk] }
            }
            if let matched, !matched.isEmpty {
                reasonBySongKey.setValue(matched, forKey: newKey)
            }
        }
    }

    private static func stripBracketSegmentsAndCollapse(_ input: String, dropBrackets: Bool) -> String {
        let chars = Array(input)
        let count = chars.count
        var out: [Character] = []
        out.reserveCapacity(count)
        var i = 0
        var prevSpace = true

        while i < count {
            let c = chars[i]
            if dropBrackets && (c == "(" || c == "（" || c == "[" || c == "【") {
                var closeIdx = -1
                var depth = 1
                var j = i + 1
                while j < count {
                    let cj = chars[j]
                    if cj == "(" || cj == "（" || cj == "[" || cj == "【" {
                        depth += 1
                    } else if cj == ")" || cj == "）" || cj == "]" || cj == "】" {
                        depth -= 1
                        if depth == 0 {
                            closeIdx = j
                            break
                        }
                    }
                    j += 1
                }
                if closeIdx >= 0 {
                    i = closeIdx + 1
                    continue
                }
            }
            if c == "《" || c == "》" {
                i += 1
                continue
            }
            if c.isWhitespace || c == "\u{3000}" {
                if !prevSpace {
                    out.append(" ")
                    prevSpace = true
                }
            } else {
                for lc in String(c).lowercased() {
                    out.append(lc)
                }
                prevSpace = false
            }
            i += 1
        }
        if out.last == " " { out.removeLast() }
        return String(out)
    }

    private static func trimVersionDashSuffix(_ normalizedLower: String) -> String {
        let idxAscii = normalizedLower.range(of: " - ", options: .backwards)?.lowerBound
        let idxEm = normalizedLower.range(of: " — ", options: .backwards)?.lowerBound
        let sepRange: Range<String.Index>?
        switch (idxAscii, idxEm) {
        case (let a?, let b?):
            sepRange = a > b ? normalizedLower.range(of: " - ", options: .backwards) : normalizedLower.range(of: " — ", options: .backwards)
        case (.some, nil):
            sepRange = normalizedLower.range(of: " - ", options: .backwards)
        case (nil, .some):
            sepRange = normalizedLower.range(of: " — ", options: .backwards)
        case (nil, nil):
            sepRange = nil
        }
        guard let sepRange, sepRange.lowerBound > normalizedLower.startIndex else { return normalizedLower }
        let suffix = String(normalizedLower[sepRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !suffix.isEmpty else { return normalizedLower }
        let isVersionSuffix = cjkVersionDashKeywords.contains { suffix.contains($0) }
            || asciiVersionDashKeywords.contains { StylePrefTag.containsAsciiToken(suffix, tokenLower: $0) }
        guard isVersionSuffix else { return normalizedLower }
        let head = String(normalizedLower[..<sepRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        return head.isEmpty ? normalizedLower : head
    }
}
