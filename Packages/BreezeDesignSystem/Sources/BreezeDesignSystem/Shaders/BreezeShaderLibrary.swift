import Darwin
import Foundation
import SwiftUI
import BreezeCore

// MARK: - Typed ShaderLibrary Wrapper (Bundle.module)

private final class BreezeDesignSystemShaderBundleToken {}

/// Type-safe factory for BreezeMusic's compiled Metal `[[stitchable]]` SwiftUI shaders.
/// Safely locates the compiled resource bundle across Main App, App Extensions (`.appex`),
/// Unit Test bundles, and SwiftUI Previews without ever calling `Bundle.module` `fatalError`.
public enum BreezeShaderLibrary: Sendable {
    private static let cachedBundle: Bundle? = {
        let bundleName = "BreezeDesignSystem_BreezeDesignSystem"
        let candidates: [URL?] = [
            Bundle.main.resourceURL,
            Bundle(for: BreezeDesignSystemShaderBundleToken.self).resourceURL,
            Bundle.main.bundleURL,
            // App Extension (`BreezeMusic.app/PlugIns/*.appex`) -> host `BreezeMusic.app/`
            Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent(),
            // Dynamic `_PackageProduct.framework` (`BreezeMusic.app/Frameworks/*.framework`) -> host `BreezeMusic.app/`
            Bundle(for: BreezeDesignSystemShaderBundleToken.self).bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        ]
        for root in candidates {
            guard let root else { continue }
            let direct = root.appendingPathComponent("\(bundleName).bundle")
            if let found = Bundle(url: direct) {
                return found
            }
        }
        return nil
    }()

    private static var moduleLibrary: ShaderLibrary {
        if let bundle = cachedBundle {
            return ShaderLibrary.bundle(bundle)
        }
        return ShaderLibrary.default
    }

    /// 1. `breezeFluidAurora`: Organic 3-color fluid aurora with GPU 680ms dual-slot OKLab dissolve.
    public static func fluidAurora(
        viewSize: CGSize,
        time: Double,
        blend: Double,
        lyricDim: Double,
        fromPrimary: SRGBColor,
        fromSecondary: SRGBColor,
        fromTertiary: SRGBColor,
        toPrimary: SRGBColor,
        toSecondary: SRGBColor,
        toTertiary: SRGBColor
    ) -> Shader {
        moduleLibrary.breezeFluidAurora(
            .float2(Float(max(viewSize.width, 1)), Float(max(viewSize.height, 1))),
            .float(Float(time)),
            .float(Float(OKLabColorMath.clamp01(blend))),
            .float(Float(OKLabColorMath.clamp01(lyricDim))),
            .float4(Float(fromPrimary.red), Float(fromPrimary.green), Float(fromPrimary.blue), Float(fromPrimary.alpha)),
            .float4(Float(fromSecondary.red), Float(fromSecondary.green), Float(fromSecondary.blue), Float(fromSecondary.alpha)),
            .float4(Float(fromTertiary.red), Float(fromTertiary.green), Float(fromTertiary.blue), Float(fromTertiary.alpha)),
            .float4(Float(toPrimary.red), Float(toPrimary.green), Float(toPrimary.blue), Float(toPrimary.alpha)),
            .float4(Float(toSecondary.red), Float(toSecondary.green), Float(toSecondary.blue), Float(toSecondary.alpha)),
            .float4(Float(toTertiary.red), Float(toTertiary.green), Float(toTertiary.blue), Float(toTertiary.alpha))
        )
    }

