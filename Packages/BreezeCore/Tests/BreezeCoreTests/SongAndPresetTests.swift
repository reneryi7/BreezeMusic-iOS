import XCTest
@testable import BreezeCore

final class SongAndPresetTests: XCTestCase {
    // MARK: - Song Extension Stripping, Sanitization & Quality Selection

    func testStripKnownAudioFileExtensionPreservesLegitimateDots() {
        XCTAssertEqual(stripKnownAudioFileExtension("稻香.flac"), "稻香")
        XCTAssertEqual(stripKnownAudioFileExtension("晴天.MP3"), "晴天")
        XCTAssertEqual(stripKnownAudioFileExtension("Symphony No.9.wav"), "Symphony No.9")
        XCTAssertEqual(stripKnownAudioFileExtension("Track.opus"), "Track")
        XCTAssertEqual(stripKnownAudioFileExtension("Track.dsf"), "Track")
        XCTAssertEqual(stripKnownAudioFileExtension("Track.alac"), "Track")

        // Must NOT strip legitimate dotted names
        XCTAssertEqual(stripKnownAudioFileExtension("Mr. Brightside"), "Mr. Brightside")
        XCTAssertEqual(stripKnownAudioFileExtension("3.14"), "3.14")
        XCTAssertEqual(stripKnownAudioFileExtension("v2.0.1"), "v2.0.1")
        XCTAssertEqual(stripKnownAudioFileExtension(".mp3"), ".mp3")
        XCTAssertEqual(stripKnownAudioFileExtension("   "), "")
    }

    func testSongSanitizedBackfillsMixSongIdAndClampsNegativeMetrics() {
        let raw = Song(
            id: "s1",
            hash: "h_base",
            hash320: "h_320",
            hashFlac: "h_flac",
            title: "夜曲.flac ",
            artist: "周杰伦",
            durationMs: -100,
            albumAudioId: 987654,
            mixSongId: "   ",
            quality: "",
            bitrateKbps: -320,
            heatLevel: -5,
            ownerCount: -2
        )

        let clean = raw.sanitized()
        XCTAssertEqual(clean.title, "夜曲")
        XCTAssertEqual(clean.mixSongId, "987654")
        XCTAssertEqual(clean.quality, "320")
        XCTAssertEqual(clean.durationMs, 0)
        XCTAssertEqual(clean.bitrateKbps, 0)
        XCTAssertEqual(clean.heatLevel, 0)
        XCTAssertEqual(clean.ownerCount, 0)
    }

    func testSongEffectiveQualitiesAndHashFallback() {
        let song = Song(
            id: "s2",
            hash: "base_hash",
            hash128: "hash_128",
            hash320: "hash_320",
            hashFlac: "hash_flac",
            title: "七里香",
            artist: "周杰伦",
            isLossless: true
        )

        XCTAssertEqual(song.effectiveQualities, [.standard, .high, .lossless])
        XCTAssertEqual(song.highestQuality, .lossless)
        XCTAssertEqual(song.hash(for: .standard), "hash_128")
        XCTAssertEqual(song.hash(for: .high), "hash_320")
        XCTAssertEqual(song.hash(for: .lossless), "hash_flac")
        // Hi-Res gracefully falls back to FLAC when hashHiRes is absent
        XCTAssertEqual(song.hash(for: .hiRes), "hash_flac")

        let localHiRes = Song(
            id: "local_001",
            title: "Hotel California",
            artist: "Eagles",
            isLossless: true,
            isHiRes: true,
            localUri: "file:///Music/hotel.flac",
            localFormat: "FLAC",
            sampleRateHz: 96000,
            bitDepth: 24
        )
        XCTAssertTrue(localHiRes.isLocalSong)
        XCTAssertEqual(localHiRes.effectiveQualities, [.hiRes])
        XCTAssertEqual(localHiRes.localQualityBadgeLabel, "Hi-Res")
    }

    // MARK: - Complete 36 Viper Acoustic Presets Integrity

