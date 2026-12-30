import Foundation
import CoreGraphics

// MARK: - Dotless Condensed-Light Comet Progress Bar Math (Pure & Unit-Testable)

/// Pure mathematical model for BreezeMusic's dotless condensed-light comet progress bar
/// (1:1 parity with Android `CometTailProgressBarEngine.kt`):
/// - Track heights: `4.4pt -> 6.8pt` (standard), `3.0pt -> 4.8pt` (compact);
/// - Asymmetric chasing soliton + tip resonance (`headSurge`);
/// - 6 staggered micro-crystal stardust particles (4 pinpoints + 2 twinkling 4-point mini-stars);
/// - 380ms fingertip micro-ripple & clamped floating time pill geometry;
/// - Strict 0-FPS power-gating evaluator.
public enum BreezeCometProgressMath: Sendable {
    public static let standardIdleHeight: CGFloat = 4.4
    public static let standardDragHeight: CGFloat = 6.8
    public static let compactIdleHeight: CGFloat = 3.0
    public static let compactDragHeight: CGFloat = 4.8
    public static let forwardLightBleedLength: CGFloat = 12.0
    public static let rippleDurationSeconds: Double = 0.38
    public static let dragParticleDimFactor: Double = 0.22

    public struct SolitonSnapshot: Equatable, Sendable {
        public let solitonX: CGFloat
        public let solitonAlpha: Double
        public let headSurge: Double

        public init(solitonX: CGFloat, solitonAlpha: Double, headSurge: Double) {
            self.solitonX = solitonX
            self.solitonAlpha = solitonAlpha
            self.headSurge = headSurge
        }
    }

    public struct StardustParticle: Equatable, Sendable {
        public let x: CGFloat
        public let y: CGFloat
        public let radius: CGFloat
        public let alpha: Double
        public let isFourPointStar: Bool

        public init(x: CGFloat, y: CGFloat, radius: CGFloat, alpha: Double, isFourPointStar: Bool) {
            self.x = x
            self.y = y
            self.radius = radius
            self.alpha = alpha
            self.isFourPointStar = isFourPointStar
        }
    }

    public struct RippleSnapshot: Equatable, Sendable {
        public let radius: CGFloat
        public let alpha: Double
        public let isActive: Bool

        public init(radius: CGFloat, alpha: Double, isActive: Bool) {
            self.radius = radius
            self.alpha = alpha
            self.isActive = isActive
        }
    }

    /// Resolves animated track thickness based on compact mode and continuous drag intensity `[0, 1]`.
    public static func trackHeight(isCompact: Bool, dragIntensity: Double) -> CGFloat {
        let d = CGFloat(min(max(dragIntensity, 0.0), 1.0))
        let idle = isCompact ? compactIdleHeight : standardIdleHeight
        let drag = isCompact ? compactDragHeight : standardDragHeight
        return idle + (drag - idle) * d
    }

    /// Strict 0-FPS frame-loop gate: halts `TimelineView` completely when paused, backgrounded, or reduced-motion.
    public static func shouldAnimateCometFrame(
        isPlaying: Bool,
        isDragging: Bool,
        isSceneActive: Bool,
        reducedMotion: Bool,
        hasActiveRipple: Bool,
        hasActiveTrack: Bool
    ) -> Bool {
        guard isSceneActive, hasActiveTrack else { return false }
        if reducedMotion {
            return isDragging
        }
        return isPlaying || isDragging || hasActiveRipple
    }

    /// Evaluates the periodic chasing soliton sweeping along the played waveguide `[0, tipX]`
    /// and the resonant `headSurge` flash when the soliton impacts the comet tip.
    public static func evaluateSoliton(
        elapsedSec: Double,
        tipX: CGFloat,
        isPlaying: Bool,
        dragIntensity: Double
    ) -> SolitonSnapshot {
        guard tipX > 6.0 else {
            return SolitonSnapshot(solitonX: max(tipX, 0), solitonAlpha: 0.0, headSurge: 0.0)
        }
        let period = 2.65
        let phase = (elapsedSec.truncatingRemainder(dividingBy: period) + period)
            .truncatingRemainder(dividingBy: period) / period

        // Travel phase [0.00, 0.72] sweeps smoothly from tail to tip; [0.72, 0.94] resonates at tip
        let activeStrength = isPlaying ? 1.0 : min(max(dragIntensity * 0.75, 0.0), 0.75)
        if activeStrength <= 0.01 {
            return SolitonSnapshot(solitonX: tipX, solitonAlpha: 0.0, headSurge: 0.0)
        }

        if phase < 0.74 {
            let u = phase / 0.74
            // Ease-in-out cubic acceleration into the glowing tip
            let eased = u < 0.5 ? 2.0 * u * u : 1.0 - pow(-2.0 * u + 2.0, 2.0) * 0.5
            let x = tipX * CGFloat(eased)
            let envIn = min(u / 0.14, 1.0)
            let envOut = min((1.0 - u) / 0.10, 1.0)
            let alpha = envIn * envOut * 0.88 * activeStrength
            let nearTip = max(0.0, (u - 0.82) / 0.18)
            return SolitonSnapshot(solitonX: x, solitonAlpha: alpha, headSurge: nearTip * nearTip * 0.75 * activeStrength)
        } else {
            let decayU = (phase - 0.74) / 0.26
            let surge = max(0.0, 1.0 - decayU * 1.45)
            let smoothSurge = surge * surge * activeStrength
            return SolitonSnapshot(solitonX: tipX, solitonAlpha: 0.0, headSurge: smoothSurge)
        }
    }

