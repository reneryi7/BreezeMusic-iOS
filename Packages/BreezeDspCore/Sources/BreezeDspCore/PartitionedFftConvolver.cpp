#include "PartitionedFftConvolver.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace breeze {
namespace dsp {

namespace {

constexpr double kConvolverPi = 3.14159265358979323846;

struct FftTables {
    std::array<uint32_t, PartitionedFftConvolver::kFftSize> bitRev{};
    std::array<double, PartitionedFftConvolver::kFftSize / 2U> cosFwd{};
    std::array<double, PartitionedFftConvolver::kFftSize / 2U> sinFwd{};
    std::array<double, PartitionedFftConvolver::kFftSize / 2U> cosInv{};
    std::array<double, PartitionedFftConvolver::kFftSize / 2U> sinInv{};

    FftTables() noexcept {
        constexpr uint32_t kBits = 10U; // log2(1024)
        for (uint32_t i = 0U; i < PartitionedFftConvolver::kFftSize; ++i) {
            uint32_t x = i;
            uint32_t r = 0U;
            for (uint32_t b = 0U; b < kBits; ++b) {
                r = (r << 1U) | (x & 1U);
                x >>= 1U;
            }
            bitRev[i] = r;
        }
        constexpr uint32_t kHalf = PartitionedFftConvolver::kFftSize / 2U;
        for (uint32_t k = 0U; k < kHalf; ++k) {
            const double angle = -2.0 * kConvolverPi * static_cast<double>(k) / static_cast<double>(PartitionedFftConvolver::kFftSize);
            cosFwd[k] = std::cos(angle);
            sinFwd[k] = std::sin(angle);
            cosInv[k] = cosFwd[k];
            sinInv[k] = -sinFwd[k];
        }
    }
};

inline const FftTables &getFftTables() noexcept {
    static const FftTables tables;
    return tables;
}

inline double clampUnit(double v) noexcept {
    if (!std::isfinite(v)) return 0.0;
    return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v);
}

} // namespace

PartitionedFftConvolver::PartitionedFftConvolver() noexcept
    : fdlReL_(kMaxFdlBins, 0.0),
      fdlImL_(kMaxFdlBins, 0.0),
      fdlReR_(kMaxFdlBins, 0.0),
      fdlImR_(kMaxFdlBins, 0.0) {
    (void)getFftTables();
    resetStateRT();
}

uint32_t PartitionedFftConvolver::maxPartitionsForSampleRate(double sampleRateHz) noexcept {
    if (!std::isfinite(sampleRateHz) || sampleRateHz <= 48000.0) {
        return kMaxPartitions; // 96
    }
    if (sampleRateHz <= 96000.0) {
        return 48U;
    }
    return 32U;
}

void PartitionedFftConvolver::fftInPlace(double *re, double *im, bool inverse) noexcept {
    const FftTables &tbl = getFftTables();

    for (uint32_t i = 0U; i < kFftSize; ++i) {
        const uint32_t j = tbl.bitRev[i];
        if (i < j) {
            const double tr = re[i]; re[i] = re[j]; re[j] = tr;
            const double ti = im[i]; im[i] = im[j]; im[j] = ti;
        }
    }

    const double *cosTab = inverse ? tbl.cosInv.data() : tbl.cosFwd.data();
    const double *sinTab = inverse ? tbl.sinInv.data() : tbl.sinFwd.data();

    for (uint32_t len = 2U; len <= kFftSize; len <<= 1U) {
        const uint32_t half = len >> 1U;
        const uint32_t step = kFftSize / len;
        for (uint32_t i = 0U; i < kFftSize; i += len) {
            uint32_t k = 0U;
            for (uint32_t j = 0U; j < half; ++j) {
                const double wr = cosTab[k];
                const double wi = sinTab[k];
                const uint32_t uIdx = i + j;
                const uint32_t vIdx = uIdx + half;
                const double vr = re[vIdx] * wr - im[vIdx] * wi;
                const double vi = re[vIdx] * wi + im[vIdx] * wr;
                re[vIdx] = re[uIdx] - vr;
                im[vIdx] = im[uIdx] - vi;
                re[uIdx] += vr;
                im[uIdx] += vi;
                k += step;
            }
        }
    }

    if (inverse) {
        constexpr double kInvN = 1.0 / static_cast<double>(kFftSize);
        for (uint32_t i = 0U; i < kFftSize; ++i) {
            re[i] *= kInvN;
            im[i] *= kInvN;
        }
    }
}

