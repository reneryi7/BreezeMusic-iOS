#include "MasteringDspEngine.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace breeze {
namespace dsp {

namespace {

constexpr std::array<float, 10> kDefaultTenBandHz = {
    31.25f, 62.5f, 125.0f, 250.0f, 500.0f, 1000.0f, 2000.0f, 4000.0f, 8000.0f, 16000.0f
};

constexpr std::array<float, 14> kProbeFreqsHz = {
    31.5f, 45.0f, 63.0f, 90.0f, 125.0f, 175.0f, 250.0f,
    500.0f, 1000.0f, 2750.0f, 4000.0f, 8000.0f, 12500.0f, 16000.0f
};

inline bool hasActiveNonConvolverEffectStage(const BreezeDspParams &p) noexcept {
    if (!p.effectEnabled) {
        return false;
    }
    for (uint32_t i = 0U; i < 10U; ++i) {
        const uint8_t fType = p.eqFilterType[i];
        if (fType == BREEZE_PEQ_FILTER_NOTCH || fType == BREEZE_PEQ_FILTER_BAND_PASS) {
            return true;
        }
        if (std::isfinite(p.eqGainDb[i]) && std::abs(p.eqGainDb[i]) >= 0.04f) {
            return true;
        }
    }
    if (p.highPassCutoffHz >= 16) {
        return true;
    }
    if (p.lowPassCutoffHz >= 200 && p.lowPassCutoffHz < 20000) {
        return true;
    }
    if (std::isfinite(p.preampDb) && std::abs(p.preampDb) >= 0.04f) {
        return true;
    }
    if (p.loudnessGainMb >= 10) {
        return true;
    }
    if (p.bassBoost > 0 || p.bassPunch > 0 || p.transientAttack > 0) {
        return true;
    }
    if (p.vocalClarity > 0 || p.deEsser > 0 || p.airExciter > 0 || p.warmth > 0) {
        return true;
    }
    if (p.stereoWidth > 0 || p.stageDepth > 0 || p.crossfeed > 0 || p.rotationSpeed > 0) {
        return true;
    }
    if (p.reverbMode >= 1U && p.reverbMode <= 6U && p.reverbWet > 0) {
        return true;
    }
    return false;
}

inline bool hasActiveEffectStage(const BreezeDspParams &p) noexcept {
    if (hasActiveNonConvolverEffectStage(p)) {
        return true;
    }
    if (p.effectEnabled && p.convolverEnabled && p.irsWetMix > 0) {
        return true;
    }
    return false;
}

inline bool hasActiveCarCabinStage(const BreezeDspParams &p) noexcept {
    if (!p.carCabinActive) {
        return false;
    }
    if (std::isfinite(p.carLeftItdDelayMs) && p.carLeftItdDelayMs > 0.05f) {
        return true;
    }
    if (std::isfinite(p.carRightDistanceTrimDb) && std::abs(p.carRightDistanceTrimDb) > 0.05f) {
        return true;
    }
    if (std::isfinite(p.carStageLiftDb) && std::abs(p.carStageLiftDb) >= 0.04f) {
        return true;
    }
    if (std::isfinite(p.carRoadNoiseSubBoostDb) && std::abs(p.carRoadNoiseSubBoostDb) >= 0.04f) {
        return true;
    }
    if (std::isfinite(p.carDoorAntiBoomCutDb) && std::abs(p.carDoorAntiBoomCutDb) >= 0.04f) {
        return true;
    }
    if (std::isfinite(p.carStereoWidthBoost) && p.carStereoWidthBoost > 0.01f) {
        return true;
    }
    return false;
}

inline double resolveBandCenterHz(const BreezeDspParams &p, uint32_t idx) noexcept {
    const float raw = p.eqCenterHz[idx];
    if (std::isfinite(raw) && raw >= 18.0f && raw <= 22000.0f) {
        return static_cast<double>(raw);
    }
    return static_cast<double>(kDefaultTenBandHz[idx]);
}

inline double resolveBandQ(const BreezeDspParams &p, uint32_t idx) noexcept {
    const float raw = p.eqQ[idx];
    if (std::isfinite(raw) && raw > 0.0f) {
        return clampDouble(static_cast<double>(raw), 0.30, 8.0);
    }
    return 1.20;
}

inline double resolveBandGainDb(const BreezeDspParams &p, uint32_t idx) noexcept {
    const float raw = p.eqGainDb[idx];
    if (std::isfinite(raw)) {
        return clampDouble(static_cast<double>(raw), -12.0, 12.0);
    }
    return 0.0;
}

/// Smooth C-infinity rational soft-limiter above 0.94 ceiling at 0.996 (matches Android ConceptMasteringAudioProcessor).
inline double softLimitDouble(double x) noexcept {
    if (!std::isfinite(x)) {
        return 0.0;
    }
    constexpr double kThreshold = 0.94;
    constexpr double kCeiling = 0.996;
    constexpr double kHeadroom = kCeiling - kThreshold;
    const double absX = std::abs(x);
    if (absX <= kThreshold) {
        return x;
    }
    const double excess = absX - kThreshold;
    const double compressed = kThreshold + kHeadroom * (excess / (excess + kHeadroom));
    const double clamped = compressed > kCeiling ? kCeiling : compressed;
    return x >= 0.0 ? clamped : -clamped;
}

inline void sanitizeChannelNonFiniteOnly(float *channel, uint32_t frameCount) noexcept {
    if (channel == nullptr) {
        return;
    }
    for (uint32_t i = 0U; i < frameCount; ++i) {
        if (!std::isfinite(channel[i])) {
            channel[i] = 0.0f;
        }
    }
}

} // namespace

BreezeDspParams makeDefaultDspParams() noexcept {
    BreezeDspParams p{};
    p.effectEnabled = false;
    for (uint32_t i = 0U; i < 10U; ++i) {
        p.eqGainDb[i] = 0.0f;
        p.eqCenterHz[i] = kDefaultTenBandHz[i];
        p.eqQ[i] = 1.20f;
        p.eqFilterType[i] = BREEZE_PEQ_FILTER_PEAK;
    }
    p.highPassCutoffHz = 0;
    p.lowPassCutoffHz = 20000;
    p.preampDb = 0.0f;
    p.loudnessGainMb = 0;
    p.channelBalance = 0.0f;
    p.antiClipEnabled = true;
    p.eqLoudnessEnabled = false;
    p.volumeNormalizationEnabled = false;
    p.trackReplayGainDb = 0.0f;
    p.playbackDuckGain = 1.0f;

    p.bassBoost = 0;
    p.bassPunch = 0;
    p.bassCutoffHz = 60;
    p.transientAttack = 0;

    p.vocalClarity = 0;
    p.deEsser = 0;
    p.airExciter = 0;
    p.warmth = 0;

    p.stereoWidth = 0;
    p.stageDepth = 0;
    p.crossfeed = 0;
    p.rotationSpeed = 0;

    p.reverbMode = BREEZE_REVERB_NONE;
    p.reverbWet = 0;
    p.reverbPreDelayMs = 18;
    p.reverbDamp = 35;

    p.convolverEnabled = false;
    p.irsWetMix = 850;

    p.carCabinActive = false;
    p.carLeftItdDelayMs = 0.0f;
    p.carRightDistanceTrimDb = 0.0f;
    p.carStageLiftDb = 0.0f;
    p.carRoadNoiseSubBoostDb = 0.0f;
    p.carDoorAntiBoomCutDb = 0.0f;
    p.carStereoWidthBoost = 0.0f;
    p.carNavSpectralDuckActive = false;
    return p;
}

inline bool isParamsNonConvolverPureBypass(const BreezeDspParams &p) noexcept {
    if (hasActiveNonConvolverEffectStage(p)) {
        return false;
    }
    if (hasActiveCarCabinStage(p)) {
        return false;
    }
    if (p.carNavSpectralDuckActive || p.eqLoudnessEnabled || p.volumeNormalizationEnabled) {
        return false;
    }
    if (std::isfinite(p.channelBalance) && std::abs(p.channelBalance) >= 0.01f) {
        return false;
    }
    if (std::isfinite(p.trackReplayGainDb) && std::abs(p.trackReplayGainDb) >= 0.05f) {
        return false;
    }
    if (std::isfinite(p.playbackDuckGain) && p.playbackDuckGain < 0.99f) {
        return false;
    }
    return true;
}

bool isParamsPureBypass(const BreezeDspParams &p) noexcept {
    if (p.effectEnabled && p.convolverEnabled && p.irsWetMix > 0) {
        return false;
    }
    return isParamsNonConvolverPureBypass(p);
}

void computePeqResponseDb(
    const BreezeDspParams *params,
    double sampleRate,
    const float *freqsHz,
    float *outMagDb,
    uint32_t count
) noexcept {
    if (outMagDb == nullptr || count == 0U) {
        return;
    }
    if (params == nullptr || freqsHz == nullptr || !std::isfinite(sampleRate) || sampleRate <= 0.0 || !params->effectEnabled) {
        std::fill_n(outMagDb, count, 0.0f);
        return;
    }

    const double sr = sanitizeSampleRate(sampleRate);
    std::array<BiquadStereoFilter, 12> sections{};
    uint32_t activeCount = 0U;

    for (uint32_t i = 0U; i < 10U; ++i) {
        BiquadStereoFilter f;
        f.configurePeqBand(
            params->eqFilterType[i],
            resolveBandCenterHz(*params, i),
            sr,
            resolveBandGainDb(*params, i),
            resolveBandQ(*params, i)
        );
        if (!f.isBypass()) {
            sections[activeCount++] = f;
        }
    }

    if (params->highPassCutoffHz >= 16 && static_cast<double>(params->highPassCutoffHz) < sr * 0.45) {
        BiquadStereoFilter hpf;
        hpf.configureHighPass(static_cast<double>(params->highPassCutoffHz), sr, kButterworthQ);
        if (!hpf.isBypass()) {
            sections[activeCount++] = hpf;
        }
    }

    if (params->lowPassCutoffHz >= 200 && params->lowPassCutoffHz < 20000 &&
        static_cast<double>(params->lowPassCutoffHz) < sr * 0.45) {
        BiquadStereoFilter lpf;
        lpf.configureLowPass(static_cast<double>(params->lowPassCutoffHz), sr, kButterworthQ);
        if (!lpf.isBypass()) {
            sections[activeCount++] = lpf;
        }
    }

    if (activeCount == 0U) {
        std::fill_n(outMagDb, count, 0.0f);
        return;
    }

    const double maxF = sr * 0.48;
    const double twoPiOverSr = kTwoPi / sr;

    for (uint32_t idx = 0U; idx < count; ++idx) {
        const double rawF = static_cast<double>(freqsHz[idx]);
        if (!std::isfinite(rawF) || maxF <= 18.0) {
            outMagDb[idx] = 0.0f;
            continue;
        }
        const double f = clampDouble(rawF, 18.0, maxF);
        const double w = twoPiOverSr * f;
        const double cosW = std::cos(w);
        const double sinW = std::sin(w);
        const double cos2W = 2.0 * cosW * cosW - 1.0;
        const double sin2W = 2.0 * sinW * cosW;

        double magSqProd = 1.0;
        double totalDb = 0.0;
        for (uint32_t s = 0U; s < activeCount; ++s) {
            magSqProd *= sections[s].magnitudeSquaredAt(cosW, sinW, cos2W, sin2W);
            if (magSqProd < 1e-100 || magSqProd > 1e100) {
                totalDb += 10.0 * std::log10(magSqProd > 1e-12 ? magSqProd : 1e-12);
                magSqProd = 1.0;
            }
        }
        totalDb += 10.0 * std::log10(magSqProd > 1e-12 ? magSqProd : 1e-12);
        outMagDb[idx] = std::isfinite(totalDb)
            ? static_cast<float>(clampDouble(totalDb, -24.0, 24.0))
            : 0.0f;
    }
}

} // namespace dsp
} // namespace breeze