    /// 2. `breezeRhythmHalo`: Infinite non-repeating OKLab soundwave halo driven by DSP 3-band energy.
    public static func rhythmHalo(
        viewSize: CGSize,
        focalNorm: CGPoint,
        time: Double,
        energy: BreezeRhythmEnergySnapshot,
        momentum: Double,
        blend: Double,
        lyricDim: Double,
        fromPrimary: SRGBColor,
        fromSecondary: SRGBColor,
        fromTertiary: SRGBColor,
        toPrimary: SRGBColor,
        toSecondary: SRGBColor,
        toTertiary: SRGBColor
    ) -> Shader {
        moduleLibrary.breezeRhythmHalo(
            .float2(Float(max(viewSize.width, 1)), Float(max(viewSize.height, 1))),
            .float2(Float(focalNorm.x), Float(focalNorm.y)),
            .float4(
                Float(time),
                Float(OKLabColorMath.clamp01(energy.lowEnergy)),
                Float(OKLabColorMath.clamp01(energy.midEnergy)),
                Float(OKLabColorMath.clamp01(energy.highEnergy))
            ),
            .float4(
                Float(OKLabColorMath.clamp01(energy.beatImpulse)),
                Float(OKLabColorMath.clamp01(momentum)),
                Float(OKLabColorMath.clamp01(blend)),
                Float(OKLabColorMath.clamp01(lyricDim))
            ),
            .float4(Float(fromPrimary.red), Float(fromPrimary.green), Float(fromPrimary.blue), Float(fromPrimary.alpha)),
            .float4(Float(fromSecondary.red), Float(fromSecondary.green), Float(fromSecondary.blue), Float(fromSecondary.alpha)),
            .float4(Float(fromTertiary.red), Float(fromTertiary.green), Float(fromTertiary.blue), Float(fromTertiary.alpha)),
            .float4(Float(toPrimary.red), Float(toPrimary.green), Float(toPrimary.blue), Float(toPrimary.alpha)),
            .float4(Float(toSecondary.red), Float(toSecondary.green), Float(toSecondary.blue), Float(toSecondary.alpha)),
            .float4(Float(toTertiary.red), Float(toTertiary.green), Float(toTertiary.blue), Float(toTertiary.alpha))
        )
    }

    /// 3. `breezeNightStardust`: Pure GPU parallax starfield and drifting deep-space nebulae.
    public static func nightStardust(
        viewSize: CGSize,
        time: Double,
        momentum: Double,
        blend: Double,
        lyricDim: Double,
        fromPrimary: SRGBColor,
        fromSecondary: SRGBColor,
        fromTertiary: SRGBColor,
        toPrimary: SRGBColor,
        toSecondary: SRGBColor,
        toTertiary: SRGBColor
    ) -> Shader {
        moduleLibrary.breezeNightStardust(
            .float2(Float(max(viewSize.width, 1)), Float(max(viewSize.height, 1))),
            .float(Float(time)),
            .float(Float(OKLabColorMath.clamp01(momentum))),
            .float(Float(OKLabColorMath.clamp01(blend))),
            .float(Float(OKLabColorMath.clamp01(lyricDim))),
            .float4(Float(fromPrimary.red), Float(fromPrimary.green), Float(fromPrimary.blue), Float(fromPrimary.alpha)),
            .float4(Float(fromSecondary.red), Float(fromSecondary.green), Float(fromSecondary.blue), Float(fromSecondary.alpha)),
            .float4(Float(fromTertiary.red), Float(fromTertiary.green), Float(fromTertiary.blue), Float(fromTertiary.alpha)),
            .float4(Float(toPrimary.red), Float(toPrimary.green), Float(toPrimary.blue), Float(toPrimary.alpha)),
            .float4(Float(toSecondary.red), Float(toSecondary.green), Float(toSecondary.blue), Float(toSecondary.alpha)),
            .float4(Float(toTertiary.red), Float(toTertiary.green), Float(toTertiary.blue), Float(toTertiary.alpha))
        )
    }

    /// 4. `breezeCometWaveguide`: Zero-`pow()` SDF condensed-light waveguide for the dotless comet progress bar.
    public static func cometWaveguide(
        viewSize: CGSize,
        tipX: CGFloat,
        centerY: CGFloat,
        halfHeight: CGFloat,
        dragIntensity: Double,
        solitonX: CGFloat,
        solitonAlpha: Double,
        pulseIntensity: Double,
        headSurge: Double,
        tailColor: SRGBColor,
        headColor: SRGBColor,
        tipColor: SRGBColor
    ) -> Shader {
        moduleLibrary.breezeCometWaveguide(
            .float2(Float(max(viewSize.width, 1)), Float(max(viewSize.height, 1))),
            .float4(
                Float(max(tipX, 0)),
                Float(centerY),
                Float(max(halfHeight, 0.75)),
                Float(OKLabColorMath.clamp01(dragIntensity))
            ),
            .float4(
                Float(solitonX),
                Float(OKLabColorMath.clamp01(solitonAlpha)),
                Float(OKLabColorMath.clamp01(pulseIntensity)),
                Float(OKLabColorMath.clamp01(headSurge))
            ),
            .float4(Float(tailColor.red), Float(tailColor.green), Float(tailColor.blue), 1.0),
            .float4(Float(headColor.red), Float(headColor.green), Float(headColor.blue), 1.0),
            .float4(Float(tipColor.red), Float(tipColor.green), Float(tipColor.blue), 1.0)
        )
    }

