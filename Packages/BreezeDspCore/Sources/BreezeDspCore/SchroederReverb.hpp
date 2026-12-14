#ifndef BREEZE_DSP_SCHROEDER_REVERB_HPP
#define BREEZE_DSP_SCHROEDER_REVERB_HPP

#include "BiquadStereoFilter.hpp"
#include "LockFreeTripleBuffer.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace breeze {
namespace dsp {

struct ReverbPresetSpec {
    float roomScale;
    float decayFeedback;
    float damping;
    float wetMix;
};

inline ReverbPresetSpec reverbSpecForMode(uint8_t mode) noexcept {
    switch (mode) {
        case 1U: /* BREEZE_REVERB_SMALL_ROOM */
            return ReverbPresetSpec{0.52f, 0.44f, 0.42f, 0.18f};
        case 2U: /* BREEZE_REVERB_CONCERT_HALL (Android MEDIUM_HALL) */
            return ReverbPresetSpec{1.00f, 0.74f, 0.28f, 0.31f};
        case 3U: /* BREEZE_REVERB_LIVE_STAGE (Android LARGE_ROOM) */
            return ReverbPresetSpec{0.86f, 0.66f, 0.32f, 0.27f};
        case 4U: /* BREEZE_REVERB_CATHEDRAL (Android LARGE_HALL) */
            return ReverbPresetSpec{1.18f, 0.81f, 0.24f, 0.36f};
        case 5U: /* BREEZE_REVERB_MEDIUM_ROOM */
            return ReverbPresetSpec{0.70f, 0.56f, 0.36f, 0.23f};
        case 6U: /* BREEZE_REVERB_PLATE */
            return ReverbPresetSpec{0.78f, 0.76f, 0.18f, 0.29f};
        case 0U: /* BREEZE_REVERB_NONE */
        default:
            return ReverbPresetSpec{0.0f, 0.0f, 0.0f, 0.0f};
    }
}

/// Band-purified Stereo Schroeder/Freeverb reverb network:
/// 185 Hz HPF + 6200 Hz LPF input stage + 0..80 ms pre-delay +
/// 4 parallel damped comb filters + 2 series allpass diffusers.
///
/// Real-time guarantee: all delay lines and block scratch buffers are statically
/// embedded via std::array (zero heap allocations during configure/reset/render).
class StereoSchroederReverb {
public:
    static constexpr uint32_t kMaxBlockFrames = 512U;
    static constexpr uint32_t kMaxPreDelaySamples = 16384U;
    static constexpr uint32_t kPreDelayMask = kMaxPreDelaySamples - 1U;
    static constexpr uint32_t kMaxCombSamples = 16384U;
    static constexpr uint32_t kMaxAllpassSamples = 4096U;

    StereoSchroederReverb() noexcept {
        clearBuffersForce();
    }

    uint8_t cachedMode() const noexcept { return cachedMode_; }
    float cachedWet() const noexcept { return cachedWet_; }

    bool isActive() const noexcept {
        return cachedMode_ != 0U && cachedWet_ > 0.01f;
    }

    void resetAll() noexcept {
        inputHpf_.resetState();
        inputLpf_.resetState();
        clearBuffers();
    }

    void setBypass() noexcept {
        inputHpf_.setBypass();
        inputLpf_.setBypass();
        cachedMode_ = 0U;
        cachedWet_ = 0.0f;
    }

    void clearBuffers() noexcept {
        if (!buffersDirty_) {
            return;
        }
        clearBuffersForce();
    }

