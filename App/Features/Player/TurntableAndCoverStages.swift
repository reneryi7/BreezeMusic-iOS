import BreezeCore
import BreezeDesignSystem
import CoreGraphics
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Offscreen Pre-Baked Vinyl Disc Texture (Baked Once, Zero Per-Frame Path Allocation)

/// 全局离屏预烘焙黑胶纹理缓存（768×768 CoreGraphics 一次性绘制微沟槽、3 条音轨间隔带、死蜡反光区与纸标凹槽）。
@MainActor
internal final class VinylDiscTextureBaker {
    static let shared = VinylDiscTextureBaker()

    private var cachedTexture: UIImage?

    func discTexture() -> UIImage {
        if let existing = cachedTexture {
            return existing
        }
        let baked = Self.bakeVinylTexture(dimension: 768)
        cachedTexture = baked
        return baked
    }

    private static func bakeVinylTexture(dimension: Int) -> UIImage {
        let size = CGSize(width: dimension, height: dimension)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { rendererCtx in
            let ctx = rendererCtx.cgContext
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let radius = min(size.width, size.height) * 0.5 - 2.0
            let colorSpace = CGColorSpaceCreateDeviceRGB()

            // 1. 黑胶外缘裁剪圆
            ctx.saveGState()
            ctx.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            ctx.clip()

            // 2. 纯黑 PVC 压片径向基底
            let baseColors: [CGColor] = [
                UIColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1.0).cgColor,
                UIColor(red: 0.055, green: 0.06, blue: 0.075, alpha: 1.0).cgColor,
                UIColor(red: 0.032, green: 0.035, blue: 0.045, alpha: 1.0).cgColor,
                UIColor(red: 0.075, green: 0.082, blue: 0.10, alpha: 1.0).cgColor
            ]
            let baseLocations: [CGFloat] = [0.0, 0.58, 0.94, 1.0]
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: baseColors as CFArray, locations: baseLocations) {
                ctx.drawRadialGradient(
                    gradient,
                    startCenter: center,
                    startRadius: 0,
                    endCenter: center,
                    endRadius: radius,
                    options: [.drawsAfterEndLocation]
                )
            }

            // 3. 死蜡区 (Dead Wax: 0.578R .. 0.635R) 略平滑深镜面带
            let deadWaxInner = radius * 0.578
            let deadWaxOuter = radius * 0.635
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.045).cgColor)
            ctx.setLineWidth(deadWaxOuter - deadWaxInner)
            ctx.addArc(center: center, radius: (deadWaxInner + deadWaxOuter) * 0.5, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()

            // 死蜡区退槽细纹 (Run-out spiral cue)
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.075).cgColor)
            ctx.setLineWidth(0.9)
            ctx.addArc(center: center, radius: radius * 0.606, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()

            // 4. 60 条模拟波形调制疏密微沟槽 (0.638R .. 0.960R)，精确留白 3 条音轨间隔带
            let grooveCount = 60
            let minNorm: CGFloat = 0.638
            let maxNorm: CGFloat = 0.960
            let trackGaps: [CGFloat] = [0.878, 0.782, 0.696]
            let gapHalfWidth: CGFloat = 0.0095

            for i in 0 ..< grooveCount {
                let frac = CGFloat(i) / CGFloat(max(grooveCount - 1, 1))
                let normR = minNorm + (maxNorm - minNorm) * frac
                if trackGaps.contains(where: { abs(normR - $0) < gapHalfWidth }) {
                    continue
                }
                let r = radius * normR
                // 用低频正弦模拟音频动态响度变化带来的微反光差异
                let modulation = 0.5 + 0.5 * sin(Double(i) * 0.93 + 0.4 * cos(Double(i) * 0.37))
                let highlightAlpha = CGFloat(0.035 + 0.060 * modulation)
                let shadowAlpha = CGFloat(0.24 + 0.16 * (1.0 - modulation))

                ctx.setStrokeColor(UIColor(white: 1.0, alpha: highlightAlpha).cgColor)
                ctx.setLineWidth(0.95)
                ctx.addArc(center: center, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
                ctx.strokePath()

                ctx.setStrokeColor(UIColor(white: 0.0, alpha: shadowAlpha).cgColor)
                ctx.setLineWidth(0.75)
                ctx.addArc(center: center, radius: r + 1.0, startAngle: 0, endAngle: .pi * 2, clockwise: false)
                ctx.strokePath()
            }

            // 5. 3 条音轨间隔带（低反光深槽）
            for gap in trackGaps {
                let r = radius * gap
                ctx.setStrokeColor(UIColor(white: 0.0, alpha: 0.52).cgColor)
                ctx.setLineWidth(radius * gapHalfWidth * 1.45)
                ctx.addArc(center: center, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
                ctx.strokePath()

                ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.055).cgColor)
                ctx.setLineWidth(0.8)
                ctx.addArc(center: center, radius: r + radius * gapHalfWidth * 0.72, startAngle: 0, endAngle: .pi * 2, clockwise: false)
                ctx.strokePath()
            }

            // 6. 外缘防滑倒角阶梯 (Lead-in bevel: 0.968R .. 0.996R)
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.15).cgColor)
            ctx.setLineWidth(2.2)
            ctx.addArc(center: center, radius: radius * 0.985, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()

            ctx.setStrokeColor(UIColor(white: 0.0, alpha: 0.65).cgColor)
            ctx.setLineWidth(2.6)
            ctx.addArc(center: center, radius: radius * 0.968, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()

            // 7. 纸标外缘凹槽压痕 (0.56R)
            let labelOuterR = radius * 0.568
            ctx.setStrokeColor(UIColor(white: 0.0, alpha: 0.72).cgColor)
            ctx.setLineWidth(3.0)
            ctx.addArc(center: center, radius: labelOuterR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()

            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.14).cgColor)
            ctx.setLineWidth(1.2)
            ctx.addArc(center: center, radius: labelOuterR + 1.8, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()

            ctx.restoreGState()
        }
    }
}

// MARK: - MasterVinylTurntableView (SL-1200 22.8° S-Arm Precision Turntable)

/// 旗舰级精密黑胶唱机舞台组件：
/// - 响应基准盘径 `304pt`（基础比例画布 `356 × 376`，居中自适应各屏）；
/// - 离屏预烘焙微沟槽/3 音轨间隔/死蜡区纹理，仅靠 GPU 矩阵旋转 60/120fps 驱动；
/// - 静止各向异性蝴蝶结 (Anisotropic Bow-Tie) 双瓣折光 + 中心拉丝主轴销钉；
/// - 正超距切线 `22.8°` SL-1200 S 型拉丝钛合金唱臂 + 机加工镂空唱头壳 + 高度联动双层羽化阴影；
/// - 支持播放/暂停平滑落针抬臂（带微震动反馈）、点击切换歌词、长按 1000P 封面预览及左右轻扫抬臂切歌。
public struct MasterVinylTurntableView: View {
    public let coverUrl: String
    public let songId: String
    public let accentColor: Color
    public let isPlaying: Bool
    public let isBuffering: Bool
    public let playbackProgress: Double
    public let baseDiscDiameter: CGFloat
    public let canSwipeSwitch: Bool
    public let onTapStage: () -> Void
    public let onLongPressArtwork: () -> Void
    public let onPrevious: () -> Void
    public let onNext: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var rotationDriver = TurntableRotationDriver()
    @State private var isRotationLoopActive: Bool = false
    @State private var tonearmEngaged: Double = 0.0 // 0 = 抬起停靠, 1 = 落针寻轨
    @State private var swipeOffsetX: CGFloat = 0
    @State private var isSwipeDragging: Bool = false
    @State private var swipeThresholdCrossed: Bool = false

