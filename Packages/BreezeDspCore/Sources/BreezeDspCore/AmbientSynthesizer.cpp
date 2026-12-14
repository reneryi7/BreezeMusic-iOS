#include "AmbientSynthesizer.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>

namespace breeze {
namespace dsp {

namespace {

constexpr uint64_t kLeftSeed = 0x9E3779B97F4A7C15ULL;
constexpr uint64_t kRightSeed = 0xD1B54A32D192ED03ULL;
constexpr double kReferenceSampleRate = 24000.0;
constexpr double kOceanBreathFreqHz = 0.12;
constexpr double kStereoOceanPhaseOffsetRad = 0.18;

inline uint64_t nextXorShift64Star(uint64_t &state) noexcept {
    uint64_t x = state;
    x ^= x >> 12U;
    x ^= x << 25U;
    x ^= x >> 27U;
    state = x;
    return x * 2685821657736338717ULL;
}

inline float nextUniform01(uint64_t &state) noexcept {
    constexpr float kInv24 = 1.0f / 16777216.0f;
    return static_cast<float>(nextXorShift64Star(state) >> 40U) * kInv24;
}

inline float stepRamp(float current, float target, float step) noexcept {
    if (current < target) {
        const float next = current + step;
        return next > target ? target : next;
    }
    if (current > target) {
        const float next = current - step;
        return next < target ? target : next;
    }
    return target;
}

} // namespace

BreezeAmbientParams makeDefaultAmbientParams() noexcept {
    BreezeAmbientParams p{};
    p.masterEnabled = false;
    p.rainLevel = 0.0f;
    p.vinylLevel = 0.0f;
    p.campfireLevel = 0.0f;
    p.oceanLevel = 0.0f;
    p.duckScale = 1.0f;
    return p;
}

} // namespace dsp
} // namespace breeze

using namespace breeze::dsp;

BreezeAmbientEngine::BreezeAmbientEngine(double initialSampleRate) noexcept
    : sampleRate_(sanitizeSampleRate(initialSampleRate)),
      paramBuffer_(makeDefaultAmbientParams()),
      activeParams_(makeDefaultAmbientParams()) {
    ensureRateCoeffs(sampleRate_.load(std::memory_order_relaxed));
    resetStateInternal();
}

void BreezeAmbientEngine::configure(double sampleRate) noexcept {
    if (sampleRate > 0.0 && std::isfinite(sampleRate)) {
        const double sr = sanitizeSampleRate(sampleRate);
        sampleRate_.store(sr, std::memory_order_release);
    }
    pendingReset_.store(true, std::memory_order_release);
}

void BreezeAmbientEngine::reset() noexcept {
    pendingReset_.store(true, std::memory_order_release);
}

void BreezeAmbientEngine::resetStateInternal() noexcept {
    leftVoice_.reset(kLeftSeed);
    rightVoice_.reset(kRightSeed);
    smoothRainGain_ = 0.0f;
    smoothVinylGain_ = 0.0f;
    smoothCampfireGain_ = 0.0f;
    smoothOceanGain_ = 0.0f;
    oceanPhase_ = 0.0;
}

void BreezeAmbientEngine::updateParams(const BreezeAmbientParams &params) noexcept {
    paramBuffer_.publish(params);
}

void BreezeAmbientEngine::ensureRateCoeffs(double sampleRate) noexcept {
    const double sr = sanitizeSampleRate(sampleRate);
    if (sr == cachedSampleRate_) {
        return;
    }
    cachedSampleRate_ = sr;

    const double srRatio = kReferenceSampleRate / sr;
    const double sqrtRatio = std::sqrt(srRatio > 0.0 ? srRatio : 1.0);

    // 20 ms linear ramp per full-scale step (click-free channel/master toggling)
    const double rampFrames = std::max(1.0, 0.020 * sr);
    gainRampStep_ = static_cast<float>(1.0 / rampFrames);

    // Rain channel (soft pink noise + roof micro-droplet impulses)
    rainLpDecay_ = static_cast<float>(clampDouble(std::pow(0.82, srRatio), 0.10, 0.995));
    rainLpGain_ = 1.0f - rainLpDecay_;
    dropTriggerProb_ = static_cast<float>(clampDouble(0.0022 * srRatio, 0.00005, 0.05));
    dropDecay_ = static_cast<float>(clampDouble(std::pow(0.96, srRatio), 0.50, 0.999));

    // Vinyl channel (warm tape hiss + retro vinyl crackle pops)
    vinylHissDecay_ = static_cast<float>(clampDouble(std::pow(0.90, srRatio), 0.20, 0.998));
    vinylHissGain_ = 1.0f - vinylHissDecay_;
    vinylPopTriggerProb_ = static_cast<float>(clampDouble(0.0009 * srRatio, 0.00002, 0.05));
    vinylPopDecay_ = static_cast<float>(clampDouble(std::pow(0.78, srRatio), 0.30, 0.995));

    // Campfire channel (low-frequency warm rumble + pine wood crackle sparks)
    fireRumbleDecay_ = static_cast<float>(clampDouble(std::pow(0.985, srRatio), 0.70, 0.9995));
    fireRumbleInputScale_ = static_cast<float>(clampDouble(0.04 * sqrtRatio, 0.005, 0.12));
    fireCrackTriggerProb_ = static_cast<float>(clampDouble(0.0014 * srRatio, 0.00003, 0.05));
    fireCrackDecay_ = static_cast<float>(clampDouble(std::pow(0.91, srRatio), 0.40, 0.998));

    // Deep ocean channel (0.12 Hz slow breathing wave envelope + brown/pink surf)
    oceanBrownDecay_ = static_cast<float>(clampDouble(std::pow(0.97, srRatio), 0.60, 0.999));
    oceanBrownInputScale_ = static_cast<float>(clampDouble(0.16 * sqrtRatio, 0.02, 0.40));
    oceanStep_ = (kTwoPi * kOceanBreathFreqHz) / sr;
    oceanCosStep_ = std::cos(oceanStep_);
    oceanSinStep_ = std::sin(oceanStep_);
}