    func testAll36ViperAcousticPresetsAreCompleteAndNonEmpty() {
        let acousticPresets = EffectPreset.acousticPresets
        XCTAssertEqual(acousticPresets.count, 36, "Expected exactly 36 built-in acoustic presets excluding OFF and CUSTOM")
        XCTAssertEqual(EffectPreset.allCases.count, 38)

        for preset in EffectPreset.allCases {
            XCTAssertFalse(preset.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty label for \(preset)")
            XCTAssertFalse(preset.desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty desc for \(preset)")
            XCTAssertFalse(preset.usageBadge.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty badge for \(preset)")
            XCTAssertFalse(preset.acousticTags.isEmpty, "Empty tags for \(preset)")
            XCTAssertEqual(preset.defaultFiveBands.count, 5, "5-band EQ mismatch for \(preset)")
            XCTAssertEqual(preset.defaultTenBands.count, 10, "10-band EQ mismatch for \(preset)")

            let profile = preset.detailedProfile()
            XCTAssertEqual(profile.bands.count, 5)
            XCTAssertEqual(profile.tenBands.count, 10)
            XCTAssertGreaterThan(profile.cutoffHz, 0)
        }

        // Verify applying a flagship preset enables DSP and populates exact tuning parameters
        let baseConfig = AudioEffectConfig()
        let applied = baseConfig.applying(preset: .viper3D)
        XCTAssertTrue(applied.isEnabled)
        XCTAssertEqual(applied.currentPreset, .viper3D)
        XCTAssertEqual(applied.bassBoostStrength, 360)
        XCTAssertEqual(applied.virtualizerStrength, 560)
        XCTAssertEqual(applied.reverbMode, .smallRoom)
        XCTAssertEqual(applied.tenBandLevels, EffectPreset.viper3D.defaultTenBands)
    }

    func testHeadphoneTargetCurvesAndCarCabinModesIntegrity() {
        XCTAssertEqual(HeadphoneTargetCurve.allCases.count, 5)
        for curve in HeadphoneTargetCurve.allCases {
            XCTAssertEqual(curve.tenBandMb.count, 10)
            XCTAssertEqual(curve.tenBandQ.count, 10)
            XCTAssertEqual(curve.tenBandTypes.count, 10)
        }

        XCTAssertEqual(CarCabinAcousticMode.allCases.count, 4)
        XCTAssertEqual(CarCabinAcousticMode.driverSweetSpot.leftItdDelayMs, 2.25, accuracy: 1e-5)
        XCTAssertEqual(CarCabinAcousticMode.driverSweetSpot.doorAntiBoomCutDb, -2.0, accuracy: 1e-5)
        XCTAssertEqual(CarCabinAcousticMode.directBypass.stageLiftDb, 0.0, accuracy: 1e-5)
    }

    // MARK: - Lyric Binary Search, Karaoke Progress & >5s Interlude Detection

    func testLyricDataBinarySearchWordProgressAndInterludeDetection() {
        let line0 = LyricLine(
            startTimeMs: 6_000,
            durationMs: 3_000,
            text: "微风起",
            words: [
                LyricWord(startTimeMs: 6_000, durationMs: 1_000, text: "微"),
                LyricWord(startTimeMs: 7_000, durationMs: 1_000, text: "风"),
                LyricWord(startTimeMs: 8_000, durationMs: 1_000, text: "起")
            ],
            translation: "The breeze rises"
        )
        let line1 = LyricLine(
            startTimeMs: 16_000,
            durationMs: 2_000,
            text: "云海间",
            words: [
                LyricWord(startTimeMs: 16_000, durationMs: 2_000, text: "云海间")
            ]
        )
        let lyric = LyricData(lines: [line0, line1], isKrc: true)

        XCTAssertTrue(lyric.hasTranslation)
        XCTAssertFalse(lyric.hasPhonetic)
        XCTAssertEqual(lyric.lineIndex(at: 2_000), -1)
        XCTAssertEqual(lyric.lineIndex(at: 6_000), 0)
        XCTAssertEqual(lyric.lineIndex(at: 7_500), 0)
        XCTAssertEqual(lyric.lineIndex(at: 16_500), 1)

        // Word-by-word karaoke progress at 7500ms: "微"(1.0) + "风"(0.5) + "起"(0.0) -> 1.5 / 3 = 0.5
        XCTAssertEqual(lyric.karaokeProgress(atLineIndex: 0, positionMs: 7_500), 0.5, accuracy: 0.01)

        // Gap between 9000ms and 16000ms is 7000ms (> 5s interlude)
        XCTAssertTrue(lyric.isLongInterlude(at: 12_500))
        XCTAssertEqual(lyric.interludeProgress(at: 12_500, minGapMs: 5_000), 0.5, accuracy: 0.01)
        XCTAssertFalse(lyric.isLongInterlude(at: 7_500))
    }

    // MARK: - Permission Defaults & Playlist Identity Isolation

    func testDownloadPermissionIsDisabledByDefaultAndPreservedOnCoreRestore() {
        let initial = AppPermissionState()
        XCTAssertEqual(initial.totalCount, 8)
        XCTAssertFalse(initial.isEnabled(.musicDownloadAndLyricSave))
        XCTAssertTrue(initial.isEnabled(.networkAccess))
        XCTAssertEqual(initial.coreDisabledCount, 0)

        let modified = initial
            .withPermission(.networkAccess, enabled: false)
            .withPermission(.clipboardSmartDetect, enabled: false)
        XCTAssertEqual(modified.coreDisabledCount, 2)

        let restored = modified.restoringDefaultCorePermissions()
        XCTAssertTrue(restored.isEnabled(.networkAccess))
        XCTAssertTrue(restored.isEnabled(.clipboardSmartDetect))
        XCTAssertFalse(restored.isEnabled(.musicDownloadAndLyricSave))
    }

    func testPlaylistGidParsingIsolatesType1AndType3() {
        let legacySpecial = Playlist.parseCollectionGid("collection_1_12345_998877_0")
        XCTAssertEqual(legacySpecial?.isLegacySpecialCollection, true)
        XCTAssertEqual(Playlist.extractLegacySpecialIdFromGid("collection_1_12345_998877_0"), "998877")

        let userPlaylist = Playlist.parseCollectionGid("collection_3_556677_2_0")
        XCTAssertEqual(userPlaylist?.isLegacySpecialCollection, false)
        XCTAssertNil(Playlist.extractLegacySpecialIdFromGid("collection_3_556677_2_0"))
    }
}
