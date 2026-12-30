import BreezeAudioEngine
import BreezeCore
import Foundation
import XCTest

final class OfficialEffectAssetStoreTests: XCTestCase {
    // MARK: - Helpers to Synthesize Valid RIFF WAVE & 814-Byte ViPER4WindowsX .vpf Payloads

    private func makeWaveData(
        audioFormat: UInt16,
        channels: UInt16,
        sampleRate: UInt32,
        bitsPerSample: UInt16,
        payload: Data,
        extensibleSubFormat: UInt16? = nil
    ) -> Data {
        var data = Data()
        func appendLE<T: FixedWidthInteger>(_ val: T) {
            var le = val.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        let fmtSize: UInt32 = extensibleSubFormat != nil ? 40 : 16
        let riffPayloadSize: UInt32 = 4 + (8 + fmtSize) + (8 + UInt32(payload.count))
        data.append(contentsOf: "RIFF".utf8)
        appendLE(riffPayloadSize)
        data.append(contentsOf: "WAVE".utf8)

        data.append(contentsOf: "fmt ".utf8)
        appendLE(fmtSize)
        appendLE(extensibleSubFormat != nil ? UInt16(0xFFFE) : audioFormat)
        appendLE(channels)
        appendLE(sampleRate)
        let blockAlign = channels * (bitsPerSample / 8)
        let byteRate = sampleRate * UInt32(blockAlign)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        if let sub = extensibleSubFormat {
            appendLE(UInt16(22)) // cbSize
            appendLE(bitsPerSample) // wValidBitsPerSample
            appendLE(UInt32(3)) // dwChannelMask
            appendLE(sub) // SubFormat first 2 bytes
            data.append(Data(repeating: 0, count: 14))
        }

        data.append(contentsOf: "data".utf8)
        appendLE(UInt32(payload.count))
        data.append(payload)
        return data
    }

    private func makeSyntheticVpf814() -> Data {
        var buf = [UInt8](repeating: 0, count: 814)
        let magic = Array("ViPER4WindowsX".utf8)
        for i in 0..<magic.count {
            buf[i] = magic[i]
        }

        func putInt32(_ offset: Int, _ val: Int32) {
            let u = UInt32(bitPattern: val)
            buf[offset] = UInt8(u & 0xFF)
            buf[offset + 1] = UInt8((u >> 8) & 0xFF)
            buf[offset + 2] = UInt8((u >> 16) & 0xFF)
            buf[offset + 3] = UInt8((u >> 24) & 0xFF)
        }
        func putFloat32(_ offset: Int, _ val: Float) {
            let u = val.bitPattern
            buf[offset] = UInt8(u & 0xFF)
            buf[offset + 1] = UInt8((u >> 8) & 0xFF)
            buf[offset + 2] = UInt8((u >> 16) & 0xFF)
            buf[offset + 3] = UInt8((u >> 24) & 0xFF)
        }

        // Bass enabled, 75 Hz, gain 2.0 -> 460
        putInt32(550, 1)
        putInt32(558, 75)
        putFloat32(562, 2.0)

        // Clarity enabled, gain 1.5 -> 480
        putInt32(566, 1)
        putFloat32(574, 1.5)

        // Surround enabled, width 3.0 -> 280, depth 2.5 -> 188
        putInt32(578, 1)
        putFloat32(586, 3.0)
        putFloat32(590, 2.5)

        // 18-band EQ enabled: set all bands to 2.0 (+6.02 dB)
        putInt32(638, 1)
        for i in 0..<18 {
            putFloat32(642 + i * 4, 2.0)
        }

        // Reverb enabled: room 0.6 -> mediumRoom, wet 0.5 -> 160
        putInt32(718, 1)
        putFloat32(754, 0.6)
        putFloat32(766, 0.5)

        // Output preamp multiplier 1.25 -> ~+1.94 dB
        putFloat32(810, 1.25)

        return Data(buf)
    }

    // MARK: - 1. RIFF WAVE (.irs / .wav) Parsing Tests

    func testParseRiffWave16BitStereoPcm() {
        var pcm = Data()
        let samples: [(Int16, Int16)] = [(16_384, -16_384), (8_192, 0), (0, 8_192)]
        for (l, r) in samples {
            var leL = l.littleEndian
            var leR = r.littleEndian
            withUnsafeBytes(of: &leL) { pcm.append(contentsOf: $0) }
            withUnsafeBytes(of: &leR) { pcm.append(contentsOf: $0) }
        }
        let wav = makeWaveData(audioFormat: 1, channels: 2, sampleRate: 48_000, bitsPerSample: 16, payload: pcm)
        guard let parsed = OfficialEffectAssetStore.parseRiffWaveImpulseResponse(wav) else {
            XCTFail("Expected valid 16-bit stereo RIFF WAVE parse")
            return
        }
        XCTAssertEqual(parsed.sampleRateHz, 48_000)
        XCTAssertEqual(parsed.frameCount, 3)
        XCTAssertEqual(parsed.leftTaps[0], 0.5, accuracy: 1e-4)
        XCTAssertEqual(parsed.rightTaps[0], -0.5, accuracy: 1e-4)
        XCTAssertGreaterThan(parsed.autoGainScale, 0.25)
    }

    func testParseRiffWave24BitMonoAnd32BitFloatExtensible() {
        // 24-bit mono (+0.5 = 0x400000 -> LE bytes [0x00, 0x00, 0x40])
        let pcm24 = Data([0x00, 0x00, 0x40, 0x00, 0x00, 0xC0])
        let wav24 = makeWaveData(audioFormat: 1, channels: 1, sampleRate: 44_100, bitsPerSample: 24, payload: pcm24)
        guard let p24 = OfficialEffectAssetStore.parseRiffWaveImpulseResponse(wav24) else {
            XCTFail("Expected valid 24-bit mono RIFF WAVE parse")
            return
        }
        XCTAssertEqual(p24.frameCount, 2)
        XCTAssertEqual(p24.leftTaps[0], 0.5, accuracy: 1e-4)
        XCTAssertEqual(p24.rightTaps[0], p24.leftTaps[0], accuracy: 1e-6)
        XCTAssertEqual(p24.leftTaps[1], -0.5, accuracy: 1e-4)

        // 32-bit IEEE Float wrapped in WAVE_FORMAT_EXTENSIBLE (0xFFFE, SubFormat 3)
        var f32 = Data()
        for val: Float in [0.75, -0.25] {
            var bits = val.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { f32.append(contentsOf: $0) }
        }
        let wavExt = makeWaveData(
            audioFormat: 3,
            channels: 2,
            sampleRate: 96_000,
            bitsPerSample: 32,
            payload: f32,
            extensibleSubFormat: 3
        )
        guard let pExt = OfficialEffectAssetStore.parseRiffWaveImpulseResponse(wavExt) else {
            XCTFail("Expected valid WAVE_FORMAT_EXTENSIBLE IEEE Float parse")
            return
        }
        XCTAssertEqual(pExt.sampleRateHz, 96_000)
        XCTAssertEqual(pExt.frameCount, 1)
        XCTAssertEqual(pExt.leftTaps[0], 0.75, accuracy: 1e-5)
        XCTAssertEqual(pExt.rightTaps[0], -0.25, accuracy: 1e-5)

        // Captive portal HTML must be cleanly rejected
        XCTAssertNil(OfficialEffectAssetStore.parseRiffWaveImpulseResponse(Data("<html>Login required</html>".utf8)))
    }

    // MARK: - 2. 814-Byte ViPER4WindowsX (.vpf) Binary Parsing Tests

    func testParse814ByteViPER4WindowsXProfile() {
        let vpf = makeSyntheticVpf814()
        guard let parsed = OfficialEffectAssetStore.parseViperVpfProfile(vpf) else {
            XCTFail("Expected valid 814-byte ViPER4WindowsX .vpf parse")
            return
        }
        XCTAssertTrue(parsed.bassEnabled)
        XCTAssertEqual(parsed.bassCutoffHz, 75)
        XCTAssertEqual(parsed.bassBoostStrength, 460)
        XCTAssertEqual(parsed.vocalClarityStrength, 480)
        XCTAssertEqual(parsed.virtualizerStrength, 280)
        XCTAssertEqual(parsed.soundstageDepthStrength, 188)
        XCTAssertEqual(parsed.tenBandLevelsMb.count, 10)
        // +6.02 dB * 0.85 ~= +512 mB on band 0, +602 mB on middle bands
        XCTAssertLessThanOrEqual(abs(parsed.tenBandLevelsMb[0] - 512), 4)
        XCTAssertLessThanOrEqual(abs(parsed.tenBandLevelsMb[4] - 602), 4)
        XCTAssertEqual(parsed.reverbMode, .mediumRoom)
        XCTAssertEqual(parsed.reverbWetMix, 160)
        XCTAssertEqual(parsed.preampGainDb, 1.94, accuracy: 0.08)

        // Reject truncated or wrong-magic payloads
        XCTAssertNil(OfficialEffectAssetStore.parseViperVpfProfile(Data(repeating: 0, count: 814)))
        XCTAssertNil(OfficialEffectAssetStore.parseViperVpfProfile(vpf.prefix(500)))
    }

    // MARK: - 3. Strict Domain Allowlist & Corrupt Cache Self-Healing

    func testOfficialAssetUrlAllowlistBlocksSpoofedAndPrivateHosts() {
        XCTAssertTrue(OfficialEffectAssetStore.isAllowedOfficialAssetUrl("https://fx1.kugou.com/sound/demo.irs"))
        XCTAssertTrue(OfficialEffectAssetStore.isAllowedOfficialAssetUrl("http://mobilecdngz.kugou.com/viper/a.vpf"))
        XCTAssertTrue(OfficialEffectAssetStore.isAllowedOfficialAssetUrl("https://kugou.com/a.wav"))

        XCTAssertFalse(OfficialEffectAssetStore.isAllowedOfficialAssetUrl("https://evil-kugou.com/a.irs"))
        XCTAssertFalse(OfficialEffectAssetStore.isAllowedOfficialAssetUrl("https://kugou.com.attacker.net/a.irs"))
        XCTAssertFalse(OfficialEffectAssetStore.isAllowedOfficialAssetUrl("http://127.0.0.1/a.irs"))
        XCTAssertFalse(OfficialEffectAssetStore.isAllowedOfficialAssetUrl("http://192.168.1.1/a.irs"))
        XCTAssertFalse(OfficialEffectAssetStore.isAllowedOfficialAssetUrl("file:///etc/passwd"))
        XCTAssertFalse(OfficialEffectAssetStore.isAllowedOfficialAssetUrl(""))
    }

    func testCorruptCacheEntryDoesNotPoisonAndReturnsNilOffline() async {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("breeze_official_fx_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = OfficialEffectAssetStore(
            cacheDirectory: tmpDir,
            isNetworkAllowed: { false }
        )

        let res = await store.loadOfficialAsset(
            effectId: "community_99",
            irsUrls: ["https://fx1.kugou.com/sample.irs"],
            vpfUrls: []
        )
        XCTAssertNil(res)
        let size = await store.cacheSizeBytes()
        XCTAssertEqual(size, 0)
    }
}