using namespace breeze::dsp;

BreezeDspEngine::BreezeDspEngine(double initialSampleRate) noexcept
    : sampleRate_(sanitizeSampleRate(initialSampleRate)),
      paramBuffer_(makeDefaultDspParams()),
      activeParams_(makeDefaultDspParams()) {
    ensureTimeConstantsForRate(sampleRate_.load(std::memory_order_relaxed));
    resetStateInternal();
}

void BreezeDspEngine::configure(double sampleRate) noexcept {
    double nextSr = sampleRate_.load(std::memory_order_relaxed);
    if (sampleRate > 0.0 && std::isfinite(sampleRate)) {
        nextSr = sanitizeSampleRate(sampleRate);
        sampleRate_.store(nextSr, std::memory_order_release);
    }
    // Control-thread only: re-precompute active IR for new sample rate if loaded
    {
        std::lock_guard<std::mutex> lock(irControlMutex_);
        if (!rawIrLeft_.empty() && rawIrSampleRateHz_ >= 8000.0) {
            const uint64_t rev = ++irRevisionCounter_;
            auto spectra = PartitionedFftConvolver::precompute(
                rawIrLeft_.data(),
                rawIrRight_.empty() ? rawIrLeft_.data() : rawIrRight_.data(),
                static_cast<uint32_t>(rawIrLeft_.size()),
                rawIrSampleRateHz_,
                nextSr,
                rev
            );
            convolver_.publishSpectra(std::move(spectra));
        }
    }
    reset();
}

bool BreezeDspEngine::setImpulseResponse(
    const float *leftTaps,
    const float *rightTaps,
    uint32_t tapCount,
    double irSampleRateHz
) {
    if (leftTaps == nullptr || tapCount == 0U || !std::isfinite(irSampleRateHz) || irSampleRateHz < 8000.0) {
        clearImpulseResponse();
        return false;
    }
    const double targetSr = sampleRate_.load(std::memory_order_acquire);
    const float *effectiveRight = (rightTaps != nullptr) ? rightTaps : leftTaps;

    std::lock_guard<std::mutex> lock(irControlMutex_);
    const uint64_t rev = ++irRevisionCounter_;
    auto spectra = PartitionedFftConvolver::precompute(
        leftTaps,
        effectiveRight,
        tapCount,
        irSampleRateHz,
        targetSr,
        rev
    );
    if (spectra == nullptr) {
        rawIrLeft_.clear();
        rawIrRight_.clear();
        rawIrSampleRateHz_ = 0.0;
        convolver_.publishSpectra(nullptr);
        return false;
    }
    rawIrLeft_.assign(leftTaps, leftTaps + tapCount);
    rawIrRight_.assign(effectiveRight, effectiveRight + tapCount);
    rawIrSampleRateHz_ = irSampleRateHz;
    convolver_.publishSpectra(std::move(spectra));
    return true;
}

void BreezeDspEngine::clearImpulseResponse() noexcept {
    std::lock_guard<std::mutex> lock(irControlMutex_);
    rawIrLeft_.clear();
    rawIrRight_.clear();
    rawIrSampleRateHz_ = 0.0;
    ++irRevisionCounter_;
    convolver_.publishSpectra(nullptr);
}

bool BreezeDspEngine::hasImpulseResponse() const noexcept {
    return convolver_.hasPublishedSpectra();
}

void BreezeDspEngine::requestAntiPopFadeIn(int32_t durationMs) noexcept {
    const int32_t clamped = clampInt32(durationMs, 20, 160);
    pendingAntiPopFadeMs_.store(clamped, std::memory_order_release);
}

void BreezeDspEngine::armCrossfadeGain(bool fadeIn, int32_t durationMs) noexcept {
    const uint32_t clampedMs = static_cast<uint32_t>(clampInt32(durationMs, 50, 15000));
    const uint64_t modeBits = fadeIn ? 2ULL : 3ULL;
    uint64_t prev = crossfadeCommand_.load(std::memory_order_relaxed);
    uint64_t next = 0ULL;
    do {
        const uint64_t nextSeq = ((prev >> 34U) + 1ULL) & 0x3FFFFFFFULL;
        const uint64_t safeSeq = (nextSeq == 0ULL) ? 1ULL : nextSeq;
        next = (safeSeq << 34U) | (modeBits << 32U) | static_cast<uint64_t>(clampedMs);
    } while (!crossfadeCommand_.compare_exchange_weak(prev, next, std::memory_order_release, std::memory_order_relaxed));
}

void BreezeDspEngine::clearCrossfadeGain() noexcept {
    uint64_t prev = crossfadeCommand_.load(std::memory_order_relaxed);
    uint64_t next = 0ULL;
    do {
        const uint64_t nextSeq = ((prev >> 34U) + 1ULL) & 0x3FFFFFFFULL;
        const uint64_t safeSeq = (nextSeq == 0ULL) ? 1ULL : nextSeq;
        next = (safeSeq << 34U) | (1ULL << 32U);
    } while (!crossfadeCommand_.compare_exchange_weak(prev, next, std::memory_order_release, std::memory_order_relaxed));
}

void BreezeDspEngine::reset() noexcept {
    lowEnergy_.store(0.0f, std::memory_order_relaxed);
    midEnergy_.store(0.0f, std::memory_order_relaxed);
    highEnergy_.store(0.0f, std::memory_order_relaxed);
    pendingReset_.store(true, std::memory_order_release);
}

void BreezeDspEngine::resetStateInternal() noexcept {
    lastConfiguredSampleRate_ = -1.0;
    rotationPhase_ = 0.0;
    smoothedEnvelope_ = 0.22;
    currentNormGain_ = 1.0;
    smoothLeftGain_ = 1.0;
    smoothRightGain_ = 1.0;
    limiterEnvelope_ = 0.0;
    sideLowpass_ = 0.0f;
    crossfeedLpL_ = 0.0f;
    crossfeedLpR_ = 0.0f;

    haasWriteIdx_ = 0U;
    haasBufferL_.fill(0.0f);
    haasBufferR_.fill(0.0f);

    carDriverItdWriteIdx_ = 0U;
    carDriverItdBufferL_.fill(0.0);

    for (auto &f : eqFilters_) {
        f.resetState();
    }
    hpfFilter_.resetState();
    lpfFilter_.resetState();
    bassShelfFilter_.resetState();
    bassPunchFilter_.resetState();
    bassCleanDipFilter_.resetState();
    transientPresenceFilter_.resetState();
    vocalMudCutFilter_.resetState();
    vocalPresenceFilter_.resetState();
    deEsserFilter_.resetState();
    vocalAirShelfFilter_.resetState();
    warmthBodyFilter_.resetState();
    warmthLowMidFilter_.resetState();
    carRoadBassFilter_.resetState();
    carDoorAntiBoomFilter_.resetState();
    carStageLiftFilter_.resetState();
    navSpectralDuckFilter_.resetState();
    navSpectralDuckFilter_.setBypass();
    lastSpectralDuckCutDb_ = 0.0;

    stereoReverb_.resetAll();
    convolver_.resetStateRT();
    antiPopFadeRemainingFrames_ = 0U;
    antiPopFadeTotalFrames_ = 0U;

    currentDuckEnvelope_ = sanitizeAndClampDouble(
        static_cast<double>(activeParams_.playbackDuckGain), 0.10, 1.0, 1.0
    );

    lastPipelineMode_ = kPipelineNone;
    hasProcessedFramesSinceFlush_ = false;
    coeffsDirty_ = true;
    currentWetMix_ = 0.0;
    targetWetMix_ = 0.0;
    wetMixStepPerFrame_ = 0.0;
    lastCarCabinActiveForXfade_ = false;
    lastSpatialStageActiveForXfade_ = false;
    lastConvolverActiveForXfade_ = false;
    cachedIrsWetForXfade_ = 0.0;
    cachedAntiClipForXfade_ = false;
    cachedCarRightGainForXfade_ = 1.0;
    cachedPhaseStepForXfade_ = 0.0;

    telLpBass_ = 0.0;
    telLpMid_ = 0.0;
    telSmoothBass_ = 0.0;
    telSmoothMid_ = 0.0;
    telSmoothHigh_ = 0.0;
    lowEnergy_.store(0.0f, std::memory_order_relaxed);
    midEnergy_.store(0.0f, std::memory_order_relaxed);
    highEnergy_.store(0.0f, std::memory_order_relaxed);
}

