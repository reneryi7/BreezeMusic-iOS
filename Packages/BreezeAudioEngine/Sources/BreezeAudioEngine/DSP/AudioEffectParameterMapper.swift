import BreezeCore
import BreezeDspCore
import Foundation

/// Precision parameter mapper translating domain `BreezeCore.AudioEffectConfig`,
/// `CarCabinDspOverlay`, ReplayGain, ducking, and `AmbientMixerState` models into the
/// plain-C 64-bit `BreezeDspParams` & `BreezeAmbientParams` ABI structs.
public enum AudioEffectParameterMapper: Sendable {

    /// Maps `AudioEffectConfig` and live playback/cabin overlays into the full 38-field `BreezeDspParams`.
    ///
    /// Unit conversions strictly aligned with `BreezeCore` (Android v1.6.1 scale) and `BreezeDspCore` C++17 kernel:
    /// - `tenBandLevels` (millibels, -1000..+1000) -> `eqGainDb` (dB, -10.0..+10.0, safely clamped -12..+12)
    /// - Permille strengths (`0..1000`) -> `BreezeDspParams` percentage fields (`0..100`)
    /// - `surroundRotationSpeed` (`0..100`) -> `rotationSpeed` (`0..100`)
    /// - `reverbMode` -> exact `BREEZE_REVERB_*` enum constant matching `SchroederReverb.hpp` acoustic tables
    public static func mapDspParams(
        config: AudioEffectConfig,
        carCabinOverlay: CarCabinDspOverlay = .disabled,
        trackReplayGainDb: Float = 0.0,
        playbackDuckGain: Float = 1.0,
        navSpectralDuckActive: Bool = false
    ) -> BreezeDspParams {
        var params = breeze_dsp_params_default()

        let abBypass = config.isAbBypassActive
        let isPresetActive = config.activeSourceType != .builtinPreset || config.currentPreset != .off
        let effectActive = config.isEnabled && isPresetActive && !abBypass
        params.effectEnabled = effectActive

        // 1. 10-band Parametric Equalizer
        var gainsDb = [Float](repeating: 0.0, count: 10)
        var centersHz = AudioEffectConfig.defaultTenBandHz
        var qFactors = AudioEffectConfig.defaultTenBandQ
        var filterTypes = [UInt8](repeating: UInt8(BREEZE_PEQ_FILTER_PEAK), count: 10)

        for i in 0 ..< 10 {
            if config.tenBandLevels.indices.contains(i) {
                let db = Float(config.tenBandLevels[i]) / 100.0
                gainsDb[i] = db.isFinite ? clampFloat(db, min: -12.0, max: 12.0) : 0.0
            }
            if config.tenBandCenterHz.indices.contains(i) {
                let fc = config.tenBandCenterHz[i]
                if fc.isFinite && fc >= 20.0 && fc <= 20_000.0 {
                    centersHz[i] = fc
                }
            }
            if config.tenBandQFactors.indices.contains(i) {
                let q = config.tenBandQFactors[i]
                if q.isFinite && q > 0.0 {
                    qFactors[i] = clampFloat(q, min: 0.30, max: 8.0)
                }
            }
            if config.tenBandFilterTypes.indices.contains(i) {
                filterTypes[i] = mapPeqFilterType(config.tenBandFilterTypes[i])
            }
        }

        params.eqGainDb = makeFloat10(gainsDb)
        params.eqCenterHz = makeFloat10(centersHz)
        params.eqQ = makeFloat10(qFactors)
        params.eqFilterType = makeUInt810(filterTypes)

        // 2. Independent 2nd-order Butterworth boundary filters
        params.highPassCutoffHz = Int32(config.highPassCutoffHz < 20 ? 0 : min(max(config.highPassCutoffHz, 20), 120))
        params.lowPassCutoffHz = Int32(min(max(config.lowPassCutoffHz, 8_000), 20_000))

        // 3. Preamp, channel balance, loudness, ReplayGain & ducking
        let safePreamp = config.preampGainDb.isFinite ? clampFloat(config.preampGainDb, min: -12.0, max: 12.0) : 0.0
        let safeBalance = config.channelBalance.isFinite ? clampFloat(config.channelBalance, min: -1.0, max: 1.0) : 0.0
        let safeReplayGain: Float = (!abBypass && trackReplayGainDb.isFinite)
            ? clampFloat(trackReplayGainDb, min: -15.0, max: 12.0)
            : 0.0
        let safeDuck: Float = playbackDuckGain.isFinite
            ? clampFloat(playbackDuckGain, min: 0.10, max: 1.0)
            : 1.0

        params.preampDb = effectActive ? safePreamp : 0.0
        params.loudnessGainMb = effectActive ? Int32(min(max(config.loudnessGainMb, 0), 1500)) : 0
        params.channelBalance = abBypass ? 0.0 : safeBalance
        params.antiClipEnabled = config.antiClippingEnabled
        params.eqLoudnessEnabled = config.equalLoudnessCompensation && !abBypass
        params.volumeNormalizationEnabled = config.volumeNormalizationEnabled && !abBypass
        params.trackReplayGainDb = safeReplayGain
        params.playbackDuckGain = safeDuck

        // 4. Pure LTI sub-bass & transient shaping (0..1000 -> 0..100)
        params.bassBoost = permilleToPercentInt32(config.bassBoostStrength)
        params.bassPunch = permilleToPercentInt32(config.bassPunchStrength)
        params.bassCutoffHz = Int32(min(max(config.bassCutoffHz, 40), 120))
        params.transientAttack = permilleToPercentInt32(config.transientAttackStrength)

        // 5. Pure LTI vocal clarity, 6.2 kHz de-esser, air exciter & analog warmth (0..1000 -> 0..100)
        params.vocalClarity = permilleToPercentInt32(config.vocalClarityStrength)
        params.deEsser = permilleToPercentInt32(config.deEsserStrength)
        params.airExciter = permilleToPercentInt32(config.trebleAirStrength)
        params.warmth = permilleToPercentInt32(config.analogWarmthStrength)

        // 6. Spatial soundstage & 360-degree rotation
        params.stereoWidth = permilleToPercentInt32(config.virtualizerStrength)
        params.stageDepth = permilleToPercentInt32(config.soundstageDepthStrength)
        params.crossfeed = permilleToPercentInt32(config.crossfeedStrength)
        params.rotationSpeed = Int32(min(max(config.surroundRotationSpeed, 0), 100))

        // 7. Stereo Schroeder reverb + 513-bin UPOLS FFT Convolution
        params.reverbMode = mapReverbMode(config.reverbMode)
        params.reverbWet = permilleToPercentInt32(config.reverbWetMix)
        params.reverbPreDelayMs = Int32(min(max(config.reverbPreDelayMs, 0), 80))
        params.reverbDamp = permilleToPercentInt32(config.reverbDamping)
        params.convolverEnabled = effectActive && config.isOfficialIrsActive
        params.irsWetMix = Int32(min(max(config.irsWetMix, 0), 1000))

        // 8. 64-bit Car cabin acoustic overlay + 1.85 kHz navigation vocal spectral ducking
        let cabinActive = carCabinOverlay.active && carCabinOverlay.mode != .directBypass && !abBypass
        params.carCabinActive = cabinActive
        if cabinActive {
            params.carLeftItdDelayMs = sanitizeFinite(carCabinOverlay.leftChannelItdDelayMs, min: 0.0, max: 10.0)
            params.carRightDistanceTrimDb = sanitizeFinite(carCabinOverlay.rightDistanceTrimDb, min: -12.0, max: 12.0)
            params.carStageLiftDb = sanitizeFinite(carCabinOverlay.stageLiftDb, min: -12.0, max: 12.0)
            params.carRoadNoiseSubBoostDb = sanitizeFinite(carCabinOverlay.roadNoiseSubBoostDb, min: -12.0, max: 12.0)
            params.carDoorAntiBoomCutDb = sanitizeFinite(carCabinOverlay.doorAntiBoomCutDb, min: -12.0, max: 12.0)
            params.carStereoWidthBoost = sanitizeFinite(carCabinOverlay.stereoWidthBoost, min: 0.0, max: 0.50)
        } else {
            params.carLeftItdDelayMs = 0.0
            params.carRightDistanceTrimDb = 0.0
            params.carStageLiftDb = 0.0
            params.carRoadNoiseSubBoostDb = 0.0
            params.carDoorAntiBoomCutDb = 0.0
            params.carStereoWidthBoost = 0.0
        }
        params.carNavSpectralDuckActive = navSpectralDuckActive && !abBypass

        return params
    }