    /// 5. `breezePrismBorder`: 4-layer prismatic chamfered rim for rounded-square album artwork.
    public static func prismBorder(
        viewSize: CGSize,
        cornerRadius: CGFloat,
        phase: Double,
        playIntensity: Double,
        primaryColor: SRGBColor,
        secondaryColor: SRGBColor
    ) -> Shader {
        moduleLibrary.breezePrismBorder(
            .float2(Float(max(viewSize.width, 1)), Float(max(viewSize.height, 1))),
            .float(Float(max(cornerRadius, 0))),
            .float(Float(phase)),
            .float(Float(OKLabColorMath.clamp01(playIntensity))),
            .float4(Float(primaryColor.red), Float(primaryColor.green), Float(primaryColor.blue), Float(primaryColor.alpha)),
            .float4(Float(secondaryColor.red), Float(secondaryColor.green), Float(secondaryColor.blue), Float(secondaryColor.alpha))
        )
    }

    /// 5. `breezeGlassTint`: Subtle edge specular highlight, cover hue infusion, and corner chromatic dispersion.
    public static func glassTint(
        viewSize: CGSize,
        cornerRadius: CGFloat,
        isDark: Bool,
        tintColor: SRGBColor,
        tintStrength: Double = 0.14,
        edgeSpecular: Double = 0.55,
        dispersionStrength: Double = 0.22,
        shimmerPhase: Double = 0.6
    ) -> Shader {
        moduleLibrary.breezeGlassTint(
            .float2(Float(max(viewSize.width, 1)), Float(max(viewSize.height, 1))),
            .float(Float(max(cornerRadius, 0))),
            .float(isDark ? 1.0 : 0.0),
            .float4(Float(tintColor.red), Float(tintColor.green), Float(tintColor.blue), Float(tintColor.alpha)),
            .float4(
                Float(OKLabColorMath.clamp01(tintStrength)),
                Float(OKLabColorMath.clamp01(edgeSpecular)),
                Float(OKLabColorMath.clamp01(dispersionStrength)),
                Float(shimmerPhase)
            )
        )
    }
}

// MARK: - Convenient View Modifiers for Prism Border & Glass Tint

public extension View {
    /// Applies the 4-layer GPU prismatic chamfered rim (`breezePrismBorder`) to rounded-square album artwork.
    func breezePrismBorder(
        cornerRadius: CGFloat = BreezeCornerRadius.coverSquare,
        phase: Double = 0.0,
        playIntensity: Double = 1.0,
        primaryColor: SRGBColor,
        secondaryColor: SRGBColor
    ) -> some View {
        visualEffect { content, proxy in
            content.colorEffect(
                BreezeShaderLibrary.prismBorder(
                    viewSize: proxy.size,
                    cornerRadius: cornerRadius,
                    phase: phase,
                    playIntensity: playIntensity,
                    primaryColor: primaryColor,
                    secondaryColor: secondaryColor
                )
            )
        }
    }

    /// Applies subtle frosted edge specular & chromatic dispersion sheen (`breezeGlassTint`) over a glass surface.
    func breezeGlassTint(
        cornerRadius: CGFloat = BreezeCornerRadius.large,
        isDark: Bool = true,
        tintColor: SRGBColor,
        tintStrength: Double = 0.14,
        edgeSpecular: Double = 0.55,
        dispersionStrength: Double = 0.22,
        shimmerPhase: Double = 0.6
    ) -> some View {
        visualEffect { content, proxy in
            content.colorEffect(
                BreezeShaderLibrary.glassTint(
                    viewSize: proxy.size,
                    cornerRadius: cornerRadius,
                    isDark: isDark,
                    tintColor: tintColor,
                    tintStrength: tintStrength,
                    edgeSpecular: edgeSpecular,
                    dispersionStrength: dispersionStrength,
                    shimmerPhase: shimmerPhase
                )
            )
        }
    }
}

// MARK: - Real-Time DSP Rhythm Energy Snapshot

/// Lock-free 3-band DSP telemetry snapshot forwarded from `BreezeDspCore` / `BreezeAudioEngine` to `breezeRhythmHalo`.
public struct BreezeRhythmEnergySnapshot: Hashable, Sendable {
    public var lowEnergy: Double
    public var midEnergy: Double
    public var highEnergy: Double
    public var beatImpulse: Double

