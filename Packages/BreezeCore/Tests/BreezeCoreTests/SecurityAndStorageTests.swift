import XCTest
import Security
@testable import BreezeCore

final class SecurityAndStorageTests: XCTestCase {
    // MARK: - SecurityGuards Domain & SSRF Blocking

    func testDomainSuffixBoundaryBlocksSpoofedHosts() {
        XCTAssertTrue(SecurityGuards.matchesDomainOrSubdomain(host: "kugou.com", rootDomain: "kugou.com"))
        XCTAssertTrue(SecurityGuards.matchesDomainOrSubdomain(host: "m.kugou.com", rootDomain: "kugou.com"))
        XCTAssertTrue(SecurityGuards.matchesDomainOrSubdomain(host: "GATEWAY.KUGOU.COM.", rootDomain: "kugou.com"))

        // Spoofed prefix domains MUST be rejected
        XCTAssertFalse(SecurityGuards.matchesDomainOrSubdomain(host: "evil-kugou.com", rootDomain: "kugou.com"))
        XCTAssertFalse(SecurityGuards.matchesDomainOrSubdomain(host: "notkugou.com", rootDomain: "kugou.com"))
        XCTAssertFalse(SecurityGuards.matchesDomainOrSubdomain(host: "kugou.com.evil.net", rootDomain: "kugou.com"))
    }

    func testDisallowedNonPublicHostBlocksPrivateLoopbackReservedAndObfuscatedIPs() {
        let blockedHosts = [
            "",
            "localhost",
            "api.localhost",
            "nas.local",
            "metadata.internal",
            "router.home.arpa",
            "intranet",
            "127.0.0.1",
            "10.0.0.1",
            "172.16.0.1",
            "172.31.255.254",
            "192.168.1.1",
            "169.254.169.254",
            "100.64.0.1",
            "0.0.0.0",
            "224.0.0.1",
            "240.0.0.1",
            "0x7f.1",
            "0177.0.0.1",
            "2130706433",
            "::1",
            "[::1]",
            "::",
            "fe80::1",
            "fe80::1%en0",
            "fc00::1",
            "fd12:3456:789a::1",
            "::ffff:127.0.0.1",
            "::ffff:192.168.0.10",
            "64:ff9b::10.0.0.1",
            "2002:c0a8:0101::1",
            "2001:db8::1",
            "100::1"
        ]
        for host in blockedHosts {
            XCTAssertTrue(
                SecurityGuards.isDisallowedNonPublicHost(host),
                "Expected non-public/SSRF host to be blocked: \(host)"
            )
        }

        let allowedHosts = [
            "gateway.kugou.com",
            "m.kugou.com",
            "github.com",
            "8.8.8.8",
            "1.1.1.1",
            "2606:4700:4700::1111"
        ]
        for host in allowedHosts {
            XCTAssertFalse(
                SecurityGuards.isDisallowedNonPublicHost(host),
                "Expected public host to be allowed: \(host)"
            )
        }
    }

    func testUrlAllowlistsAndConstantTimeCompare() {
        XCTAssertTrue(SecurityGuards.isTrustedKugouShareUrl("https://m.kugou.com/share/123"))
        XCTAssertFalse(SecurityGuards.isTrustedKugouShareUrl("https://evil-kugou.com/share/123"))
        XCTAssertFalse(SecurityGuards.isSafeExternalMediaUrl("http://127.0.0.1/secret.flac"))
        XCTAssertTrue(SecurityGuards.isSafeExternalMediaUrl("http://127.0.0.1/test.flac", allowLoopbackForTest: true))
        XCTAssertTrue(SecurityGuards.isSafeQQOAuthUrl("https://ssl.ptlogin2.qq.com/ptqrshow"))
        XCTAssertFalse(SecurityGuards.isSafeQQOAuthUrl("http://ssl.ptlogin2.qq.com/ptqrshow"))
        XCTAssertFalse(SecurityGuards.isSafeQQOAuthUrl("https://evil-qq.com/ptqrshow"))

        let pinned = SecurityGuards.sanitizeUpdateDownloadUrl(
            candidateUrl: "https://evil.example.com/reneryi7/BreezeMusic-iOS/releases/download/v2.0.0/app.ipa",
            normalizedTag: "v2.0.0"
        )
        XCTAssertEqual(pinned, "https://github.com/reneryi7/BreezeMusic-iOS/releases/tag/v2.0.0")

        XCTAssertTrue(SecurityGuards.constantTimeEquals("secret_token_1234", "secret_token_1234"))
        XCTAssertFalse(SecurityGuards.constantTimeEquals("secret_token_1234", "secret_token_1235"))
        XCTAssertFalse(SecurityGuards.constantTimeEquals("short", "longer_token"))
        XCTAssertFalse(SecurityGuards.constantTimeEquals("", ""))
    }

    // MARK: - Image Header Validation & Decompression Bomb Rejection