    /// Generates 6 staggered micro-crystal stardust particles trailing behind `tipX`
    /// (4 pinpoints + 2 twinkling 4-point mini-stars; fades smoothly to 22% during drag).
    public static func evaluateMicroCrystalParticles(
        elapsedSec: Double,
        tipX: CGFloat,
        centerY: CGFloat,
        halfHeight: CGFloat,
        dragIntensity: Double,
        isPlaying: Bool
    ) -> [StardustParticle] {
        guard tipX > 10.0 else { return [] }
        let clampedDrag = min(max(dragIntensity, 0.0), 1.0)
        let dragVisibility = 1.0 - (1.0 - dragParticleDimFactor) * clampedDrag
        let baseActivity = isPlaying ? 1.0 : (0.38 + 0.30 * clampedDrag)
        let wakeSpan = min(tipX, max(halfHeight * 14.0, 52.0))

        // Deterministic seeds: 4 pinpoints (0,1,3,4) + 2 four-point mini-stars (2,5)
        let seeds: [(phaseOffset: Double, speed: Double, ySign: Double, yAmp: Double, size: CGFloat, isStar: Bool)] = [
            (0.07, 0.62, -1.0, 1.65, 1.25, false),
            (0.24, 0.54,  1.0, 1.95, 1.45, false),
            (0.41, 0.48, -1.0, 2.35, 2.35, true),
            (0.58, 0.66,  1.0, 1.50, 1.15, false),
            (0.76, 0.58, -1.0, 2.10, 1.35, false),
            (0.91, 0.45,  1.0, 2.55, 2.55, true)
        ]

        var particles: [StardustParticle] = []
        particles.reserveCapacity(6)

        for (idx, seed) in seeds.enumerated() {
            let lifeRaw = (elapsedSec * seed.speed + seed.phaseOffset)
            let life = lifeRaw - floor(lifeRaw) // [0, 1)
            let xBack = wakeSpan * CGFloat(0.06 + 0.94 * life)
            let px = tipX - xBack
            if px < 2.0 { continue }

            let driftWave = sin(elapsedSec * (2.4 + Double(idx) * 0.47) + Double(idx) * 1.7)
            let yOffset = CGFloat(seed.ySign * (0.45 + life * seed.yAmp) + 0.35 * driftWave) * max(halfHeight, 1.8)
            let py = centerY + yOffset

            let fadeIn = min(life / 0.16, 1.0)
            let fadeOut = max(0.0, 1.0 - max(0.0, (life - 0.32) / 0.68))
            let twinkle = seed.isStar
                ? (0.45 + 0.55 * (0.5 + 0.5 * sin(elapsedSec * 5.8 + Double(idx) * 2.1)))
                : (0.65 + 0.35 * (0.5 + 0.5 * cos(elapsedSec * 4.2 + Double(idx) * 1.3)))
            let alpha = min(max(fadeIn * fadeOut * fadeOut * twinkle * dragVisibility * baseActivity, 0.0), 0.95)
            let radius = seed.size * CGFloat(0.75 + 0.35 * (1.0 - life))

            particles.append(StardustParticle(
                x: px,
                y: py,
                radius: radius,
                alpha: alpha,
                isFourPointStar: seed.isStar
            ))
        }
        return particles
    }

    /// Evaluates the 380ms fingertip micro-ripple expanding from the comet tip on drag start/release.
    public static func evaluateFingertipRipple(
        elapsedSinceTriggerSec: Double,
        halfHeight: CGFloat
    ) -> RippleSnapshot {
        guard elapsedSinceTriggerSec >= 0.0 && elapsedSinceTriggerSec < rippleDurationSeconds else {
            return RippleSnapshot(radius: 0, alpha: 0, isActive: false)
        }
        let u = min(max(elapsedSinceTriggerSec / rippleDurationSeconds, 0.0), 1.0)
        let eased = 1.0 - (1.0 - u) * (1.0 - u) * (1.0 - u)
        let startR = max(halfHeight * 1.2, 3.0)
        let endR = max(halfHeight * 5.4, 18.0)
        let radius = startR + (endR - startR) * CGFloat(eased)
        let alpha = (1.0 - u) * (1.0 - u) * 0.58
        return RippleSnapshot(radius: radius, alpha: alpha, isActive: true)
    }