    /// Analytical 10-band PEQ + HPF/LPF frequency response curve (dB) computed by the C++17 DSP kernel.
    public static func computePeqCurveDb(
        config: AudioEffectConfig,
        sampleRate: Double = 48_000.0,
        frequenciesHz: [Float]
    ) -> [Float] {
        guard !frequenciesHz.isEmpty else { return [] }
        if config.isAbBypassActive {
            return Array(repeating: 0.0, count: frequenciesHz.count)
        }
        var params = mapDspParams(config: config)
        // Allow live PEQ graph preview even if preset is flat/custom as long as user is inspecting curve.
        if !params.effectEnabled && config.isEnabled && config.currentPreset != .off {
            params.effectEnabled = true
        }
        var output = [Float](repeating: 0.0, count: frequenciesHz.count)
        frequenciesHz.withUnsafeBufferPointer { freqPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                guard let fBase = freqPtr.baseAddress, let oBase = outPtr.baseAddress else { return }
                breeze_dsp_compute_peq_response_db(
                    &params,
                    sampleRate,
                    fBase,
                    oBase,
                    UInt32(frequenciesHz.count)
                )
            }
        }
        return output
    }

    /// Evaluates whether the mapped parameters result in zero-modification pure bypass.
    public static func isPureBypass(
        config: AudioEffectConfig,
        carCabinOverlay: CarCabinDspOverlay = .disabled,
        trackReplayGainDb: Float = 0.0,
        playbackDuckGain: Float = 1.0,
        navSpectralDuckActive: Bool = false
    ) -> Bool {
        let p = mapDspParams(
            config: config,
            carCabinOverlay: carCabinOverlay,
            trackReplayGainDb: trackReplayGainDb,
            playbackDuckGain: playbackDuckGain,
            navSpectralDuckActive: navSpectralDuckActive
        )
        if p.effectEnabled {
            let gains = [
                p.eqGainDb.0, p.eqGainDb.1, p.eqGainDb.2, p.eqGainDb.3, p.eqGainDb.4,
                p.eqGainDb.5, p.eqGainDb.6, p.eqGainDb.7, p.eqGainDb.8, p.eqGainDb.9
            ]
            let types = [
                p.eqFilterType.0, p.eqFilterType.1, p.eqFilterType.2, p.eqFilterType.3, p.eqFilterType.4,
                p.eqFilterType.5, p.eqFilterType.6, p.eqFilterType.7, p.eqFilterType.8, p.eqFilterType.9
            ]
            for i in 0 ..< 10 {
                if types[i] == UInt8(BREEZE_PEQ_FILTER_NOTCH) || types[i] == UInt8(BREEZE_PEQ_FILTER_BAND_PASS) {
                    return false
                }
                if abs(gains[i]) >= 0.04 { return false }
            }
            if p.highPassCutoffHz >= 16 || (p.lowPassCutoffHz >= 200 && p.lowPassCutoffHz < 20_000) { return false }
            if abs(p.preampDb) >= 0.04 { return false }
            if p.loudnessGainMb >= 10 { return false }
            if p.bassBoost > 0 || p.bassPunch > 0 || p.transientAttack > 0 { return false }
            if p.vocalClarity > 0 || p.deEsser > 0 || p.airExciter > 0 || p.warmth > 0 { return false }
            if p.stereoWidth > 0 || p.stageDepth > 0 || p.crossfeed > 0 || p.rotationSpeed > 0 { return false }
            if p.reverbMode >= 1 && p.reverbMode <= 6 && p.reverbWet > 0 { return false }
            if p.convolverEnabled && p.irsWetMix > 0 { return false }
        }
        if p.carCabinActive { return false }
        if p.carNavSpectralDuckActive || p.eqLoudnessEnabled || p.volumeNormalizationEnabled { return false }
        if abs(p.channelBalance) >= 0.01 { return false }
        if abs(p.trackReplayGainDb) >= 0.05 { return false }
        if p.playbackDuckGain < 0.99 { return false }
        return true
    }

    /// Maps `AmbientMixerState` and current playback state to the C `BreezeAmbientParams` snapshot.
    public static func mapAmbientParams(
        state: AmbientMixerState,
        isMusicPlaying: Bool,
        duckScale: Float = 1.0
    ) -> BreezeAmbientParams {
        var params = breeze_ambient_params_default()
        let shouldSound = state.masterEnabled && state.hasActiveChannel && (!state.syncWithMusic || isMusicPlaying)
        params.masterEnabled = shouldSound
        params.rainLevel = sanitizeFinite(state.rainLevel, min: 0.0, max: 1.0)
        params.vinylLevel = sanitizeFinite(state.vinylLevel, min: 0.0, max: 1.0)
        params.campfireLevel = sanitizeFinite(state.campfireLevel, min: 0.0, max: 1.0)
        params.oceanLevel = sanitizeFinite(state.oceanLevel, min: 0.0, max: 1.0)
        params.duckScale = sanitizeFinite(duckScale, min: 0.0, max: 1.0)
        return params
    }

    // MARK: - Internal Mapping Helpers

    public static func mapPeqFilterType(_ type: PeqFilterType) -> UInt8 {
        switch type {
        case .peak: return UInt8(BREEZE_PEQ_FILTER_PEAK)
        case .lowShelf: return UInt8(BREEZE_PEQ_FILTER_LOW_SHELF)
        case .highShelf: return UInt8(BREEZE_PEQ_FILTER_HIGH_SHELF)
        case .notch: return UInt8(BREEZE_PEQ_FILTER_NOTCH)
        case .bandPass: return UInt8(BREEZE_PEQ_FILTER_BAND_PASS)
        }
    }

    public static func mapReverbMode(_ mode: ReverbMode) -> UInt8 {
        switch mode {
        case .none: return UInt8(BREEZE_REVERB_NONE)
        case .smallRoom: return UInt8(BREEZE_REVERB_SMALL_ROOM)
        case .mediumRoom: return UInt8(BREEZE_REVERB_MEDIUM_ROOM)
        case .largeRoom: return UInt8(BREEZE_REVERB_LIVE_STAGE)
        case .mediumHall: return UInt8(BREEZE_REVERB_CONCERT_HALL)
        case .largeHall: return UInt8(BREEZE_REVERB_CATHEDRAL)
        case .plate: return UInt8(BREEZE_REVERB_PLATE)
        }
    }

    private static func permilleToPercentInt32(_ permille: Int) -> Int32 {
        let clamped = min(max(permille, 0), 1000)
        let pct = Int((Double(clamped) / 10.0).rounded())
        return Int32(min(max(pct, 0), 100))
    }

    private static func clampFloat(_ value: Float, min lower: Float, max upper: Float) -> Float {
        Swift.min(Swift.max(value, lower), upper)
    }

    private static func sanitizeFinite(_ value: Float, min lower: Float, max upper: Float) -> Float {
        value.isFinite ? clampFloat(value, min: lower, max: upper) : lower
    }

    private static func makeFloat10(_ a: [Float]) -> (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) {
        (
            a.indices.contains(0) ? a[0] : 0,
            a.indices.contains(1) ? a[1] : 0,
            a.indices.contains(2) ? a[2] : 0,
            a.indices.contains(3) ? a[3] : 0,
            a.indices.contains(4) ? a[4] : 0,
            a.indices.contains(5) ? a[5] : 0,
            a.indices.contains(6) ? a[6] : 0,
            a.indices.contains(7) ? a[7] : 0,
            a.indices.contains(8) ? a[8] : 0,
            a.indices.contains(9) ? a[9] : 0
        )
    }

    private static func makeUInt810(_ a: [UInt8]) -> (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) {
        (
            a.indices.contains(0) ? a[0] : 0,
            a.indices.contains(1) ? a[1] : 0,
            a.indices.contains(2) ? a[2] : 0,
            a.indices.contains(3) ? a[3] : 0,
            a.indices.contains(4) ? a[4] : 0,
            a.indices.contains(5) ? a[5] : 0,
            a.indices.contains(6) ? a[6] : 0,
            a.indices.contains(7) ? a[7] : 0,
            a.indices.contains(8) ? a[8] : 0,
            a.indices.contains(9) ? a[9] : 0
        )
    }
}
