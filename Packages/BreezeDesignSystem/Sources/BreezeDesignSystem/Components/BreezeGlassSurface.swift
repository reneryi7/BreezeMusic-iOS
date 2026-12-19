import SwiftUI
import BreezeCore

// MARK: - BreezeFrostedSurfaceVariant

/// Visual hierarchy tier for native iOS Liquid Glass & frosted material surfaces.
public enum BreezeFrostedSurfaceVariant: String, Hashable, CaseIterable, Sendable {
    /// Elevated floating capsule / pill / bar (MiniPlayerBar, iPhone floating Liquid Glass tab bar,
    /// iPad vertical floating nav capsule, batch-selection dock, scroll-to-top button).
    /// - iOS 26+: Native `.glassEffect(.regular.tint(...).interactive(...), in: shape)` Liquid Glass.
    /// - iOS 17–25: Airy hardware `.ultraThinMaterial` / `.thinMaterial` + low-chroma cover wash +
    ///   physical 1px top specular hairline + centralized soft shadow.
    case floatingCapsule

    /// Full-width edge-docked bottom bar fallback.
    case dockedBottomBar
}

// MARK: - BreezeGlassEffectContainer

/// Wrapper around SwiftUI's iOS 26 `GlassEffectContainer` so sibling floating Liquid Glass shapes
/// share a unified optical refraction & blending layer on iOS 26+ while compiling cleanly on iOS 17–25.
public struct BreezeGlassEffectContainer<Content: View>: View {
    private let spacing: CGFloat?
    private let content: () -> Content

    public init(
        spacing: CGFloat? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

// MARK: - BreezeFrostedSurface

/// Dual-track iOS 17–26 glass surface container:
/// - On **iOS 26+** (`.floatingCapsule`): renders Apple's authentic hardware-composited **Liquid Glass**
///   (`.glassEffect(_:in:)`) with subtle Dark Abyss / Light Watercolor brand or album-cover tinting so
///   text contrast remains razor-sharp while underlying artwork refracts fluidly.
/// - On **iOS 17–25** (or docked bars): renders airy native SwiftUI `Material` with calibrated translucent
///   veil opacity (`0.46–0.58`), physical `1 / displayScale` optical hairline, and `BreezeShadowTier`.
public struct BreezeFrostedSurface<Content: View, SurfaceShape: InsettableShape>: View {
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.displayScale) private var displayScale

    private let variant: BreezeFrostedSurfaceVariant
    private let shape: SurfaceShape
    private let coverTintSRGB: SRGBColor?
    private let isInteractive: Bool
    private let extendBackgroundIntoBottomSafeArea: Bool
    private let content: () -> Content

    public init(
        variant: BreezeFrostedSurfaceVariant = .floatingCapsule,
        shape: SurfaceShape,
        coverTint: SRGBColor? = nil,
        cornerRadiusForShader: CGFloat = BreezeCornerRadius.large,
        enableMetalEdgeSheen: Bool = false,
        isInteractive: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        _ = cornerRadiusForShader
        _ = enableMetalEdgeSheen
        self.variant = variant
        self.shape = shape
        self.coverTintSRGB = coverTint
        self.isInteractive = isInteractive
        self.extendBackgroundIntoBottomSafeArea = false
        self.content = content
    }

    private init(
        variant: BreezeFrostedSurfaceVariant,
        shape: SurfaceShape,
        coverTint: SRGBColor?,
        isInteractive: Bool,
        extendBackgroundIntoBottomSafeArea: Bool,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.variant = variant
        self.shape = shape
        self.coverTintSRGB = coverTint
        self.isInteractive = isInteractive
        self.extendBackgroundIntoBottomSafeArea = extendBackgroundIntoBottomSafeArea
        self.content = content
    }

    public var body: some View {
        let activeTint = coverTintSRGB ?? palette.brandPrimarySRGB

        if #available(iOS 26.0, *), variant == .floatingCapsule, !extendBackgroundIntoBottomSafeArea {
            content()
                .clipShape(shape)
                .glassEffect(
                    Glass.regular
                        .tint(resolvedLiquidGlassTint(activeTint: activeTint))
                        .interactive(isInteractive),
                    in: shape
                )
        } else {
            legacyMaterialSurface(activeTint: activeTint)
        }
    }

    /// Subtle dark-abyss / light-watercolor optical tint for iOS 26 Liquid Glass legibility.
    private func resolvedLiquidGlassTint(activeTint: SRGBColor) -> Color {
        let hasCoverTint = coverTintSRGB != nil
        if isDark {
            let deepAnchor = SRGBColor(rgbHex: 0x0C1526)
            let blended = activeTint.lerpSRGB(to: deepAnchor, t: hasCoverTint ? 0.68 : 0.78)
            return blended.withAlpha(hasCoverTint ? 0.34 : 0.28).swiftUIColor
        } else {
            let airyAnchor = SRGBColor(rgbHex: 0xF8FBFF)
            let blended = activeTint.lerpSRGB(to: airyAnchor, t: hasCoverTint ? 0.80 : 0.88)
            return blended.withAlpha(hasCoverTint ? 0.30 : 0.24).swiftUIColor
        }
    }

