import XCTest
import BreezeCore
@testable import BreezeRecommendation

// MARK: - Offline Mock Collaborators

private actor MockRemoteFeedbackRecorder: PersonalFmRemoteFeedbackSender {
    struct RecordedCall: Equatable, Sendable {
        let action: PersonalFmRemoteAction
        let songId: String
        let mode: RecommendationMode
        let playTimeSec: Int
        let isOverplay: Bool
    }

    private(set) var calls: [RecordedCall] = []

    func sendAction(
        action: PersonalFmRemoteAction,
        song: Song,
        mode: RecommendationMode,
        playTimeSec: Int,
        isOverplay: Bool,
        expectedContext: AccountContext?
    ) async -> Bool {
        calls.append(
            RecordedCall(
                action: action,
                songId: song.id,
                mode: mode,
                playTimeSec: playTimeSec,
                isOverplay: isOverplay
            )
        )
        return true
    }

    func snapshotCalls() -> [RecordedCall] { calls }
}

private struct MockRecommendationCloudDataSource: RecommendationCloudDataSource, Sendable {
    var personalFmSongs: [Song] = []
    var conceptAiSongs: [Song] = []
    var dailyRecommendSongs: [Song] = []
    var styleSongsByTag: [String: [Song]] = [:]
    var fmStationSongsByChannel: [String: [Song]] = [:]
    var rankSongsById: [Int: [Song]] = [:]
    var artistSongsById: [String: [Song]] = [:]
    var aiSeedSongs: [Song] = []
    var hotFallbackSongs: [Song] = []
    var tagMap: [String: CloudSongLanguageTags] = [:]

    func currentAccountToken() async -> RecommendationAccountToken {
        RecommendationAccountToken(userId: "test_uid", generation: 1)
    }

    func isAccountUnchanged(since token: RecommendationAccountToken) async -> Bool {
        token == RecommendationAccountToken(userId: "test_uid", generation: 1)
    }

    func songTagFetcher() -> (any SongTagCloudFetcher)? {
        MockSongTagFetcher(tagMap: tagMap)
    }

    func recallPersonalFmStream(mode: RecommendationMode, anchorSong: Song?, batchIdx: Int, subIdx: Int) async -> [Song] {
        personalFmSongs
    }

    func recallAiSeedRecommend(seedSongs: [Song]) async -> [Song] { aiSeedSongs }
    func recallConceptAiSongs(page: Int) async -> [Song] { conceptAiSongs }
    func recallYouthSingleCard(cardId: Int, pageSize: Int) async -> [Song] { [] }
    func recallYouthTagBlindBox() async -> [Song] { [] }
    func recallLegacySingleCard(cardId: String, seedSongs: [Song]) async -> [Song] { [] }
    func recallEverydayStyleSongs(tagIds: String) async -> [Song] {
        for part in tagIds.split(separator: ",") {
            if let hit = styleSongsByTag[String(part)], !hit.isEmpty { return hit }
        }
        return []
    }
    func recallFmStationSongs(channelId: String, size: Int) async -> [Song] {
        fmStationSongsByChannel[channelId] ?? []
    }
    func recallOfficialCategoryPlaylistSongs(categoryId: Int, page: Int) async -> [Song] { [] }
    func recallRankSongs(rankId: Int, page: Int, pageSize: Int) async -> [Song] {
        rankSongsById[rankId] ?? []
    }
    func recallArtistSongs(artistId: String, sort: String, page: Int, pageSize: Int) async -> [Song] {
        artistSongsById[artistId] ?? []
    }
    func searchArtistSongs(keyword: String, page: Int, pageSize: Int) async -> [Song] { [] }
    func recallLatestListenSongs(pageSize: Int) async -> [Song] { [] }
    func recallCloudListenRank(type: Int) async -> [Song] { [] }
    func recallDailyRecommend() async -> [Song] { dailyRecommendSongs }
    func recallHotFallbackSongs(page: Int) async -> [Song] { hotFallbackSongs }
    func enrichSongsPrivilegeLite(_ songs: [Song]) async -> [Song] { songs }
}

private struct MockSongTagFetcher: SongTagCloudFetcher, Sendable {
    let tagMap: [String: CloudSongLanguageTags]

    func batchFetchSongLanguageAndTags(songs: [Song]) async -> [String: CloudSongLanguageTags] {
        tagMap
    }
}

// MARK: - RecommendationEngineTests