    // Android v1.6.1 精密 SL-1200 几何比例常量（逻辑基准 356 × 376, 盘径 304, 盘心 (169, 210)）
    private let baseCanvasW: CGFloat = 356
    private let baseCanvasH: CGFloat = 376
    private let baseDiscD: CGFloat = 304
    private let coverDiameterRatio: CGFloat = 0.56
    private let baseDiscCenterX: CGFloat = 169
    private let baseDiscCenterY: CGFloat = 210

    // 唱臂几何参数
    private let pivotRelX: CGFloat = 0.84
    private let pivotRelY: CGFloat = -1.06
    private let effectiveLenRel: CGFloat = 1.448
    private let headshellOffsetDeg: Double = 22.8
    private let pausedRadiusRel: CGFloat = 1.155
    private let playOuterRadiusRel: CGFloat = 0.89
    private let playInnerRadiusRel: CGFloat = 0.68

    public init(
        coverUrl: String,
        songId: String,
        accentColor: Color,
        isPlaying: Bool,
        isBuffering: Bool,
        playbackProgress: Double,
        baseDiscDiameter: CGFloat = 304,
        canSwipeSwitch: Bool = true,
        onTapStage: @escaping () -> Void = {},
        onLongPressArtwork: @escaping () -> Void = {},
        onPrevious: @escaping () -> Void = {},
        onNext: @escaping () -> Void = {}
    ) {
        self.coverUrl = coverUrl
        self.songId = songId
        self.accentColor = accentColor
        self.isPlaying = isPlaying
        self.isBuffering = isBuffering
        self.playbackProgress = playbackProgress
        self.baseDiscDiameter = baseDiscDiameter
        self.canSwipeSwitch = canSwipeSwitch
        self.onTapStage = onTapStage
        self.onLongPressArtwork = onLongPressArtwork
        self.onPrevious = onPrevious
        self.onNext = onNext
    }

    private var shouldDropTonearm: Bool {
        isPlaying && !isBuffering && !isSwipeDragging
    }

    private var shouldSpinDisc: Bool {
        isPlaying && !isBuffering && !isSwipeDragging && scenePhase == .active && !reduceMotion
    }