    public static let idle = BreezeRhythmEnergySnapshot(
        lowEnergy: 0.08,
        midEnergy: 0.06,
        highEnergy: 0.05,
        beatImpulse: 0.0
    )

    public init(
        lowEnergy: Double = 0.08,
        midEnergy: Double = 0.06,
        highEnergy: Double = 0.05,
        beatImpulse: Double = 0.0
    ) {
        self.lowEnergy = OKLabColorMath.clamp01(lowEnergy)
        self.midEnergy = OKLabColorMath.clamp01(midEnergy)
        self.highEnergy = OKLabColorMath.clamp01(highEnergy)
        self.beatImpulse = OKLabColorMath.clamp01(beatImpulse)
    }
}

// MARK: - 0 FPS Power-Gating Logic (Pure & Unit-Testable)

/// Pure frame-gate evaluator ensuring 0 FPS idle power consumption when off-screen, obscured,
/// backgrounded, paused & settled, or under Reduce Motion.
public enum BreezeAmbientBackgroundGate: Sendable {
    public static func shouldAnimateFrame(
        style: PlayerBackgroundStyle,
        isVisible: Bool,
        isObscured: Bool,
        isSceneActive: Bool,
        reducedMotion: Bool,
        isPlaying: Bool,
        playMomentum: Double,
        isPaletteTransitioning: Bool
    ) -> Bool {
        guard isVisible, !isObscured, isSceneActive else {
            return false
        }
        if style == .coverBlur {
            return isPaletteTransitioning
        }
        if reducedMotion {
            return isPaletteTransitioning
        }
        return isPlaying || playMomentum > 0.002 || isPaletteTransitioning
    }

    /// Resolves `TimelineView` minimum frame interval (`nil` = native ProMotion 120Hz; Low Power Mode = 24 FPS).
    public static func minimumFrameInterval(isLowPowerMode: Bool, maxFPS: Int? = nil) -> Double? {
        if let maxFPS, maxFPS > 0 {
            let clamped = min(max(maxFPS, 10), 120)
            return 1.0 / Double(clamped)
        }
        return isLowPowerMode ? (1.0 / 24.0) : nil
    }
}

// MARK: - Internal Simulation Driver (Zero SwiftUI Recomposition Overhead)

private final class BreezeAmbientSimulationState {
    var elapsedSec: Double = 14.37
    var playMomentum: Double = 0.0
    var smoothedEnergy: BreezeRhythmEnergySnapshot = .idle
    var paletteTransition = OklabDualSlotPaletteTransition(initialPalette: .defaultStatic)
    var lastFrameDate: Date?

    func syncTargetPalette(_ target: CoverMeshColors, immediate: Bool) -> Bool {
        paletteTransition.transition(to: target, immediate: immediate)
    }

