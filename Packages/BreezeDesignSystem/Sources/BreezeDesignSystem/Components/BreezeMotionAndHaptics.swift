import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - BreezeMotion (Symmetrical Critically-Damped Physics Springs & Curves)

/// Unified physics-driven motion tokens aligned with BreezeMusic's zero-overshoot 120Hz ProMotion design system.
/// Respects iOS Accessibility Reduce Motion via `BreezeMotion.resolved(_:reducedMotion:)`.
public enum BreezeMotion: Sendable {
    // MARK: - Critically-Damped Spatial Springs (Zero Overshoot)

    /// Full-page route push / detail view entrance spring (`response ≈ 0.39s, dampingFraction = 1.0`).
    public static let spatialPageEnter: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 260.0,
        damping: 32.25
    )

    /// Full-page route pop / exit spring (symmetrical with enter, ~4% crisper settle).
    public static let spatialPageExit: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 265.0,
        damping: 32.56
    )

    /// Bottom sheet / immersive player presentation spring (critically damped, zero bounce).
    public static let spatialSheetEnter: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 278.0,
        damping: 33.35
    )

    /// Bottom sheet / immersive player dismissal spring (symmetrical glide-out).
    public static let spatialSheetExit: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 280.0,
        damping: 33.47
    )

    /// Top-level coplanar tab transition ("Discover <-> Library") spring.
    public static let coplanarTab: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 258.0,
        damping: 32.12
    )

    /// Category horizontal content switch spring (zero overshoot).
    public static let categoryContent: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 252.0,
        damping: 31.75
    )

    /// Centered floating dialog / capsule bloom entrance spring.
    public static let floatingPopupEnter: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 435.0,
        damping: 41.71
    )

    /// Centered floating dialog / capsule symmetrical collapse spring.
    public static let floatingPopupExit: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 445.0,
        damping: 42.19
    )

    // MARK: - Micro Popups & Tactile Micro-Interaction Springs

    /// Anchored popover menu entrance spring (gentle micro-bounce: ζ ≈ 0.72).
    public static let anchoredPopupEnter: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 265.0,
        damping: 23.44
    )

    /// Anchored popover menu exit spring (critically damped clean settle).
    public static let anchoredPopupExit: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 285.0,
        damping: 33.76
    )

    /// Expressive micro-interaction spring (favorite heart pop, pill indicator, icon morph).
    public static let expressiveMicro: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 250.0,
        damping: 25.30
    )

    /// Gesture cancel / rubber-band return spring.
    public static let gentleBounce: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 260.0,
        damping: 30.31
    )

    /// Soft tactile press-down spring.
    public static let softPress: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 280.0,
        damping: 30.79
    )

    /// Warm tactile release spring.
    public static let softRelease: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 215.0,
        damping: 21.11
    )

    // MARK: - Vinyl Turntable Tonearm Springs

    /// Precision S-arm tonearm lift-off spring when pausing vinyl playback (crisp damped lift).
    public static let vinylTonearmLift: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 195.0,
        damping: 24.60
    )

    /// Precision S-arm tonearm drop-in spring when resuming vinyl playback (weighted stylus contact).
    public static let vinylTonearmDrop: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 168.0,
        damping: 22.80
    )

    // MARK: - Bezier Timing Curves (Curtain Collapse & Lyrics)

    /// Smooth curtain collapse / sticky timeline fold curve (used by New Song Express & collapsible headers).
    public static let curtainCollapse: Animation = .timingCurve(0.20, 0.96, 0.24, 1.00, duration: 0.36)

    /// 120Hz silk decelerate curve for vertical immersive lifts.
    public static let silkDecelerate: Animation = .timingCurve(0.18, 0.98, 0.24, 1.00, duration: 0.42)

    /// M3 emphasized decelerate curve (opacity & color reveals).
    public static let emphasizedDecelerate: Animation = .timingCurve(0.05, 0.70, 0.10, 1.00, duration: 0.24)

    /// M3 emphasized accelerate curve (quick fades out).
    public static let emphasizedAccelerate: Animation = .timingCurve(0.30, 0.00, 0.80, 0.15, duration: 0.18)

    /// Smooth lyric focus line scroll advance curve.
    public static let lyricSmoothScroll: Animation = .timingCurve(0.22, 0.90, 0.28, 1.00, duration: 0.44)

    /// Reduced-motion fallback gentle crossfade.
    public static let reducedMotionFade: Animation = .easeOut(duration: 0.10)

    /// Returns `reducedMotionFade` when Accessibility Reduce Motion is enabled, otherwise `animation`.
    public static func resolved(_ animation: Animation, reducedMotion: Bool) -> Animation {
        reducedMotion ? reducedMotionFade : animation
    }
}