    public var body: some View {
        let scale = max(baseDiscDiameter / baseDiscD, 0.52)
        let canvasW = baseCanvasW * scale
        let canvasH = baseCanvasH * scale
        let discD = baseDiscD * scale
        let discR = discD * 0.5
        let discCenter = CGPoint(x: baseDiscCenterX * scale, y: baseDiscCenterY * scale)
        let coverD = discD * coverDiameterRatio
        let shouldTick = !reduceMotion && scenePhase == .active && (shouldSpinDisc || isRotationLoopActive)

        ZStack(alignment: .topLeading) {
            // L0: 氛围柔光 + 偏右下悬浮深影 + 紧致暗阳极铝托盘底缘 (1.022R)
            platterHaloAndBase(discCenter: discCenter, discR: discR, scale: scale)

            // L1: 旋转黑胶实体（离屏烘焙纹理 + 56% 中心圆标封面）
            TimelineView(.animation(paused: !shouldTick)) { timeline in
                let angleDeg = rotationDriver.advance(at: timeline.date, targetSpinning: shouldSpinDisc)
                ZStack {
                    Image(uiImage: VinylDiscTextureBaker.shared.discTexture())
                        .resizable()
                        .interpolation(.high)
                        .frame(width: discD, height: discD)

                    // 中心 56% 专辑纸标封面 + 柔和凹槽暗角（无生硬白圈外描边）
                    PlayerArtworkImage(
                        urlString: coverUrl,
                        sizeToken: "480",
                        accentColor: accentColor,
                        placeholderSymbolSize: max(22, coverD * 0.24)
                    )
                    .frame(width: coverD, height: coverD)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .fill(
                                RadialGradient(
                                    gradient: Gradient(stops: [
                                        .init(color: .clear, location: 0.78),
                                        .init(color: Color.black.opacity(0.16), location: 0.92),
                                        .init(color: Color.black.opacity(0.46), location: 0.975),
                                        .init(color: Color.black.opacity(0.64), location: 1.00)
                                    ]),
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: coverD * 0.5
                                )
                            )
                            .allowsHitTesting(false)
                    )
                }
                .frame(width: discD, height: discD)
                .rotationEffect(.degrees(angleDeg))
                .offset(x: swipeOffsetX)
                .opacity(max(0.45, 1.0 - abs(Double(swipeOffsetX)) / Double(max(discD * 0.9, 1))))
                .position(discCenter)
            }

            // L2: 静止各向异性蝴蝶结高光 + 菲涅尔外缘光环 + 中心不锈钢主轴
            stationaryOpticalSpecularLayer(discCenter: discCenter, discR: discR, scale: scale)
                .offset(x: swipeOffsetX)
                .allowsHitTesting(false)

            // L3 & L4: SL-1200 正超距 22.8° 精密 S 型拉丝钛合金唱臂 + 高度联动双层投影
            PrecisionTonearmCanvas(
                canvasSize: CGSize(width: canvasW, height: canvasH),
                discCenter: discCenter,
                discRadius: discR,
                engaged: tonearmEngaged,
                trackProgress: min(max(playbackProgress, 0), 1),
                accentColor: accentColor,
                pivotRelX: pivotRelX,
                pivotRelY: pivotRelY,
                effectiveLenRel: effectiveLenRel,
                headshellOffsetDeg: headshellOffsetDeg,
                pausedRadiusRel: pausedRadiusRel,
                playOuterRadiusRel: playOuterRadiusRel,
                playInnerRadiusRel: playInnerRadiusRel
            )
            .allowsHitTesting(false)
        }
        .frame(width: canvasW, height: canvasH)
        .contentShape(Rectangle())
        .onTapGesture {
            BreezeHaptics.selection()
            onTapStage()
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            BreezeHaptics.mediumImpact(intensity: 0.72)
            onLongPressArtwork()
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 22, coordinateSpace: .local)
                .onChanged { value in
                    guard canSwipeSwitch else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard abs(dx) > abs(dy) * 1.35 else { return }
                    if !isSwipeDragging {
                        isSwipeDragging = true
                        animateTonearm(engaged: false)
                    }
                    swipeOffsetX = CGFloat(tanh(Double(dx) / 140.0)) * (discR * 0.46)
                    let crossed = abs(dx) >= 72
                    if crossed != swipeThresholdCrossed {
                        swipeThresholdCrossed = crossed
                        if crossed {
                            BreezeHaptics.selection()
                        }
                    }
                }
                .onEnded { value in
                    let dx = value.translation.width
                    let triggerPrev = canSwipeSwitch && isSwipeDragging && dx >= 72
                    let triggerNext = canSwipeSwitch && isSwipeDragging && dx <= -72
                    isSwipeDragging = false
                    swipeThresholdCrossed = false
                    withAnimation(BreezeMotion.resolved(BreezeMotion.gentleBounce, reducedMotion: reduceMotion)) {
                        swipeOffsetX = 0
                    }
                    if triggerPrev {
                        BreezeHaptics.lightImpact(intensity: 0.78)
                        onPrevious()
                    } else if triggerNext {
                        BreezeHaptics.lightImpact(intensity: 0.78)
                        onNext()
                    }
                    animateTonearm(engaged: shouldDropTonearm)
                }
        )
        .onAppear {
            tonearmEngaged = shouldDropTonearm ? 1.0 : 0.0
            isRotationLoopActive = shouldSpinDisc
        }
        .onChange(of: shouldDropTonearm) { _, engaged in
            animateTonearm(engaged: engaged)
        }
        .onChange(of: shouldSpinDisc) { _, spinning in
            rotationDriver.resetClock()
            if spinning {
                isRotationLoopActive = true
            } else {
                Task {
                    try? await Task.sleep(nanoseconds: 520_000_000)
                    if !shouldSpinDisc {
                        isRotationLoopActive = false
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("黑胶唱片封面，轻点切换歌词，长按查看高清封面，左右轻扫切换曲目")
    }

    private func animateTonearm(engaged: Bool) {
        let anim = engaged ? BreezeMotion.vinylTonearmDrop : BreezeMotion.vinylTonearmLift
        withAnimation(BreezeMotion.resolved(anim, reducedMotion: reduceMotion)) {
            tonearmEngaged = engaged ? 1.0 : 0.0
        }
        BreezeHaptics.vinylTonearmClick()
    }

    private func platterHaloAndBase(discCenter: CGPoint, discR: CGFloat, scale: CGFloat) -> some View {
        ZStack {
            // 1. 唱片底面柔和氛围背光
            Circle()
                .fill(
                    RadialGradient(
                        gradient: Gradient(stops: [
                            .init(color: accentColor.opacity(isPlaying ? 0.26 : 0.14), location: 0.00),
                            .init(color: accentColor.opacity(isPlaying ? 0.11 : 0.06), location: 0.74),
                            .init(color: Color.black.opacity(0.28), location: 0.90),
                            .init(color: Color.clear, location: 1.00)
                        ]),
                        center: .center,
                        startRadius: 0,
                        endRadius: discR * 1.18
                    )
                )
                .frame(width: discR * 2.36, height: discR * 2.36)
                .position(discCenter)
                .animation(.easeInOut(duration: 0.45), value: isPlaying)

            // 2. 偏右下定向悬浮深影 + 精工暗阳极铝托盘底缘 (1.022R，紧致无频闪白点)
            Canvas { context, _ in
                let shadowCenter = CGPoint(x: discCenter.x + 4.0 * scale, y: discCenter.y + 11.0 * scale)
                let shadowR = discR * 1.12
                let shadowRect = CGRect(
                    x: shadowCenter.x - shadowR,
                    y: shadowCenter.y - shadowR,
                    width: shadowR * 2.0,
                    height: shadowR * 2.0
                )
                context.fill(
                    Path(ellipseIn: shadowRect),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: Color(rgbHex: 0x040508, alpha: 0.74), location: 0.00),
                            .init(color: Color(rgbHex: 0x040508, alpha: 0.48), location: 0.78),
                            .init(color: Color(rgbHex: 0x040508, alpha: 0.14), location: 0.94),
                            .init(color: Color.clear, location: 1.00)
                        ]),
                        center: shadowCenter,
                        startRadius: 0,
                        endRadius: shadowR
                    )
                )

                let platterR = discR * 1.022
                let platterRect = CGRect(
                    x: discCenter.x - platterR,
                    y: discCenter.y - platterR,
                    width: platterR * 2.0,
                    height: platterR * 2.0
                )
                context.fill(
                    Path(ellipseIn: platterRect),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: Color(rgbHex: 0x090B10, alpha: 0.78), location: 0.93),
                            .init(color: Color(rgbHex: 0x1A1E28, alpha: 0.72), location: 0.985),
                            .init(color: Color(rgbHex: 0x0D1016, alpha: 0.60), location: 1.00)
                        ]),
                        center: discCenter,
                        startRadius: 0,
                        endRadius: platterR
                    )
                )

                // 精工暗阳极铝外缘定向扫光倒角 (0.06..0.22 柔和受光，左上 225° 金属捕光)
                context.stroke(
                    Path(ellipseIn: platterRect),
                    with: .conicGradient(
                        Gradient(stops: [
                            .init(color: Color.white.opacity(0.06), location: 0.00),
                            .init(color: Color.black.opacity(0.48), location: 0.16),
                            .init(color: Color.white.opacity(0.08), location: 0.45),
                            .init(color: Color(rgbHex: 0xEAF1FC, alpha: 0.22), location: 0.625),
                            .init(color: Color.white.opacity(0.09), location: 0.82),
                            .init(color: Color.white.opacity(0.06), location: 1.00)
                        ]),
                        center: discCenter,
                        angle: .zero
                    ),
                    style: StrokeStyle(lineWidth: 1.0 * scale)
                )
            }
        }
    }

    private func stationaryOpticalSpecularLayer(discCenter: CGPoint, discR: CGFloat, scale: CGFloat) -> some View {
        Canvas { context, _ in
            let discRect = CGRect(x: discCenter.x - discR, y: discCenter.y - discR, width: discR * 2, height: discR * 2)

            // 静止各向异性蝴蝶结 (Anisotropic Bow-Tie) 折光扇面
            var specularContext = context
            specularContext.clip(to: Path(ellipseIn: discRect))

            let ringInner = discR * 0.568
            let ringOuter = discR * 0.985
            var ringPath = Path()
            ringPath.addEllipse(in: CGRect(x: discCenter.x - ringOuter, y: discCenter.y - ringOuter, width: ringOuter * 2, height: ringOuter * 2))
            ringPath.addEllipse(in: CGRect(x: discCenter.x - ringInner, y: discCenter.y - ringInner, width: ringInner * 2, height: ringInner * 2))

            specularContext.clip(to: ringPath, style: FillStyle(eoFill: true))
            specularContext.fill(
                Path(ellipseIn: discRect),
                with: .conicGradient(
                    Gradient(stops: [
                        .init(color: Color.white.opacity(0.00), location: 0.00),
                        .init(color: Color.white.opacity(0.03), location: 0.08),
                        .init(color: Color.white.opacity(0.19), location: 0.15),
                        .init(color: accentColor.opacity(0.12), location: 0.20),
                        .init(color: Color.white.opacity(0.02), location: 0.28),
                        .init(color: Color.white.opacity(0.00), location: 0.42),
                        .init(color: Color.white.opacity(0.03), location: 0.56),
                        .init(color: Color.white.opacity(0.17), location: 0.65),
                        .init(color: accentColor.opacity(0.10), location: 0.70),
                        .init(color: Color.white.opacity(0.02), location: 0.78),
                        .init(color: Color.white.opacity(0.00), location: 1.00)
                    ]),
                    center: discCenter,
                    angle: .degrees(-32)
                )
            )

            // 外缘倒角菲涅尔捕光弧（左上 225° 柔和银白轮廓，暗背景下边界克制锐利）
            context.stroke(
                Path(ellipseIn: discRect.insetBy(dx: 0.7 * scale, dy: 0.7 * scale)),
                with: .conicGradient(
                    Gradient(stops: [
                        .init(color: Color.white.opacity(0.06), location: 0.00),
                        .init(color: Color.black.opacity(0.45), location: 0.125),
                        .init(color: Color.white.opacity(0.08), location: 0.38),
                        .init(color: Color(rgbHex: 0xF2F7FF, alpha: 0.26), location: 0.615),
                        .init(color: Color.white.opacity(0.10), location: 0.78),
                        .init(color: Color.white.opacity(0.06), location: 1.00)
                    ]),
                    center: discCenter,
                    angle: .zero
                ),
                style: StrokeStyle(lineWidth: 1.2 * scale)
            )

            // 中心精密不锈钢主轴与底座垫圈
            let collarR = 11.5 * scale
            let collarRect = CGRect(x: discCenter.x - collarR, y: discCenter.y - collarR, width: collarR * 2, height: collarR * 2)
            context.fill(Path(ellipseIn: collarRect), with: .color(Color(rgbHex: 0x0B0E15, alpha: 0.88)))
            context.stroke(Path(ellipseIn: collarRect), with: .color(Color.white.opacity(0.24)), lineWidth: 0.9 * scale)

            let spindleR = 5.4 * scale
            let spindleRect = CGRect(x: discCenter.x - spindleR, y: discCenter.y - spindleR, width: spindleR * 2, height: spindleR * 2)
            context.fill(
                Path(ellipseIn: spindleRect),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(rgbHex: 0xF8FAFC),
                        Color(rgbHex: 0x94A3B8),
                        Color(rgbHex: 0x334155)
                    ]),
                    center: CGPoint(x: discCenter.x - 1.5 * scale, y: discCenter.y - 1.5 * scale),
                    startRadius: 0,
                    endRadius: spindleR * 1.2
                )
            )
        }
    }
}

