import BreezeDspCore
import Foundation
import XCTest

final class BreezeDspCoreTests: XCTestCase {
    private static let sampleRate: Double = 48_000.0

    private func makeSine(frequencyHz: Double, amplitude: Float, frameCount: Int, sampleRate: Double = 48_000.0) -> [Float] {
        var buffer = [Float](repeating: 0.0, count: frameCount)
        let omega = 2.0 * Double.pi * frequencyHz / sampleRate
        for i in 0..<frameCount {
            buffer[i] = amplitude * Float(sin(omega * Double(i)))
        }
        return buffer
    }

    private func rms(_ buffer: [Float], start: Int = 0) -> Double {
        guard start < buffer.count else { return 0.0 }
        var sumSq = 0.0
        for i in start..<buffer.count {
            let v = Double(buffer[i])
            sumSq += v * v
        }
        return sqrt(sumSq / Double(buffer.count - start))
    }

    private func processStereo(_ handle: BreezeDspEngineHandle, left: inout [Float], right: inout [Float]) {
        precondition(left.count == right.count)
        let count = UInt32(left.count)
        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                breeze_dsp_process_noninterleaved_f32(handle, lBuf.baseAddress, rBuf.baseAddress, count)
            }
        }
    }

    // MARK: - 1. ABI Compatibility & Lifecycle

    func testAbiVersionAndLifecycle() {
        XCTAssertEqual(breeze_dsp_abi_version(), 1)

        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        XCTAssertTrue(breeze_dsp_is_bypassed(handle))
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))
        XCTAssertFalse(breeze_dsp_is_telemetry_enabled(handle))

        breeze_dsp_set_bypass(handle, false)
        breeze_dsp_set_telemetry_enabled(handle, true)
        XCTAssertFalse(breeze_dsp_is_bypassed(handle))
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))
        XCTAssertTrue(breeze_dsp_is_telemetry_enabled(handle))
    }

    // MARK: - 2. Pure Bypass Bit-Exact Pass-Through & Pure Bypass Detection

    func testZeroDistortionPassThroughAndTelemetry() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)
        breeze_dsp_set_telemetry_enabled(handle, true)
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))

        var left: [Float] = [0.25, -0.5, 0.75, -0.25]
        var right: [Float] = [0.25, -0.5, 0.75, -0.25]
        let expectedLeft = left
        let expectedRight = right

        processStereo(handle, left: &left, right: &right)

        XCTAssertEqual(left, expectedLeft)
        XCTAssertEqual(right, expectedRight)

        let telemetry = breeze_dsp_read_telemetry(handle)
        XCTAssertGreaterThan(telemetry.midEnergy, 0.0)
    }

    func testPureBypassStateTransitions() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)

        var params = breeze_dsp_params_default()
        breeze_dsp_update_params(handle, &params)
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))

        // Enabling effectEnabled with all flat 0 dB knobs remains pure bypass
        params.effectEnabled = true
        breeze_dsp_update_params(handle, &params)
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))

        // Adding a non-zero PEQ gain leaves pure bypass
        params.eqGainDb.5 = 3.0
        breeze_dsp_update_params(handle, &params)
        XCTAssertFalse(breeze_dsp_is_pure_bypass(handle))

        // Turning effectEnabled back off returns to pure bypass
        params.effectEnabled = false
        breeze_dsp_update_params(handle, &params)
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))

        // Global hard bypass overrides even active car cabin DSP
        params.carCabinActive = true
        params.carLeftItdDelayMs = 2.25
        breeze_dsp_update_params(handle, &params)
        XCTAssertFalse(breeze_dsp_is_pure_bypass(handle))

        breeze_dsp_set_bypass(handle, true)
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))

        var left = makeSine(frequencyHz: 440.0, amplitude: 0.4, frameCount: 256)
        var right = makeSine(frequencyHz: 880.0, amplitude: 0.3, frameCount: 256)
        let originalLeft = left
        let originalRight = right
        processStereo(handle, left: &left, right: &right)
        XCTAssertEqual(left, originalLeft)
        XCTAssertEqual(right, originalRight)
    }

    // MARK: - 3. 10-Band PEQ 1kHz +6dB Precision & Analytical Curve Agreement

    func testPeq1kHzBoostMatchesAnalyticalResponse() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)

        var params = breeze_dsp_params_default()
        params.effectEnabled = true
        params.antiClipEnabled = false
        params.eqCenterHz.5 = 1_000.0
        params.eqGainDb.5 = 6.0
        params.eqQ.5 = 1.2
        params.eqFilterType.5 = UInt8(BREEZE_PEQ_FILTER_PEAK)
        breeze_dsp_update_params(handle, &params)

        // Compute analytical curve across 3 probe frequencies
        let freqs: [Float] = [100.0, 1_000.0, 10_000.0]
        var analyticalDb = [Float](repeating: 0.0, count: freqs.count)
        freqs.withUnsafeBufferPointer { fBuf in
            analyticalDb.withUnsafeMutableBufferPointer { oBuf in
                breeze_dsp_compute_peq_response_db(
                    &params,
                    Self.sampleRate,
                    fBuf.baseAddress,
                    oBuf.baseAddress,
                    UInt32(freqs.count)
                )
            }
        }
        XCTAssertEqual(analyticalDb[1], 6.0, accuracy: 0.05)
        XCTAssertLessThan(abs(analyticalDb[0]), 0.5)
        XCTAssertLessThan(abs(analyticalDb[2]), 0.5)

        // Feed steady-state 1 kHz sine wave (4800 frames = 100 cycles at 48 kHz)
        let frameCount = 4_800
        let input = makeSine(frequencyHz: 1_000.0, amplitude: 0.25, frameCount: frameCount)
        var left = input
        var right = input
        processStereo(handle, left: &left, right: &right)

        let steadyStart = frameCount - 960
        let inRms = rms(input, start: steadyStart)
        let outRmsL = rms(left, start: steadyStart)
        let outRmsR = rms(right, start: steadyStart)

        let measuredGainDbL = 20.0 * log10(outRmsL / inRms)
        let measuredGainDbR = 20.0 * log10(outRmsR / inRms)

        XCTAssertEqual(measuredGainDbL, 6.0, accuracy: 0.10)
        XCTAssertEqual(measuredGainDbR, 6.0, accuracy: 0.10)
        XCTAssertEqual(measuredGainDbL, Double(analyticalDb[1]), accuracy: 0.10)
    }

    func testPeqResponseIncludesHpfLpfAndAllTopologies() {
        var params = breeze_dsp_params_default()
        params.effectEnabled = true
        params.highPassCutoffHz = 100
        params.lowPassCutoffHz = 8_000
        params.eqFilterType.0 = UInt8(BREEZE_PEQ_FILTER_LOW_SHELF)
        params.eqGainDb.0 = 4.0
        params.eqFilterType.9 = UInt8(BREEZE_PEQ_FILTER_HIGH_SHELF)
        params.eqGainDb.9 = -3.0
        params.eqFilterType.5 = UInt8(BREEZE_PEQ_FILTER_NOTCH)
        params.eqGainDb.5 = -8.0

        let freqs: [Float] = [30.0, 100.0, 1_000.0, 8_000.0, 16_000.0]
        var mags = [Float](repeating: 0.0, count: freqs.count)
        freqs.withUnsafeBufferPointer { fBuf in
            mags.withUnsafeMutableBufferPointer { oBuf in
                breeze_dsp_compute_peq_response_db(
                    &params,
                    Self.sampleRate,
                    fBuf.baseAddress,
                    oBuf.baseAddress,
                    UInt32(freqs.count)
                )
            }
        }

        for mag in mags {
            XCTAssertTrue(mag.isFinite)
        }
        // HPF attenuates 30 Hz strongly even with +4 dB low shelf
        XCTAssertLessThan(mags[0], -10.0)
        // Notch at 1 kHz cuts deeply around -8 dB
        XCTAssertLessThan(mags[2], -6.5)
        // LPF + High-Shelf attenuate 16 kHz strongly
        XCTAssertLessThan(mags[4], -10.0)
    }

    // MARK: - 4. Extreme Full-Scale Stress Test with True Peak Limiter

    func testExtremeChainWithFullScaleInputNeverClipsOrDiverges() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)

        var params = breeze_dsp_params_default()
        params.effectEnabled = true
        params.antiClipEnabled = true
        params.eqLoudnessEnabled = true
        params.preampDb = 6.0
        params.eqGainDb.0 = 10.0
        params.eqGainDb.1 = 8.0
        params.eqGainDb.6 = 6.0
        params.eqGainDb.9 = 8.0
        params.bassBoost = 100
        params.bassPunch = 100
        params.bassCutoffHz = 55
        params.transientAttack = 100
        params.vocalClarity = 100
        params.airExciter = 100
        params.warmth = 100
        params.stereoWidth = 100
        params.stageDepth = 100
        params.crossfeed = 50
        params.rotationSpeed = 80
        params.reverbMode = UInt8(BREEZE_REVERB_CATHEDRAL)
        params.reverbWet = 100
        params.reverbPreDelayMs = 28
        params.reverbDamp = 30
        breeze_dsp_update_params(handle, &params)

        let frameCount = 8_192
        var left = [Float](repeating: 0.0, count: frameCount)
        var right = [Float](repeating: 0.0, count: frameCount)
        for i in 0..<frameCount {
            let t = Double(i) / Self.sampleRate
            let sigL = Float(0.60 * sin(2.0 * Double.pi * 60.0 * t) + 0.40 * sin(2.0 * Double.pi * 2_750.0 * t))
            let sigR = Float(0.55 * sin(2.0 * Double.pi * 80.0 * t) + 0.45 * cos(2.0 * Double.pi * 3_150.0 * t))
            left[i] = max(-1.0, min(1.0, sigL * 1.25))
            right[i] = max(-1.0, min(1.0, sigR * 1.25))
        }

        processStereo(handle, left: &left, right: &right)

        var peakAbs: Float = 0.0
        for i in 0..<frameCount {
            XCTAssertTrue(left[i].isFinite, "Non-finite left sample at \(i)")
            XCTAssertTrue(right[i].isFinite, "Non-finite right sample at \(i)")
            XCTAssertLessThanOrEqual(abs(left[i]), 1.0, "Left sample exceeded [-1, 1] at \(i)")
            XCTAssertLessThanOrEqual(abs(right[i]), 1.0, "Right sample exceeded [-1, 1] at \(i)")
            peakAbs = max(peakAbs, max(abs(left[i]), abs(right[i])))
        }
        XCTAssertGreaterThan(peakAbs, 0.5, "Expected active limited audio energy")
    }

    // MARK: - 5. NaN / ±Infinity Injection Self-Healing

    func testNanAndInfinityInjectionSelfHealsImmediately() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)

        var params = breeze_dsp_params_default()
        params.effectEnabled = true
        params.eqGainDb.5 = 6.0
        params.bassBoost = 80
        params.vocalClarity = 60
        params.reverbMode = UInt8(BREEZE_REVERB_CONCERT_HALL)
        params.reverbWet = 70
        breeze_dsp_update_params(handle, &params)

        // Block 1: inject NaN, +Inf, -Inf directly into active DSP + Reverb feedback
        var poisonL: [Float] = Array(repeating: 0.2, count: 512)
        var poisonR: [Float] = Array(repeating: -0.2, count: 512)
        poisonL[10] = .nan
        poisonL[50] = .infinity
        poisonL[120] = -.infinity
        poisonR[15] = -.infinity
        poisonR[77] = .nan
        poisonR[200] = .infinity

        processStereo(handle, left: &poisonL, right: &poisonR)

        for i in 0..<poisonL.count {
            XCTAssertTrue(poisonL[i].isFinite, "Poisoned left output not finite at \(i)")
            XCTAssertTrue(poisonR[i].isFinite, "Poisoned right output not finite at \(i)")
            XCTAssertLessThanOrEqual(abs(poisonL[i]), 1.0)
            XCTAssertLessThanOrEqual(abs(poisonR[i]), 1.0)
        }

        // Block 2: subsequent clean sine wave must remain completely finite & healthy (no filter poisoning)
        var cleanL = makeSine(frequencyHz: 1_000.0, amplitude: 0.3, frameCount: 2_048)
        var cleanR = makeSine(frequencyHz: 1_000.0, amplitude: 0.3, frameCount: 2_048)
        processStereo(handle, left: &cleanL, right: &cleanR)

        for i in 0..<cleanL.count {
            XCTAssertTrue(cleanL[i].isFinite)
            XCTAssertTrue(cleanR[i].isFinite)
            XCTAssertLessThanOrEqual(abs(cleanL[i]), 1.0)
            XCTAssertLessThanOrEqual(abs(cleanR[i]), 1.0)
        }
        XCTAssertGreaterThan(rms(cleanL, start: 512), 0.1)
    }

    // MARK: - 6. Car Cabin Driver Sweet Spot ITD (2.25ms -> ~108 samples @ 48kHz) & Nav Spectral Duck

    func testCarDriverSweetSpotItdDelayAt48kHz() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)

        var params = breeze_dsp_params_default()
        params.carCabinActive = true
        params.carLeftItdDelayMs = 2.25
        params.antiClipEnabled = false
        breeze_dsp_update_params(handle, &params)

        let impulseIndex = 16
        let frameCount = 512
        var left = [Float](repeating: 0.0, count: frameCount)
        var right = [Float](repeating: 0.0, count: frameCount)
        left[impulseIndex] = 0.8
        right[impulseIndex] = 0.8

        processStereo(handle, left: &left, right: &right)

        var leftPeakIdx = 0
        var leftPeakVal: Float = 0.0
        var rightPeakIdx = 0
        var rightPeakVal: Float = 0.0
        for i in 0..<frameCount {
            if abs(left[i]) > leftPeakVal {
                leftPeakVal = abs(left[i])
                leftPeakIdx = i
            }
            if abs(right[i]) > rightPeakVal {
                rightPeakVal = abs(right[i])
                rightPeakIdx = i
            }
        }

        XCTAssertEqual(rightPeakIdx, impulseIndex)
        XCTAssertEqual(leftPeakIdx - rightPeakIdx, 108)
        XCTAssertEqual(leftPeakVal, 0.8, accuracy: 1e-4)
        XCTAssertEqual(rightPeakVal, 0.8, accuracy: 1e-4)
    }

    func testCarNavSpectralDuckAttenuates1850Hz() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)

        var params = breeze_dsp_params_default()
        params.carNavSpectralDuckActive = true
        params.playbackDuckGain = 1.0
        params.antiClipEnabled = false
        breeze_dsp_update_params(handle, &params)

        let frameCount = 4_800
        let input = makeSine(frequencyHz: 1_850.0, amplitude: 0.4, frameCount: frameCount)
        var left = input
        var right = input
        processStereo(handle, left: &left, right: &right)

        let inRms = rms(input, start: frameCount - 1_024)
        let outRms = rms(left, start: frameCount - 1_024)
        let gainDb = 20.0 * log10(outRms / inRms)
        XCTAssertEqual(gainDb, -3.5, accuracy: 0.25)
    }

    // MARK: - 7. Tri-Band Telemetry Toggle & Frequency Separation

    func testTriBandTelemetryEnableDisableAndSeparation() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)

        // Disabled by default: processing loud audio must leave telemetry at 0
        XCTAssertFalse(breeze_dsp_is_telemetry_enabled(handle))
        var toneL = makeSine(frequencyHz: 1_000.0, amplitude: 0.6, frameCount: 2_048)
        var toneR = toneL
        processStereo(handle, left: &toneL, right: &toneR)
        let offSnap = breeze_dsp_read_telemetry(handle)
        XCTAssertEqual(offSnap.lowEnergy, 0.0)
        XCTAssertEqual(offSnap.midEnergy, 0.0)
        XCTAssertEqual(offSnap.highEnergy, 0.0)

        // Enable telemetry: test bass dominance (60 Hz)
        breeze_dsp_set_telemetry_enabled(handle, true)
        for _ in 0..<8 {
            var bassL = makeSine(frequencyHz: 60.0, amplitude: 0.5, frameCount: 1_024)
            var bassR = bassL
            processStereo(handle, left: &bassL, right: &bassR)
        }
        let bassSnap = breeze_dsp_read_telemetry(handle)
        XCTAssertGreaterThan(bassSnap.lowEnergy, bassSnap.midEnergy)
        XCTAssertGreaterThan(bassSnap.lowEnergy, bassSnap.highEnergy)

        // Reset and test mid dominance (1000 Hz)
        breeze_dsp_reset(handle)
        for _ in 0..<8 {
            var midL = makeSine(frequencyHz: 1_000.0, amplitude: 0.5, frameCount: 1_024)
            var midR = midL
            processStereo(handle, left: &midL, right: &midR)
        }
        let midSnap = breeze_dsp_read_telemetry(handle)
        XCTAssertGreaterThan(midSnap.midEnergy, midSnap.lowEnergy)
        XCTAssertGreaterThan(midSnap.midEnergy, midSnap.highEnergy)

        // Reset and test high dominance (8000 Hz)
        breeze_dsp_reset(handle)
        for _ in 0..<8 {
            var highL = makeSine(frequencyHz: 8_000.0, amplitude: 0.5, frameCount: 1_024)
            var highR = highL
            processStereo(handle, left: &highL, right: &highR)
        }
        let highSnap = breeze_dsp_read_telemetry(handle)
        XCTAssertGreaterThan(highSnap.highEnergy, highSnap.lowEnergy)
        XCTAssertGreaterThan(highSnap.highEnergy, highSnap.midEnergy)

        // Disable telemetry: must clear to 0 and stay 0 on subsequent audio
        breeze_dsp_set_telemetry_enabled(handle, false)
        var afterL = makeSine(frequencyHz: 1_000.0, amplitude: 0.8, frameCount: 1_024)
        var afterR = afterL
        processStereo(handle, left: &afterL, right: &afterR)
        let disabledSnap = breeze_dsp_read_telemetry(handle)
        XCTAssertEqual(disabledSnap.lowEnergy, 0.0)
        XCTAssertEqual(disabledSnap.midEnergy, 0.0)
        XCTAssertEqual(disabledSnap.highEnergy, 0.0)
    }

    // MARK: - 8. 4-Channel Procedural Ambient Sound Synthesizer

    func testAmbientFourChannelsIndependentSilenceAndClickFreeSwitching() {
        guard let engine = breeze_ambient_create(Self.sampleRate) else {
            XCTFail("Expected non-null ambient engine handle")
            return
        }
        defer { breeze_ambient_destroy(engine) }

        // Default muted state produces exact zero silence
        var mono = [Float](repeating: 1.0, count: 1_024)
        mono.withUnsafeMutableBufferPointer { buf in
            breeze_ambient_process_mono_f32(engine, buf.baseAddress, UInt32(buf.count))
        }
        XCTAssertTrue(mono.allSatisfy { $0 == 0.0 })

        // Verify each of the 4 channels independently produces non-zero bounded stereo output
        let channelConfigs: [(String, BreezeAmbientParams)] = [
            ("rain", BreezeAmbientParams(masterEnabled: true, rainLevel: 0.8, vinylLevel: 0.0, campfireLevel: 0.0, oceanLevel: 0.0, duckScale: 1.0)),
            ("vinyl", BreezeAmbientParams(masterEnabled: true, rainLevel: 0.0, vinylLevel: 0.8, campfireLevel: 0.0, oceanLevel: 0.0, duckScale: 1.0)),
            ("campfire", BreezeAmbientParams(masterEnabled: true, rainLevel: 0.0, vinylLevel: 0.0, campfireLevel: 0.8, oceanLevel: 0.0, duckScale: 1.0)),
            ("ocean", BreezeAmbientParams(masterEnabled: true, rainLevel: 0.0, vinylLevel: 0.0, campfireLevel: 0.0, oceanLevel: 0.8, duckScale: 1.0))
        ]

        for (name, config) in channelConfigs {
            var cfg = config
            breeze_ambient_reset(engine)
            breeze_ambient_update_params(engine, &cfg)

            var left = [Float](repeating: 0.0, count: 4_096)
            var right = [Float](repeating: 0.0, count: 4_096)
            left.withUnsafeMutableBufferPointer { lBuf in
                right.withUnsafeMutableBufferPointer { rBuf in
                    breeze_ambient_process_stereo_f32(engine, lBuf.baseAddress, rBuf.baseAddress, UInt32(lBuf.count))
                }
            }

            // Smooth start ramp: first sample must start near zero (no start click/pop)
            XCTAssertLessThan(abs(left[0]), 0.01, "\(name) left start click detected")
            XCTAssertLessThan(abs(right[0]), 0.01, "\(name) right start click detected")

            for i in 0..<left.count {
                XCTAssertTrue(left[i].isFinite, "\(name) non-finite left sample")
                XCTAssertTrue(right[i].isFinite, "\(name) non-finite right sample")
                XCTAssertLessThanOrEqual(abs(left[i]), 0.75, "\(name) left exceeded ceiling")
                XCTAssertLessThanOrEqual(abs(right[i]), 0.75, "\(name) right exceeded ceiling")
            }

            XCTAssertGreaterThan(rms(left, start: 1_024), 0.001, "\(name) left expected non-zero energy")
            XCTAssertGreaterThan(rms(right, start: 1_024), 0.001, "\(name) right expected non-zero energy")
            // Stereo voices use distinct deterministic seeds so L != R
            XCTAssertNotEqual(left, right, "\(name) expected decorrelated stereo output")
        }

        // Test click-free fade-out to exact zero silence when toggling masterEnabled -> false
        breeze_ambient_reset(engine)
        var activeOcean = BreezeAmbientParams(
            masterEnabled: true,
            rainLevel: 0.0,
            vinylLevel: 0.0,
            campfireLevel: 0.0,
            oceanLevel: 0.8,
            duckScale: 1.0
        )
        breeze_ambient_update_params(engine, &activeOcean)

        var steady = [Float](repeating: 0.0, count: 4_096)
        steady.withUnsafeMutableBufferPointer { buf in
            breeze_ambient_process_mono_f32(engine, buf.baseAddress, UInt32(buf.count))
        }
        let lastBeforeMute = steady[steady.count - 1]

        var muted = activeOcean
        muted.masterEnabled = false
        breeze_ambient_update_params(engine, &muted)

        var fadeOut = [Float](repeating: 0.0, count: 2_048)
        fadeOut.withUnsafeMutableBufferPointer { buf in
            breeze_ambient_process_mono_f32(engine, buf.baseAddress, UInt32(buf.count))
        }
        // Boundary jump must stay small (no step pop)
        XCTAssertLessThan(abs(fadeOut[0] - lastBeforeMute), 0.15)
        // After 20ms ramp (~960 frames at 48 kHz), tail must settle to exact zero silence
        for i in 1_024..<fadeOut.count {
            XCTAssertEqual(fadeOut[i], 0.0)
        }

        // Subsequent block while closed must remain exact zero silence
        var silent = [Float](repeating: 1.0, count: 1_024)
        silent.withUnsafeMutableBufferPointer { buf in
            breeze_ambient_process_mono_f32(engine, buf.baseAddress, UInt32(buf.count))
        }
        XCTAssertTrue(silent.allSatisfy { $0 == 0.0 })
    }

    // MARK: - 9. Loudness Enhancer Gain (loudnessGainMb) & Pure-Bypass Invariant

    func testLoudnessGainMbExitsPureBypassAndAppliesExpectedGain() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)

        var params = breeze_dsp_params_default()
        params.effectEnabled = true
        params.antiClipEnabled = false
        params.loudnessGainMb = 0
        breeze_dsp_update_params(handle, &params)
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))

        // 1000 mB -> (1000 / 100) * 0.45 dB = +4.5 dB
        params.loudnessGainMb = 1_000
        breeze_dsp_update_params(handle, &params)
        XCTAssertFalse(breeze_dsp_is_pure_bypass(handle))

        let frameCount = 4_800
        let input = makeSine(frequencyHz: 1_000.0, amplitude: 0.2, frameCount: frameCount)
        var left = input
        var right = input
        processStereo(handle, left: &left, right: &right)

        let inRms = rms(input, start: frameCount - 960)
        let outRms = rms(left, start: frameCount - 960)
        let measuredDb = 20.0 * log10(outRms / inRms)
        XCTAssertEqual(measuredDb, 4.5, accuracy: 0.25)

        // Resetting back to 0 mB restores pure bypass
        params.loudnessGainMb = 0
        breeze_dsp_update_params(handle, &params)
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))
    }

    // MARK: - 10. 513-bin Hermitian UPOLS Stereo Convolver, Anti-Pop & Crossfade Envelopes (Phase 2)

    func testConvolverAdaptivePartitionCaps() {
        XCTAssertEqual(breeze_dsp_convolver_max_partitions_for_rate(44_100.0), 96)
        XCTAssertEqual(breeze_dsp_convolver_max_partitions_for_rate(48_000.0), 96)
        XCTAssertEqual(breeze_dsp_convolver_max_partitions_for_rate(88_200.0), 48)
        XCTAssertEqual(breeze_dsp_convolver_max_partitions_for_rate(96_000.0), 48)
        XCTAssertEqual(breeze_dsp_convolver_max_partitions_for_rate(192_000.0), 32)
        XCTAssertEqual(breeze_dsp_convolver_max_partitions_for_rate(384_000.0), 32)
    }

    func testConvolverAsymmetricDelayedImpulseAndPureBypassLifecycle() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)

        // Enabling convolverRequested without any loaded IR must remain pure bypass
        var params = breeze_dsp_params_default()
        params.effectEnabled = true
        params.antiClipEnabled = false
        params.convolverEnabled = true
        params.irsWetMix = 1_000
        breeze_dsp_update_params(handle, &params)
        XCTAssertFalse(breeze_dsp_has_impulse_response(handle))
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))

        // Build stereo asymmetric delayed impulse: L tap at index 20, R tap at index 45
        var irL = [Float](repeating: 0.0, count: 128)
        var irR = [Float](repeating: 0.0, count: 128)
        irL[20] = 1.0
        irR[45] = 1.0

        let loaded = irL.withUnsafeBufferPointer { lBuf in
            irR.withUnsafeBufferPointer { rBuf in
                breeze_dsp_set_impulse_response(
                    handle,
                    lBuf.baseAddress,
                    rBuf.baseAddress,
                    UInt32(irL.count),
                    Self.sampleRate
                )
            }
        }
        XCTAssertTrue(loaded)
        XCTAssertTrue(breeze_dsp_has_impulse_response(handle))
        XCTAssertFalse(breeze_dsp_is_pure_bypass(handle))

        // Feed warm-up silence to settle wetMix ramp, then an impulse at sample 64 of the stimulus block
        var warmL = [Float](repeating: 0.0, count: 4_096)
        var warmR = [Float](repeating: 0.0, count: 4_096)
        processStereo(handle, left: &warmL, right: &warmR)

        let totalFrames = 2_048
        let inputIdx = 64
        var sigL = [Float](repeating: 0.0, count: totalFrames)
        var sigR = [Float](repeating: 0.0, count: totalFrames)
        sigL[inputIdx] = 0.5
        sigR[inputIdx] = 0.5
        processStereo(handle, left: &sigL, right: &sigR)

        var peakIdxL = 0
        var peakValL: Float = 0.0
        var peakIdxR = 0
        var peakValR: Float = 0.0
        for i in 0..<totalFrames {
            XCTAssertTrue(sigL[i].isFinite)
            XCTAssertTrue(sigR[i].isFinite)
            if abs(sigL[i]) > peakValL {
                peakValL = abs(sigL[i])
                peakIdxL = i
            }
            if abs(sigR[i]) > peakValR {
                peakValR = abs(sigR[i])
                peakIdxR = i
            }
        }

        // Exact UPOLS latency (512) + IR tap offset (L=+20 -> 596, R=+45 -> 621, diff = 25 samples)
        XCTAssertEqual(peakIdxL, inputIdx + 512 + 20)
        XCTAssertEqual(peakIdxR, inputIdx + 512 + 45)
        XCTAssertEqual(peakIdxR - peakIdxL, 25)
        XCTAssertGreaterThan(peakValL, 0.2)
        XCTAssertGreaterThan(peakValR, 0.2)

        // Clearing IR lock-free restores pure bypass cleanly
        breeze_dsp_clear_impulse_response(handle)
        XCTAssertFalse(breeze_dsp_has_impulse_response(handle))
        XCTAssertTrue(breeze_dsp_is_pure_bypass(handle))
    }

    func testConvolverResamplesCleanlyAcrossSampleRateReconfigurations() {
        guard let handle = breeze_dsp_create(44_100.0) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)
        var params = breeze_dsp_params_default()
        params.effectEnabled = true
        params.convolverEnabled = true
        params.irsWetMix = 850
        breeze_dsp_update_params(handle, &params)

        // Short decaying stereo IR at 44.1 kHz
        var irL = [Float](repeating: 0.0, count: 1_024)
        var irR = [Float](repeating: 0.0, count: 1_024)
        for i in 0..<irL.count {
            let env = Float(exp(-Double(i) / 180.0))
            irL[i] = env * (i == 0 ? 1.0 : 0.15 * Float(sin(Double(i) * 0.25)))
            irR[i] = env * (i == 0 ? 1.0 : 0.15 * Float(cos(Double(i) * 0.21)))
        }
        let ok = irL.withUnsafeBufferPointer { lBuf in
            irR.withUnsafeBufferPointer { rBuf in
                breeze_dsp_set_impulse_response(handle, lBuf.baseAddress, rBuf.baseAddress, UInt32(irL.count), 44_100.0)
            }
        }
        XCTAssertTrue(ok)

        for targetRate in [96_000.0, 192_000.0] {
            breeze_dsp_configure(handle, targetRate)
            var left = makeSine(frequencyHz: 440.0, amplitude: 0.35, frameCount: 2_048, sampleRate: targetRate)
            var right = makeSine(frequencyHz: 660.0, amplitude: 0.35, frameCount: 2_048, sampleRate: targetRate)
            processStereo(handle, left: &left, right: &right)
            for i in 0..<left.count {
                XCTAssertTrue(left[i].isFinite)
                XCTAssertTrue(right[i].isFinite)
                XCTAssertLessThanOrEqual(abs(left[i]), 1.0)
                XCTAssertLessThanOrEqual(abs(right[i]), 1.0)
            }
            XCTAssertGreaterThan(rms(left, start: 1_024), 0.05)
        }
    }

    func testAntiPopFadeInAndEqualPowerCrossfadeEnvelopes() {
        guard let handle = breeze_dsp_create(Self.sampleRate) else {
            XCTFail("Expected non-null DSP engine handle")
            return
        }
        defer { breeze_dsp_destroy(handle) }

        breeze_dsp_set_bypass(handle, false)

        // 1. Anti-pop raised-cosine fade-in runs smoothly even in flat pure-bypass mode
        breeze_dsp_request_anti_pop_fade_in(handle, 40) // 1920 frames @ 48 kHz
        var left = [Float](repeating: 0.5, count: 2_400)
        var right = [Float](repeating: 0.5, count: 2_400)
        processStereo(handle, left: &left, right: &right)

        XCTAssertLessThan(abs(left[0]), 0.005, "Raised-cosine fade-in must begin at zero")
        XCTAssertEqual(left[960], 0.25, accuracy: 0.02, "Midpoint of raised-cosine should be 0.5 * amplitude")
        XCTAssertEqual(left[2_300], 0.5, accuracy: 1e-4, "Post-fade must settle to exact unity")

        // 2. Equal-power crossfade fade-out decays via cos(t*pi/2) and holds exact zero tail
        breeze_dsp_arm_crossfade_gain(handle, false, 100) // 4800 frames @ 48 kHz
        var fadeL = [Float](repeating: 0.8, count: 5_400)
        var fadeR = [Float](repeating: 0.8, count: 5_400)
        processStereo(handle, left: &fadeL, right: &fadeR)

        XCTAssertEqual(fadeL[0], 0.8, accuracy: 0.01)
        let expectedMid = Float(0.8 * cos(Double.pi * 0.25))
        XCTAssertEqual(fadeL[2_400], expectedMid, accuracy: 0.02)
        for i in 4_850..<5_400 {
            XCTAssertEqual(fadeL[i], 0.0, "Held-zero tail must stay silent after fade-out completes")
            XCTAssertEqual(fadeR[i], 0.0)
        }

        // Clearing crossfade restores unity immediately
        breeze_dsp_clear_crossfade_gain(handle)
        var unityL = [Float](repeating: 0.4, count: 128)
        var unityR = [Float](repeating: 0.4, count: 128)
        processStereo(handle, left: &unityL, right: &unityR)
        XCTAssertEqual(unityL[64], 0.4, accuracy: 1e-5)
    }
}