void BreezeDspEngine::setBypass(bool bypass) noexcept {
    bypassed_.store(bypass, std::memory_order_release);
}

bool BreezeDspEngine::isBypassed() const noexcept {
    return bypassed_.load(std::memory_order_acquire);
}

void BreezeDspEngine::updateParams(const BreezeDspParams &params) noexcept {
    paramsNonConvolverPureBypass_.store(isParamsNonConvolverPureBypass(params), std::memory_order_release);
    const bool convolverReq = params.effectEnabled && params.convolverEnabled && params.irsWetMix > 0;
    paramsConvolverRequested_.store(convolverReq, std::memory_order_release);
    paramBuffer_.publish(params);
}

bool BreezeDspEngine::isPureBypass() const noexcept {
    if (bypassed_.load(std::memory_order_acquire)) {
        return true;
    }
    if (!paramsNonConvolverPureBypass_.load(std::memory_order_acquire)) {
        return false;
    }
    if (paramsConvolverRequested_.load(std::memory_order_acquire) && convolver_.hasPublishedSpectra()) {
        return false;
    }
    return true;
}

void BreezeDspEngine::setTelemetryEnabled(bool enabled) noexcept {
    telemetryEnabled_.store(enabled, std::memory_order_release);
    if (!enabled) {
        lowEnergy_.store(0.0f, std::memory_order_relaxed);
        midEnergy_.store(0.0f, std::memory_order_relaxed);
        highEnergy_.store(0.0f, std::memory_order_relaxed);
    }
}

bool BreezeDspEngine::isTelemetryEnabled() const noexcept {
    return telemetryEnabled_.load(std::memory_order_acquire);
}

BreezeDspRhythmTelemetry BreezeDspEngine::readTelemetry() const noexcept {
    return BreezeDspRhythmTelemetry{
        lowEnergy_.load(std::memory_order_relaxed),
        midEnergy_.load(std::memory_order_relaxed),
        highEnergy_.load(std::memory_order_relaxed)
    };
}

void BreezeDspEngine::ensureTimeConstantsForRate(double sampleRate) noexcept {
    if (sampleRate == cachedRateForTimeConstants_) {
        return;
    }
    cachedRateForTimeConstants_ = sampleRate;
    cachedSmartDuckAttackAlpha_ = clampDouble(1.0 - std::exp(-1.0 / (0.060 * sampleRate)), 0.00002, 0.02);
    cachedSmartDuckReleaseAlpha_ = clampDouble(1.0 - std::exp(-1.0 / (0.220 * sampleRate)), 0.000005, 0.006);
    cachedLimAttackCoeff_ = clampDouble(1.0 - std::exp(-1.0 / (0.0008 * sampleRate)), 0.005, 0.35);
    cachedLimReleaseCoeff_ = clampDouble(1.0 - std::exp(-1.0 / (0.110 * sampleRate)), 0.00008, 0.008);
}

void BreezeDspEngine::clearTransientState() noexcept {
    currentDuckEnvelope_ = 1.0;
    if (!navSpectralDuckFilter_.isBypass()) {
        navSpectralDuckFilter_.setBypass();
        navSpectralDuckFilter_.resetState();
        lastSpectralDuckCutDb_ = 0.0;
    }
    if (activeCarLeftItdDelaySamples_ != 0U ||
        !carRoadBassFilter_.isBypass() ||
        !carDoorAntiBoomFilter_.isBypass() ||
        !carStageLiftFilter_.isBypass()) {
        carRoadBassFilter_.setBypass();
        carRoadBassFilter_.resetState();
        carDoorAntiBoomFilter_.setBypass();
        carDoorAntiBoomFilter_.resetState();
        carStageLiftFilter_.setBypass();
        carStageLiftFilter_.resetState();
        carDriverItdBufferL_.fill(0.0);
        carDriverItdWriteIdx_ = 0U;
        activeCarLeftItdDelaySamples_ = 0U;
        cachedCarRightLinearGain_ = 1.0;
        coeffsDirty_ = true;
    }
    haasBufferL_.fill(0.0f);
    haasBufferR_.fill(0.0f);
    haasWriteIdx_ = 0U;
    sideLowpass_ = 0.0f;
    crossfeedLpL_ = 0.0f;
    crossfeedLpR_ = 0.0f;
    limiterEnvelope_ = 0.0;
    smoothLeftGain_ = 1.0;
    smoothRightGain_ = 1.0;
    convolver_.resetStateRT();
    lastConvolverActiveForXfade_ = false;
    cachedIrsWetForXfade_ = 0.0;
    cachedAntiClipForXfade_ = false;
    cachedCarRightGainForXfade_ = 1.0;
    cachedPhaseStepForXfade_ = 0.0;
}

