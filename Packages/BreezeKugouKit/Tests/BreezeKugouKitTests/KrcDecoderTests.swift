import XCTest
import BreezeCore
@testable import BreezeKugouKit

final class KrcDecoderTests: XCTestCase {
    func testKrcBinaryEncodeDecodeWordTimingsBilingualAndPhonetic() throws {
        let langJson = """
        {"content":[{"type":1,"lyricContent":[["你好世界"],["微风拂过"]]},{"type":0,"lyricContent":[["ni hao shi jie"],["wei feng fu guo"]]}]}
        """
        let langB64 = Data(langJson.utf8).base64EncodedString()
        let plainKrc = """
        [ti:微风]
        [offset:100]
        [language:\(langB64)]
        [1000,2000]<0,500,0>Hello&nbsp;<500,1500,0>World&apos;s
        [4000,1800]<0,900,0>Breeze <900,900,0>Music
        """

        // Encode -> binary krc1 (XOR + zlib) -> decode via parseAuto(data:)
        let binaryKrc = try KrcDecoder.encodeBinaryKrc(plainKrc)
        XCTAssertEqual(Array(binaryKrc.prefix(4)), KrcDecoder.krcHeader)

        let parsed = KrcDecoder.parseAuto(data: binaryKrc)
        XCTAssertTrue(parsed.isKrc)
        XCTAssertEqual(parsed.lines.count, 2)

        let line0 = parsed.lines[0]
        XCTAssertEqual(line0.startTimeMs, 1100) // 1000 + offset 100
        XCTAssertEqual(line0.durationMs, 2000)
        XCTAssertEqual(line0.text, "Hello World's")
        XCTAssertEqual(line0.words.count, 2)
        XCTAssertEqual(line0.words[0].startTimeMs, 1100)
        XCTAssertEqual(line0.words[1].startTimeMs, 1600)
        XCTAssertEqual(line0.translation, "你好世界")
        XCTAssertEqual(line0.phonetic, "ni hao shi jie")
        XCTAssertTrue(parsed.hasTranslation)
        XCTAssertTrue(parsed.hasPhonetic)

        // Base64 KRC auto-detection
        let b64Parsed = KrcDecoder.parseAuto(text: binaryKrc.base64EncodedString())
        XCTAssertTrue(b64Parsed.isKrc)
        XCTAssertEqual(b64Parsed.lines.count, 2)
        XCTAssertEqual(b64Parsed.lines[1].translation, "微风拂过")
        XCTAssertEqual(b64Parsed.lines[1].phonetic, "wei feng fu guo")
    }

    func testLrcFallbackAndBilingualSameTimestampMerge() {
        let lrc = """
        [00:05.50]First line original
        [00:05.50]第一行译文
        [00:12.00][00:24.50]Chorus repeat
        """
        let parsed = KrcDecoder.parseAuto(text: lrc)
        XCTAssertFalse(parsed.isKrc)
        XCTAssertEqual(parsed.lines.count, 3)
        XCTAssertEqual(parsed.lines[0].startTimeMs, 5500)
        XCTAssertEqual(parsed.lines[0].text, "First line original")
        XCTAssertEqual(parsed.lines[0].translation, "第一行译文")
        XCTAssertEqual(parsed.lines[1].startTimeMs, 12_000)
        XCTAssertEqual(parsed.lines[2].startTimeMs, 24_500)
    }

    func testGb18030LrcFallbackDecoding() {
        let gbEncoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        let lrcText = "[00:01.00]中文编码测试歌词"
        guard let gbData = lrcText.data(using: String.Encoding(rawValue: gbEncoding)) else {
            XCTFail("Failed to encode GB18030 sample")
            return
        }
        let parsed = KrcDecoder.parseAuto(data: gbData)
        XCTAssertEqual(parsed.lines.count, 1)
        XCTAssertEqual(parsed.lines[0].text, "中文编码测试歌词")
    }

    func testDecompressionBombBlockedDeterministically() throws {
        // Compress 256 KB of zeros (compresses to ~300 bytes) and set limit to 32 KB
        let bombPlain = String(repeating: "A", count: 256 * 1024)
        let binaryBomb = try KrcDecoder.encodeBinaryKrc(bombPlain)

        XCTAssertThrowsError(
            try KrcDecoder.decodeBinaryKrc(binaryBomb, maxDecompressedBytes: 32 * 1024)
        ) { error in
            guard let krcErr = error as? KrcDecoderError else {
                XCTFail("Unexpected error type: \(error)")
                return
            }
            XCTAssertEqual(krcErr, .decompressionBombLimitExceeded(32 * 1024))
        }
    }
}