void PartitionedFftConvolver::unpackStereoHalfSpectrum(
    const double *zRe,
    const double *zIm,
    double *outReL,
    double *outImL,
    double *outReR,
    double *outImR,
    size_t dstOffset
) noexcept {
    // k = 0 (DC, purely real)
    outReL[dstOffset] = zRe[0];
    outImL[dstOffset] = 0.0;
    outReR[dstOffset] = zIm[0];
    outImR[dstOffset] = 0.0;

    // k = 1 .. 511
    constexpr uint32_t kHalf = kFftSize / 2U;
    for (uint32_t k = 1U; k < kHalf; ++k) {
        const uint32_t m = kFftSize - k;
        const double rk = zRe[k];
        const double ik = zIm[k];
        const double rm = zRe[m];
        const double im = zIm[m];
        const size_t idx = dstOffset + k;
        outReL[idx] = 0.5 * (rk + rm);
        outImL[idx] = 0.5 * (ik - im);
        outReR[idx] = 0.5 * (ik + im);
        outImR[idx] = 0.5 * (rm - rk);
    }

    // k = 512 (Nyquist, purely real)
    const size_t nyqIdx = dstOffset + kHalf;
    outReL[nyqIdx] = zRe[kHalf];
    outImL[nyqIdx] = 0.0;
    outReR[nyqIdx] = zIm[kHalf];
    outImR[nyqIdx] = 0.0;
}

void PartitionedFftConvolver::packStereoHalfSpectrumForIfft(
    const double *reL,
    const double *imL,
    const double *reR,
    const double *imR,
    double *outRe,
    double *outIm
) noexcept {
    constexpr uint32_t kHalf = kFftSize / 2U;
    outRe[0] = reL[0];
    outIm[0] = reR[0];
    outRe[kHalf] = reL[kHalf];
    outIm[kHalf] = reR[kHalf];

    for (uint32_t k = 1U; k < kHalf; ++k) {
        const uint32_t m = kFftSize - k;
        const double aL = reL[k];
        const double bL = imL[k];
        const double aR = reR[k];
        const double bR = imR[k];
        outRe[k] = aL - bR;
        outIm[k] = bL + aR;
        outRe[m] = aL + bR;
        outIm[m] = aR - bL;
    }
}

std::vector<float> PartitionedFftConvolver::resampleLinear(
    const float *src,
    uint32_t srcCount,
    double srcRate,
    double dstRate,
    uint32_t maxDstFrames
) {
    std::vector<float> out;
    if (src == nullptr || srcCount == 0U || srcRate <= 0.0 || dstRate <= 0.0 || maxDstFrames == 0U) {
        return out;
    }

    bool truncated = false;
    if (std::abs(srcRate - dstRate) < 1.0) {
        truncated = srcCount > maxDstFrames;
        const uint32_t len = std::min(srcCount, maxDstFrames);
        out.resize(len);
        for (uint32_t i = 0U; i < len; ++i) {
            out[i] = std::isfinite(src[i]) ? src[i] : 0.0f;
        }
    } else {
        const double ratio = srcRate / dstRate;
        const double idealDouble = (static_cast<double>(srcCount) * dstRate) / srcRate;
        const uint32_t idealLen = idealDouble < 1.0 ? 1U : static_cast<uint32_t>(idealDouble);
        truncated = idealLen > maxDstFrames;
        const uint32_t dstLen = std::max(1U, std::min(idealLen, maxDstFrames));
        out.resize(dstLen);
        const uint32_t lastIdx = srcCount - 1U;
        const float gainScale = static_cast<float>(ratio);
        for (uint32_t i = 0U; i < dstLen; ++i) {
            const double pos = static_cast<double>(i) * ratio;
            const uint32_t idx0 = static_cast<uint32_t>(std::min(std::max(std::floor(pos), 0.0), static_cast<double>(lastIdx)));
            const uint32_t idx1 = std::min(idx0 + 1U, lastIdx);
            const float frac = static_cast<float>(pos - static_cast<double>(idx0));
            const float s0 = std::isfinite(src[idx0]) ? src[idx0] : 0.0f;
            const float s1 = std::isfinite(src[idx1]) ? src[idx1] : 0.0f;
            const float s = s0 * (1.0f - frac) + s1 * frac;
            out[i] = std::isfinite(s) ? (s * gainScale) : 0.0f;
        }
    }

    // Apply <=16ms half-cosine fade-out window on truncated IR tail to eliminate truncation ringing
    if (truncated && out.size() >= 64U) {
        const size_t maxFade = static_cast<size_t>(dstRate * 0.016);
        const size_t fadeLen = std::max<size_t>(16U, std::min(out.size() / 8U, maxFade));
        const size_t start = out.size() - fadeLen;
        for (size_t j = 0U; j < fadeLen; ++j) {
            const double t = static_cast<double>(j + 1U) / static_cast<double>(fadeLen);
            const double w = 0.5 * (1.0 + std::cos(kConvolverPi * t));
            out[start + j] = static_cast<float>(static_cast<double>(out[start + j]) * w);
        }
    }
    return out;
}