void BreezeDspEngine::updateDspCoefficients(const BreezeDspParams &params, double sampleRate) noexcept {
    lastConfiguredSampleRate_ = sampleRate;
    coeffsDirty_ = false;

    const double sr = sanitizeSampleRate(sampleRate);
    const bool dspActive = params.effectEnabled;
    const bool carCabinActive = hasActiveCarCabinStage(params);
    const bool eqLoudness = params.eqLoudnessEnabled;

    const double replayGainDb = sanitizeAndClampDouble(
        static_cast<double>(params.trackReplayGainDb), -15.0, 12.0, 0.0
    );

    if (!dspActive && !carCabinActive && !eqLoudness) {
        for (auto &f : eqFilters_) {
            f.setBypass();
        }
        hpfFilter_.setBypass();
        lpfFilter_.setBypass();
        bassShelfFilter_.setBypass();
        bassPunchFilter_.setBypass();
        bassCleanDipFilter_.setBypass();
        transientPresenceFilter_.setBypass();
        vocalMudCutFilter_.setBypass();
        vocalPresenceFilter_.setBypass();
        deEsserFilter_.setBypass();
        vocalAirShelfFilter_.setBypass();
        warmthBodyFilter_.setBypass();
        warmthLowMidFilter_.setBypass();
        carRoadBassFilter_.setBypass();
        carRoadBassFilter_.resetState();
        carDoorAntiBoomFilter_.setBypass();
        carDoorAntiBoomFilter_.resetState();
        carStageLiftFilter_.setBypass();
        carStageLiftFilter_.resetState();
        if (activeCarLeftItdDelaySamples_ != 0U) {
            carDriverItdBufferL_.fill(0.0);
            carDriverItdWriteIdx_ = 0U;
        }
        activeCarLeftItdDelaySamples_ = 0U;
        cachedCarRightLinearGain_ = 1.0;
        stereoReverb_.setBypass();
        cachedWidthFactor_ = 0.0f;
        cachedWidthEnergyComp_ = 1.0f;
        cachedHaasCrossMix_ = 0.0f;
        cachedCrossfeedMix_ = 0.0f;
        cachedDepthMix_ = 0.0f;
        haasBufferL_.fill(0.0f);
        haasBufferR_.fill(0.0f);
        haasWriteIdx_ = 0U;
        sideLowpass_ = 0.0f;
        crossfeedLpL_ = 0.0f;
        crossfeedLpR_ = 0.0f;
        activeBiquadCount_ = 0U;

        const double totalBoostPeakDb = replayGainDb > 0.0 ? replayGainDb : 0.0;
        const double headroomPadDb = (params.antiClipEnabled && totalBoostPeakDb > 3.2)
            ? -clampDouble((totalBoostPeakDb - 3.2) * 0.36, 0.0, 3.2)
            : 0.0;
        const double netGainDb = clampDouble(replayGainDb + headroomPadDb, -15.0, 9.0);
        cachedLinearPreampGain_ = std::pow(10.0, netGainDb / 20.0);
        return;
    }

    // 1. 10-band Parametric EQ (Peak / Low-Shelf / High-Shelf / Notch / Band-Pass)
    for (uint32_t i = 0U; i < 10U; ++i) {
        if (dspActive) {
            eqFilters_[i].configurePeqBand(
                params.eqFilterType[i],
                resolveBandCenterHz(params, i),
                sr,
                resolveBandGainDb(params, i),
                resolveBandQ(params, i)
            );
        } else {
            eqFilters_[i].setBypass();
        }
    }

    // Independent 2nd-order Butterworth HPF & LPF
    if (dspActive && params.highPassCutoffHz >= 16 && static_cast<double>(params.highPassCutoffHz) < sr * 0.45) {
        hpfFilter_.configureHighPass(static_cast<double>(params.highPassCutoffHz), sr, kButterworthQ);
    } else {
        hpfFilter_.setBypass();
    }
    if (dspActive && params.lowPassCutoffHz >= 200 && params.lowPassCutoffHz < 20000 &&
        static_cast<double>(params.lowPassCutoffHz) < sr * 0.45) {
        lpfFilter_.configureLowPass(static_cast<double>(params.lowPassCutoffHz), sr, kButterworthQ);
    } else {
        lpfFilter_.setBypass();
    }

    // Overlap-protection scales (prevent double-boost overload when PEQ and tone shaping stack)
    const double existingLowEqDb = dspActive
        ? std::max(0.0, (resolveBandGainDb(params, 0U) + resolveBandGainDb(params, 1U)) * 0.5)
        : 0.0;
    const double existingVocalEqDb = dspActive
        ? std::max(0.0, (resolveBandGainDb(params, 6U) + resolveBandGainDb(params, 7U)) * 0.5)
        : 0.0;
    const double existingHighEqDb = dspActive
        ? std::max(0.0, (resolveBandGainDb(params, 8U) + resolveBandGainDb(params, 9U)) * 0.5)
        : 0.0;

    const double lowOverlapScale = clampDouble(1.0 - (existingLowEqDb / 14.0), 0.48, 1.0);
    const double vocalOverlapScale = clampDouble(1.0 - (existingVocalEqDb / 14.0), 0.50, 1.0);
    const double highOverlapScale = clampDouble(1.0 - (existingHighEqDb / 14.0), 0.50, 1.0);

    // 2. Pure LTI Sub-Bass & Transient Engine
    const double bassNorm = dspActive ? clampDouble(static_cast<double>(params.bassBoost) / 100.0, 0.0, 1.0) : 0.0;
    const double punchNorm = dspActive ? clampDouble(static_cast<double>(params.bassPunch) / 100.0, 0.0, 1.0) : 0.0;
    const double transientNorm = dspActive ? clampDouble(static_cast<double>(params.transientAttack) / 100.0, 0.0, 1.0) : 0.0;
    const double cutoffHz = clampDouble(
        params.bassCutoffHz > 0 ? static_cast<double>(params.bassCutoffHz) : 60.0, 40.0, 120.0
    );
    const double loudnessLowDb = eqLoudness ? 3.0 : 0.0;

    const double bassDepthFactor = (cutoffHz <= 50.0) ? 5.2 : ((cutoffHz <= 65.0) ? 4.6 : 4.0);
    const double shelfGainDb = (bassNorm * bassDepthFactor * lowOverlapScale) + loudnessLowDb;
    const double punchGainDb = (punchNorm * 3.2 + bassNorm * 0.9 + transientNorm * 1.1) * lowOverlapScale;
    const double punchFreq = clampDouble(cutoffHz * 1.32, 52.0, 138.0);
    const double cleanMudCutDb = -clampDouble(bassNorm * 1.3 + punchNorm * 0.8, 0.0, 1.9);

    bassShelfFilter_.configureLowShelf(cutoffHz * 1.05, sr, shelfGainDb, 0.88);
    bassPunchFilter_.configurePeaking(punchFreq, sr, punchGainDb, 1.28);
    bassCleanDipFilter_.configurePeaking(235.0, sr, cleanMudCutDb, 1.40);
    transientPresenceFilter_.configurePeaking(3150.0, sr, transientNorm * 2.4 * vocalOverlapScale, 1.45);

    cachedSideLowpassAlpha_ = static_cast<float>(clampDouble((kTwoPi * 140.0) / sr, 0.005, 0.06));
    cachedCrossfeedAlpha_ = static_cast<float>(clampDouble((kTwoPi * 720.0) / sr, 0.02, 0.18));

    // 3. Pure LTI Vocal Clarity, 6.2 kHz De-Esser & Air Exciter
    const double clarityNorm = dspActive ? clampDouble(static_cast<double>(params.vocalClarity) / 100.0, 0.0, 1.0) : 0.0;
    const double deEsserNorm = dspActive ? clampDouble(static_cast<double>(params.deEsser) / 100.0, 0.0, 1.0) : 0.0;
    const double airNorm = dspActive ? clampDouble(static_cast<double>(params.airExciter) / 100.0, 0.0, 1.0) : 0.0;
    const double warmthNorm = dspActive ? clampDouble(static_cast<double>(params.warmth) / 100.0, 0.0, 1.0) : 0.0;
    const double loudnessHighDb = eqLoudness ? 2.4 : 0.0;

    vocalMudCutFilter_.configurePeaking(265.0, sr, -clarityNorm * 1.6, 1.20);
    const double vocalPresenceDb = clarityNorm * 3.6 * vocalOverlapScale;
    vocalPresenceFilter_.configurePeaking(2750.0, sr, vocalPresenceDb, 1.08);
    const double netDeEssDb = -clampDouble(deEsserNorm * 3.4 + clarityNorm * 0.6, 0.0, 4.0);
    deEsserFilter_.configurePeaking(6200.0, sr, netDeEssDb, 2.20);

    const double netAirShelfDb = ((clarityNorm * 2.2 + airNorm * 4.2) * highOverlapScale) + loudnessHighDb - (warmthNorm * 1.8);
    vocalAirShelfFilter_.configureHighShelf(11500.0, sr, netAirShelfDb, 0.80);

    // 4. Pure LTI Analog / Tube Warmth (100% linear, zero IMD)
    warmthBodyFilter_.configurePeaking(170.0, sr, warmthNorm * 2.8 * lowOverlapScale, 0.85);
    warmthLowMidFilter_.configurePeaking(350.0, sr, warmthNorm * 1.8, 1.05);

    // 5. Spatial Soundstage & 64-bit Car Cabin Acoustic Overlay
    const float virtNorm = dspActive ? clampFloat(static_cast<float>(params.stereoWidth) / 100.0f, 0.0f, 1.0f) : 0.0f;
    const float depthNorm = dspActive ? clampFloat(static_cast<float>(params.stageDepth) / 100.0f, 0.0f, 1.0f) : 0.0f;
    const float crossfeedNorm = (dspActive && !carCabinActive)
        ? clampFloat(static_cast<float>(params.crossfeed) / 100.0f, 0.0f, 1.0f)
        : 0.0f;
    const float carWidthExtra = carCabinActive
        ? sanitizeAndClampFloat(params.carStereoWidthBoost, 0.0f, 0.50f, 0.0f)
        : 0.0f;

    cachedWidthFactor_ = clampFloat(virtNorm * 1.05f + carWidthExtra, 0.0f, 1.25f);
    cachedWidthEnergyComp_ = (cachedWidthFactor_ > 0.01f)
        ? (1.0f / std::sqrt(1.0f + cachedWidthFactor_ * 0.25f))
        : 1.0f;
    cachedHaasCrossMix_ = virtNorm * 0.20f + carWidthExtra * 0.16f;
    cachedCrossfeedMix_ = crossfeedNorm * 0.28f;
    const float carStageLiftClean = sanitizeAndClampFloat(params.carStageLiftDb, -12.0f, 12.0f, 0.0f);
    cachedDepthMix_ = clampFloat(
        depthNorm * 0.20f + ((carCabinActive && carStageLiftClean > 0.1f) ? 0.05f : 0.0f),
        0.0f,
        0.24f
    );

    if (carCabinActive) {
        const double carRoadBoost = sanitizeAndClampDouble(
            static_cast<double>(params.carRoadNoiseSubBoostDb), -12.0, 12.0, 0.0
        );
        const double carDoorCut = sanitizeAndClampDouble(
            static_cast<double>(params.carDoorAntiBoomCutDb), -12.0, 12.0, 0.0
        );
        const double carStageLift = static_cast<double>(carStageLiftClean);

        carRoadBassFilter_.configureLowShelf(62.0, sr, carRoadBoost * lowOverlapScale, 0.85);
        carDoorAntiBoomFilter_.configurePeaking(235.0, sr, carDoorCut, 1.65);
        carStageLiftFilter_.configurePeaking(3450.0, sr, carStageLift * vocalOverlapScale, 1.15);

        const double rawItdSamples = (static_cast<double>(params.carLeftItdDelayMs) / 1000.0) * sr;
        if (std::isfinite(params.carLeftItdDelayMs) && params.carLeftItdDelayMs > 0.05f && std::isfinite(rawItdSamples)) {
            const int32_t rounded = static_cast<int32_t>(std::llround(rawItdSamples));
            activeCarLeftItdDelaySamples_ = static_cast<uint32_t>(
                clampInt32(rounded, 0, static_cast<int32_t>(kMaxCarItdSamples - 4U))
            );
        } else {
            if (activeCarLeftItdDelaySamples_ != 0U) {
                carDriverItdBufferL_.fill(0.0);
                carDriverItdWriteIdx_ = 0U;
            }
            activeCarLeftItdDelaySamples_ = 0U;
        }

        if (std::isfinite(params.carRightDistanceTrimDb) && std::abs(params.carRightDistanceTrimDb) > 0.05f) {
            const double linear = std::pow(10.0, static_cast<double>(params.carRightDistanceTrimDb) / 20.0);
            cachedCarRightLinearGain_ = sanitizeAndClampDouble(linear, 0.75, 1.35, 1.0);
        } else {
            cachedCarRightLinearGain_ = 1.0;
        }
    } else {
        carRoadBassFilter_.setBypass();
        carRoadBassFilter_.resetState();
        carDoorAntiBoomFilter_.setBypass();
        carDoorAntiBoomFilter_.resetState();
        carStageLiftFilter_.setBypass();
        carStageLiftFilter_.resetState();
        if (activeCarLeftItdDelaySamples_ != 0U) {
            carDriverItdBufferL_.fill(0.0);
            carDriverItdWriteIdx_ = 0U;
        }
        activeCarLeftItdDelaySamples_ = 0U;
        cachedCarRightLinearGain_ = 1.0;
    }

    activeHaasDelay_ = static_cast<uint32_t>(
        clampInt32(static_cast<int32_t>(0.00058 * sr), 12, static_cast<int32_t>(kMaxHaasSamples - 4U))
    );
    activeCrossfeedDelay_ = static_cast<uint32_t>(
        clampInt32(static_cast<int32_t>(0.00028 * sr), 6, static_cast<int32_t>(kMaxHaasSamples - 4U))
    );
    activeDepthDelayL_ = static_cast<uint32_t>(
        clampInt32(static_cast<int32_t>(0.0036 * sr), 48, static_cast<int32_t>(kMaxHaasSamples - 4U))
    );
    activeDepthDelayR_ = static_cast<uint32_t>(
        clampInt32(static_cast<int32_t>(0.0047 * sr), 64, static_cast<int32_t>(kMaxHaasSamples - 4U))
    );

    // 6. Stereo Schroeder Reverb
    const uint8_t targetReverbMode = dspActive ? params.reverbMode : BREEZE_REVERB_NONE;
    stereoReverb_.configure(sr, targetReverbMode, params.reverbWet, params.reverbPreDelayMs, params.reverbDamp);

    // 7. Smart Transparent Headroom Calibration (exact Android 14-point probe + max -3.2 dB pad)
    double maxCascadeBoostDb = 0.0;
    if (dspActive || carCabinActive) {
        std::array<float, kProbeFreqsHz.size()> probePeqDb{};
        if (dspActive) {
            computePeqResponseDb(&params, sr, kProbeFreqsHz.data(), probePeqDb.data(), static_cast<uint32_t>(kProbeFreqsHz.size()));
        }
        const double carRoadBoost = carCabinActive
            ? sanitizeAndClampDouble(static_cast<double>(params.carRoadNoiseSubBoostDb), -12.0, 12.0, 0.0)
            : 0.0;
        const double carStageLift = carCabinActive ? static_cast<double>(carStageLiftClean) : 0.0;
        const double carRightTrim = carCabinActive
            ? std::max(0.0, sanitizeAndClampDouble(static_cast<double>(params.carRightDistanceTrimDb), -12.0, 12.0, 0.0))
            : 0.0;

        for (size_t idx = 0U; idx < kProbeFreqsHz.size(); ++idx) {
            const double pf = static_cast<double>(kProbeFreqsHz[idx]);
            const double peqDb = dspActive ? static_cast<double>(probePeqDb[idx]) : 0.0;
            const double extraBassDb = (pf <= 110.0) ? (shelfGainDb * 0.70 + punchGainDb * 0.55) : 0.0;
            const double extraVocalDb = (pf >= 2000.0 && pf <= 4500.0)
                ? (vocalPresenceDb * 0.75)
                : ((pf >= 9000.0) ? std::max(0.0, netAirShelfDb * 0.65) : 0.0);
            const double extraWarmthDb = (pf >= 120.0 && pf <= 380.0) ? (warmthNorm * 2.2) : 0.0;
            const double extraCarDb = carCabinActive
                ? ((pf <= 95.0 ? carRoadBoost * 0.75 : 0.0) +
                   ((pf >= 2400.0 && pf <= 4600.0) ? carStageLift * 0.75 : 0.0) +
                   carRightTrim)
                : 0.0;
            const double combinedDb = peqDb + extraBassDb + extraVocalDb + extraWarmthDb + extraCarDb;
            if (combinedDb > maxCascadeBoostDb) {
                maxCascadeBoostDb = combinedDb;
            }
        }
    } else if (eqLoudness) {
        maxCascadeBoostDb = 3.0;
    }

    const double preampDb = dspActive
        ? sanitizeAndClampDouble(static_cast<double>(params.preampDb), -12.0, 12.0, 0.0)
        : 0.0;
    const double loudnessDb = dspActive
        ? clampDouble(static_cast<double>(params.loudnessGainMb) / 100.0, 0.0, 15.0) * 0.45
        : 0.0;
    const double totalBoostPeakDb = maxCascadeBoostDb + std::max(0.0, preampDb) + std::max(0.0, replayGainDb);
    const double headroomPadDb = (params.antiClipEnabled && totalBoostPeakDb > 3.2)
        ? -clampDouble((totalBoostPeakDb - 3.2) * 0.36, 0.0, 3.2)
        : 0.0;

    const double netGainDb = clampDouble(preampDb + loudnessDb + replayGainDb + headroomPadDb, -15.0, 9.0);
    cachedLinearPreampGain_ = std::pow(10.0, netGainDb / 20.0);

    // Compact active 64-bit Biquad cascade (zero wasted multiply-adds on bypassed bands)
    uint32_t nActive = 0U;
    auto pushIfActive = [&](BiquadStereoFilter &f) noexcept {
        if (!f.isBypass() && nActive < kMaxActiveBiquads) {
            activeBiquads_[nActive++] = &f;
        }
    };
    pushIfActive(hpfFilter_);
    pushIfActive(lpfFilter_);
    for (uint32_t i = 0U; i < 10U; ++i) {
        pushIfActive(eqFilters_[i]);
    }
    pushIfActive(bassShelfFilter_);
    pushIfActive(bassPunchFilter_);
    pushIfActive(bassCleanDipFilter_);
    pushIfActive(transientPresenceFilter_);
    pushIfActive(vocalMudCutFilter_);
    pushIfActive(vocalPresenceFilter_);
    pushIfActive(deEsserFilter_);
    pushIfActive(vocalAirShelfFilter_);
    pushIfActive(warmthBodyFilter_);
    pushIfActive(warmthLowMidFilter_);
    pushIfActive(carRoadBassFilter_);
    pushIfActive(carDoorAntiBoomFilter_);
    pushIfActive(carStageLiftFilter_);
    activeBiquadCount_ = nActive;
}

