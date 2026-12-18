import SwiftUI
import BreezeCore

// MARK: - BreezeFrostedSurfaceVariant

/// Visual hierarchy tier for native iOS frosted glass surfaces (zero offscreen backdrop capture overhead).
public enum BreezeFrostedSurfaceVariant: String, Hashable, CaseIterable, Sendable {
    /// Elevated floating capsule / card (MiniPlayerBar, iPad floating tab capsule, batch-selection bar).
    /// Uses `.ultraThinMaterial` + subtle low-chroma cover wash + top specular hairline + soft multi-layer shadow.
    case floatingCapsule

    /// Edge-docked bottom navigation bar.
    /// Uses `.regularMaterial` with slightly firmer veil opacity to separate cleanly beneath floating capsules.
    case dockedBottomBar
}

// MARK: - BreezeFrostedSurface

/// Native SwiftUI frosted glass container backed by Apple's hardware-composited `Material` stack.
/// Combines `.ultraThinMaterial` / `.regularMaterial`, optional low-saturation cover hue infusion,
/// directional top specular bevel highlight, and adaptive dark/light soft layered shadows.
public struct BreezeFrostedSurface<Content: View, SurfaceShape: InsettableShape>: View {
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeThemePalette) private var palette

    private let variant: BreezeFrostedSurfaceVariant
    private let shape: SurfaceShape
    private let coverTintSRGB: SRGBColor?
    private let cornerRadiusForShader: CGFloat
    private let enableMetalEdgeSheen: Bool
    private let extendBackgroundIntoBottomSafeArea: Bool
    private let content: () -> Content

    public init(
        variant: BreezeFrostedSurfaceVariant = .floatingCapsule,
        shape: SurfaceShape,
        coverTint: SRGBColor? = nil,
        cornerRadiusForShader: CGFloat = BreezeCornerRadius.large,
        enableMetalEdgeSheen: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.variant = variant
        self.shape = shape
        self.coverTintSRGB = coverTint
        self.cornerRadiusForShader = cornerRadiusForShader
        self.enableMetalEdgeSheen = enableMetalEdgeSheen
        self.extendBackgroundIntoBottomSafeArea = false
        self.content = content
    }

    private init(
        variant: BreezeFrostedSurfaceVariant,
        shape: SurfaceShape,
        coverTint: SRGBColor?,
        cornerRadiusForShader: CGFloat,
        enableMetalEdgeSheen: Bool,
        extendBackgroundIntoBottomSafeArea: Bool,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.variant = variant
        self.shape = shape
        self.coverTintSRGB = coverTint
        self.cornerRadiusForShader = cornerRadiusForShader
        self.enableMetalEdgeSheen = enableMetalEdgeSheen
        self.extendBackgroundIntoBottomSafeArea = extendBackgroundIntoBottomSafeArea
        self.content = content
    }

    public var body: some View {
        let activeTint = coverTintSRGB ?? palette.brandPrimarySRGB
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
        .modifier(
            FrostedShadowModifier(
                variant: variant,
                isDark: isDark,
                coverTint: activeTint
            )
        )
    }

    private func frostedBackdropStack(
        activeTint: SRGBColor,
        tintOpacity: Double,
        baseVeilOpacity: Double
    ) -> some View {
        ZStack {
            // Keep Apple's live hardware Material completely outside any Metal `.colorEffect`
            // so Light Mode never flattens into an opaque dark-grey offscreen buffer.
            materialBackdrop

            // Subtle theme-adaptive translucent backing to anchor legibility over bright/busy artwork
            shape
                .fill(baseVeilColor.opacity(baseVeilOpacity))

            // Low-saturation cover hue wash
            shape
                .fill(
                    LinearGradient(
                        colors: [
                            activeTint.withAlpha(tintOpacity).swiftUIColor,
                            activeTint.withAlpha(tintOpacity * 0.45).swiftUIColor
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .modifier(
                    OptionalMetalGlassTintModifier(
                        enabled: enableMetalEdgeSheen && isDark,
                        cornerRadius: cornerRadiusForShader,
                        isDark: isDark,
                        tintColor: activeTint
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
        isDark ? Color(rgbHex: 0x0F1729) : Color.white
    }

    private func resolvedBaseVeilOpacity() -> Double {
        switch (variant, isDark) {
        case (.floatingCapsule, true): return 0.72
        case (.floatingCapsule, false): return 0.82
        case (.dockedBottomBar, true): return 0.74
        case (.dockedBottomBar, false): return 0.88
        }
    }

    private func resolvedTintOpacity() -> Double {
        let hasCoverTint = coverTintSRGB != nil
        switch (variant, isDark) {
        case (.floatingCapsule, true): return hasCoverTint ? 0.14 : 0.06
        case (.floatingCapsule, false): return hasCoverTint ? 0.06 : 0.03
        case (.dockedBottomBar, true): return hasCoverTint ? 0.10 : 0.04
        case (.dockedBottomBar, false): return hasCoverTint ? 0.04 : 0.02
        }
    }

    @ViewBuilder
    private func borderHighlightOverlay(tint: SRGBColor) -> some View {
        switch variant {
        case .floatingCapsule:
            shape
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(
                                color: isDark ? Color.white.opacity(0.16) : Color.white.opacity(0.88),
                                location: 0.0
                            ),
                            .init(
                                color: tint.withAlpha(isDark ? 0.10 : 0.12).swiftUIColor,
                                location: 0.45
                            ),
                            .init(
                                color: isDark ? Color.white.opacity(0.04) : Color(rgbHex: 0x0F1D33, alpha: 0.07),
                                location: 1.0
                            )
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.65
                )
                .allowsHitTesting(false)

        case .dockedBottomBar:
            // Android BottomNavBar.kt L136–173 dual-line optical top bevel:
            // Light mode: 0.5pt cool slate anchor hairline + 0.85pt bright white refractive highlight
            // Dark mode: 0.85pt crisp white 12% top edge hairline
            VStack(spacing: 0) {
                if !isDark {
                    Color(rgbHex: 0x0F1D33, alpha: 0.07)
                        .frame(height: 0.5)
                }
                Color.white.opacity(isDark ? 0.12 : 0.90)
                    .frame(height: 0.85)
                Spacer(minLength: 0)
            }
            .clipShape(shape)
            .allowsHitTesting(false)
        }
    }
}

private struct OptionalMetalGlassTintModifier: ViewModifier {
    let enabled: Bool
    let cornerRadius: CGFloat
    let isDark: Bool
    let tintColor: SRGBColor

    func body(content: Content) -> some View {
        if enabled {
            content.breezeGlassTint(
                cornerRadius: cornerRadius,
                isDark: isDark,
                tintColor: tintColor,
                tintStrength: 0.10,
                edgeSpecular: 0.42,
                dispersionStrength: 0.18
            )
        } else {
            content
        }
    }
}

private struct FrostedShadowModifier: ViewModifier {
    let variant: BreezeFrostedSurfaceVariant
    let isDark: Bool
    let coverTint: SRGBColor

    func body(content: Content) -> some View {
        switch variant {
        case .floatingCapsule:
            content
                .shadow(
                    color: isDark
                        ? Color.black.opacity(0.36)
                        : Color(rgbHex: 0x0F1D33, alpha: 0.10),
                    radius: isDark ? 18 : 14,
                    x: 0,
                    y: isDark ? 8 : 6
                )
                .shadow(
                    color: isDark
                        ? coverTint.withAlpha(0.12).swiftUIColor
                        : Color(rgbHex: 0x0F1D33, alpha: 0.04),
                    radius: 4,
                    x: 0,
                    y: 2
                )

        case .dockedBottomBar:
            content
                .shadow(
                    color: isDark
                        ? Color.black.opacity(0.28)
                        : Color(rgbHex: 0x0F1D33, alpha: 0.06),
                    radius: 10,
                    x: 0,
                    y: -2
                )
        }
    }
}

// MARK: - Convenience Initializers & View Extension

public extension BreezeFrostedSurface where SurfaceShape == RoundedRectangle {
    init(
        variant: BreezeFrostedSurfaceVariant = .floatingCapsule,
        cornerRadius: CGFloat = BreezeCornerRadius.large,
        coverTint: SRGBColor? = nil,
        enableMetalEdgeSheen: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            variant: variant,
            shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            coverTint: coverTint,
            cornerRadiusForShader: cornerRadius,
            enableMetalEdgeSheen: enableMetalEdgeSheen,
            content: content
        )
    }
}

public extension BreezeFrostedSurface where SurfaceShape == Capsule {
    init(
        capsuleVariant variant: BreezeFrostedSurfaceVariant = .floatingCapsule,
        coverTint: SRGBColor? = nil,
        enableMetalEdgeSheen: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            variant: variant,
            shape: Capsule(style: .continuous),
            coverTint: coverTint,
            cornerRadiusForShader: 999,
            enableMetalEdgeSheen: enableMetalEdgeSheen,
            content: content
        )
    }
}

public extension BreezeFrostedSurface where SurfaceShape == Rectangle {
    /// Full-width bottom-docked frosted glass surface aligned with Android `BottomNavBar`
    /// (`RectangleShape` + dual-line optical top bevel + seamless bottom safe-area fill).
    init(
        dockedBottomBarWithCoverTint coverTint: SRGBColor? = nil,
        enableMetalEdgeSheen: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            variant: .dockedBottomBar,
            shape: Rectangle(),
            coverTint: coverTint,
            cornerRadiusForShader: 0,
            enableMetalEdgeSheen: enableMetalEdgeSheen,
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
        self.init(
            variant: variant,
            shape: Rectangle(),
            coverTint: coverTint,
            cornerRadiusForShader: 0,
            enableMetalEdgeSheen: enableMetalEdgeSheen,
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
        enableMetalEdgeSheen: Bool = false
    ) -> some View {
        BreezeFrostedSurface(
            variant: variant,
            cornerRadius: cornerRadius,
            coverTint: coverTint,
            enableMetalEdgeSheen: enableMetalEdgeSheen
        ) {
            self
        }
    }

    /// Wraps this view inside a capsule-shaped native `BreezeFrostedSurface`.
    func breezeFrostedCapsule(
        variant: BreezeFrostedSurfaceVariant = .floatingCapsule,
        coverTint: SRGBColor? = nil,
        enableMetalEdgeSheen: Bool = false
    ) -> some View {
        BreezeFrostedSurface(
            capsuleVariant: variant,
            coverTint: coverTint,
            enableMetalEdgeSheen: enableMetalEdgeSheen
        ) {
            self
        }
    }
}
