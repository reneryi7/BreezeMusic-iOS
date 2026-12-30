import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Original Pure-Vector "Breeze Sonic Note" Icon (`BreezeAudioMatchIcon`)

/// 原创纯矢量「微风声纹音符 (Breeze Sonic Note)」图标：
/// - 中心为圆润微斜实心八分音符与舒展微风弧尾（象征音乐旋律）；
/// - 两侧对称双层声波圆弧随实时分贝能量 `pulseLevel` 呼吸外扩（避免被误解为普通语音输入）。
public struct BreezeAudioMatchIcon: View {
    @Environment(\.breezeThemePalette) private var palette

    public var tint: Color?
    public var pulseLevel: Float

    public init(tint: Color? = nil, pulseLevel: Float = 0) {
        self.tint = tint
        self.pulseLevel = pulseLevel
    }

    public var body: some View {
        let primary = tint ?? (palette.isDark ? Color(rgbHex: 0x5CA8FF) : palette.brandPrimary)
        let accent = tint ?? (palette.isDark ? Color(rgbHex: 0x2CE3C6) : palette.cyanAccent)
        let clampedPulse = CGFloat(min(max(pulseLevel, 0), 1))

        Canvas { context, size in
            let w = size.width
            let h = size.height
            let minDim = min(w, h)
            guard minDim > 2 else { return }

            let cx = w * 0.5
            let cy = h * 0.5
            let center = CGPoint(x: cx, y: cy)

            let shading: GraphicsContext.Shading = tint.map { .color($0) } ?? .linearGradient(
                Gradient(colors: [primary, accent]),
                startPoint: CGPoint(x: w * 0.12, y: h * 0.14),
                endPoint: CGPoint(x: w * 0.88, y: h * 0.86)
            )

            let innerStroke = max(minDim * 0.088, 1.4)
            let outerStroke = max(minDim * 0.078, 1.2)

            // 1. 内层对称声波弧
            let innerRadius = minDim * (0.295 + clampedPulse * 0.028)
            let innerOpacity = min(0.90 + Double(clampedPulse) * 0.10, 1.0)
            var leftInner = Path()
            leftInner.addArc(
                center: center,
                radius: innerRadius,
                startAngle: .degrees(144),
                endAngle: .degrees(216),
                clockwise: false
            )
            var rightInner = Path()
            rightInner.addArc(
                center: center,
                radius: innerRadius,
                startAngle: .degrees(-36),
                endAngle: .degrees(36),
                clockwise: false
            )
            context.drawLayer { layer in
                layer.opacity = innerOpacity
                layer.stroke(leftInner, with: shading, style: StrokeStyle(lineWidth: innerStroke, lineCap: .round))
                layer.stroke(rightInner, with: shading, style: StrokeStyle(lineWidth: innerStroke, lineCap: .round))
            }

            // 2. 外层柔和声波弧（拾音时随能量外扩提亮）
            let outerRadius = minDim * (0.425 + clampedPulse * 0.045)
            let outerOpacity = min(0.46 + Double(clampedPulse) * 0.42, 0.95)
            var leftOuter = Path()
            leftOuter.addArc(
                center: center,
                radius: outerRadius,
                startAngle: .degrees(138),
                endAngle: .degrees(222),
                clockwise: false
            )
            var rightOuter = Path()
            rightOuter.addArc(
                center: center,
                radius: outerRadius,
                startAngle: .degrees(-42),
                endAngle: .degrees(42),
                clockwise: false
            )
            context.drawLayer { layer in
                layer.opacity = outerOpacity
                layer.stroke(leftOuter, with: shading, style: StrokeStyle(lineWidth: outerStroke, lineCap: .round))
                layer.stroke(rightOuter, with: shading, style: StrokeStyle(lineWidth: outerStroke, lineCap: .round))
            }

            // 3. 中心圆润微斜实心音符头
            let headCenter = CGPoint(x: cx - minDim * 0.055, y: cy + minDim * 0.145)
            let headW = minDim * 0.215
            let headH = minDim * 0.165
            let headRect = CGRect(x: -headW * 0.5, y: -headH * 0.5, width: headW, height: headH)
            let headPath = Path(ellipseIn: headRect)
            context.drawLayer { layer in
                layer.translateBy(x: headCenter.x, y: headCenter.y)
                layer.rotate(by: .degrees(-20))
                layer.fill(headPath, with: shading)
            }

            // 4. 音符符干 + 微风舒展弧尾
            let stemX = headCenter.x + headW * 0.38
            let stemBottomY = headCenter.y - headH * 0.08
            let stemTopY = cy - minDim * 0.215
            let stemStroke = max(minDim * 0.095, 1.6)

            var notePath = Path()
            notePath.move(to: CGPoint(x: stemX, y: stemBottomY))
            notePath.addLine(to: CGPoint(x: stemX, y: stemTopY))
            notePath.addCurve(
                to: CGPoint(x: stemX + minDim * 0.155, y: stemTopY + minDim * 0.165),
                control1: CGPoint(x: stemX + minDim * 0.09, y: stemTopY + minDim * 0.02),
                control2: CGPoint(x: stemX + minDim * 0.15, y: stemTopY + minDim * 0.085)
            )
            context.stroke(
                notePath,
                with: shading,
                style: StrokeStyle(lineWidth: stemStroke, lineCap: .round, lineJoin: .round)
            )
        }
        .accessibilityHidden(true)
    }
}