/// 精密黑胶唱机 33⅓ RPM C1 物理转速驱动器（约 18°/s，平滑启转 520ms，平滑滑行 450ms）。
private final class TurntableRotationDriver {
    private var angleDeg: Double = 0
    private var velocityDegPerSec: Double = 0
    private var lastFrame: Date?

    private let targetSpeedDegPerSec: Double = 18.0
    private let rampUpSec: Double = 0.52
    private let coastDownSec: Double = 0.45

    func resetClock() {
        lastFrame = nil
    }

    func advance(at now: Date, targetSpinning: Bool) -> Double {
        let dt: Double
        if let last = lastFrame {
            dt = min(max(now.timeIntervalSince(last), 0), 0.08)
        } else {
            dt = 0
        }
        lastFrame = now
        guard dt > 0 else { return angleDeg }

        if targetSpinning {
            let accel = targetSpeedDegPerSec / rampUpSec
            let nextV = min(targetSpeedDegPerSec, velocityDegPerSec + accel * dt)
            angleDeg += 0.5 * (velocityDegPerSec + nextV) * dt
            velocityDegPerSec = nextV
        } else if velocityDegPerSec > 0.02 {
            let decel = targetSpeedDegPerSec / coastDownSec
            let nextV = max(0, velocityDegPerSec - decel * dt)
            angleDeg += 0.5 * (velocityDegPerSec + nextV) * dt
            velocityDegPerSec = nextV
        } else {
            velocityDegPerSec = 0
        }
        if angleDeg >= 3600 {
            angleDeg = angleDeg.truncatingRemainder(dividingBy: 360.0)
        }
        return angleDeg
    }
}

// MARK: - PrecisionTonearmCanvas (SL-1200 22.8° Brushed Titanium S-Arm with Height-Coupled Shadow)

private struct PrecisionTonearmCanvas: View, Animatable {
    let canvasSize: CGSize
    let discCenter: CGPoint
    let discRadius: CGFloat
    var engaged: Double
    let trackProgress: Double
    let accentColor: Color

    let pivotRelX: CGFloat
    let pivotRelY: CGFloat
    let effectiveLenRel: CGFloat
    let headshellOffsetDeg: Double
    let pausedRadiusRel: CGFloat
    let playOuterRadiusRel: CGFloat
    let playInnerRadiusRel: CGFloat

    var animatableData: Double {
        get { engaged }
        set { engaged = newValue }
    }