    /// Clamps the horizontal floating time pill center X inside `[pillWidth/2, trackWidth - pillWidth/2]`.
    public static func clampedFloatingPillCenterX(
        tipX: CGFloat,
        pillWidth: CGFloat,
        trackWidth: CGFloat
    ) -> CGFloat {
        let safeW = max(trackWidth, 1.0)
        let halfPill = min(max(pillWidth * 0.5, 0.0), safeW * 0.5)
        return min(max(tipX, halfPill), safeW - halfPill)
    }
}

// MARK: - 2.5D Square Cover 45° Symmetric Rest Dock Math (Pure & Unit-Testable)

/// Exact mathematical port of Android `RoundedSquareCoverEngine.kt` 45° (mod 90°) symmetric rest docking:
/// - A square prism halo has 4-fold 90° (`π/2`) rotational symmetry (`45°, 135°, 225°, 315°`);
/// - On pause, the halo NEVER snaps or reverses; it glides smoothly forward along the current spin direction
///   and docks cleanly at the next `k * π/2 + π/4` symmetric rest angle with C1 monotonic deceleration.
public enum SquareCoverSymmetryMath: Sendable {
    public static let initialRestPhaseRad: Double = .pi / 4.0
    public static let symmetryPeriodRad: Double = .pi / 2.0
    public static let twoPiRad: Double = .pi * 2.0
    public static let minStopGlideRad: Double = .pi / 12.0 // 15° minimum forward glide
    public static let cruiseOmegaRadPerSec: Double = (2.0 * .pi) / 8.0 // 45°/s (8s per revolution)
    public static let spinUpDurationSec: Double = 0.68
    public static let decelExponent: Double = 2.2

    /// Computes the nearest forward `k * (π/2) + π/4` symmetric rest angle (radians) with minimum glide guard.
    public static func computeSymmetryStopTargetRad(
        currentPhaseRad: Double,
        currentVelocityRadPerSec: Double = cruiseOmegaRadPerSec
    ) -> Double {
        let normalizedIndex = (currentPhaseRad - initialRestPhaseRad) / symmetryPeriodRad
        let ceilIndex = ceil(normalizedIndex - 1e-5)
        let candidate = ceilIndex * symmetryPeriodRad + initialRestPhaseRad
        let delta = max(candidate - currentPhaseRad, 0.0)

        if currentVelocityRadPerSec <= 0.02 && delta < 0.02 {
            return candidate
        }
        let velocityRatio = min(max(currentVelocityRadPerSec / cruiseOmegaRadPerSec, 0.25), 1.0)
        let minGlide = minStopGlideRad * velocityRatio
        return delta < minGlide ? (candidate + symmetryPeriodRad) : candidate
    }

    /// Computes natural damped deceleration duration (seconds) for angular glide `deltaRad`.
    public static func computeDecelDurationSec(
        deltaRad: Double,
        currentVelocityRadPerSec: Double = cruiseOmegaRadPerSec
    ) -> Double {
        guard deltaRad > 1e-4 else { return 0.0 }
        let velocityFactor = min(max(currentVelocityRadPerSec / cruiseOmegaRadPerSec, 0.45), 1.15)
        let rawDuration = (0.58 + 0.56 * deltaRad) / velocityFactor
        return min(max(rawDuration, 0.68), 1.52)
    }

    /// Smoothstep S-curve spin-up velocity on resume (`0` jump discontinuity).
    public static func computeSpinUpVelocity(
        startOmegaRadPerSec: Double,
        elapsedSec: Double,
        targetOmegaRadPerSec: Double = cruiseOmegaRadPerSec,
        durationSec: Double = spinUpDurationSec
    ) -> Double {
        guard durationSec > 0.0 else { return targetOmegaRadPerSec }
        let u = min(max(elapsedSec / durationSec, 0.0), 1.0)
        let smooth = u * u * (3.0 - 2.0 * u)
        return startOmegaRadPerSec + (targetOmegaRadPerSec - startOmegaRadPerSec) * smooth
    }

    /// Evaluates monotonic power-law deceleration `p(s) = θ0 + Δθ * (1 - (1 - s)^2.2)` to zero velocity.
    public static func evaluateDecelerationStep(
        startPhaseRad: Double,
        targetPhaseRad: Double,
        durationSec: Double,
        elapsedSec: Double
    ) -> (phaseRad: Double, velocityRadPerSec: Double) {
        let deltaRad = max(targetPhaseRad - startPhaseRad, 0.0)
        guard deltaRad > 1e-5, durationSec > 1e-4 else {
            return (targetPhaseRad, 0.0)
        }
        let s = min(max(elapsedSec / durationSec, 0.0), 1.0)
        let rem = 1.0 - s
        let remPow = pow(rem, decelExponent)
        let remDerivPow = pow(rem, decelExponent - 1.0)
        let phase = startPhaseRad + deltaRad * (1.0 - remPow)
        let velocity = s >= 1.0 ? 0.0 : (decelExponent * deltaRad / durationSec) * remDerivPow
        return (phase, velocity)
    }
}
