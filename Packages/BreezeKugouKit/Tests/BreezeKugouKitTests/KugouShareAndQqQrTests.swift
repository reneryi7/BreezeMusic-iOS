import XCTest
import BreezeCore
@testable import BreezeKugouKit

final class KugouShareAndQqQrTests: XCTestCase {
    func testSongAndPlaylistShareRoundTripStandardAndConcept() {
        let song = Song(
            id: "a1b2c3d4e5f60718293a4b5c6d7e8f90",
            hash: "a1b2c3d4e5f60718293a4b5c6d7e8f90",
            hash128: "a1b2c3d4e5f60718293a4b5c6d7e8f90",
            title: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            albumId: "960306",
            durationMs: 269_000,
            albumAudioId: 56_718_839
        )
        let payload = KugouShareManager.buildSongSharePayload(song: song)
        XCTAssertTrue(payload.conceptSchemeUri.hasPrefix("kugouyouth://start.weixin?"))
        XCTAssertTrue(payload.standardSchemeUri.hasPrefix("kugou://start.weixin?"))

        // Parse back concept share text offline
        let parsedConcept = KugouShareLinkParser.parseShareTextDirectly(payload.shareTextForConcept)
        guard case .singleSong(let cDesc) = parsedConcept else {
            return XCTFail("Expected singleSong descriptor from concept share text")
        }
        XCTAssertEqual(cDesc.hash.lowercased(), song.hash)
        XCTAssertEqual(cDesc.albumAudioId, "56718839")

        // Parse back standard scheme URI offline
        let parsedStdScheme = KugouShareLinkParser.parseShareTextDirectly(payload.standardSchemeUri)
        guard case .singleSong(let sDesc) = parsedStdScheme else {
            return XCTFail("Expected singleSong descriptor from standard scheme URI")
        }
        XCTAssertEqual(sDesc.hash.lowercased(), song.hash)
        XCTAssertEqual(sDesc.titleHint, "晴天")
        XCTAssertEqual(sDesc.artistHint, "周杰伦")

        // Playlist share payload + offline parsing
        let playlist = Playlist(
            id: "collection_3_2132029040_279_0",
            title: "深夜微风歌单",
            trackCount: 42,
            globalCollectionId: "collection_3_2132029040_279_0",
            specialId: "6364989"
        )
        let plPayload = KugouShareManager.buildPlaylistSharePayload(playlist: playlist)
        let parsedPl = KugouShareLinkParser.parseShareTextDirectly(plPayload.shareTextUniversal)
        guard case .playlist(let plDesc) = parsedPl else {
            return XCTFail("Expected playlist descriptor")
        }
        XCTAssertEqual(plDesc.globalCollectionId, "collection_3_2132029040_279_0")
        XCTAssertEqual(plDesc.specialId, "6364989")
    }

    func testBase36Base35GcidAndBalancedHtmlExtraction() {
        // Base35 GCID decode
        XCTAssertEqual(
            KugouShareLinkParser.decodeKugouGcidToCollectionId("gcid_3z15kqlufz7yz04d"),
            "collection_3_2132029040_279_0"
        )
        // Base36 mixsong & plist checksum decode
        XCTAssertEqual(KugouShareLinkParser.decodeKugouBase36WithChecksum("xrojbed"), "56718839")
        XCTAssertEqual(KugouShareLinkParser.decodeKugouBase36WithChecksum("3sf9931"), "6364989")

        // Direct songlist URL offline parse
        let songlistUrl = "分享歌单 https://m.kugou.com/songlist/gcid_3z15kqlufz7yz04d/ 快来听"
        guard case .playlist(let desc) = KugouShareLinkParser.parseShareTextDirectly(songlistUrl) else {
            return XCTFail("Failed to parse /songlist/gcid_xxx")
        }
        XCTAssertEqual(desc.globalCollectionId, "collection_3_2132029040_279_0")

        // Quote-aware balanced JSON extractor must ignore "};" inside strings
        let html = """
        <script>
        var phpParam = {"hash":"A1B2C3D4E5F60718293A4B5C6D7E8F90","song_name":"Test }; NotEnd","album_audio_id":"8899"};
        </script>
        """
        guard case .singleSong(let htmlSong) = KugouShareLinkParser.parseHtmlContent(html) else {
            return XCTFail("Failed to parse phpParam with embedded }; in string")
        }
        XCTAssertEqual(htmlSong.hash, "A1B2C3D4E5F60718293A4B5C6D7E8F90")
        XCTAssertEqual(htmlSong.titleHint, "Test }; NotEnd")
    }

    func testPtuiCallbackLinearBoundaryCases() {
        let standard = "ptuiCB('66','0','','0','二维码未失效。', '')"
        let args = DirectQqQrAuthGateway.parsePtuiCallback(standard)
        XCTAssertEqual(args.count, 6)
        XCTAssertEqual(args[0], "66")
        XCTAssertEqual(args[4], "二维码未失效。")

        // Escaped quotes & commas inside single-quoted string
        let tricky = "ptuiCB('0','0','https://graph.qq.com/check?a=1,2','0','登录成功, \\'欢迎\\'', 'Nick,Name')"
        let trickyArgs = DirectQqQrAuthGateway.parsePtuiCallback(tricky)
        XCTAssertEqual(trickyArgs.count, 6)
        XCTAssertEqual(trickyArgs[0], "0")
        XCTAssertEqual(trickyArgs[2], "https://graph.qq.com/check?a=1,2")
        XCTAssertEqual(trickyArgs[4], "登录成功, '欢迎'")
        XCTAssertEqual(trickyArgs[5], "Nick,Name")

        // Malformed inputs never crash
        XCTAssertTrue(DirectQqQrAuthGateway.parsePtuiCallback("invalid").isEmpty)
    }

    func testQqOAuthDomainAllowlistAndSsrfDefense() {
        XCTAssertTrue(DirectQqQrAuthGateway.isAllowedQqOAuthUrl("https://ssl.ptlogin2.qq.com/ptqrshow?appid=716027609"))
        XCTAssertTrue(DirectQqQrAuthGateway.isAllowedQqOAuthUrl("https://graph.qq.com/oauth2.0/authorize?client_id=100201655"))

        // Reject plaintext HTTP, spoofed suffix domains, private/loopback/metadata IPs
        XCTAssertFalse(DirectQqQrAuthGateway.isAllowedQqOAuthUrl("http://ssl.ptlogin2.qq.com/ptqrshow"))
        XCTAssertFalse(DirectQqQrAuthGateway.isAllowedQqOAuthUrl("https://evil-qq.com/oauth"))
        XCTAssertFalse(DirectQqQrAuthGateway.isAllowedQqOAuthUrl("https://127.0.0.1/oauth"))
        XCTAssertFalse(DirectQqQrAuthGateway.isAllowedQqOAuthUrl("https://169.254.169.254/latest/meta-data"))
        XCTAssertFalse(DirectQqQrAuthGateway.isAllowedQqOAuthUrl("https://[::1]/oauth"))

        // Cloud upload node SSRF validation
        XCTAssertEqual(
            try? KugouCloudDiskRepository.resolveSafeCloudUploadBaseUrl("bssdl.kugou.com"),
            "https://bssdl.kugou.com"
        )
        XCTAssertThrowsError(try KugouCloudDiskRepository.resolveSafeCloudUploadBaseUrl("http://192.168.1.1"))
        XCTAssertThrowsError(try KugouCloudDiskRepository.resolveSafeCloudUploadBaseUrl("https://evil-kugou.com"))
    }
}