void BreezeDspEngine::sampleRhythmTelemetry(
    const float *leftChannel,
    const float *rightChannel,
    uint32_t frameCount,
    double sampleRate
) noexcept {
    if (frameCount == 0U || (leftChannel == nullptr && rightChannel == nullptr)) {
        return;
    }

    const double sr = sanitizeSampleRate(sampleRate);
    const double alphaBass = clampDouble(1.0 - std::exp((-kTwoPi * 200.0) / sr), 0.002, 0.45);
    const double alphaMid = clampDouble(1.0 - std::exp((-kTwoPi * 2200.0) / sr), 0.02, 0.75);

    double sumBassSq = 0.0;
    double sumMidSq = 0.0;
    double sumHighSq = 0.0;
    double lpBass = telLpBass_;
    double lpMid = telLpMid_;

    for (uint32_t i = 0U; i < frameCount; ++i) {
        const double sL = leftChannel != nullptr ? static_cast<double>(sanitizeSampleFloat(leftChannel[i])) : 0.0;
        const double sR = rightChannel != nullptr ? static_cast<double>(sanitizeSampleFloat(rightChannel[i])) : sL;
        const double mono = (leftChannel != nullptr && rightChannel != nullptr) ? (0.5 * (sL + sR)) : (leftChannel != nullptr ? sL : sR);

        lpBass += alphaBass * (mono - lpBass);
        lpMid += alphaMid * (mono - lpMid);

        const double bassComp = lpBass;
        const double midComp = lpMid - lpBass;
        const double highComp = mono - lpMid;

        sumBassSq += bassComp * bassComp;
        sumMidSq += midComp * midComp;
        sumHighSq += highComp * highComp;
    }

    telLpBass_ = flushDenormalDouble(lpBass);
    telLpMid_ = flushDenormalDouble(lpMid);

    const double invN = 1.0 / static_cast<double>(frameCount);
    const double rawBass = clampDouble(std::sqrt(std::max(0.0, sumBassSq * invN)) * 4.2, 0.0, 1.0);
    const double rawMid = clampDouble(std::sqrt(std::max(0.0, sumMidSq * invN)) * 4.8, 0.0, 1.0);
    const double rawHigh = clampDouble(std::sqrt(std::max(0.0, sumHighSq * invN)) * 6.5, 0.0, 1.0);

    const double bassAttack = (rawBass > telSmoothBass_) ? 0.42 : 0.14;
    const double midAttack = (rawMid > telSmoothMid_) ? 0.38 : 0.16;
    const double highAttack = (rawHigh > telSmoothHigh_) ? 0.45 : 0.18;

    telSmoothBass_ = clampDouble(telSmoothBass_ + bassAttack * (rawBass - telSmoothBass_), 0.0, 1.0);
    telSmoothMid_ = clampDouble(telSmoothMid_ + midAttack * (rawMid - telSmoothMid_), 0.0, 1.0);
    telSmoothHigh_ = clampDouble(telSmoothHigh_ + highAttack * (rawHigh - telSmoothHigh_), 0.0, 1.0);

    lowEnergy_.store(static_cast<float>(telSmoothBass_), std::memory_order_relaxed);
    midEnergy_.store(static_cast<float>(telSmoothMid_), std::memory_order_relaxed);
    highEnergy_.store(static_cast<float>(telSmoothHigh_), std::memory_order_relaxed);
}

