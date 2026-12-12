import Foundation
import SwiftUI
import BreezeCore

// MARK: - Smoothstep & Cubic Easing Math

public enum OklabTransitionCurve: Sendable {
    /// Standard GLSL cubic Hermite smoothstep `[0, 1] -> [0, 1]`.
    @inline(__always)
    public static func smoothstep(_ t: Double) -> Double {
        let u = OKLabColorMath.clamp01(t)
        return u * u * (3.0 - 2.0 * u)
    }

    /// Smooth ease-out curve approximating Android's `CubicBezierEasing(0.20, 0.0, 0.16, 1.0)` for UI color roles.
    @inline(__always)
    public static func emphasizedEaseOut(_ t: Double) -> Double {
        let u = OKLabColorMath.clamp01(t)
        let inv = 1.0 - u
        return 1.0 - inv * inv * inv
    }
}

// MARK: - Dual-Slot 680ms OKLab Palette Crossfader (Now-Playing Backgrounds)

/// Pure-value dual-slot OKLab palette interpolator for the 4 Now-Playing ambient backgrounds.
/// - Standard duration: `680ms` (`120ms` when Reduce Motion is enabled).
/// - Guarantees C0 continuity on rapid track skips by snapshotting the live interpolated palette as the new origin.
/// - Returns `false` from `step(...)` once settled so render loops drop cleanly to 0 FPS.
public struct OklabDualSlotPaletteTransition: Hashable, Sendable {
    public static let standardDurationSeconds: Double = 0.68
    public static let reducedMotionDurationSeconds: Double = 0.12

    public private(set) var fromPalette: CoverMeshColors
    public private(set) var toPalette: CoverMeshColors
    public private(set) var progress: Double

    public init(initialPalette: CoverMeshColors = .defaultStatic) {
        self.fromPalette = initialPalette
        self.toPalette = initialPalette
        self.progress = 1.0
    }

    /// Indicates whether a palette dissolve is currently in progress.
    public var isTransitioning: Bool {
        progress < 0.999 && fromPalette != toPalette
    }

    /// Cubic Hermite eased progress `[0, 1]` passed directly to GPU shaders or CPU interpolation.
    public var easedProgress: Double {
        isTransitioning ? OklabTransitionCurve.smoothstep(progress) : 1.0
    }

    /// Live OKLab-interpolated 9-slot palette for the current frame.
    public var resolvedPalette: CoverMeshColors {
        guard isTransitioning else { return toPalette }
        return fromPalette.lerpOKLab(to: toPalette, t: easedProgress)
    }

    /// Begins a new dual-slot OKLab transition toward `target`.
    /// Returns `true` if a new animated transition started (requiring frame loop wakeup).
    @discardableResult
    public mutating func transition(to target: CoverMeshColors, immediate: Bool = false) -> Bool {
        if immediate {
            fromPalette = target
            toPalette = target
            progress = 1.0
            return false
        }

        if target.quantizedSignature == toPalette.quantizedSignature && !isTransitioning {
            toPalette = target
            fromPalette = target
            progress = 1.0
            return false
        }

        if target.quantizedSignature == toPalette.quantizedSignature && isTransitioning {
            return false
        }

        // C0 continuity guard: snapshot current perceptual appearance as new start slot
        if isTransitioning {
            if progress >= 0.99 {
                fromPalette = toPalette
            } else if progress > 0.01 {
                fromPalette = resolvedPalette
            }
        } else {
            fromPalette = toPalette
        }

        toPalette = target
        progress = 0.0
        return true
    }

    /// Advances the transition by `dt` seconds.
    /// Returns `true` while still transitioning; settles slots and returns `false` once complete (0 FPS).
    @discardableResult
    public mutating func step(dt: Double, reducedMotion: Bool = false) -> Bool {
        guard isTransitioning else {
            if fromPalette != toPalette {
                fromPalette = toPalette
            }
            progress = 1.0
            return false
        }

        let safeDt = min(max(dt, 0.0), 0.1)
        let duration = max(reducedMotion ? Self.reducedMotionDurationSeconds : Self.standardDurationSeconds, 0.04)
        progress = min(progress + safeDt / duration, 1.0)

        if progress >= 0.999 {
            fromPalette = toPalette
            progress = 1.0
            return false
        }
        return true
    }

    /// Immediately completes any active transition.
    public mutating func finishImmediate() {
        fromPalette = toPalette
        progress = 1.0
    }
}

// MARK: - 480ms OKLab CoverColorRoles Transition State & ViewModifier

/// Pure-value state machine for 480ms UI `CoverColorRoles` OKLab interpolation (100ms under Reduce Motion).
public struct OklabCoverColorRolesTransition: Hashable, Sendable {
    public static let standardDurationSeconds: Double = 0.48
    public static let reducedMotionDurationSeconds: Double = 0.10

    public private(set) var fromRoles: CoverColorRoles
    public private(set) var toRoles: CoverColorRoles
    public private(set) var startedAt: TimeInterval
    public private(set) var duration: TimeInterval
    public private(set) var isActive: Bool

    public init(initialRoles: CoverColorRoles) {
        self.fromRoles = initialRoles
        self.toRoles = initialRoles
        self.startedAt = 0
        self.duration = Self.standardDurationSeconds
        self.isActive = false
    }