    var body: some View {
        Canvas { context, _ in
            let scale = discRadius / 152.0
            let pivot = CGPoint(
                x: discCenter.x + discRadius * pivotRelX,
                y: discCenter.y + discRadius * pivotRelY
            )
            let effLen = discRadius * effectiveLenRel

            // 1. 余弦定理精确求算停靠角与当前曲目播放轨角
            let pausedAngle = solveTonearmAngle(
                pivot: pivot,
                discCenter: discCenter,
                effectiveLength: effLen,
                targetRadius: discRadius * pausedRadiusRel
            )
            let playTargetRadius = discRadius * (
                playOuterRadiusRel - (playOuterRadiusRel - playInnerRadiusRel) * CGFloat(trackProgress)
            )
            let playingAngle = solveTonearmAngle(
                pivot: pivot,
                discCenter: discCenter,
                effectiveLength: effLen,
                targetRadius: playTargetRadius
            )

            let clampedEngaged = min(max(engaged, 0), 1)
            let currentAngle = pausedAngle + (playingAngle - pausedAngle) * clampedEngaged

            // 唱臂抬升高度因子（0 = 稳落黑胶, 1 = 抬臂离盘），驱动高度联动投影偏移与羽化半径
            let liftHeight = 1.0 - clampedEngaged

            // 2. 停靠托架 (Arm Rest Cradle，锚定在停靠曲线 t = 0.54 处)
            drawArmRestCradle(
                context: &context,
                pivot: pivot,
                pausedAngle: pausedAngle,
                effLen: effLen,
                scale: scale
            )

            // 3. 构造局部坐标系 S 弯臂与唱头壳路径
            let sArmLocal = buildSArmPath(effectiveLength: effLen, scale: scale)

            // 4. 高度联动双层羽化阴影（先绘接触阴影 + 抬升扩散软阴影）
            context.drawLayer { shadowLayer in
                let shadowDx = (3.5 + liftHeight * 9.5) * scale
                let shadowDy = (5.0 + liftHeight * 12.0) * scale
                let blurR = (3.2 + liftHeight * 7.8) * scale
                let shadowAlpha = 0.44 - liftHeight * 0.14

                shadowLayer.addFilter(.shadow(
                    color: Color.black.opacity(shadowAlpha),
                    radius: blurR,
                    x: shadowDx,
                    y: shadowDy
                ))

                shadowLayer.translateBy(x: pivot.x, y: pivot.y)
                shadowLayer.rotate(by: .radians(currentAngle))
                shadowLayer.stroke(
                    sArmLocal,
                    with: .color(Color(rgbHex: 0x11151E)),
                    style: StrokeStyle(lineWidth: 6.2 * scale, lineCap: .round, lineJoin: .round)
                )
                drawHeadshellBody(
                    context: &shadowLayer,
                    effLen: effLen,
                    scale: scale,
                    headshellOffsetRad: headshellOffsetDeg * .pi / 180.0,
                    isShadowPass: true,
                    accent: accentColor,
                    engaged: clampedEngaged
                )
            }

            // 5. 精密双轴承云台底座与抗滑调节旋钮
            drawGimbalBase(context: &context, pivot: pivot, scale: scale)

            // 6. 旋转臂身：平衡配重块 + 拉丝钛合金 S 型臂管 + 22.8° 机加工唱头壳 + 蓝宝石针尖微光
            var armContext = context
            armContext.translateBy(x: pivot.x, y: pivot.y)
            armContext.rotate(by: .radians(currentAngle))

            // 6a. 后端延长杆与金属配重块
            let rearLen = 34.0 * scale
            var rearRod = Path()
            rearRod.move(to: CGPoint(x: 0, y: 0))
            rearRod.addLine(to: CGPoint(x: -rearLen, y: 0))
            armContext.stroke(
                rearRod,
                with: .linearGradient(
                    Gradient(colors: [Color(rgbHex: 0x94A3B8), Color(rgbHex: 0x475569)]),
                    startPoint: CGPoint(x: 0, y: -3 * scale),
                    endPoint: CGPoint(x: 0, y: 3 * scale)
                ),
                style: StrokeStyle(lineWidth: 5.5 * scale, lineCap: .round)
            )

            let cwRect = CGRect(x: -rearLen + 4 * scale, y: -9.5 * scale, width: 20 * scale, height: 19 * scale)
            armContext.fill(
                Path(roundedRect: cwRect, cornerRadius: 3.5 * scale),
                with: .linearGradient(
                    Gradient(colors: [
                        Color(rgbHex: 0xCBD5E1),
                        Color(rgbHex: 0x64748B),
                        Color(rgbHex: 0x1E293B),
                        Color(rgbHex: 0x94A3B8)
                    ]),
                    startPoint: CGPoint(x: cwRect.midX, y: cwRect.minY),
                    endPoint: CGPoint(x: cwRect.midX, y: cwRect.maxY)
                )
            )
            // 配重刻度环
            let dialRect = CGRect(x: cwRect.maxX - 5.5 * scale, y: -8.8 * scale, width: 4.5 * scale, height: 17.6 * scale)
            armContext.fill(Path(roundedRect: dialRect, cornerRadius: 1.5 * scale), with: .color(Color(rgbHex: 0x0F172A)))
            armContext.stroke(Path(roundedRect: cwRect, cornerRadius: 3.5 * scale), with: .color(Color.white.opacity(0.28)), lineWidth: 0.7 * scale)

            // 6b. 拉丝钛合金 S 臂主金属管（暗边 + 中金属 + 亮高光三层立体叠加）
            armContext.stroke(
                sArmLocal,
                with: .color(Color(rgbHex: 0x1E293B)),
                style: StrokeStyle(lineWidth: 7.4 * scale, lineCap: .round, lineJoin: .round)
            )
            armContext.stroke(
                sArmLocal,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(rgbHex: 0xE2E8F0),
                        Color(rgbHex: 0x94A3B8),
                        Color(rgbHex: 0xCBD5E1),
                        Color(rgbHex: 0x64748B)
                    ]),
                    startPoint: CGPoint(x: 0, y: -14 * scale),
                    endPoint: CGPoint(x: effLen, y: 18 * scale)
                ),
                style: StrokeStyle(lineWidth: 5.8 * scale, lineCap: .round, lineJoin: .round)
            )
            armContext.stroke(
                sArmLocal,
                with: .color(Color.white.opacity(0.68)),
                style: StrokeStyle(lineWidth: 1.45 * scale, lineCap: .round, lineJoin: .round)
            )

            // 6c. 机加工镂空唱头壳 + 手指提柄 + 蓝宝石针尖状态微光
            drawHeadshellBody(
                context: &armContext,
                effLen: effLen,
                scale: scale,
                headshellOffsetRad: headshellOffsetDeg * .pi / 180.0,
                isShadowPass: false,
                accent: accentColor,
                engaged: clampedEngaged
            )

            // 7. 云台顶盖锁紧螺母（覆盖在旋转臂中心上方）
            let capR = 9.2 * scale
            let capRect = CGRect(x: pivot.x - capR, y: pivot.y - capR, width: capR * 2, height: capR * 2)
            context.fill(
                Path(ellipseIn: capRect),
                with: .radialGradient(
                    Gradient(colors: [Color(rgbHex: 0xF1F5F9), Color(rgbHex: 0x64748B), Color(rgbHex: 0x1E293B)]),
                    center: CGPoint(x: pivot.x - 2.2 * scale, y: pivot.y - 2.2 * scale),
                    startRadius: 0,
                    endRadius: capR * 1.15
                )
            )
            context.stroke(Path(ellipseIn: capRect), with: .color(Color.white.opacity(0.35)), lineWidth: 0.8 * scale)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    /// 用余弦定理精确求算唱臂从支点 `pivot` 出发、臂长 `effectiveLength` 令针尖落于距盘心 `targetRadius` 处的弧度角。
    private func solveTonearmAngle(
        pivot: CGPoint,
        discCenter: CGPoint,
        effectiveLength: CGFloat,
        targetRadius: CGFloat
    ) -> Double {
        let dx = Double(discCenter.x - pivot.x)
        let dy = Double(discCenter.y - pivot.y)
        let dist = max(hypot(dx, dy), 1.0)
        let baseAngle = atan2(dy, dx)
        let l = Double(effectiveLength)
        let r = Double(targetRadius)
        let cosAlpha = min(max((dist * dist + l * l - r * r) / (2.0 * dist * l), -1.0), 1.0)
        // 顺时针偏转，使针尖位于唱片右下方切线区间
        return baseAngle - acos(cosAlpha)
    }

    private func buildSArmPath(effectiveLength: CGFloat, scale: CGFloat) -> Path {
        let p0 = CGPoint(x: 0, y: 0)
        let p1 = CGPoint(x: effectiveLength * 0.34, y: -14.0 * scale)
        let p2 = CGPoint(x: effectiveLength * 0.72, y: 22.0 * scale)
        let p3 = CGPoint(x: effectiveLength * 0.86, y: 2.0 * scale)
        var path = Path()
        path.move(to: p0)
        path.addCurve(to: p3, control1: p1, control2: p2)
        return path
    }

    private func evaluateSArmPoint(t: CGFloat, effectiveLength: CGFloat, scale: CGFloat) -> CGPoint {
        let p0 = CGPoint(x: 0, y: 0)
        let p1 = CGPoint(x: effectiveLength * 0.34, y: -14.0 * scale)
        let p2 = CGPoint(x: effectiveLength * 0.72, y: 22.0 * scale)
        let p3 = CGPoint(x: effectiveLength * 0.86, y: 2.0 * scale)
        let u = 1.0 - t
        let x = u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x
        let y = u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y
        return CGPoint(x: x, y: y)
    }

    private func drawGimbalBase(context: inout GraphicsContext, pivot: CGPoint, scale: CGFloat) {
        let outerR = 26.5 * scale
        let outerRect = CGRect(x: pivot.x - outerR, y: pivot.y - outerR, width: outerR * 2, height: outerR * 2)

        context.drawLayer { baseLayer in
            baseLayer.addFilter(.shadow(color: Color.black.opacity(0.45), radius: 9 * scale, x: 0, y: 6 * scale))
            baseLayer.fill(
                Path(ellipseIn: outerRect),
                with: .radialGradient(
                    Gradient(colors: [Color(rgbHex: 0x334155), Color(rgbHex: 0x1E293B), Color(rgbHex: 0x0F172A)]),
                    center: CGPoint(x: pivot.x - 5 * scale, y: pivot.y - 5 * scale),
                    startRadius: 2 * scale,
                    endRadius: outerR
                )
            )
        }
        context.stroke(Path(ellipseIn: outerRect), with: .color(Color.white.opacity(0.24)), lineWidth: 1.0 * scale)

        // 内圈双轴承云台环
        let innerR = 17.5 * scale
        let innerRect = CGRect(x: pivot.x - innerR, y: pivot.y - innerR, width: innerR * 2, height: innerR * 2)
        context.fill(
            Path(ellipseIn: innerRect),
            with: .linearGradient(
                Gradient(colors: [Color(rgbHex: 0xCBD5E1), Color(rgbHex: 0x475569)]),
                startPoint: CGPoint(x: innerRect.minX, y: innerRect.minY),
                endPoint: CGPoint(x: innerRect.maxX, y: innerRect.maxY)
            )
        )
        context.stroke(Path(ellipseIn: innerRect), with: .color(Color.black.opacity(0.5)), lineWidth: 1.2 * scale)

        // 抗滑调节小旋钮 (Anti-Skate Dial)
        let dialCenter = CGPoint(x: pivot.x + 22 * scale, y: pivot.y + 15 * scale)
        let dialR = 6.2 * scale
        let dialRect = CGRect(x: dialCenter.x - dialR, y: dialCenter.y - dialR, width: dialR * 2, height: dialR * 2)
        context.fill(Path(ellipseIn: dialRect), with: .color(Color(rgbHex: 0x1E293B)))
        context.stroke(Path(ellipseIn: dialRect), with: .color(Color.white.opacity(0.30)), lineWidth: 0.8 * scale)
    }

    private func drawArmRestCradle(
        context: inout GraphicsContext,
        pivot: CGPoint,
        pausedAngle: Double,
        effLen: CGFloat,
        scale: CGFloat
    ) {
        let localPt = evaluateSArmPoint(t: 0.54, effectiveLength: effLen, scale: scale)
        let cosA = cos(pausedAngle)
        let sinA = sin(pausedAngle)
        let worldPt = CGPoint(
            x: pivot.x + localPt.x * cosA - localPt.y * sinA,
            y: pivot.y + localPt.x * sinA + localPt.y * cosA
        )

        let cradleR = 6.5 * scale
        let cradleRect = CGRect(x: worldPt.x - cradleR, y: worldPt.y - cradleR, width: cradleR * 2, height: cradleR * 2)
        context.fill(Path(ellipseIn: cradleRect), with: .color(Color(rgbHex: 0x111520, alpha: 0.90)))
        context.stroke(Path(ellipseIn: cradleRect), with: .color(Color.white.opacity(0.24)), lineWidth: 1.0 * scale)
    }

    private func drawHeadshellBody(
        context: inout GraphicsContext,
        effLen: CGFloat,
        scale: CGFloat,
        headshellOffsetRad: Double,
        isShadowPass: Bool,
        accent: Color,
        engaged: Double
    ) {
        let neckPoint = CGPoint(x: effLen * 0.86, y: 2.0 * scale)
        var headContext = context
        headContext.translateBy(x: neckPoint.x, y: neckPoint.y)
        headContext.rotate(by: .radians(headshellOffsetRad))

        // 锁紧套环 (SME Connector Collar)
        let collarRect = CGRect(x: -4 * scale, y: -4.5 * scale, width: 8 * scale, height: 9 * scale)
        headContext.fill(
            Path(roundedRect: collarRect, cornerRadius: 2 * scale),
            with: .color(isShadowPass ? Color.black : Color(rgbHex: 0x334155))
        )

        // 机加工梯形唱头壳主体
        let hsLen = effLen * 0.145 + 10 * scale
        let hsHalfW = 7.2 * scale
        var shellPath = Path()
        shellPath.move(to: CGPoint(x: 3 * scale, y: -hsHalfW * 0.72))
        shellPath.addLine(to: CGPoint(x: hsLen, y: -hsHalfW))
        shellPath.addLine(to: CGPoint(x: hsLen + 4 * scale, y: -hsHalfW * 0.65))
        shellPath.addLine(to: CGPoint(x: hsLen + 4 * scale, y: hsHalfW * 0.65))
        shellPath.addLine(to: CGPoint(x: hsLen, y: hsHalfW))
        shellPath.addLine(to: CGPoint(x: 3 * scale, y: hsHalfW * 0.72))
        shellPath.closeSubpath()

        if isShadowPass {
            headContext.fill(shellPath, with: .color(Color(rgbHex: 0x0B0F17)))
        } else {
            headContext.fill(
                shellPath,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(rgbHex: 0x3B4559),
                        Color(rgbHex: 0x1A212E),
                        Color(rgbHex: 0x0D121B)
                    ]),
                    startPoint: CGPoint(x: 0, y: -hsHalfW),
                    endPoint: CGPoint(x: hsLen, y: hsHalfW)
                )
            )
            headContext.stroke(shellPath, with: .color(Color.white.opacity(0.32)), lineWidth: 0.85 * scale)

            // 顶面 CNC 减重散热槽
            for slotIdx in 0 ..< 2 {
                let sx = (10.0 + CGFloat(slotIdx) * 9.0) * scale
                let slotRect = CGRect(x: sx, y: -2.2 * scale, width: 5.5 * scale, height: 4.4 * scale)
                headContext.fill(Path(roundedRect: slotRect, cornerRadius: 1.2 * scale), with: .color(Color.black.opacity(0.60)))
            }

            // 侧边铝合金手指提柄 (Finger Lift)
            var liftPath = Path()
            liftPath.move(to: CGPoint(x: hsLen * 0.62, y: -hsHalfW))
            liftPath.addQuadCurve(
                to: CGPoint(x: hsLen * 0.96, y: -hsHalfW - 10.5 * scale),
                control: CGPoint(x: hsLen * 0.70, y: -hsHalfW - 9.5 * scale)
            )
            headContext.stroke(
                liftPath,
                with: .color(Color(rgbHex: 0xCBD5E1)),
                style: StrokeStyle(lineWidth: 2.0 * scale, lineCap: .round)
            )

            // 唱针前端光学微标（落针接触黑胶槽时泛起微弱主题色光点）
            let ledCenter = CGPoint(x: hsLen + 0.5 * scale, y: 0)
            let ledR = 2.0 * scale
            let glowAlpha = 0.25 + 0.75 * engaged
            headContext.fill(
                Path(ellipseIn: CGRect(x: ledCenter.x - ledR * 2.2, y: ledCenter.y - ledR * 2.2, width: ledR * 4.4, height: ledR * 4.4)),
                with: .color(accent.opacity(0.35 * glowAlpha))
            )
            headContext.fill(
                Path(ellipseIn: CGRect(x: ledCenter.x - ledR, y: ledCenter.y - ledR, width: ledR * 2, height: ledR * 2)),
                with: .color(accent.opacity(0.95 * glowAlpha))
            )
        }
    }
}

