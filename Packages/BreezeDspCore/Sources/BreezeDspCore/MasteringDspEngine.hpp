#ifndef BREEZE_DSP_MASTERING_DSP_ENGINE_HPP
#define BREEZE_DSP_MASTERING_DSP_ENGINE_HPP

#include "BreezeDspCore.h"
#include "BiquadStereoFilter.hpp"
#include "LockFreeTripleBuffer.hpp"
#include "PartitionedFftConvolver.hpp"
#include "SchroederReverb.hpp"

#include <array>
#include <atomic>
#include <cstdint>
#include <mutex>
#include <vector>

namespace breeze {
namespace dsp {

BreezeDspParams makeDefaultDspParams() noexcept;
bool isParamsPureBypass(const BreezeDspParams &params) noexcept;
void computePeqResponseDb(
    const BreezeDspParams *params,
    double sampleRate,
    const float *freqsHz,
    float *outMagDb,
    uint32_t count
) noexcept;

} // namespace dsp
} // namespace breeze

/// Complete 64-bit Pure LTI Mastering DSP Engine.
/// All buffers and delay lines are statically embedded via std::array (zero RT heap allocations).
struct BreezeDspEngine {
    static constexpr uint32_t kBlockFrames = 512U;
    static constexpr uint32_t kMaxCarItdSamples = 1024U;
    static constexpr uint32_t kCarItdMask = kMaxCarItdSamples - 1U;
    static constexpr uint32_t kMaxHaasSamples = 1024U;
    static constexpr uint32_t kHaasMask = kMaxHaasSamples - 1U;
    static constexpr uint32_t kMaxActiveBiquads = 25U;

    static constexpr int32_t kPipelineNone = -1;
    static constexpr int32_t kPipelineBypass = 0;
    static constexpr int32_t kPipelineFullDsp = 2;
    static constexpr int32_t kPipelineXfadeMs = 64;

    explicit BreezeDspEngine(double initialSampleRate) noexcept;

    void configure(double sampleRate) noexcept;
    void reset() noexcept;

    void setBypass(bool bypass) noexcept;
    bool isBypassed() const noexcept;

    void updateParams(const BreezeDspParams &params) noexcept;
    bool isPureBypass() const noexcept;

    void setTelemetryEnabled(bool enabled) noexcept;
    bool isTelemetryEnabled() const noexcept;
    BreezeDspRhythmTelemetry readTelemetry() const noexcept;

    bool setImpulseResponse(
        const float *leftTaps,
        const float *rightTaps,
        uint32_t tapCount,
        double irSampleRateHz
    );
    void clearImpulseResponse() noexcept;
    bool hasImpulseResponse() const noexcept;

    void requestAntiPopFadeIn(int32_t durationMs) noexcept;
    void armCrossfadeGain(bool fadeIn, int32_t durationMs) noexcept;
    void clearCrossfadeGain() noexcept;

    void processNonInterleavedF32(
        float *leftChannel,
        float *rightChannel,
        uint32_t frameCount
    ) noexcept;

private:
    void resetStateInternal() noexcept;
    void ensureTimeConstantsForRate(double sampleRate) noexcept;
    void clearTransientState() noexcept;
    void updateDspCoefficients(const BreezeDspParams &params, double sampleRate) noexcept;
    void sampleRhythmTelemetry(
        const float *leftChannel,
        const float *rightChannel,
        uint32_t frameCount,
        double sampleRate
    ) noexcept;

    // Cross-thread atomic control & telemetry state
    std::atomic<double> sampleRate_{48000.0};
    std::atomic<bool> pendingReset_{false};
    std::atomic<bool> bypassed_{true};
    std::atomic<bool> paramsNonConvolverPureBypass_{true};
    std::atomic<bool> paramsConvolverRequested_{false};
    std::atomic<bool> telemetryEnabled_{false};
    std::atomic<float> lowEnergy_{0.0f};
    std::atomic<float> midEnergy_{0.0f};
    std::atomic<float> highEnergy_{0.0f};

    breeze::dsp::TripleBuffer<BreezeDspParams> paramBuffer_;

    // Audio-thread owned active parameters & configuration cache
    BreezeDspParams activeParams_;
    double lastConfiguredSampleRate_ = -1.0;
    bool coeffsDirty_ = true;

    // 64-bit Pure LTI Biquad filter banks (25 cascade slots + 1 spectral ducking filter)
    std::array<breeze::dsp::BiquadStereoFilter, 10> eqFilters_{};
    breeze::dsp::BiquadStereoFilter hpfFilter_{};
    breeze::dsp::BiquadStereoFilter lpfFilter_{};

    breeze::dsp::BiquadStereoFilter bassShelfFilter_{};
    breeze::dsp::BiquadStereoFilter bassPunchFilter_{};
    breeze::dsp::BiquadStereoFilter bassCleanDipFilter_{};
    breeze::dsp::BiquadStereoFilter transientPresenceFilter_{};

    breeze::dsp::BiquadStereoFilter vocalMudCutFilter_{};
    breeze::dsp::BiquadStereoFilter vocalPresenceFilter_{};
    breeze::dsp::BiquadStereoFilter deEsserFilter_{};
    breeze::dsp::BiquadStereoFilter vocalAirShelfFilter_{};

    breeze::dsp::BiquadStereoFilter warmthBodyFilter_{};
    breeze::dsp::BiquadStereoFilter warmthLowMidFilter_{};

    breeze::dsp::BiquadStereoFilter carRoadBassFilter_{};
    breeze::dsp::BiquadStereoFilter carDoorAntiBoomFilter_{};
    breeze::dsp::BiquadStereoFilter carStageLiftFilter_{};

