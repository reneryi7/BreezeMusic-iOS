import BreezeCore
import BreezeDesignSystem
import Foundation
import SwiftUI

// MARK: - BreezeCometProgressBar (Dotless Condensed-Light Waveguide + Teardrop Wake + Stardust + 4-Point Flare)

/// 旗舰无圆点凝光彗星进度条（1:1 对齐 Android `CometTailProgressBarEngine.kt`）：
/// - 彻底摒弃任何实体拖拽圆点（常态与拖拽态均无实心白圆），以 `breezeCometWaveguide` 零 `pow()` SDF 凝光导光管从左至右凝聚为端点白炽光刃；
/// - 常态 `4.4pt → 6.8pt`（紧凑态 `3.0pt → 4.8pt`）阻尼弹性增粗 + 垂直离轨精细调速（`1.0× / 0.5× / 0.25×`）；
/// - 四大精密光学点缀：未播玻璃管 `~12pt` 前向微透射、双 Path 水滴彗尾（外羽化尾迹 + 内平口晶尾）、6 枚微晶星尘（4 点星 + 2 四芒星，拖拽自动柔退至 22%）、微风四芒星芒 + 380ms 指尖微涟漪；
/// - 拖拽时在指尖正上方浮现随动水平浮岛时间药丸（`当前 / 总长` + 精细调速倍率），自动贴边防裁切；
/// - 严格遵循 0-FPS 停帧门控（暂停/后台/减弱动态完全休眠），支持 `settledSeekTargetMs` 防回跳与 VoiceOver 可调操作。
public struct BreezeCometProgressBar: View {
    public let song: Song?
    public let state: PlayerStageState
    public let livePositionMsProvider: @MainActor () -> Int64
    public let accentColor: Color
    public let secondaryAccent: Color
    public let accentSRGB: SRGBColor
    public let secondaryAccentSRGB: SRGBColor
    public let trackColor: Color
    public let textColor: Color
    public let inlineTimestamps: Bool
    public let isCompact: Bool
    public let showFloatingTimePill: Bool
    public let onSeekToMs: @MainActor (Int64) -> Void

    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isDragging: Bool = false
    @State private var dragFraction: Double = 0
    @State private var dragStartY: CGFloat = 0
    @State private var lastDragX: CGFloat = 0
    @State private var fineScrubTier: Int = 0
    @State private var lastSnappedMilestone: Int = -1
    @State private var lastSnappedMinute: Int = -1
    @State private var settledSeekTargetMs: Int64?
    @State private var settledSeekDeadline: Date = .distantPast
    @State private var rippleTriggerDate: Date?
    @State private var rippleOriginFraction: Double = 0
    @State private var animationAnchorDate: Date = Date()

    public init(
        song: Song?,
        state: PlayerStageState,
        livePositionMsProvider: @escaping @MainActor () -> Int64,
        accentColor: Color,
        secondaryAccent: Color,
        accentSRGB: SRGBColor = SRGBColor(rgbHex: 0x3898FF),
        secondaryAccentSRGB: SRGBColor = SRGBColor(rgbHex: 0x00E5C4),
        trackColor: Color,
        textColor: Color,
        inlineTimestamps: Bool = false,
        isCompact: Bool = false,
        showFloatingTimePill: Bool = true,
        onSeekToMs: @escaping @MainActor (Int64) -> Void
    ) {
        self.song = song
        self.state = state
        self.livePositionMsProvider = livePositionMsProvider
        self.accentColor = accentColor
        self.secondaryAccent = secondaryAccent
        self.accentSRGB = accentSRGB
        self.secondaryAccentSRGB = secondaryAccentSRGB
        self.trackColor = trackColor
        self.textColor = textColor
        self.inlineTimestamps = inlineTimestamps
        self.isCompact = isCompact
        self.showFloatingTimePill = showFloatingTimePill
        self.onSeekToMs = onSeekToMs
    }