// MARK: - PrismSquareCoverView (Rounded Square Artwork + Metal 4-Layer Prism Frame)

/// 2.5D 圆角方形高定专辑封面舞台：
/// - 多层环境色散柔晕 + Metal `.breezePrismBorder(...)` 4 层棱镜流光倒角框；
/// - C1 连续相速度引擎平滑启停（暂停停稳后 0 FPS）；
/// - 支持轻点进歌词、长按看 1000P 原图、左右轻扫切换上下首。
public struct PrismSquareCoverView: View {
    public let coverUrl: String
    public let accentPrimarySRGB: SRGBColor
    public let accentSecondarySRGB: SRGBColor
    public let isPlaying: Bool
    public let size: CGFloat
    public let cornerRadius: CGFloat
    public let canSwipeSwitch: Bool
    public let onTapStage: () -> Void
    public let onLongPressArtwork: () -> Void
    public let onPrevious: () -> Void
    public let onNext: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var phaseDriver = PrismPhaseDriver()
    @State private var isLoopActive: Bool = false
    @State private var swipeOffsetX: CGFloat = 0
    @State private var swipeCrossed: Bool = false

    public init(
        coverUrl: String,
        accentPrimarySRGB: SRGBColor,
        accentSecondarySRGB: SRGBColor,
        isPlaying: Bool,
        size: CGFloat = 292,
        cornerRadius: CGFloat = BreezeCornerRadius.coverSquare,
        canSwipeSwitch: Bool = true,
        onTapStage: @escaping () -> Void = {},
        onLongPressArtwork: @escaping () -> Void = {},
        onPrevious: @escaping () -> Void = {},
        onNext: @escaping () -> Void = {}
    ) {
        self.coverUrl = coverUrl
        self.accentPrimarySRGB = accentPrimarySRGB
        self.accentSecondarySRGB = accentSecondarySRGB
        self.isPlaying = isPlaying
        self.size = size
        self.cornerRadius = cornerRadius
        self.canSwipeSwitch = canSwipeSwitch
        self.onTapStage = onTapStage
        self.onLongPressArtwork = onLongPressArtwork
        self.onPrevious = onPrevious
        self.onNext = onNext
    }

    private var shouldTick: Bool {
        !reduceMotion && scenePhase == .active && (isPlaying || isLoopActive)
    }

