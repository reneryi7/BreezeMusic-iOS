import Foundation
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

    @MainActor
    func testUnpreparedPlayerEngineTransportControlsAreSafeNoOps() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BreezeEngineGuardTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BreezeAudioPlayerEngine(streamCache: StreamDiskCache(cacheDirectory: tempDir))
        engine.play()
        engine.pause()
        engine.stop()
        engine.play()
        XCTAssertFalse(engine.state.isPlaying)
        XCTAssertNil(engine.state.currentSong)
        XCTAssertNil(engine.state.formatInfo)
    }
}
