import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Foundation
import SwiftUI

// MARK: - MiniPlayerBar (Floating Frosted Capsule + Comet Progress Ring + C1 Vinyl)

/// 悬浮毛玻璃胶囊迷你播放条（1:1 复刻 Android `MiniPlayerBar.kt`，适配 iPhone 满宽与 iPad 限宽居中）：
/// - 原生 `BreezeFrostedSurface(capsuleVariant: .floatingCapsule)` 硬件实时毛玻璃 + 封面低饱和染晕（高 58pt / 圆角 29pt）；
/// - 左侧 42pt 黑胶圆盘（3pt 黑胶细边 + 36pt 圆形专辑封面 + 6pt 中心轴孔），采用 C1 二次曲线平滑启转（480ms 加速至 22.5°/s，380ms 惯性滑行停稳，静止/后台 0 FPS）；
/// - 中间 14pt 重字重歌名 + `BreezeMicroQualityBadge` 音质微标 + 11.5pt 歌手/双语轻扫切歌提示；
/// - 右侧双控制钮：44pt 触控热区（40pt 蓝青进度/缓冲彗星环 + 32pt 蓝青实心圆 + 15pt 白色形变播停图标）与 44pt 播放队列圆钮（36pt 浅底托 + 18pt 音符队列图标）。
public struct MiniPlayerBar: View {
    public let bindings: PlayerStageBindings
    public let onExpandPlayer: () -> Void
    public let onOpenQueue: () -> Void

    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeThemePalette) private var themePalette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .subheadline) private var titleFontSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption2) private var subtitleFontSize: CGFloat = 11.5

    @State private var cachedPalette: CoverMeshColors = .defaultStatic
    @State private var swipeOffsetX: CGFloat = 0
    @State private var swipeStage: Int = 0

    private let swipePreviewThreshold: CGFloat = 20
    private let swipeTriggerThreshold: CGFloat = 64
    private let maxDragOffset: CGFloat = 112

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
            let progressFraction = resolvedProgress(state: state)
            let canSkip = state.queue.count > 1
            let titleInk = isDark ? themePalette.textPrimary : Color(rgbHex: 0x0F1D33)
            let qualityBadge = resolvedQualityBadge(song: song, state: state)
            let innerOpacity = max(0.35, 1.0 - abs(Double(swipeOffsetX)) / 340.0)

            HStack(spacing: 0) {
                BreezeFrostedSurface(
                    capsuleVariant: .floatingCapsule,
                    coverTint: state.dynamicCoverAccentEnabled ? coverSeedSRGB : nil,
                    isInteractive: true
                ) {
                    HStack(spacing: 0) {
                        // 1. 左侧可随横滑位移的曲目区：42pt 黑胶盘 + 歌名/徽标/副标题
                        HStack(spacing: 11) {
                            MiniVinylDiscView(
                                coverUrl: song.coverUrl,
                                accentColor: themePalette.brandPrimary,
                                isDark: isDark,
                                isSpinning: state.isPlaying && !state.isBuffering && scenePhase == .active
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(
                                        song.title.isEmpty
                                            ? breezeText("未知曲目", "Unknown Track", isEnglish: isEnglish)
                                            : song.title
                                    )
                                    .font(.system(size: min(titleFontSize, 17), weight: .semibold))
                                    .foregroundStyle(titleInk)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .accessibilityIdentifier("breeze.miniplayer.title")

                                    if let badge = qualityBadge {
                                        BreezeMicroQualityBadge(
                                            text: badge.text,
                                            color: badge.color,
                                            isDark: isDark
                                        )
                                    }
                                }

                                subtitleRow(song: song, state: state)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .offset(x: swipeOffsetX * 0.42)
                        .opacity(innerOpacity)

                        Spacer(minLength: 8)

                        // 2. 右侧双控制钮：44pt 进度/彗星播停圆钮 + 44pt 播放队列圆钮
                        HStack(spacing: 2) {
                            MiniPlayerPlayProgressButton(
                                isPlaying: state.isPlaying,
                                isBuffering: state.isBuffering,
                                progress: progressFraction,
                                primaryColor: themePalette.brandPrimary,
                                cyanColor: themePalette.cyanAccent,
                                isDark: isDark,
                                isEnglish: isEnglish
                            ) {
                                BreezeHaptics.lightImpact()
                                bindings.actions.onTogglePlayPause()
                            }

                            Button {
                                BreezeHaptics.selection()
                                onOpenQueue()
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(isDark ? Color.white.opacity(0.11) : Color.white.opacity(0.48))
                                        .frame(width: 36, height: 36)

                                    BreezeMiniQueueNoteIcon(
                                        isDark: isDark,
                                        primaryColor: themePalette.brandPrimary,
                                        cyanColor: themePalette.cyanAccent
                                    )
                                    .frame(width: 18, height: 18)
                                }
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88, pressedOpacity: 0.80))
                            .accessibilityLabel(breezeText("打开播放队列", "Open Play Queue", isEnglish: isEnglish))
                        }
                    }
                    .padding(.leading, 9)
                    .padding(.trailing, 11)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: adaptiveLayout.miniPlayerMaxWidth ?? .infinity)
                .frame(height: 58)
                .contentShape(Capsule(style: .continuous))
                .hoverEffect(.lift)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .onTapGesture {
                    guard abs(swipeOffsetX) < 4 else { return }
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

                            let damped = CGFloat(tanh(Double(dx) / Double(maxDragOffset))) * maxDragOffset
                            swipeOffsetX = damped

                            let nextStage: Int
                            if damped <= -swipeTriggerThreshold {
                                nextStage = -2
                            } else if damped < -swipePreviewThreshold {
                                nextStage = -1
                            } else if damped >= swipeTriggerThreshold {
                                nextStage = 2
                            } else if damped > swipePreviewThreshold {
                                nextStage = 1
                            } else {
                                nextStage = 0
                            }

                            if nextStage != swipeStage {
                                let crossedNow = abs(nextStage) == 2 && abs(swipeStage) != 2
                                swipeStage = nextStage
                                if crossedNow {
                                    BreezeHaptics.selection()
                                }
                            }
                        }
                        .onEnded { _ in
                            let finalOffset = swipeOffsetX
                            let shouldTriggerPrev = canSkip && finalOffset >= swipeTriggerThreshold
                            let shouldTriggerNext = canSkip && finalOffset <= -swipeTriggerThreshold
                            withAnimation(BreezeMotion.resolved(BreezeMotion.gentleBounce, reducedMotion: reduceMotion)) {
                                swipeOffsetX = 0
                            }
                            swipeStage = 0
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
            .padding(.horizontal, 0)
            .onChange(of: song.id) { _, _ in
                if abs(swipeOffsetX) > 0.1 || swipeStage != 0 {
                    withAnimation(BreezeMotion.resolved(BreezeMotion.gentleBounce, reducedMotion: reduceMotion)) {
                        swipeOffsetX = 0
                    }
                    swipeStage = 0
                }
            }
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
            .accessibilityLabel(
                breezeText(
                    "正在播放 \(song.title)，\(song.artist)",
                    "Now playing \(song.title), \(song.artist)",
                    isEnglish: isEnglish
                )
            )
        }
    }

    private func resolvedQualityBadge(song: Song, state: PlayerStageState) -> (text: String, color: Color)? {
        let goldColor = isDark ? themePalette.vipGold : Color(rgbHex: 0xC47F00)
        let label = state.currentQualityLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = label.uppercased()

        if song.isHiRes || upper == "HI-RES" || upper == "HR" || upper == "HIRES" {
            return ("Hi-Res", goldColor)
        }
        if upper == "ATMOS" || label == "全景声" {
            return (isEnglish ? "Atmos" : "全景声", goldColor)
        }
        if song.isLossless || upper == "SQ" || upper == "FLAC" || upper == "LOSSLESS" {
            return ("SQ", themePalette.brandPrimary)
        }
        if song.quality == "320" || upper == "HQ" || upper == "320K" {
            return ("HQ", themePalette.brandPrimary)
        }
        return nil
    }

    @ViewBuilder
    private func subtitleRow(song: Song, state: PlayerStageState) -> some View {
        let subTextColor = isDark ? themePalette.textSecondary : Color(rgbHex: 0x0F1D33).opacity(0.70)
        let willTriggerSwitch = abs(swipeStage) == 2
        let artistName = song.artist.isEmpty
            ? breezeText("未知歌手", "Unknown Artist", isEnglish: isEnglish)
            : song.artist

        let subtitleText: String = {
            switch swipeStage {
            case -2:
                return breezeText("松手切下一首 ▶", "Release for Next ▶", isEnglish: isEnglish)
            case -1:
                return breezeText("左滑切下一首", "Swipe left for Next", isEnglish: isEnglish)
            case 2:
                return breezeText("◀ 松手切上一首", "◀ Release for Previous", isEnglish: isEnglish)
            case 1:
                return breezeText("右滑切上一首", "Swipe right for Previous", isEnglish: isEnglish)
            default:
                if state.climaxModeEnabled && !state.climaxUnlockedForCurrentSong {
                    return breezeText("副歌速刷 · \(artistName)", "Chorus Preview · \(artistName)", isEnglish: isEnglish)
                }
                return artistName
            }
        }()

        Text(subtitleText)
            .font(.system(size: min(subtitleFontSize, 14.5), weight: willTriggerSwitch ? .bold : .medium))
            .foregroundStyle(willTriggerSwitch ? themePalette.brandPrimary : subTextColor)
            .lineLimit(1)
            .truncationMode(.tail)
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

// MARK: - MiniVinylDiscView (42pt Rim / 36pt Cover / 6pt Spindle, C1 Spin-Up & Coast-Down, 0 FPS at Rest)

/// 迷你播放条左侧 42pt 缩略黑胶圆盘（3pt 黑胶细边 + 36pt 圆形专辑封面 + 6pt 中心轴孔）：
/// 采用 C1 连续二次曲线启转与惯性滑行停转，静止或后台时彻底 0 FPS。
private struct MiniVinylDiscView: View {
    let coverUrl: String
    let accentColor: Color
    let isDark: Bool
    let isSpinning: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var driver = MiniVinylRotationDriver()
    @State private var isLoopActive: Bool = false
    @State private var coastDownTask: Task<Void, Never>?

    var body: some View {
        let shouldTick = !reduceMotion && (isSpinning || isLoopActive)

        TimelineView(.animation(paused: !shouldTick)) { timeline in
            let angle = driver.currentAngle(at: timeline.date, targetSpinning: isSpinning && !reduceMotion)
            ZStack {
                // 42pt 黑胶细边底盘（外径 42pt，细边 3pt，无外描边）
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(rgbHex: 0x2B3242),
                                Color(rgbHex: 0x121620)
                            ],
                            center: .center,
                            startRadius: 6,
                            endRadius: 21
                        )
                    )

                // 36pt 中心圆形专辑封面（支持在线 URL 与 file:// 本地封面）
                PlayerArtworkImage(
                    urlString: coverUrl,
                    sizeToken: "150",
                    accentColor: accentColor,
                    placeholderSymbolSize: 16
                )
                .frame(width: 36, height: 36)
                .clipShape(Circle())
                .rotationEffect(.degrees(angle))

                // 6pt 中心主轴针孔
                Circle()
                    .fill(isDark ? Color(rgbHex: 0x141C2E) : Color.white)
                    .frame(width: 6, height: 6)
            }
            .frame(width: 42, height: 42)
        }
        .onAppear {
            isLoopActive = isSpinning && !reduceMotion
        }
        .onChange(of: isSpinning) { _, nowSpinning in
            coastDownTask?.cancel()
            coastDownTask = nil
            guard !reduceMotion else {
                isLoopActive = false
                return
            }
            driver.resetFrameAnchor()
            if nowSpinning {
                isLoopActive = true
            } else {
                // 允许 420ms 顺滑滑行至静止后再切断帧循环至 0 FPS
                coastDownTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 440_000_000)
                    guard !Task.isCancelled else { return }
                    if !isSpinning {
                        isLoopActive = false
                    }
                }
            }
        }
        .onDisappear {
            coastDownTask?.cancel()
            coastDownTask = nil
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

// MARK: - MiniPlayerPlayProgressButton (44pt Hit Area / 40pt Ring / 32pt Blue-Cyan Core + 15pt Morph Icon)

/// 双层进度/缓冲播停圆钮（1:1 复刻 Android `MiniPlayerPlayProgressButton`）：
/// - 44pt 舒适触控热区；
/// - 40pt 进度环（2.2pt 底轨 + 2° 量化蓝青渐变进度弧 + 160ms 防抖彗星流光缓冲弧）；
/// - 32pt 蓝青渐变实心圆内核 + 15pt 白色 `BreezePlayPauseMorphIcon` 矢量形变图元。
private struct MiniPlayerPlayProgressButton: View {
    let isPlaying: Bool
    let isBuffering: Bool
    let progress: Double
    let primaryColor: Color
    let cyanColor: Color
    let isDark: Bool
    let isEnglish: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var cometOpacity: Double = 0.0

    /// 将进度量化至每 2° (1/180 圈)，避免常规播放下高频无意义重绘。
    private var quantizedProgress: Double {
        let clamped = min(max(progress, 0), 1)
        return (clamped * 180.0).rounded() / 180.0
    }

    var body: some View {
        let shouldAnimateComet = !reduceMotion && scenePhase == .active && cometOpacity > 0.01
        let trackColor = primaryColor.opacity(isDark ? 0.22 : 0.16)

        Button(action: action) {
            ZStack {
                ZStack {
                    // 1. 40pt 底层静态底轨
                    Circle()
                        .stroke(trackColor, lineWidth: 2.2)
                        .padding(1.1)

                    // 2. 40pt 蓝青渐变真实进度弧（圆头，缓冲期柔和降亮但常驻不消失）
                    if quantizedProgress > 0.005 {
                        Circle()
                            .trim(from: 0, to: CGFloat(quantizedProgress))
                            .stroke(
                                AngularGradient(
                                    colors: [primaryColor, cyanColor, primaryColor],
                                    center: .center
                                ),
                                style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .padding(1.1)
                            .opacity(max(0.40, 1.0 - 0.56 * cometOpacity))
                    }

                    // 3. 上层 160ms 防抖彗星流光缓冲弧（1020ms / 圈，静止态 0 FPS）
                    if cometOpacity > 0.005 {
                        TimelineView(.animation(paused: !shouldAnimateComet)) { timeline in
                            let elapsed = timeline.date.timeIntervalSinceReferenceDate
                            let headAngle = (elapsed * (360.0 / 1.02)).truncatingRemainder(dividingBy: 360.0)
                            Circle()
                                .trim(from: 0.0, to: 0.54)
                                .stroke(
                                    AngularGradient(
                                        gradient: Gradient(stops: [
                                            .init(color: .clear, location: 0.00),
                                            .init(color: primaryColor.opacity(0.08), location: 0.08),
                                            .init(color: primaryColor.opacity(0.48), location: 0.28),
                                            .init(color: cyanColor.opacity(0.94), location: 0.46),
                                            .init(color: Color(rgbHex: 0xE0FCFF), location: 0.54),
                                            .init(color: .clear, location: 0.58)
                                        ]),
                                        center: .center
                                    ),
                                    style: StrokeStyle(lineWidth: 2.45, lineCap: .round)
                                )
                                .rotationEffect(.degrees(headAngle - 90))
                                .padding(1.225)
                                .opacity(cometOpacity)
                        }
                    }

                    // 4. 中心 32pt 蓝青渐变实心圆 + 15pt 白色形变播停图标
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [primaryColor, cyanColor.opacity(0.90)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 32, height: 32)
                        .overlay {
                            BreezePlayPauseMorphIcon(
                                progress: isPlaying ? 1.0 : 0.0,
                                color: .white
                            )
                            .frame(width: 15, height: 15)
                            .animation(
                                BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reduceMotion),
                                value: isPlaying
                            )
                        }
                }
                .frame(width: 40, height: 40)
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88, pressedOpacity: 0.85))
        .task(id: isBuffering) {
            if isBuffering {
                // 160ms 防抖：本地/缓存极速起播零闪烁，网络缓冲 220ms 柔和淡入
                try? await Task.sleep(nanoseconds: 160_000_000)
                guard !Task.isCancelled, isBuffering, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    cometOpacity = 1.0
                }
            } else {
                withAnimation(.easeOut(duration: 0.26)) {
                    cometOpacity = 0.0
                }
            }
        }
        .accessibilityLabel(
            isPlaying
                ? breezeText("暂停播放", "Pause", isEnglish: isEnglish)
                : breezeText("开始播放", "Play", isEnglish: isEnglish)
        )
    }
}
