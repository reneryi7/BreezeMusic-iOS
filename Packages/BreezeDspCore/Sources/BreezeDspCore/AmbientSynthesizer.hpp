#ifndef BREEZE_DSP_AMBIENT_SYNTHESIZER_HPP
#define BREEZE_DSP_AMBIENT_SYNTHESIZER_HPP

#include "BreezeDspCore.h"
#include "LockFreeTripleBuffer.hpp"

#include <atomic>
#include <cstdint>

namespace breeze {
namespace dsp {

BreezeAmbientParams makeDefaultAmbientParams() noexcept;

} // namespace dsp
} // namespace breeze

/// 4-channel procedural ambient sound synthesizer (Rain / Vinyl / Campfire / 0.12Hz Ocean).
/// Real-time guarantee: zero heap allocations, zero locks, deterministic xorshift64* PRNG,
/// click-free 20ms per-channel gain ramping.
struct BreezeAmbientEngine {
    explicit BreezeAmbientEngine(double initialSampleRate) noexcept;

    void configure(double sampleRate) noexcept;
    void reset() noexcept;
    void updateParams(const BreezeAmbientParams &params) noexcept;

    void processMonoF32(float *outputChannel, uint32_t frameCount) noexcept;
    void processStereoF32(float *leftChannel, float *rightChannel, uint32_t frameCount) noexcept;

private:
    struct VoiceState {
        uint64_t rngState = 0x9E3779B97F4A7C15ULL;
        float b0 = 0.0f;
        float b1 = 0.0f;
        float b2 = 0.0f;
        float rainLp = 0.0f;
        float dropEnv = 0.0f;
        float vinylPopEnv = 0.0f;
        float vinylHissLp = 0.0f;
        float fireRumble = 0.0f;
        float fireCrackEnv = 0.0f;
        float oceanBrown = 0.0f;

        void reset(uint64_t seed) noexcept {
            rngState = (seed != 0ULL) ? seed : 0x9E3779B97F4A7C15ULL;
            b0 = 0.0f;
            b1 = 0.0f;
            b2 = 0.0f;
            rainLp = 0.0f;
            dropEnv = 0.0f;
            vinylPopEnv = 0.0f;
            vinylHissLp = 0.0f;
            fireRumble = 0.0f;
            fireCrackEnv = 0.0f;
            oceanBrown = 0.0f;
        }
    };

    void resetStateInternal() noexcept;
    void ensureRateCoeffs(double sampleRate) noexcept;
    float renderVoiceSample(
        VoiceState &voice,
        float rGain,
        float vGain,
        float cGain,
        float oGain,
        double oceanSinVal
    ) const noexcept;

    std::atomic<double> sampleRate_{48000.0};
    std::atomic<bool> pendingReset_{false};
    breeze::dsp::TripleBuffer<BreezeAmbientParams> paramBuffer_;
    BreezeAmbientParams activeParams_;

    VoiceState leftVoice_{};
    VoiceState rightVoice_{};

    // Smooth per-channel effective gains (20ms click-free ramp)
    float smoothRainGain_ = 0.0f;
    float smoothVinylGain_ = 0.0f;
    float smoothCampfireGain_ = 0.0f;
    float smoothOceanGain_ = 0.0f;

    // Shared 0.12 Hz ocean breathing oscillator phase
    double oceanPhase_ = 0.0;

    // Sample-rate-invariant DSP coefficients cached from 24 kHz Android reference
    double cachedSampleRate_ = -1.0;
    float gainRampStep_ = 0.00104f;
    float rainLpDecay_ = 0.82f;
    float rainLpGain_ = 0.18f;
    float dropTriggerProb_ = 0.0022f;
    float dropDecay_ = 0.96f;
    float vinylHissDecay_ = 0.90f;
    float vinylHissGain_ = 0.10f;
    float vinylPopTriggerProb_ = 0.0009f;
    float vinylPopDecay_ = 0.78f;
    float fireRumbleDecay_ = 0.985f;
    float fireRumbleInputScale_ = 0.04f;
    float fireCrackTriggerProb_ = 0.0014f;
    float fireCrackDecay_ = 0.91f;
    float oceanBrownDecay_ = 0.97f;
    float oceanBrownInputScale_ = 0.16f;
    double oceanStep_ = 0.0;
    double oceanCosStep_ = 1.0;
    double oceanSinStep_ = 0.0;
};

#endif /* BREEZE_DSP_AMBIENT_SYNTHESIZER_HPP */
