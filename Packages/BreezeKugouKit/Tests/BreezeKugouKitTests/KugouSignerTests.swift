import XCTest
@testable import BreezeKugouKit

final class KugouSignerTests: XCTestCase {
    func testProtocolConstantsAndDigests() {
        XCTAssertEqual(KugouSigner.appID, 3116)
        XCTAssertEqual(KugouSigner.clientVersion, 11440)
        XCTAssertEqual(KugouSigner.md5("hello"), "5d41402abc4b2a76b9719d911017c592")
        XCTAssertEqual(
            KugouSigner.sha256("hello"),
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        )
    }

    func testAndroidVsWebSignatureSortingSemantics() {
        // Keys sharing prefix "a" vs "a0":
        // Android sorts by key: "a" < "a0" -> "a=9a0=1"
        // Web sorts by "k=v": "a0=1" ('0'=48) < "a=9" ('='=61) -> "a0=1a=9"
        let params = ["a": "9", "a0": "1"]
        let androidSig = KugouSigner.signAndroidParams(params, body: "{\"ok\":1}")
        let expectedAndroid = KugouSigner.md5(
            KugouSigner.androidSalt + "a=9a0=1{\"ok\":1}" + KugouSigner.androidSalt
        )
        XCTAssertEqual(androidSig, expectedAndroid)

        let webSig = KugouSigner.signWebParams(params, body: "")
        let expectedWeb = KugouSigner.md5(
            KugouSigner.webSalt + "a0=1a=9" + KugouSigner.webSalt
        )
        XCTAssertEqual(webSig, expectedWeb)
        XCTAssertNotEqual(androidSig, webSig)
    }

    func testBinaryBodySignatureAndUtilityKeys() {
        let params = ["fpid": "123456", "area_code": "1"]
        let body = Data([0x01, 0x02, 0x03, 0x04])
        let sig = KugouSigner.signatureBytes(params, bodyBytes: body)
        XCTAssertEqual(sig.count, 32)

        let pKey = KugouSigner.paramsKey(clientTime: 1_700_000_000, mid: "12345")
        XCTAssertEqual(
            pKey,
            KugouSigner.md5("3116\(KugouSigner.androidSalt)11440170000000012345")
        )

        let stdKey = KugouSigner.paramsKeyStandard(clientTime: 1_700_000_000, extra: "12345")
        XCTAssertEqual(
            stdKey,
            KugouSigner.md5("1005\(KugouSigner.standardSalt)12029170000000012345")
        )

        let stdSig = KugouSigner.signatureStandard(["b": "2", "a": "1"], body: "{\"k\":1}")
        XCTAssertEqual(
            stdSig,
            KugouSigner.md5("\(KugouSigner.standardSalt)a=1b=2{\"k\":1}\(KugouSigner.standardSalt)")
        )

        let hex16 = "0123456789abcdef0123456789abcdef"
        let decimalMid = KugouSigner.hex32ToDecimalString(hex16)
        XCTAssertEqual(decimalMid, "1512366075204170929049582354406559215")

        let aesCipherHex = try? KugouSigner.aesHex(
            "{\"ok\":true}",
            key: "1234567890abcdef",
            iv: "abcdef1234567890"
        )
        XCTAssertNotNil(aesCipherHex)
        XCTAssertGreaterThan(aesCipherHex?.count ?? 0, 0)

        let cloudKey = KugouSigner.signCloudKey(hash: "ABCDEF0123456789ABCDEF0123456789")
        XCTAssertEqual(cloudKey.count, 32)

        let bssCode = KugouSigner.bssVerifyCode()
        XCTAssertEqual(bssCode, KugouSigner.md5("3116musicclound8ae10344e9738dcb"))

        XCTAssertGreaterThanOrEqual(KugouSigner.hash33("test_qrsig_value"), 0)
    }