double PartitionedFftConvolver::computeAutoGainScale(
    const std::vector<float> &left,
    const std::vector<float> &right
) noexcept {
    const size_t n = std::min(left.size(), right.size());
    if (n == 0U) return 1.0;

    double sumSqL = 0.0;
    double sumSqR = 0.0;
    for (size_t i = 0U; i < n; ++i) {
        const double l = static_cast<double>(left[i]);
        const double r = static_cast<double>(right[i]);
        if (std::isfinite(l)) sumSqL += l * l;
        if (std::isfinite(r)) sumSqR += r * r;
    }
    const double rms = std::max(std::sqrt(sumSqL), std::sqrt(sumSqR));
    if (!std::isfinite(rms) || rms < 1e-6) return 1.0;
    if (rms > 1.25) {
        const double s = 1.0 / rms;
        return s < 0.08 ? 0.08 : (s > 1.0 ? 1.0 : s);
    }
    if (rms < 0.35) {
        const double s = 0.75 / rms;
        return s < 1.0 ? 1.0 : (s > 2.6 ? 2.6 : s);
    }
    return 1.0;
}

std::shared_ptr<const PrecomputedIrSpectra> PartitionedFftConvolver::precompute(
    const float *leftTaps,
    const float *rightTaps,
    uint32_t tapCount,
    double irSampleRateHz,
    double targetSampleRateHz,
    uint64_t revision
) {
    if (leftTaps == nullptr || tapCount == 0U || !std::isfinite(irSampleRateHz) || irSampleRateHz < 8000.0) {
        return nullptr;
    }
    const float *effectiveRight = (rightTaps != nullptr) ? rightTaps : leftTaps;
    const double sr = std::min(std::max(std::isfinite(targetSampleRateHz) ? targetSampleRateHz : 48000.0, 8000.0), 384000.0);
    const uint32_t maxParts = maxPartitionsForSampleRate(sr);
    const uint32_t maxFrames = std::min(static_cast<uint32_t>(sr * kMaxIrDurationSec), maxParts * kBlockSize);

    const std::vector<float> resampledL = resampleLinear(leftTaps, tapCount, irSampleRateHz, sr, maxFrames);
    const std::vector<float> resampledR = resampleLinear(effectiveRight, tapCount, irSampleRateHz, sr, maxFrames);
    const uint32_t finalTaps = static_cast<uint32_t>(std::min(resampledL.size(), resampledR.size()));
    if (finalTaps == 0U) {
        return nullptr;
    }

    const double scale = computeAutoGainScale(resampledL, resampledR);
    const uint32_t pCount = std::max(1U, std::min((finalTaps + kBlockSize - 1U) / kBlockSize, maxParts));
    const size_t totalHalfBins = static_cast<size_t>(pCount) * kHalfBins;

    auto spectra = std::make_shared<PrecomputedIrSpectra>();
    spectra->sampleRateHz = sr;
    spectra->partitionCount = pCount;
    spectra->revision = revision;
    spectra->irReL.assign(totalHalfBins, 0.0);
    spectra->irImL.assign(totalHalfBins, 0.0);
    spectra->irReR.assign(totalHalfBins, 0.0);
    spectra->irImR.assign(totalHalfBins, 0.0);

    std::array<double, kFftSize> workRe{};
    std::array<double, kFftSize> workIm{};

    for (uint32_t p = 0U; p < pCount; ++p) {
        const uint32_t startTap = p * kBlockSize;
        const size_t base = static_cast<size_t>(p) * kHalfBins;
        workRe.fill(0.0);
        workIm.fill(0.0);
        for (uint32_t i = 0U; i < kBlockSize; ++i) {
            const uint32_t idx = startTap + i;
            if (idx < finalTaps) {
                const double vl = static_cast<double>(resampledL[idx]);
                const double vr = static_cast<double>(resampledR[idx]);
                workRe[i] = std::isfinite(vl) ? vl * scale : 0.0;
                workIm[i] = std::isfinite(vr) ? vr * scale : 0.0;
            }
        }
        fftInPlace(workRe.data(), workIm.data(), false);
        unpackStereoHalfSpectrum(
            workRe.data(),
            workIm.data(),
            spectra->irReL.data(),
            spectra->irImL.data(),
            spectra->irReR.data(),
            spectra->irImR.data(),
            base
        );
    }

    return spectra;
}