    public var body: some View {
        TimelineView(.animation(paused: !shouldTick)) { timeline in
            let sample = phaseDriver.step(at: timeline.date, isPlaying: isPlaying && !reduceMotion)
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

            ZStack {
                // 1. 多通道环境色散柔晕光场
                let dispAmp = CGFloat(3.4 + 2.4 * sample.intensity)
                let cyanDx = CGFloat(Foundation.cos(sample.phase)) * dispAmp
                let cyanDy = CGFloat(Foundation.sin(sample.phase)) * dispAmp
                let magentaDx = CGFloat(Foundation.cos(sample.phase + 2.094)) * dispAmp
                let magentaDy = CGFloat(Foundation.sin(sample.phase + 2.094)) * dispAmp

                ZStack {
                    shape
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(rgbHex: 0x38BDF8).opacity(0.30),
                                    accentPrimarySRGB.withAlpha(0.38).swiftUIColor
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: size * 0.94, height: size * 0.94)
                        .offset(x: cyanDx, y: cyanDy + 12)

                    shape
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(rgbHex: 0xF472B6).opacity(0.24),
                                    accentSecondarySRGB.withAlpha(0.32).swiftUIColor
                                ],
                                startPoint: .bottomLeading,
                                endPoint: .topTrailing
                            )
                        )
                        .frame(width: size * 0.94, height: size * 0.94)
                        .offset(x: magentaDx, y: magentaDy + 14)
                }
                .blur(radius: 30)
                .opacity(0.46 + 0.32 * sample.intensity)
                .offset(x: swipeOffsetX)
                .allowsHitTesting(false)

                // 2. 经典 45° 旋转 4 层棱镜圆角流光方框（1:1 安卓 player-landscape.jpg 菱形角柔光探出）
                let prismFrameCanvasSide = size * 1.48
                Canvas { context, canvasSize in
                    let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
                    let prismCyan = Color(rgbHex: 0x38BDF8)
                    let prismPrimary = accentPrimarySRGB.swiftUIColor
                    let prismMagenta = Color(rgbHex: 0xF472B6)
                    let prismGold = Color(rgbHex: 0xFFD166)
                    let prismViolet = Color(rgbHex: 0xA78BFA)
                    let prismSecondary = accentSecondarySRGB.swiftUIColor

                    let sweepGradient = Gradient(stops: [
                        .init(color: prismCyan, location: 0.00),
                        .init(color: prismPrimary, location: 0.16),
                        .init(color: prismMagenta, location: 0.33),
                        .init(color: prismGold, location: 0.50),
                        .init(color: prismViolet, location: 0.66),
                        .init(color: prismSecondary, location: 0.83),
                        .init(color: Color.white.opacity(0.90), location: 0.92),
                        .init(color: prismCyan, location: 1.00)
                    ])

                    let baseSide = size * 0.90
                    let outsets: [CGFloat] = [2.2, 5.8, 9.8, 14.2]
                    let alphas: [Double] = [0.40, 0.24, 0.14, 0.08]
                    let strokeWidths: [CGFloat] = [4.4, 3.5, 2.6, 1.8]
                    let activityBoost = 0.74 + 0.26 * sample.intensity

                    for idx in 0 ..< 4 {
                        let outset = outsets[idx]
                        let ringSide = baseSide + outset * 2.0
                        let ringRect = CGRect(
                            x: center.x - ringSide * 0.5,
                            y: center.y - ringSide * 0.5,
                            width: ringSide,
                            height: ringSide
                        )
                        let ringCorner = max(4.0, cornerRadius + outset)
                        var ringContext = context
                        ringContext.opacity = alphas[idx] * activityBoost
                        ringContext.stroke(
                            Path(roundedRect: ringRect, cornerRadius: ringCorner, style: .continuous),
                            with: .conicGradient(sweepGradient, center: center, angle: .zero),
                            style: StrokeStyle(lineWidth: strokeWidths[idx], lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .frame(width: prismFrameCanvasSide, height: prismFrameCanvasSide)
                .blur(radius: 3.2)
                .rotationEffect(.degrees(45.0 + sample.phase * 14.0))
                .scaleEffect(isPlaying ? 1.0 : 0.935)
                .offset(x: swipeOffsetX)
                .allowsHitTesting(false)
                .animation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion), value: isPlaying)

                // 3. 主专辑封面 + Metal 4 层光学棱镜倒角流光框（移除多余硬外描边）
                PlayerArtworkImage(
                    urlString: coverUrl,
                    sizeToken: "720",
                    accentColor: accentPrimarySRGB.swiftUIColor,
                    placeholderSymbolSize: size * 0.22
                )
                .frame(width: size, height: size)
                .clipShape(shape)
                .overlay {
                    shape
                        .fill(Color.clear)
                        .breezePrismBorder(
                            cornerRadius: cornerRadius,
                            phase: sample.phase,
                            playIntensity: sample.intensity,
                            primaryColor: accentPrimarySRGB,
                            secondaryColor: accentSecondarySRGB
                        )
                        .allowsHitTesting(false)
                }
                .shadow(color: Color.black.opacity(0.46), radius: 24, x: 0, y: 16)
                .shadow(color: accentPrimarySRGB.withAlpha(0.22).swiftUIColor, radius: 14, x: 0, y: 8)
                .scaleEffect(isPlaying ? 1.0 : 0.945)
                .offset(x: swipeOffsetX)
                .rotation3DEffect(
                    .degrees(Double(swipeOffsetX) * 0.09),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.65
                )
                .animation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion), value: isPlaying)
            }
            .frame(width: size, height: size)
            .contentShape(shape)
            .onTapGesture {
                BreezeHaptics.selection()
                onTapStage()
            }
            .onLongPressGesture(minimumDuration: 0.45) {
                BreezeHaptics.mediumImpact(intensity: 0.72)
                onLongPressArtwork()
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 22, coordinateSpace: .local)
                    .onChanged { value in
                        guard canSwipeSwitch else { return }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        guard abs(dx) > abs(dy) * 1.35 else { return }
                        swipeOffsetX = CGFloat(tanh(Double(dx) / 135.0)) * (size * 0.24)
                        let crossed = abs(dx) >= 72
                        if crossed != swipeCrossed {
                            swipeCrossed = crossed
                            if crossed { BreezeHaptics.selection() }
                        }
                    }
                    .onEnded { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        let isHorizontalDominant = abs(dx) > abs(dy) * 1.35
                        let prev = canSwipeSwitch && isHorizontalDominant && dx >= 72
                        let next = canSwipeSwitch && isHorizontalDominant && dx <= -72
                        swipeCrossed = false
                        withAnimation(BreezeMotion.resolved(BreezeMotion.gentleBounce, reducedMotion: reduceMotion)) {
                            swipeOffsetX = 0
                        }
                        if prev {
                            BreezeHaptics.lightImpact(intensity: 0.75)
                            onPrevious()
                        } else if next {
                            BreezeHaptics.lightImpact(intensity: 0.75)
                            onNext()
                        }
                    }
            )
        }
        .onAppear {
            isLoopActive = isPlaying && !reduceMotion
        }
        .onChange(of: isPlaying) { _, playing in
            phaseDriver.resetClock()
            if playing && !reduceMotion {
                isLoopActive = true
            } else {
                Task {
                    try? await Task.sleep(nanoseconds: 650_000_000)
                    if !isPlaying {
                        isLoopActive = false
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("圆角方形专辑封面，轻点切换歌词，长按查看高清封面，左右轻扫切换曲目")
    }
}

private final class PrismPhaseDriver {
    private var phase: Double = 0.0
    private var intensity: Double = 0.0
    private var lastFrame: Date?

    func resetClock() {
        lastFrame = nil
    }

    func step(at now: Date, isPlaying: Bool) -> (phase: Double, intensity: Double) {
        let dt: Double
        if let last = lastFrame {
            dt = min(max(now.timeIntervalSince(last), 0), 0.08)
        } else {
            dt = 0
        }
        lastFrame = now
        guard dt > 0 else { return (phase, intensity) }

        let target = isPlaying ? 1.0 : 0.0
        let rate = target > intensity ? 4.5 : 3.2
        intensity += (target - intensity) * (1.0 - exp(-rate * dt))
        if !isPlaying && intensity < 0.002 {
            intensity = 0
        }
        phase += dt * (0.28 + 0.92 * intensity)
        if phase > 10_000 {
            phase = phase.truncatingRemainder(dividingBy: 6.28318530718)
        }
        return (phase, intensity)
    }
}

// MARK: - ImmersiveInkPalette & ImmersiveFadeCoverStageView (Full-Bleed Seamless Feather + WCAG AA)

/// 沉浸渐变封面模式专用的顶/底自适应对比度前景调色板（独立评估顶底区域相对亮度，确保 WCAG AA ≥ 4.5:1）。
public struct ImmersiveInkPalette: Hashable, Sendable {
    public let isLightTop: Bool
    public let isLightBottom: Bool

    public let topPrimary: Color
    public let topSecondary: Color
    public let topSurfaceTint: Color

    public let bottomPrimary: Color
    public let bottomSecondary: Color
    public let bottomTertiary: Color
    public let bottomControlFill: Color
    public let bottomTrackBg: Color
    public let bottomAccent: Color

    public static func resolve(from palette: CoverMeshColors) -> ImmersiveInkPalette {
        let topLum = OKLabColorMath.relativeLuminance(of: palette.immersiveTopSRGB)
        let botLum = OKLabColorMath.relativeLuminance(of: palette.immersiveBottomSRGB)
        let isLightTop = topLum >= 0.34
        let isLightBottom = botLum >= 0.34

        let topPrimary = isLightTop ? Color(rgbHex: 0x0E1726) : Color.white
        let topSecondary = isLightTop ? Color(rgbHex: 0x0E1726, alpha: 0.68) : Color.white.opacity(0.74)
        let topSurfaceTint = isLightTop ? Color(rgbHex: 0x0E1726, alpha: 0.09) : Color.white.opacity(0.14)

        let bottomPrimary = isLightBottom ? Color(rgbHex: 0x0F172A) : Color.white
        let bottomSecondary = isLightBottom ? Color(rgbHex: 0x0F172A, alpha: 0.68) : Color.white.opacity(0.74)
        let bottomTertiary = isLightBottom ? Color(rgbHex: 0x0F172A, alpha: 0.46) : Color.white.opacity(0.50)
        let bottomControlFill = isLightBottom ? Color(rgbHex: 0x0F172A, alpha: 0.10) : Color.white.opacity(0.15)
        let bottomTrackBg = isLightBottom ? Color(rgbHex: 0x0F172A, alpha: 0.16) : Color.white.opacity(0.22)

        let accentSRGB = isLightBottom
            ? CoverColorRolesEngine.readableOnLightSurface(palette.dominantAccentSRGB, maxLuminance: 0.24)
            : CoverColorRolesEngine.readableOnDarkSurface(palette.dominantAccentSRGB, minLuminance: 0.44)

        return ImmersiveInkPalette(
            isLightTop: isLightTop,
            isLightBottom: isLightBottom,
            topPrimary: topPrimary,
            topSecondary: topSecondary,
            topSurfaceTint: topSurfaceTint,
            bottomPrimary: bottomPrimary,
            bottomSecondary: bottomSecondary,
            bottomTertiary: bottomTertiary,
            bottomControlFill: bottomControlFill,
            bottomTrackBg: bottomTrackBg,
            bottomAccent: accentSRGB.swiftUIColor
        )
    }
}

/// 全屏无界沉浸渐变封面背景层：
/// - 全出血无接缝 6 段纵向融色底面，无缝匹配封面上下边缘主色；
/// - 居中全宽 1:1 高清封面配合上下非线性羽化柔雾遮罩，消除任何硬切边断层；
/// - 切换到全屏歌词页时丝滑退隐为低对比度深色阅读底幕，绝不抢占逐字歌词可读性。
public struct ImmersiveFadeCoverStageView: View {
    public let coverUrl: String
    public let palette: CoverMeshColors
    public let showLyricOverlay: Bool
    public let lyricDimAlpha: Double
    public let topSafeInset: CGFloat

    public init(
        coverUrl: String,
        palette: CoverMeshColors,
        showLyricOverlay: Bool,
        lyricDimAlpha: Double = 0.72,
        topSafeInset: CGFloat = 54
    ) {
        self.coverUrl = coverUrl
        self.palette = palette
        self.showLyricOverlay = showLyricOverlay
        self.lyricDimAlpha = lyricDimAlpha
        self.topSafeInset = topSafeInset
    }

    public var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let isWide = w > h
            let artworkSide = isWide ? min(h * 0.88, w * 0.56) : w
            let artworkTopY = isWide ? (h - artworkSide) * 0.45 : max(topSafeInset * 0.55, h * 0.04)

            let topCol = palette.immersiveTopColor
            let botCol = palette.immersiveBottomColor
            let botDeep = palette.immersiveBottomDeepColor

            ZStack(alignment: .top) {
                // 1. 全出血 6 段无缝纵向融色底面
                LinearGradient(
                    gradient: Gradient(stops: [
                        .init(color: topCol, location: 0.00),
                        .init(color: topCol, location: 0.14),
                        .init(color: palette.immersiveTopSRGB.lerpOKLab(to: palette.immersiveBottomSRGB, t: 0.45).swiftUIColor, location: 0.46),
                        .init(color: botCol, location: 0.66),
                        .init(color: botDeep, location: 0.86),
                        .init(color: botDeep, location: 1.00)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                // 2. 全出血 1:1 高清专辑封面 + 上下非线性柔和羽化融色
                PlayerArtworkImage(
                    urlString: coverUrl,
                    sizeToken: "1000",
                    accentColor: palette.dominantAccent,
                    placeholderSymbolSize: 64
                )
                .frame(width: artworkSide, height: artworkSide)
                .mask {
                    LinearGradient(
                        gradient: Gradient(stops: [
                            .init(color: .clear, location: 0.00),
                            .init(color: .white.opacity(0.65), location: 0.08),
                            .init(color: .white, location: 0.18),
                            .init(color: .white, location: 0.64),
                            .init(color: .white.opacity(0.72), location: 0.78),
                            .init(color: .white.opacity(0.24), location: 0.90),
                            .init(color: .clear, location: 1.00)
                        ]),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .opacity(showLyricOverlay ? 0.18 : 1.0)
                .blur(radius: showLyricOverlay ? 24 : 0)
                .offset(y: artworkTopY)
                .animation(.easeInOut(duration: 0.36), value: showLyricOverlay)

                // 3. 顶部与底部微渐变保护层（保证状态栏与底栏控件 WCAG AA 清晰度）
                LinearGradient(
                    gradient: Gradient(stops: [
                        .init(color: topCol.opacity(0.55), location: 0.00),
                        .init(color: .clear, location: 0.20),
                        .init(color: .clear, location: 0.56),
                        .init(color: botCol.opacity(0.84), location: 0.74),
                        .init(color: botDeep.opacity(0.96), location: 1.00)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                // 4. 切换全屏歌词页时的深邃阅读压暗柔幕
                if showLyricOverlay {
                    Color(rgbHex: 0x070B14)
                        .opacity(min(max(lyricDimAlpha, 0.42), 0.88))
                        .ignoresSafeArea()
                        .transition(.opacity.animation(.easeInOut(duration: 0.30)))
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