    /// Advances unbounded simulation time, play/pause damping, DSP smoothing, and 680ms OKLab dissolve.
    /// Returns `true` if another frame is needed; returns `false` when fully settled so the host halts at 0 FPS.
    func step(
        now: Date,
        style: PlayerBackgroundStyle,
        isPlaying: Bool,
        reducedMotion: Bool,
        rawEnergy: BreezeRhythmEnergySnapshot?
    ) -> Bool {
        let dt: Double
        if let last = lastFrameDate {
            dt = min(max(now.timeIntervalSince(last), 0.001), 0.08)
        } else {
            dt = 0.0083
        }
        lastFrameDate = now

        let transitioning = paletteTransition.step(dt: dt, reducedMotion: reducedMotion)

        if style == .coverBlur || reducedMotion {
            if !isPlaying {
                playMomentum = 0.0
            }
            return transitioning
        }

        // Smooth play/pause momentum damping (~900ms glide to halt)
        let targetMomentum = isPlaying ? 1.0 : 0.0
        let dampRate = targetMomentum > playMomentum ? 4.2 : 3.4
        let alpha = 1.0 - exp(-dampRate * dt)
        playMomentum = OKLabColorMath.clamp01(playMomentum + (targetMomentum - playMomentum) * alpha)
        if !isPlaying && playMomentum < 0.0015 {
            playMomentum = 0.0
        }

        let effectiveDt = dt * playMomentum
        if effectiveDt > 0 {
            elapsedSec += effectiveDt
        }

        if style == .rhythmHalo {
            let t = elapsedSec
            let target: BreezeRhythmEnergySnapshot
            if let raw = rawEnergy, isPlaying {
                target = BreezeRhythmEnergySnapshot(
                    lowEnergy: 0.08 + (raw.lowEnergy - 0.08) * playMomentum,
                    midEnergy: 0.06 + (raw.midEnergy - 0.06) * playMomentum,
                    highEnergy: 0.05 + (raw.highEnergy - 0.05) * playMomentum,
                    beatImpulse: raw.beatImpulse * playMomentum
                )
            } else {
                // Gentle irrational-frequency ambient breathing when no live DSP telemetry is connected
                let ambLow = 0.22 + 0.10 * (0.5 + 0.5 * sin(t * 1.173 + 0.4 * sin(t * 0.431)))
                let ambMid = 0.19 + 0.09 * (0.5 + 0.5 * cos(t * 0.941 * 1.6180339887 + 0.7))
                let ambHigh = 0.15 + 0.08 * (0.5 + 0.5 * sin(t * 1.387 * 1.4142135624 + 1.4))
                let beatBase = 0.5 + 0.5 * sin(t * 1.291 + 0.5 * cos(t * 0.517))
                let ambBeat = 0.08 * beatBase * beatBase * beatBase
                target = BreezeRhythmEnergySnapshot(
                    lowEnergy: 0.08 + (ambLow - 0.08) * playMomentum,
                    midEnergy: 0.06 + (ambMid - 0.06) * playMomentum,
                    highEnergy: 0.05 + (ambHigh - 0.05) * playMomentum,
                    beatImpulse: ambBeat * playMomentum
                )
            }

            let attackLow = 1.0 - exp(-dt / (target.lowEnergy > smoothedEnergy.lowEnergy ? 0.028 : (isPlaying ? 0.22 : 0.62)))
            let attackMid = 1.0 - exp(-dt / (target.midEnergy > smoothedEnergy.midEnergy ? 0.050 : (isPlaying ? 0.19 : 0.58)))
            let attackHigh = 1.0 - exp(-dt / (target.highEnergy > smoothedEnergy.highEnergy ? 0.018 : (isPlaying ? 0.095 : 0.48)))
            let attackBeat = 1.0 - exp(-dt / (target.beatImpulse > smoothedEnergy.beatImpulse ? 0.016 : (isPlaying ? 0.17 : 0.45)))

            smoothedEnergy = BreezeRhythmEnergySnapshot(
                lowEnergy: smoothedEnergy.lowEnergy + (target.lowEnergy - smoothedEnergy.lowEnergy) * attackLow,
                midEnergy: smoothedEnergy.midEnergy + (target.midEnergy - smoothedEnergy.midEnergy) * attackMid,
                highEnergy: smoothedEnergy.highEnergy + (target.highEnergy - smoothedEnergy.highEnergy) * attackHigh,
                beatImpulse: smoothedEnergy.beatImpulse + (target.beatImpulse - smoothedEnergy.beatImpulse) * attackBeat
            )
        }

        let energySettling = style == .rhythmHalo && (
            abs(smoothedEnergy.lowEnergy - 0.08) > 0.005 ||
            smoothedEnergy.beatImpulse > 0.005
        )
        return isPlaying || playMomentum > 0.0015 || transitioning || energySettling
    }

    func resetFrameClock() {
        lastFrameDate = nil
    }
}

// MARK: - BreezeAmbientBackgroundView (Unified 4-Mode Now-Playing Ambient Background)

