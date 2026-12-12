import XCTest
@testable import BreezeAudioEngine

final class BreezeAudioEngineTests: XCTestCase {
    func testSFBAudioEngineFormatsAndMasteringAudioUnitInstantiation() throws {
        let extensions = BreezeAudioEngineModule.supportedDecoderExtensions
        XCTAssertTrue(extensions.contains("flac"), "SFBAudioEngine should support FLAC decoding")
        XCTAssertTrue(extensions.contains("mp3"), "SFBAudioEngine should support MP3 decoding")
        XCTAssertTrue(extensions.contains("ape"), "SFBAudioEngine should support APE decoding")
        XCTAssertTrue(extensions.contains("dsf"), "SFBAudioEngine should support DSF decoding")

        let audioUnit = try BreezeAudioEngineModule.makeMasteringAudioUnit()
        XCTAssertEqual(audioUnit.dspAbiVersion, 1)
        XCTAssertTrue(audioUnit.dspBypassed)

        audioUnit.dspBypassed = false
        XCTAssertFalse(audioUnit.dspBypassed)
    }
}