    public var body: some View {
        let totalMs = max(state.durationMs, song?.durationMs ?? 0)
        let hasActiveRipple: Bool = {
            guard let trigger = rippleTriggerDate else { return false }
            return Date().timeIntervalSince(trigger) < BreezeCometProgressMath.rippleDurationSeconds
        }()
        let shouldTick = BreezeCometProgressMath.shouldAnimateCometFrame(
            isPlaying: state.isPlaying,
            isDragging: isDragging,
            isSceneActive: scenePhase == .active,
            reducedMotion: reduceMotion,
            hasActiveRipple: hasActiveRipple,
            hasActiveTrack: totalMs > 0
        )

        TimelineView(.animation(paused: !shouldTick)) { timeline in
            let now = timeline.date
            let elapsedSec = max(0, now.timeIntervalSince(animationAnchorDate))
            let rawPosMs: Int64 = state.isPlaying ? livePositionMsProvider() : state.positionMs
            let safePosMs = resolvedDisplayPositionMs(rawPosMs: rawPosMs, totalMs: totalMs)
            let playFraction = totalMs > 0 ? min(max(Double(safePosMs) / Double(totalMs), 0), 1) : 0
            let bufFraction = totalMs > 0 ? min(max(Double(state.bufferedPositionMs) / Double(totalMs), 0), 1) : 0
            let elapsedSecondBucket = Int(safePosMs / 1000)
            let numericAnim: Animation? = reduceMotion ? nil : .snappy(duration: 0.16)

            if inlineTimestamps {
                HStack(spacing: 10) {
                    Text(PlayerFormatting.formatDuration(safePosMs))
                        .font(.system(size: isCompact ? 10.5 : 11.5, weight: isDragging ? .bold : .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(numericAnim, value: elapsedSecondBucket)
                        .foregroundStyle(isDragging ? accentColor : textColor)
                        .frame(minWidth: 36, alignment: .leading)

                    cometWaveguideTrack(
                        now: now,
                        elapsedSec: elapsedSec,
                        totalMs: totalMs,
                        safePosMs: safePosMs,
                        playFraction: playFraction,
                        bufFraction: bufFraction
                    )

                    Text(PlayerFormatting.formatDuration(totalMs))
                        .font(.system(size: isCompact ? 10.5 : 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(textColor)
                        .frame(minWidth: 36, alignment: .trailing)
                }
            } else {
                VStack(spacing: isCompact ? 2 : 4) {
                    cometWaveguideTrack(
                        now: now,
                        elapsedSec: elapsedSec,
                        totalMs: totalMs,
                        safePosMs: safePosMs,
                        playFraction: playFraction,
                        bufFraction: bufFraction
                    )

                    HStack {
                        Text(PlayerFormatting.formatDuration(safePosMs))
                            .font(.system(size: isCompact ? 10.5 : 11, weight: isDragging ? .bold : .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(numericAnim, value: elapsedSecondBucket)
                            .foregroundStyle(isDragging ? accentColor : textColor)
                        Spacer()
                        if state.climaxModeEnabled && !state.climaxUnlockedForCurrentSong {
                            Text(breezeText("副歌高潮片段", "Chorus Preview", isEnglish: isEnglish))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(rgbHex: 0xFFB74D))
                        }
                        Spacer()
                        Text(PlayerFormatting.formatDuration(totalMs))
                            .font(.system(size: isCompact ? 10.5 : 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(textColor)
                    }
                }
            }
        }
        .onChange(of: song?.id) { _, _ in
            isDragging = false
            fineScrubTier = 0
            lastSnappedMilestone = -1
            lastSnappedMinute = -1
            settledSeekTargetMs = nil
            settledSeekDeadline = .distantPast
            rippleTriggerDate = nil
        }
    }

    private func resolvedDisplayPositionMs(rawPosMs: Int64, totalMs: Int64) -> Int64 {
        let clampedTotal = max(totalMs, 0)
        if isDragging {
            return min(max(Int64((Double(clampedTotal) * dragFraction).rounded()), 0), clampedTotal)
        }
        if let target = settledSeekTargetMs, Date() < settledSeekDeadline {
            if abs(rawPosMs - target) <= 850 {
                return min(max(rawPosMs, 0), clampedTotal)
            }
            return min(max(target, 0), clampedTotal)
        }
        return min(max(rawPosMs, 0), clampedTotal)
    }

    private func cometWaveguideTrack(
        now: Date,
        elapsedSec: Double,
        totalMs: Int64,
        safePosMs: Int64,
        playFraction: Double,
        bufFraction: Double
    ) -> some View {
        let hitH: CGFloat = isCompact ? 26 : 32
        let dragSpring: Animation? = reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72)
        let dragIntensity: Double = isDragging ? 1.0 : 0.0
        let trackH = BreezeCometProgressMath.trackHeight(isCompact: isCompact, dragIntensity: dragIntensity)
        let halfH = trackH * 0.5
        let tipWhiteSRGB = SRGBColor(red: 1.0, green: 0.99, blue: 0.96, alpha: 1.0)
        let luminousTipSRGB = OKLabColorMath.lerpOklab(from: secondaryAccentSRGB, to: tipWhiteSRGB, t: 0.62)

        return GeometryReader { geo in
            let w = max(geo.size.width, 40)
            let centerY = hitH * 0.5
            let tipX = min(max(w * CGFloat(playFraction), 0), w)
            let soliton = BreezeCometProgressMath.evaluateSoliton(
                elapsedSec: elapsedSec,
                tipX: tipX,
                isPlaying: state.isPlaying && !reduceMotion,
                dragIntensity: dragIntensity
            )
            let particles = reduceMotion ? [] : BreezeCometProgressMath.evaluateMicroCrystalParticles(
                elapsedSec: elapsedSec,
                tipX: tipX,
                centerY: centerY,
                halfHeight: halfH,
                dragIntensity: dragIntensity,
                isPlaying: state.isPlaying
            )
            let ripple: BreezeCometProgressMath.RippleSnapshot = {
                guard !reduceMotion, let trigger = rippleTriggerDate else {
                    return BreezeCometProgressMath.RippleSnapshot(radius: 0, alpha: 0, isActive: false)
                }
                return BreezeCometProgressMath.evaluateFingertipRipple(
                    elapsedSinceTriggerSec: now.timeIntervalSince(trigger),
                    halfHeight: halfH
                )
            }()

            ZStack(alignment: .leading) {
                // 1. Unplayed glass tube + ~12pt forward light bleed + buffered rail + Climax 30s gold segment
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(trackColor)
                        .frame(width: w, height: trackH)

                    if bufFraction > playFraction {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.20))
                            .frame(width: max(0, w * CGFloat(bufFraction)), height: trackH)
                    }

                    // ~12pt forward glass-tube light transmission spilling gently ahead of tipX
                    if tipX > 2 && tipX < w - 1 {
                        let bleedW = min(BreezeCometProgressMath.forwardLightBleedLength + (isDragging ? 5.0 : 0.0), w - tipX)
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        secondaryAccent.opacity(isDragging ? 0.55 : 0.38),
                                        accentColor.opacity(0.14),
                                        Color.clear
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(0, bleedW + halfH), height: trackH)
                            .offset(x: max(0, tipX - halfH))
                            .allowsHitTesting(false)
                    }

                    if let song, totalMs > 30_000, (state.climaxModeEnabled || song.climaxStartMs > 0) {
                        let cStart = min(max(Double(song.effectiveClimaxStartMs) / Double(totalMs), 0), 1)
                        let cEnd = min(max(Double(song.effectiveClimaxEndMs) / Double(totalMs), cStart), 1)
                        let segW = max(6, w * CGFloat(cEnd - cStart))
                        let highlightGold = state.climaxModeEnabled && !state.climaxUnlockedForCurrentSong

                        if highlightGold {
                            Capsule(style: .continuous)
                                .fill(Color(rgbHex: 0xFFB74D, alpha: 0.28))
                                .frame(width: segW, height: trackH * 1.55)
                                .offset(x: w * CGFloat(cStart))
                        }
                        Capsule(style: .continuous)
                            .fill(Color(rgbHex: 0xFFB74D, alpha: highlightGold ? 0.85 : 0.52))
                            .frame(width: segW, height: trackH)
                            .offset(x: w * CGFloat(cStart))
                    }
                }
                .frame(width: w, height: hitH, alignment: .leading)

                // 2. Dual-Path teardrop comet wake (outer feathered wake + inner flush crystal tail)
                //    + 6 micro-crystal stardust particles + 4-point breeze star flare + 380ms fingertip ripple
                Canvas { context, size in
                    guard tipX > 1.5 else { return }
                    let cy = size.height * 0.5

                    // 2a. Outer feathered teardrop comet wake
                    let outerWakeLen = min(tipX, isCompact ? 38.0 : 62.0)
                    if outerWakeLen > 5.0 {
                        let outerStart = tipX - outerWakeLen
                        let outerHalf = halfH * (isDragging ? 2.15 : 1.85)
                        var outerPath = Path()
                        outerPath.move(to: CGPoint(x: outerStart, y: cy))
                        outerPath.addQuadCurve(
                            to: CGPoint(x: tipX, y: cy - outerHalf),
                            control: CGPoint(x: outerStart + outerWakeLen * 0.62, y: cy - outerHalf * 0.45)
                        )
                        outerPath.addArc(
                            center: CGPoint(x: tipX, y: cy),
                            radius: outerHalf,
                            startAngle: .degrees(-90),
                            endAngle: .degrees(90),
                            clockwise: false
                        )
                        outerPath.addQuadCurve(
                            to: CGPoint(x: outerStart, y: cy),
                            control: CGPoint(x: outerStart + outerWakeLen * 0.62, y: cy + outerHalf * 0.45)
                        )
                        outerPath.closeSubpath()

                        context.fill(
                            outerPath,
                            with: .linearGradient(
                                Gradient(stops: [
                                    .init(color: Color.clear, location: 0.00),
                                    .init(color: accentColor.opacity(0.16), location: 0.42),
                                    .init(color: secondaryAccent.opacity(0.32 + 0.14 * soliton.headSurge), location: 0.80),
                                    .init(color: Color.white.opacity(0.38 + 0.18 * dragIntensity), location: 1.00)
                                ]),
                                startPoint: CGPoint(x: outerStart, y: cy),
                                endPoint: CGPoint(x: tipX + outerHalf, y: cy)
                            )
                        )
                    }

                    // 2b. Inner flush-capped crystal teardrop tail
                    let innerWakeLen = min(tipX, isCompact ? 22.0 : 34.0)
                    if innerWakeLen > 4.0 {
                        let innerStart = tipX - innerWakeLen
                        let innerHalf = halfH * 1.15
                        var innerPath = Path()
                        innerPath.move(to: CGPoint(x: innerStart, y: cy))
                        innerPath.addLine(to: CGPoint(x: tipX, y: cy - innerHalf))
                        innerPath.addLine(to: CGPoint(x: tipX, y: cy + innerHalf))
                        innerPath.closeSubpath()
                        context.fill(
                            innerPath,
                            with: .linearGradient(
                                Gradient(colors: [
                                    Color.clear,
                                    secondaryAccent.opacity(0.35),
                                    Color.white.opacity(0.55 + 0.20 * soliton.headSurge)
                                ]),
                                startPoint: CGPoint(x: innerStart, y: cy),
                                endPoint: CGPoint(x: tipX, y: cy)
                            )
                        )
                    }

                    // 2c. 6 staggered micro-crystal stardust particles (4 pinpoints + 2 twinkling 4-point mini-stars)
                    for particle in particles where particle.alpha > 0.02 {
                        let pt = CGPoint(x: particle.x, y: particle.y)
                        if particle.isFourPointStar {
                            let starPath = buildFourPointStarPath(center: pt, outerRadius: particle.radius * 1.55, innerRatio: 0.26)
                            context.fill(starPath, with: .color(Color.white.opacity(particle.alpha * 0.92)))
                        } else {
                            let rect = CGRect(
                                x: pt.x - particle.radius,
                                y: pt.y - particle.radius,
                                width: particle.radius * 2,
                                height: particle.radius * 2
                            )
                            context.fill(Path(ellipseIn: rect), with: .color(Color.white.opacity(particle.alpha * 0.85)))
                        }
                    }

                    // 2d. 380ms fingertip micro-ripple ring
                    if ripple.isActive && ripple.alpha > 0.01 {
                        let rx = min(max(w * CGFloat(rippleOriginFraction), 0), w)
                        let rRect = CGRect(
                            x: rx - ripple.radius,
                            y: cy - ripple.radius,
                            width: ripple.radius * 2,
                            height: ripple.radius * 2
                        )
                        context.stroke(
                            Path(ellipseIn: rRect),
                            with: .color(Color.white.opacity(ripple.alpha)),
                            style: StrokeStyle(lineWidth: 1.25)
                        )
                    }
                }
                .frame(width: w, height: hitH)
                .allowsHitTesting(false)

                // 3. Played condensed-light waveguide rendered directly on GPU via `breezeCometWaveguide` (ZERO solid dot!)
                if tipX > 0.5 {
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: w, height: hitH)
                        .colorEffect(
                            BreezeShaderLibrary.cometWaveguide(
                                viewSize: CGSize(width: w, height: hitH),
                                tipX: tipX,
                                centerY: centerY,
                                halfHeight: halfH,
                                dragIntensity: dragIntensity,
                                solitonX: soliton.solitonX,
                                solitonAlpha: soliton.solitonAlpha,
                                pulseIntensity: state.isPlaying ? 1.0 : 0.45,
                                headSurge: soliton.headSurge,
                                tailColor: accentSRGB,
                                headColor: secondaryAccentSRGB,
                                tipColor: luminousTipSRGB
                            )
                        )
                        .allowsHitTesting(false)
                }

                // 4. Breeze 4-point optical star flare at the condensed comet tip (replaces clumsy solid white circle)
                if tipX > 1.5 {
                    Canvas { context, size in
                        let cy = size.height * 0.5
                        let flareR = halfH * CGFloat(2.55 + 0.95 * dragIntensity + 0.72 * soliton.headSurge)
                        let flareCenter = CGPoint(x: tipX, y: cy)

                        // Delicate optical radial bloom
                        let bloomR = flareR * 1.45
                        let bloomRect = CGRect(
                            x: flareCenter.x - bloomR,
                            y: flareCenter.y - bloomR,
                            width: bloomR * 2,
                            height: bloomR * 2
                        )
                        context.fill(
                            Path(ellipseIn: bloomRect),
                            with: .radialGradient(
                                Gradient(stops: [
                                    .init(color: Color.white.opacity(0.62 + 0.25 * dragIntensity), location: 0.00),
                                    .init(color: secondaryAccent.opacity(0.38 + 0.18 * soliton.headSurge), location: 0.42),
                                    .init(color: Color.clear, location: 1.00)
                                ]),
                                center: flareCenter,
                                startRadius: 0,
                                endRadius: bloomR
                            )
                        )

                        // Crisp 4-point breeze star flare (horizontal blades slightly elongated along waveguide axis)
                        var flarePath = Path()
                        let hx = flareR * 1.38
                        let vy = flareR * 0.92
                        let waist = max(halfH * 0.26, 0.9)
                        flarePath.move(to: CGPoint(x: flareCenter.x - hx, y: flareCenter.y))
                        flarePath.addQuadCurve(to: CGPoint(x: flareCenter.x, y: flareCenter.y - vy), control: CGPoint(x: flareCenter.x - waist, y: flareCenter.y - waist))
                        flarePath.addQuadCurve(to: CGPoint(x: flareCenter.x + hx, y: flareCenter.y), control: CGPoint(x: flareCenter.x + waist, y: flareCenter.y - waist))
                        flarePath.addQuadCurve(to: CGPoint(x: flareCenter.x, y: flareCenter.y + vy), control: CGPoint(x: flareCenter.x + waist, y: flareCenter.y + waist))
                        flarePath.addQuadCurve(to: CGPoint(x: flareCenter.x - hx, y: flareCenter.y), control: CGPoint(x: flareCenter.x - waist, y: flareCenter.y + waist))
                        flarePath.closeSubpath()

                        context.fill(flarePath, with: .color(Color.white.opacity(0.88 + 0.12 * soliton.headSurge)))
                    }
                    .frame(width: w, height: hitH)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: w, height: hitH)
            // 5. Fingertip-tracking horizontal floating time pill (`current / total` + fine scrub multiplier)
            .overlay(alignment: .topLeading) {
                if showFloatingTimePill && isDragging && totalMs > 0 {
                    let pillWidth: CGFloat = fineScrubTier > 0 ? 136 : 98
                    let pillCenterX = BreezeCometProgressMath.clampedFloatingPillCenterX(
                        tipX: tipX,
                        pillWidth: pillWidth,
                        trackWidth: w
                    )
                    floatingTimePill(safePosMs: safePosMs, totalMs: totalMs)
                        .frame(width: pillWidth)
                        .offset(x: pillCenterX - pillWidth * 0.5, y: -(isCompact ? 30 : 34))
                        .transition(.opacity.combined(with: .scale(scale: 0.90)))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        guard totalMs > 0 else { return }
                        if !isDragging {
                            isDragging = true
                            dragStartY = value.location.y
                            lastDragX = value.location.x
                            fineScrubTier = 0
                            let initialFrac = min(max(Double(value.location.x / w), 0), 1)
                            dragFraction = initialFrac
                            rippleOriginFraction = initialFrac
                            rippleTriggerDate = Date()
                            lastSnappedMinute = Int((Double(totalMs) * initialFrac) / 60_000.0)
                            BreezeHaptics.prepareSelection()
                            BreezeHaptics.lightImpact(intensity: 0.48)
                            triggerMilestoneHapticIfNeeded(fraction: initialFrac, totalMs: totalMs)
                            return
                        }

                        let verticalDistance = abs(value.location.y - dragStartY)
                        let newTier: Int
                        let speedMultiplier: Double
                        if verticalDistance >= 96 {
                            newTier = 2
                            speedMultiplier = 0.25
                        } else if verticalDistance >= 42 {
                            newTier = 1
                            speedMultiplier = 0.50
                        } else {
                            newTier = 0
                            speedMultiplier = 1.0
                        }

                        if newTier != fineScrubTier {
                            fineScrubTier = newTier
                            BreezeHaptics.selection()
                        }

                        let deltaX = value.location.x - lastDragX
                        lastDragX = value.location.x
                        let nextFraction: Double
                        if newTier == 0 && abs(dragFraction - Double(value.location.x / w)) < 0.025 {
                            nextFraction = min(max(Double(value.location.x / w), 0), 1)
                        } else {
                            nextFraction = min(max(dragFraction + Double(deltaX / w) * speedMultiplier, 0), 1)
                        }
                        dragFraction = nextFraction
                        triggerMilestoneHapticIfNeeded(fraction: nextFraction, totalMs: totalMs)
                    }
                    .onEnded { _ in
                        guard totalMs > 0 else {
                            isDragging = false
                            fineScrubTier = 0
                            return
                        }
                        let finalFraction = min(max(dragFraction, 0), 1)
                        let targetMs = min(max(Int64((Double(totalMs) * finalFraction).rounded()), 0), totalMs)
                        settledSeekTargetMs = targetMs
                        settledSeekDeadline = Date().addingTimeInterval(0.60)
                        rippleOriginFraction = finalFraction
                        rippleTriggerDate = Date()
                        isDragging = false
                        fineScrubTier = 0
                        lastSnappedMilestone = -1
                        lastSnappedMinute = -1
                        BreezeHaptics.lightImpact(intensity: 0.6)
                        onSeekToMs(targetMs)
                    }
            )
            .animation(dragSpring, value: isDragging)
            .animation(dragSpring, value: fineScrubTier)
        }
        .frame(height: hitH)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(breezeText("播放进度", "Playback progress", isEnglish: isEnglish))
        .accessibilityValue(
            "\(PlayerFormatting.formatDuration(safePosMs)) / \(PlayerFormatting.formatDuration(totalMs))"
        )
        .accessibilityAdjustableAction { direction in
            guard totalMs > 0 else { return }
            let stepMs: Int64 = 10_000
            let nextMs: Int64
            switch direction {
            case .increment:
                nextMs = min(totalMs, safePosMs + stepMs)
            case .decrement:
                nextMs = max(0, safePosMs - stepMs)
            @unknown default:
                return
            }
            settledSeekTargetMs = nextMs
            settledSeekDeadline = Date().addingTimeInterval(0.60)
            BreezeHaptics.selection()
            onSeekToMs(nextMs)
        }
    }

    private func floatingTimePill(safePosMs: Int64, totalMs: Int64) -> some View {
        HStack(spacing: 4) {
            Text(PlayerFormatting.formatDuration(safePosMs))
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.white)
                .monospacedDigit()
            Text("/")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.45))
            Text(PlayerFormatting.formatDuration(totalMs))
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.72))
                .monospacedDigit()
            if fineScrubTier > 0 {
                Text(fineScrubTier >= 2 ? "0.25×" : "0.5×")
                    .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(secondaryAccent)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
        .background(
            Capsule(style: .continuous)
                .fill(Color(rgbHex: 0x0D1422, alpha: 0.88))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(accentColor.opacity(0.42), lineWidth: 0.8)
                )
        )
        .shadow(color: Color.black.opacity(0.32), radius: 8, x: 0, y: 3)
    }

    private func buildFourPointStarPath(center: CGPoint, outerRadius: CGFloat, innerRatio: CGFloat) -> Path {
        let inner = outerRadius * innerRatio
        var path = Path()
        for i in 0 ..< 8 {
            let angle = Double(i) * (.pi / 4.0)
            let r = (i % 2 == 0) ? outerRadius : inner
            let pt = CGPoint(x: center.x + CGFloat(cos(angle)) * r, y: center.y + CGFloat(sin(angle)) * r)
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        path.closeSubpath()
        return path
    }

    private func triggerMilestoneHapticIfNeeded(fraction: Double, totalMs: Int64) {
        var milestone = -1
        if fraction <= 0.01 {
            milestone = 0
        } else if fraction >= 0.99 {
            milestone = 100
        } else if let song, totalMs > 30_000 {
            let climaxStartFrac = Double(song.effectiveClimaxStartMs) / Double(totalMs)
            if abs(fraction - climaxStartFrac) < 0.015 {
                milestone = 50
            }
        }
        if milestone != -1 && milestone != lastSnappedMilestone {
            lastSnappedMilestone = milestone
            BreezeHaptics.selection()
        } else if milestone == -1 {
            lastSnappedMilestone = -1
        }

        let currentMinute = Int((Double(totalMs) * fraction) / 60_000.0)
        if currentMinute != lastSnappedMinute {
            let previousMinute = lastSnappedMinute
            lastSnappedMinute = currentMinute
            if previousMinute >= 0 && currentMinute > 0 && milestone == -1 {
                BreezeHaptics.selection()
            }
        }
    }
}