void PartitionedFftConvolver::publishSpectra(std::shared_ptr<const PrecomputedIrSpectra> spectra) noexcept {
    const bool valid = (spectra != nullptr && spectra->partitionCount > 0U);
    slots_[backIdx_] = std::move(spectra);
    hasPublished_.store(valid, std::memory_order_release);
    const uint32_t prevMiddle = middleState_.exchange(backIdx_ | kDirtyFlag, std::memory_order_acq_rel);
    backIdx_ = prevMiddle & kIndexMask;
}

bool PartitionedFftConvolver::syncPendingSpectraRT() noexcept {
    const uint32_t state = middleState_.load(std::memory_order_acquire);
    if ((state & kDirtyFlag) != 0U) {
        const uint32_t prevMiddle = middleState_.exchange(frontIdx_, std::memory_order_acq_rel);
        frontIdx_ = prevMiddle & kIndexMask;
        const PrecomputedIrSpectra *next = slots_[frontIdx_].get();
        if (next == nullptr || next->partitionCount == 0U || next->partitionCount > kMaxPartitions) {
            activeSpectra_ = nullptr;
            activePartitionCount_ = 0U;
            activeRevision_ = 0U;
            resetStateRT();
        } else if (next != activeSpectra_ || next->revision != activeRevision_) {
            activeSpectra_ = next;
            activePartitionCount_ = next->partitionCount;
            activeRevision_ = next->revision;
            resetStateRT();
        }
    }
    return activeSpectra_ != nullptr && activePartitionCount_ > 0U;
}

void PartitionedFftConvolver::resetStateRT() noexcept {
    const size_t activeBins = activePartitionCount_ > 0U
        ? std::min<size_t>(static_cast<size_t>(activePartitionCount_) * kHalfBins, kMaxFdlBins)
        : kMaxFdlBins;
    std::fill_n(fdlReL_.data(), activeBins, 0.0);
    std::fill_n(fdlImL_.data(), activeBins, 0.0);
    std::fill_n(fdlReR_.data(), activeBins, 0.0);
    std::fill_n(fdlImR_.data(), activeBins, 0.0);
    fdlHead_ = 0U;
    prevInL_.fill(0.0);
    prevInR_.fill(0.0);
    curInL_.fill(0.0);
    curInR_.fill(0.0);
    curOutL_.fill(0.0);
    curOutR_.fill(0.0);
    blockCursor_ = 0U;
    smoothedWetMix_ = -1.0;
}

void PartitionedFftConvolver::primeWetMixRT(double initialWetMix) noexcept {
    smoothedWetMix_ = clampUnit(initialWetMix);
}

void PartitionedFftConvolver::processBlockStereoRT(
    double *bL,
    double *bR,
    uint32_t frameCount,
    double targetWetMix,
    double wetRampStepPerFrame
) noexcept {
    if (activeSpectra_ == nullptr || activePartitionCount_ == 0U || frameCount == 0U || bL == nullptr || bR == nullptr) {
        return;
    }

    const double targetWet = clampUnit(targetWetMix);
    const bool useRamp = wetRampStepPerFrame > 0.0 && std::isfinite(wetRampStepPerFrame);
    double curWet = (!useRamp || smoothedWetMix_ < 0.0) ? targetWet : smoothedWetMix_;
    uint32_t cursor = blockCursor_;

    for (uint32_t i = 0U; i < frameCount; ++i) {
        if (useRamp && std::abs(curWet - targetWet) > 1e-7) {
            curWet = (curWet < targetWet)
                ? std::min(targetWet, curWet + wetRampStepPerFrame)
                : std::max(targetWet, curWet - wetRampStepPerFrame);
        } else {
            curWet = targetWet;
        }

        const double wet = curWet;
        const double dry = 1.0 - wet;
        const double inL = bL[i];
        const double inR = bR[i];
        const double outWetL = curOutL_[cursor];
        const double outWetR = curOutR_[cursor];
        const double outDryL = prevInL_[cursor];
        const double outDryR = prevInR_[cursor];

        curInL_[cursor] = std::isfinite(inL) ? inL : 0.0;
        curInR_[cursor] = std::isfinite(inR) ? inR : 0.0;

        const double mixedL = outDryL * dry + outWetL * wet;
        const double mixedR = outDryR * dry + outWetR * wet;
        bL[i] = std::isfinite(mixedL) ? mixedL : 0.0;
        bR[i] = std::isfinite(mixedR) ? mixedR : 0.0;

        ++cursor;
        if (cursor == kBlockSize) {
            processFullPartitionBlockRT();
            cursor = 0U;
        }
    }

    smoothedWetMix_ = curWet;
    blockCursor_ = cursor;
}