float BreezeAmbientEngine::renderVoiceSample(
    VoiceState &voice,
    float rGain,
    float vGain,
    float cGain,
    float oGain,
    double oceanSinVal
) const noexcept {
    const float white = nextUniform01(voice.rngState) * 2.0f - 1.0f;

    const bool rActive = rGain > 0.0f;
    const bool vActive = vGain > 0.0f;
    const bool cActive = cGain > 0.0f;
    const bool oActive = oGain > 0.0f;
    const bool needPink = rActive || oActive;

    float pink = 0.0f;
    if (needPink) {
        voice.b0 = 0.99765f * voice.b0 + white * 0.0990460f;
        voice.b1 = 0.96300f * voice.b1 + white * 0.2965164f;
        voice.b2 = 0.57000f * voice.b2 + white * 1.0526913f;
        pink = (voice.b0 + voice.b1 + voice.b2 + white * 0.1848f) * 0.12f;
    }

    float sample = 0.0f;

    if (rActive) {
        voice.rainLp = voice.rainLp * rainLpDecay_ + pink * rainLpGain_;
        const float u = nextUniform01(voice.rngState);
        if (u < dropTriggerProb_) {
            voice.dropEnv = (u / dropTriggerProb_) * 0.35f;
        }
        voice.dropEnv *= dropDecay_;
        const float rainSig = voice.rainLp * 0.85f + white * voice.dropEnv * 0.30f;
        sample += rainSig * rGain * 0.32f;
    }

    if (vActive) {
        voice.vinylHissLp = voice.vinylHissLp * vinylHissDecay_ + white * vinylHissGain_;
        const float u = nextUniform01(voice.rngState);
        if (u < vinylPopTriggerProb_) {
            voice.vinylPopEnv = 0.45f + (u / vinylPopTriggerProb_) * 0.45f;
        }
        voice.vinylPopEnv *= vinylPopDecay_;
        const float vinylSig = voice.vinylHissLp * 0.18f + (white * voice.vinylPopEnv * 0.55f);
        sample += vinylSig * vGain * 0.26f;
    }

    if (cActive) {
        const float nextRumble = clampFloat(voice.fireRumble + white * fireRumbleInputScale_, -0.6f, 0.6f);
        voice.fireRumble = nextRumble * fireRumbleDecay_;
        const float u = nextUniform01(voice.rngState);
        if (u < fireCrackTriggerProb_) {
            voice.fireCrackEnv = 0.50f + (u / fireCrackTriggerProb_) * 0.50f;
        }
        voice.fireCrackEnv *= fireCrackDecay_;
        const float fireSig = voice.fireRumble * 0.55f + (white * voice.fireCrackEnv * 0.45f);
        sample += fireSig * cGain * 0.30f;
    }

    if (oActive) {
        const float waveEnv = static_cast<float>((oceanSinVal + 1.0) * 0.5);
        const float shapedEnv = 0.18f + 0.82f * (waveEnv * waveEnv);
        const float nextBrown = clampFloat(voice.oceanBrown + pink * oceanBrownInputScale_, -0.8f, 0.8f);
        voice.oceanBrown = nextBrown * oceanBrownDecay_;
        const float oceanSig = (voice.oceanBrown * 0.75f + pink * 0.25f * waveEnv) * shapedEnv;
        sample += oceanSig * oGain * 0.35f;
    }

    if (!std::isfinite(sample)) {
        return 0.0f;
    }
    return clampFloat(sample, -0.75f, 0.75f);
}