void BreezeDspEngine::processNonInterleavedF32(
    float *leftChannel,
    float *rightChannel,
    uint32_t frameCount
) noexcept {
    if (frameCount == 0U || (leftChannel == nullptr && rightChannel == nullptr)) {
        return;
    }

    if (pendingReset_.exchange(false, std::memory_order_acquire)) {
        resetStateInternal();
    }

    const double sampleRate = sampleRate_.load(std::memory_order_acquire);

    // Non-destructive read-only tri-band rhythm telemetry (works in all modes when enabled)
    if (telemetryEnabled_.load(std::memory_order_relaxed)) {
        sampleRhythmTelemetry(leftChannel, rightChannel, frameCount, sampleRate);
    }

    // Hard global bypass: bit-exact pass-through for all finite samples, sanitize NaN/Inf only
    if (bypassed_.load(std::memory_order_acquire)) {
        sanitizeChannelNonFiniteOnly(leftChannel, frameCount);
        sanitizeChannelNonFiniteOnly(rightChannel, frameCount);
        if (lastPipelineMode_ == kPipelineFullDsp) {
            clearTransientState();
            lastPipelineMode_ = kPipelineBypass;
            currentWetMix_ = 0.0;
            targetWetMix_ = 0.0;
            wetMixStepPerFrame_ = 0.0;
        }
        return;
    }

    // Consume pending anti-pop fade-in and equal-power crossfade gain commands (lock-free)
    const int32_t reqFadeMs = pendingAntiPopFadeMs_.exchange(0, std::memory_order_acquire);
    if (reqFadeMs > 0) {
        const uint32_t totalFrames = std::max<uint32_t>(
            16U, static_cast<uint32_t>((sampleRate * static_cast<double>(reqFadeMs)) / 1000.0)
        );
        antiPopFadeTotalFrames_ = totalFrames;
        antiPopFadeRemainingFrames_ = totalFrames;
    }

    const uint64_t xfCmd = crossfadeCommand_.load(std::memory_order_acquire);
    const uint64_t xfSeq = xfCmd >> 34U;
    if (xfSeq != 0ULL && xfSeq != lastConsumedCrossfadeSeq_) {
        lastConsumedCrossfadeSeq_ = xfSeq;
        const uint32_t mode = static_cast<uint32_t>((xfCmd >> 32U) & 0x3U);
        const uint32_t durMs = static_cast<uint32_t>(xfCmd & 0xFFFFFFFFULL);
        if (mode == 1U) {
            crossfadeModeRT_ = 0;
            crossfadeFrameCursor_ = 0U;
            crossfadeTotalFrames_ = 0U;
        } else if (mode == 2U || mode == 3U) {
            crossfadeModeRT_ = (mode == 2U) ? 1 : 2;
            crossfadeFrameCursor_ = 0U;
            crossfadeTotalFrames_ = std::max<uint32_t>(
                16U, static_cast<uint32_t>((sampleRate * static_cast<double>(durMs)) / 1000.0)
            );
        }
    }

    auto applyPostEnvelopesToFloatChannels = [&]() noexcept {
        const bool doAntiPop = (antiPopFadeRemainingFrames_ > 0U && antiPopFadeTotalFrames_ > 0U);
        const bool doCrossfade = (crossfadeModeRT_ != 0);
        if (!doAntiPop && !doCrossfade) {
            return;
        }
        for (uint32_t i = 0U; i < frameCount; ++i) {
            double gain = 1.0;
            if (antiPopFadeRemainingFrames_ > 0U && antiPopFadeTotalFrames_ > 0U) {
                const uint32_t elapsed = antiPopFadeTotalFrames_ - antiPopFadeRemainingFrames_;
                const double t = static_cast<double>(elapsed) / static_cast<double>(antiPopFadeTotalFrames_);
                gain *= 0.5 * (1.0 - std::cos(kPi * t));
                --antiPopFadeRemainingFrames_;
            }
            if (crossfadeModeRT_ == 1) {
                if (crossfadeFrameCursor_ >= crossfadeTotalFrames_) {
                    crossfadeModeRT_ = 0;
                } else {
                    const double t = static_cast<double>(crossfadeFrameCursor_) / static_cast<double>(crossfadeTotalFrames_);
                    gain *= std::sin(t * (kPi * 0.5));
                    ++crossfadeFrameCursor_;
                }
            } else if (crossfadeModeRT_ == 2) {
                if (crossfadeFrameCursor_ >= crossfadeTotalFrames_) {
                    crossfadeModeRT_ = 3;
                    gain = 0.0;
                } else {
                    const double t = static_cast<double>(crossfadeFrameCursor_) / static_cast<double>(crossfadeTotalFrames_);
                    gain *= std::cos(t * (kPi * 0.5));
                    ++crossfadeFrameCursor_;
                }
            } else if (crossfadeModeRT_ == 3) {
                gain = 0.0;
            }
            if (leftChannel != nullptr) {
                leftChannel[i] = sanitizeSampleFloat(static_cast<float>(static_cast<double>(leftChannel[i]) * gain));
            }
            if (rightChannel != nullptr) {
                rightChannel[i] = sanitizeSampleFloat(static_cast<float>(static_cast<double>(rightChannel[i]) * gain));
            }
        }
    };

    // Wait-free atomic snapshot consume + wait-free IR sync
    if (paramBuffer_.consumeIfUpdated(activeParams_)) {
        coeffsDirty_ = true;
    }
    const bool convolverReady = convolver_.syncPendingSpectraRT();

    ensureTimeConstantsForRate(sampleRate);

    const BreezeDspParams &params = activeParams_;
    const bool isStereo = (leftChannel != nullptr && rightChannel != nullptr);
    const double balance = sanitizeAndClampDouble(static_cast<double>(params.channelBalance), -1.0, 1.0, 0.0);
    const double replayGainDb = sanitizeAndClampDouble(static_cast<double>(params.trackReplayGainDb), -15.0, 12.0, 0.0);
    const bool hasReplayGain = std::abs(replayGainDb) >= 0.05;
    const bool convolverStageActive = params.effectEnabled && params.convolverEnabled && convolverReady && params.irsWetMix > 0;
    const bool dspActive = hasActiveNonConvolverEffectStage(params) || convolverStageActive;
    const bool carCabinActive = hasActiveCarCabinStage(params);
    const bool eqLoudnessComp = params.eqLoudnessEnabled;
    const bool volNorm = params.volumeNormalizationEnabled;
    const bool navSpectralDuckActive = params.carNavSpectralDuckActive;
    const bool antiClip = params.antiClipEnabled && (dspActive || carCabinActive || eqLoudnessComp || volNorm || hasReplayGain);
    const double focusDuckGain = sanitizeAndClampDouble(static_cast<double>(params.playbackDuckGain), 0.10, 1.0, 1.0);
    const bool duckEnvelopeSettled = (focusDuckGain >= 0.99 && currentDuckEnvelope_ >= 0.995);

    const uint32_t xfadeFrames = std::max<uint32_t>(
        1U, static_cast<uint32_t>((sampleRate * static_cast<double>(kPipelineXfadeMs)) / 1000.0)
    );
    const double xfadeStep = 1.0 / static_cast<double>(xfadeFrames);

    const bool wantBypass = (std::abs(balance) < 0.01) &&
        !dspActive &&
        !carCabinActive &&
        !eqLoudnessComp &&
        !volNorm &&
        !hasReplayGain &&
        !navSpectralDuckActive &&
        duckEnvelopeSettled;

    const bool fadingOutFromFullDsp = wantBypass &&
        hasProcessedFramesSinceFlush_ &&
        lastPipelineMode_ == kPipelineFullDsp &&
        currentWetMix_ > 1e-6;

    // 1. Pure zero-modification pass-through when completely flat & settled
    if (wantBypass && !fadingOutFromFullDsp) {
        if (lastPipelineMode_ != kPipelineBypass) {
            clearTransientState();
        }
        lastPipelineMode_ = kPipelineBypass;
        currentWetMix_ = 0.0;
        targetWetMix_ = 0.0;
        wetMixStepPerFrame_ = 0.0;
        lastCarCabinActiveForXfade_ = false;
        lastSpatialStageActiveForXfade_ = false;
        hasProcessedFramesSinceFlush_ = true;

        sanitizeChannelNonFiniteOnly(leftChannel, frameCount);
        sanitizeChannelNonFiniteOnly(rightChannel, frameCount);
        applyPostEnvelopesToFloatChannels();
        return;
    }

    // 2. Full 64-bit Pure LTI Mastering Pipeline (with 64ms raised-cosine hot-switch crossfade)
    if (fadingOutFromFullDsp) {
        targetWetMix_ = 0.0;
        wetMixStepPerFrame_ = xfadeStep;
    } else {
        const int32_t prevMode = lastPipelineMode_;
        if (coeffsDirty_ || sampleRate != lastConfiguredSampleRate_) {
            updateDspCoefficients(params, sampleRate);
        }
        const bool nextSpatialStage = isStereo &&
            (cachedWidthFactor_ > 0.01f || cachedCrossfeedMix_ > 0.01f || cachedDepthMix_ > 0.01f);
        const bool modeEnteredFullDsp = hasProcessedFramesSinceFlush_ && prevMode == kPipelineBypass;
        const bool majorTopologyToggled = hasProcessedFramesSinceFlush_ && prevMode == kPipelineFullDsp && (
            carCabinActive != lastCarCabinActiveForXfade_ ||
            nextSpatialStage != lastSpatialStageActiveForXfade_
        );
        if (modeEnteredFullDsp || majorTopologyToggled) {
            currentWetMix_ = 0.0;
            targetWetMix_ = 1.0;
            wetMixStepPerFrame_ = xfadeStep;
        } else if (prevMode == kPipelineNone) {
            currentWetMix_ = 1.0;
            targetWetMix_ = 1.0;
            wetMixStepPerFrame_ = 0.0;
        } else {
            targetWetMix_ = 1.0;
            if (wetMixStepPerFrame_ <= 0.0) {
                wetMixStepPerFrame_ = xfadeStep;
            }
        }
        lastCarCabinActiveForXfade_ = carCabinActive;
        lastSpatialStageActiveForXfade_ = nextSpatialStage;
    }
    lastPipelineMode_ = kPipelineFullDsp;
    hasProcessedFramesSinceFlush_ = true;

    // 1.85 kHz Navigation Spectral Ducking (800 Hz ~ 3.2 kHz gentle -3.5 dB vocal notch)
    if (navSpectralDuckActive && !fadingOutFromFullDsp) {
        const double minActiveDuck = std::min(currentDuckEnvelope_, focusDuckGain);
        double depthRatio = 1.0;
        if (focusDuckGain < 0.96) {
            const double denom = std::max(0.15, 1.0 - clampDouble(focusDuckGain, 0.15, 0.85));
            depthRatio = clampDouble((1.0 - minActiveDuck) / denom, 0.0, 1.0);
        }
        const double targetCutDb = -3.5 * depthRatio;
        if (std::abs(targetCutDb - lastSpectralDuckCutDb_) > 0.12 || navSpectralDuckFilter_.isBypass()) {
            navSpectralDuckFilter_.configurePeaking(1850.0, sampleRate, targetCutDb, 0.85);
            lastSpectralDuckCutDb_ = targetCutDb;
        }
    } else if (!navSpectralDuckFilter_.isBypass()) {
        navSpectralDuckFilter_.setBypass();
        lastSpectralDuckCutDb_ = 0.0;
    }

    const bool useSmartNavRamp = navSpectralDuckActive || carCabinActive;
    const double duckAttackAlpha = useSmartNavRamp ? cachedSmartDuckAttackAlpha_ : 0.004;
    const double duckReleaseAlpha = useSmartNavRamp ? cachedSmartDuckReleaseAlpha_ : 0.003;

    const double preGain = cachedLinearPreampGain_;
    bool effectiveAntiClip = false;
    double carRightGain = 1.0;
    double phaseStep = 0.0;
    if (fadingOutFromFullDsp) {
        effectiveAntiClip = antiClip || cachedAntiClipForXfade_;
        carRightGain = cachedCarRightGainForXfade_;
        phaseStep = cachedPhaseStepForXfade_;
    } else {
        effectiveAntiClip = antiClip;
        carRightGain = carCabinActive ? cachedCarRightLinearGain_ : 1.0;
        const int32_t rotSpeed = dspActive ? clampInt32(params.rotationSpeed, 0, 100) : 0;
        phaseStep = (rotSpeed > 0)
            ? ((kTwoPi * (0.20 + static_cast<double>(rotSpeed) * 0.016)) / sampleRate)
            : 0.0;
        cachedAntiClipForXfade_ = effectiveAntiClip;
        cachedCarRightGainForXfade_ = carRightGain;
        cachedPhaseStepForXfade_ = phaseStep;
    }

    const double targetLeftBaseGain = (balance > 0.0 ? clampDouble(1.0 - balance, 0.0, 1.0) : 1.0) * preGain;
    const double targetRightBaseGain = (balance < 0.0 ? clampDouble(1.0 + balance, 0.0, 1.0) : 1.0) * preGain * carRightGain;

    const bool dspPipelineEnabled = dspActive || carCabinActive || eqLoudnessComp || fadingOutFromFullDsp;
    const bool hasSpatialStage = isStereo &&
        (cachedWidthFactor_ > 0.01f || cachedCrossfeedMix_ > 0.01f || cachedDepthMix_ > 0.01f);
    const bool hasRotationStage = isStereo && (phaseStep > 0.0);
    const bool hasReverbStage = stereoReverb_.isActive();
    const bool hasCarItdStage = isStereo && (activeCarLeftItdDelaySamples_ > 0U);
    const bool hasNavDuckFilter = !navSpectralDuckFilter_.isBypass();
    const bool runConvolverStage = convolverStageActive ||
        (fadingOutFromFullDsp && lastConvolverActiveForXfade_ && convolver_.isActiveRT());
    const double irsTargetWet = convolverStageActive
        ? clampDouble(static_cast<double>(clampInt32(params.irsWetMix, 0, 1000)) / 1000.0, 0.0, 1.0)
        : cachedIrsWetForXfade_;
    if (convolverStageActive) {
        lastConvolverActiveForXfade_ = true;
        cachedIrsWetForXfade_ = irsTargetWet;
    } else if (!fadingOutFromFullDsp) {
        lastConvolverActiveForXfade_ = false;
        cachedIrsWetForXfade_ = 0.0;
        convolver_.primeWetMixRT(0.0);
    }
    const double irsWetRampStep = 1.0 / std::max(1.0, sampleRate * 0.032);

    const double rotCosStep = hasRotationStage ? std::cos(phaseStep) : 1.0;
    const double rotSinStep = hasRotationStage ? std::sin(phaseStep) : 0.0;
    const double minVolClamp = (dspActive || carCabinActive || fadingOutFromFullDsp) ? 0.78 : 0.65;
    const double maxVolClamp = (dspActive || carCabinActive || fadingOutFromFullDsp) ? 1.24 : 1.45;
    constexpr double kLimThreshold = 0.955;

    uint32_t offset = 0U;
    uint32_t remaining = frameCount;

    while (remaining > 0U) {
        const uint32_t n = remaining > kBlockFrames ? kBlockFrames : remaining;

        // 1. Read & sanitize Float32 input into 64-bit Double block workspace
        for (uint32_t i = 0U; i < n; ++i) {
            const double inL = (leftChannel != nullptr)
                ? sanitizeAndClampDouble(static_cast<double>(leftChannel[offset + i]), -4.0, 4.0, 0.0)
                : 0.0;
            const double inR = (rightChannel != nullptr)
                ? sanitizeAndClampDouble(static_cast<double>(rightChannel[offset + i]), -4.0, 4.0, 0.0)
                : inL;
            blockL_[i] = (leftChannel != nullptr) ? inL : inR;
            blockR_[i] = inR;
        }

        const bool needDryWetMix = (currentWetMix_ < 0.999999) || (targetWetMix_ < 0.999999);
        if (needDryWetMix) {
            std::copy_n(blockL_.data(), n, dryBlockL_.data());
            std::copy_n(blockR_.data(), n, dryBlockR_.data());
        }

        // 2. Smooth gain + ducking envelope + optional cross-track volume normalization
        double sLGain = smoothLeftGain_;
        double sRGain = smoothRightGain_;
        double duckEnv = currentDuckEnvelope_;

        if (!volNorm &&
            std::abs(targetLeftBaseGain - sLGain) < 1e-6 &&
            std::abs(targetRightBaseGain - sRGain) < 1e-6 &&
            std::abs(focusDuckGain - duckEnv) < 1e-6) {
            const double gL = sLGain * duckEnv;
            const double gR = sRGain * duckEnv;
            if (std::abs(gL - 1.0) > 1e-6 || std::abs(gR - 1.0) > 1e-6) {
                for (uint32_t i = 0U; i < n; ++i) {
                    blockL_[i] *= gL;
                    blockR_[i] *= gR;
                }
            }
        } else {
            double env = smoothedEnvelope_;
            double normG = currentNormGain_;
            for (uint32_t i = 0U; i < n; ++i) {
                const double rawL = blockL_[i];
                const double rawR = blockR_[i];
                sLGain += (targetLeftBaseGain - sLGain) * 0.005;
                sRGain += (targetRightBaseGain - sRGain) * 0.005;
                const double envAlpha = (focusDuckGain < duckEnv) ? duckAttackAlpha : duckReleaseAlpha;
                duckEnv += (focusDuckGain - duckEnv) * envAlpha;

                double ng = 1.0;
                if (volNorm) {
                    const double frameEnergy = 0.5 * (std::abs(rawL) + std::abs(rawR));
                    if (frameEnergy > 0.012) {
                        const double alpha = (frameEnergy > env) ? 0.0005 : 0.00014;
                        env += alpha * (frameEnergy - env);
                        const double denom = env > 0.05 ? env : 0.05;
                        const double desiredGain = clampDouble(0.24 / denom, minVolClamp, maxVolClamp);
                        normG += 0.0004 * (desiredGain - normG);
                    }
                    ng = normG;
                }

                const double common = ng * duckEnv;
                blockL_[i] = rawL * (common * sLGain);
                blockR_[i] = rawR * (common * sRGain);
            }
            smoothedEnvelope_ = std::isfinite(env) ? env : 0.22;
            currentNormGain_ = std::isfinite(normG) ? normG : 1.0;
            smoothLeftGain_ = std::isfinite(sLGain) ? sLGain : 1.0;
            smoothRightGain_ = std::isfinite(sRGain) ? sRGain : 1.0;
            currentDuckEnvelope_ = sanitizeAndClampDouble(duckEnv, 0.10, 1.0, 1.0);
        }

        // 2.5 1.85 kHz navigation spectral ducking filter
        if (hasNavDuckFilter) {
            navSpectralDuckFilter_.processBlockStereo(blockL_.data(), blockR_.data(), n);
        }

        if (dspPipelineEnabled) {
            // 3. Compacted active 64-bit Biquad cascade (DF2T double precision)
            for (uint32_t fIdx = 0U; fIdx < activeBiquadCount_; ++fIdx) {
                activeBiquads_[fIdx]->processBlockStereo(blockL_.data(), blockR_.data(), n);
            }

            // 4. Car Driver Sweet Spot left-channel ITD micro-delay (exact 1024-sample ring buffer)
            if (hasCarItdStage) {
                const uint32_t itdOffset = kMaxCarItdSamples - activeCarLeftItdDelaySamples_;
                uint32_t wIdx = carDriverItdWriteIdx_;
                for (uint32_t i = 0U; i < n; ++i) {
                    carDriverItdBufferL_[wIdx] = blockL_[i];
                    blockL_[i] = carDriverItdBufferL_[(wIdx + itdOffset) & kCarItdMask];
                    wIdx = (wIdx + 1U) & kCarItdMask;
                }
                carDriverItdWriteIdx_ = wIdx;
            }

            // 5. Spatial Soundstage (Bauer Crossfeed + M/S Bass-Anchored Width + Haas + Stage Depth)
            if (hasSpatialStage) {
                uint32_t hWrite = haasWriteIdx_;
                float sLp = sideLowpass_;
                float cfLpL = crossfeedLpL_;
                float cfLpR = crossfeedLpR_;
                const bool doCross = cachedCrossfeedMix_ > 0.01f;
                const bool doWidth = cachedWidthFactor_ > 0.01f;
                const bool doDepth = cachedDepthMix_ > 0.01f;

                const uint32_t cfOffset = kMaxHaasSamples - activeCrossfeedDelay_;
                const uint32_t haasOffset = kMaxHaasSamples - activeHaasDelay_;
                const uint32_t depthOffsetL = kMaxHaasSamples - activeDepthDelayL_;
                const uint32_t depthOffsetR = kMaxHaasSamples - activeDepthDelayR_;

                const float crossDry = 1.0f - cachedCrossfeedMix_ * 0.26f;
                const float widthGain = 1.0f + cachedWidthFactor_;
                const float depthDry = 1.0f - cachedDepthMix_ * 0.16f;

                for (uint32_t i = 0U; i < n; ++i) {
                    float sL = static_cast<float>(blockL_[i]);
                    float sR = static_cast<float>(blockR_[i]);
                    haasBufferL_[hWrite] = sL;
                    haasBufferR_[hWrite] = sR;

                    if (doCross) {
                        const uint32_t cfIdx = (hWrite + cfOffset) & kHaasMask;
                        cfLpL += cachedCrossfeedAlpha_ * (haasBufferL_[cfIdx] - cfLpL);
                        cfLpR += cachedCrossfeedAlpha_ * (haasBufferR_[cfIdx] - cfLpR);
                        const float nextL = sL * crossDry + cfLpR * cachedCrossfeedMix_;
                        const float nextR = sR * crossDry + cfLpL * cachedCrossfeedMix_;
                        sL = nextL;
                        sR = nextR;
                    }

                    if (doWidth) {
                        const uint32_t readIdx = (hWrite + haasOffset) & kHaasMask;
                        const float delayedL = haasBufferL_[readIdx];
                        const float delayedR = haasBufferR_[readIdx];
                        const float mid = (sL + sR) * 0.5f;
                        const float rawSide = (sL - sR) * 0.5f;
                        sLp += cachedSideLowpassAlpha_ * (rawSide - sLp);
                        const float highSide = rawSide - sLp;
                        const float haasDiff = (delayedL - delayedR) * 0.5f * cachedHaasCrossMix_;
                        const float expandedSide = sLp + highSide * widthGain + haasDiff;
                        sL = (mid + expandedSide) * cachedWidthEnergyComp_;
                        sR = (mid - expandedSide) * cachedWidthEnergyComp_;
                    }

                    if (doDepth) {
                        const uint32_t dIdxL = (hWrite + depthOffsetL) & kHaasMask;
                        const uint32_t dIdxR = (hWrite + depthOffsetR) & kHaasMask;
                        const float earlyL = haasBufferL_[dIdxL] * 0.65f - haasBufferR_[dIdxR] * 0.35f;
                        const float earlyR = haasBufferR_[dIdxR] * 0.65f - haasBufferL_[dIdxL] * 0.35f;
                        sL = sL * depthDry + earlyL * cachedDepthMix_;
                        sR = sR * depthDry + earlyR * cachedDepthMix_;
                    }

                    blockL_[i] = static_cast<double>(sL);
                    blockR_[i] = static_cast<double>(sR);
                    hWrite = (hWrite + 1U) & kHaasMask;
                }
                haasWriteIdx_ = hWrite;
                sideLowpass_ = flushDenormalFloat(sLp);
                crossfeedLpL_ = flushDenormalFloat(cfLpL);
                crossfeedLpR_ = flushDenormalFloat(cfLpR);
            }

            // 6. 360-degree dynamic rotation (complex phasor recurrence, zero trig inside sample loop)
            if (hasRotationStage) {
                double rCos = std::cos(rotationPhase_);
                double rSin = std::sin(rotationPhase_);
                for (uint32_t i = 0U; i < n; ++i) {
                    const double nextCos = rCos * rotCosStep - rSin * rotSinStep;
                    const double nextSin = rSin * rotCosStep + rCos * rotSinStep;
                    rCos = nextCos;
                    rSin = nextSin;
                    const double pan = rSin * 0.35;
                    const double depthMod = 0.95 + 0.05 * rCos;
                    const double gainL = (pan > 0.0 ? 1.0 - pan : 1.0) * depthMod;
                    const double gainR = (pan < 0.0 ? 1.0 + pan : 1.0) * depthMod;
                    blockL_[i] *= gainL;
                    blockR_[i] *= gainR;
                }
                rotationPhase_ = std::fmod(rotationPhase_ + phaseStep * static_cast<double>(n), kTwoPi);
                if (!std::isfinite(rotationPhase_)) {
                    rotationPhase_ = 0.0;
                }
            }

            // 6.5 513-bin Hermitian half-spectrum UPOLS stereo FFT convolver (.irs/.wav)
            if (runConvolverStage) {
                convolver_.processBlockStereoRT(
                    blockL_.data(),
                    blockR_.data(),
                    n,
                    irsTargetWet,
                    irsWetRampStep
                );
            }

            // 7. Stereo Schroeder Reverb
            if (hasReverbStage) {
                stereoReverb_.processBlockStereo(blockL_.data(), blockR_.data(), n);
            }
        }

        // 8. Stereo-linked True Envelope Peak Limiter + Soft-Limit (64-bit double)
        if (effectiveAntiClip) {
            double limEnv = limiterEnvelope_;
            const double limAtt = cachedLimAttackCoeff_;
            const double limRel = cachedLimReleaseCoeff_;

            for (uint32_t i = 0U; i < n; ++i) {
                double outL = std::isfinite(blockL_[i]) ? blockL_[i] : 0.0;
                double outR = std::isfinite(blockR_[i]) ? blockR_[i] : 0.0;
                const double aL = std::abs(outL);
                const double aR = std::abs(outR);
                const double peak = aL >= aR ? aL : aR;
                const double coeff = (peak > limEnv) ? limAtt : limRel;
                limEnv += coeff * (peak - limEnv);

                if (limEnv > kLimThreshold) {
                    const double envGain = clampDouble(kLimThreshold / limEnv, 0.35, 1.0);
                    outL *= envGain;
                    outR *= envGain;
                    if (std::abs(outL) > 0.94) outL = softLimitDouble(outL);
                    if (std::abs(outR) > 0.94) outR = softLimitDouble(outR);
                    blockL_[i] = outL;
                    blockR_[i] = outR;
                } else if (peak > 0.94) {
                    blockL_[i] = (aL > 0.94) ? softLimitDouble(outL) : outL;
                    blockR_[i] = (aR > 0.94) ? softLimitDouble(outR) : outR;
                } else {
                    blockL_[i] = outL;
                    blockR_[i] = outR;
                }
            }
            limiterEnvelope_ = flushDenormalDouble(limEnv);
        }

        // 8.5 Smooth 64ms Raised-Cosine dry/wet crossfade during live pipeline switches
        if (needDryWetMix) {
            double wetMix = currentWetMix_;
            const double tgtWet = targetWetMix_;
            const double step = wetMixStepPerFrame_;
            for (uint32_t i = 0U; i < n; ++i) {
                if (wetMix != tgtWet) {
                    wetMix = (wetMix < tgtWet)
                        ? std::min(tgtWet, wetMix + step)
                        : std::max(tgtWet, wetMix - step);
                }
                const double m = 0.5 * (1.0 - std::cos(kPi * wetMix));
                const double invM = 1.0 - m;
                blockL_[i] = dryBlockL_[i] * invM + blockL_[i] * m;
                blockR_[i] = dryBlockR_[i] * invM + blockR_[i] * m;
            }
            currentWetMix_ = wetMix;
        }

        // 9. Sanitized Float32 writeback (guaranteed finite and within [-1.0, 1.0])
        if (isStereo) {
            for (uint32_t i = 0U; i < n; ++i) {
                leftChannel[offset + i] = sanitizeSampleFloat(static_cast<float>(blockL_[i]));
                rightChannel[offset + i] = sanitizeSampleFloat(static_cast<float>(blockR_[i]));
            }
        } else if (leftChannel != nullptr) {
            for (uint32_t i = 0U; i < n; ++i) {
                const double mono = 0.5 * (blockL_[i] + blockR_[i]);
                leftChannel[offset + i] = sanitizeSampleFloat(static_cast<float>(mono));
            }
        } else if (rightChannel != nullptr) {
            for (uint32_t i = 0U; i < n; ++i) {
                const double mono = 0.5 * (blockL_[i] + blockR_[i]);
                rightChannel[offset + i] = sanitizeSampleFloat(static_cast<float>(mono));
            }
        }

        offset += n;
        remaining -= n;
    }

    applyPostEnvelopesToFloatChannels();

    if (fadingOutFromFullDsp && currentWetMix_ <= 1e-6) {
        clearTransientState();
        lastPipelineMode_ = kPipelineBypass;
        lastCarCabinActiveForXfade_ = false;
        lastSpatialStageActiveForXfade_ = false;
    }
}