    void configure(
        double sampleRate,
        uint8_t newMode,
        int32_t reverbWetPercent,
        int32_t reverbPreDelayMs,
        int32_t reverbDampPercent
    ) noexcept {
        const uint8_t normalizedMode = (newMode <= 6U) ? newMode : 0U;
        if (normalizedMode != cachedMode_) {
            if (normalizedMode == 0U) {
                clearBuffers();
            }
            cachedMode_ = normalizedMode;
        }

        if (normalizedMode != 0U) {
            const ReverbPresetSpec spec = reverbSpecForMode(normalizedMode);
            const double sr = sanitizeSampleRate(sampleRate);
            const double srRatio = sr / 44100.0;
            const double srScale = srRatio * clampDouble(static_cast<double>(spec.roomScale), 0.4, 1.4);
            const int32_t stereoSpread = std::max<int32_t>(11, static_cast<int32_t>(23.0 * srRatio));

            static constexpr std::array<int32_t, 4> kBaseCombLengths = {1116, 1188, 1277, 1356};
            static constexpr std::array<int32_t, 2> kBaseAllpassLengths = {556, 441};

            for (uint32_t i = 0U; i < 4U; ++i) {
                const uint32_t lenL = static_cast<uint32_t>(
                    clampInt32(static_cast<int32_t>(kBaseCombLengths[i] * srScale), 128, static_cast<int32_t>(kMaxCombSamples - 4U))
                );
                const uint32_t lenR = static_cast<uint32_t>(
                    clampInt32(static_cast<int32_t>((kBaseCombLengths[i] + stereoSpread) * srScale), 128, static_cast<int32_t>(kMaxCombSamples - 4U))
                );
                combEffectiveLenL_[i] = lenL;
                combEffectiveLenR_[i] = lenR;
                if (combWriteIdxL_[i] >= lenL) combWriteIdxL_[i] = 0U;
                if (combWriteIdxR_[i] >= lenR) combWriteIdxR_[i] = 0U;
            }

            for (uint32_t i = 0U; i < 2U; ++i) {
                const uint32_t lenL = static_cast<uint32_t>(
                    clampInt32(static_cast<int32_t>(kBaseAllpassLengths[i] * srScale), 64, static_cast<int32_t>(kMaxAllpassSamples - 4U))
                );
                const uint32_t lenR = static_cast<uint32_t>(
                    clampInt32(static_cast<int32_t>((kBaseAllpassLengths[i] + stereoSpread) * srScale), 64, static_cast<int32_t>(kMaxAllpassSamples - 4U))
                );
                allpassEffectiveLenL_[i] = lenL;
                allpassEffectiveLenR_[i] = lenR;
                if (allpassWriteIdxL_[i] >= lenL) allpassWriteIdxL_[i] = 0U;
                if (allpassWriteIdxR_[i] >= lenR) allpassWriteIdxR_[i] = 0U;
            }

            inputHpf_.configureHighPass(185.0, sr, kButterworthQ);
            inputLpf_.configureLowPass(6200.0, sr, kButterworthQ);

            const float userWet = clampFloat(static_cast<float>(reverbWetPercent) / 100.0f, 0.0f, 1.0f);
            if (userWet <= 0.001f) {
                cachedWet_ = 0.0f;
            } else {
                cachedWet_ = clampFloat(spec.wetMix * 0.55f + userWet * 0.45f, 0.04f, 0.48f);
            }

            const float userDamp = clampFloat(static_cast<float>(reverbDampPercent) / 100.0f, 0.05f, 0.90f);
            cachedDamping_ = clampFloat(spec.damping * 0.4f + userDamp * 0.6f, 0.10f, 0.85f);
            cachedFeedback_ = clampFloat(spec.decayFeedback, 0.25f, 0.84f);

            const int32_t clampedPreDelayMs = clampInt32(reverbPreDelayMs, 0, 80);
            const int32_t preDelaySamples = static_cast<int32_t>((static_cast<double>(clampedPreDelayMs) / 1000.0) * sr);
            activePreDelaySamples_ = static_cast<uint32_t>(
                clampInt32(preDelaySamples, 1, static_cast<int32_t>(kMaxPreDelaySamples - 4U))
            );
        } else {
            inputHpf_.setBypass();
            inputLpf_.setBypass();
            cachedWet_ = 0.0f;
            cachedFeedback_ = 0.0f;
        }
    }

