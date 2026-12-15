import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Foundation
import SwiftUI

// MARK: - MiniPlayerBar (Floating Frosted Capsule + Comet Progress Ring + C1 Vinyl)

/// 悬浮毛玻璃胶囊迷你播放条（适配 iPhone 满宽与 iPad 限宽居中）。
///
/// 核心体验对标 Android v1.6.1 并全面升级为 iOS 17+ 原生材质与物理交互：
/// - 原生 `BreezeFrostedSurface(capsuleVariant: .floatingCapsule)` 硬件实时毛玻璃 + 封面低饱和染晕；
/// - 缩略黑胶圆盘采用 C1 二次曲线平滑启转（480ms 加速至 22.5°/s，380ms 惯性滑行停稳，静止/后台 0 FPS）；
/// - 播停按钮集成真实进度弧 + 160ms 防抖平滑淡入淡出彗星扫光缓冲环 + 矢量变形播停图元；
/// - 支持左右手势 `tanh` 阻尼轻扫切歌、点击展开全屏播放页、队列快捷入口与 AirPlay / 蓝牙路由提示。
public struct MiniPlayerBar: View {
    public let bindings: PlayerStageBindings
    public let onExpandPlayer: () -> Void
    public let onOpenQueue: () -> Void

    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeThemePalette) private var themePalette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var routeMonitor = PlayerAudioRouteMonitor()
    @State private var cachedPalette: CoverMeshColors = .defaultStatic
    @State private var swipeOffsetX: CGFloat = 0
    @State private var swipeThresholdReached: Bool = false
    @State private var isPressed: Bool = false

    private let swipeTriggerThreshold: CGFloat = 64

    public init(
        bindings: PlayerStageBindings,
        onExpandPlayer: @escaping () -> Void,
        onOpenQueue: @escaping () -> Void
    ) {
        self.bindings = bindings
        self.onExpandPlayer = onExpandPlayer
        self.onOpenQueue = onOpenQueue
    }

    public init(
        viewModel: any PlayerStageViewModelProtocol,
        onExpandPlayer: @escaping () -> Void,
        onOpenQueue: @escaping () -> Void
    ) {
        self.init(
            bindings: PlayerStageBindings(viewModel: viewModel),
            onExpandPlayer: onExpandPlayer,
            onOpenQueue: onOpenQueue
        )
    }

    public var body: some View {
        let state = bindings.state
        if let song = state.currentSong {
            let coverSeedSRGB = state.dynamicCoverAccentEnabled
                ? cachedPalette.dominantAccentSRGB
                : themePalette.brandPrimarySRGB
            let roles = CoverColorRolesEngine.resolveRoles(
                seed: coverSeedSRGB,
                isDark: isDark
            )
            let progressFraction = resolvedProgress(state: state)
            let canSkip = state.queue.count > 1

            HStack(spacing: 0) {
                BreezeFrostedSurface(
                    capsuleVariant: .floatingCapsule,
                    coverTint: state.dynamicCoverAccentEnabled ? coverSeedSRGB : nil,
                    enableMetalEdgeSheen: true
                ) {
                    HStack(spacing: 10) {
                        // 1. 左侧缩略黑胶圆盘（C1 平滑启停旋转）
                        MiniVinylDiscView(
                            coverUrl: song.coverUrl,
                            accentColor: roles.primary,
                            isSpinning: state.isPlaying && !state.isBuffering && scenePhase == .active
                        )

                        // 2. 中间歌名 + 歌手 / 实时滑动提示 / 外部路由微标
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(song.title.isEmpty ? "未知曲目" : song.title)
                                    .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(isDark ? Color.white.opacity(0.95) : Color(rgbHex: 0x0F172A))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .accessibilityIdentifier("breeze.miniplayer.title")

                                if !state.currentQualityLabel.isEmpty {
                                    Text(state.currentQualityLabel)
                                        .font(.system(size: 9, weight: .bold, design: .rounded))
                                        .foregroundStyle(roles.controlAccent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(roles.controlAccent.opacity(isDark ? 0.18 : 0.13))
                                        )
                                }
                            }

                            subtitleRow(song: song, state: state, roles: roles)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .offset(x: swipeOffsetX * 0.45)

                        // 3. 右侧控制区：AirPlay 路由微钮 + 进度/彗星播停钮 + 播放队列钮
                        HStack(spacing: 6) {
                            if routeMonitor.isExternalBluetoothOrAirPlay {
                                ZStack {
                                    Circle()
                                        .fill(roles.controlAccent.opacity(isDark ? 0.18 : 0.12))
                                        .frame(width: 28, height: 28)
                                    BreezeAirPlayRoutePickerView(
                                        tintColor: roles.controlAccent,
                                        activeTintColor: roles.primary
                                    )
                                    .frame(width: 24, height: 24)
                                }
                                .accessibilityLabel("切换音频输出路由，当前 \(routeMonitor.routeLabel)")
                            }

                            MiniPlayerPlayProgressButton(
                                isPlaying: state.isPlaying,
                                isBuffering: state.isBuffering,
                                progress: progressFraction,
                                accentColor: roles.controlAccent,
                                trackColor: (isDark ? Color.white : Color(rgbHex: 0x0F172A)).opacity(isDark ? 0.14 : 0.11),
                                glyphColor: isDark ? Color.white : Color(rgbHex: 0x0F172A),
                                isDark: isDark
                            ) {
                                BreezeHaptics.lightImpact()
                                bindings.actions.onTogglePlayPause()
                            }

                            Button {
                                BreezeHaptics.selection()
                                onOpenQueue()
                            } label: {
                                Image(systemName: "list.bullet")
                                    .font(.system(size: 16.5, weight: .semibold))
                                    .foregroundStyle(isDark ? Color.white.opacity(0.86) : Color(rgbHex: 0x1E293B))
                                    .frame(width: 34, height: 34)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                            .accessibilityLabel("打开播放队列")
                        }
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 10)
                    .padding(.vertical, 7)
                }
                .frame(maxWidth: adaptiveLayout.miniPlayerMaxWidth ?? .infinity)
                .frame(height: 58)
                .offset(x: swipeOffsetX)
                .scaleEffect(isPressed ? 0.985 : 1.0)
                .animation(isPressed ? BreezeMotion.softPress : BreezeMotion.softRelease, value: isPressed)
                .contentShape(Capsule(style: .continuous))
                .onTapGesture {
                    BreezeHaptics.lightImpact(intensity: 0.65)
                    onExpandPlayer()
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 14, coordinateSpace: .local)
                        .onChanged { value in
                            guard canSkip else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > abs(dy) * 1.15 else { return }
                            let damped = CGFloat(tanh(Double(dx) / 96.0)) * 28.0
                            swipeOffsetX = damped
                            let crossed = abs(dx) >= swipeTriggerThreshold
                            if crossed != swipeThresholdReached {
                                swipeThresholdReached = crossed
                                if crossed {
                                    BreezeHaptics.selection()
                                }
                            }
                        }
                        .onEnded { value in
                            let dx = value.translation.width
                            let shouldTriggerPrev = canSkip && dx >= swipeTriggerThreshold
                            let shouldTriggerNext = canSkip && dx <= -swipeTriggerThreshold
                            withAnimation(BreezeMotion.resolved(BreezeMotion.gentleBounce, reducedMotion: reduceMotion)) {
                                swipeOffsetX = 0
                            }
                            swipeThresholdReached = false
                            if shouldTriggerPrev {
                                BreezeHaptics.lightImpact(intensity: 0.72)
                                bindings.actions.onPrevious()
                            } else if shouldTriggerNext {
                                BreezeHaptics.lightImpact(intensity: 0.72)
                                bindings.actions.onNext()
                            }
                        }
                )
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, adaptiveLayout.miniPlayerMaxWidth == nil ? 12 : 16)
            .task(id: song.coverUrl) {
                await resolvePalette(for: song.coverUrl, enabled: state.dynamicCoverAccentEnabled)
            }
            .onChange(of: state.dynamicCoverAccentEnabled) { _, enabled in
                if !enabled {
                    cachedPalette = .defaultStatic
                } else {
                    Task {
                        await resolvePalette(for: song.coverUrl, enabled: true)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("正在播放 \(song.title)，\(song.artist)")
        }
    }

    @ViewBuilder
    private func subtitleRow(song: Song, state: PlayerStageState, roles: CoverColorRoles) -> some View {
        let secondaryInk = isDark ? Color.white.opacity(0.64) : Color(rgbHex: 0x475569)
        if swipeOffsetX > 10 {
            HStack(spacing: 4) {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text(swipeThresholdReached ? "松开切上一首" : "继续右滑切上一首")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(roles.controlAccent)
            .lineLimit(1)
        } else if swipeOffsetX < -10 {
            HStack(spacing: 4) {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text(swipeThresholdReached ? "松开切下一首" : "继续左滑切下一首")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(roles.controlAccent)
            .lineLimit(1)
        } else if state.isBuffering {
            HStack(spacing: 4) {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .semibold))
                Text("高解析缓冲中…")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(roles.controlAccent)
            .lineLimit(1)
        } else {
            HStack(spacing: 5) {
                if routeMonitor.isExternalBluetoothOrAirPlay {
                    Image(systemName: routeMonitor.routeSymbolName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(roles.controlAccent)
                }
                Text(subtitleText(song: song, state: state))
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private func subtitleText(song: Song, state: PlayerStageState) -> String {
        if state.climaxModeEnabled && !state.climaxUnlockedForCurrentSong {
            return "副歌速刷 · \(song.artist.isEmpty ? "未知歌手" : song.artist)"
        }
        if routeMonitor.isExternalBluetoothOrAirPlay {
            return "\(routeMonitor.routeLabel) · \(song.artist.isEmpty ? "未知歌手" : song.artist)"
        }
        return song.artist.isEmpty ? "未知歌手" : song.artist
    }

    private func resolvedProgress(state: PlayerStageState) -> Double {
        let dur = max(state.durationMs, state.currentSong?.durationMs ?? 0)
        guard dur > 0 else { return 0 }
        return min(max(Double(state.positionMs) / Double(dur), 0), 1)
    }

    private func resolvePalette(for coverUrl: String, enabled: Bool) async {
        guard enabled else {
            cachedPalette = .defaultStatic
            return
        }
        if let syncHit = CoverPaletteExtractor.shared.resolveCachedSync(for: coverUrl) {
            cachedPalette = syncHit
            return
        }
        let upgraded = PlayerFormatting.upgradeCoverURL(coverUrl, sizeToken: "150")
        if let extracted = await CoverPaletteExtractor.shared.extractAsync(from: upgraded) {
            guard !Task.isCancelled else { return }
            cachedPalette = extracted
        }
    }
}

// MARK: - MiniVinylDiscView (C1 Quadratic Spin-Up / Coast-Down, 0 FPS at Rest)

/// 迷你播放条左侧 44pt 缩略黑胶圆盘：采用 C1 连续二次曲线启转与惯性滑行停转，静止时彻底 0 FPS。
private struct MiniVinylDiscView: View {
    let coverUrl: String
    let accentColor: Color
    let isSpinning: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var driver = MiniVinylRotationDriver()
    @State private var isLoopActive: Bool = false

    var body: some View {
        let shouldTick = !reduceMotion && (isSpinning || isLoopActive)

        TimelineView(.animation(paused: !shouldTick)) { timeline in
            let angle = driver.currentAngle(at: timeline.date, targetSpinning: isSpinning && !reduceMotion)
            ZStack {
                // 黑胶外盘底面 + 微弱音轨高光
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(rgbHex: 0x222630),
                                Color(rgbHex: 0x111319),
                                Color(rgbHex: 0x0A0B0F)
                            ],
                            center: .center,
                            startRadius: 8,
                            endRadius: 22
                        )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                AngularGradient(
                                    colors: [
                                        Color.white.opacity(0.06),
                                        Color.white.opacity(0.22),
                                        Color.white.opacity(0.04),
                                        Color.white.opacity(0.18),
                                        Color.white.opacity(0.06)
                                    ],
                                    center: .center
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .overlay(
                        Circle()
                            .inset(by: 4)
                            .stroke(Color.white.opacity(0.08), lineWidth: 0.6)
                    )

                // 中心专辑封面
                PlayerArtworkImage(
                    urlString: coverUrl,
                    sizeToken: "150",
                    accentColor: accentColor,
                    placeholderSymbolSize: 13
                )
                .frame(width: 28, height: 28)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.6)
                )

                // 中心主轴针眼
                Circle()
                    .fill(Color(rgbHex: 0x0B0E14))
                    .frame(width: 5.5, height: 5.5)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6)
                    )
            }
            .frame(width: 44, height: 44)
            .rotationEffect(.degrees(angle))
            .shadow(color: Color.black.opacity(0.28), radius: 5, x: 0, y: 2)
        }
        .onAppear {
            isLoopActive = isSpinning && !reduceMotion
        }
        .onChange(of: isSpinning) { _, nowSpinning in
            guard !reduceMotion else {
                isLoopActive = false
                return
            }
            driver.resetFrameAnchor()
            if nowSpinning {
                isLoopActive = true
            } else {
                // 允许 420ms 顺滑滑行至静止后再切断帧循环至 0 FPS
                Task {
                    try? await Task.sleep(nanoseconds: 440_000_000)
                    if !isSpinning {
                        isLoopActive = false
                    }
                }
            }
        }
    }
}

private final class MiniVinylRotationDriver {
    private var angleDeg: Double = 0
    private var angularVelocityDegPerSec: Double = 0
    private var lastFrameDate: Date?

    // 目标转速：22.5°/s (16s / 圈)；启转 480ms、滑行停转 380ms
    private let targetSpeedDegPerSec: Double = 22.5
    private let rampUpDurationSec: Double = 0.48
    private let coastDownDurationSec: Double = 0.38

    func resetFrameAnchor() {
        lastFrameDate = nil
    }

    func currentAngle(at now: Date, targetSpinning: Bool) -> Double {
        let dt: Double
        if let last = lastFrameDate {
            dt = min(max(now.timeIntervalSince(last), 0.0), 0.08)
        } else {
            dt = 0.0
        }
        lastFrameDate = now

        guard dt > 0 else { return angleDeg }

        if targetSpinning {
            let accel = targetSpeedDegPerSec / rampUpDurationSec
            let nextV = min(targetSpeedDegPerSec, angularVelocityDegPerSec + accel * dt)
            // C1 梯形积分保证启转丝滑无阶跃
            angleDeg += 0.5 * (angularVelocityDegPerSec + nextV) * dt
            angularVelocityDegPerSec = nextV
        } else if angularVelocityDegPerSec > 0.02 {
            let decel = targetSpeedDegPerSec / coastDownDurationSec
            let nextV = max(0.0, angularVelocityDegPerSec - decel * dt)
            angleDeg += 0.5 * (angularVelocityDegPerSec + nextV) * dt
            angularVelocityDegPerSec = nextV
        } else {
            angularVelocityDegPerSec = 0
        }

        if angleDeg >= 3600 {
            angleDeg = angleDeg.truncatingRemainder(dividingBy: 360.0)
        }
        return angleDeg
    }
}

// MARK: - MiniPlayerPlayProgressButton (Quantized Progress Arc + 160ms Debounced Comet Buffering Ring)

/// 双层进度/缓冲播停按钮：底层真实进度弧 + 上层 160ms 防抖彗星扫光缓冲环 + 矢量变形播放/暂停图元。
private struct MiniPlayerPlayProgressButton: View {
    let isPlaying: Bool
    let isBuffering: Bool
    let progress: Double
    let accentColor: Color
    let trackColor: Color
    let glyphColor: Color
    let isDark: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var showCometOverlay: Bool = false
    @State private var cometOpacity: Double = 0.0

    /// 将进度量化至每 2° (1/180 圈)，避免常规播放下高频无意义 Canvas 重绘。
    private var quantizedProgress: Double {
        let clamped = min(max(progress, 0), 1)
        return (clamped * 180.0).rounded() / 180.0
    }

    var body: some View {
        let shouldAnimateComet = !reduceMotion && scenePhase == .active && cometOpacity > 0.01

        Button(action: action) {
            ZStack {
                // 底层静态底轨 + 真实进度弧
                Circle()
                    .stroke(trackColor, lineWidth: 2.3)

                Circle()
                    .trim(from: 0, to: quantizedProgress)
                    .stroke(
                        accentColor,
                        style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .opacity(1.0 - cometOpacity * 0.45)

                // 上层 160ms 防抖彗星扫光缓冲环
                if cometOpacity > 0.005 {
                    TimelineView(.animation(paused: !shouldAnimateComet)) { timeline in
                        let elapsed = timeline.date.timeIntervalSinceReferenceDate
                        let headAngle = (elapsed * 320.0).truncatingRemainder(dividingBy: 360.0)
                        Circle()
                            .trim(from: 0.0, to: 0.34)
                            .stroke(
                                AngularGradient(
                                    gradient: Gradient(stops: [
                                        .init(color: accentColor.opacity(0.0), location: 0.0),
                                        .init(color: accentColor.opacity(0.45), location: 0.16),
                                        .init(color: accentColor, location: 0.34)
                                    ]),
                                    center: .center
                                ),
                                style: StrokeStyle(lineWidth: 2.6, lineCap: .round)
                            )
                            .rotationEffect(.degrees(headAngle - 90))
                            .opacity(cometOpacity)
                    }
                }

                // 中心矢量变形播停图元
                PlayerPlayPauseMorphGlyph(
                    isPlaying: isPlaying,
                    color: glyphColor,
                    size: 14.5
                )
            }
            .frame(width: 36, height: 36)
            .contentShape(Circle())
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
        .task(id: isBuffering) {
            if isBuffering {
                // 160ms 防抖：切歌瞬间短缓冲不闪现彗星环
                try? await Task.sleep(nanoseconds: 160_000_000)
                guard !Task.isCancelled, isBuffering else { return }
                showCometOverlay = true
                withAnimation(.easeInOut(duration: 0.20)) {
                    cometOpacity = 1.0
                }
            } else {
                showCometOverlay = false
                withAnimation(.easeOut(duration: 0.24)) {
                    cometOpacity = 0.0
                }
            }
        }
        .accessibilityLabel(isPlaying ? "暂停播放" : "开始播放")
    }
}