final class RecommendationEngineTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("BreezeRecommendationTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func makeHash(_ seed: Int) -> String {
        String(format: "%032x", abs(seed) &+ 1)
    }

    private func makeSong(
        index: Int,
        title: String,
        artist: String,
        artistId: String = "",
        album: String = "",
        albumId: String = "",
        coverUrl: String = "",
        language: String = "",
        durationMs: Int64 = 220_000,
        isFavorite: Bool = false,
        publishDate: String = "2023-06-01",
        versionTag: String = ""
    ) -> Song {
        let h = makeHash(index)
        return Song(
            id: "song_\(index)",
            hash: h,
            hash128: h,
            title: title,
            artist: artist,
            artistId: artistId.isEmpty ? "art_\(artist.hashValue & 0xFFFF)" : artistId,
            album: album.isEmpty ? "Album_\(index)" : album,
            albumId: albumId.isEmpty ? "alb_\(index)" : albumId,
            coverUrl: coverUrl.isEmpty ? "https://cdn.example.com/cover_\(index).jpg" : coverUrl,
            durationMs: durationMs,
            isFavorite: isFavorite,
            publishDate: publishDate,
            versionTag: versionTag,
            language: language
        )
    }

    // MARK: - 1. BetaBanditArm 14-Day Half-Life Decay & Bounded Thompson Sampling

    func testBetaBanditArmFourteenDayHalfLifePrecisionAndBoundedSampling() {
        let dayMs = BetaBanditArm.dayMs
        let t0: Int64 = 1_700_000_000_000
        let arm = BetaBanditArm(alpha: 9.5, beta: 5.5, lastUpdatedMs: t0)
        // Evidence above prior (1.5, 1.5): deltaAlpha = 8.0, deltaBeta = 4.0

        // At t = 0 days: exact original values
        let d0 = arm.discounted(at: t0)
        XCTAssertEqual(d0.alpha, 9.5, accuracy: 1e-9)
        XCTAssertEqual(d0.beta, 5.5, accuracy: 1e-9)

        // At t = 14 days (1 half-life): evidence above prior halves precisely (8 -> 4, 4 -> 2)
        let d14 = arm.discounted(at: t0 + 14 * dayMs)
        XCTAssertEqual(d14.alpha, 1.5 + 4.0, accuracy: 1e-9)
        XCTAssertEqual(d14.beta, 1.5 + 2.0, accuracy: 1e-9)

        // At t = 28 days (2 half-lives): evidence quarters precisely (8 -> 2, 4 -> 1)
        let d28 = arm.discounted(at: t0 + 28 * dayMs)
        XCTAssertEqual(d28.alpha, 1.5 + 2.0, accuracy: 1e-9)
        XCTAssertEqual(d28.beta, 1.5 + 1.0, accuracy: 1e-9)

        // At t = 140 days (10 half-lives): converges smoothly back to prior (1.5, 1.5)
        let d140 = arm.discounted(at: t0 + 140 * dayMs)
        XCTAssertEqual(d140.alpha, 1.5 + 8.0 / 1024.0, accuracy: 1e-9)
        XCTAssertEqual(d140.beta, 1.5 + 4.0 / 1024.0, accuracy: 1e-9)

        // Bounded Thompson Sampling over 1,000 deterministic draws
        let strongPositiveArm = BetaBanditArm(alpha: 25.0, beta: 2.0, lastUpdatedMs: t0)
        let strongNegativeArm = BetaBanditArm(alpha: 2.0, beta: 25.0, lastUpdatedMs: t0)
        var rngA = SeededRandomNumberGenerator(seed: 20261212)
        var rngB = SeededRandomNumberGenerator(seed: 20261212)

        var posSum = 0.0
        var negSum = 0.0
        var firstSeries: [Double] = []
        for i in 0 ..< 1_000 {
            let pDraw = strongPositiveArm.sampleThompson(at: t0, using: &rngA)
            let nDraw = strongNegativeArm.sampleThompson(at: t0, using: &rngA)
            XCTAssertGreaterThanOrEqual(pDraw, 0.001)
            XCTAssertLessThanOrEqual(pDraw, 0.999)
            XCTAssertGreaterThanOrEqual(nDraw, 0.001)
            XCTAssertLessThanOrEqual(nDraw, 0.999)
            posSum += pDraw
            negSum += nDraw
            if i < 10 { firstSeries.append(pDraw) }
        }
        let posMean = posSum / 1_000.0
        let negMean = negSum / 1_000.0
        XCTAssertGreaterThan(posMean, 0.85, "High-alpha arm mean should be close to 25/27")
        XCTAssertLessThan(negMean, 0.15, "High-beta arm mean should be close to 2/27")

        // Deterministic reproducibility with identical seed
        var replaySeries: [Double] = []
        for _ in 0 ..< 10 {
            replaySeries.append(strongPositiveArm.sampleThompson(at: t0, using: &rngB))
            _ = strongNegativeArm.sampleThompson(at: t0, using: &rngB)
        }
        XCTAssertEqual(firstSeries, replaySeries)
    }

    // MARK: - 2. 4D MMR Diversity Spacing (No Consecutive Artist / Genre / Language Clumping)

    func testFourDimensionalMmrBreaksUpSameArtistGenreAndLanguageClumps() {
        var candidates: [ScoredRecommendationCandidate] = []

        // 10 very high-scoring tracks from the SAME artist, SAME genre (Pop), SAME language (L1)
        for i in 0 ..< 10 {
            let s = makeSong(
                index: 100 + i,
                title: "热门流行曲\(i)",
                artist: "霸榜歌手A",
                album: "同一专辑",
                coverUrl: "https://cdn.example.com/same_cover.jpg",
                language: "国语"
            )
            let meta = SongTagMetadata(languageCode: SongLangTag.mandarin.code, isInferredLanguage: false, styleIds: [StylePrefTag.pop.id])
            candidates.append(
                ScoredRecommendationCandidate(
                    song: s,
                    songKey: PersonalTasteProfileRepository.normalizeSongKey(s),
                    meta: meta,
                    source: .personalFm,
                    score: 5.0 - Double(i) * 0.01,
                    artistsLower: ["霸榜歌手a"],
                    trackDedupeKey: PersonalRecommendationEngine.normalizeTrackDedupeKey(s)
                )
            )
        }

        // 10 diverse tracks across distinct artists, genres, languages, covers, and sources
        let diverseSpecs: [(artist: String, lang: SongLangTag, style: StylePrefTag, source: RecommendationCandidateSource)] = [
            ("歌手B", .cantonese, .rock, .targetedLangRec),
            ("ArtistC", .english, .jazz, .conceptAi),
            ("歌手D", .japanese, .acg, .youthDiscovery),
            ("歌手E", .korean, .rnb, .styleRec),
            ("歌手F", .mandarin, .folk, .aiCfSeed),
            ("歌手G", .cantonese, .electronic, .artistDeepCut),
            ("ArtistH", .english, .hiphop, .youthTagBlindBox),
            ("歌手I", .japanese, .classical, .relatedSeedDiffusion),
            ("歌手J", .korean, .dance, .singleCard),
            ("歌手K", .mandarin, .guofeng, .dailyRecommend)
        ]
        for (idx, spec) in diverseSpecs.enumerated() {
            let s = makeSong(
                index: 200 + idx,
                title: "多元佳作\(idx)",
                artist: spec.artist,
                album: "独立专辑_\(idx)",
                coverUrl: "https://cdn.example.com/div_\(idx).jpg",
                language: spec.lang.label
            )
            let meta = SongTagMetadata(languageCode: spec.lang.code, isInferredLanguage: false, styleIds: [spec.style.id])
            candidates.append(
                ScoredRecommendationCandidate(
                    song: s,
                    songKey: PersonalTasteProfileRepository.normalizeSongKey(s),
                    meta: meta,
                    source: spec.source,
                    score: 4.5 - Double(idx) * 0.02,
                    artistsLower: [spec.artist.lowercased()],
                    trackDedupeKey: PersonalRecommendationEngine.normalizeTrackDedupeKey(s)
                )
            )
        }

        let ordered = PersonalRecommendationEngine.enforceMmrDiversitySpacing(
            candidates: candidates,
            minGap: 4,
            mode: .balanced
        )
        XCTAssertEqual(ordered.count, 20)

        // First 12 positions must NOT have consecutive tracks by "霸榜歌手A"
        let prefix12 = Array(ordered.prefix(12))
        for i in 1 ..< prefix12.count {
            XCTAssertNotEqual(
                prefix12[i].song.artist,
                prefix12[i - 1].song.artist,
                "4D MMR should prevent back-to-back same-artist clumping at index \(i)"
            )
        }

        // Verify "霸榜歌手A" occurrences within the first 10 tracks respect spacing >= 4
        let artistAPositions = prefix12.enumerated().compactMap { $0.element.song.artist == "霸榜歌手A" ? $0.offset : nil }
        XCTAssertGreaterThanOrEqual(artistAPositions.count, 2)
        for i in 1 ..< artistAPositions.count {
            XCTAssertGreaterThanOrEqual(
                artistAPositions[i] - artistAPositions[i - 1],
                4,
                "4D MMR should maintain at least minGap=4 between repeated artists while diverse alternatives exist"
            )
        }

        // Verify no >=3 consecutive identical language streak in the first 12 diverse slots
        var maxLangStreak = 1
        var curStreak = 1
        for i in 1 ..< prefix12.count {
            if prefix12[i].meta.languageCode == prefix12[i - 1].meta.languageCode {
                curStreak += 1
                maxLangStreak = max(maxLangStreak, curStreak)
            } else {
                curStreak = 1
            }
        }
        XCTAssertLessThanOrEqual(maxLangStreak, 2, "4D MMR must prevent >=3 consecutive same-language tracks")
    }

    // MARK: - 3. Strict Blacklist Filtering, Preference Rules, 400ms Debounce & Clean-Slate Reset

    func testStrictBlacklistFilteringAndCleanSlateReset() async {
        let prefStore = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("prefs", isDirectory: true))
        let tasteStore = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("taste", isDirectory: true))
        let tagStore = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("tags", isDirectory: true))

        let prefRepo = RecommendationPreferenceRepository(store: prefStore, debounceMilliseconds: 80)
        let tasteRepo = PersonalTasteProfileRepository(store: tasteStore, persistDebounceMilliseconds: 0)
        let tagCache = SongTagMetadataCache(store: tagStore, persistDebounceMilliseconds: 0)
        let engine = PersonalRecommendationEngine()

        let uid = "u_10086"
        let initialPref = await prefRepo.activateUser(uid, isLoggedIn: false)
        XCTAssertTrue(initialPref.autoRefillEnabled, "Personal FM auto-refill must be enabled by default")

        // Verify official mutual exclusion rule: blocking all 6 languages is rejected
        for lang in [SongLangTag.mandarin, .cantonese, .english, .japanese, .korean] {
            let res = await prefRepo.updateSongLangWeight(userId: uid, tag: lang, weight: 0)
            XCTAssertTrue(res.valid)
        }
        let blockLastLang = await prefRepo.updateSongLangWeight(userId: uid, tag: .instrumental, weight: 0)
        XCTAssertFalse(blockLastLang.valid, "Blocking all 6 languages must be rejected")

        // Restore languages & test DJ + Cover mutual exclusion
        for lang in SongLangTag.languageTags {
            _ = await prefRepo.updateSongLangWeight(userId: uid, tag: lang, weight: 50)
        }
        let blockCover = await prefRepo.updateSongLangWeight(userId: uid, tag: .cover, weight: 0)
        XCTAssertTrue(blockCover.valid)
        let boostDjWhileCoverBlocked = await prefRepo.updateSongLangWeight(userId: uid, tag: .dj, weight: 100)
        XCTAssertFalse(boostDjWhileCoverBlocked.valid, "Boosting DJ while Cover is blocked must be rejected")
        _ = await prefRepo.updateSongLangWeight(userId: uid, tag: .cover, weight: 50)

        // Add blocked song and blocked artist
        let blockedSong = makeSong(index: 1, title: "拉黑单曲", artist: "正常歌手X", language: "国语")
        let blockedArtistSong = makeSong(index: 2, title: "被屏蔽歌手的歌", artist: "黑名单歌手Y", artistId: "bad_art_99", language: "国语")
        let collabBlockedArtistSong = makeSong(index: 3, title: "合唱曲", artist: "正常歌手Z / 黑名单歌手Y", language: "国语")
        let safeSong1 = makeSong(index: 4, title: "清风微凉", artist: "白名单歌手A", language: "国语")
        let safeSong2 = makeSong(index: 5, title: "夜色温柔", artist: "白名单歌手B", language: "粤语")

        _ = await prefRepo.addBlockedSong(userId: uid, song: blockedSong)
        _ = await prefRepo.addBlockedArtist(userId: uid, artistId: "bad_art_99", artistName: "黑名单歌手Y", sampleSong: blockedArtistSong)

        let pref = await prefRepo.currentPreference(userId: uid)
        let matcher = await prefRepo.blacklistMatcher(userId: uid)
        let allCandidates: [(Song, RecommendationCandidateSource)] = [
            (blockedSong, .personalFm),
            (blockedArtistSong, .personalFm),
            (collabBlockedArtistSong, .aiCfSeed),
            (safeSong1, .conceptAi),
            (safeSong2, .targetedLangRec)
        ]

        // Across ALL 3 modes, blacklisted track and blacklisted artist (including collaborations) must be 100% filtered
        for mode in RecommendationMode.allCases {
            var rng = SeededRandomNumberGenerator(seed: UInt64(mode.code + 10))
            let cards = await engine.rankAndSelect(
                candidates: allCandidates,
                mode: mode,
                size: 10,
                preference: pref,
                blacklistMatcher: matcher,
                using: &rng
            )
            let ids = Set(cards.map(\.song.id))
            XCTAssertFalse(ids.contains(blockedSong.id), "Blocked song leaked in mode \(mode)")
            XCTAssertFalse(ids.contains(blockedArtistSong.id), "Blocked artist leaked in mode \(mode)")
            XCTAssertFalse(ids.contains(collabBlockedArtistSong.id), "Collab with blocked artist leaked in mode \(mode)")
            XCTAssertEqual(ids, Set([safeSong1.id, safeSong2.id]))
        }

        // Verify Clean-Slate Taste Reset completely wipes profile & ignores pre-reset stats/likes
        let baseNow: Int64 = 1_710_000_000_000
        let oldLiked = makeSong(index: 20, title: "旧红心", artist: "旧常听歌手", language: "国语", isFavorite: true)
        await tasteRepo.recordFavoriteSignal(
            userId: uid,
            song: oldLiked,
            meta: SongTagMetadata(languageCode: SongLangTag.mandarin.code, isInferredLanguage: false, styleIds: [StylePrefTag.rock.id]),
            isLiked: true,
            isFromPersonalFm: true,
            nowMs: baseNow - 60_000
        )
        let preResetProfile = await tasteRepo.currentProfile(userId: uid)
        XCTAssertFalse(preResetProfile.artistSignals.isEmpty)
        XCTAssertFalse(preResetProfile.banditArms.isEmpty)
        XCTAssertFalse(preResetProfile.recentFmPositives.isEmpty)

        await engine.resetCleanSlate(userId: uid, tasteProfileRepo: tasteRepo, nowMs: baseNow)
        let postResetProfile = await tasteRepo.currentProfile(userId: uid)
        XCTAssertTrue(postResetProfile.artistSignals.isEmpty)
        XCTAssertTrue(postResetProfile.banditArms.isEmpty)
        XCTAssertTrue(postResetProfile.recentFmPositives.isEmpty)
        XCTAssertTrue(postResetProfile.songCooldownUntilMs.isEmpty)
        XCTAssertEqual(postResetProfile.fmQuickSkipTotal, 0)
        XCTAssertEqual(postResetProfile.fmPositiveTotal, 0)
        XCTAssertEqual(postResetProfile.tasteResetAtMs, baseNow)

        let preResetStats = InMemoryListenStatsProvider(
            allTime: RecommendationListenStatsSnapshot(
                songs: [ListenRankItem(rank: 1, song: oldLiked, playCount: 40, playedMs: 8_000_000, lastPlayedAtMs: baseNow - 3_600_000)]
            )
        )
        let postResetSnap = await tasteRepo.buildScoringSnapshot(
            userId: uid,
            listenStats: preResetStats,
            likedSongs: [oldLiked],
            tagCache: tagCache,
            preference: pref,
            nowMs: baseNow + 1_000
        )
        XCTAssertTrue(postResetSnap.isTasteResetClean)
        XCTAssertTrue(postResetSnap.summary.isResetCleanSlate)
        XCTAssertTrue(postResetSnap.artistAffinity.isEmpty, "Pre-reset artists must not pollute post-reset taste affinity")
        XCTAssertTrue(postResetSnap.banditArmParams.isEmpty)
        XCTAssertTrue(postResetSnap.collectedSongKeys.contains(PersonalTasteProfileRepository.normalizeSongKey(oldLiked)), "Collected song keys are still tracked to enforce mode caps")
    }

    func testPreferenceChangeStreamDebouncesRapidMutations() async {
        let prefStore = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("prefs_debounce", isDirectory: true))
        let prefRepo = RecommendationPreferenceRepository(store: prefStore, debounceMilliseconds: 80)
        _ = await prefRepo.activateUser("debounce_user", isLoggedIn: false)

        let stream = await prefRepo.observePreferenceChanges()
        let collectorTask = Task<[PreferenceChangeEvent], Never> {
            var events: [PreferenceChangeEvent] = []
            for await ev in stream {
                events.append(ev)
                if events.count >= 1 { break }
            }
            return events
        }

        // Give stream subscription a brief moment to register before firing rapid mutations
        try? await Task.sleep(nanoseconds: 25_000_000)
        _ = await prefRepo.updateMode(userId: "debounce_user", mode: .familiar)
        _ = await prefRepo.updateMode(userId: "debounce_user", mode: .discovery)
        _ = await prefRepo.setAutoRefillEnabled(false, userId: "debounce_user")

        let collected = await collectorTask.value
        XCTAssertEqual(collected.count, 1)
        XCTAssertEqual(collected.first?.reason, .autoRefillChanged)
        XCTAssertEqual(collected.first?.state.preference.mode, .discovery)
        XCTAssertEqual(collected.first?.state.preference.autoRefillEnabled, false)
    }

    // MARK: - 4. Positive (Completion / Heart) vs Negative (Quick Skip / Dislike & Undo) Behavioral Feedback

    func testCompletionHeartAndQuickSkipFeedbackShiftScoresAndBanditArms() async {
        let prefStore = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("prefs_fb", isDirectory: true))
        let tasteStore = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("taste_fb", isDirectory: true))
        let tagStore = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("tags_fb", isDirectory: true))

        let prefRepo = RecommendationPreferenceRepository(store: prefStore, debounceMilliseconds: 0)
        let tasteRepo = PersonalTasteProfileRepository(store: tasteStore, persistDebounceMilliseconds: 0)
        let tagCache = SongTagMetadataCache(store: tagStore, persistDebounceMilliseconds: 0)
        let remoteRecorder = MockRemoteFeedbackRecorder()
        let bridge = PersonalFmFeedbackBridge(
            preferenceRepo: prefRepo,
            tasteProfileRepo: tasteRepo,
            tagCache: tagCache,
            remoteSender: remoteRecorder
        )
        let engine = PersonalRecommendationEngine()

        let uid = "u_feedback"
        _ = await prefRepo.activateUser(uid, isLoggedIn: false)
        let nowMs: Int64 = 1_720_000_000_000

        let lovedSeed = makeSong(index: 301, title: "春风十里", artist: "热捧歌手", language: "粤语", durationMs: 240_000)
        let skippedSeed = makeSong(index: 302, title: "喧闹节奏", artist: "快切歌手", language: "英语", durationMs: 240_000)
        let accidentalTapSong = makeSong(index: 303, title: "误触瞬间", artist: "无辜歌手", language: "国语", durationMs: 240_000)

        // Positive: full completion + heart favorite
        await bridge.onTrackSettled(
            song: lovedSeed,
            playedMs: 235_000,
            durationMs: 240_000,
            isFromPersonalFm: true,
            isNaturalComplete: true,
            isRepeat: false,
            isManualSkip: false,
            userId: uid,
            nowMs: nowMs
        )
        await bridge.onFavoriteToggled(
            song: lovedSeed,
            isLikedNow: true,
            isFromPersonalFm: true,
            userId: uid,
            nowMs: nowMs + 1_000
        )

        // Negative: 3 quick skips (6s each) on "快切歌手"
        for i in 0 ..< 3 {
            let s = makeSong(index: 310 + i, title: "快切曲\(i)", artist: "快切歌手", language: "英语", durationMs: 240_000)
            await bridge.onTrackSettled(
                song: s,
                playedMs: 6_000,
                durationMs: 240_000,
                isFromPersonalFm: true,
                isNaturalComplete: false,
                isRepeat: false,
                isManualSkip: true,
                userId: uid,
                nowMs: nowMs + Int64(2_000 + i * 1_000)
            )
        }

        // Accidental tap (< 2.5s) MUST NOT trigger quick-skip penalty
        await bridge.onTrackSettled(
            song: accidentalTapSong,
            playedMs: 1_200,
            durationMs: 240_000,
            isFromPersonalFm: true,
            isNaturalComplete: false,
            isRepeat: false,
            isManualSkip: true,
            userId: uid,
            nowMs: nowMs + 10_000
        )

        let profile = await tasteRepo.currentProfile(userId: uid)
        XCTAssertEqual(profile.fmQuickSkipTotal, 3, "Only the 3 genuine quick skips (2.5s..15s) should be counted")
        XCTAssertNil(profile.artistSignals["无辜歌手"], "Accidental <2.5s tap must not penalize artist")

        let cantoneseArm = profile.banditArms["lang:\(SongLangTag.cantonese.code)"]
        let englishArm = profile.banditArms["lang:\(SongLangTag.english.code)"]
        XCTAssertNotNil(cantoneseArm)
        XCTAssertNotNil(englishArm)
        XCTAssertGreaterThan(cantoneseArm?.alpha ?? 0, BetaBanditArm.priorAlpha + 2.0, "Completion + Heart must boost alpha")
        XCTAssertGreaterThan(englishArm?.beta ?? 0, BetaBanditArm.priorBeta + 2.5, "Quick skips must boost beta")

        // Verify ranking elevates new track from "热捧歌手" (Cantonese) far above new track from "快切歌手" (English)
        let pref = await prefRepo.currentPreference(userId: uid)
        let snap = await tasteRepo.buildScoringSnapshot(
            userId: uid,
            tagCache: tagCache,
            preference: pref,
            nowMs: nowMs + 20_000
        )
        let candidatePositive = makeSong(index: 350, title: "粤语新歌", artist: "热捧歌手", language: "粤语")
        let candidateNegative = makeSong(index: 351, title: "English Track", artist: "快切歌手", language: "英语")
        var rng = SeededRandomNumberGenerator(seed: 42)
        let ranked = await engine.rankAndSelect(
            candidates: [(candidateNegative, .personalFm), (candidatePositive, .personalFm)],
            mode: .familiar,
            size: 2,
            preference: pref,
            snapshot: snap,
            using: &rng
        )
        XCTAssertEqual(ranked.count, 2)
        XCTAssertEqual(ranked[0].song.id, candidatePositive.id, "Positive feedback artist should outrank quick-skipped artist")
        XCTAssertGreaterThan(ranked[0].score, ranked[1].score + 0.8)

        // Verify Dislike + Undo full lifecycle
        let undoToken = await bridge.onDislikeTrack(
            song: skippedSeed,
            isArtistDislike: false,
            isFromPersonalFm: true,
            userId: uid,
            nowMs: nowMs + 30_000
        )
        let isBlockedAfterDislike = await prefRepo.isHardBlocked(
            song: skippedSeed,
            meta: SongTagMetadata(languageCode: SongLangTag.english.code),
            userId: uid
        )
        XCTAssertTrue(isBlockedAfterDislike)

        await bridge.onUndoDislike(
            token: undoToken,
            isArtistDislike: false,
            isFromPersonalFm: true,
            userId: uid,
            nowMs: nowMs + 35_000
        )
        let isBlockedAfterUndo = await prefRepo.isHardBlocked(
            song: skippedSeed,
            meta: SongTagMetadata(languageCode: SongLangTag.english.code),
            userId: uid
        )
        XCTAssertFalse(isBlockedAfterUndo, "Undo dislike must cleanly remove track from blacklist")

        let remoteCalls = await remoteRecorder.snapshotCalls()
        XCTAssertTrue(remoteCalls.contains { $0.action == .play && $0.isOverplay })
        XCTAssertTrue(remoteCalls.contains { $0.action == .clickRed })
        XCTAssertTrue(remoteCalls.contains { $0.action == .dislikeTrack })
        XCTAssertTrue(remoteCalls.contains { $0.action == .cancelDislikeTrack })
    }

    // MARK: - 5. Explainable Reasons & Mode Differentiation (Balanced / Familiar / Discovery) + Auto-Refill

    func testExplainableReasonsAndModeDifferentiationAndAutoRefill() async {
        let prefStore = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("prefs_modes", isDirectory: true))
        let tasteStore = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("taste_modes", isDirectory: true))
        let tagStore = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("tags_modes", isDirectory: true))

        let prefRepo = RecommendationPreferenceRepository(store: prefStore, debounceMilliseconds: 0)
        let tasteRepo = PersonalTasteProfileRepository(store: tasteStore, persistDebounceMilliseconds: 0)
        let tagCache = SongTagMetadataCache(store: tagStore, persistDebounceMilliseconds: 0)
        let engine = PersonalRecommendationEngine()

        let uid = "u_modes"
        _ = await prefRepo.activateUser(uid, isLoggedIn: false)
        let nowMs: Int64 = 1_730_000_000_000

        // Build strong Mandarin + Habitual Artist taste history (10 liked songs played 20 days ago)
        let likedMandarinSongs = (0 ..< 10).map { i in
            makeSong(
                index: 400 + i,
                title: "经典收藏\(i)",
                artist: "常听歌手\(i % 2)",
                album: "经典专辑\(i)",
                language: "国语",
                isFavorite: true
            )
        }
        let oldStats = InMemoryListenStatsProvider(
            allTime: RecommendationListenStatsSnapshot(
                songs: likedMandarinSongs.enumerated().map { idx, song in
                    ListenRankItem(
                        rank: idx + 1,
                        song: song,
                        playCount: 15,
                        playedMs: 3_000_000,
                        lastPlayedAtMs: nowMs - 20 * PersonalTasteProfileRepository.dayMs
                    )
                }
            )
        )

        // Build candidate pool mixing:
        // - 8 collected Mandarin songs from habitual artists
        // - 8 fresh Mandarin songs from habitual artists
        // - 8 fresh unfamiliar Japanese / English / Korean songs across Rock/Jazz/ACG
        var pool: [(Song, RecommendationCandidateSource)] = []
        for s in likedMandarinSongs.prefix(8) {
            pool.append((s, .familiarRediscovery))
        }
        for i in 0 ..< 8 {
            let s = makeSong(index: 500 + i, title: "常听歌手未收藏\(i)", artist: "常听歌手\(i % 2)", language: "国语")
            pool.append((s, .artistDeepCut))
        }
        let noveltySpecs: [(String, String, String)] = [
            ("夜に駆ける", "YOASOBI", "日语"),
            ("Lemon", "米津玄師", "日语"),
            ("Blinding Lights", "The Weeknd", "英语"),
            ("Blue Jazz Night", "Miles Trio", "英语"),
            ("봄날", "BTS", "韩语"),
            ("Ditto", "NewJeans", "韩语"),
            ("富士山下", "陈奕迅", "粤语"),
            ("喜欢你", "Beyond", "粤语")
        ]
        for (i, item) in noveltySpecs.enumerated() {
            let s = makeSong(index: 600 + i, title: item.0, artist: item.1, language: item.2)
            pool.append((s, .youthDiscovery))
        }

        let pref = await prefRepo.currentPreference(userId: uid)
        let snap = await tasteRepo.buildScoringSnapshot(
            userId: uid,
            listenStats: oldStats,
            likedSongs: likedMandarinSongs,
            tagCache: tagCache,
            preference: pref,
            nowMs: nowMs
        )

        var rngFamiliar = SeededRandomNumberGenerator(seed: 101)
        let familiarCards = await engine.rankAndSelect(
            candidates: pool,
            mode: .familiar,
            size: 10,
            preference: pref,
            snapshot: snap,
            using: &rngFamiliar
        )
        var rngBalanced = SeededRandomNumberGenerator(seed: 101)
        let balancedCards = await engine.rankAndSelect(
            candidates: pool,
            mode: .balanced,
            size: 10,
            preference: pref,
            snapshot: snap,
            using: &rngBalanced
        )
        var rngDiscovery = SeededRandomNumberGenerator(seed: 101)
        let discoveryCards = await engine.rankAndSelect(
            candidates: pool,
            mode: .discovery,
            size: 10,
            preference: pref,
            snapshot: snap,
            using: &rngDiscovery
        )

        XCTAssertEqual(familiarCards.count, 10)
        XCTAssertEqual(balancedCards.count, 10)
        XCTAssertEqual(discoveryCards.count, 10)

        // All cards across all modes MUST carry non-empty explainable reason capsules
        for card in familiarCards + balancedCards + discoveryCards {
            XCTAssertFalse(card.reason.isEmpty, "Every recommended card must have a non-empty reason label")
        }

        // Mode differentiation checks:
        let discoveryCollectedCount = discoveryCards.filter(\.isCollected).count
        let balancedCollectedCount = balancedCards.filter(\.isCollected).count
        let familiarCollectedCount = familiarCards.filter(\.isCollected).count
        XCTAssertEqual(discoveryCollectedCount, 0, "Discovery mode must have 0% collected songs")
        XCTAssertLessThanOrEqual(balancedCollectedCount, 2, "Balanced mode collected ratio must stay <= 10-20% cap")
        XCTAssertGreaterThanOrEqual(familiarCollectedCount, balancedCollectedCount, "Familiar mode should include at least as many familiar rediscoveries as balanced")

        let discoveryNonMandarin = discoveryCards.filter { $0.metadata.languageCode != SongLangTag.mandarin.code }.count
        let familiarNonMandarin = familiarCards.filter { $0.metadata.languageCode != SongLangTag.mandarin.code }.count
        XCTAssertGreaterThan(discoveryNonMandarin, familiarNonMandarin, "Discovery mode should surface significantly more unfamiliar-language tracks than Familiar mode")

        // End-to-end auto-refill streaming check via mock cloud data source
        let mockCloud = MockRecommendationCloudDataSource(
            personalFmSongs: pool.map(\.0),
            conceptAiSongs: (0 ..< 15).map { makeSong(index: 700 + $0, title: "流式续杯新歌\($0)", artist: "新歌手\($0)", language: "国语") },
            dailyRecommendSongs: (0 ..< 10).map { makeSong(index: 800 + $0, title: "日推精选\($0)", artist: "日推歌手\($0)", language: "粤语") }
        )

        let firstBatch = await engine.recommendBatch(
            userId: uid,
            mode: .balanced,
            size: 10,
            cloudDataSource: mockCloud,
            preferenceRepo: prefRepo,
            tasteProfileRepo: tasteRepo,
            tagCache: tagCache,
            listenStats: oldStats,
            likedSongs: likedMandarinSongs,
            nowMs: nowMs,
            seed: 777
        )
        XCTAssertEqual(firstBatch.cards.count, 10)
        XCTAssertFalse(firstBatch.isAutoRefill)

        let refillBatch = await engine.recommendAutoRefillBatch(
            userId: uid,
            mode: .balanced,
            size: 10,
            currentQueueSongs: firstBatch.songs,
            cloudDataSource: mockCloud,
            preferenceRepo: prefRepo,
            tasteProfileRepo: tasteRepo,
            tagCache: tagCache,
            listenStats: oldStats,
            likedSongs: likedMandarinSongs,
            nowMs: nowMs + 5_000
        )
        XCTAssertNotNil(refillBatch)
        XCTAssertTrue(refillBatch?.isAutoRefill == true)
        let overlap = Set(firstBatch.songs.map(\.id)).intersection(Set(refillBatch?.songs.map(\.id) ?? []))
        XCTAssertTrue(overlap.isEmpty, "Auto-refill batch must not duplicate songs already in current queue")

        // Turning off auto-refill returns nil
        _ = await prefRepo.setAutoRefillEnabled(false, userId: uid)
        let disabledRefill = await engine.recommendAutoRefillBatch(
            userId: uid,
            cloudDataSource: mockCloud,
            preferenceRepo: prefRepo,
            tasteProfileRepo: tasteRepo,
            tagCache: tagCache
        )
        XCTAssertNil(disabledRefill, "Auto-refill must respect autoRefillEnabled == false")
    }

    // MARK: - 6. SongTagMetadataCache Script Inference, Content Flags & Persistence

    func testSongTagMetadataCacheInferenceAndDiskPersistence() async {
        let store = AtomicFileStore(baseDirectory: tempRoot.appendingPathComponent("tag_persist", isDirectory: true))
        let cache = SongTagMetadataCache(store: store, persistDebounceMilliseconds: 0)

        let jpSong = makeSong(index: 901, title: "紅蓮華", artist: "LiSA (アニメ)", language: "", publishDate: "2019-07-03")
        let krSong = makeSong(index: 902, title: "사랑을 했다", artist: "iKON", language: "", publishDate: "2018-01-25")
        let cantoSong = makeSong(index: 903, title: "海阔天空 (粤语版)", artist: "Beyond", language: "", publishDate: "1993-05-01")
        let djLiveSong = makeSong(index: 904, title: "狂欢夜 (DJ版) (Live)", artist: "DJ阿强", language: "国语", publishDate: "2024-02-14")
        let enRockSong = makeSong(index: 905, title: "Bohemian Rhapsody", artist: "Queen", album: "A Night at the Opera", language: "", publishDate: "1975-10-31")

        let jpMeta = await cache.resolveFast(jpSong)
        XCTAssertEqual(jpMeta.languageCode, SongLangTag.japanese.code)
        XCTAssertEqual(jpMeta.decadeTag, "2010s")

        let krMeta = await cache.resolveFast(krSong)
        XCTAssertEqual(krMeta.languageCode, SongLangTag.korean.code)

        let cantoMeta = await cache.resolveFast(cantoSong)
        XCTAssertEqual(cantoMeta.languageCode, SongLangTag.cantonese.code)
        XCTAssertFalse(cantoMeta.isInferredLanguage)
        XCTAssertEqual(cantoMeta.decadeTag, "90s")

        let djMeta = await cache.resolveFast(djLiveSong)
        XCTAssertTrue(djMeta.contentFlags.contains(SongLangTag.dj.code))
        XCTAssertTrue(djMeta.contentFlags.contains(SongLangTag.live.code))
        XCTAssertEqual(djMeta.decadeTag, "2020s")

        let enMeta = await cache.resolveFast(enRockSong)
        XCTAssertEqual(enMeta.languageCode, SongLangTag.english.code)
        XCTAssertEqual(enMeta.decadeTag, "经典年代")

        // Put confirmed metadata and verify fresh cache instance hydrates from AtomicFileStore
        let confirmedMeta = SongTagMetadata(
            languageCode: SongLangTag.english.code,
            isInferredLanguage: false,
            contentFlags: [],
            styleIds: [StylePrefTag.rock.id],
            rawLanguage: "英语",
            decadeTag: "经典年代",
            tags: ["摇滚", "经典"],
            updatedAtMs: 1_730_000_000_000
        )
        await cache.put(enRockSong, meta: confirmedMeta, persist: true)
        await cache.flush()

        let reloadedCache = SongTagMetadataCache(store: store, persistDebounceMilliseconds: 0)
        let peeked = await reloadedCache.peek(enRockSong)
        XCTAssertEqual(peeked?.languageCode, SongLangTag.english.code)
        XCTAssertEqual(peeked?.hasConfirmedLanguage, true)
        XCTAssertTrue(peeked?.styleIds.contains(StylePrefTag.rock.id) == true)
    }
}
