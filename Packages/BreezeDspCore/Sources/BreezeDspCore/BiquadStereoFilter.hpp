#ifndef BREEZE_DSP_BIQUAD_STEREO_FILTER_HPP
#define BREEZE_DSP_BIQUAD_STEREO_FILTER_HPP

#include "LockFreeTripleBuffer.hpp"

#include <cmath>
#include <cstdint>

namespace breeze {
namespace dsp {

/// 64-bit double-precision Direct Form II Transposed stereo Biquad filter.
/// Supports Peak, Low-Shelf, High-Shelf, Notch, Band-Pass, and 2nd-order Butterworth HPF/LPF.
/// Automatically short-circuits flat (0 dB) bands and self-heals non-finite states.
class BiquadStereoFilter {
public:
    BiquadStereoFilter() noexcept = default;

    bool isBypass() const noexcept {
        return bypass_;
    }

    double b0() const noexcept { return b0_; }
    double b1() const noexcept { return b1_; }
    double b2() const noexcept { return b2_; }
    double a1() const noexcept { return a1_; }
    double a2() const noexcept { return a2_; }

    void resetState() noexcept {
        z1L_ = 0.0;
        z2L_ = 0.0;
        z1R_ = 0.0;
        z2R_ = 0.0;
    }

    void setBypass() noexcept {
        b0_ = 1.0;
        b1_ = 0.0;
        b2_ = 0.0;
        a1_ = 0.0;
        a2_ = 0.0;
        bypass_ = true;
    }

    void configurePeaking(double freqHz, double sampleRate, double gainDb, double q = 1.4142135623730951) noexcept {
        if (sampleRate <= 0.0 || !std::isfinite(sampleRate) ||
            !std::isfinite(freqHz) || !std::isfinite(gainDb) || !std::isfinite(q) ||
            std::abs(gainDb) < 0.04) {
            setBypass();
            return;
        }
        const double nyquistLimit = sampleRate * 0.45;
        if (freqHz >= nyquistLimit || nyquistLimit <= 18.0) {
            setBypass();
            return;
        }
        const double fc = clampDouble(freqHz, 18.0, nyquistLimit);
        const double a = std::pow(10.0, gainDb / 40.0);
        const double w0 = (kTwoPi * fc) / sampleRate;
        const double cosW0 = std::cos(w0);
        const double alpha = std::sin(w0) / (2.0 * clampDouble(q, 0.25, 10.0));

        const double a0 = 1.0 + alpha / a;
        if (!std::isfinite(a0) || std::abs(a0) < kDenormalThreshold) {
            setBypass();
            return;
        }
        const double invA0 = 1.0 / a0;
        applyNormalizedCoefficients(
            (1.0 + alpha * a) * invA0,
            (-2.0 * cosW0) * invA0,
            (1.0 - alpha * a) * invA0,
            (-2.0 * cosW0) * invA0,
            (1.0 - alpha / a) * invA0
        );
    }

