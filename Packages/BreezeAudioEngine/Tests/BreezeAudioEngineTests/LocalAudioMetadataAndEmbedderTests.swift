import BreezeCore
import CoreFoundation
import Foundation
import XCTest
@testable import BreezeAudioEngine

final class LocalAudioMetadataAndEmbedderTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BreezeLocalAudioTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // Minimal valid 1x1 RGB PNG (67 bytes) passing SecurityGuards.isSafeImagePayload
    private func makeMinimalValidPng() -> Data {
        Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
            0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
            0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
            0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
            0x44, 0xAE, 0x42, 0x60, 0x82
        ])
    }

    // MARK: - FLAC Parse & Embed Roundtrip

    func testFlacParseAndAtomicEmbedRoundtrip() throws {
        let flacURL = tempDir.appendingPathComponent("hi_res_sample.flac")
        let audioSentinel = Data([0xFF, 0xF8, 0x69, 0x04, 0xAA, 0xBB, 0xCC, 0xDD])
        let rawFlac = buildMinimalFlac(
            sampleRate: 96_000,
            bitDepth: 24,
            totalSamples: 96_000 * 180,
            audioFrames: audioSentinel
        )
        try rawFlac.write(to: flacURL)

        let initial = LocalAudioMetadataParser.parseSync(url: flacURL)
        XCTAssertEqual(initial.format, "FLAC")
        XCTAssertEqual(initial.sampleRateHz, 96_000)
        XCTAssertEqual(initial.bitDepth, 24)
        XCTAssertEqual(initial.qualityTier, .hiRes)
        XCTAssertEqual(initial.durationMs, 180_000)

        let png = makeMinimalValidPng()
        let lyric = "[00:01.00]微风吹过海面\n[00:05.50]无损母带测试"
        let embedOk = AudioMetadataEmbedder.embedMetadata(
            into: flacURL,
            metadata: AudioTagMetadata(
                title: "海风物语",
                artist: "陈微风",
                album: "微风精选",
                publishDate: "2026-05-01",
                songHash: "HASHFLAC01",
                qualityLabel: "Hi-Res",
                coverBytes: png,
                coverMimeType: "image/png",
                lrcText: lyric
            )
        )
        XCTAssertTrue(embedOk)

        let roundtripped = LocalAudioMetadataParser.parseSync(url: flacURL)
        XCTAssertEqual(roundtripped.title, "海风物语")
        XCTAssertEqual(roundtripped.artist, "陈微风")
        XCTAssertEqual(roundtripped.album, "微风精选")
        XCTAssertEqual(roundtripped.year, "2026")
        XCTAssertEqual(roundtripped.sampleRateHz, 96_000)
        XCTAssertEqual(roundtripped.bitDepth, 24)
        XCTAssertEqual(roundtripped.qualityTier, .hiRes)
        XCTAssertEqual(roundtripped.embeddedLyric, lyric)
        XCTAssertEqual(roundtripped.coverBytes, png)

        // Ensure trailing raw FLAC audio frames were preserved intact
        let finalBytes = try Data(contentsOf: flacURL)
        XCTAssertTrue(finalBytes.suffix(audioSentinel.count) == audioSentinel)
    }

    // MARK: - WAV Parse (24-bit Hi-Res + LIST INFO)

    func testWavParseExtractsHiResSpecAndListInfo() {
        let wavData = buildMinimalWav(
            sampleRate: 48_000,
            channels: 2,
            bitDepth: 24,
            dataByteCount: 48_000 * 2 * 3 * 10, // 10 seconds
            title: "晴日序曲",
            artist: "林澈"
        )
        let parsed = LocalAudioMetadataParser.parse(data: wavData, fileName: "demo.wav")
        XCTAssertEqual(parsed.format, "WAV")
        XCTAssertEqual(parsed.sampleRateHz, 48_000)
        XCTAssertEqual(parsed.bitDepth, 24)
        XCTAssertEqual(parsed.qualityTier, .hiRes)
        XCTAssertEqual(parsed.durationMs, 10_000)
        XCTAssertEqual(parsed.title, "晴日序曲")
        XCTAssertEqual(parsed.artist, "林澈")
    }

    // MARK: - MP3 GB18030 Mojibake-Free Decoding + Xing VBR + ID3v2.3 Embed Roundtrip

    func testMp3Gb18030TagsAndXingVbrAndEmbedRoundtrip() throws {
        let mp3URL = tempDir.appendingPathComponent("gb18030_vbr.mp3")
        let rawMp3 = buildMp3WithGb18030Id3AndXing(
            title: "夜空中最亮的星",
            artist: "逃跑计划",
            xingFrameCount: 4_000 // 4000 * 1152 / 44100 ≈ 104,489 ms
        )
        try rawMp3.write(to: mp3URL)

        let parsed = LocalAudioMetadataParser.parseSync(url: mp3URL)
        XCTAssertEqual(parsed.format, "MP3")
        XCTAssertEqual(parsed.title, "夜空中最亮的星", "Legacy GB18030 ID3v2 ISO-8859-1 bytes must decode cleanly without mojibake")
        XCTAssertEqual(parsed.artist, "逃跑计划")
        XCTAssertEqual(parsed.sampleRateHz, 44_100)
        XCTAssertEqual(parsed.durationMs, (4_000 * 1_152 * 1_000) / 44_100)

        // Now embed UTF-16LE tags + PNG cover + USLT lyric atomically
        let png = makeMinimalValidPng()
        let lyric = "[00:12.34]每当我找不到存在的意义"
        let ok = AudioMetadataEmbedder.embedMetadata(
            into: mp3URL,
            metadata: AudioTagMetadata(
                title: "夜空中最亮的星 (Remastered)",
                artist: "逃跑计划",
                album: "世界",
                publishDate: "2011",
                coverBytes: png,
                coverMimeType: "image/png",
                lrcText: lyric
            )
        )
        XCTAssertTrue(ok)

        let afterEmbed = LocalAudioMetadataParser.parseSync(url: mp3URL)
        XCTAssertEqual(afterEmbed.title, "夜空中最亮的星 (Remastered)")
        XCTAssertEqual(afterEmbed.album, "世界")
        XCTAssertEqual(afterEmbed.year, "2011")
        XCTAssertEqual(afterEmbed.embeddedLyric, lyric)
        XCTAssertEqual(afterEmbed.coverBytes, png)
        XCTAssertEqual(afterEmbed.sampleRateHz, 44_100)
        XCTAssertEqual(afterEmbed.durationMs, (4_000 * 1_152 * 1_000) / 44_100)
    }

    // MARK: - M4A / ALAC Parse + Embed Roundtrip + `stco` Chunk Offset Verification

    func testM4aAlacDistinctionAndEmbedAdjustsStcoOffsets() throws {
        let m4aURL = tempDir.appendingPathComponent("alac_master.m4a")
        let mdatPayload = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x02, 0x03, 0x04])
        let (rawM4a, initialMdatOffset) = buildMinimalAlacM4a(
            sampleRate: 96_000,
            bitDepth: 24,
            durationSeconds: 120,
            mdatPayload: mdatPayload
        )
        try rawM4a.write(to: m4aURL)

        let initial = LocalAudioMetadataParser.parseSync(url: m4aURL)
        XCTAssertEqual(initial.format, "ALAC")
        XCTAssertEqual(initial.sampleRateHz, 96_000)
        XCTAssertEqual(initial.bitDepth, 24)
        XCTAssertEqual(initial.qualityTier, .hiRes)
        XCTAssertEqual(initial.durationMs, 120_000)

        let png = makeMinimalValidPng()
        let lyric = "[00:00.50]Apple Lossless 测试"
        let ok = AudioMetadataEmbedder.embedMetadata(
            into: m4aURL,
            metadata: AudioTagMetadata(
                title: "风起之时",
                artist: "久石让",
                album: "起风了",
                publishDate: "2013",
                coverBytes: png,
                coverMimeType: "image/png",
                lrcText: lyric
            )
        )
        XCTAssertTrue(ok)

        let embedded = LocalAudioMetadataParser.parseSync(url: m4aURL)
        XCTAssertEqual(embedded.format, "ALAC")
        XCTAssertEqual(embedded.title, "风起之时")
        XCTAssertEqual(embedded.artist, "久石让")
        XCTAssertEqual(embedded.album, "起风了")
        XCTAssertEqual(embedded.year, "2013")
        XCTAssertEqual(embedded.embeddedLyric, lyric)
        XCTAssertEqual(embedded.coverBytes, png)

        // Verify `stco` chunk offset shifted precisely by `delta = newFileSize - oldFileSize`
        let newBytes = try Data(contentsOf: m4aURL)
        let delta = newBytes.count - rawM4a.count
        XCTAssertGreaterThan(delta, 0)
        let expectedNewChunkOffset = UInt32(initialMdatOffset + 8 + delta)
        let extractedStcoOffset = try XCTUnwrap(findFirstStcoEntry(in: newBytes))
        XCTAssertEqual(extractedStcoOffset, expectedNewChunkOffset, "stco chunk offset must shift by moov size delta")
        let actualPayloadAtOffset = newBytes[Int(extractedStcoOffset) ..< (Int(extractedStcoOffset) + mdatPayload.count)]
        XCTAssertEqual(Data(actualPayloadAtOffset), mdatPayload)
    }

    // MARK: - LRC Parsing & Default Compliance Gate Verification

    func testBilingualLrcParsingAndDownloadDefaultComplianceGate() async {
        let lrc = """
        [ti:测试曲]
        [00:01.20]Hello Breeze
        [00:01.20]你好微风
        [00:05.50][00:15.50]Chorus Line
        """
        let parsed = LocalMusicLibraryService.parseLrcText(lrc)
        XCTAssertEqual(parsed.lines.count, 3)
        XCTAssertEqual(parsed.lines[0].startTimeMs, 1_200)
        XCTAssertEqual(parsed.lines[0].text, "Hello Breeze")
        XCTAssertEqual(parsed.lines[0].translation, "你好微风")
        XCTAssertEqual(parsed.lines[1].startTimeMs, 5_500)
        XCTAssertEqual(parsed.lines[2].startTimeMs, 15_500)

        // Verify MusicDownloadService defaults to permission denied (compliance boundary)
        let store = AtomicFileStore(baseDirectory: tempDir.appendingPathComponent("dl_store", isDirectory: true))
        let service = MusicDownloadService(
            dependencies: MusicDownloadDependencies(
                resolveStream: { song, q in
                    ResolvedDownloadStream(url: "https://example.com/a.flac", actualQuality: q, enrichedSong: song)
                }
            ),
            store: store,
            documentsRootURL: tempDir
        )
        let song = Song(id: "s1", hash: "H1", title: "Test", artist: "Artist")
        let result = await service.enqueueDownload(song: song, quality: .hiRes)
        if case .permissionDenied = result {
            // Expected: musicDownloadAndLyricSave is disabled by default
        } else {
            XCTFail("Expected download enqueue to be denied by default compliance gate, got \(result)")
        }
    }

    // MARK: - ReplayGain Parsing (FLAC Vorbis Comment & MP3 ID3 TXXX)

    func testReplayGainTagParsingForFlacAndId3Txxx() {
        // 1. FLAC with VORBIS_COMMENT REPLAYGAIN_TRACK_GAIN=-7.25 dB
        var vc = Data()
        let vendor = Data("breeze".utf8)
        appendLE32(&vc, UInt32(vendor.count))
        vc.append(vendor)
        let comments = ["TITLE=RG Flac", "REPLAYGAIN_TRACK_GAIN=-7.25 dB"]
        appendLE32(&vc, UInt32(comments.count))
        for c in comments {
            let b = Data(c.utf8)
            appendLE32(&vc, UInt32(b.count))
            vc.append(b)
        }

        var flac = Data("fLaC".utf8)
        // Non-last STREAMINFO (type 0, length 34)
        flac.append(contentsOf: [0x00, 0x00, 0x00, 34])
        var info = [UInt8](repeating: 0, count: 34)
        let packed: UInt64 = (UInt64(44_100) << 44) | (UInt64(1) << 41) | (UInt64(15) << 36) | UInt64(44_100 * 60)
        for i in 0 ..< 8 {
            info[10 + i] = UInt8((packed >> UInt64((7 - i) * 8)) & 0xFF)
        }
        flac.append(contentsOf: info)
        // Last VORBIS_COMMENT block (type 4, isLast = 0x84)
        let vcLen = UInt32(vc.count)
        flac.append(contentsOf: [
            0x84,
            UInt8((vcLen >> 16) & 0xFF),
            UInt8((vcLen >> 8) & 0xFF),
            UInt8(vcLen & 0xFF)
        ])
        flac.append(vc)
        flac.append(Data([0xFF, 0xF8, 0x69, 0x04]))

        let parsedFlac = LocalAudioMetadataParser.parse(data: flac, fileName: "rg.flac")
        XCTAssertEqual(parsedFlac.title, "RG Flac")
        XCTAssertNotNil(parsedFlac.replayGainDb)
        XCTAssertEqual(parsedFlac.replayGainDb ?? 0, -7.25, accuracy: 0.01)

        // 2. MP3 with ID3v2.3 TXXX replaygain_track_gain = +1.50 dB
        var txxxBody = Data([0x03]) // UTF-8
        txxxBody.append(Data("replaygain_track_gain".utf8))
        txxxBody.append(0x00)
        txxxBody.append(Data("+1.50 dB".utf8))
        var txxxFrame = Data("TXXX".utf8)
        appendBE32(&txxxFrame, UInt32(txxxBody.count))
        txxxFrame.append(contentsOf: [0, 0])
        txxxFrame.append(txxxBody)

        var mp3 = Data("ID3".utf8)
        mp3.append(contentsOf: [0x03, 0x00, 0x00])
        let sz = UInt32(txxxFrame.count)
        mp3.append(contentsOf: [
            UInt8((sz >> 21) & 0x7F),
            UInt8((sz >> 14) & 0x7F),
            UInt8((sz >> 7) & 0x7F),
            UInt8(sz & 0x7F)
        ])
        mp3.append(txxxFrame)
        mp3.append(contentsOf: [0xFF, 0xFB, 0x90, 0x00])
        mp3.append(Data(repeating: 0, count: 128))

        let parsedMp3 = LocalAudioMetadataParser.parse(data: mp3, fileName: "rg.mp3")
        XCTAssertNotNil(parsedMp3.replayGainDb)
        XCTAssertEqual(parsedMp3.replayGainDb ?? 0, 1.50, accuracy: 0.01)
    }

    // MARK: - Binary Fixture Builders

    private func buildMinimalFlac(sampleRate: Int, bitDepth: Int, totalSamples: Int64, audioFrames: Data) -> Data {
        var out = Data("fLaC".utf8)
        // STREAMINFO block (type 0, isLast = true -> 0x80, length = 34)
        out.append(contentsOf: [0x80, 0x00, 0x00, 34])
        var info = [UInt8](repeating: 0, count: 34)
        // Bytes 10..17 pack: sampleRate(20b) | channels-1(3b) | bps-1(5b) | totalSamples(36b)
        let channelsMinus1: UInt64 = 1 // stereo
        let bpsMinus1: UInt64 = UInt64(bitDepth - 1)
        let packed: UInt64 = (UInt64(sampleRate) << 44)
            | (channelsMinus1 << 41)
            | (bpsMinus1 << 36)
            | (UInt64(totalSamples) & 0x0F_FFFF_FFFF)
        for i in 0 ..< 8 {
            info[10 + i] = UInt8((packed >> UInt64((7 - i) * 8)) & 0xFF)
        }
        out.append(contentsOf: info)
        out.append(audioFrames)
        return out
    }

    private func buildMinimalWav(
        sampleRate: Int,
        channels: Int,
        bitDepth: Int,
        dataByteCount: Int,
        title: String,
        artist: String
    ) -> Data {
        let blockAlign = channels * (bitDepth / 8)
        let byteRate = sampleRate * blockAlign

        var fmt = Data()
        appendLE16(&fmt, 1) // PCM
        appendLE16(&fmt, UInt16(channels))
        appendLE32(&fmt, UInt32(sampleRate))
        appendLE32(&fmt, UInt32(byteRate))
        appendLE16(&fmt, UInt16(blockAlign))
        appendLE16(&fmt, UInt16(bitDepth))

        var infoBody = Data("INFO".utf8)
        for (tag, val) in [("INAM", title), ("IART", artist)] {
            var bytes = Data(val.utf8)
            bytes.append(0)
            infoBody.append(Data(tag.utf8))
            appendLE32(&infoBody, UInt32(bytes.count))
            infoBody.append(bytes)
            if bytes.count & 1 == 1 { infoBody.append(0) }
        }

        // Write `LIST` before `data` so fixture stays compact while still storing declared `dataByteCount`
        var waveBody = Data("WAVE".utf8)
        waveBody.append(Data("fmt ".utf8))
        appendLE32(&waveBody, UInt32(fmt.count))
        waveBody.append(fmt)
        waveBody.append(Data("LIST".utf8))
        appendLE32(&waveBody, UInt32(infoBody.count))
        waveBody.append(infoBody)
        waveBody.append(Data("data".utf8))
        appendLE32(&waveBody, UInt32(dataByteCount))
        waveBody.append(Data(repeating: 0, count: 64))

        var riff = Data("RIFF".utf8)
        appendLE32(&riff, UInt32(waveBody.count))
        riff.append(waveBody)
        return riff
    }

    private func buildMp3WithGb18030Id3AndXing(title: String, artist: String, xingFrameCount: UInt32) -> Data {
        let gbEncoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        let titleGb = (title as NSString).data(using: gbEncoding) ?? Data()
        let artistGb = (artist as NSString).data(using: gbEncoding) ?? Data()

        func makeGbFrame(id: String, payload: Data) -> Data {
            var body = Data([0x00]) // encoding 0 (ISO-8859-1 slot carrying GB18030 bytes)
            body.append(payload)
            var frame = Data(id.utf8)
            appendBE32(&frame, UInt32(body.count))
            frame.append(contentsOf: [0, 0])
            frame.append(body)
            return frame
        }

        var frames = Data()
        frames.append(makeGbFrame(id: "TIT2", payload: titleGb))
        frames.append(makeGbFrame(id: "TPE1", payload: artistGb))

        var out = Data("ID3".utf8)
        out.append(contentsOf: [0x03, 0x00, 0x00])
        let sz = UInt32(frames.count)
        out.append(contentsOf: [
            UInt8((sz >> 21) & 0x7F),
            UInt8((sz >> 14) & 0x7F),
            UInt8((sz >> 7) & 0x7F),
            UInt8(sz & 0x7F)
        ])
        out.append(frames)

        // MPEG1 Layer III, 128 kbps (idx 9), 44100 Hz (idx 0), Stereo (mode 0 -> sideInfoSize = 32)
        out.append(contentsOf: [0xFF, 0xFB, 0x90, 0x00])
        out.append(Data(repeating: 0, count: 32))
        out.append(Data("Xing".utf8))
        appendBE32(&out, 0x01) // frames flag
        appendBE32(&out, xingFrameCount)
        out.append(Data(repeating: 0, count: 128))
        return out
    }

    private func buildMinimalAlacM4a(
        sampleRate: UInt32,
        bitDepth: UInt8,
        durationSeconds: UInt32,
        mdatPayload: Data
    ) -> (data: Data, initialMdatOffset: Int) {
        func box(_ type: String, _ body: Data) -> Data {
            var b = Data()
            appendBE32(&b, UInt32(8 + body.count))
            b.append(Data(type.utf8))
            b.append(body)
            return b
        }

        // `ftyp`
        var ftypBody = Data("M4A ".utf8)
        appendBE32(&ftypBody, 0)
        ftypBody.append(Data("M4A isom".utf8))
        let ftyp = box("ftyp", ftypBody)

        // `mvhd` v0 (timescale = 1000, duration = durationSeconds * 1000)
        var mvhdBody = Data(repeating: 0, count: 100)
        writeBE32(&mvhdBody, at: 12, 1000)
        writeBE32(&mvhdBody, at: 16, durationSeconds * 1000)
        let mvhd = box("mvhd", mvhdBody)

        // `alac` ALACSpecificConfig child box (8 hdr + 4 fullbox + 24 config)
        var alacCfgBody = Data(repeating: 0, count: 28) // 4 version/flags + 24 config
        alacCfgBody[4 + 5] = bitDepth
        writeBE32(&alacCfgBody, at: 4 + 20, sampleRate)
        let alacCfgBox = box("alac", alacCfgBody)

        // `alac` AudioSampleEntry (28 bytes body + nested `alac` config box -> 36 bytes header total)
        var sampleEntryBody = Data(repeating: 0, count: 28)
        sampleEntryBody[18] = 0
        sampleEntryBody[19] = bitDepth
        sampleEntryBody[24] = UInt8((min(sampleRate, 65535) >> 8) & 0xFF)
        sampleEntryBody[25] = UInt8(min(sampleRate, 65535) & 0xFF)
        sampleEntryBody.append(alacCfgBox)
        let alacEntry = box("alac", sampleEntryBody)

        var stsdBody = Data([0, 0, 0, 0, 0, 0, 0, 1]) // version/flags + entryCount = 1
        stsdBody.append(alacEntry)
        let stsd = box("stsd", stsdBody)

        // Build placeholder `stco` (1 entry) to compute initial `moov` size first
        func makeMoov(chunkOffset: UInt32) -> Data {
            var stcoBody = Data([0, 0, 0, 0, 0, 0, 0, 1])
            appendBE32(&stcoBody, chunkOffset)
            let stco = box("stco", stcoBody)
            var stblBody = Data()
            stblBody.append(stsd)
            stblBody.append(stco)
            let stbl = box("stbl", stblBody)
            let minf = box("minf", stbl)
            let mdia = box("mdia", minf)
            let trak = box("trak", mdia)
            var moovBody = Data()
            moovBody.append(mvhd)
            moovBody.append(trak)
            return box("moov", moovBody)
        }

        let probeMoov = makeMoov(chunkOffset: 0)
        let initialMdatOffset = ftyp.count + probeMoov.count
        let finalMoov = makeMoov(chunkOffset: UInt32(initialMdatOffset + 8))
        let mdat = box("mdat", mdatPayload)

        var full = Data()
        full.append(ftyp)
        full.append(finalMoov)
        full.append(mdat)
        return (full, initialMdatOffset)
    }

    private func findFirstStcoEntry(in data: Data) -> UInt32? {
        let bytes = [UInt8](data)
        let needle: [UInt8] = Array("stco".utf8)
        guard bytes.count > 16 else { return nil }
        for i in 4 ..< (bytes.count - 12) {
            if bytes[i] == needle[0] && bytes[i + 1] == needle[1] && bytes[i + 2] == needle[2] && bytes[i + 3] == needle[3] {
                // stco layout after 'stco': 4B version/flags + 4B count + 4B first offset
                let offPos = i + 12
                guard offPos + 4 <= bytes.count else { return nil }
                return (UInt32(bytes[offPos]) << 24)
                    | (UInt32(bytes[offPos + 1]) << 16)
                    | (UInt32(bytes[offPos + 2]) << 8)
                    | UInt32(bytes[offPos + 3])
            }
        }
        return nil
    }

    private func appendLE16(_ data: inout Data, _ v: UInt16) {
        data.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)])
    }

    private func appendLE32(_ data: inout Data, _ v: UInt32) {
        data.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
    }

    private func appendBE32(_ data: inout Data, _ v: UInt32) {
        data.append(contentsOf: [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)])
    }

    private func writeBE32(_ data: inout Data, at idx: Int, _ v: UInt32) {
        data[idx] = UInt8((v >> 24) & 0xFF)
        data[idx + 1] = UInt8((v >> 16) & 0xFF)
        data[idx + 2] = UInt8((v >> 8) & 0xFF)
        data[idx + 3] = UInt8(v & 0xFF)
    }
}