    /// Block-major stereo reverb processing (frames MUST be <= kMaxBlockFrames).
    void processBlockStereo(double *bufL, double *bufR, uint32_t frames) noexcept {
        if (frames == 0U || !isActive()) {
            return;
        }
        const uint32_t n = frames <= kMaxBlockFrames ? frames : kMaxBlockFrames;
        buffersDirty_ = true;

        for (uint32_t i = 0U; i < n; ++i) {
            blockCleanL_[i] = bufL[i];
            blockCleanR_[i] = bufR[i];
        }

        inputHpf_.processBlockStereo(blockCleanL_.data(), blockCleanR_.data(), n);
        inputLpf_.processBlockStereo(blockCleanL_.data(), blockCleanR_.data(), n);

        bool corrupted = false;
        const uint32_t pdOffset = kMaxPreDelaySamples - activePreDelaySamples_;
        uint32_t pdWrite = preDelayWriteIdx_;

        for (uint32_t i = 0U; i < n; ++i) {
            const float rawMonoF = static_cast<float>((blockCleanL_[i] + blockCleanR_[i]) * 0.24);
            float safeMono = 0.0f;
            if (std::isfinite(rawMonoF)) {
                safeMono = softClampFeedback(rawMonoF);
            } else {
                corrupted = true;
            }
            blockMonoIn_[i] = preDelayBuffer_[(pdWrite + pdOffset) & kPreDelayMask];
            preDelayBuffer_[pdWrite] = safeMono;
            pdWrite = (pdWrite + 1U) & kPreDelayMask;
        }
        preDelayWriteIdx_ = pdWrite;

        std::fill_n(blockAccL_.data(), n, 0.0f);
        std::fill_n(blockAccR_.data(), n, 0.0f);

        const float feedback = cachedFeedback_;
        const float damp1 = cachedDamping_;
        const float damp2 = 1.0f - damp1;

        // 4 parallel damped comb filters (segmented wrap-branch-free inner loops, L/R interleaved)
        for (uint32_t c = 0U; c < 4U; ++c) {
            float *cBufL = combBuffersL_[c].data();
            const uint32_t cLenL = combEffectiveLenL_[c];
            uint32_t cIdxL = combWriteIdxL_[c];
            float cStoreL = combFilterStoreL_[c];

            float *cBufR = combBuffersR_[c].data();
            const uint32_t cLenR = combEffectiveLenR_[c];
            uint32_t cIdxR = combWriteIdxR_[c];
            float cStoreR = combFilterStoreR_[c];

            uint32_t k = 0U;
            while (k < n) {
                const uint32_t remL = cLenL - cIdxL;
                const uint32_t remR = cLenR - cIdxR;
                uint32_t seg = n - k;
                if (remL < seg) seg = remL;
                if (remR < seg) seg = remR;
                const uint32_t kEnd = k + seg;
                while (k < kEnd) {
                    const float mIn = blockMonoIn_[k];
                    const float delayedL = cBufL[cIdxL];
                    const float delayedR = cBufR[cIdxR];
                    cStoreL = delayedL * damp2 + cStoreL * damp1;
                    cStoreR = delayedR * damp2 + cStoreR * damp1;
                    cBufL[cIdxL] = softClampFeedback(mIn + cStoreL * feedback);
                    cBufR[cIdxR] = softClampFeedback(mIn + cStoreR * feedback);
                    blockAccL_[k] += delayedL;
                    blockAccR_[k] += delayedR;
                    ++cIdxL;
                    ++cIdxR;
                    ++k;
                }
                if (cIdxL >= cLenL) cIdxL = 0U;
                if (cIdxR >= cLenR) cIdxR = 0U;
            }
            combWriteIdxL_[c] = cIdxL;
            if (!std::isfinite(cStoreL)) {
                corrupted = true;
                cStoreL = 0.0f;
            }
            combFilterStoreL_[c] = flushDenormalFloat(softClampFeedback(cStoreL));

            combWriteIdxR_[c] = cIdxR;
            if (!std::isfinite(cStoreR)) {
                corrupted = true;
                cStoreR = 0.0f;
            }
            combFilterStoreR_[c] = flushDenormalFloat(softClampFeedback(cStoreR));
        }

        // Normalize 4-comb sum
        for (uint32_t i = 0U; i < n; ++i) {
            blockAccL_[i] *= 0.26f;
            blockAccR_[i] *= 0.26f;
        }

        // 2 series allpass diffusers
        for (uint32_t a = 0U; a < 2U; ++a) {
            float *apBufL = allpassBuffersL_[a].data();
            const uint32_t apLenL = allpassEffectiveLenL_[a];
            uint32_t apIdxL = allpassWriteIdxL_[a];

            float *apBufR = allpassBuffersR_[a].data();
            const uint32_t apLenR = allpassEffectiveLenR_[a];
            uint32_t apIdxR = allpassWriteIdxR_[a];

            uint32_t k = 0U;
            while (k < n) {
                const uint32_t remL = apLenL - apIdxL;
                const uint32_t remR = apLenR - apIdxR;
                uint32_t seg = n - k;
                if (remL < seg) seg = remL;
                if (remR < seg) seg = remR;
                const uint32_t kEnd = k + seg;
                while (k < kEnd) {
                    const float revL = blockAccL_[k];
                    const float revR = blockAccR_[k];
                    const float bufOutL = apBufL[apIdxL];
                    const float bufOutR = apBufR[apIdxR];
                    apBufL[apIdxL] = softClampFeedback(revL + bufOutL * 0.5f);
                    apBufR[apIdxR] = softClampFeedback(revR + bufOutR * 0.5f);
                    blockAccL_[k] = bufOutL - revL * 0.5f;
                    blockAccR_[k] = bufOutR - revR * 0.5f;
                    ++apIdxL;
                    ++apIdxR;
                    ++k;
                }
                if (apIdxL >= apLenL) apIdxL = 0U;
                if (apIdxR >= apLenR) apIdxR = 0U;
            }
            allpassWriteIdxL_[a] = apIdxL;
            allpassWriteIdxR_[a] = apIdxR;
        }

        const double wet = static_cast<double>(cachedWet_);
        const double dry = 1.0 - wet * 0.22;
        for (uint32_t i = 0U; i < n; ++i) {
            const double outL = bufL[i] * dry + static_cast<double>(blockAccL_[i]) * wet;
            const double outR = bufR[i] * dry + static_cast<double>(blockAccR_[i]) * wet;
            if (std::isfinite(outL)) {
                bufL[i] = outL;
            } else {
                bufL[i] = 0.0;
                corrupted = true;
            }
            if (std::isfinite(outR)) {
                bufR[i] = outR;
            } else {
                bufR[i] = 0.0;
                corrupted = true;
            }
        }

        if (corrupted) {
            resetAll();
        }
    }

private:
    static inline float softClampFeedback(float v) noexcept {
        if (!std::isfinite(v)) {
            return 0.0f;
        }
        const float a = std::abs(v);
        if (a <= 1.5f) {
            return v;
        }
        const float excess = a - 1.5f;
        const float limited = 1.5f + 0.5f * (excess / (excess + 0.5f));
        return v >= 0.0f ? limited : -limited;
    }