/// Unified SwiftUI Now-Playing ambient background supporting all 4 BreezeMusic presets:
/// - `.coverBlur`: Soft blurred artwork with dual-slot OKLab atmospheric scrim (drops to 0 FPS after dissolve).
/// - `.fluidAurora`: Progressive iOS 18+ `MeshGradient` enhancement + full-featured iOS 17 `breezeFluidAurora` Metal shader.
/// - `.rhythmHalo`: Infinite non-repeating OKLab rhythmic soundwave halo (`breezeRhythmHalo` Metal shader).
/// - `.nightStardust`: Pure GPU parallax starfield and nebulae (`breezeNightStardust` Metal shader).
///
/// Strictly enforces 0 FPS idle gating whenever off-page (`!isVisible`), obscured (`isObscured`),
/// backgrounded (`scenePhase != .active`), paused & settled, or under Reduce Motion.
public struct BreezeAmbientBackgroundView<CoverArtwork: View>: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let style: PlayerBackgroundStyle
    private let palette: CoverMeshColors
    private let isPlaying: Bool
    private let isVisible: Bool
    private let isObscured: Bool
    private let showLyricOverlay: Bool
    private let lyricDimAlpha: Double
    private let focalNormCenter: CGPoint
    private let rhythmEnergy: BreezeRhythmEnergySnapshot?
    private let preferIOS18MeshGradient: Bool
    private let maxFPS: Int?
    private let coverArtwork: () -> CoverArtwork

    @State private var driver = BreezeAmbientSimulationState()
    @State private var isLoopActive: Bool = false
    @State private var settleVersion: UInt64 = 0

    public init(
        style: PlayerBackgroundStyle,
        palette: CoverMeshColors = .defaultStatic,
        isPlaying: Bool,
        isVisible: Bool = true,
        isObscured: Bool = false,
        showLyricOverlay: Bool = false,
        lyricDimAlpha: Double = 0.56,
        focalNormCenter: CGPoint = CGPoint(x: 0.50, y: 0.39),
        rhythmEnergy: BreezeRhythmEnergySnapshot? = nil,
        preferIOS18MeshGradient: Bool = false,
        maxFPS: Int? = nil,
        @ViewBuilder coverArtwork: @escaping () -> CoverArtwork
    ) {
        self.style = style
        self.palette = palette
        self.isPlaying = isPlaying
        self.isVisible = isVisible
        self.isObscured = isObscured
        self.showLyricOverlay = showLyricOverlay
        self.lyricDimAlpha = OKLabColorMath.clamp01(lyricDimAlpha)
        self.focalNormCenter = focalNormCenter
        self.rhythmEnergy = rhythmEnergy
        self.preferIOS18MeshGradient = preferIOS18MeshGradient
        self.maxFPS = maxFPS
        self.coverArtwork = coverArtwork
    }

    public var body: some View {
        let canRenderFrames = BreezeAmbientBackgroundGate.shouldAnimateFrame(
            style: style,
            isVisible: isVisible,
            isObscured: isObscured,
            isSceneActive: scenePhase == .active,
            reducedMotion: reduceMotion,
            isPlaying: isPlaying,
            playMomentum: driver.playMomentum,
            isPaletteTransitioning: driver.paletteTransition.isTransitioning
        )
        let shouldTick = canRenderFrames && isLoopActive
        let minInterval = BreezeAmbientBackgroundGate.minimumFrameInterval(
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            maxFPS: maxFPS
        )

        GeometryReader { proxy in
            let size = proxy.size
            TimelineView(.animation(minimumInterval: minInterval, paused: !shouldTick)) { timeline in
                let _ = settleVersion
                let keepGoing: Bool = {
                    guard shouldTick else { return false }
                    return driver.step(
                        now: timeline.date,
                        style: style,
                        isPlaying: isPlaying,
                        reducedMotion: reduceMotion,
                        rawEnergy: rhythmEnergy
                    )
                }()

                let shouldHalt = shouldTick && !keepGoing

                renderedLayer(size: size)
                    .onChange(of: shouldHalt, initial: true) { _, haltNow in
                        if haltNow && isLoopActive {
                            driver.resetFrameClock()
                            isLoopActive = false
                        }
                    }
            }
        }
        .clipped()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            _ = driver.syncTargetPalette(palette, immediate: true)
            refreshLoopGate()
        }
        .onChange(of: palette.quantizedSignature) { _, _ in
            let started = driver.syncTargetPalette(palette, immediate: !isVisible || isObscured || scenePhase != .active)
            if started {
                driver.resetFrameClock()
                isLoopActive = true
            }
            settleVersion &+= 1
        }
        .onChange(of: style) { _, _ in
            driver.paletteTransition.finishImmediate()
            refreshLoopGate()
            settleVersion &+= 1
        }
        .onChange(of: isPlaying) { _, _ in
            refreshLoopGate()
        }
        .onChange(of: isVisible) { _, _ in
            refreshLoopGate()
        }
        .onChange(of: isObscured) { _, _ in
            refreshLoopGate()
        }
        .onChange(of: scenePhase) { _, _ in
            refreshLoopGate()
        }
        .onChange(of: reduceMotion) { _, _ in
            refreshLoopGate()
        }
    }

    private func refreshLoopGate() {
        let shouldRun = BreezeAmbientBackgroundGate.shouldAnimateFrame(
            style: style,
            isVisible: isVisible,
            isObscured: isObscured,
            isSceneActive: scenePhase == .active,
            reducedMotion: reduceMotion,
            isPlaying: isPlaying,
            playMomentum: driver.playMomentum,
            isPaletteTransitioning: driver.paletteTransition.isTransitioning
        )
        if shouldRun {
            if !isLoopActive {
                driver.resetFrameClock()
                isLoopActive = true
            }
        } else {
            driver.resetFrameClock()
            isLoopActive = false
        }
    }

    @ViewBuilder
    private func renderedLayer(size: CGSize) -> some View {
        let fromPal = driver.paletteTransition.fromPalette
        let toPal = driver.paletteTransition.toPalette
        let blend = driver.paletteTransition.isTransitioning ? driver.paletteTransition.progress : 1.0
        let effectiveLyricDim = showLyricOverlay ? lyricDimAlpha : 0.0

        switch style {
        case .coverBlur:
            coverBlurBackground(resolved: driver.paletteTransition.resolvedPalette, lyricDim: effectiveLyricDim)

        case .fluidAurora:
            if #available(iOS 18.0, *), preferIOS18MeshGradient {
                ios18FluidAuroraMesh(
                    resolved: driver.paletteTransition.resolvedPalette,
                    time: driver.elapsedSec,
                    lyricDim: effectiveLyricDim
                )
            } else {
                Rectangle()
                    .fill(Color.black)
                    .colorEffect(
                        BreezeShaderLibrary.fluidAurora(
                            viewSize: size,
                            time: driver.elapsedSec,
                            blend: blend,
                            lyricDim: effectiveLyricDim,
                            fromPrimary: fromPal.dominantAccentSRGB,
                            fromSecondary: fromPal.secondaryAccentSRGB,
                            fromTertiary: fromPal.tertiaryAccentSRGB,
                            toPrimary: toPal.dominantAccentSRGB,
                            toSecondary: toPal.secondaryAccentSRGB,
                            toTertiary: toPal.tertiaryAccentSRGB
                        )
                    )
            }

        case .rhythmHalo:
            Rectangle()
                .fill(Color.black)
                .colorEffect(
                    BreezeShaderLibrary.rhythmHalo(
                        viewSize: size,
                        focalNorm: focalNormCenter,
                        time: driver.elapsedSec,
                        energy: driver.smoothedEnergy,
                        momentum: driver.playMomentum,
                        blend: blend,
                        lyricDim: effectiveLyricDim,
                        fromPrimary: fromPal.dominantAccentSRGB,
                        fromSecondary: fromPal.secondaryAccentSRGB,
                        fromTertiary: fromPal.tertiaryAccentSRGB,
                        toPrimary: toPal.dominantAccentSRGB,
                        toSecondary: toPal.secondaryAccentSRGB,
                        toTertiary: toPal.tertiaryAccentSRGB
                    )
                )

        case .nightStardust:
            Rectangle()
                .fill(Color.black)
                .colorEffect(
                    BreezeShaderLibrary.nightStardust(
                        viewSize: size,
                        time: driver.elapsedSec,
                        momentum: driver.playMomentum,
                        blend: blend,
                        lyricDim: effectiveLyricDim,
                        fromPrimary: fromPal.dominantAccentSRGB,
                        fromSecondary: fromPal.secondaryAccentSRGB,
                        fromTertiary: fromPal.tertiaryAccentSRGB,
                        toPrimary: toPal.dominantAccentSRGB,
                        toSecondary: toPal.secondaryAccentSRGB,
                        toTertiary: toPal.tertiaryAccentSRGB
                    )
                )
        }
    }

    @ViewBuilder
    private func coverBlurBackground(resolved: CoverMeshColors, lyricDim: Double) -> some View {
        let baseDim = showLyricOverlay ? max(lyricDim, 0.58) : 0.44
        ZStack {
            Color(rgbHex: 0x070B12)

            coverArtwork()
                .scaledToFill()
                .scaleEffect(1.16)
                .blur(radius: 44, opaque: true)

            LinearGradient(
                stops: [
                    .init(color: Color(rgbHex: 0x070B12, alpha: baseDim), location: 0.0),
                    .init(color: Color(rgbHex: 0x0D1422, alpha: min(baseDim + 0.06, 0.95)), location: 0.5),
                    .init(color: Color(rgbHex: 0x060910, alpha: min(baseDim + 0.12, 0.97)), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [resolved.meshPrimary.opacity(showLyricOverlay ? 0.44 : 0.56), .clear],
                center: UnitPoint(x: 0.22, y: 0.20),
                startRadius: 0,
                endRadius: 420
            )

            RadialGradient(
                colors: [resolved.meshSecondary.opacity(showLyricOverlay ? 0.38 : 0.48), .clear],
                center: UnitPoint(x: 0.78, y: 0.76),
                startRadius: 0,
                endRadius: 460
            )
        }
    }

    /// Progressive iOS 18+ Apple native 3×3 `MeshGradient` aurora with irrational-frequency organic drift.
    @available(iOS 18.0, *)
    private func ios18FluidAuroraMesh(
        resolved: CoverMeshColors,
        time t: Double,
        lyricDim: Double
    ) -> some View {
        let p = resolved.dominantAccentSRGB
        let s = resolved.secondaryAccentSRGB
        let q = resolved.tertiaryAccentSRGB
        let m1 = resolved.meshPrimarySRGB
        let m2 = resolved.meshSecondarySRGB
        let m3 = resolved.meshTertiarySRGB

        let abyss = SRGBColor(rgbHex: 0x060A14)
        let abyssColor = abyss.swiftUIColor
        let midA = abyss.lerpOKLab(to: p, t: 0.62).swiftUIColor
        let midB = abyss.lerpOKLab(to: s, t: 0.56).swiftUIColor
        let midC = abyss.lerpOKLab(to: q, t: 0.52).swiftUIColor
        let bottomMidColor = m3.lerpOKLab(to: q, t: 0.38).swiftUIColor

        let mxD: Double = 0.50 + 0.16 * cos(t * 0.181) + 0.07 * sin(t * 0.293)
        let myD: Double = 0.50 + 0.15 * sin(t * 0.211) + 0.06 * cos(t * 0.157)
        let topMidXD: Double = 0.50 + 0.14 * sin(t * 0.149)
        let botMidXD: Double = 0.50 + 0.14 * cos(t * 0.137)
        let leftMidYD: Double = 0.50 + 0.14 * cos(t * 0.163)
        let rightMidYD: Double = 0.50 + 0.14 * sin(t * 0.173)

        let points: [SIMD2<Float>] = [
            SIMD2<Float>(0.0, 0.0), SIMD2<Float>(Float(topMidXD), 0.0), SIMD2<Float>(1.0, 0.0),
            SIMD2<Float>(0.0, Float(leftMidYD)), SIMD2<Float>(Float(mxD), Float(myD)), SIMD2<Float>(1.0, Float(rightMidYD)),
            SIMD2<Float>(0.0, 1.0), SIMD2<Float>(Float(botMidXD), 1.0), SIMD2<Float>(1.0, 1.0)
        ]

        let colors: [Color] = [
            m1.swiftUIColor, midA, m2.swiftUIColor,
            midC, midB, m3.swiftUIColor,
            abyssColor, bottomMidColor, abyssColor
        ]

        let dimAlpha: Double = min(lyricDim * 0.68, 0.80)

        return ZStack {
            MeshGradient(
                width: 3,
                height: 3,
                points: points,
                colors: colors,
                smoothsColors: true
            )

            if lyricDim > 0.005 {
                Color(rgbHex: 0x060911, alpha: dimAlpha)
            }
        }
    }
}

public extension BreezeAmbientBackgroundView where CoverArtwork == EmptyView {
    /// Convenience initializer when no custom cover artwork overlay is supplied (used by `.fluidAurora`, `.rhythmHalo`, `.nightStardust`).
    init(
        style: PlayerBackgroundStyle,
        palette: CoverMeshColors = .defaultStatic,
        isPlaying: Bool,
        isVisible: Bool = true,
        isObscured: Bool = false,
        showLyricOverlay: Bool = false,
        lyricDimAlpha: Double = 0.56,
        focalNormCenter: CGPoint = CGPoint(x: 0.50, y: 0.39),
        rhythmEnergy: BreezeRhythmEnergySnapshot? = nil,
        preferIOS18MeshGradient: Bool = false,
        maxFPS: Int? = nil
    ) {
        self.init(
            style: style,
            palette: palette,
            isPlaying: isPlaying,
            isVisible: isVisible,
            isObscured: isObscured,
            showLyricOverlay: showLyricOverlay,
            lyricDimAlpha: lyricDimAlpha,
            focalNormCenter: focalNormCenter,
            rhythmEnergy: rhythmEnergy,
            preferIOS18MeshGradient: preferIOS18MeshGradient,
            maxFPS: maxFPS,
            coverArtwork: { EmptyView() }
        )
    }
}
