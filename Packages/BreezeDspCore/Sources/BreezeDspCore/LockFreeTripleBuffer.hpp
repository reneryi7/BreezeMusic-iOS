#ifndef BREEZE_DSP_LOCK_FREE_TRIPLE_BUFFER_HPP
#define BREEZE_DSP_LOCK_FREE_TRIPLE_BUFFER_HPP

#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>

namespace breeze {
namespace dsp {

constexpr double kPi = 3.14159265358979323846264338327950288;
constexpr double kTwoPi = 6.28318530717958647692528676655900577;
constexpr double kButterworthQ = 0.70710678118654752440;
constexpr double kDenormalThreshold = 1e-18;
constexpr float kDenormalThresholdF = 1e-18f;

inline double clampDouble(double v, double lo, double hi) noexcept {
    if (!std::isfinite(v)) {
        return lo;
    }
    return v < lo ? lo : (v > hi ? hi : v);
}

inline double sanitizeAndClampDouble(double v, double lo, double hi, double fallback) noexcept {
    if (!std::isfinite(v)) {
        return fallback;
    }
    return v < lo ? lo : (v > hi ? hi : v);
}

inline float clampFloat(float v, float lo, float hi) noexcept {
    if (!std::isfinite(v)) {
        return lo;
    }
    return v < lo ? lo : (v > hi ? hi : v);
}

inline float sanitizeAndClampFloat(float v, float lo, float hi, float fallback) noexcept {
    if (!std::isfinite(v)) {
        return fallback;
    }
    return v < lo ? lo : (v > hi ? hi : v);
}

inline int32_t clampInt32(int32_t v, int32_t lo, int32_t hi) noexcept {
    return v < lo ? lo : (v > hi ? hi : v);
}

inline float sanitizeSampleFloat(float v) noexcept {
    if (!std::isfinite(v)) {
        return 0.0f;
    }
    return v < -1.0f ? -1.0f : (v > 1.0f ? 1.0f : v);
}

inline double sanitizeSampleDouble(double v) noexcept {
    if (!std::isfinite(v)) {
        return 0.0;
    }
    return v < -1.0 ? -1.0 : (v > 1.0 ? 1.0 : v);
}

inline double flushDenormalDouble(double v) noexcept {
    return (!std::isfinite(v) || std::abs(v) < kDenormalThreshold) ? 0.0 : v;
}

inline float flushDenormalFloat(float v) noexcept {
    return (!std::isfinite(v) || std::abs(v) < kDenormalThresholdF) ? 0.0f : v;
}

inline double sanitizeSampleRate(double sampleRate) noexcept {
    if (!std::isfinite(sampleRate) || sampleRate <= 0.0) {
        return 48000.0;
    }
    return clampDouble(sampleRate, 8000.0, 384000.0);
}

/// Wait-free triple-buffered atomic snapshot for passing POD parameter structs
/// from control thread(s) to a single real-time audio rendering thread.
///
/// Real-time guarantee on consumeIfUpdated():
/// - Zero locks, zero CAS retry loops, zero allocations, wait-free O(1).
/// - Steady-state (no pending update) executes a single relaxed atomic load.
template <typename T>
class TripleBuffer {
public:
    explicit TripleBuffer(const T &initialValue) noexcept
        : slots_{initialValue, initialValue, initialValue},
          readIdx_(0U),
          writeIdx_(1U),
          middle_(2U),
          writeGuard_(false) {}

    /// Control-thread entry point: publishes a complete tear-free snapshot.
    /// Serializes concurrent control-thread writers via a control-only flag;
    /// the real-time audio reader NEVER touches writeGuard_.
    void publish(const T &value) noexcept {
        while (writeGuard_.exchange(true, std::memory_order_acquire)) {
            // Only contends with another non-RT control thread.
        }
        slots_[writeIdx_] = value;
        const uint32_t nextMiddle = (writeIdx_ & kIndexMask) | kDirtyBit;
        const uint32_t prevMiddle = middle_.exchange(nextMiddle, std::memory_order_acq_rel);
        writeIdx_ = prevMiddle & kIndexMask;
        writeGuard_.store(false, std::memory_order_release);
    }

    /// Real-time audio thread entry point: wait-free acquire of the newest snapshot if updated.
    /// Returns true if outValue was updated with a newer snapshot.
    bool consumeIfUpdated(T &outValue) noexcept {
        const uint32_t current = middle_.load(std::memory_order_relaxed);
        if ((current & kDirtyBit) == 0U) {
            return false;
        }
        const uint32_t nextMiddle = readIdx_ & kIndexMask;
        const uint32_t prevMiddle = middle_.exchange(nextMiddle, std::memory_order_acq_rel);
        readIdx_ = prevMiddle & kIndexMask;
        outValue = slots_[readIdx_];
        return true;
    }

private:
    static constexpr uint32_t kIndexMask = 0x3U;
    static constexpr uint32_t kDirtyBit = 0x4U;

    std::array<T, 3> slots_;
    uint32_t readIdx_;
    uint32_t writeIdx_;
    std::atomic<uint32_t> middle_;
    std::atomic<bool> writeGuard_;
};

} // namespace dsp
} // namespace breeze

#endif /* BREEZE_DSP_LOCK_FREE_TRIPLE_BUFFER_HPP */