    void clearBuffersForce() noexcept {
        preDelayBuffer_.fill(0.0f);
        preDelayWriteIdx_ = 0U;
        for (uint32_t i = 0U; i < 4U; ++i) {
            combBuffersL_[i].fill(0.0f);
            combBuffersR_[i].fill(0.0f);
            combFilterStoreL_[i] = 0.0f;
            combFilterStoreR_[i] = 0.0f;
            combWriteIdxL_[i] = 0U;
            combWriteIdxR_[i] = 0U;
        }
        for (uint32_t i = 0U; i < 2U; ++i) {
            allpassBuffersL_[i].fill(0.0f);
            allpassBuffersR_[i].fill(0.0f);
            allpassWriteIdxL_[i] = 0U;
            allpassWriteIdxR_[i] = 0U;
        }
        buffersDirty_ = false;
    }

    BiquadStereoFilter inputHpf_;
    BiquadStereoFilter inputLpf_;

    std::array<float, kMaxPreDelaySamples> preDelayBuffer_{};
    uint32_t preDelayWriteIdx_ = 0U;
    uint32_t activePreDelaySamples_ = 790U;

    std::array<std::array<float, kMaxCombSamples>, 4> combBuffersL_{};
    std::array<std::array<float, kMaxCombSamples>, 4> combBuffersR_{};
    std::array<float, 4> combFilterStoreL_{0.0f, 0.0f, 0.0f, 0.0f};
    std::array<float, 4> combFilterStoreR_{0.0f, 0.0f, 0.0f, 0.0f};
    std::array<uint32_t, 4> combWriteIdxL_{0U, 0U, 0U, 0U};
    std::array<uint32_t, 4> combWriteIdxR_{0U, 0U, 0U, 0U};
    std::array<uint32_t, 4> combEffectiveLenL_{1116U, 1188U, 1277U, 1356U};
    std::array<uint32_t, 4> combEffectiveLenR_{1139U, 1211U, 1300U, 1379U};

    std::array<std::array<float, kMaxAllpassSamples>, 2> allpassBuffersL_{};
    std::array<std::array<float, kMaxAllpassSamples>, 2> allpassBuffersR_{};
    std::array<uint32_t, 2> allpassWriteIdxL_{0U, 0U};
    std::array<uint32_t, 2> allpassWriteIdxR_{0U, 0U};
    std::array<uint32_t, 2> allpassEffectiveLenL_{556U, 441U};
    std::array<uint32_t, 2> allpassEffectiveLenR_{579U, 464U};

    std::array<double, kMaxBlockFrames> blockCleanL_{};
    std::array<double, kMaxBlockFrames> blockCleanR_{};
    std::array<float, kMaxBlockFrames> blockMonoIn_{};
    std::array<float, kMaxBlockFrames> blockAccL_{};
    std::array<float, kMaxBlockFrames> blockAccR_{};

    bool buffersDirty_ = false;
    uint8_t cachedMode_ = 0U;
    float cachedWet_ = 0.0f;
    float cachedDamping_ = 0.35f;
    float cachedFeedback_ = 0.0f;
};

} // namespace dsp
} // namespace breeze

#endif /* BREEZE_DSP_SCHROEDER_REVERB_HPP */
