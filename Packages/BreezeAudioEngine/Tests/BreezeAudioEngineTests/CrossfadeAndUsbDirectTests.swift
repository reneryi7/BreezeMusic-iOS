import AVFoundation
import BreezeAudioEngine
import BreezeCore
import Foundation
import XCTest

final class CrossfadeAndUsbDirectTests: XCTestCase {
    // MARK: - 1. CrossfadePolicy Short-Track Adaptation & Guards

    func testAutoCrossfadeDurationGuardsAndShortTrackScaling() {
        // Normal long tracks honor configured duration
        XCTAssertEqual(
            CrossfadePolicy.computeEffectiveAutoCrossfadeMs(
                configuredSeconds: 6,
                currentDurationMs: 210_000,
                nextDurationMs: 195_000
            ),
            6_000
        )

        // RepeatOne / Climax / Sleep Pending Stop / USB Direct strictly disable auto crossfade
        XCTAssertEqual(
            CrossfadePolicy.computeEffectiveAutoCrossfadeMs(
                configuredSeconds: 6,
                currentDurationMs: 200_000,
                isRepeatOne: true
            ),
            0
        )
        XCTAssertEqual(
            CrossfadePolicy.computeEffectiveAutoCrossfadeMs(
                configuredSeconds: 6,
                currentDurationMs: 200_000,
                climaxModeEnabled: true
            ),
            0
        )
        XCTAssertEqual(
            CrossfadePolicy.computeEffectiveAutoCrossfadeMs(
                configuredSeconds: 6,
                currentDurationMs: 200_000,
                sleepPendingStopAtTrackEnd: true
            ),
            0
        )
        XCTAssertEqual(
            CrossfadePolicy.computeEffectiveAutoCrossfadeMs(
                configuredSeconds: 6,
                currentDurationMs: 200_000,
                usbDirectActive: true
            ),
            0
        )

        // Track under 10s skips crossfade
        XCTAssertEqual(
            CrossfadePolicy.computeEffectiveAutoCrossfadeMs(
                configuredSeconds: 5,
                currentDurationMs: 9_500
            ),
            0
        )

        // Short-track adaptive scaling: 16s track with 10s desired (< 25s guard) shrinks to 16000 / 4 = 4000ms
        XCTAssertEqual(
            CrossfadePolicy.computeEffectiveAutoCrossfadeMs(
                configuredSeconds: 10,
                currentDurationMs: 16_000,
                nextDurationMs: 180_000
            ),
            4_000
        )
    }