/// 搜索页与发现页共用的无边框听歌识曲圆形入口按钮。
public struct BreezeAudioMatchEntryButton: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark

    public var containerSize: CGFloat
    public var iconSize: CGFloat
    public var action: () -> Void

    public init(
        containerSize: CGFloat = 44,
        iconSize: CGFloat = 22,
        action: @escaping () -> Void
    ) {
        self.containerSize = containerSize
        self.iconSize = iconSize
        self.action = action
    }

    public var body: some View {
        Button {
            BreezeHaptics.lightImpact()
            action()
        } label: {
            ZStack {
                Circle()
                    .fill(palette.cardSurface)
                BreezeAudioMatchIcon()
                    .frame(width: iconSize, height: iconSize)
            }
            .frame(width: containerSize, height: containerSize)
            .shadow(
                color: isDark ? Color.clear : Color(rgbHex: 0x0F1D33, alpha: 0.055),
                radius: 10,
                x: 0,
                y: 3
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.92))
        .accessibilityLabel("听歌识曲")
        .accessibilityHint("轻点立即聆听周围旋律并识别歌曲")
    }
}

// MARK: - AudioRecognizeView (Immersive Recognition Stage)

/// 沉浸式「听歌识曲」独立舞台页面：
/// - `TimelineView(.animation)` 120Hz 实时分贝能量声波涟漪与 12 秒进度圆弧；
/// - 麦克风权限缺失或应用内关闭时展示透明引导，支持一键跳转 iOS 系统设置或重开开关；
/// - 识别成功呈现最佳匹配大卡、多版本候选列表与最近 20 条本地历史抽屉（零云上传）；
/// - 严格绑定 `.onDisappear` 与 `scenePhase != .active` 瞬间释放麦克风并还原 `.playback` 音频会话。
public struct AudioRecognizeView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: AudioRecognizeViewModel
    public var currentSong: Song?
    public var autoStartOnAppear: Bool
    public var onBack: (() -> Void)?
    public var onSongClick: (Song, [Song]) -> Void
    public var onPlayNext: (Song) -> Void
    public var onSongMoreClick: (Song) -> Void
    public var onOpenSearch: () -> Void
    public var onEnableInAppMicrophoneSwitch: (() -> Void)?

    @State private var didTriggerInitialAutoStart = false
    @State private var showHistorySheet = false
    @State private var inlineFeedbackBanner: String?

    public init(
        viewModel: AudioRecognizeViewModel,
        currentSong: Song? = nil,
        autoStartOnAppear: Bool = true,
        onBack: (() -> Void)? = nil,
        onSongClick: @escaping (Song, [Song]) -> Void = { _, _ in },
        onPlayNext: @escaping (Song) -> Void = { _ in },
        onSongMoreClick: @escaping (Song) -> Void = { _ in },
        onOpenSearch: @escaping () -> Void = {},
        onEnableInAppMicrophoneSwitch: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.currentSong = currentSong
        self.autoStartOnAppear = autoStartOnAppear
        self.onBack = onBack
        self.onSongClick = onSongClick
        self.onPlayNext = onPlayNext
        self.onSongMoreClick = onSongMoreClick
        self.onOpenSearch = onOpenSearch
        self.onEnableInAppMicrophoneSwitch = onEnableInAppMicrophoneSwitch
    }

    public var body: some View {
        BreezeStageBackground {
            VStack(spacing: 0) {
                topNavigationHeader

                if let banner = inlineFeedbackBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(palette.amberAccent)
                        Text(banner)
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Button {
                            inlineFeedbackBanner = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundStyle(palette.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(palette.amberAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                }

                if adaptiveLayout.useTwoPaneDetailLayout {
                    wideTwoPaneStage
                } else {
                    compactSingleColumnStage
                }
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            viewModel.ensureHistoryLoaded()
            if autoStartOnAppear && !didTriggerInitialAutoStart {
                didTriggerInitialAutoStart = true
                viewModel.requestPermissionAndStart()
            }
        }
        .onDisappear {
            // 离页瞬间释放麦克风并还原 .playback 会话
            viewModel.stopListening(resetToIdle: false)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                // 切后台 / 多任务视图瞬间释放硬件麦克风
                viewModel.handleBackgroundTransition()
            } else {
                viewModel.refreshPermissionAfterForegroundReturn()
            }
        }
        .onChange(of: viewModel.phase) { _, newPhase in
            if newPhase == .matched {
                BreezeHaptics.success()
            } else if newPhase == .noMatch || newPhase == .error {
                BreezeHaptics.warning()
            }
        }
        .sheet(isPresented: $showHistorySheet) {
            BreezeStageBackground {
                RecognizedHistoryDrawerSheet(
                    records: viewModel.recentHistory,
                    currentSong: currentSong,
                    onSongClick: { song, list in
                        showHistorySheet = false
                        onSongClick(song, list)
                    },
                    onMoreClick: { song in
                        showHistorySheet = false
                        onSongMoreClick(song)
                    },
                    onRemove: { record in
                        viewModel.removeHistoryRecord(record)
                    },
                    onClearAll: {
                        viewModel.clearHistory()
                    },
                    onClose: {
                        showHistorySheet = false
                    }
                )
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 12)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
    }

    // MARK: - Top Navigation Header (Borderless Minimal)

    private var topNavigationHeader: some View {
        HStack(spacing: 10) {
            Button {
                BreezeHaptics.selection()
                viewModel.stopListening(resetToIdle: false)
                if let onBack {
                    onBack()
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 44, height: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
            .accessibilityLabel(breezeText("返回", "Back", isEnglish: isEnglish))

            Text(breezeText("听歌识曲", "Song Recognition", isEnglish: isEnglish))
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundStyle(palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                BreezeHaptics.lightImpact()
                showHistorySheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 15, weight: .semibold))
                    if !viewModel.recentHistory.isEmpty {
                        Text("\(viewModel.recentHistory.count)")
                            .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                    }
                }
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
            .accessibilityLabel(breezeText("最近识曲历史", "Recognition History", isEnglish: isEnglish))

            Button {
                BreezeHaptics.selection()
                viewModel.stopListening(resetToIdle: false)
                onOpenSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
            .accessibilityLabel("文字搜歌")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: - Responsive Stages

    private var wideTwoPaneStage: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack {
                Spacer(minLength: 8)
                primaryStagePanel
                Spacer(minLength: 8)
            }
            .frame(maxWidth: .infinity)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if viewModel.phase == .matched, let best = viewModel.bestMatch {
                        bestMatchHeroCard(best)
                        otherCandidatesSection
                    } else {
                        recognizeTipsCard
                    }
                    inlineRecentHistorySection
                }
                .padding(.vertical, 12)
                .padding(.bottom, 32)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 24)
    }

    private var compactSingleColumnStage: some View {
        ScrollView {
            VStack(spacing: 20) {
                if viewModel.phase == .matched, let best = viewModel.bestMatch {
                    bestMatchHeroCard(best)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                    otherCandidatesSection
                } else {
                    primaryStagePanel
                        .transition(.opacity)
                }

                if !viewModel.recentHistory.isEmpty {
                    inlineRecentHistorySection
                } else if viewModel.phase == .listening || viewModel.phase == .idle {
                    recognizeTipsCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 40)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .animation(BreezeMotion.resolved(BreezeMotion.spatialPageEnter, reducedMotion: reduceMotion), value: viewModel.phase)
    }

    // MARK: - 120Hz Ripple + Core Sonic Button Stage

    private var primaryStagePanel: some View {
        let isBlocked = viewModel.phase == .permissionRequired || viewModel.phase == .permissionDisabledInApp
        let animateWave = viewModel.isRecognizingActive && scenePhase == .active && !reduceMotion

        return VStack(spacing: 12) {
            ZStack {
                TimelineView(.animation(paused: !animateWave)) { timeline in
                    let timeSec = timeline.date.timeIntervalSinceReferenceDate
                    let wavePhase = animateWave ? (timeSec.truncatingRemainder(dividingBy: 2.4) / 2.4) : 0.0
                    let progress = viewModel.maxDurationMs > 0
                        ? min(max(Double(viewModel.elapsedMs) / Double(viewModel.maxDurationMs), 0), 1)
                        : 0

                    Canvas { context, size in
                        let w = size.width
                        let h = size.height
                        let center = CGPoint(x: w * 0.5, y: h * 0.5)
                        let minDim = min(w, h)
                        let coreR = minDim * 0.23
                        let maxR = minDim * 0.48
                        let level = CGFloat(viewModel.audioLevel)

                        // 1. 3 层随分贝实时扩放的声波涟漪
                        if viewModel.isRecognizingActive {
                            for i in 0 ..< 3 {
                                let p = (wavePhase + Double(i) / 3.0).truncatingRemainder(dividingBy: 1.0)
                                let radius = coreR + (maxR - coreR) * CGFloat(p) + level * 14.0
                                let alpha = (1.0 - p) * (0.28 + Double(level) * 0.36)
                                let color = i % 2 == 0 ? palette.brandPrimary : palette.cyanAccent
                                let ring = Path(ellipseIn: CGRect(
                                    x: center.x - radius,
                                    y: center.y - radius,
                                    width: radius * 2,
                                    height: radius * 2
                                ))
                                context.stroke(
                                    ring,
                                    with: .color(color.opacity(alpha)),
                                    style: StrokeStyle(lineWidth: 2.0 + CGFloat(1.0 - p) * 2.2)
                                )
                            }

                            // 2. 外圈柔和底轨 + 12 秒流光进度弧
                            let trackR = coreR + 18.0
                            let trackRect = CGRect(
                                x: center.x - trackR,
                                y: center.y - trackR,
                                width: trackR * 2,
                                height: trackR * 2
                            )
                            context.stroke(
                                Path(ellipseIn: trackRect),
                                with: .color(palette.textPrimary.opacity(palette.isDark ? 0.12 : 0.09)),
                                style: StrokeStyle(lineWidth: 3.5)
                            )

                            if progress > 0.005 {
                                var arcPath = Path()
                                arcPath.addArc(
                                    center: center,
                                    radius: trackR,
                                    startAngle: .degrees(-90),
                                    endAngle: .degrees(-90 + 360 * progress),
                                    clockwise: false
                                )
                                context.stroke(
                                    arcPath,
                                    with: .linearGradient(
                                        Gradient(colors: [palette.brandPrimary, palette.cyanAccent]),
                                        startPoint: CGPoint(x: center.x - trackR, y: center.y - trackR),
                                        endPoint: CGPoint(x: center.x + trackR, y: center.y + trackR)
                                    ),
                                    style: StrokeStyle(lineWidth: 4.0, lineCap: .round)
                                )
                            }
                        } else {
                            // 静态微光装饰双环
                            for idx in 0 ..< 2 {
                                let r = coreR + CGFloat(idx + 1) * 22
                                let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                                context.stroke(
                                    ring,
                                    with: .color(palette.brandPrimary.opacity(idx == 0 ? 0.16 : 0.08)),
                                    style: StrokeStyle(lineWidth: 1.4)
                                )
                            }
                        }
                    }
                }

                // 中央核心按钮（响应分贝轻微呼吸）
                let breathScale: CGFloat = (viewModel.phase == .listening && !reduceMotion)
                    ? (1.0 + CGFloat(min(max(viewModel.audioLevel, 0), 1)) * 0.07)
                    : 1.0

                Button {
                    handleCoreButtonTap()
                } label: {
                    ZStack {
                        Circle()
                            .fill(coreButtonGradient(isBlocked: isBlocked))
                            .frame(width: 112, height: 112)
                            .shadow(
                                color: (isBlocked ? palette.coralAccent : palette.brandPrimary).opacity(0.36),
                                radius: 18,
                                x: 0,
                                y: 8
                            )

                        if isBlocked {
                            Image(systemName: "mic.slash.fill")
                                .font(.system(size: 38, weight: .bold))
                                .foregroundStyle(.white)
                        } else if viewModel.phase == .matching {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(1.35)
                        } else {
                            BreezeAudioMatchIcon(
                                tint: .white,
                                pulseLevel: viewModel.phase == .listening ? viewModel.audioLevel : 0
                            )
                            .frame(width: 54, height: 54)
                        }
                    }
                    .scaleEffect(breathScale)
                    .animation(.easeOut(duration: 0.08), value: breathScale)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(viewModel.phase == .listening ? "立即识别当前音频" : "开始听歌识曲")
            }
            .frame(width: 248, height: 248)

            // 主状态标题 + 等宽秒表读数
            HStack(spacing: 8) {
                Text(viewModel.statusHint)
                    .breezeFont(.titleLarge)
                    .foregroundStyle(palette.textPrimary)
                    .multilineTextAlignment(.center)

                if viewModel.phase == .listening {
                    let sec = Double(viewModel.elapsedMs) / 1000.0
                    Text(String(format: "%.1fs / 12s", sec))
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(palette.cyanAccent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(palette.cyanAccent.opacity(0.15), in: Capsule())
                }
            }

            Text(viewModel.subHint)
                .breezeFont(.bodySmall)
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)

            stageActionButtons
                .padding(.top, 8)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var stageActionButtons: some View {
        switch viewModel.phase {
        case .listening:
            HStack(spacing: 12) {
                Button {
                    BreezeHaptics.selection()
                    viewModel.stopListening(resetToIdle: true)
                } label: {
                    Label("取消", systemImage: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textSecondary)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(palette.cardSurface, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    BreezeHaptics.mediumImpact()
                    if !viewModel.finishEarlyAndMatch() {
                        inlineFeedbackBanner = "请至少聆听 2.2 秒后再立即识别"
                    }
                } label: {
                    Label("立即识别", systemImage: "waveform.and.magnifyingglass")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 11)
                        .background(palette.brandPrimary, in: Capsule())
                }
                .buttonStyle(.plain)
            }

        case .permissionRequired:
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        BreezeHaptics.mediumImpact()
                        viewModel.requestPermissionAndStart()
                    } label: {
                        Text("重新请求权限")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(palette.brandPrimary, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        BreezeHaptics.lightImpact()
                        openSystemAppSettings()
                    } label: {
                        Label("打开系统设置", systemImage: "gearshape.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(palette.cardSurface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Text("透明隐私承诺：麦克风采集的 8kHz 音频仅驻留内存（上限 192KB）用于当次识曲，绝不落盘或后台偷偷录音。")
                    .breezeFont(.labelSmall)
                    .foregroundStyle(palette.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }

        case .permissionDisabledInApp:
            Button {
                BreezeHaptics.mediumImpact()
                if let onEnableInAppMicrophoneSwitch {
                    onEnableInAppMicrophoneSwitch()
                } else {
                    viewModel.requestPermissionAndStart()
                }
            } label: {
                Label("开启麦克风权限并开始识曲", systemImage: "mic.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(palette.brandPrimary, in: Capsule())
            }
            .buttonStyle(.plain)

        case .noMatch, .error:
            HStack(spacing: 12) {
                Button {
                    BreezeHaptics.mediumImpact()
                    viewModel.requestPermissionAndStart()
                } label: {
                    Label("再听一次", systemImage: "arrow.clockwise")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 11)
                        .background(palette.brandPrimary, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    BreezeHaptics.selection()
                    viewModel.stopListening(resetToIdle: false)
                    onOpenSearch()
                } label: {
                    Label("改用文字搜歌", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(palette.cardSurface, in: Capsule())
                }
                .buttonStyle(.plain)
            }

        case .idle:
            Button {
                BreezeHaptics.mediumImpact()
                viewModel.requestPermissionAndStart()
            } label: {
                Label("开始听歌识曲", systemImage: "waveform")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(palette.brandPrimary, in: Capsule())
            }
            .buttonStyle(.plain)

        case .matching, .matched:
            EmptyView()
        }
    }

    // MARK: - Best Match Hero Card & Other Candidates

    private func bestMatchHeroCard(_ best: AudioMatchCandidate) -> some View {
        let song = best.song
        let allSongs = viewModel.candidates.map(\.song)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Label("最佳匹配", systemImage: "checkmark.seal.fill")
                    .font(.caption.bold())
                    .foregroundStyle(palette.mintAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(palette.mintAccent.opacity(0.16), in: Capsule())

                if best.confidencePercent > 0 {
                    Text("匹配度 \(best.confidencePercent)%")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(palette.brandPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(palette.brandPrimary.opacity(0.14), in: Capsule())
                }

                Spacer()

                if viewModel.serverTimeMs > 0 {
                    Text("耗时 \(viewModel.serverTimeMs)ms")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.textTertiary)
                }
            }

            HStack(spacing: 14) {
                RecognizeArtworkThumbnail(urlString: song.coverUrl, size: 78, cornerRadius: 18)

                VStack(alignment: .leading, spacing: 5) {
                    Text(song.title)
                        .breezeFont(.titleLarge)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(2)

                    Text(song.artist.isEmpty ? "未知歌手" : song.artist)
                        .breezeFont(.bodyMedium)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if !song.album.isEmpty {
                            Text("《\(song.album)》")
                                .breezeFont(.labelSmall)
                                .foregroundStyle(palette.textTertiary)
                                .lineLimit(1)
                        }
                        if song.isHiRes || song.isLossless {
                            Text(song.highestQuality.shortBadge)
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(song.isHiRes ? palette.vipGold : palette.mintAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    (song.isHiRes ? palette.vipGold : palette.mintAccent).opacity(0.15),
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                Button {
                    BreezeHaptics.mediumImpact()
                    onSongClick(song, allSongs)
                } label: {
                    Label("立即播放", systemImage: "play.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(palette.brandPrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    BreezeHaptics.lightImpact()
                    onPlayNext(song)
                    inlineFeedbackBanner = "已将《\(song.title)》加入下一首播放"
                } label: {
                    Image(systemName: "text.insert")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 44, height: 42)
                        .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一首播放")

                Button {
                    BreezeHaptics.selection()
                    onSongMoreClick(song)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 44, height: 42)
                        .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多操作")
            }

            Button {
                BreezeHaptics.lightImpact()
                viewModel.requestPermissionAndStart()
            } label: {
                Label("继续识别下一首", systemImage: "waveform.badge.plus")
                    .font(.footnote.bold())
                    .foregroundStyle(palette.brandPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(palette.brandPrimary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    @ViewBuilder
    private var otherCandidatesSection: some View {
        let others = Array(viewModel.candidates.dropFirst())
        if !others.isEmpty {
            let allSongs = viewModel.candidates.map(\.song)
            VStack(alignment: .leading, spacing: 10) {
                Text("更多相似版本 (\(others.count))")
                    .breezeFont(.titleMedium)
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 4)

                VStack(spacing: 8) {
                    ForEach(others) { cand in
                        HStack(spacing: 12) {
                            RecognizeArtworkThumbnail(urlString: cand.song.coverUrl, size: 46, cornerRadius: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cand.song.title)
                                    .breezeFont(.bodyLarge)
                                    .foregroundStyle(isSongPlaying(cand.song) ? palette.brandPrimary : palette.textPrimary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(cand.song.artist)
                                        .breezeFont(.bodySmall)
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                    if cand.confidencePercent > 0 {
                                        Text("\(cand.confidencePercent)%")
                                            .font(.caption2.bold().monospacedDigit())
                                            .foregroundStyle(palette.cyanAccent)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                onSongMoreClick(cand.song)
                            } label: {
                                Image(systemName: "ellipsis")
                                    .foregroundStyle(palette.textSecondary)
                                    .frame(width: 32, height: 32)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            BreezeHaptics.selection()
                            onSongClick(cand.song, allSongs)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Local 20-Item History Preview & Tips Card

    private var inlineRecentHistorySection: some View {
        let records = viewModel.recentHistory
        let histSongs = records.map(\.song)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("最近识曲 (\(records.count)/20)")
                        .breezeFont(.titleMedium)
                        .foregroundStyle(palette.textPrimary)
                    Text("仅保存在本机，绝不上传云端")
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.textTertiary)
                }
                Spacer()
                if records.count > 5 {
                    Button("全部") {
                        showHistorySheet = true
                    }
                    .font(.caption.bold())
                    .foregroundStyle(palette.brandPrimary)
                }
                if !records.isEmpty {
                    Button("清空") {
                        BreezeHaptics.lightImpact()
                        viewModel.clearHistory()
                    }
                    .font(.caption.bold())
                    .foregroundStyle(palette.textSecondary)
                }
            }
            .padding(.horizontal, 4)

            if records.isEmpty {
                Text("暂无本机识曲历史记录")
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                VStack(spacing: 8) {
                    ForEach(records.prefix(6)) { record in
                        RecognizedHistoryRowView(
                            record: record,
                            isPlaying: isSongPlaying(record.song),
                            onTap: {
                                BreezeHaptics.selection()
                                onSongClick(record.song, histSongs)
                            },
                            onMore: { onSongMoreClick(record.song) },
                            onDelete: { viewModel.removeHistoryRecord(record) }
                        )
                    }
                }
            }
        }
    }

    private var recognizeTipsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("提高识别率小贴士", systemImage: "sparkles")
                .breezeFont(.titleSmall)
                .foregroundStyle(palette.brandPrimary)

            tipRow(symbol: "speaker.wave.2.fill", text: "将手机麦克风靠近播放音乐的扬声器或电视，减少背景人声干扰。")
            tipRow(symbol: "bolt.fill", text: "系统将在 3.6s / 6.6s / 9.6s / 12s 自动流式递进比对，命中高置信度即刻停录出歌。")
            tipRow(symbol: "lock.shield.fill", text: "无需登录账号即可使用，录音数据全程仅驻留内存并在离页/切后台瞬间彻底释放。")
        }
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func tipRow(symbol: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.cyanAccent)
                .frame(width: 20)
            Text(text)
                .breezeFont(.bodySmall)
                .foregroundStyle(palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Helpers

    private func coreButtonGradient(isBlocked: Bool) -> LinearGradient {
        if isBlocked {
            return LinearGradient(
                colors: [palette.amberAccent, palette.coralAccent],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        if viewModel.phase == .error || viewModel.phase == .noMatch {
            return LinearGradient(
                colors: [palette.brandPrimaryDark, palette.brandPrimary],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [palette.brandPrimary, palette.cyanAccent],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func handleCoreButtonTap() {
        switch viewModel.phase {
        case .listening:
            BreezeHaptics.mediumImpact()
            if !viewModel.finishEarlyAndMatch() {
                inlineFeedbackBanner = "请至少聆听 2.2 秒后再立即识别"
            }
        case .matching:
            break
        case .permissionDisabledInApp:
            BreezeHaptics.mediumImpact()
            if let onEnableInAppMicrophoneSwitch {
                onEnableInAppMicrophoneSwitch()
            } else {
                viewModel.requestPermissionAndStart()
            }
        default:
            BreezeHaptics.mediumImpact()
            viewModel.requestPermissionAndStart()
        }
    }

    private func isSongPlaying(_ song: Song) -> Bool {
        guard let currentSong else { return false }
        if currentSong.id == song.id { return true }
        return !currentSong.hash.isEmpty && currentSong.hash.caseInsensitiveCompare(song.hash) == .orderedSame
    }

    private func openSystemAppSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #endif
    }
}

// MARK: - Supporting Views (History Row, Drawer Sheet, Artwork Thumbnail)

private struct RecognizedHistoryRowView: View {
    @Environment(\.breezeThemePalette) private var palette

    let record: RecognizedSongRecord
    let isPlaying: Bool
    let onTap: () -> Void
    let onMore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            RecognizeArtworkThumbnail(urlString: record.song.coverUrl, size: 46, cornerRadius: 11)

            VStack(alignment: .leading, spacing: 3) {
                Text(record.song.title)
                    .breezeFont(.bodyLarge)
                    .foregroundStyle(isPlaying ? palette.brandPrimary : palette.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(record.song.artist)
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                    Text("·")
                        .foregroundStyle(palette.textTertiary)
                    Text(formatRecognizeTimestamp(record.recognizedAtMs))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onMore) {
                Image(systemName: "ellipsis")
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(palette.textTertiary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除该条识曲记录")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }

    private func formatRecognizeTimestamp(_ epochMs: Int64) -> String {
        guard epochMs > 0 else { return "刚刚" }
        let date = Date(timeIntervalSince1970: Double(epochMs) / 1000.0)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

private struct RecognizedHistoryDrawerSheet: View {
    @Environment(\.breezeThemePalette) private var palette

    let records: [RecognizedSongRecord]
    let currentSong: Song?
    let onSongClick: (Song, [Song]) -> Void
    let onMoreClick: (Song) -> Void
    let onRemove: (RecognizedSongRecord) -> Void
    let onClearAll: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("最近识曲 (\(records.count)/20)")
                    .font(.system(size: 17, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.textPrimary)

                Spacer()

                if !records.isEmpty {
                    Button {
                        BreezeHaptics.lightImpact()
                        onClearAll()
                    } label: {
                        Text("清空")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.coralAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.coralAccent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                }

                Button {
                    BreezeHaptics.lightImpact()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(palette.surfaceVariant, in: Circle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
            }
            .padding(.top, 2)

            if records.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "waveform.and.magnifyingglass")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(palette.textTertiary)
                    Text("暂无识曲记录")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                    Text("成功识别的歌曲会自动保存在本机（上限 20 条，零云端上传）。")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textTertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                let allSongs = records.map(\.song)
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        ForEach(records) { record in
                            let playing = currentSong?.id == record.song.id
                            RecognizedHistoryRowView(
                                record: record,
                                isPlaying: playing,
                                onTap: { onSongClick(record.song, allSongs) },
                                onMore: { onMoreClick(record.song) },
                                onDelete: { onRemove(record) }
                            )
                        }

                        Text("全部识曲记录仅存储于当前设备沙盒，不会上传至任何服务器。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.textTertiary)
                            .padding(.top, 8)
                            .padding(.bottom, 6)
                    }
                }
                .frame(maxHeight: 420)
            }
        }
    }
}

private struct RecognizeArtworkThumbnail: View {
    @Environment(\.breezeThemePalette) private var palette

    let urlString: String
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        let resolvedURL = URL(string: upgradeCover(urlString))
        Group {
            if let resolvedURL {
                AsyncImage(url: resolvedURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [palette.brandPrimary.opacity(0.28), palette.cyanAccent.opacity(0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: size * 0.36, weight: .bold))
                .foregroundStyle(palette.brandPrimary)
        }
    }

    private func upgradeCover(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed
            .replacingOccurrences(of: "http://", with: "https://")
            .replacingOccurrences(of: "{size}", with: "240")
    }
}