void BreezeAmbientEngine::processMonoF32(float *outputChannel, uint32_t frameCount) noexcept {
    if (outputChannel == nullptr || frameCount == 0U) {
        return;
    }

    if (pendingReset_.exchange(false, std::memory_order_acquire)) {
        resetStateInternal();
    }
    paramBuffer_.consumeIfUpdated(activeParams_);
    const double sr = sampleRate_.load(std::memory_order_acquire);
    ensureRateCoeffs(sr);

    const float duck = sanitizeAndClampFloat(activeParams_.duckScale, 0.0f, 1.0f, 1.0f);
    const bool enabled = activeParams_.masterEnabled && duck > 0.0f;
    const float tgtR = enabled ? sanitizeAndClampFloat(activeParams_.rainLevel, 0.0f, 1.0f, 0.0f) * duck : 0.0f;
    const float tgtV = enabled ? sanitizeAndClampFloat(activeParams_.vinylLevel, 0.0f, 1.0f, 0.0f) * duck : 0.0f;
    const float tgtC = enabled ? sanitizeAndClampFloat(activeParams_.campfireLevel, 0.0f, 1.0f, 0.0f) * duck : 0.0f;
    const float tgtO = enabled ? sanitizeAndClampFloat(activeParams_.oceanLevel, 0.0f, 1.0f, 0.0f) * duck : 0.0f;

    float curR = smoothRainGain_;
    float curV = smoothVinylGain_;
    float curC = smoothCampfireGain_;
    float curO = smoothOceanGain_;

    // Fast silence path when completely off and ramps have settled to zero
    if (tgtR <= 0.0f && tgtV <= 0.0f && tgtC <= 0.0f && tgtO <= 0.0f &&
        curR <= 0.0f && curV <= 0.0f && curC <= 0.0f && curO <= 0.0f) {
        std::fill_n(outputChannel, frameCount, 0.0f);
        return;
    }

    const bool needOceanOsc = (tgtO > 0.0f) || (curO > 0.0f);
    double oCos = needOceanOsc ? std::cos(oceanPhase_) : 1.0;
    double oSin = needOceanOsc ? std::sin(oceanPhase_) : 0.0;
    const float step = gainRampStep_;

    for (uint32_t i = 0U; i < frameCount; ++i) {
        curR = stepRamp(curR, tgtR, step);
        curV = stepRamp(curV, tgtV, step);
        curC = stepRamp(curC, tgtC, step);
        curO = stepRamp(curO, tgtO, step);

        if (needOceanOsc) {
            const double nextCos = oCos * oceanCosStep_ - oSin * oceanSinStep_;
            const double nextSin = oSin * oceanCosStep_ + oCos * oceanSinStep_;
            oCos = nextCos;
            oSin = nextSin;
        }

        if (curR <= 0.0f && curV <= 0.0f && curC <= 0.0f && curO <= 0.0f) {
            outputChannel[i] = 0.0f;
        } else {
            outputChannel[i] = renderVoiceSample(leftVoice_, curR, curV, curC, curO, oSin);
        }
    }

    smoothRainGain_ = curR;
    smoothVinylGain_ = curV;
    smoothCampfireGain_ = curC;
    smoothOceanGain_ = curO;

    if (needOceanOsc) {
        oceanPhase_ = std::fmod(oceanPhase_ + oceanStep_ * static_cast<double>(frameCount), kTwoPi);
        if (!std::isfinite(oceanPhase_)) {
            oceanPhase_ = 0.0;
        }
    }

    leftVoice_.b0 = flushDenormalFloat(leftVoice_.b0);
    leftVoice_.b1 = flushDenormalFloat(leftVoice_.b1);
    leftVoice_.b2 = flushDenormalFloat(leftVoice_.b2);
    leftVoice_.rainLp = flushDenormalFloat(leftVoice_.rainLp);
    leftVoice_.dropEnv = flushDenormalFloat(leftVoice_.dropEnv);
    leftVoice_.vinylPopEnv = flushDenormalFloat(leftVoice_.vinylPopEnv);
    leftVoice_.vinylHissLp = flushDenormalFloat(leftVoice_.vinylHissLp);
    leftVoice_.fireRumble = flushDenormalFloat(leftVoice_.fireRumble);
    leftVoice_.fireCrackEnv = flushDenormalFloat(leftVoice_.fireCrackEnv);
    leftVoice_.oceanBrown = flushDenormalFloat(leftVoice_.oceanBrown);
}

