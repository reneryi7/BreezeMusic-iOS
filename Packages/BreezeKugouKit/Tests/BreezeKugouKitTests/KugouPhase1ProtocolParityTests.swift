import BreezeCore
import Foundation
import XCTest
@testable import BreezeKugouKit

final class KugouPhase1ProtocolParityTests: XCTestCase {

    // MARK: - 1. Login Device Self-Kick Protection (32-hex <-> 39-decimal MID)

    func testLoginDevicesSelfKickProtectionMatchesHexAndDecimalMid() {
        let hexMid = "a1b2c3d4e5f60718293a4b5c6d7e8f90"
        guard let decimalMid = KugouSigner.hex32ToDecimalString(hexMid) else {
            XCTFail("Expected valid 32-hex to decimal conversion")
            return
        }

        XCTAssertTrue(KugouLoginDevicesApi.isMatchingCurrentDeviceMid(
            candidateMid: decimalMid,
            currentMid: hexMid
        ))
        XCTAssertTrue(KugouLoginDevicesApi.isMatchingCurrentDeviceMid(
            candidateMid: hexMid.uppercased(),
            currentMid: decimalMid
        ))
        XCTAssertFalse(KugouLoginDevicesApi.isMatchingCurrentDeviceMid(
            candidateMid: "999999999999999999999999999999999999",
            currentMid: hexMid
        ))
    }

    // MARK: - 2. Strict Same-Track Replacement & Climax Seconds-to-Ms Extraction

    func testPlaybackResolverStrictSameTrackReplacementAndClimaxUnits() {
        let original = Song(
            id: "orig_1",
            hash: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            title: "晴天",
            artist: "周杰伦",
            artistId: "3520",
            album: "叶惠美",
            durationMs: 269_000
        )

        let validReplacement = Song(
            id: "rep_ok",
            hash: "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB",
            title: "晴天",
            artist: "周杰伦",
            artistId: "3520",
            album: "叶惠美 (无损版)",
            durationMs: 270_000
        )
        XCTAssertTrue(KugouPlaybackResolver.isStrictSameTrackReplacement(original: original, candidate: validReplacement))

        // Live version must NEVER replace studio original
        let liveReplacement = Song(
            id: "rep_live",
            hash: "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC",
            title: "晴天 (Live)",
            artist: "周杰伦",
            artistId: "3520",
            durationMs: 270_000
        )
        XCTAssertFalse(KugouPlaybackResolver.isStrictSameTrackReplacement(original: original, candidate: liveReplacement))

        // Different singer must NEVER replace original
        let coverReplacement = Song(
            id: "rep_cover",
            hash: "DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD",
            title: "晴天",
            artist: "某翻唱歌手",
            artistId: "99999",
            durationMs: 269_000
        )
        XCTAssertFalse(KugouPlaybackResolver.isStrictSameTrackReplacement(original: original, candidate: coverReplacement))

        // Climax range seconds -> milliseconds conversion
        let climaxSecJson = KugouJSON.object([
            "climax_info": .object([
                "start_time": .int(65),
                "timelength": .int(30)
            ])
        ])
        let climaxMs = KugouPlaybackResolver.extractClimaxRange(from: climaxSecJson)
        XCTAssertEqual(climaxMs.startMs, 65_000)
        XCTAssertEqual(climaxMs.endMs, 95_000)
    }

    // MARK: - 3. Official Rank Category Alignment & Shell/Audiobook Filtering