    func testManualSkipCrossfadeEligibilityAndEqualPowerIdentity() {
        XCTAssertTrue(
            CrossfadePolicy.shouldTriggerManualSkipCrossfade(
                manualSkipEnabled: true,
                isPrimaryActivelyPlaying: true,
                currentSongKey: "song_a",
                targetSongKey: "song_b",
                startPositionMs: 0,
                climaxModeEnabled: false,
                usbDirectActive: false
            )
        )

        // Same song reload (e.g. quality switch), non-zero resume, paused, climax, USB Direct -> false
        XCTAssertFalse(
            CrossfadePolicy.shouldTriggerManualSkipCrossfade(
                manualSkipEnabled: true,
                isPrimaryActivelyPlaying: true,
                currentSongKey: "song_a",
                targetSongKey: "song_a",
                startPositionMs: 0,
                climaxModeEnabled: false
            )
        )
        XCTAssertFalse(
            CrossfadePolicy.shouldTriggerManualSkipCrossfade(
                manualSkipEnabled: true,
                isPrimaryActivelyPlaying: true,
                currentSongKey: "song_a",
                targetSongKey: "song_b",
                startPositionMs: 12_000,
                climaxModeEnabled: false
            )
        )
        XCTAssertFalse(
            CrossfadePolicy.shouldTriggerManualSkipCrossfade(
                manualSkipEnabled: true,
                isPrimaryActivelyPlaying: false,
                currentSongKey: "song_a",
                targetSongKey: "song_b",
                startPositionMs: 0,
                climaxModeEnabled: false
            )
        )
        XCTAssertFalse(
            CrossfadePolicy.shouldTriggerManualSkipCrossfade(
                manualSkipEnabled: true,
                isPrimaryActivelyPlaying: true,
                currentSongKey: "song_a",
                targetSongKey: "song_b",
                startPositionMs: 0,
                climaxModeEnabled: false,
                usbDirectActive: true
            )
        )

        // Equal-power sin^2 + cos^2 == 1 across full range
        for t: Float in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let (outG, inG) = CrossfadePolicy.computeEqualPowerGains(progress: t)
            let power = outG * outG + inG * inG
            XCTAssertEqual(power, 1.0, accuracy: 1e-4)
        }
    }

    // MARK: - 2. >96kHz TimePitch Bypass & USB DAC Direct State Evaluation

    @MainActor
    func testNormalizeDownstreamSampleRateUnlocksHiResWhenTimePitchBypassed() {
        // Physically bypassed TimePitch passes native 192 / 352.8 / 384 kHz through untouched
        XCTAssertEqual(
            BreezeAudioPlayerEngine.normalizeDownstreamGraphSampleRate(192_000.0, bypassTimePitch: true),
            192_000.0,
            accuracy: 0.1
        )
        XCTAssertEqual(
            BreezeAudioPlayerEngine.normalizeDownstreamGraphSampleRate(352_800.0, bypassTimePitch: true),
            352_800.0,
            accuracy: 0.1
        )
        XCTAssertEqual(
            BreezeAudioPlayerEngine.normalizeDownstreamGraphSampleRate(384_000.0, bypassTimePitch: true),
            384_000.0,
            accuracy: 0.1
        )

        // When TimePitch is actively inserted in the graph, >96kHz folds cleanly by integer factors
        XCTAssertEqual(
            BreezeAudioPlayerEngine.normalizeDownstreamGraphSampleRate(192_000.0, bypassTimePitch: false),
            96_000.0,
            accuracy: 0.1
        )
        XCTAssertEqual(
            BreezeAudioPlayerEngine.normalizeDownstreamGraphSampleRate(352_800.0, bypassTimePitch: false),
            88_200.0,
            accuracy: 0.1
        )
        XCTAssertEqual(
            BreezeAudioPlayerEngine.normalizeDownstreamGraphSampleRate(384_000.0, bypassTimePitch: false),
            96_000.0,
            accuracy: 0.1
        )
    }

    @MainActor
    func testUsbDirectStateEvaluationAndTopBarCapsule() {
        let usbPort = AudioRoutePortDescriptor(
            portTypeRaw: AVAudioSession.Port.usbAudio.rawValue,
            portName: "FiiO KA17",
            uid: "usb-ka17"
        )
        let speakerPort = AudioRoutePortDescriptor(
            portTypeRaw: AVAudioSession.Port.builtInSpeaker.rawValue,
            portName: "iPhone Speaker",
            uid: "speaker"
        )

        // 1. No USB DAC attached -> inactive
        let unplugged = UsbDirectAudioManager.evaluateState(
            isPreferenceEnabled: true,
            outputPorts: [speakerPort],
            actualSessionSampleRateHz: 48_000,
            outputChannels: 2,
            ioBufferDurationSec: 0.005,
            trackSampleRateHz: 96_000,
            trackBitDepth: 24
        )
        XCTAssertFalse(unplugged.isDirectActive)
        XCTAssertFalse(unplugged.isDspBypassedByUsb)
        XCTAssertNil(unplugged.connectedUsbDevice)

        // 2. USB DAC attached, preference OFF -> detected but not bypassed
        let readyOnly = UsbDirectAudioManager.evaluateState(
            isPreferenceEnabled: false,
            outputPorts: [usbPort],
            actualSessionSampleRateHz: 96_000,
            outputChannels: 2,
            ioBufferDurationSec: 0.005,
            trackSampleRateHz: 96_000,
            trackBitDepth: 24
        )
        XCTAssertFalse(readyOnly.isDirectActive)
        XCTAssertFalse(readyOnly.isDspBypassedByUsb)
        XCTAssertEqual(readyOnly.connectedUsbDevice?.portName, "FiiO KA17")

        // 3. USB DAC attached, preference ON -> active direct bypass + capsule label + transparent CoreAudio notice
        let active = UsbDirectAudioManager.evaluateState(
            isPreferenceEnabled: true,
            outputPorts: [usbPort],
            actualSessionSampleRateHz: 192_000,
            outputChannels: 2,
            ioBufferDurationSec: 0.005,
            trackSampleRateHz: 192_000,
            trackBitDepth: 24
        )
        XCTAssertTrue(active.isDirectActive)
        XCTAssertTrue(active.isDspBypassedByUsb)
        XCTAssertEqual(active.activeMode, .usbDirectHiRes)
        XCTAssertEqual(active.negotiatedSampleRateHz, 192_000)
        XCTAssertEqual(active.topBarCapsuleText(isEnglish: false), "USB 直连 · 192kHz")
        XCTAssertEqual(active.topBarCapsuleText(isEnglish: true), "USB Direct · 192kHz")
        XCTAssertTrue(active.statusReason.contains("CoreAudio"))
    }

    // MARK: - 3. AudioEffectConfig Non-Destructive Soundfield Reset & Legacy Codable Compatibility

    func testAudioEffectConfigNonDestructiveSoundfieldResetAndLegacyDecoding() throws {
        var config = AudioEffectConfig().applying(preset: .viperHiFi)
        let baselineBass = config.bassBoostStrength
        config.bassBoostStrength = 900
        config.isSoundFieldModified = true
        XCTAssertEqual(config.currentPreset, .viperHiFi)
        XCTAssertTrue(config.isSoundFieldModified)

        let reset = config.resettingSoundFieldToBaseline()
        XCTAssertEqual(reset.currentPreset, .viperHiFi)
        XCTAssertEqual(reset.bassBoostStrength, baselineBass)
        XCTAssertFalse(reset.isSoundFieldModified)

        // Legacy persisted JSON missing Phase 2 fields must decode cleanly with safe defaults
        let legacyJson = Data("{\"isEnabled\":true,\"currentPreset\":\"VIPER_HIFI\"}".utf8)
        let decoded = try JSONDecoder().decode(AudioEffectConfig.self, from: legacyJson)
        XCTAssertTrue(decoded.isEnabled)
        XCTAssertEqual(decoded.currentPreset, .viperHiFi)
        XCTAssertEqual(decoded.activeSourceType, .builtinPreset)
        XCTAssertEqual(decoded.irsWetMix, 850)
        XCTAssertTrue(decoded.savedCustomEffects.isEmpty)
        XCTAssertTrue(decoded.favoriteOfficialEffects.isEmpty)
    }
}
