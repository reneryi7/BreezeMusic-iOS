#ifndef BREEZE_DSP_PARTITIONED_FFT_CONVOLVER_HPP
#define BREEZE_DSP_PARTITIONED_FFT_CONVOLVER_HPP

#include <array>
#include <atomic>
#include <cstdint>
#include <memory>
#include <vector>

namespace breeze {
namespace dsp {

/// Immutable 513-bin Hermitian half-spectrum partitioned stereo impulse response.
/// Precomputed strictly off the real-time audio thread.
struct PrecomputedIrSpectra {
    double sampleRateHz = 48000.0;
    uint32_t partitionCount = 0U;
    uint64_t revision = 0U;
    std::vector<double> irReL;
    std::vector<double> irImL;
    std::vector<double> irReR;
    std::vector<double> irImR;
};

/// Pure C++17 zero-allocation, lock-free Uniformly Partitioned Overlap-Save (UPOLS)
/// stereo FFT convolver using 513-bin Hermitian half-spectrum (B = 512, N = 1024):
/// - Dual-channel real-signal packed complex FFT (`L + j*R`): 1 forward FFT + 1 inverse IFFT per 512 frames;
/// - 513-bin conjugate-symmetric half-spectrum FDL & MAC (~50% memory and MAC savings);
/// - Phase-aligned 512-frame dry delay line + per-sample wetMix ramp (zero zipper noise, zero comb filtering);
/// - Pre-allocated fixed FDL workspace (up to 96 partitions * 513 bins), zero allocations in audio render thread;
/// - Wait-free triple-buffered immutable IR snapshot swap (all allocations/deallocations occur off RT thread).
class PartitionedFftConvolver {
public:
    static constexpr uint32_t kBlockSize = 512U;
    static constexpr uint32_t kFftSize = 1024U;
    static constexpr uint32_t kHalfBins = (kFftSize / 2U) + 1U; // 513
    static constexpr uint32_t kMaxPartitions = 96U;
    static constexpr uint32_t kMaxFdlBins = kMaxPartitions * kHalfBins;
    static constexpr double kMaxIrDurationSec = 1.0;

    PartitionedFftConvolver() noexcept;

    /// Sample-rate adaptive partition budget matching Android v1.7.0+:
    /// <=48kHz: 96 partitions, <=96kHz: 48 partitions, >96kHz: 32 partitions.
    static uint32_t maxPartitionsForSampleRate(double sampleRateHz) noexcept;

    /// Offline / background precomputation of stereo 513-bin Hermitian spectra.
    /// Automatically resamples, applies <=16ms half-cosine tail window on truncation, and RMS auto-gain.
    static std::shared_ptr<const PrecomputedIrSpectra> precompute(
        const float *leftTaps,
        const float *rightTaps,
        uint32_t tapCount,
        double irSampleRateHz,
        double targetSampleRateHz,
        uint64_t revision
    );

    /// Control-thread lock-free submission of a precomputed spectra snapshot (or nullptr to clear).
    /// All shared_ptr ownership mutations and old buffer deallocations occur strictly on the control thread.
    void publishSpectra(std::shared_ptr<const PrecomputedIrSpectra> spectra) noexcept;

    /// Lock-free query indicating whether a valid IR snapshot is published.
    bool hasPublishedSpectra() const noexcept {
        return hasPublished_.load(std::memory_order_acquire);
    }

    /// Real-time audio thread: checks for a newly published IR snapshot without locking or allocating.
    /// Returns true if a valid IR is active after the check.
    bool syncPendingSpectraRT() noexcept;

    /// Real-time audio thread: returns true when an IR is loaded and ready to process.
    bool isActiveRT() const noexcept {
        return activeSpectra_ != nullptr && activePartitionCount_ > 0U;
    }

    /// Real-time audio thread: resets FDL and time-domain overlap buffers without releasing memory.
    void resetStateRT() noexcept;

    /// Real-time audio thread: primes the smoothed wet mix (e.g. on flush/reset).
    void primeWetMixRT(double initialWetMix) noexcept;

    /// Real-time audio thread: in-place 64-bit stereo block convolution with exact 512-frame dry/wet alignment.
    void processBlockStereoRT(
        double *bL,
        double *bR,
        uint32_t frameCount,
        double targetWetMix,
        double wetRampStepPerFrame
    ) noexcept;

private:
    static void fftInPlace(double *re, double *im, bool inverse) noexcept;
    static void unpackStereoHalfSpectrum(
        const double *zRe,
        const double *zIm,
        double *outReL,
        double *outImL,
        double *outReR,
        double *outImR,
        size_t dstOffset
    ) noexcept;
    static void packStereoHalfSpectrumForIfft(
        const double *reL,
        const double *imL,
        const double *reR,
        const double *imR,
        double *outRe,
        double *outIm
    ) noexcept;
    static std::vector<float> resampleLinear(
        const float *src,
        uint32_t srcCount,
        double srcRate,
        double dstRate,
        uint32_t maxDstFrames
    );
    static double computeAutoGainScale(const std::vector<float> &left, const std::vector<float> &right) noexcept;

    void processFullPartitionBlockRT() noexcept;

    // Wait-free triple buffer holding immutable shared_ptr snapshots.
    // Control thread only mutates slots_[backIdx_]; audio thread only reads raw pointer from slots_[frontIdx_].
    // Old shared_ptr destruction therefore happens exclusively on the control thread.
    static constexpr uint32_t kDirtyFlag = 0x80000000U;
    static constexpr uint32_t kIndexMask = 0x3U;
    std::array<std::shared_ptr<const PrecomputedIrSpectra>, 3> slots_{};
    uint32_t backIdx_ = 0U;
    uint32_t frontIdx_ = 2U;
    std::atomic<uint32_t> middleState_{1U};
    std::atomic<bool> hasPublished_{false};

    // Audio-thread owned raw view of currently active spectra
    const PrecomputedIrSpectra *activeSpectra_ = nullptr;
    uint32_t activePartitionCount_ = 0U;
    uint64_t activeRevision_ = 0U;

    // Pre-allocated FDL workspace (allocated once at engine construction, never resized on RT thread)
    std::vector<double> fdlReL_;
    std::vector<double> fdlImL_;
    std::vector<double> fdlReR_;
    std::vector<double> fdlImR_;
    uint32_t fdlHead_ = 0U;

    // Fixed 512-frame overlap & phase-aligned dry buffers
    std::array<double, kBlockSize> prevInL_{};
    std::array<double, kBlockSize> prevInR_{};
    std::array<double, kBlockSize> curInL_{};
    std::array<double, kBlockSize> curInR_{};
    std::array<double, kBlockSize> curOutL_{};
    std::array<double, kBlockSize> curOutR_{};
    uint32_t blockCursor_ = 0U;

    // Fixed FFT scratch and 513-bin half-spectrum accumulators
    std::array<double, kFftSize> fftRe_{};
    std::array<double, kFftSize> fftIm_{};
    std::array<double, kHalfBins> accReL_{};
    std::array<double, kHalfBins> accImL_{};
    std::array<double, kHalfBins> accReR_{};
    std::array<double, kHalfBins> accImR_{};

    double smoothedWetMix_ = -1.0;
};

} // namespace dsp
} // namespace breeze

#endif /* BREEZE_DSP_PARTITIONED_FFT_CONVOLVER_HPP */