    // MARK: - iOS 17–25 Airy Hardware Material Fallback

    @ViewBuilder
    private func legacyMaterialSurface(activeTint: SRGBColor) -> some View {
        let tintOpacity = resolvedTintOpacity()
        let baseVeilOpacity = resolvedBaseVeilOpacity()

        Group {
            if extendBackgroundIntoBottomSafeArea {
                content()
                    .background {
                        frostedBackdropStack(
                            activeTint: activeTint,
                            tintOpacity: tintOpacity,
                            baseVeilOpacity: baseVeilOpacity
                        )
                        .clipShape(shape)
                        .ignoresSafeArea(edges: .bottom)
                    }
                    .overlay {
                        borderHighlightOverlay(tint: activeTint)
                    }
            } else {
                content()
                    .background {
                        frostedBackdropStack(
                            activeTint: activeTint,
                            tintOpacity: tintOpacity,
                            baseVeilOpacity: baseVeilOpacity
                        )
                    }
                    .clipShape(shape)
                    .overlay {
                        borderHighlightOverlay(tint: activeTint)
                    }
            }
        }
        .breezeShadow(
            variant == .floatingCapsule ? .floatingCapsule : .dockedBar,
            tint: activeTint
        )
    }

    private func frostedBackdropStack(
        activeTint: SRGBColor,
        tintOpacity: Double,
        baseVeilOpacity: Double
    ) -> some View {
        ZStack {
            materialBackdrop

            shape
                .fill(baseVeilColor.opacity(baseVeilOpacity))

            shape
                .fill(
                    LinearGradient(
                        colors: [
                            activeTint.withAlpha(tintOpacity).swiftUIColor,
                            activeTint.withAlpha(tintOpacity * 0.40).swiftUIColor
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
    }

    @ViewBuilder
    private var materialBackdrop: some View {
        switch variant {
        case .floatingCapsule:
            if isDark {
                shape.fill(.thinMaterial)
            } else {
                shape.fill(.ultraThinMaterial)
            }
        case .dockedBottomBar:
            shape.fill(.regularMaterial)
        }
    }

    private var baseVeilColor: Color {
        isDark ? Color(rgbHex: 0x0E1627) : Color.white
    }

    private func resolvedBaseVeilOpacity() -> Double {
        switch (variant, isDark) {
        case (.floatingCapsule, true): return 0.46
        case (.floatingCapsule, false): return 0.50
        case (.dockedBottomBar, true): return 0.52
        case (.dockedBottomBar, false): return 0.58
        }
    }

    private func resolvedTintOpacity() -> Double {
        let hasCoverTint = coverTintSRGB != nil
        switch (variant, isDark) {
        case (.floatingCapsule, true): return hasCoverTint ? 0.14 : 0.06
        case (.floatingCapsule, false): return hasCoverTint ? 0.07 : 0.03
        case (.dockedBottomBar, true): return hasCoverTint ? 0.10 : 0.04
        case (.dockedBottomBar, false): return hasCoverTint ? 0.05 : 0.02
        }
    }

    private var physicalHairlineWidth: CGFloat {
        max(1.0 / max(displayScale, 1.0), 0.33)
    }

    @ViewBuilder
    private func borderHighlightOverlay(tint: SRGBColor) -> some View {
        let pixel = physicalHairlineWidth
        switch variant {
        case .floatingCapsule:
            shape
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(
                                color: isDark ? Color.white.opacity(0.22) : Color.white.opacity(0.92),
                                location: 0.0
                            ),
                            .init(
                                color: tint.withAlpha(isDark ? 0.12 : 0.10).swiftUIColor,
                                location: 0.45
                            ),
                            .init(
                                color: isDark ? Color.white.opacity(0.05) : Color(rgbHex: 0x0F1D33, alpha: 0.08),
                                location: 1.0
                            )
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: pixel
                )
                .allowsHitTesting(false)

        case .dockedBottomBar:
            VStack(spacing: 0) {
                if !isDark {
                    Color(rgbHex: 0x0F1D33, alpha: 0.07)
                        .frame(height: pixel)
                }
                Color.white.opacity(isDark ? 0.14 : 0.88)
                    .frame(height: pixel)
                Spacer(minLength: 0)
            }
            .clipShape(shape)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Bottom Scroll-Edge Soft Fade & Dynamic Bottom Content Inset Environment

private struct BreezeBottomContentInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 120
}

public extension EnvironmentValues {
    /// Dynamic bottom scroll content clearance computed by `BreezeRootShellView` from the
    /// active visibility of `MiniPlayerBar` and the floating capsule tab bar.
    var breezeBottomContentInset: CGFloat {
        get { self[BreezeBottomContentInsetKey.self] }
        set { self[BreezeBottomContentInsetKey.self] = newValue }
    }
}

/// Theme-adaptive soft gradient scrim mounted behind bottom floating chrome (`MiniPlayerBar` &
/// floating Liquid Glass tab bar) so scrolling rows dissolve smoothly instead of peeking sharply
/// beneath capsule edges or into the Home Indicator zone.
public struct BreezeBottomScrollEdgeFade: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark

    private let height: CGFloat

    public init(height: CGFloat) {
        self.height = height
    }

    public var body: some View {
        let base = palette.background
        LinearGradient(
            stops: [
                .init(color: base.opacity(0.0), location: 0.0),
                .init(color: base.opacity(isDark ? 0.34 : 0.38), location: 0.32),
                .init(color: base.opacity(isDark ? 0.78 : 0.82), location: 0.68),
                .init(color: base.opacity(isDark ? 0.96 : 0.97), location: 0.86),
                .init(color: base.opacity(1.0), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Convenience Initializers & View Extensions

public extension BreezeFrostedSurface where SurfaceShape == RoundedRectangle {
    init(
        variant: BreezeFrostedSurfaceVariant = .floatingCapsule,
        cornerRadius: CGFloat = BreezeCornerRadius.large,
        coverTint: SRGBColor? = nil,
        enableMetalEdgeSheen: Bool = false,
        isInteractive: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            variant: variant,
            shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            coverTint: coverTint,
            cornerRadiusForShader: cornerRadius,
            enableMetalEdgeSheen: enableMetalEdgeSheen,
            isInteractive: isInteractive,
            content: content
        )
    }
}

public extension BreezeFrostedSurface where SurfaceShape == Capsule {
    init(
        capsuleVariant variant: BreezeFrostedSurfaceVariant = .floatingCapsule,
        coverTint: SRGBColor? = nil,
        enableMetalEdgeSheen: Bool = false,
        isInteractive: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            variant: variant,
            shape: Capsule(style: .continuous),
            coverTint: coverTint,
            cornerRadiusForShader: 999,
            enableMetalEdgeSheen: enableMetalEdgeSheen,
            isInteractive: isInteractive,
            content: content
        )
    }
}

public extension BreezeFrostedSurface where SurfaceShape == Circle {
    init(
        circleVariant variant: BreezeFrostedSurfaceVariant = .floatingCapsule,
        coverTint: SRGBColor? = nil,
        isInteractive: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            variant: variant,
            shape: Circle(),
            coverTint: coverTint,
            isInteractive: isInteractive,
            extendBackgroundIntoBottomSafeArea: false,
            content: content
        )
    }
}

public extension BreezeFrostedSurface where SurfaceShape == Rectangle {
    /// Full-width bottom-docked frosted glass surface with seamless bottom safe-area fill.
    init(
        dockedBottomBarWithCoverTint coverTint: SRGBColor? = nil,
        enableMetalEdgeSheen: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        _ = enableMetalEdgeSheen
        self.init(
            variant: .dockedBottomBar,
            shape: Rectangle(),
            coverTint: coverTint,
            isInteractive: false,
            extendBackgroundIntoBottomSafeArea: true,
            content: content
        )
    }

    init(
        rectangleVariant variant: BreezeFrostedSurfaceVariant = .dockedBottomBar,
        coverTint: SRGBColor? = nil,
        enableMetalEdgeSheen: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        _ = enableMetalEdgeSheen
        self.init(
            variant: variant,
            shape: Rectangle(),
            coverTint: coverTint,
            isInteractive: false,
            extendBackgroundIntoBottomSafeArea: variant == .dockedBottomBar,
            content: content
        )
    }
}

public extension View {
    /// Wraps this view inside a native `BreezeFrostedSurface` with rounded continuous corners.
    func breezeFrostedSurface(
        variant: BreezeFrostedSurfaceVariant = .floatingCapsule,
        cornerRadius: CGFloat = BreezeCornerRadius.large,
        coverTint: SRGBColor? = nil,
        enableMetalEdgeSheen: Bool = false,
        isInteractive: Bool = false
    ) -> some View {
        BreezeFrostedSurface(
            variant: variant,
            cornerRadius: cornerRadius,
            coverTint: coverTint,
            enableMetalEdgeSheen: enableMetalEdgeSheen,
            isInteractive: isInteractive
        ) {
            self
        }
    }

    /// Wraps this view inside a capsule-shaped native `BreezeFrostedSurface`.
    func breezeFrostedCapsule(
        variant: BreezeFrostedSurfaceVariant = .floatingCapsule,
        coverTint: SRGBColor? = nil,
        enableMetalEdgeSheen: Bool = false,
        isInteractive: Bool = false
    ) -> some View {
        BreezeFrostedSurface(
            capsuleVariant: variant,
            coverTint: coverTint,
            enableMetalEdgeSheen: enableMetalEdgeSheen,
            isInteractive: isInteractive
        ) {
            self
        }
    }

    /// Enables iOS 26's native soft scroll-edge blur effect along the bottom edge (safe no-op on iOS 17–25).
    @ViewBuilder
    func breezeSoftBottomScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            self
        }
    }

    /// Enables iOS 26's native soft scroll-edge blur effect along the top edge (safe no-op on iOS 17–25).
    @ViewBuilder
    func breezeSoftTopScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}