    /// Updates target roles. Flips dark/light theme immediately without flashing;
    /// otherwise starts a C0-continuous OKLab dissolve from the live snapshot at `now`.
    public mutating func updateTarget(
        _ target: CoverColorRoles,
        now: TimeInterval,
        durationSeconds: TimeInterval = OklabCoverColorRolesTransition.standardDurationSeconds,
        reducedMotion: Bool = false
    ) {
        guard target != toRoles else { return }

        let effectiveDuration = reducedMotion
            ? min(durationSeconds, Self.reducedMotionDurationSeconds)
            : durationSeconds

        // Instant snap when dark/light mode flips or duration <= 0
        if target.isDark != toRoles.isDark || effectiveDuration <= 0.001 {
            fromRoles = target
            toRoles = target
            startedAt = now
            duration = 0
            isActive = false
            return
        }

        fromRoles = resolvedRoles(at: now)
        toRoles = target
        startedAt = now
        duration = effectiveDuration
        isActive = true
    }

    /// Evaluates the interpolated `CoverColorRoles` at wall-clock timestamp `now`.
    public func resolvedRoles(at now: TimeInterval) -> CoverColorRoles {
        guard isActive, duration > 0.001 else { return toRoles }
        let rawProgress = (now - startedAt) / duration
        if rawProgress >= 1.0 {
            return toRoles
        }
        if rawProgress <= 0.0 {
            return fromRoles
        }
        let eased = OklabTransitionCurve.emphasizedEaseOut(rawProgress)
        return CoverColorRolesEngine.lerpOklab(from: fromRoles, to: toRoles, t: eased)
    }

    /// Returns `true` if the transition has reached completion at timestamp `now`.
    public func isFinished(at now: TimeInterval) -> Bool {
        guard isActive else { return true }
        return duration <= 0.001 || (now - startedAt) >= duration
    }

    /// Settles the state machine once finished so views stop requesting animation ticks (0 FPS).
    public mutating func settleIfFinished(at now: TimeInterval) {
        if isFinished(at: now) {
            fromRoles = toRoles
            isActive = false
        }
    }
}

/// ViewModifier providing 480ms OKLab perceptual color transitions for dynamic UI `CoverColorRoles`.
/// Automatically drops to 0 FPS once the 480ms (or 100ms Reduce Motion) transition finishes or app leaves active phase.
public struct BreezeAnimatedColorRolesModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private let targetRoles: CoverColorRoles
    private let durationSeconds: TimeInterval

    @State private var transition: OklabCoverColorRolesTransition

    public init(
        targetRoles: CoverColorRoles,
        durationSeconds: TimeInterval = OklabCoverColorRolesTransition.standardDurationSeconds
    ) {
        self.targetRoles = targetRoles
        self.durationSeconds = durationSeconds
        _transition = State(initialValue: OklabCoverColorRolesTransition(initialRoles: targetRoles))
    }

    private struct SettleTaskKey: Equatable {
        let isActive: Bool
        let startedAt: TimeInterval
    }

    public func body(content: Content) -> some View {
        let paused = !transition.isActive || scenePhase != .active
        let taskKey = SettleTaskKey(isActive: transition.isActive, startedAt: transition.startedAt)
        TimelineView(.animation(paused: paused)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            let liveRoles = transition.resolvedRoles(at: now)

            content
                .environment(\.breezeCoverColorRoles, liveRoles)
                .task(id: taskKey) {
                    guard taskKey.isActive else { return }
                    let waitNanos = UInt64(max(transition.duration, 0.01) * 1_000_000_000) + 25_000_000
                    try? await Task.sleep(nanoseconds: waitNanos)
                    if !Task.isCancelled {
                        transition.settleIfFinished(at: Date().timeIntervalSinceReferenceDate)
                    }
                }
        }
        .onChange(of: targetRoles) { _, newTarget in
            transition.updateTarget(
                newTarget,
                now: Date().timeIntervalSinceReferenceDate,
                durationSeconds: durationSeconds,
                reducedMotion: reduceMotion
            )
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active, transition.isActive {
                transition.settleIfFinished(at: transition.startedAt + transition.duration + 1.0)
            }
        }
    }
}

public extension View {
    /// Smoothly transitions `EnvironmentValues.breezeCoverColorRoles` across tracks in OKLab space (`480ms` default, 0 FPS at rest).
    func breezeAnimatedCoverColorRoles(
        targetRoles: CoverColorRoles,
        durationSeconds: TimeInterval = OklabCoverColorRolesTransition.standardDurationSeconds
    ) -> some View {
        modifier(BreezeAnimatedColorRolesModifier(targetRoles: targetRoles, durationSeconds: durationSeconds))
    }

    /// Resolves and smoothly transitions `CoverColorRoles` directly from a cover seed `SRGBColor`.
    func breezeAnimatedCoverColorRoles(
        seed: SRGBColor,
        isDark: Bool,
        baseSurface: SRGBColor? = nil,
        durationSeconds: TimeInterval = OklabCoverColorRolesTransition.standardDurationSeconds
    ) -> some View {
        let resolved = CoverColorRolesEngine.resolveRoles(seed: seed, isDark: isDark, baseSurface: baseSurface)
        return modifier(BreezeAnimatedColorRolesModifier(targetRoles: resolved, durationSeconds: durationSeconds))
    }
}