// MARK: - BreezeHaptics (Unified UIKit Tactile Feedback Engine)

/// Centralized, pre-warmed tactile feedback helper safe for both the main app and Widget/Share extensions.
@MainActor
public enum BreezeHaptics {
    /// Global user preference toggle for haptic feedback.
    public static var isEnabled: Bool = true

    #if canImport(UIKit)
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()
    private static let lightGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let heavyGenerator = UIImpactFeedbackGenerator(style: .heavy)
    private static let softGenerator = UIImpactFeedbackGenerator(style: .soft)
    private static let rigidGenerator = UIImpactFeedbackGenerator(style: .rigid)
    #endif

    /// Pre-warms Taptic Engine before an imminent high-precision gesture (e.g., slider scrub or drag reorder).
    public static func prepareSelection() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        selectionGenerator.prepare()
        #endif
    }

    public static func prepareImpact(_ style: ImpactStyle = .light) {
        guard isEnabled else { return }
        #if canImport(UIKit)
        generator(for: style).prepare()
        #endif
    }

    public enum ImpactStyle: Sendable {
        case light
        case medium
        case heavy
        case soft
        case rigid
    }

    public enum NotificationStyle: Sendable {
        case success
        case warning
        case error
    }

    /// Crisp selection tick (tab switch, segmented filter, timeline detent, EQ slider snap).
    public static func selection() {
        guard isEnabled else { return }
        #if canImport(UIKit)
        selectionGenerator.selectionChanged()
        selectionGenerator.prepare()
        #endif
    }

    /// Trigger an impact feedback with optional normalized intensity `[0.0, 1.0]`.
    public static func impact(_ style: ImpactStyle, intensity: CGFloat = 1.0) {
        guard isEnabled else { return }
        #if canImport(UIKit)
        let clamped = min(max(intensity, 0.0), 1.0)
        let gen = generator(for: style)
        gen.impactOccurred(intensity: clamped)
        gen.prepare()
        #endif
    }

    public static func lightImpact(intensity: CGFloat = 0.85) {
        impact(.light, intensity: intensity)
    }

    public static func mediumImpact(intensity: CGFloat = 0.90) {
        impact(.medium, intensity: intensity)
    }

    public static func heavyImpact(intensity: CGFloat = 1.0) {
        impact(.heavy, intensity: intensity)
    }

    public static func softImpact(intensity: CGFloat = 0.80) {
        impact(.soft, intensity: intensity)
    }

    public static func rigidImpact(intensity: CGFloat = 0.85) {
        impact(.rigid, intensity: intensity)
    }

    /// Semantic notification feedback (download complete, song recognized, error).
    public static func notify(_ style: NotificationStyle) {
        guard isEnabled else { return }
        #if canImport(UIKit)
        let uiType: UINotificationFeedbackGenerator.FeedbackType
        switch style {
        case .success: uiType = .success
        case .warning: uiType = .warning
        case .error: uiType = .error
        }
        notificationGenerator.notificationOccurred(uiType)
        notificationGenerator.prepare()
        #endif
    }

    public static func success() { notify(.success) }
    public static func warning() { notify(.warning) }
    public static func error() { notify(.error) }

    /// Signature tactile pop for favoriting a track.
    public static func favoritePop() {
        impact(.medium, intensity: 0.78)
    }

    /// Signature subtle mechanical click when the vinyl tonearm engages/disengages.
    public static func vinylTonearmClick() {
        impact(.soft, intensity: 0.65)
    }

    #if canImport(UIKit)
    private static func generator(for style: ImpactStyle) -> UIImpactFeedbackGenerator {
        switch style {
        case .light: return lightGenerator
        case .medium: return mediumGenerator
        case .heavy: return heavyGenerator
        case .soft: return softGenerator
        case .rigid: return rigidGenerator
        }
    }
    #endif
}