    func testAesEncryptDecryptRoundTripModesAndPaddings() throws {
        // 1. Kugou login AES-256-CBC hex round-trip
        let secret = "{\"mobile\":\"13800138000\",\"code\":\"123456\"}"
        let enc = try KugouSigner.encrypt(secret, temporaryKey: "AbCdEfGh12345678")
        XCTAssertEqual(enc.key, "AbCdEfGh12345678")
        let dec = try KugouSigner.decrypt(cipherHex: enc.ciphertext, temporaryKey: enc.key)
        XCTAssertEqual(dec, secret)

        // 2. Cloud playlist / cloud disk binary AES-128-CBC round-trip
        let (pKey, cipherBytes) = try KugouSigner.playlistAesEncryptBytes("{\"page\":1,\"pagesize\":100}")
        XCTAssertEqual(pKey.count, 6)
        let plain = try KugouSigner.playlistAesDecryptBytes(cipherBytes, key: pKey)
        XCTAssertEqual(plain, "{\"page\":1,\"pagesize\":100}")

        // 3. AES-128-CBC ZeroPadding round-trip
        let key16 = Data("0123456789abcdef".utf8)
        let iv16 = Data(KugouSigner.simulateAesIV.utf8)
        let zeroCipher = try KugouSigner.aesEncrypt(Data("breeze".utf8), key: key16, iv: iv16, mode: .cbc, padding: .zero)
        XCTAssertEqual(zeroCipher.count, 16)
        let zeroPlain = try KugouSigner.aesDecrypt(zeroCipher, key: key16, iv: iv16, mode: .cbc, padding: .zero)
        XCTAssertEqual(String(decoding: zeroPlain, as: UTF8.self), "breeze")

        // 4. AES-128-ECB PKCS7 round-trip
        let ecbCipher = try KugouSigner.aesEncrypt(Data("kugou-ecb-test".utf8), key: key16, mode: .ecb, padding: .pkcs7)
        let ecbPlain = try KugouSigner.aesDecrypt(ecbCipher, key: key16, mode: .ecb, padding: .pkcs7)
        XCTAssertEqual(String(decoding: ecbPlain, as: UTF8.self), "kugou-ecb-test")
    }

    func testRsaPublicKeysSpkiParsingAndEncryption() throws {
        // Verify all 3 embedded X.509 SPKI public keys parse cleanly to SecKey
        let liteKey = try KugouSigner.createPublicSecKey(fromBase64DER: KugouSigner.publicKey)
        let stdKey = try KugouSigner.createPublicSecKey(fromBase64DER: KugouSigner.publicKeyStandard)
        let oaepKey = try KugouSigner.createPublicSecKey(fromBase64DER: KugouSigner.publicKeySimulateOAEP)
        XCTAssertEqual(SecKeyGetBlockSize(liteKey), 128) // 1024-bit
        XCTAssertEqual(SecKeyGetBlockSize(stdKey), 128)  // 1024-bit
        XCTAssertEqual(SecKeyGetBlockSize(oaepKey), 256) // 2048-bit

        // Raw textbook RSA (right zero-padded) -> 256 hex chars (128 bytes)
        let rawHex = try KugouSigner.rsaEncryptRaw("{\"key\":\"1234567890abcdef\"}", useStandardKey: false)
        XCTAssertEqual(rawHex.count, 256)

        // PKCS#1 v1.5 RSA -> 256 hex chars
        let pkcs1Hex = try KugouSigner.rsaEncryptPKCS1("{\"aes\":\"abc123\",\"uid\":1,\"token\":\"tok\"}", lite: true)
        XCTAssertEqual(pkcs1Hex.count, 256)

        // OAEP-SHA256 RSA + simulate payload
        let sim = try KugouSigner.generateSimulate("{\"mid\":\"12345\"}")
        XCTAssertFalse(sim.sid.isEmpty)
        XCTAssertFalse(sim.ciphertext.isEmpty)
        XCTAssertNotNil(Data(base64Encoded: sim.sid))
        XCTAssertNotNil(Data(base64Encoded: sim.ciphertext))

        // Lite token obfuscation
        let h5Token = try KugouSigner.rsaNoPadLiteToken("sample_token")
        XCTAssertTrue(h5Token.hasPrefix("h5"))
        XCTAssertEqual(h5Token.count, 2 + 256)
    }
}
