import BreezeCore
import BreezeDspCore
import XCTest
@testable import BreezeAudioEngine

final class AudioEffectParameterMapperTests: XCTestCase {

    func testAll36AcousticPresetsMapAccuratelyToDspParams() {
        let presets = EffectPreset.acousticPresets
        XCTAssertEqual(presets.count, 36, "Expected all 36 curated acoustic presets in BreezeCore")

        for preset in presets {
            let config = AudioEffectConfig().applying(preset: preset)
            XCTAssertTrue(config.isEnabled, "Applying preset \(preset.rawValue) should enable effect")
            XCTAssertEqual(config.currentPreset, preset)

            let mapped = AudioEffectParameterMapper.mapDspParams(config: config)
            XCTAssertTrue(mapped.effectEnabled, "Mapped effectEnabled must be true for \(preset.rawValue)")

            // Verify 10-band millibel -> dB precision
            let eqGains: [Float] = [
                mapped.eqGainDb.0, mapped.eqGainDb.1, mapped.eqGainDb.2, mapped.eqGainDb.3, mapped.eqGainDb.4,
                mapped.eqGainDb.5, mapped.eqGainDb.6, mapped.eqGainDb.7, mapped.eqGainDb.8, mapped.eqGainDb.9
            ]
            for band in 0 ..< 10 {
                let expectedDb = min(max(Float(config.tenBandLevels[band]) / 100.0, -12.0), 12.0)
                XCTAssertEqual(
                    eqGains[band],
                    expectedDb,
                    accuracy: 0.001,
                    "Band \(band) dB mismatch for preset \(preset.rawValue)"
                )
            }

            // Verify permille (0..1000) -> percent (0..100) conversions
            XCTAssertEqual(mapped.bassBoost, Int32((Double(min(max(config.bassBoostStrength, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.bassPunch, Int32((Double(min(max(config.bassPunchStrength, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.transientAttack, Int32((Double(min(max(config.transientAttackStrength, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.vocalClarity, Int32((Double(min(max(config.vocalClarityStrength, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.deEsser, Int32((Double(min(max(config.deEsserStrength, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.airExciter, Int32((Double(min(max(config.trebleAirStrength, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.warmth, Int32((Double(min(max(config.analogWarmthStrength, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.stereoWidth, Int32((Double(min(max(config.virtualizerStrength, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.stageDepth, Int32((Double(min(max(config.soundstageDepthStrength, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.crossfeed, Int32((Double(min(max(config.crossfeedStrength, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.rotationSpeed, Int32(min(max(config.surroundRotationSpeed, 0), 100)))
            XCTAssertEqual(mapped.reverbMode, AudioEffectParameterMapper.mapReverbMode(config.reverbMode))
            XCTAssertEqual(mapped.reverbWet, Int32((Double(min(max(config.reverbWetMix, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.reverbDamp, Int32((Double(min(max(config.reverbDamping, 0), 1000)) / 10.0).rounded()))
            XCTAssertEqual(mapped.reverbPreDelayMs, Int32(min(max(config.reverbPreDelayMs, 0), 80)))
        }
    }

    func testAllFourCarCabinAcousticModesMapPrecisely() {
        let baseConfig = AudioEffectConfig()

        // 1. Driver Sweet Spot (2.25ms left ITD, +1.40dB right trim, +2.60dB lift, +3.20dB sub, -2.00dB door cut, 0.18 width)
        let driverOverlay = CarCabinDspOverlay.forMode(.driverSweetSpot, active: true)
        let driverMapped = AudioEffectParameterMapper.mapDspParams(
            config: baseConfig,
            carCabinOverlay: driverOverlay,
            navSpectralDuckActive: true
        )
        XCTAssertTrue(driverMapped.carCabinActive)
        XCTAssertEqual(driverMapped.carLeftItdDelayMs, 2.25, accuracy: 0.001)
        XCTAssertEqual(driverMapped.carRightDistanceTrimDb, 1.40, accuracy: 0.001)
        XCTAssertEqual(driverMapped.carStageLiftDb, 2.60, accuracy: 0.001)
        XCTAssertEqual(driverMapped.carRoadNoiseSubBoostDb, 3.20, accuracy: 0.001)
        XCTAssertEqual(driverMapped.carDoorAntiBoomCutDb, -2.00, accuracy: 0.001)
        XCTAssertEqual(driverMapped.carStereoWidthBoost, 0.18, accuracy: 0.001)
        XCTAssertTrue(driverMapped.carNavSpectralDuckActive)
        XCTAssertFalse(AudioEffectParameterMapper.isPureBypass(config: baseConfig, carCabinOverlay: driverOverlay))

        // 2. Full Cabin Surround
        let surroundMapped = AudioEffectParameterMapper.mapDspParams(
            config: baseConfig,
            carCabinOverlay: .forMode(.fullCabinSurround, active: true)
        )
        XCTAssertTrue(surroundMapped.carCabinActive)
        XCTAssertEqual(surroundMapped.carLeftItdDelayMs, 0.0, accuracy: 0.001)
        XCTAssertEqual(surroundMapped.carStageLiftDb, 2.40, accuracy: 0.001)
        XCTAssertEqual(surroundMapped.carRoadNoiseSubBoostDb, 3.00, accuracy: 0.001)
        XCTAssertEqual(surroundMapped.carDoorAntiBoomCutDb, -1.80, accuracy: 0.001)
        XCTAssertEqual(surroundMapped.carStereoWidthBoost, 0.34, accuracy: 0.001)

        // 3. Car Subwoofer
        let subMapped = AudioEffectParameterMapper.mapDspParams(
            config: baseConfig,
            carCabinOverlay: .forMode(.carSubwoofer, active: true)
        )
        XCTAssertTrue(subMapped.carCabinActive)
        XCTAssertEqual(subMapped.carRoadNoiseSubBoostDb, 5.20, accuracy: 0.001)
        XCTAssertEqual(subMapped.carDoorAntiBoomCutDb, -2.60, accuracy: 0.001)
        XCTAssertEqual(subMapped.carStereoWidthBoost, 0.22, accuracy: 0.001)

        // 4. Direct Bypass (must deactivate cabin DSP and zero all cabin fields)
        let directOverlay = CarCabinDspOverlay.forMode(.directBypass, active: true)
        let directMapped = AudioEffectParameterMapper.mapDspParams(
            config: baseConfig,
            carCabinOverlay: directOverlay
        )
        XCTAssertFalse(directMapped.carCabinActive)
        XCTAssertEqual(directMapped.carLeftItdDelayMs, 0.0, accuracy: 0.0001)
        XCTAssertEqual(directMapped.carRoadNoiseSubBoostDb, 0.0, accuracy: 0.0001)
        XCTAssertTrue(AudioEffectParameterMapper.isPureBypass(config: baseConfig, carCabinOverlay: directOverlay))
    }

    func testAbBypassAndPeqCurveCalculationViaCppKernel() {
        var config = AudioEffectConfig(
            isEnabled: true,
            currentPreset: .custom,
            tenBandLevels: [0, 0, 0, 0, 0, 600, 0, 0, 0, 0] // +6.0 dB at 1000 Hz (index 5)
        )

        let freqs: [Float] = [31.25, 100.0, 1000.0, 10_000.0]
        let curve = AudioEffectParameterMapper.computePeqCurveDb(
            config: config,
            sampleRate: 48_000.0,
            frequenciesHz: freqs
        )
        XCTAssertEqual(curve.count, freqs.count)
        XCTAssertEqual(curve[2], 6.0, accuracy: 0.25, "1 kHz PEQ peak must measure ~+6.0 dB")
        XCTAssertLessThan(abs(curve[0]), 0.3, "31.25 Hz should remain near 0 dB")

        // Enabling A/B bypass zeroes curve & reports pure bypass
        config.isAbBypassActive = true
        let bypassedCurve = AudioEffectParameterMapper.computePeqCurveDb(
            config: config,
            sampleRate: 48_000.0,
            frequenciesHz: freqs
        )
        XCTAssertEqual(bypassedCurve, [0, 0, 0, 0])
        XCTAssertTrue(AudioEffectParameterMapper.isPureBypass(config: config))
    }

    func testAmbientParamsMappingRespectsSyncWithMusic() {
        let syncState = AmbientMixerState(
            masterEnabled: true,
            syncWithMusic: true,
            rainLevel: 0.6,
            vinylLevel: 0.25,
            campfireLevel: 0.1,
            oceanLevel: 0.0
        )
        let pausedParams = AudioEffectParameterMapper.mapAmbientParams(state: syncState, isMusicPlaying: false)
        XCTAssertFalse(pausedParams.masterEnabled, "syncWithMusic=true must silence ambient when music is paused")

        let playingParams = AudioEffectParameterMapper.mapAmbientParams(state: syncState, isMusicPlaying: true, duckScale: 0.5)
        XCTAssertTrue(playingParams.masterEnabled)
        XCTAssertEqual(playingParams.rainLevel, 0.6, accuracy: 0.001)
        XCTAssertEqual(playingParams.vinylLevel, 0.25, accuracy: 0.001)
        XCTAssertEqual(playingParams.duckScale, 0.5, accuracy: 0.001)

        var standaloneState = syncState
        standaloneState.syncWithMusic = false
        let standaloneParams = AudioEffectParameterMapper.mapAmbientParams(state: standaloneState, isMusicPlaying: false)
        XCTAssertTrue(standaloneParams.masterEnabled, "Standalone mode must keep ambient running when music is paused")
    }

    func testLoudnessGainMbMappingClampingAndPureBypass() {
        var config = AudioEffectConfig(isEnabled: true, loudnessGainMb: 0)
        XCTAssertTrue(AudioEffectParameterMapper.isPureBypass(config: config))

        config.loudnessGainMb = 800
        let mapped = AudioEffectParameterMapper.mapDspParams(config: config)
        XCTAssertEqual(mapped.loudnessGainMb, 800)
        XCTAssertFalse(AudioEffectParameterMapper.isPureBypass(config: config))

        config.loudnessGainMb = 9_999
        let clamped = AudioEffectParameterMapper.mapDspParams(config: config)
        XCTAssertEqual(clamped.loudnessGainMb, 1_500)
    }
}
