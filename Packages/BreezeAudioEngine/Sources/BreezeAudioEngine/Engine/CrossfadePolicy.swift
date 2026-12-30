import Foundation

// MARK: - True Equal-Power Dual-Deck Crossfade Policy (100% Android Parity + iOS USB Direct Guard)

/// Pure, side-effect-free crossfade policy matching Android `CrossfadePolicy` (`DualDeckCrossfadePlayer.kt` v1.6.2+).
/// Governs automatic track-end crossfade adaptive scaling, independent manual-skip crossfade eligibility,
/// equal-power sine/cosine gains, and wall-clock trigger lead calculations.
public enum CrossfadePolicy: Sendable {
    public static let minCrossfadeSeconds: Int = 0
    public static let maxCrossfadeSeconds: Int = 12
    public static let defaultCrossfadeSeconds: Int = 0

    /// Independent manual skip (next / previous / queue tap) smooth crossfade duration (1.0s).
    public static let manualSkipCrossfadeMs: Int64 = 1_000

    /// Post-fade-out silence drain tail ensuring outgoing CoreAudio buffers are 100% zeroed before `stop()`.
    public static let silenceDrainTailMs: Int64 = 420

    /// Standby deck preload lead ahead of crossfade start (`D + 5s`).
    public static let secondaryPreloadLeadMs: Int64 = 5_000

    /// Automatic standby deck reclamation timeout when paused or idle (45s).
    public static let secondaryIdleReclaimSeconds: TimeInterval = 45.0

    /// Minimum track length eligible for automatic crossfade.
    public static let minTrackDurationForAutoXfadeMs: Int64 = 10_000

    /// Minimum shrunk auto-crossfade duration before gracefully degrading to standard gapless transition.
    public static let minEffectiveAutoXfadeMs: Int64 = 800

    /// Rapid fade-out tail when an ongoing crossfade is interrupted by user seek or pause.
    public static let interruptQuickFadeMs: Int32 = 150

    /// Computes effective automatic crossfade duration in milliseconds.
    /// Returns `0` when auto-crossfade should be skipped in favor of clean gapless/stop playback.
    public static func computeEffectiveAutoCrossfadeMs(
        configuredSeconds: Int,
        currentDurationMs: Int64,
        nextDurationMs: Int64 = 0,
        isRepeatOne: Bool = false,
        climaxModeEnabled: Bool = false,
        sleepPendingStopAtTrackEnd: Bool = false,
        usbDirectActive: Bool = false
    ) -> Int64 {
        let clampedSec = min(max(configuredSeconds, minCrossfadeSeconds), maxCrossfadeSeconds)
        if climaxModeEnabled || sleepPendingStopAtTrackEnd || usbDirectActive {
            return 0
        }
        if clampedSec <= 0 || isRepeatOne {
            return 0
        }
        if currentDurationMs < minTrackDurationForAutoXfadeMs {
            return 0
        }
        if nextDurationMs > 0 && nextDurationMs < minTrackDurationForAutoXfadeMs {
            return 0
        }

        let desiredMs = Int64(clampedSec) * 1_000
        let shortestKnownMs = nextDurationMs > 0 ? min(currentDurationMs, nextDurationMs) : currentDurationMs
        let safeGuardThresholdMs = max(Int64(15_000), (desiredMs * 5) / 2)
        if shortestKnownMs < safeGuardThresholdMs {
            let shrunk = min(desiredMs, shortestKnownMs / 4)
            return shrunk >= minEffectiveAutoXfadeMs ? shrunk : 0
        }
        return desiredMs
    }

    /// Determines whether a manual track change should perform a 1000ms smooth crossfade.
    /// Excludes same-track quality reload, resume from non-zero offset, paused state, climax mode, and USB Direct.
    public static func shouldTriggerManualSkipCrossfade(
        manualSkipEnabled: Bool,
        isPrimaryActivelyPlaying: Bool,
        currentSongKey: String?,
        targetSongKey: String?,
        startPositionMs: Int64,
        climaxModeEnabled: Bool,
        usbDirectActive: Bool = false
    ) -> Bool {
        guard manualSkipEnabled, isPrimaryActivelyPlaying, !climaxModeEnabled, !usbDirectActive else {
            return false
        }
        if startPositionMs > 0 {
            return false
        }
        let cleanCur = currentSongKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanTarget = targetSongKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanCur.isEmpty, !cleanTarget.isEmpty else {
            return false
        }
        return cleanCur != cleanTarget
    }

    /// Equal-power crossfade curve: `outGain^2 + inGain^2 == 1` across `progress in [0, 1]`.
    public static func computeEqualPowerGains(progress: Float) -> (outGain: Float, inGain: Float) {
        let t = progress.isFinite ? Double(min(max(progress, 0.0), 1.0)) : 0.0
        let theta = t * (.pi * 0.5)
        let outGain = Float(min(max(cos(theta), 0.0), 1.0))
        let inGain = Float(min(max(sin(theta), 0.0), 1.0))
        return (outGain, inGain)
    }

    /// Converts remaining track time into real wall-clock delay accounting for playback speed (`0.5x..2.0x`).
    public static func computeWallDelayMs(
        remainingTrackMs: Int64,
        leadMs: Int64,
        playbackSpeed: Float
    ) -> Int64 {
        let safeSpeed = playbackSpeed.isFinite ? Double(min(max(playbackSpeed, 0.5), 2.0)) : 1.0
        let deltaTrackMs = max(Int64(0), remainingTrackMs - leadMs)
        return max(Int64(0), Int64(Double(deltaTrackMs) / safeSpeed))
    }
}