    func testImagePayloadValidationAcceptsValidPngAndRejectsBombOrMaliciousHeader() {
        // Minimal valid 24-byte PNG header with 1000x1000 dimensions
        let validPngBytes: [UInt8] = [
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x03, 0xE8, // width = 1000
            0x00, 0x00, 0x03, 0xE8  // height = 1000
        ]
        let validPng = Data(validPngBytes)
        let dims = SecurityGuards.peekImageDimensions(validPng)
        XCTAssertEqual(dims?.width, 1000)
        XCTAssertEqual(dims?.height, 1000)
        XCTAssertTrue(SecurityGuards.isSafeImagePayload(validPng))

        // Decompression bomb PNG claiming 20000 x 20000 (400 MP)
        let bombPngBytes: [UInt8] = [
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x4E, 0x20, // width = 20000
            0x00, 0x00, 0x4E, 0x20  // height = 20000
        ]
        XCTAssertFalse(SecurityGuards.isSafeImagePayload(Data(bombPngBytes)))

        // Extreme UInt32.max x UInt32.max PNG header must be rejected cleanly without integer overflow traps
        let extremePngBytes: [UInt8] = [
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0xFF, 0xFF, 0xFF, 0xFF,
            0xFF, 0xFF, 0xFF, 0xFF
        ]
        XCTAssertFalse(SecurityGuards.isSafeImagePayload(Data(extremePngBytes)))

        // Non-image HTML payload disguised as cover image
        let htmlPayload = Data("<html><body>not an image</body></html>".utf8)
        XCTAssertFalse(SecurityGuards.isSafeImagePayload(htmlPayload))
    }

    // MARK: - AtomicFileStore Write, Read & Corrupt Quarantine

    func testAtomicFileStoreRoundTripAndCorruptJsonQuarantine() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("BreezeCoreAtomicTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = AtomicFileStore(baseDirectory: tempRoot, excludeFromBackup: true, maxCorruptBackups: 2)
        let song = Song(id: "atomic_1", title: "晴天.mp3", artist: "周杰伦")

        try store.writeCodable(song, toRelativePath: "state/last_song.json")
        XCTAssertTrue(store.exists(relativePath: "state/last_song.json"))

        let loaded = store.readCodable(Song.self, fromRelativePath: "state/last_song.json") { $0.sanitized() }
        XCTAssertEqual(loaded?.id, "atomic_1")
        XCTAssertEqual(loaded?.title, "晴天")

        // Path traversal must be blocked
        XCTAssertThrowsError(try store.fileURL(forRelativePath: "../escape.json"))

        // Write corrupt JSON directly and verify automatic quarantine to `.corrupt.<ts>.bak`
        let targetURL = try store.fileURL(forRelativePath: "state/last_song.json")
        try Data("{corrupt_json".utf8).write(to: targetURL)

        let decodedAfterCorruption = store.readCodable(Song.self, fromRelativePath: "state/last_song.json")
        XCTAssertNil(decodedAfterCorruption)
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetURL.path))

        let stateDir = targetURL.deletingLastPathComponent()
        let contents = try FileManager.default.contentsOfDirectory(atPath: stateDir.path)
        let corruptBackups = contents.filter { $0.hasPrefix("last_song.json.corrupt.") && $0.hasSuffix(".bak") }
        XCTAssertEqual(corruptBackups.count, 1)
    }

    // MARK: - KeychainStore Fail-Safe & DeviceIdentityProvider

    func testKeychainStoreFailSafePreservesRecordOnTransientFailure() throws {
        let backend = InMemoryKeychainBackend()
        let store = KeychainStore(service: "com.concept.music.ios.test", backend: backend)
        let session = KugouSession(userId: "10001", token: "tok_secret_value")
        try store.writeCodable(session, forKey: "session_10001")

        // Simulate transient Keychain lock error (errSecInteractionNotAllowed)
        backend.setInjectedReadError(errSecInteractionNotAllowed)
        let transientOutcome = store.readCodableFailSafe(
            KugouSession.self,
            forKey: "session_10001",
            deleteIfPermanentlyCorrupt: true
        )
        if case .transientFailure(let status) = transientOutcome {
            XCTAssertEqual(status, errSecInteractionNotAllowed)
        } else {
            XCTFail("Expected transientFailure outcome")
        }

        // Clear fault injection and verify persisted session was NEVER deleted
        backend.setInjectedReadError(nil)
        let recovered = store.readCodableFailSafe(KugouSession.self, forKey: "session_10001")
        if case .found(let restored) = recovered {
            XCTAssertEqual(restored, session)
        } else {
            XCTFail("Expected session to survive transient Keychain error")
        }
    }

    func testDeviceIdentityProviderSeparatesIPhoneAndIPadScopesAndComputesExactMid() {
        let iphoneIdentity = DeviceIdentityProvider.makeDeviceIdentity(machineIdentifier: "iPhone17,2")
        XCTAssertEqual(iphoneIdentity.flavor, "iphone")
        XCTAssertEqual(iphoneIdentity.model, "iPhone 16 Pro Max")
        XCTAssertTrue(iphoneIdentity.dev.hasPrefix("IP"))
        XCTAssertEqual(iphoneIdentity.dev.count, 10)
        XCTAssertEqual(iphoneIdentity.guid.count, 32)

        let ipadIdentity = DeviceIdentityProvider.makeDeviceIdentity(machineIdentifier: "iPad16,3")
        XCTAssertEqual(ipadIdentity.flavor, "ipad")
        XCTAssertEqual(ipadIdentity.model, "iPad Pro 11-inch (M4)")
        XCTAssertTrue(ipadIdentity.dev.hasPrefix("PD"))
        XCTAssertEqual(ipadIdentity.dev.count, 10)

        // Verify hex -> unsigned decimal matches exact BigInteger(hex, 16)
        XCTAssertEqual(DeviceIdentityProvider.hexToUnsignedDecimalString("ff"), "255")
        XCTAssertEqual(
            DeviceIdentityProvider.hexToUnsignedDecimalString("ffffffffffffffffffffffffffffffff"),
            "340282366920938463463374607431768211455"
        )
    }
}