void PartitionedFftConvolver::processFullPartitionBlockRT() noexcept {
    const PrecomputedIrSpectra *spec = activeSpectra_;
    const uint32_t pCount = activePartitionCount_;
    if (spec == nullptr || pCount == 0U) {
        return;
    }

    const uint32_t slot = fdlHead_;
    const size_t slotBase = static_cast<size_t>(slot) * kHalfBins;

    // 1. Pack stereo overlap inputs into single 1024-pt complex FFT (L + j*R) & unpack 513-bin half-spectra
    std::memcpy(fftRe_.data(), prevInL_.data(), kBlockSize * sizeof(double));
    std::memcpy(fftRe_.data() + kBlockSize, curInL_.data(), kBlockSize * sizeof(double));
    std::memcpy(fftIm_.data(), prevInR_.data(), kBlockSize * sizeof(double));
    std::memcpy(fftIm_.data() + kBlockSize, curInR_.data(), kBlockSize * sizeof(double));
    fftInPlace(fftRe_.data(), fftIm_.data(), false);
    unpackStereoHalfSpectrum(
        fftRe_.data(),
        fftIm_.data(),
        fdlReL_.data(),
        fdlImL_.data(),
        fdlReR_.data(),
        fdlImR_.data(),
        slotBase
    );

    // 2. 513-bin half-spectrum multi-partition complex MAC
    accReL_.fill(0.0);
    accImL_.fill(0.0);
    accReR_.fill(0.0);
    accImR_.fill(0.0);

    const double *irReL = spec->irReL.data();
    const double *irImL = spec->irImL.data();
    const double *irReR = spec->irReR.data();
    const double *irImR = spec->irImR.data();
    const double *fdlReL = fdlReL_.data();
    const double *fdlImL = fdlImL_.data();
    const double *fdlReR = fdlReR_.data();
    const double *fdlImR = fdlImR_.data();

    uint32_t fdlIdx = slot;
    for (uint32_t p = 0U; p < pCount; ++p) {
        const size_t hBase = static_cast<size_t>(p) * kHalfBins;
        const size_t xBase = static_cast<size_t>(fdlIdx) * kHalfBins;
        for (uint32_t k = 0U; k < kHalfBins; ++k) {
            const size_t xOff = xBase + k;
            const size_t hOff = hBase + k;

            const double xrL = fdlReL[xOff];
            const double xiL = fdlImL[xOff];
            const double hrL = irReL[hOff];
            const double hiL = irImL[hOff];
            accReL_[k] += xrL * hrL - xiL * hiL;
            accImL_[k] += xrL * hiL + xiL * hrL;

            const double xrR = fdlReR[xOff];
            const double xiR = fdlImR[xOff];
            const double hrR = irReR[hOff];
            const double hiR = irImR[hOff];
            accReR_[k] += xrR * hrR - xiR * hiR;
            accImR_[k] += xrR * hiR + xiR * hrR;
        }
        fdlIdx = (fdlIdx == 0U) ? (pCount - 1U) : (fdlIdx - 1U);
    }

    // 3. Pack stereo half-spectra into single 1024-pt IFFT & harvest second half [512..1023]
    packStereoHalfSpectrumForIfft(
        accReL_.data(),
        accImL_.data(),
        accReR_.data(),
        accImR_.data(),
        fftRe_.data(),
        fftIm_.data()
    );
    fftInPlace(fftRe_.data(), fftIm_.data(), true);

    for (uint32_t j = 0U; j < kBlockSize; ++j) {
        const double yL = fftRe_[kBlockSize + j];
        const double yR = fftIm_[kBlockSize + j];
        curOutL_[j] = std::isfinite(yL) ? yL : 0.0;
        curOutR_[j] = std::isfinite(yR) ? yR : 0.0;
    }

    // 4. Advance overlap window & FDL ring pointer
    std::memcpy(prevInL_.data(), curInL_.data(), kBlockSize * sizeof(double));
    std::memcpy(prevInR_.data(), curInR_.data(), kBlockSize * sizeof(double));
    fdlHead_ = (slot + 1U) % pCount;
}

} // namespace dsp
} // namespace breeze