    func testOfficialRankCategoriesAndNonPlayableFiltering() {
        XCTAssertEqual(KugouDiscoverAndRankRepository.mapOfficialRankCategory(classify: 1, rankName: "飙升榜"), "官方热榜")
        XCTAssertEqual(KugouDiscoverAndRankRepository.mapOfficialRankCategory(classify: 2, rankName: "香港电台榜"), "地区语种")
        XCTAssertEqual(KugouDiscoverAndRankRepository.mapOfficialRankCategory(classify: 3, rankName: "DJ热歌榜"), "特色热榜")
        XCTAssertEqual(KugouDiscoverAndRankRepository.mapOfficialRankCategory(classify: 4, rankName: "Billboard榜"), "全球权威")
        XCTAssertEqual(KugouDiscoverAndRankRepository.mapOfficialRankCategory(classify: 5, rankName: "摇滚榜"), "曲风流派")

        XCTAssertTrue(KugouDiscoverAndRankRepository.isExcludedNonPlayableRank(rankId: 1001, rankName: "热播听书榜"))
        XCTAssertTrue(KugouDiscoverAndRankRepository.isExcludedNonPlayableRank(rankId: 1002, rankName: "精品有声书榜"))
        XCTAssertTrue(KugouDiscoverAndRankRepository.isExcludedNonPlayableRank(
            rankId: 50001,
            rankName: "外链活动榜",
            customType: 0,
            apiRankTypeRaw: 0,
            hasPreviewSongs: false,
            jumpUrl: "https://m.kugou.com/activity"
        ))
        XCTAssertFalse(KugouDiscoverAndRankRepository.isExcludedNonPlayableRank(
            rankId: 8888,
            rankName: "酷狗TOP500",
            customType: 0,
            apiRankTypeRaw: 1,
            hasPreviewSongs: true
        ))
    }

    // MARK: - 4. Radio 4-Layer Purity Guard (<35s Short Ringtone & ACG / Gentle Guards)

    func testRadioPurityGuardRejectsShortRingtonesAndNoisyTracks() {
        let shortRingtone = Song(
            id: "r1",
            hash: "11111111111111111111111111111111",
            title: "热门旋律",
            artist: "测试歌手",
            durationMs: 22_000
        )
        let normalPop = Song(
            id: "r2",
            hash: "22222222222222222222222222222222",
            title: "夜风来信",
            artist: "测试歌手",
            durationMs: 235_000,
            language: "国语"
        )
        let djRemix = Song(
            id: "r3",
            hash: "33333333333333333333333333333333",
            title: "夜风来信 (DJ加快版)",
            artist: "DJ小王",
            durationMs: 210_000,
            language: "国语"
        )

        let gentleRule = FmPurityRule(
            allowedLangCodes: ["MANDARIN"],
            allowDjOrRemix: false,
            preferGentleMood: true
        )
        XCTAssertFalse(KugouRadioCatalog.passesPurityGuard(song: shortRingtone, rule: gentleRule, strict: true))
        XCTAssertTrue(KugouRadioCatalog.passesPurityGuard(song: normalPop, rule: gentleRule, strict: true))
        XCTAssertFalse(KugouRadioCatalog.passesPurityGuard(song: djRemix, rule: gentleRule, strict: true))
    }

    // MARK: - 5. KugouSongParser.imageUrl & Cloud Cover Store Sanitizer

    func testSongParserImageUrlHandlingAndCloudCoverKeySanitizer() {
        // Reject serialized JSON strings
        XCTAssertEqual(KugouSongParser.imageUrl("{\"bad\":1}"), "")
        XCTAssertEqual(KugouSongParser.imageUrl("[1,2,3]"), "")

        // Expand relative stdmusic/ and custom/ paths
        let stdExpanded = KugouSongParser.imageUrl("stdmusic/{size}/20260101/cover.jpg", size: 400)
        XCTAssertTrue(stdExpanded.hasPrefix("https://imge.kugou.com/stdmusic/400/"))

        // Preserve HTTP for bssdl wildcard domains (in Info.plist ATS exception)
        let bssdlUrl = KugouSongParser.imageUrl("http://imgessl.bssdl.kugou.com/scene/cover.jpg")
        XCTAssertTrue(bssdlUrl.hasPrefix("http://"))

        // Rewrite broken mobileservicebssdl host
        let fixedHost = KugouSongParser.imageUrl("http://mobileservicebssdl.kugou.com/test.jpg")
        XCTAssertTrue(fixedHost.contains("imge.kugou.com") || !fixedHost.contains("mobileservicebssdl"))

        // CloudUploadedCoverStore hash sanitizer strips traversal chars
        XCTAssertEqual(CloudUploadedCoverStore.sanitizeHashKey("../ABcd_12-34.jpg"), "abcd_12-34jpg")
    }

    // MARK: - 6. Playlist Sync Stamp, Ordering, Dedup Key, Reuse Index & StdMusic Pic

