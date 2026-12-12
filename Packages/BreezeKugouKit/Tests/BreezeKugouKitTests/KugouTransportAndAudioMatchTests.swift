import XCTest
import BreezeCore
@testable import BreezeKugouKit

// MARK: - Offline URLProtocol Mock

private final class MockKugouURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func setHandler(_ newHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
        lock.lock()
        defer { lock.unlock() }
        handler = newHandler
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        MockKugouURLProtocol.lock.lock()
        let activeHandler = MockKugouURLProtocol.handler
        MockKugouURLProtocol.lock.unlock()

        guard let activeHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (resp, data) = try activeHandler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - Transport, Single-Flight Refresh, Search & AudioMatch Tests

final class KugouTransportAndAudioMatchTests: XCTestCase {
    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockKugouURLProtocol.self]
        return URLSession(configuration: cfg, delegate: KugouNoRedirectSessionDelegate(), delegateQueue: nil)
    }

    override func tearDown() {
        MockKugouURLProtocol.setHandler(nil)
        super.tearDown()
    }

    func testGatewayFailoverOn5xxAndOfflineGateBlock() async throws {
        var requestedHosts: [String] = []
        let lock = NSLock()

        MockKugouURLProtocol.setHandler { req in
            let url = req.url!
            lock.lock()
            requestedHosts.append(url.host ?? "")
            lock.unlock()

            if url.host == "gateway.kugou.com" {
                let resp = HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)!
                return (resp, Data("{\"status\":0}".utf8))
            }
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data("{\"status\":1,\"err_code\":0,\"data\":{\"ok\":true}}".utf8))
        }

        let dev = DeviceIdentityProvider.makeDeviceIdentity(guid: "0123456789abcdef0123456789abcdef", dev: "IPTEST0001")
        let transport = KugouTransport(
            deviceProvider: { dev },
            networkGate: AlwaysAllowNetworkAccessGate(),
            urlSession: makeMockSession()
        )

        let resp = try await transport.call(path: "/v1/test_failover", idempotent: true)
        XCTAssertTrue(resp.success)
        XCTAssertEqual(requestedHosts, ["gateway.kugou.com", "gatewayretry.kugou.com"])

        // Offline gate blocks before any network call
        let blockedTransport = KugouTransport(
            deviceProvider: { dev },
            networkGate: ClosureNetworkAccessGate { false },
            urlSession: makeMockSession()
        )
        do {
            _ = try await blockedTransport.call(path: "/v1/should_block")
            XCTFail("Expected network blocked error")
        } catch let err as KugouApiError {
            XCTAssertTrue(err.isNetworkBlocked)
        }
    }

    func testSingleFlightSessionExpiredRefreshPreservesLoginPlat() async throws {
        let backend = InMemoryKeychainBackend()
        let keychain = KeychainStore(service: "test.breeze.kugou", backend: backend)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("breeze_test_\(UUID().uuidString)")
        let manager = KugouSessionManager(
            keychain: keychain,
            metadataStore: AtomicFileStore(baseDirectory: tempDir)
        )

        // Seed QR-web account with loginPlat = 4
        let initial = KugouSession(userId: "998877", token: "stale_tok", loginChannel: LoginChannel.qrWeb.rawValue, loginPlat: 4)
        _ = await manager.saveLoggedInAccount(session: initial, profile: AccountProfile(userId: "998877", nickname: "Tester"))

        actor Counter {
            var refreshCalls = 0
            func inc() -> Int {
                refreshCalls += 1
                return refreshCalls
            }
        }
        let counter = Counter()

        await manager.setTokenRefresher { stale, _ in
            _ = await counter.inc()
            try await Task.sleep(nanoseconds: 40_000_000)
            XCTAssertEqual(stale.resolvedLoginPlat(), 4)
            return KugouSession(userId: stale.userId, token: "fresh_tok", loginChannel: stale.loginChannel, loginPlat: 4)
        }

        // Fire 3 concurrent calls that all fail first on stale_tok with 20010, then succeed on fresh_tok
        try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0 ..< 3 {
                group.addTask {
                    try await manager.authenticated { session in
                        if session.token == "stale_tok" {
                            throw KugouApiError(code: 20010, message: "登录已过期")
                        }
                        return session.token
                    }
                }
            }
            for try await token in group {
                XCTAssertEqual(token, "fresh_tok")
            }
        }

        let totalRefreshes = await counter.refreshCalls
        XCTAssertEqual(totalRefreshes, 1, "Single-flight must coalesce concurrent 20010 refreshes into exactly 1 call")
        let updatedCtx = await manager.context()
        XCTAssertEqual(updatedCtx?.session.token, "fresh_tok")
        XCTAssertEqual(updatedCtx?.session.resolvedLoginPlat(), 4)
    }

    func testSearchOriginalPriorityAndStrictArtistBoundaryVersionFolding() {
        let cover = Song(
            id: "1", hash: "11111111111111111111111111111111",
            title: "晴天 (DJ版)", artist: "周杰伦", isOriginal: false
        )
        let original = Song(
            id: "2", hash: "22222222222222222222222222222222",
            title: "晴天", artist: "周杰伦", isLossless: true, isOriginal: true
        )
        let live = Song(
            id: "3", hash: "33333333333333333333333333333333",
            title: "晴天 (Live)", artist: "周杰伦", isOriginal: false
        )
        let homonymArtist = Song(
            id: "4", hash: "44444444444444444444444444444444",
            title: "晴天", artist: "周杰", isOriginal: true
        )

        let ranked = KugouSearchAndCatalogRepository.rankSearchSongsOriginalFirst([cover, live, original], keyword: "晴天")
        XCTAssertEqual(ranked.first?.id, "2")

        // O(N) folding: 周杰伦's studio + Live + DJ collapse into 1 group; 周杰 stays strictly separate!
        let groups = KugouSearchAndCatalogRepository.groupSongsByOriginalVersion([cover, original, live, homonymArtist])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].primary.artist, "周杰伦")
        XCTAssertEqual(groups[0].primary.id, "2")
        XCTAssertEqual(groups[0].versions.count, 2)
        XCTAssertEqual(groups[1].primary.artist, "周杰")
        XCTAssertTrue(groups[1].versions.isEmpty)
    }

    func testAudioMatchParsingFalsePositiveGateAndStreamHeaderProbe() throws {
        // 1. Empty object data => 0 candidates (no crash)
        let noMatch = try KugouAudioMatchRepository.parseAudioMatchResponseJson(
            #"{"status":1,"error_code":0,"server_time":18,"pcm_second":"4","data":{}}"#
        )
        XCTAssertTrue(noMatch.candidates.isEmpty)

        // 2. False-positive low-hit candidate filtered out; strong acoustic hit kept with suffix merged
        let hitJson = """
        {
          "status": 1,
          "error_code": 0,
          "server_time": 42,
          "pcm_second": "6",
          "data": [
            {"songname":"噪声误检","singername":"未知","dist":"0.000","FpHit":4,"PeakHit":6,"hit":10},
            {"songname":"七里香","songNameSuffix":"Live","singername":"周杰伦","hash":"abcdef0123456789abcdef0123456789","dist":"0.000","FpHit":32,"PeakHit":28,"hit":60,"timelength_128":299000}
          ]
        }
        """
        let resp = try KugouAudioMatchRepository.parseAudioMatchResponseJson(hitJson)
        XCTAssertEqual(resp.candidates.count, 1)
        XCTAssertEqual(resp.candidates[0].song.title, "七里香 (Live)")
        XCTAssertGreaterThanOrEqual(resp.candidates[0].confidencePercent, 70)

        // 3. RFC 9639 FLAC STREAMINFO 96kHz / 24-bit stereo probe
        var flacHeader = [UInt8](repeating: 0, count: 42)
        flacHeader[0] = 0x66; flacHeader[1] = 0x4C; flacHeader[2] = 0x61; flacHeader[3] = 0x43 // "fLaC"
        flacHeader[4] = 0x00 // STREAMINFO blockType = 0
        // sampleRate = 96000 (0x17700), channels = 2 (stored as 1), bps = 24 (stored as 23 = 0x17)
        let sr = 96_000
        let chMinus1 = 1
        let bpsMinus1 = 23
        flacHeader[18] = UInt8((sr >> 12) & 0xFF)
        flacHeader[19] = UInt8((sr >> 4) & 0xFF)
        flacHeader[20] = UInt8(((sr & 0x0F) << 4) | ((chMinus1 & 0x07) << 1) | ((bpsMinus1 >> 4) & 0x01))
        flacHeader[21] = UInt8((bpsMinus1 & 0x0F) << 4)

        let info = KugouPlaybackResolver.parseStreamHeader(Data(flacHeader))
        XCTAssertEqual(info?.sampleRateHz, 96_000)
        XCTAssertEqual(info?.bitDepth, 24)
        XCTAssertEqual(info?.channels, 2)
        XCTAssertEqual(info?.containerFormat, "FLAC")

        // 4. Verify 70-station curated FM catalog & O(N) comment tree cycle guard
        XCTAssertEqual(KugouRadioCatalog.stations.count, 70)
        XCTAssertEqual(KugouRadioCatalog.groupedSections().count, 8)

        let root = SongComment(id: "root", userId: "1", userName: "楼主", userAvatar: "", content: "好听", timeFormatted: "刚刚")
        let r1 = SongComment(id: "r1", userId: "2", userName: "A", userAvatar: "", content: "同感", timeFormatted: "刚刚", parentId: "r2", replyTargetCommentId: "r2")
        let r2 = SongComment(id: "r2", userId: "3", userName: "B", userAvatar: "", content: "互相引用测试", timeFormatted: "刚刚", parentId: "r1", replyTargetCommentId: "r1")
        let tree = CommentTreeEngine.buildFloorClusterTree(rootComment: root, rawReplies: [r1, r2])
        XCTAssertEqual(tree.totalReplyCountInTree, 2)
        XCTAssertEqual(tree.visualItems.count, 2)
    }
}