    breeze::dsp::BiquadStereoFilter navSpectralDuckFilter_{};

    std::array<breeze::dsp::BiquadStereoFilter *, kMaxActiveBiquads> activeBiquads_{};
    uint32_t activeBiquadCount_ = 0U;

    // Stereo Schroeder reverb network (statically pre-allocated)
    breeze::dsp::StereoSchroederReverb stereoReverb_{};

    // 513-bin Hermitian half-spectrum UPOLS stereo FFT convolver (pre-allocated FDL, lock-free IR swap)
    breeze::dsp::PartitionedFftConvolver convolver_{};
    std::mutex irControlMutex_; // Control-thread only; NEVER touched on real-time audio thread
    std::vector<float> rawIrLeft_;
    std::vector<float> rawIrRight_;
    double rawIrSampleRateHz_ = 0.0;
    uint64_t irRevisionCounter_ = 0U;

    // Sample-accurate anti-pop raised-cosine fade-in & equal-power crossfade envelope (RT lock-free)
    std::atomic<int32_t> pendingAntiPopFadeMs_{0};
    uint32_t antiPopFadeRemainingFrames_ = 0U;
    uint32_t antiPopFadeTotalFrames_ = 0U;

    // Packed crossfade command: bits [63..34]=seq, bits [33..32]=mode(0=none,1=clear,2=fadeIn,3=fadeOut), bits [31..0]=durationMs
    std::atomic<uint64_t> crossfadeCommand_{0ULL};
    uint64_t lastConsumedCrossfadeSeq_ = 0ULL;
    int32_t crossfadeModeRT_ = 0; // 0=unity, 1=fadeIn, 2=fadeOut, 3=heldZero
    uint32_t crossfadeFrameCursor_ = 0U;
    uint32_t crossfadeTotalFrames_ = 0U;

    // Car cabin Driver Sweet Spot left-channel ITD delay line (1024 samples, 64-bit)
    std::array<double, kMaxCarItdSamples> carDriverItdBufferL_{};
    uint32_t carDriverItdWriteIdx_ = 0U;
    uint32_t activeCarLeftItdDelaySamples_ = 0U;
    double cachedCarRightLinearGain_ = 1.0;

    // Haas / Bauer Crossfeed / Stage Depth delay lines (1024 samples)
    std::array<float, kMaxHaasSamples> haasBufferL_{};
    std::array<float, kMaxHaasSamples> haasBufferR_{};
    uint32_t haasWriteIdx_ = 0U;
    uint32_t activeHaasDelay_ = 28U;
    uint32_t activeCrossfeedDelay_ = 14U;
    uint32_t activeDepthDelayL_ = 160U;
    uint32_t activeDepthDelayR_ = 210U;

    float sideLowpass_ = 0.0f;
    float crossfeedLpL_ = 0.0f;
    float crossfeedLpR_ = 0.0f;

    float cachedSideLowpassAlpha_ = 0.018f;
    float cachedCrossfeedAlpha_ = 0.08f;
    float cachedCrossfeedMix_ = 0.0f;
    float cachedWidthFactor_ = 0.0f;
    float cachedWidthEnergyComp_ = 1.0f;
    float cachedHaasCrossMix_ = 0.0f;
    float cachedDepthMix_ = 0.0f;

    // Gain, normalization, ducking, rotation & limiter states
    double cachedLinearPreampGain_ = 1.0;
    double rotationPhase_ = 0.0;
    double smoothedEnvelope_ = 0.22;
    double currentNormGain_ = 1.0;
    double smoothLeftGain_ = 1.0;
    double smoothRightGain_ = 1.0;
    double currentDuckEnvelope_ = 1.0;
    double lastSpectralDuckCutDb_ = 0.0;
    double limiterEnvelope_ = 0.0;

    // Sample-rate dependent time constants
    double cachedRateForTimeConstants_ = -1.0;
    double cachedLimAttackCoeff_ = 0.028;
    double cachedLimReleaseCoeff_ = 0.0002;
    double cachedSmartDuckAttackAlpha_ = 0.00038;
    double cachedSmartDuckReleaseAlpha_ = 0.00010;

    // Smooth hot-switch 64ms dry/wet crossfade state
    int32_t lastPipelineMode_ = kPipelineNone;
    bool hasProcessedFramesSinceFlush_ = false;
    double currentWetMix_ = 0.0;
    double targetWetMix_ = 0.0;
    double wetMixStepPerFrame_ = 0.0;
    bool lastCarCabinActiveForXfade_ = false;
    bool lastSpatialStageActiveForXfade_ = false;
    bool lastConvolverActiveForXfade_ = false;
    double cachedIrsWetForXfade_ = 0.0;
    bool cachedAntiClipForXfade_ = false;
    double cachedCarRightGainForXfade_ = 1.0;
    double cachedPhaseStepForXfade_ = 0.0;

    // Static zero-allocation 64-bit block scratch workspace
    std::array<double, kBlockFrames> blockL_{};
    std::array<double, kBlockFrames> blockR_{};
    std::array<double, kBlockFrames> dryBlockL_{};
    std::array<double, kBlockFrames> dryBlockR_{};

    // Tri-band rhythm telemetry filter states (audio-thread owned)
    double telLpBass_ = 0.0;
    double telLpMid_ = 0.0;
    double telSmoothBass_ = 0.0;
    double telSmoothMid_ = 0.0;
    double telSmoothHigh_ = 0.0;
};

#endif /* BREEZE_DSP_MASTERING_DSP_ENGINE_HPP */