    func testPlaylistSyncHelpersAndTrackReuseIndex() {
        let s1 = Song(
            id: "1",
            hash: "11111111111111111111111111111111",
            hash128: "11111111111111111111111111111111",
            hashFlac: "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF",
            title: "Track A",
            artist: "Singer A",
            album: "Album A",
            fileId: 100,
            availableQualities: [.standard, .lossless],
            addTimeSec: 1_700_000_100,
            cloudSortOrder: 2
        )
        let s2 = Song(
            id: "2",
            hash: "22222222222222222222222222222222",
            title: "Track B",
            artist: "Singer B",
            fileId: 200,
            addTimeSec: 1_700_000_200,
            cloudSortOrder: 1
        )
        let ordered = KugouPlaylistAndAssetsRepository.sortCloudPlaylistTracksToOfficialOrder([s1, s2])
        XCTAssertEqual(ordered.map(\.fileId), [200, 100])

        XCTAssertEqual(KugouPlaylistAndAssetsRepository.playlistTrackDedupKey(song: s1), "fid_100")

        let reuseIndex = PlaylistTrackReuseIndex.fromTracks([s1])
        XCTAssertFalse(reuseIndex.isEmpty)
        let rawIncoming = Song(
            id: "1_new",
            hash: "11111111111111111111111111111111",
            title: "Track A",
            artist: "Singer A",
            fileId: 100
        )
        let matched = reuseIndex.findReusableMatch(for: rawIncoming)
        XCTAssertNotNil(matched)
        XCTAssertEqual(matched?.hashFlac, "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF")

        let stdPic = KugouPlaylistAndAssetsRepository.normalizeKugouStdMusicPicPath(
            "https://imge.kugou.com/stdmusic/400/20260101/20260101120000123456.jpg?x=1"
        )
        XCTAssertNotNil(stdPic)
        XCTAssertNil(KugouPlaylistAndAssetsRepository.normalizeKugouStdMusicPicPath("file:///tmp/custom.jpg"))

        let stamp = PlaylistSyncStamp(
            listVersion: 42,
            updateTimeSec: 1_700_000_500,
            reportedTrackCount: 120,
            syncedTrackCount: 120,
            hasHiddenSlots: false,
            syncedAtMs: 1_700_000_500_000
        )
        XCTAssertEqual(stamp.listVersion, 42)
        XCTAssertEqual(stamp.syncedTrackCount, 120)
    }

    // MARK: - 7. Search Version Grouping (Live Isolated, ArtistId Matched) & Lyric Snippet Cleaning

    func testSearchVersionGroupingAndLyricSnippetHeaderStripping() {
        let studio = Song(
            id: "g1",
            hash: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            title: "富士山下",
            artist: "陈奕迅",
            artistId: "1001",
            album: "What's Going On...?",
            isOriginal: true
        )
        let instrumental = Song(
            id: "g2",
            hash: "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB",
            title: "富士山下 (伴奏)",
            artist: "陈奕迅",
            artistId: "1001",
            album: "What's Going On...?"
        )
        let live = Song(
            id: "g3",
            hash: "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC",
            title: "富士山下 (Live)",
            artist: "陈奕迅",
            artistId: "1001",
            album: "DUO 演唱会"
        )
        let otherSingerCover = Song(
            id: "g4",
            hash: "DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD",
            title: "富士山下",
            artist: "路人甲",
            artistId: "9009",
            album: "翻唱合集"
        )

        // Accompaniment appears first in list -> vocal studio version must still be promoted as primary
        let groups = KugouSearchAndCatalogRepository.groupSongsByOriginalVersion([
            instrumental, studio, live, otherSingerCover
        ])
        XCTAssertEqual(groups.count, 3, "Studio+Inst fold into 1 group; Live and different-artist cover stay separate")
        XCTAssertEqual(groups[0].primary.id, "g1")
        XCTAssertEqual(groups[0].versions.map(\.id), ["g2"])

        let rawLyric = """
        [00:01.00]作词：林夕
        [00:02.00]作曲：Christopher Chak
        [00:03.00]编曲：陈珀 / C.Y. Kong
        [00:20.00]拦路雨偏似雪花 饮泣的你冻吗
        [00:26.00]这风褛我给你磨到有襟花
        """
        let snippet = KugouSearchAndCatalogRepository.extractMatchedLyricBodySnippet(
            rawLyric: rawLyric,
            keyword: "拦路雨",
            songTitle: "富士山下"
        )
        XCTAssertTrue(snippet.contains("拦路雨偏似雪花"))
        XCTAssertFalse(snippet.contains("作词"))
        XCTAssertFalse(snippet.contains("作曲"))
    }
}