    void configureLowShelf(double freqHz, double sampleRate, double gainDb, double slope = 0.90) noexcept {
        if (sampleRate <= 0.0 || !std::isfinite(sampleRate) ||
            !std::isfinite(freqHz) || !std::isfinite(gainDb) || !std::isfinite(slope) ||
            std::abs(gainDb) < 0.04) {
            setBypass();
            return;
        }
        const double nyquistLimit = sampleRate * 0.45;
        if (freqHz >= nyquistLimit || nyquistLimit <= 18.0) {
            setBypass();
            return;
        }
        const double fc = clampDouble(freqHz, 18.0, nyquistLimit);
        const double a = std::pow(10.0, gainDb / 40.0);
        const double w0 = (kTwoPi * fc) / sampleRate;
        const double cosW0 = std::cos(w0);
        const double sinW0 = std::sin(w0);
        const double s = clampDouble(slope, 0.35, 2.5);
        const double radicand = (a + 1.0 / a) * (1.0 / s - 1.0) + 2.0;
        const double alpha = (sinW0 * 0.5) * std::sqrt(radicand > 0.0 ? radicand : 0.0);
        const double twoSqrtAAlpha = 2.0 * std::sqrt(a > 0.0 ? a : 0.0) * alpha;

        const double a0 = (a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha;
        if (!std::isfinite(a0) || std::abs(a0) < kDenormalThreshold) {
            setBypass();
            return;
        }
        const double invA0 = 1.0 / a0;
        applyNormalizedCoefficients(
            (a * ((a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha)) * invA0,
            (2.0 * a * ((a - 1.0) - (a + 1.0) * cosW0)) * invA0,
            (a * ((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha)) * invA0,
            (-2.0 * ((a - 1.0) + (a + 1.0) * cosW0)) * invA0,
            ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha) * invA0
        );
    }

    void configureHighShelf(double freqHz, double sampleRate, double gainDb, double slope = 0.85) noexcept {
        if (sampleRate <= 0.0 || !std::isfinite(sampleRate) ||
            !std::isfinite(freqHz) || !std::isfinite(gainDb) || !std::isfinite(slope) ||
            std::abs(gainDb) < 0.04) {
            setBypass();
            return;
        }
        const double nyquistLimit = sampleRate * 0.45;
        if (freqHz >= nyquistLimit || nyquistLimit <= 200.0) {
            setBypass();
            return;
        }
        const double fc = clampDouble(freqHz, 200.0, nyquistLimit);
        const double a = std::pow(10.0, gainDb / 40.0);
        const double w0 = (kTwoPi * fc) / sampleRate;
        const double cosW0 = std::cos(w0);
        const double sinW0 = std::sin(w0);
        const double s = clampDouble(slope, 0.35, 2.5);
        const double radicand = (a + 1.0 / a) * (1.0 / s - 1.0) + 2.0;
        const double alpha = (sinW0 * 0.5) * std::sqrt(radicand > 0.0 ? radicand : 0.0);
        const double twoSqrtAAlpha = 2.0 * std::sqrt(a > 0.0 ? a : 0.0) * alpha;

        const double a0 = (a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha;
        if (!std::isfinite(a0) || std::abs(a0) < kDenormalThreshold) {
            setBypass();
            return;
        }
        const double invA0 = 1.0 / a0;
        applyNormalizedCoefficients(
            (a * ((a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha)) * invA0,
            (-2.0 * a * ((a - 1.0) + (a + 1.0) * cosW0)) * invA0,
            (a * ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha)) * invA0,
            (2.0 * ((a - 1.0) - (a + 1.0) * cosW0)) * invA0,
            ((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha) * invA0
        );
    }

    void configureNotch(double freqHz, double sampleRate, double gainDb, double q = 2.5) noexcept {
        if (sampleRate <= 0.0 || !std::isfinite(sampleRate) ||
            !std::isfinite(freqHz) || !std::isfinite(gainDb) || !std::isfinite(q) ||
            freqHz >= sampleRate * 0.45) {
            setBypass();
            return;
        }
        const double cutDb = (gainDb < -0.5) ? gainDb : -10.0;
        configurePeaking(freqHz, sampleRate, cutDb, clampDouble(q * 2.2, 1.8, 10.0));
    }

    void configureBandPassFocus(double freqHz, double sampleRate, double gainDb, double q = 1.2) noexcept {
        if (sampleRate <= 0.0 || !std::isfinite(sampleRate) ||
            !std::isfinite(freqHz) || !std::isfinite(gainDb) || !std::isfinite(q) ||
            freqHz >= sampleRate * 0.45) {
            setBypass();
            return;
        }
        const double focusDb = (std::abs(gainDb) >= 0.5) ? clampDouble(gainDb, -8.0, 8.0) : 3.0;
        configurePeaking(freqHz, sampleRate, focusDb, clampDouble(q * 1.35, 0.5, 8.0));
    }

    void configureLowPass(double freqHz, double sampleRate, double q = kButterworthQ) noexcept {
        if (sampleRate <= 0.0 || !std::isfinite(sampleRate) ||
            !std::isfinite(freqHz) || !std::isfinite(q)) {
            setBypass();
            return;
        }
        const double nyquistLimit = sampleRate * 0.45;
        if (freqHz >= nyquistLimit || nyquistLimit <= 20.0) {
            setBypass();
            return;
        }
        const double fc = clampDouble(freqHz, 20.0, nyquistLimit);
        const double w0 = (kTwoPi * fc) / sampleRate;
        const double cosW0 = std::cos(w0);
        const double alpha = std::sin(w0) / (2.0 * clampDouble(q, 0.4, 4.0));

        const double a0 = 1.0 + alpha;
        if (!std::isfinite(a0) || std::abs(a0) < kDenormalThreshold) {
            setBypass();
            return;
        }
        const double invA0 = 1.0 / a0;
        applyNormalizedCoefficients(
            ((1.0 - cosW0) * 0.5) * invA0,
            (1.0 - cosW0) * invA0,
            ((1.0 - cosW0) * 0.5) * invA0,
            (-2.0 * cosW0) * invA0,
            (1.0 - alpha) * invA0
        );
    }

    void configureHighPass(double freqHz, double sampleRate, double q = kButterworthQ) noexcept {
        if (sampleRate <= 0.0 || !std::isfinite(sampleRate) ||
            !std::isfinite(freqHz) || !std::isfinite(q)) {
            setBypass();
            return;
        }
        const double nyquistLimit = sampleRate * 0.45;
        if (freqHz >= nyquistLimit || nyquistLimit <= 16.0) {
            setBypass();
            return;
        }
        const double fc = clampDouble(freqHz, 16.0, nyquistLimit);
        const double w0 = (kTwoPi * fc) / sampleRate;
        const double cosW0 = std::cos(w0);
        const double alpha = std::sin(w0) / (2.0 * clampDouble(q, 0.4, 4.0));

        const double a0 = 1.0 + alpha;
        if (!std::isfinite(a0) || std::abs(a0) < kDenormalThreshold) {
            setBypass();
            return;
        }
        const double invA0 = 1.0 / a0;
        applyNormalizedCoefficients(
            ((1.0 + cosW0) * 0.5) * invA0,
            -(1.0 + cosW0) * invA0,
            ((1.0 + cosW0) * 0.5) * invA0,
            (-2.0 * cosW0) * invA0,
            (1.0 - alpha) * invA0
        );
    }

    /// Configures a parametric EQ band from type code (0=Peak, 1=LowShelf, 2=HighShelf, 3=Notch, 4=BandPass).
    void configurePeqBand(uint8_t filterType, double freqHz, double sampleRate, double gainDb, double q) noexcept {
        const double clampedQ = clampDouble(q, 0.30, 8.0);
        const double clampedGain = clampDouble(gainDb, -12.0, 12.0);
        switch (filterType) {
            case 1U: /* BREEZE_PEQ_FILTER_LOW_SHELF */
                configureLowShelf(freqHz, sampleRate, clampedGain, clampDouble(clampedQ / 1.2, 0.4, 2.2));
                break;
            case 2U: /* BREEZE_PEQ_FILTER_HIGH_SHELF */
                configureHighShelf(freqHz, sampleRate, clampedGain, clampDouble(clampedQ / 1.2, 0.4, 2.2));
                break;
            case 3U: /* BREEZE_PEQ_FILTER_NOTCH */
                configureNotch(freqHz, sampleRate, clampedGain, clampedQ);
                break;
            case 4U: /* BREEZE_PEQ_FILTER_BAND_PASS */
                configureBandPassFocus(freqHz, sampleRate, clampedGain, clampedQ);
                break;
            case 0U: /* BREEZE_PEQ_FILTER_PEAK */
            default:
                configurePeaking(freqHz, sampleRate, clampedGain, clampedQ);
                break;
        }
    }

    /// Evaluates |H(e^{jw})|^2 given precomputed cos(w), sin(w), cos(2w), sin(2w).
    double magnitudeSquaredAt(double cosW, double sinW, double cos2W, double sin2W) const noexcept {
        if (bypass_) {
            return 1.0;
        }
        const double numRe = b0_ + b1_ * cosW + b2_ * cos2W;
        const double numIm = b1_ * sinW + b2_ * sin2W;
        const double denRe = 1.0 + a1_ * cosW + a2_ * cos2W;
        const double denIm = a1_ * sinW + a2_ * sin2W;
        const double numSq = numRe * numRe + numIm * numIm;
        const double denSq = denRe * denRe + denIm * denIm;
        const double ratio = numSq / (denSq > kDenormalThreshold ? denSq : kDenormalThreshold);
        return (!std::isfinite(ratio) || ratio < 1e-12) ? 1e-12 : ratio;
    }

    /// Block-major 64-bit Direct Form II Transposed stereo filtering.
    /// Interleaves L/R for ILP=2 with zero inner-loop branches and block-tail denormal flush + self-healing.
    void processBlockStereo(double *bufL, double *bufR, uint32_t frames) noexcept {
        if (bypass_ || frames == 0U) {
            return;
        }
        const double lb0 = b0_;
        const double lb1 = b1_;
        const double lb2 = b2_;
        const double la1 = a1_;
        const double la2 = a2_;

        double lz1 = z1L_;
        double lz2 = z2L_;
        double rz1 = z1R_;
        double rz2 = z2R_;

        for (uint32_t i = 0U; i < frames; ++i) {
            const double inL = bufL[i];
            const double inR = bufR[i];

            const double outL = lb0 * inL + lz1;
            const double outR = lb0 * inR + rz1;

            lz1 = lb1 * inL - la1 * outL + lz2;
            lz2 = lb2 * inL - la2 * outL;

            rz1 = lb1 * inR - la1 * outR + rz2;
            rz2 = lb2 * inR - la2 * outR;

            bufL[i] = outL;
            bufR[i] = outR;
        }

        // Block-tail non-finite / divergence self-healing guard (never triggers on normal audio)
        if (!std::isfinite(lz1) || !std::isfinite(lz2) ||
            !std::isfinite(rz1) || !std::isfinite(rz2) ||
            std::abs(lz1) > 64.0 || std::abs(lz2) > 64.0 ||
            std::abs(rz1) > 64.0 || std::abs(rz2) > 64.0) {
            for (uint32_t k = 0U; k < frames; ++k) {
                bufL[k] = sanitizeAndClampDouble(bufL[k], -8.0, 8.0, 0.0);
                bufR[k] = sanitizeAndClampDouble(bufR[k], -8.0, 8.0, 0.0);
            }
            if (!std::isfinite(lz1) || std::abs(lz1) > 64.0) lz1 = 0.0;
            if (!std::isfinite(lz2) || std::abs(lz2) > 64.0) lz2 = 0.0;
            if (!std::isfinite(rz1) || std::abs(rz1) > 64.0) rz1 = 0.0;
            if (!std::isfinite(rz2) || std::abs(rz2) > 64.0) rz2 = 0.0;
        }

        z1L_ = flushDenormalDouble(lz1);
        z2L_ = flushDenormalDouble(lz2);
        z1R_ = flushDenormalDouble(rz1);
        z2R_ = flushDenormalDouble(rz2);
    }

private:
    void applyNormalizedCoefficients(double nb0, double nb1, double nb2, double na1, double na2) noexcept {
        if (std::isfinite(nb0) && std::isfinite(nb1) && std::isfinite(nb2) &&
            std::isfinite(na1) && std::isfinite(na2)) {
            b0_ = nb0;
            b1_ = nb1;
            b2_ = nb2;
            a1_ = na1;
            a2_ = na2;
            bypass_ = false;
        } else {
            setBypass();
        }
    }

    double b0_ = 1.0;
    double b1_ = 0.0;
    double b2_ = 0.0;
    double a1_ = 0.0;
    double a2_ = 0.0;
    bool bypass_ = true;

    double z1L_ = 0.0;
    double z2L_ = 0.0;
    double z1R_ = 0.0;
    double z2R_ = 0.0;
};

} // namespace dsp
} // namespace breeze

#endif /* BREEZE_DSP_BIQUAD_STEREO_FILTER_HPP */