void BreezeAmbientEngine::processStereoF32(
    float *leftChannel,
    float *rightChannel,
    uint32_t frameCount
) noexcept {
    if (frameCount == 0U || (leftChannel == nullptr && rightChannel == nullptr)) {
        return;
    }
    if (rightChannel == nullptr) {
        processMonoF32(leftChannel, frameCount);
        return;
    }
    if (leftChannel == nullptr) {
        processMonoF32(rightChannel, frameCount);
        return;
    }

    if (pendingReset_.exchange(false, std::memory_order_acquire)) {
        resetStateInternal();
    }
    paramBuffer_.consumeIfUpdated(activeParams_);
    const double sr = sampleRate_.load(std::memory_order_acquire);
    ensureRateCoeffs(sr);

    const float duck = sanitizeAndClampFloat(activeParams_.duckScale, 0.0f, 1.0f, 1.0f);
    const bool enabled = activeParams_.masterEnabled && duck > 0.0f;
    const float tgtR = enabled ? sanitizeAndClampFloat(activeParams_.rainLevel, 0.0f, 1.0f, 0.0f) * duck : 0.0f;
    const float tgtV = enabled ? sanitizeAndClampFloat(activeParams_.vinylLevel, 0.0f, 1.0f, 0.0f) * duck : 0.0f;
    const float tgtC = enabled ? sanitizeAndClampFloat(activeParams_.campfireLevel, 0.0f, 1.0f, 0.0f) * duck : 0.0f;
    const float tgtO = enabled ? sanitizeAndClampFloat(activeParams_.oceanLevel, 0.0f, 1.0f, 0.0f) * duck : 0.0f;

    float curR = smoothRainGain_;
    float curV = smoothVinylGain_;
    float curC = smoothCampfireGain_;
    float curO = smoothOceanGain_;

    if (tgtR <= 0.0f && tgtV <= 0.0f && tgtC <= 0.0f && tgtO <= 0.0f &&
        curR <= 0.0f && curV <= 0.0f && curC <= 0.0f && curO <= 0.0f) {
        std::fill_n(leftChannel, frameCount, 0.0f);
        std::fill_n(rightChannel, frameCount, 0.0f);
        return;
    }

    const bool needOceanOsc = (tgtO > 0.0f) || (curO > 0.0f);
    double oCosL = needOceanOsc ? std::cos(oceanPhase_) : 1.0;
    double oSinL = needOceanOsc ? std::sin(oceanPhase_) : 0.0;
    const double offsetCos = std::cos(kStereoOceanPhaseOffsetRad);
    const double offsetSin = std::sin(kStereoOceanPhaseOffsetRad);
    const float step = gainRampStep_;

    for (uint32_t i = 0U; i < frameCount; ++i) {
        curR = stepRamp(curR, tgtR, step);
        curV = stepRamp(curV, tgtV, step);
        curC = stepRamp(curC, tgtC, step);
        curO = stepRamp(curO, tgtO, step);

        double oSinR = oSinL;
        if (needOceanOsc) {
            const double nextCos = oCosL * oceanCosStep_ - oSinL * oceanSinStep_;
            const double nextSin = oSinL * oceanCosStep_ + oCosL * oceanSinStep_;
            oCosL = nextCos;
            oSinL = nextSin;
            // sin(phase + stereoOffset) = sin(phase)*cos(offset) + cos(phase)*sin(offset)
            oSinR = oSinL * offsetCos + oCosL * offsetSin;
        }

        if (curR <= 0.0f && curV <= 0.0f && curC <= 0.0f && curO <= 0.0f) {
            leftChannel[i] = 0.0f;
            rightChannel[i] = 0.0f;
        } else {
            leftChannel[i] = renderVoiceSample(leftVoice_, curR, curV, curC, curO, oSinL);
            rightChannel[i] = renderVoiceSample(rightVoice_, curR, curV, curC, curO, oSinR);
        }
    }

    smoothRainGain_ = curR;
    smoothVinylGain_ = curV;
    smoothCampfireGain_ = curC;
    smoothOceanGain_ = curO;

    if (needOceanOsc) {
        oceanPhase_ = std::fmod(oceanPhase_ + oceanStep_ * static_cast<double>(frameCount), kTwoPi);
        if (!std::isfinite(oceanPhase_)) {
            oceanPhase_ = 0.0;
        }
    }

    auto flushVoice = [](VoiceState &v) noexcept {
        v.b0 = flushDenormalFloat(v.b0);
        v.b1 = flushDenormalFloat(v.b1);
        v.b2 = flushDenormalFloat(v.b2);
        v.rainLp = flushDenormalFloat(v.rainLp);
        v.dropEnv = flushDenormalFloat(v.dropEnv);
        v.vinylPopEnv = flushDenormalFloat(v.vinylPopEnv);
        v.vinylHissLp = flushDenormalFloat(v.vinylHissLp);
        v.fireRumble = flushDenormalFloat(v.fireRumble);
        v.fireCrackEnv = flushDenormalFloat(v.fireCrackEnv);
        v.oceanBrown = flushDenormalFloat(v.oceanBrown);
    };
    flushVoice(leftVoice_);
    flushVoice(rightVoice_);
}
