import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Pure Math for Single-Measure Smooth Collapsible Container

/// Pure math helpers for single-measurement, zero-jitter collapsible containers aligned with Android `ConceptSmoothCollapsible`.
public enum BreezeSmoothCollapsibleMath: Sendable {
    public static func clampedProgress(_ raw: CGFloat) -> CGFloat {
        min(max(raw, 0), 1)
    }

    public static func visibleHeight(measuredHeight: CGFloat, progress: CGFloat) -> CGFloat {
        let p = clampedProgress(progress)
        return max(0, (measuredHeight * p).rounded(.toNearestOrAwayFromZero))
    }

    public static func smoothstep(edge0: CGFloat, edge1: CGFloat, x: CGFloat) -> CGFloat {
        guard edge1 > edge0 else { return x >= edge1 ? 1 : 0 }
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    public static func contentOpacity(progress: CGFloat, reducedMotion: Bool) -> Double {
        let p = clampedProgress(progress)
        return Double(reducedMotion ? p : smoothstep(edge0: 0.04, edge1: 0.72, x: p))
    }

    public static func slideOffsetY(progress: CGFloat, slideDistance: CGFloat, reducedMotion: Bool) -> CGFloat {
        guard !reducedMotion, slideDistance > 0 else { return 0 }
        let p = clampedProgress(progress)
        return -(1 - p) * slideDistance
    }
}

// MARK: - Single-Measure SwiftUI Layout

private struct BreezeCollapsibleHeightLayout: Layout, Animatable {
    var progress: CGFloat
    var slideDistance: CGFloat
    var reducedMotion: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let naturalSize = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let visibleH = BreezeSmoothCollapsibleMath.visibleHeight(
            measuredHeight: naturalSize.height,
            progress: progress
        )
        let width = proposal.width ?? naturalSize.width
        return CGSize(width: width, height: visibleH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        let naturalSize = child.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        let shiftY = BreezeSmoothCollapsibleMath.slideOffsetY(
            progress: progress,
            slideDistance: slideDistance,
            reducedMotion: reducedMotion
        )
        child.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + shiftY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: naturalSize.height)
        )
    }
}

// MARK: - BreezeSmoothCollapsible (1:1 Android ConceptSmoothCollapsible)

/// 120Hz zero-jitter smooth collapsible container:
/// - Always measures child content at its natural unconstrained height (preventing text re-wrapping or layout thrashing);
/// - Animates only visible clipped height, subtle slide offset, and smoothstep opacity using critically damped spring physics;
/// - Safely unmounts hidden content once collapsed when `unmountWhenCollapsed == true`.
public struct BreezeSmoothCollapsible<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    private let isExpanded: Bool
    private let slideDistance: CGFloat
    private let unmountWhenCollapsed: Bool
    private let content: () -> Content

    @State private var animatedProgress: CGFloat

    public init(
        isExpanded: Bool,
        slideDistance: CGFloat = 8,
        unmountWhenCollapsed: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.isExpanded = isExpanded
        self.slideDistance = slideDistance
        self.unmountWhenCollapsed = unmountWhenCollapsed
        self.content = content
        self._animatedProgress = State(initialValue: isExpanded ? 1 : 0)
    }

    private var activeAnimation: Animation {
        if reducedMotion {
            return .easeOut(duration: isExpanded ? 0.09 : 0.08)
        }
        return .spring(duration: 0.34, bounce: 0.0)
    }

    public var body: some View {
        let shouldRender = !unmountWhenCollapsed || isExpanded || animatedProgress > 0.005
        Group {
            if shouldRender {
                BreezeCollapsibleHeightLayout(
                    progress: animatedProgress,
                    slideDistance: slideDistance,
                    reducedMotion: reducedMotion
                ) {
                    content()
                        .opacity(
                            BreezeSmoothCollapsibleMath.contentOpacity(
                                progress: animatedProgress,
                                reducedMotion: reducedMotion
                            )
                        )
                }
                .clipped()
                .allowsHitTesting(isExpanded)
                .accessibilityHidden(!isExpanded)
            }
        }
        .onChange(of: isExpanded) { _, expanded in
            withAnimation(activeAnimation) {
                animatedProgress = expanded ? 1 : 0
            }
        }
        .onAppear {
            animatedProgress = isExpanded ? 1 : 0
        }
    }
}

// MARK: - BreezeSmoothHeightSwap (1:1 Android ConceptSmoothHeightSwap)

/// Mutually-exclusive two-state height-morphing container that prevents adjacent expand/collapse jitter.
public struct BreezeSmoothHeightSwap<Primary: View, Secondary: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    private let showPrimary: Bool
    private let slideDistance: CGFloat
    private let primary: () -> Primary
    private let secondary: () -> Secondary

    public init(
        showPrimary: Bool,
        slideDistance: CGFloat = 6,
        @ViewBuilder primary: @escaping () -> Primary,
        @ViewBuilder secondary: @escaping () -> Secondary
    ) {
        self.showPrimary = showPrimary
        self.slideDistance = slideDistance
        self.primary = primary
        self.secondary = secondary
    }

    public var body: some View {
        VStack(spacing: 0) {
            BreezeSmoothCollapsible(
                isExpanded: showPrimary,
                slideDistance: slideDistance,
                unmountWhenCollapsed: false,
                content: primary
            )
            BreezeSmoothCollapsible(
                isExpanded: !showPrimary,
                slideDistance: slideDistance,
                unmountWhenCollapsed: false,
                content: secondary
            )
        }
        .clipped()
        .animation(
            reducedMotion ? .easeOut(duration: 0.09) : .spring(duration: 0.34, bounce: 0.0),
            value: showPrimary
        )
    }
}
