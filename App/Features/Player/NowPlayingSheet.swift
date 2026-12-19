import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - ActivePlayerSubSheet (Single-Source Modal Router Preventing Multi-Sheet Collisions)

private enum ActivePlayerSubSheet: String, Identifiable {
    case queue
    case more
    case quality
    case speedPitch
    case sleepTimer
    case songDetail
    case songDownload
    case lyricSettings
    case lyricPoster
    case hdArtwork
    case audioEffect
    case focusPod

    var id: String { rawValue }
}

private enum PendingPlayerChainedAction: Equatable {
    case subSheet(ActivePlayerSubSheet)
    case hdArtwork
    case carDrivingMode
}

// MARK: - NowPlayingSheet (Flagship Full-Screen Stage: Portrait Cover ↔ Lyrics + Landscape/iPad Dual-Pane)

/// 旗舰全屏播放舞台（同时内置竖屏「封面舞台 ↔ 全屏逐字歌词」空间景深切换与 iPhone 横屏 / iPad 合并式宽屏双栏舞台）。
///
/// 核心架构契约：
/// - 挂载 `BreezeAmbientBackgroundView`（4 款 GPU/Metal 动态背景 + 680ms OKLab 溶色 + 0 FPS 停帧门控）
///   与 `.breezeAnimatedCoverColorRoles(...)`（480ms OKLab 界面色平稳溶解）；
/// - 竖屏封面 ↔ 歌词采用 `ZStack` + `@State showLyricView` 确定性景深转场，杜绝翻页手势冲突与状态脱节；
/// - 严格遵循安卓对齐顶栏（左返回、中歌名/歌手/路由+音质微胶囊、右分享；仅车载激活态展示车载胶囊，默认路由胶囊透明叠加原生 AirPlay 路由选择器）；
/// - 缓存 `lastActiveSong` 防止清空队列退场瞬间闪烁，集齐全部配套弹窗工作台。
public struct NowPlayingSheet: View {
    public let bindings: PlayerStageBindings
    public let isPresented: Bool
    public let onDismiss: () -> Void

    @Environment(\.breezeThemePalette) private var themePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var lastActiveSong: Song?
    @State private var extractedPalette: CoverMeshColors = .defaultStatic
    @State private var showLyricView: Bool = false
    @State private var forceLandscapePreview: Bool = false
    @State private var landscapePreferVinyl: Bool = true
    @State private var activeSubSheet: ActivePlayerSubSheet?
    @State private var pendingChainedAction: PendingPlayerChainedAction?
    @State private var showHdArtworkCover: Bool = false
    @State private var dismissDragOffsetY: CGFloat = 0
    @State private var isDismissDragging: Bool = false
    @State private var routeMonitor = PlayerAudioRouteMonitor()

    public init(
        bindings: PlayerStageBindings,
        isPresented: Bool = true,
        onDismiss: @escaping () -> Void
    ) {
        self.bindings = bindings
        self.isPresented = isPresented
        self.onDismiss = onDismiss
    }

    public init(
        viewModel: any PlayerStageViewModelProtocol,
        isPresented: Bool = true,
        onDismiss: @escaping () -> Void
    ) {
        self.init(
            bindings: PlayerStageBindings(viewModel: viewModel),
            isPresented: isPresented,
            onDismiss: onDismiss
        )
    }

    private var activeSong: Song? {
        bindings.state.currentSong ?? lastActiveSong
    }

    public var body: some View {
        let state = bindings.state
        let resolvedPalette = state.dynamicCoverAccentEnabled ? extractedPalette : CoverMeshColors.defaultStatic
        let targetRoles = CoverColorRolesEngine.resolveRoles(
            seed: state.dynamicCoverAccentEnabled ? resolvedPalette.dominantAccentSRGB : themePalette.brandPrimarySRGB,
            isDark: true
        )

        NowPlayingStageInner(
            song: activeSong,
            bindings: bindings,
            meshColors: resolvedPalette,
            isPresented: isPresented,
            showLyricView: $showLyricView,
            forceLandscapePreview: $forceLandscapePreview,
            landscapePreferVinyl: $landscapePreferVinyl,
            activeSubSheet: $activeSubSheet,
            pendingChainedAction: $pendingChainedAction,
            showHdArtworkCover: $showHdArtworkCover,
            dismissDragOffsetY: $dismissDragOffsetY,
            isDismissDragging: $isDismissDragging,
            routeMonitor: routeMonitor,
            onDismiss: onDismiss
        )
        .breezeAnimatedCoverColorRoles(targetRoles: targetRoles)
        .onAppear {
            if let song = state.currentSong {
                lastActiveSong = song
            }
            landscapePreferVinyl = state.coverStyle != .square
        }
        .onChange(of: state.currentSong) { _, newSong in
            if let newSong {
                lastActiveSong = newSong
            }
        }
        .task(id: "\(activeSong?.coverUrl ?? "")_\(state.dynamicCoverAccentEnabled)") {
            await resolveCoverPalette(url: activeSong?.coverUrl, enabled: state.dynamicCoverAccentEnabled)
        }
    }

    private func resolveCoverPalette(url: String?, enabled: Bool) async {
        guard enabled, let url, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            extractedPalette = .defaultStatic
            return
        }
        if let hit = CoverPaletteExtractor.shared.resolveCachedSync(for: url) {
            extractedPalette = hit
            return
        }
        let upgraded = PlayerFormatting.upgradeCoverURL(url, sizeToken: "150")
        if let parsed = await CoverPaletteExtractor.shared.extractAsync(from: upgraded) {
            guard !Task.isCancelled else { return }
            extractedPalette = parsed
        }
    }
}

// MARK: - NowPlayingStageInner (Consumes Live 480ms OKLab Animated CoverColorRoles)

private struct NowPlayingStageInner: View {
    let song: Song?
    let bindings: PlayerStageBindings
    let meshColors: CoverMeshColors
    let isPresented: Bool
    @Binding var showLyricView: Bool
    @Binding var forceLandscapePreview: Bool
    @Binding var landscapePreferVinyl: Bool
    @Binding var activeSubSheet: ActivePlayerSubSheet?
    @Binding var pendingChainedAction: PendingPlayerChainedAction?
    @Binding var showHdArtworkCover: Bool
    @Binding var dismissDragOffsetY: CGFloat
    @Binding var isDismissDragging: Bool
    let routeMonitor: PlayerAudioRouteMonitor
    let onDismiss: () -> Void

    @Environment(\.breezeCoverColorRoles) private var roles
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @Namespace private var playerStageNamespace

    @State private var favoriteBurstScale: CGFloat = 1.0
    @State private var isDismissAnimatingOut: Bool = false
    @State private var stageViewportHeight: CGFloat = 844

    var body: some View {
        let state = bindings.state
        let isImmersiveMode = state.coverStyle == .immersive
        let immersiveInk = ImmersiveInkPalette.resolve(from: meshColors)

        let positiveDragY = max(0, dismissDragOffsetY)
        let dragProgress = min(max(Double(positiveDragY) / 360.0, 0), 1)
        let dragScale: CGFloat = (isDismissDragging && positiveDragY > 0)
            ? CGFloat(1.0 - dragProgress * 0.045)
            : 1.0

        GeometryReader { geo in
            let isNaturallyWide = geo.size.width > geo.size.height && geo.size.width >= 560
            let isWideDualPane = isNaturallyWide || forceLandscapePreview
            let needsForcedRotation = !isNaturallyWide && forceLandscapePreview
            let showLyricOverlay = !isWideDualPane && showLyricView
            let useImmersiveForeground = isImmersiveMode && !isWideDualPane && !showLyricOverlay
            let dragCornerRadius: CGFloat = (!needsForcedRotation && (isDismissDragging || isDismissAnimatingOut) && positiveDragY > 1)
                ? CGFloat(min(38.0, positiveDragY * 0.34))
                : 0

            let topPrimaryInk = useImmersiveForeground ? immersiveInk.topPrimary : Color.white
            let topSecondaryInk = useImmersiveForeground ? immersiveInk.topSecondary : Color.white.opacity(0.68)

            let bottomPrimaryInk = useImmersiveForeground ? immersiveInk.bottomPrimary : Color.white
            let bottomSecondaryInk = useImmersiveForeground ? immersiveInk.bottomSecondary : Color.white.opacity(0.68)
            let bottomTrackBg = useImmersiveForeground ? immersiveInk.bottomTrackBg : Color.white.opacity(0.22)
            let stageAccent = useImmersiveForeground ? immersiveInk.bottomAccent : roles.controlAccent

            ZStack {
                // 1. 底层动态舞台背景（铺满顶部状态栏与底部 Home Indicator 安全区）
                Color(rgbHex: 0x070B14)
                    .ignoresSafeArea()

                if isImmersiveMode && !isWideDualPane {
                    ImmersiveFadeCoverStageView(
                        coverUrl: song?.coverUrl ?? "",
                        palette: meshColors,
                        showLyricOverlay: showLyricOverlay,
                        lyricDimAlpha: Double(state.lyricPreferences.backgroundDim),
                        topSafeInset: geo.safeAreaInsets.top
                    )
                    .ignoresSafeArea()
                } else {
                    BreezeAmbientBackgroundView(
                        style: state.backgroundStyle,
                        palette: meshColors,
                        isPlaying: state.isPlaying,
                        isVisible: isPresented,
                        isObscured: activeSubSheet != nil || showHdArtworkCover,
                        showLyricOverlay: showLyricOverlay || isWideDualPane,
                        lyricDimAlpha: Double(state.lyricPreferences.backgroundDim),
                        focalNormCenter: isWideDualPane ? CGPoint(x: 0.28, y: 0.48) : CGPoint(x: 0.50, y: 0.37),
                        rhythmEnergy: state.backgroundStyle == .rhythmHalo ? bindings.actions.rhythmEnergyProvider() : nil,
                        preferIOS18MeshGradient: true
                    ) {
                        PlayerArtworkImage(
                            urlString: song?.coverUrl ?? "",
                            sizeToken: "480",
                            accentColor: roles.primary,
                            placeholderSymbolSize: 48
                        )
                    }
                    .ignoresSafeArea()
                }

                // 2. 前景核心交互舞台（自然横屏 / 强制宽幅预览 / 竖屏封面 ↔ 歌词）
                if isWideDualPane {
                    if needsForcedRotation {
                        let rotatedSize = CGSize(width: geo.size.height, height: geo.size.width)
                        landscapeDualPaneStage(
                            stageSize: rotatedSize,
                            state: state,
                            stageAccent: roles.controlAccent,
                            isForcedLandscape: true
                        )
                        .frame(width: rotatedSize.width, height: rotatedSize.height)
                        .rotationEffect(.degrees(90))
                        .frame(width: geo.size.width, height: geo.size.height)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                    } else {
                        landscapeDualPaneStage(
                            stageSize: geo.size,
                            state: state,
                            stageAccent: roles.controlAccent,
                            isForcedLandscape: false
                        )
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                    }
                } else {
                    portraitStage(
                        geo: geo,
                        state: state,
                        isImmersiveMode: isImmersiveMode,
                        isLightBottomSurface: useImmersiveForeground && immersiveInk.isLightBottom,
                        topPrimaryInk: topPrimaryInk,
                        topSecondaryInk: topSecondaryInk,
                        bottomPrimaryInk: bottomPrimaryInk,
                        bottomSecondaryInk: bottomSecondaryInk,
                        bottomTrackBg: bottomTrackBg,
                        stageAccent: stageAccent
                    )
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .breezeConditionalRoundedMask(cornerRadius: dragCornerRadius)
            .scaleEffect(dragScale)
            .offset(y: needsForcedRotation ? 0 : dismissDragOffsetY)
            .preferredColorScheme(useImmersiveForeground && immersiveInk.isLightTop ? .light : .dark)
            .onAppear {
                stageViewportHeight = max(geo.size.height, 640)
            }
            .onChange(of: geo.size.height) { _, newHeight in
                if newHeight > 200 {
                    stageViewportHeight = newHeight
                }
            }
            .onChange(of: isNaturallyWide) { _, wide in
                if wide && forceLandscapePreview {
                    forceLandscapePreview = false
                }
            }
        }
        .sheet(item: $activeSubSheet, onDismiss: flushPendingChainedAction) { sheet in
            subSheetDestination(for: sheet)
                .presentationDetents(detentsForSubSheet(sheet))
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .breezePlayerSubSheetSizing(for: sheet)
        }
        .fullScreenCover(isPresented: $showHdArtworkCover) {
            if let song {
                HdArtworkPreviewSheet(
                    song: song,
                    roles: roles,
                    isPhotoLibraryAddAllowed: bindings.state.isPhotoLibraryAddAllowed,
                    onToast: bindings.actions.onToast
                )
            }
        }
    }

    // MARK: - Portrait Stage (Deterministic Cover <-> Full-Screen Dedicated Lyrics via ZStack)

    private func portraitStage(
        geo: GeometryProxy,
        state: PlayerStageState,
        isImmersiveMode: Bool,
        isLightBottomSurface: Bool,
        topPrimaryInk: Color,
        topSecondaryInk: Color,
        bottomPrimaryInk: Color,
        bottomSecondaryInk: Color,
        bottomTrackBg: Color,
        stageAccent: Color
    ) -> some View {
        let transition: AnyTransition = reduceMotion
            ? .opacity
            : .opacity.combined(with: .scale(scale: 0.96))

        return VStack(spacing: 0) {
            // 1. 顶栏（1:1 安卓 RedesignedTopHeaderBar，支持下拉跟手收起）
            portraitTopBar(
                state: state,
                primaryInk: topPrimaryInk,
                secondaryInk: topSecondaryInk
            )
            .padding(.top, 2)
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
            .gesture(pullToDismissGesture)

            // 2. 确定性封面 ↔ 全屏逐字歌词 ZStack（零 UIPageViewController 脱节与水平划歌冲突）
            ZStack {
                if !showLyricView {
                    portraitCoverMainPage(
                        geo: geo,
                        state: state,
                        isImmersiveMode: isImmersiveMode,
                        isLightBottomSurface: isLightBottomSurface,
                        primaryInk: bottomPrimaryInk,
                        secondaryInk: bottomSecondaryInk,
                        trackBg: bottomTrackBg,
                        stageAccent: stageAccent
                    )
                    .transition(transition)
                } else {
                    DedicatedLyricView(
                        bindings: bindings,
                        roles: roles,
                        meshColors: meshColors,
                        isLandscapeCompactPane: false,
                        routeMonitor: routeMonitor,
                        onTapReturnToCover: {
                            withAnimation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion)) {
                                showLyricView = false
                            }
                        },
                        onOpenLyricSettings: { activeSubSheet = .lyricSettings },
                        onOpenLyricPoster: { activeSubSheet = .lyricPoster }
                    )
                    .padding(.bottom, max(geo.safeAreaInsets.bottom, 6))
                    .transition(transition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(edges: .bottom)
            .animation(
                BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion),
                value: showLyricView
            )
        }
    }

    // MARK: - Portrait Top Bar (1:1 Android RedesignedTopHeaderBar)

    private func portraitTopBar(
        state: PlayerStageState,
        primaryInk: Color,
        secondaryInk: Color
    ) -> some View {
        let rawQuality = state.currentQualityLabel.isEmpty ? state.preferredQuality.shortBadge : state.currentQualityLabel
        let isGoldQuality = rawQuality.localizedCaseInsensitiveContains("hi-res")
            || rawQuality.contains("母带")
            || state.preferredQuality >= .hiRes
        let routeDisplayLabel = routeMonitor.displayLabel(isEnglish: isEnglish)
        let resolvedTitle = (song?.title.isEmpty == false ? song?.title : nil)
            ?? breezeText("微风音乐", "BreezeMusic", isEnglish: isEnglish)
        let resolvedArtist = (song?.artist.isEmpty == false ? song?.artist : nil)
            ?? breezeText("未知歌手", "Unknown Artist", isEnglish: isEnglish)

        return VStack(spacing: 2) {
            // 居中 Apple Music 风格半透明顶部 Grabber（提示下拉收起手势）
            Capsule(style: .continuous)
                .fill(primaryInk.opacity(0.28))
                .frame(width: 36, height: 5)
                .padding(.top, 4)
                .padding(.bottom, 4)
                .accessibilityHidden(true)

            if showLyricView {
                // 全屏歌词页紧凑飞移顶栏：左返回 + 缩略封面/歌名歌手飞移组 + 右 AirPlay 路由 & 分享
                HStack(spacing: 8) {
                    Button {
                        BreezeHaptics.selection()
                        withAnimation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion)) {
                            showLyricView = false
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(primaryInk.opacity(0.92))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
                    .accessibilityLabel(breezeText("返回封面", "Back to cover", isEnglish: isEnglish))
                    .accessibilityIdentifier("breeze.player.dismiss")

                    Button {
                        BreezeHaptics.selection()
                        withAnimation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion)) {
                            showLyricView = false
                        }
                    } label: {
                        HStack(spacing: 10) {
                            PlayerArtworkImage(
                                urlString: song?.coverUrl ?? "",
                                sizeToken: "240",
                                accentColor: roles.primary,
                                placeholderSymbolSize: 16
                            )
                            .frame(width: 38, height: 38)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .shadow(color: Color.black.opacity(0.32), radius: 6, x: 0, y: 3)
                            .breezeMatchedGeometry(
                                id: "playerMorphArtwork",
                                in: playerStageNamespace,
                                enabled: !reduceMotion && state.coverStyle != .immersive
                            )

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(resolvedTitle)
                                    .font(.system(size: 16, weight: .bold, design: .rounded))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .breezeMatchedGeometry(
                                        id: "playerMorphTitle",
                                        in: playerStageNamespace,
                                        properties: .position,
                                        enabled: !reduceMotion
                                    )

                                Text(resolvedArtist)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(secondaryInk)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .breezeMatchedGeometry(
                                        id: "playerMorphArtist",
                                        in: playerStageNamespace,
                                        properties: .position,
                                        enabled: !reduceMotion
                                    )
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    // 歌词页音频输出路由（AirPlay / 耳机 / DAC）44×44 热区
                    ZStack {
                        Image(systemName: routeMonitor.routeSymbolName)
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(
                                routeMonitor.isExternalBluetoothOrAirPlay
                                    ? roles.controlAccent
                                    : primaryInk.opacity(0.86)
                            )
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 34, height: 34)
                            .background(
                                Circle()
                                    .fill(primaryInk.opacity(0.10))
                            )

                        BreezeAirPlayRoutePickerView(tintColor: .clear, activeTintColor: .clear)
                            .opacity(0.02)
                            .frame(width: 44, height: 44)
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(
                        breezeText(
                            "音频输出路由：\(routeDisplayLabel)",
                            "Audio output route: \(routeDisplayLabel)",
                            isEnglish: isEnglish
                        )
                    )
                    .accessibilityIdentifier("breeze.player.route")

                    Button {
                        if let song {
                            BreezeHaptics.lightImpact(intensity: 0.7)
                            bindings.actions.onShareSong(song)
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(primaryInk.opacity(0.88))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
                    .disabled(song == nil)
                    .opacity(song == nil ? 0.36 : 1.0)
                    .accessibilityLabel(breezeText("分享歌曲", "Share song", isEnglish: isEnglish))
                    .accessibilityIdentifier("breeze.player.share")
                }
                .frame(minHeight: 46)
            } else {
                // Row 1: Left chevron.down | Centered Marquee Title | Right Share (pure borderless 44x44)
                ZStack {
                    HStack {
                        Button {
                            BreezeHaptics.selection()
                            onDismiss()
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(primaryInk.opacity(0.92))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
                        .accessibilityLabel(breezeText("收起播放页", "Dismiss player", isEnglish: isEnglish))
                        .accessibilityIdentifier("breeze.player.dismiss")

                        Spacer(minLength: 8)

                        Button {
                            if let song {
                                BreezeHaptics.lightImpact(intensity: 0.7)
                                bindings.actions.onShareSong(song)
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(primaryInk.opacity(0.88))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
                        .disabled(song == nil)
                        .opacity(song == nil ? 0.36 : 1.0)
                        .accessibilityLabel(breezeText("分享歌曲", "Share song", isEnglish: isEnglish))
                        .accessibilityIdentifier("breeze.player.share")
                    }

                    BreezeMarqueeText(
                        text: resolvedTitle,
                        font: .system(size: 20, weight: .heavy, design: .rounded),
                        color: primaryInk,
                        alignment: .center,
                        isActive: isPresented && scenePhase == .active
                    )
                    .padding(.horizontal, 48)
                    .breezeMatchedGeometry(
                        id: "playerMorphTitle",
                        in: playerStageNamespace,
                        properties: .position,
                        enabled: !reduceMotion
                    )
                }
                .frame(minHeight: 44)

                // Row 2: Centered Artist Name (tappable to open artist)
                Button {
                    if let song {
                        BreezeHaptics.selection()
                        let first = PlayerFormatting.parseArtistNames(song.artist).first
                        bindings.actions.onOpenArtist(song, first)
                    }
                } label: {
                    Text(resolvedArtist)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 40)
                        .breezeMatchedGeometry(
                            id: "playerMorphArtist",
                            in: playerStageNamespace,
                            properties: .position,
                            enabled: !reduceMotion
                        )
                }
                .buttonStyle(.plain)
                .disabled(song == nil)

                // Row 3: Mini Pills Row (shown ONLY on Cover Page; fades out smoothly on Lyric Page)
                HStack(spacing: 7) {
                    // Left Mini Pill: STRICT User Decision 1 (Car pill ONLY when isCarModeActive, else Audio Route pill + >=44pt AirPlay picker)
                    if state.isCarModeActive {
                        Button {
                            BreezeHaptics.lightImpact(intensity: 0.7)
                            bindings.actions.onOpenCarDrivingMode()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "car.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text(
                                    breezeText(
                                        "车载 · \(state.carCabinAcousticMode.shortBadge)",
                                        "Car · \(state.carCabinAcousticMode.shortBadge)",
                                        isEnglish: isEnglish
                                    )
                                )
                                .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                                .lineLimit(1)
                            }
                            .foregroundStyle(Color(rgbHex: 0x00C4A7))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(rgbHex: 0x00C4A7).opacity(0.20))
                            )
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.92))
                        .accessibilityLabel(breezeText("车载驾驶模式", "Car Driving Mode", isEnglish: isEnglish))
                        .accessibilityIdentifier("breeze.player.carmode")
                    } else {
                        HStack(spacing: 4.5) {
                            Image(systemName: routeMonitor.routeSymbolName)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(
                                    routeMonitor.isExternalBluetoothOrAirPlay
                                        ? roles.controlAccent
                                        : primaryInk.opacity(0.76)
                                )
                                .contentTransition(.symbolEffect(.replace))
                            Text(routeDisplayLabel)
                                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                .foregroundStyle(primaryInk.opacity(0.80))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 3.5)
                        .frame(minWidth: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(primaryInk.opacity(0.09))
                        )
                        .overlay {
                            BreezeAirPlayRoutePickerView(tintColor: .clear, activeTintColor: .clear)
                                .opacity(0.02)
                                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                        }
                        .accessibilityLabel(
                            breezeText(
                                "音频输出路由：\(routeDisplayLabel)",
                                "Audio output route: \(routeDisplayLabel)",
                                isEnglish: isEnglish
                            )
                        )
                        .accessibilityIdentifier("breeze.player.route")
                    }

                    // Right Mini Pill: Quality Selector (borderless)
                    Button {
                        BreezeHaptics.selection()
                        activeSubSheet = .quality
                    } label: {
                        HStack(spacing: 2.5) {
                            Text(rawQuality)
                                .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .foregroundStyle(isGoldQuality ? Color(rgbHex: 0xFFB800) : primaryInk.opacity(0.86))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isGoldQuality ? Color(rgbHex: 0xFFB800).opacity(0.18) : primaryInk.opacity(0.09))
                        )
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.92))
                    .accessibilityLabel(
                        breezeText("音质：\(rawQuality)", "Quality: \(rawQuality)", isEnglish: isEnglish)
                    )
                    .accessibilityIdentifier("breeze.player.quality")

                    // Climax 30s Unlock Full Track Pill
                    if state.climaxModeEnabled && !state.climaxUnlockedForCurrentSong {
                        Button {
                            BreezeHaptics.mediumImpact()
                            bindings.actions.onUnlockFullTrack()
                        } label: {
                            Text(breezeText("解锁全曲", "Full Track", isEnglish: isEnglish))
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .foregroundStyle(Color(rgbHex: 0xFFB800))
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 3.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color(rgbHex: 0xFFB800).opacity(0.20))
                                )
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.92))
                    }
                }
                .padding(.top, 3)
                .transition(.opacity)
            }
        }
        .animation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion), value: showLyricView)
    }

    // MARK: - Portrait Cover Main Page (1:1 Android CoverPlayerPageContent)

    private func portraitCoverMainPage(
        geo: GeometryProxy,
        state: PlayerStageState,
        isImmersiveMode: Bool,
        isLightBottomSurface: Bool,
        primaryInk: Color,
        secondaryInk: Color,
        trackBg: Color,
        stageAccent: Color
    ) -> some View {
        let durMs = max(state.durationMs, song?.durationMs ?? 0)
        let progRatio = durMs > 0 ? min(max(Double(state.positionMs) / Double(durMs), 0), 1) : 0
        let isLargePortrait = geo.size.width >= 560

        return VStack(spacing: 0) {
            // 1. 封面视觉主舞台 + 右下角 3 枚垂直无框圆润图标（收藏 / 加入歌单 / 歌词海报）
            ZStack(alignment: .bottomTrailing) {
                GeometryReader { stageGeo in
                    let stageW = max(stageGeo.size.width, 240)
                    let stageH = max(stageGeo.size.height, 210)
                    let maxDiscByW = (stageW - 12) / (356.0 / 304.0)
                    let maxDiscByH = (stageH - 6) / (376.0 / 304.0)
                    let adaptiveDiscD = min(max(min(maxDiscByW, maxDiscByH), 192), isLargePortrait ? 348 : 300)
                    let adaptiveSquareD = min(max(min(stageW * 0.72, stageH * 0.74), 188), isLargePortrait ? 332 : 284)

                    Group {
                        if isImmersiveMode {
                            Color.clear
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    BreezeHaptics.selection()
                                    withAnimation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion)) {
                                        showLyricView = true
                                    }
                                }
                                .onLongPressGesture(minimumDuration: 0.45) {
                                    BreezeHaptics.mediumImpact()
                                    showHdArtworkCover = true
                                }
                        } else if state.coverStyle == .vinyl {
                            MasterVinylTurntableView(
                                coverUrl: song?.coverUrl ?? "",
                                songId: song?.id ?? "",
                                accentColor: stageAccent,
                                isPlaying: state.isPlaying,
                                isBuffering: state.isBuffering,
                                playbackProgress: progRatio,
                                baseDiscDiameter: adaptiveDiscD,
                                canSwipeSwitch: state.queue.count > 1,
                                onTapStage: {
                                    withAnimation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion)) {
                                        showLyricView = true
                                    }
                                },
                                onLongPressArtwork: { showHdArtworkCover = true },
                                onPrevious: bindings.actions.onPrevious,
                                onNext: bindings.actions.onNext
                            )
                        } else {
                            PrismSquareCoverView(
                                coverUrl: song?.coverUrl ?? "",
                                accentPrimarySRGB: meshColors.dominantAccentSRGB,
                                accentSecondarySRGB: meshColors.secondaryAccentSRGB,
                                isPlaying: state.isPlaying,
                                size: adaptiveSquareD,
                                canSwipeSwitch: state.queue.count > 1,
                                onTapStage: {
                                    withAnimation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion)) {
                                        showLyricView = true
                                    }
                                },
                                onLongPressArtwork: { showHdArtworkCover = true },
                                onPrevious: bindings.actions.onPrevious,
                                onNext: bindings.actions.onNext
                            )
                        }
                    }
                    .frame(width: stageGeo.size.width, height: stageGeo.size.height, alignment: .center)
                    .breezeMatchedGeometry(
                        id: "playerMorphArtwork",
                        in: playerStageNamespace,
                        enabled: !reduceMotion && !isImmersiveMode
                    )
                    .simultaneousGesture(pullToDismissGesture)
                }

                // 右下角垂直 3 枚无框饱满 Canvas 图标：收藏红心 / 加入歌单 / 歌词海报
                VStack(spacing: 4) {
                    Button {
                        triggerFavoriteAction()
                    } label: {
                        PlumpHeartGlyph(
                            isFavorite: state.isFavorite,
                            color: state.isFavorite ? Color(rgbHex: 0xFF4D6D) : primaryInk.opacity(0.88)
                        )
                        .frame(width: 22, height: 22)
                        .scaleEffect(favoriteBurstScale)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.82))
                    .accessibilityLabel(
                        state.isFavorite
                            ? breezeText("取消喜欢", "Remove from favorites", isEnglish: isEnglish)
                            : breezeText("收藏喜欢", "Add to favorites", isEnglish: isEnglish)
                    )
                    .accessibilityIdentifier("breeze.player.favorite")

                    Button {
                        if let song {
                            BreezeHaptics.selection()
                            bindings.actions.onAddToPlaylist(song)
                        }
                    } label: {
                        PlumpPlaylistAddGlyph(
                            color: primaryInk.opacity(0.88),
                            accentColor: stageAccent
                        )
                        .frame(width: 24, height: 24)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.84))
                    .disabled(song == nil)
                    .accessibilityLabel(breezeText("添加到歌单", "Add to playlist", isEnglish: isEnglish))
                    .accessibilityIdentifier("breeze.player.addToPlaylist")

                    Button {
                        BreezeHaptics.selection()
                        activeSubSheet = .lyricPoster
                    } label: {
                        PlumpPosterSparkleGlyph(
                            color: primaryInk.opacity(0.86),
                            accentColor: stageAccent
                        )
                        .frame(width: 22, height: 22)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.84))
                    .accessibilityLabel(breezeText("歌词海报", "Lyric poster", isEnglish: isEnglish))
                    .accessibilityIdentifier("breeze.player.poster")
                }
                .padding(.trailing, 14)
                .padding(.bottom, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 下半部歌词预览 + 5 图标工具栏 + 彗星进度条 + 5 按钮主播控栏（iPad 竖屏优雅控宽）
            VStack(spacing: 0) {
                // 2. 精选歌词预览带（点击进入全屏逐字歌词页）
                PortraitLyricPreviewStrip(
                    bindings: bindings,
                    roles: roles,
                    meshColors: meshColors,
                    primaryInk: primaryInk,
                    secondaryInk: secondaryInk
                ) {
                    withAnimation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion)) {
                        showLyricView = true
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 2)
                .accessibilityIdentifier("breeze.player.lyric.preview")
                .accessibilityAddTraits(.isButton)

                // 3. 5 图标等距无框饱满功能栏（横屏宽幅 / 悬浮歌词 / 蝰蛇音效 / 带计数评论 / 更多）
                portraitFiveIconBar(
                    state: state,
                    primaryInk: primaryInk,
                    stageAccent: stageAccent,
                    secondaryAccent: meshColors.secondaryAccent
                )
                .padding(.horizontal, 26)
                .padding(.top, 8)

                // 4. 高精度彗星拖尾进度条（含 Climax 30s 区间标亮 + 发光核心 + 底部等宽时间戳）
                BreezeCometProgressBar(
                    song: song,
                    state: state,
                    livePositionMsProvider: bindings.actions.livePositionMsProvider,
                    accentColor: stageAccent,
                    secondaryAccent: meshColors.secondaryAccent,
                    trackColor: trackBg,
                    textColor: secondaryInk,
                    inlineTimestamps: false,
                    isCompact: false,
                    onSeekToMs: bindings.actions.onSeekToMs
                )
                .padding(.horizontal, 24)
                .padding(.top, 6)

                // 5. 五大播放主控按钮（模式 / 上一首 / 64pt 动态封面渐变播停主圆 / 下一首 / 队列音符）
                primaryTransportBar(
                    state: state,
                    primaryInk: primaryInk,
                    isLightBottomSurface: isLightBottomSurface,
                    accent: stageAccent,
                    isCompact: false
                )
                .padding(.horizontal, 22)
                .padding(.top, 10)
            }
            .frame(maxWidth: isLargePortrait ? 520 : .infinity)
            .padding(.bottom, max(geo.safeAreaInsets.bottom, 12) + 8)
        }
    }

    private func portraitFiveIconBar(
        state: PlayerStageState,
        primaryInk: Color,
        stageAccent: Color,
        secondaryAccent: Color
    ) -> some View {
        let pipEnabled = state.lyricSyncExtras.pipFloatingLyricEnabled
        let effectEnabled = state.audioEffectConfig.isEnabled
        let commentBadge = PlayerFormatting.formatCommentCount(state.commentCount)

        return HStack(spacing: 0) {
            // 1. 横屏 / 宽幅舞台切换
            Button {
                BreezeHaptics.selection()
                let enteringWide = !forceLandscapePreview
                withAnimation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion)) {
                    forceLandscapePreview = enteringWide
                }
                if enteringWide {
                    bindings.actions.onToast(
                        breezeText("已切换宽幅舞台，轻点左上角返回竖屏", "Wide stage preview active; tap top-left to return", isEnglish: isEnglish)
                    )
                }
            } label: {
                PlumpLandscapeModeGlyph(
                    color: primaryInk.opacity(0.88),
                    accentColor: stageAccent
                )
                .frame(width: 24, height: 24)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.85))
            .accessibilityLabel(breezeText("横屏宽幅舞台", "Landscape wide stage", isEnglish: isEnglish))
            .accessibilityIdentifier("breeze.player.landscape")

            Spacer(minLength: 0)

            // 2. 画中画悬浮歌词
            Button {
                BreezeHaptics.lightImpact(intensity: 0.7)
                bindings.actions.onTogglePipFloatingLyric()
            } label: {
                ZStack(alignment: .topTrailing) {
                    PlumpPipLyricGlyph(
                        enabled: pipEnabled,
                        color: pipEnabled ? stageAccent : primaryInk.opacity(0.88),
                        accentColor: secondaryAccent
                    )
                    .frame(width: 24, height: 24)

                    if pipEnabled {
                        Circle()
                            .fill(secondaryAccent)
                            .frame(width: 6, height: 6)
                            .offset(x: 4, y: -2)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.85))
            .accessibilityLabel(breezeText("悬浮歌词", "Floating lyrics", isEnglish: isEnglish))
            .accessibilityIdentifier("breeze.player.pip")

            Spacer(minLength: 0)

            // 3. 蝰蛇音效工作台 (5 柱饱满波形 + 激活圆点)
            Button {
                BreezeHaptics.selection()
                activeSubSheet = .audioEffect
            } label: {
                ZStack(alignment: .topTrailing) {
                    PlumpAudioWaveGlyph(
                        color: effectEnabled ? stageAccent : primaryInk.opacity(0.88),
                        accentColor: effectEnabled ? secondaryAccent : stageAccent
                    )
                    .frame(width: 24, height: 24)

                    if effectEnabled {
                        Circle()
                            .fill(secondaryAccent)
                            .frame(width: 6, height: 6)
                            .offset(x: 4, y: -2)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.85))
            .accessibilityLabel(breezeText("音效与声场工作台", "Audio effects & EQ", isEnglish: isEnglish))
            .accessibilityIdentifier("breeze.player.audioEffect")

            Spacer(minLength: 0)

            // 4. 歌曲评论入口（带紧凑右上角计数角标）
            Button {
                if let song {
                    BreezeHaptics.lightImpact(intensity: 0.68)
                    bindings.actions.onOpenComments(song)
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    PlumpCommentBubbleGlyph(
                        inkColor: primaryInk.opacity(0.90),
                        accentColor: stageAccent
                    )
                    .frame(width: 23, height: 23)
                    .offset(x: commentBadge.isEmpty ? 0 : -4, y: commentBadge.isEmpty ? 0 : 2)

                    if !commentBadge.isEmpty {
                        Text(commentBadge)
                            .font(.system(size: 9, weight: .heavy, design: .rounded))
                            .foregroundStyle(primaryInk)
                            .lineLimit(1)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(stageAccent.opacity(0.28))
                            )
                            .offset(x: 9, y: -6)
                    }
                }
                .frame(minWidth: 46, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
            .disabled(song == nil)
            .accessibilityLabel(breezeText("查看评论", "Comments", isEnglish: isEnglish))
            .accessibilityIdentifier("breeze.player.comments")

            Spacer(minLength: 0)

            // 5. 更多控制菜单（3 枚饱满水平圆点）
            Button {
                BreezeHaptics.selection()
                activeSubSheet = .more
            } label: {
                PlumpMoreDotsGlyph(color: primaryInk.opacity(0.88))
                    .frame(width: 24, height: 24)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.85))
            .accessibilityLabel(breezeText("更多播放设置", "More playback controls", isEnglish: isEnglish))
            .accessibilityIdentifier("breeze.player.more")
        }
    }

    // MARK: - Landscape / iPad Merged Dual-Pane Stage (1:1 Android player-landscape.jpg)

    private func landscapeDualPaneStage(
        stageSize: CGSize,
        state: PlayerStageState,
        stageAccent: Color,
        isForcedLandscape: Bool
    ) -> some View {
        let isCompactHeight = stageSize.height < 500
        let leftW = min(max(stageSize.width * 0.45, 290), 480)
        let durMs = max(state.durationMs, song?.durationMs ?? 0)
        let progRatio = durMs > 0 ? min(max(Double(state.positionMs) / Double(durMs), 0), 1) : 0

        return ZStack(alignment: .top) {
            HStack(spacing: 0) {
                // 左栏 (~45%): 居中黑胶/棱镜方封 + 极简紧凑底部播控坞（无竖向分割线、无杂乱胶囊栏）
                VStack(spacing: 0) {
                    Spacer(minLength: isCompactHeight ? 24 : 38)
                        .frame(maxHeight: isCompactHeight ? 28 : 44)

                    // 封面舞台（轻点丝滑切换黑胶 ↔ 棱镜方封，长按查看高清原图）
                    GeometryReader { coverGeo in
                        let availW = max(coverGeo.size.width - 16, 150)
                        let availH = max(coverGeo.size.height - 10, 140)
                        let vinylD = min(max(min(availW / (356.0 / 304.0), availH / (376.0 / 304.0)), 148), isCompactHeight ? 220 : 292)
                        let squareD = min(max(min(availW * 0.78, availH * 0.80), 148), isCompactHeight ? 210 : 274)

                        Group {
                            if landscapePreferVinyl {
                                MasterVinylTurntableView(
                                    coverUrl: song?.coverUrl ?? "",
                                    songId: song?.id ?? "",
                                    accentColor: stageAccent,
                                    isPlaying: state.isPlaying,
                                    isBuffering: state.isBuffering,
                                    playbackProgress: progRatio,
                                    baseDiscDiameter: vinylD,
                                    canSwipeSwitch: state.queue.count > 1,
                                    onTapStage: {
                                        withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reduceMotion)) {
                                            landscapePreferVinyl.toggle()
                                        }
                                    },
                                    onLongPressArtwork: { showHdArtworkCover = true },
                                    onPrevious: bindings.actions.onPrevious,
                                    onNext: bindings.actions.onNext
                                )
                            } else {
                                PrismSquareCoverView(
                                    coverUrl: song?.coverUrl ?? "",
                                    accentPrimarySRGB: meshColors.dominantAccentSRGB,
                                    accentSecondarySRGB: meshColors.secondaryAccentSRGB,
                                    isPlaying: state.isPlaying,
                                    size: squareD,
                                    canSwipeSwitch: state.queue.count > 1,
                                    onTapStage: {
                                        withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reduceMotion)) {
                                            landscapePreferVinyl.toggle()
                                        }
                                    },
                                    onLongPressArtwork: { showHdArtworkCover = true },
                                    onPrevious: bindings.actions.onPrevious,
                                    onNext: bindings.actions.onNext
                                )
                            }
                        }
                        .frame(width: coverGeo.size.width, height: coverGeo.size.height, alignment: .center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // 底部紧凑播控坞：左歌名/歌手 + 右红心、内嵌两端时间戳彗星进度条、5 枚播控主按钮
                    VStack(spacing: isCompactHeight ? 4 : 8) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                BreezeMarqueeText(
                                    text: (song?.title.isEmpty == false ? song?.title : nil)
                                        ?? breezeText("微风音乐", "BreezeMusic", isEnglish: isEnglish),
                                    font: .system(size: isCompactHeight ? 16 : 19, weight: .bold, design: .rounded),
                                    color: .white,
                                    alignment: .leading,
                                    isActive: isPresented && scenePhase == .active
                                )

                                Button {
                                    if let song {
                                        BreezeHaptics.selection()
                                        let first = PlayerFormatting.parseArtistNames(song.artist).first
                                        bindings.actions.onOpenArtist(song, first)
                                    }
                                } label: {
                                    Text(
                                        (song?.artist.isEmpty == false ? song?.artist : nil)
                                            ?? breezeText("未知歌手", "Unknown Artist", isEnglish: isEnglish)
                                    )
                                    .font(.system(size: isCompactHeight ? 12 : 13.5, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.68))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                }
                                .buttonStyle(.plain)
                                .disabled(song == nil)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                triggerFavoriteAction()
                            } label: {
                                PlumpHeartGlyph(
                                    isFavorite: state.isFavorite,
                                    color: state.isFavorite ? Color(rgbHex: 0xFF4D6D) : Color.white.opacity(0.86)
                                )
                                .frame(width: isCompactHeight ? 19 : 22, height: isCompactHeight ? 19 : 22)
                                .scaleEffect(favoriteBurstScale)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.82))
                            .accessibilityLabel(
                                state.isFavorite
                                    ? breezeText("取消喜欢", "Remove from favorites", isEnglish: isEnglish)
                                    : breezeText("收藏喜欢", "Add to favorites", isEnglish: isEnglish)
                            )
                            .accessibilityIdentifier("breeze.player.favorite")
                        }

                        BreezeCometProgressBar(
                            song: song,
                            state: state,
                            livePositionMsProvider: bindings.actions.livePositionMsProvider,
                            accentColor: stageAccent,
                            secondaryAccent: meshColors.secondaryAccent,
                            trackColor: Color.white.opacity(0.20),
                            textColor: Color.white.opacity(0.66),
                            inlineTimestamps: true,
                            isCompact: isCompactHeight,
                            onSeekToMs: bindings.actions.onSeekToMs
                        )

                        primaryTransportBar(
                            state: state,
                            primaryInk: .white,
                            isLightBottomSurface: false,
                            accent: stageAccent,
                            isCompact: true
                        )
                    }
                    .padding(.horizontal, isCompactHeight ? 16 : 24)
                    .padding(.bottom, isCompactHeight ? 8 : 16)
                }
                .frame(width: leftW)

                // 右栏（灵活剩余宽度）：全高纯净逐字流光歌词舞台（零垂直硬分割线）
                DedicatedLyricView(
                    bindings: bindings,
                    roles: roles,
                    meshColors: meshColors,
                    isLandscapeCompactPane: true,
                    routeMonitor: routeMonitor,
                    onTapReturnToCover: nil,
                    onOpenLyricSettings: { activeSubSheet = .lyricSettings },
                    onOpenLyricPoster: { activeSubSheet = .lyricPoster }
                )
                .padding(.top, isCompactHeight ? 24 : 36)
                .padding(.bottom, isCompactHeight ? 8 : 14)
                .padding(.leading, 8)
                .padding(.trailing, isCompactHeight ? 18 : 28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // 极简悬浮无框顶栏覆盖层（左纯无框返回箭头，右纯无框样式/更多图标，零圆形底框）
            HStack {
                Button {
                    BreezeHaptics.selection()
                    if isForcedLandscape {
                        withAnimation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion)) {
                            forceLandscapePreview = false
                        }
                    } else {
                        onDismiss()
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.90))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
                .accessibilityLabel(
                    isForcedLandscape
                        ? breezeText("返回竖屏播放页", "Exit wide stage", isEnglish: isEnglish)
                        : breezeText("收起播放页", "Dismiss player", isEnglish: isEnglish)
                )
                .accessibilityIdentifier("breeze.player.dismiss")

                Spacer()

                Button {
                    BreezeHaptics.selection()
                    activeSubSheet = .more
                } label: {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
                .accessibilityLabel(breezeText("外观与更多控制", "Styles and more controls", isEnglish: isEnglish))
                .accessibilityIdentifier("breeze.player.more")
            }
            .padding(.horizontal, isCompactHeight ? 12 : 20)
            .padding(.top, isCompactHeight ? 4 : 8)
        }
    }

    // MARK: - Shared 5-Button Primary Playback Transport Bar

    private func primaryTransportBar(
        state: PlayerStageState,
        primaryInk: Color,
        isLightBottomSurface: Bool,
        accent: Color,
        isCompact: Bool
    ) -> some View {
        let playBtnSize: CGFloat = isCompact ? 58 : 64
        let skipGlyphSize: CGFloat = isCompact ? 26 : 30
        let modeGlyphSize: CGFloat = isCompact ? 21 : 24
        let playVisual = resolvedPrimaryPlayButtonGradient(state: state)

        return HStack(spacing: 0) {
            // 1. 播放模式
            Button {
                BreezeHaptics.selection()
                bindings.actions.onCyclePlayMode()
            } label: {
                PlumpPlayModeGlyph(
                    playMode: state.playMode,
                    inkColor: primaryInk.opacity(0.88),
                    accentColor: accent
                )
                .frame(width: modeGlyphSize, height: modeGlyphSize)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
            .accessibilityLabel(
                breezeText(
                    "切换播放模式，当前 \(state.playMode.label)",
                    "Cycle play mode, current \(state.playMode.label)",
                    isEnglish: isEnglish
                )
            )
            .accessibilityIdentifier("breeze.player.playmode")

            Spacer()

            // 2. 上一首
            Button {
                BreezeHaptics.lightImpact(intensity: 0.78)
                bindings.actions.onPrevious()
            } label: {
                PlumpSkipGlyph(isNext: false, color: primaryInk)
                    .frame(width: skipGlyphSize, height: skipGlyphSize)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
            .accessibilityLabel(breezeText("上一首", "Previous track", isEnglish: isEnglish))
            .accessibilityIdentifier("breeze.player.previous")

            Spacer()

            // 3. 主播停圆形动态封面渐变光感主按钮（64pt 竖屏 / 58pt 横屏，高对比度封面三段渐变 + 纯白形变图元）
            Button {
                BreezeHaptics.mediumImpact(intensity: 0.82)
                bindings.actions.onTogglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    playVisual.glowColor.opacity(state.isPlaying ? 0.36 : 0.20),
                                    playVisual.glowColor.opacity(0.09),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: playBtnSize * 0.35,
                                endRadius: playBtnSize * 0.68
                            )
                        )
                        .frame(width: playBtnSize + 14, height: playBtnSize + 14)

                    Circle()
                        .fill(
                            LinearGradient(
                                colors: playVisual.stops,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: playBtnSize, height: playBtnSize)
                        .shadow(color: playVisual.glowColor.opacity(0.42), radius: 14, x: 0, y: 6)

                    if state.isBuffering {
                        ProgressView()
                            .tint(.white)
                    } else {
                        PlayerPlayPauseMorphGlyph(
                            isPlaying: state.isPlaying,
                            color: .white,
                            size: isCompact ? 22 : 25
                        )
                    }
                }
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
            .accessibilityLabel(
                state.isPlaying
                    ? breezeText("暂停播放", "Pause", isEnglish: isEnglish)
                    : breezeText("开始播放", "Play", isEnglish: isEnglish)
            )
            .accessibilityIdentifier("breeze.player.playpause")

            Spacer()

            // 4. 下一首
            Button {
                BreezeHaptics.lightImpact(intensity: 0.78)
                bindings.actions.onNext()
            } label: {
                PlumpSkipGlyph(isNext: true, color: primaryInk)
                    .frame(width: skipGlyphSize, height: skipGlyphSize)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
            .accessibilityLabel(breezeText("下一首", "Next track", isEnglish: isEnglish))
            .accessibilityIdentifier("breeze.player.next")

            Spacer()

            // 5. 播放队列（BreezeDesignSystem 三横线 + 青色音符图标）
            Button {
                BreezeHaptics.selection()
                activeSubSheet = .queue
            } label: {
                BreezeMiniQueueNoteIcon(
                    isDark: !isLightBottomSurface,
                    primaryColor: primaryInk,
                    cyanColor: accent
                )
                .frame(width: 22, height: 22)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
            .accessibilityLabel(breezeText("打开播放队列", "Open play queue", isEnglish: isEnglish))
            .accessibilityIdentifier("breeze.player.queue")
        }
    }

    /// Calibrates cover primary/secondary accents in OKLab space so the central play button keeps
    /// Android's vibrant 3-stop gradient while guaranteeing >= 4.5:1 WCAG AA contrast under the white glyph.
    private func resolvedPrimaryPlayButtonGradient(state: PlayerStageState) -> (stops: [Color], glowColor: Color) {
        let rawPrimary = state.dynamicCoverAccentEnabled
            ? meshColors.dominantAccentSRGB
            : BreezeColorPalette.darkAbyss.brandPrimarySRGB
        let rawSecondary = state.dynamicCoverAccentEnabled
            ? meshColors.secondaryAccentSRGB
            : BreezeColorPalette.darkAbyss.cyanAccentSRGB

        let whiteSRGB = SRGBColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)

        func calibrateForWhiteGlyph(_ seed: SRGBColor) -> SRGBColor {
            var lab = OKLabColorMath.srgbToOklab(seed)
            // Keep rich saturated body luminance matching Android's cobalt/iris play orb
            lab.l = min(max(lab.l, 0.42), 0.56)
            if lab.chroma < 0.08 {
                let fallback = OKLabColorMath.srgbToOklab(BreezeColorPalette.darkAbyss.brandPrimarySRGB)
                lab = OKLabColor(
                    l: min(max(lab.l, 0.44), 0.54),
                    a: lab.a * 0.35 + fallback.a * 0.65,
                    b: lab.b * 0.35 + fallback.b * 0.65,
                    alpha: 1.0
                )
            }
            var candidate = OKLabColorMath.oklabToSrgb(lab)
            var step = 0
            while OKLabColorMath.contrastRatio(whiteSRGB, candidate) < 4.5 && step < 8 {
                lab.l = max(0.28, lab.l - 0.03)
                candidate = OKLabColorMath.oklabToSrgb(lab)
                step += 1
            }
            return candidate
        }

        let primary = calibrateForWhiteGlyph(rawPrimary)
        let secondary = calibrateForWhiteGlyph(rawSecondary)
        let topHighlight = OKLabColorMath.lerpOklab(from: primary, to: whiteSRGB, t: 0.08)
        let bottomBlend = OKLabColorMath.lerpOklab(from: primary, to: secondary, t: 0.68)

        return (
            stops: [topHighlight.swiftUIColor, primary.swiftUIColor, bottomBlend.swiftUIColor],
            glowColor: primary.swiftUIColor
        )
    }

    private func triggerFavoriteAction() {
        BreezeHaptics.favoritePop()
        bindings.actions.onToggleFavorite()
        guard !reduceMotion else { return }
        withAnimation(BreezeMotion.expressiveMicro) {
            favoriteBurstScale = 1.24
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 170_000_000)
            withAnimation(BreezeMotion.expressiveMicro) {
                favoriteBurstScale = 1.0
            }
        }
    }

    // MARK: - Pull-To-Dismiss Physics Gesture (Rubber-Band + Dynamic Corner Radius + Smooth Off-Screen Exit)

    private var pullToDismissGesture: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { value in
                guard !isDismissAnimatingOut else { return }
                let dy = value.translation.height
                let dx = value.translation.width
                guard isDismissDragging || abs(dy) > abs(dx) * 1.15 else { return }
                isDismissDragging = true
                if dy < 0 {
                    // 顶部轻度上拉橡皮筋阻尼，杜绝生硬卡死
                    dismissDragOffsetY = max(-24, dy * 0.16)
                } else {
                    dismissDragOffsetY = dy
                }
            }
            .onEnded { value in
                guard isDismissDragging, !isDismissAnimatingOut else { return }
                let dy = value.translation.height
                let projectedDy = value.predictedEndTranslation.height
                if dy >= 118 || projectedDy >= 220 {
                    BreezeHaptics.lightImpact(intensity: 0.65)
                    if reduceMotion {
                        dismissDragOffsetY = 0
                        isDismissDragging = false
                        onDismiss()
                    } else {
                        isDismissAnimatingOut = true
                        let exitOffset = max(stageViewportHeight + 120, 960)
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.92)) {
                            dismissDragOffsetY = exitOffset
                        }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 175_000_000)
                            onDismiss()
                            try? await Task.sleep(nanoseconds: 120_000_000)
                            dismissDragOffsetY = 0
                            isDismissDragging = false
                            isDismissAnimatingOut = false
                        }
                    }
                } else {
                    withAnimation(BreezeMotion.resolved(BreezeMotion.gentleBounce, reducedMotion: reduceMotion)) {
                        dismissDragOffsetY = 0
                        isDismissDragging = false
                    }
                }
            }
    }

    // MARK: - Sub-Sheet Routing (Locked Exact Initializers)

    @ViewBuilder
    private func subSheetDestination(for sheet: ActivePlayerSubSheet) -> some View {
        switch sheet {
        case .queue:
            PlayQueueSheet(bindings: bindings, roles: roles)

        case .more:
            if let song {
                PlayerMoreControlSheet(
                    song: song,
                    bindings: bindings,
                    roles: roles,
                    onOpenSpeedPitch: { openChained(.speedPitch) },
                    onOpenSleepTimer: { openChained(.sleepTimer) },
                    onOpenAudioEffect: { openChained(.audioEffect) },
                    onOpenFocusPod: { openChained(.focusPod) },
                    onOpenSongDetail: { openChained(.songDetail) },
                    onOpenSongDownload: {
                        if bindings.state.isMusicDownloadEnabled {
                            openChained(.songDownload)
                        }
                    },
                    onOpenHdArtwork: { scheduleChainedAction(.hdArtwork) },
                    onOpenLyricPoster: { openChained(.lyricPoster) },
                    onOpenCarDrivingMode: { scheduleChainedAction(.carDrivingMode) }
                )
            }

        case .quality:
            if let song {
                QualitySelectSheet(song: song, bindings: bindings, roles: roles)
            }

        case .speedPitch:
            SpeedPitchSheet(bindings: bindings, roles: roles)

        case .sleepTimer:
            SleepTimerSheet(bindings: bindings, roles: roles)

        case .songDetail:
            if let song {
                SongDetailSheet(
                    song: song,
                    detail: bindings.state.resolvedSongDetail(for: song),
                    roles: roles,
                    onToast: bindings.actions.onToast
                )
            }

        case .songDownload:
            if let song {
                SongDownloadSheet(song: song, bindings: bindings, roles: roles)
            }

        case .lyricSettings:
            LyricSettingsSheet(bindings: bindings, roles: roles)

        case .lyricPoster:
            if let song {
                LyricPosterStudioSheet(
                    song: song,
                    lyricData: bindings.state.lyricData,
                    currentLyricIndex: bindings.state.currentLyricIndex,
                    meshColors: meshColors,
                    roles: roles,
                    isPhotoLibraryAddAllowed: bindings.state.isPhotoLibraryAddAllowed,
                    onToast: bindings.actions.onToast
                )
            }

        case .hdArtwork:
            if let song {
                HdArtworkPreviewSheet(
                    song: song,
                    roles: roles,
                    isPhotoLibraryAddAllowed: bindings.state.isPhotoLibraryAddAllowed,
                    onToast: bindings.actions.onToast
                )
            }

        case .audioEffect:
            AudioEffectWorkbenchView(bindings: bindings, roles: roles)

        case .focusPod:
            FocusPodSheet(bindings: bindings, roles: roles)
        }
    }

    private func openChained(_ target: ActivePlayerSubSheet) {
        scheduleChainedAction(.subSheet(target))
    }

    private func scheduleChainedAction(_ action: PendingPlayerChainedAction) {
        pendingChainedAction = action
        if activeSubSheet != nil {
            activeSubSheet = nil
        } else {
            flushPendingChainedAction()
        }
    }

    private func flushPendingChainedAction() {
        guard let action = pendingChainedAction else { return }
        pendingChainedAction = nil
        Task { @MainActor in
            // Yield to the next main run-loop cycle after UIKit finishes tearing down the
            // outgoing sheet presentation context so chained presentations are never dropped.
            await Task.yield()
            try? await Task.sleep(nanoseconds: 80_000_000)
            switch action {
            case let .subSheet(target):
                activeSubSheet = target
            case .hdArtwork:
                showHdArtworkCover = true
            case .carDrivingMode:
                bindings.actions.onOpenCarDrivingMode()
            }
        }
    }

    private func detentsForSubSheet(_ sheet: ActivePlayerSubSheet) -> Set<PresentationDetent> {
        switch sheet {
        case .quality, .speedPitch, .sleepTimer, .songDetail, .songDownload:
            return [.medium, .large]
        case .queue:
            let trackCount = bindings.state.queue.count
            let hasRecentTabs = !bindings.state.recentQueues.isEmpty
            if trackCount <= 5 {
                let rowHeight: CGFloat = 60
                let chromeHeight: CGFloat = hasRecentTabs ? 226 : 186
                let compactHeight = min(560, max(320, CGFloat(max(trackCount, 2)) * rowHeight + chromeHeight))
                return [.height(compactHeight), .large]
            }
            return [.fraction(0.74), .large]
        case .more, .lyricSettings:
            return [.fraction(0.74), .large]
        case .lyricPoster, .audioEffect, .focusPod, .hdArtwork:
            return [.large]
        }
    }
}

// MARK: - BreezeCometProgressBar (Apple Music Elastic Thickening + Vertical Fine Scrubbing + Anti-Snapback)

/// Apple Music 手感彗星进度条：
/// - 常态纤细纯净流光轨道（无笨重圆点），手指按住拖拽时轨身弹性增粗（`4.5pt → 10pt`）并浮现柔光滑块核心；
/// - 垂直离轨精细调速（Fine Scrubbing：`1.0× → 0.5× → 0.25×`），切档时触发 Taptic Engine 轻点并显示调速提示；
/// - 内置 `settledSeekTargetMs` 松手防回跳、`.contentTransition(.numericText())` 等宽滚字时间戳、整分/高潮点触觉吸附与 VoiceOver 可调节动作。
private struct BreezeCometProgressBar: View {
    let song: Song?
    let state: PlayerStageState
    let livePositionMsProvider: @MainActor () -> Int64
    let accentColor: Color
    let secondaryAccent: Color
    let trackColor: Color
    let textColor: Color
    let inlineTimestamps: Bool
    let isCompact: Bool
    let onSeekToMs: @MainActor (Int64) -> Void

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

    var body: some View {
        let totalMs = max(state.durationMs, song?.durationMs ?? 0)
        let shouldTick = state.isPlaying && !isDragging && totalMs > 0 && scenePhase == .active && !reduceMotion

        TimelineView(.animation(paused: !shouldTick)) { _ in
            let rawPosMs: Int64 = state.isPlaying ? livePositionMsProvider() : state.positionMs
            let safePosMs = resolvedDisplayPositionMs(rawPosMs: rawPosMs, totalMs: totalMs)
            let playFraction = totalMs > 0 ? min(max(Double(safePosMs) / Double(totalMs), 0), 1) : 0
            let bufFraction = totalMs > 0 ? min(max(Double(state.bufferedPositionMs) / Double(totalMs), 0), 1) : 0
            let elapsedSecondBucket = Int(safePosMs / 1000)
            let numericAnim: Animation? = reduceMotion ? nil : .snappy(duration: 0.16)

            if inlineTimestamps {
                VStack(spacing: 2) {
                    if isDragging && fineScrubTier > 0 {
                        fineScrubCaptionPill
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                    HStack(spacing: 10) {
                        Text(PlayerFormatting.formatDuration(safePosMs))
                            .font(.system(size: isCompact ? 10.5 : 11.5, weight: isDragging ? .bold : .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(numericAnim, value: elapsedSecondBucket)
                            .foregroundStyle(isDragging ? accentColor : textColor)
                            .frame(minWidth: 36, alignment: .leading)

                        cometTrackBar(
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
                }
            } else {
                VStack(spacing: 4) {
                    cometTrackBar(
                        totalMs: totalMs,
                        safePosMs: safePosMs,
                        playFraction: playFraction,
                        bufFraction: bufFraction
                    )

                    HStack {
                        Text(PlayerFormatting.formatDuration(safePosMs))
                            .font(.system(size: 11, weight: isDragging ? .bold : .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(numericAnim, value: elapsedSecondBucket)
                            .foregroundStyle(isDragging ? accentColor : textColor)
                        Spacer()
                        if isDragging && fineScrubTier > 0 {
                            fineScrubCaptionPill
                                .transition(.opacity)
                        } else if state.climaxModeEnabled && !state.climaxUnlockedForCurrentSong {
                            Text(breezeText("副歌高潮片段", "Chorus Preview", isEnglish: isEnglish))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(rgbHex: 0xFFB74D))
                        }
                        Spacer()
                        Text(PlayerFormatting.formatDuration(totalMs))
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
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
        }
    }

    private var fineScrubCaptionPill: some View {
        let label = fineScrubTier >= 2
            ? breezeText("超精细调速 · 0.25x", "Ultra-Fine · 0.25x", isEnglish: isEnglish)
            : breezeText("精细调速 · 0.5x", "Fine Scrub · 0.5x", isEnglish: isEnglish)
        return Text(label)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(accentColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(accentColor.opacity(0.16))
            )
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

    private func cometTrackBar(
        totalMs: Int64,
        safePosMs: Int64,
        playFraction: Double,
        bufFraction: Double
    ) -> some View {
        let hitH: CGFloat = isCompact ? 26 : 32
        let dragSpring: Animation? = reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72)

        return GeometryReader { geo in
            let w = max(geo.size.width, 40)
            let trackH: CGFloat = isCompact
                ? (isDragging ? 7.5 : 3.5)
                : (isDragging ? 10.0 : 4.5)
            let thumbD: CGFloat = isCompact
                ? (isDragging ? 11.5 : 0.01)
                : (isDragging ? 14.0 : 0.01)
            let haloD: CGFloat = isDragging
                ? (thumbD * 2.15)
                : (trackH * 3.1)
            let thumbX = min(max(w * CGFloat(playFraction), 0), w)
            let wakeW = min(thumbX, isCompact ? 42 : 68)

            ZStack(alignment: .leading) {
                // 1. 底层轨道（常态纤细，拖拽弹性增粗）
                Capsule(style: .continuous)
                    .fill(trackColor)
                    .frame(height: trackH)

                // 2. 已缓冲进度轨道
                if bufFraction > playFraction {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.22))
                        .frame(width: max(0, w * CGFloat(bufFraction)), height: trackH)
                }

                // 3. Climax 30s 副歌高潮金色标带
                if let song, totalMs > 30_000, (state.climaxModeEnabled || song.climaxStartMs > 0) {
                    let cStart = min(max(Double(song.effectiveClimaxStartMs) / Double(totalMs), 0), 1)
                    let cEnd = min(max(Double(song.effectiveClimaxEndMs) / Double(totalMs), cStart), 1)
                    let segW = max(6, w * CGFloat(cEnd - cStart))
                    let highlightGold = state.climaxModeEnabled && !state.climaxUnlockedForCurrentSong

                    if highlightGold {
                        Capsule(style: .continuous)
                            .fill(Color(rgbHex: 0xFFB74D, alpha: 0.28))
                            .frame(width: segW, height: trackH * 1.65)
                            .offset(x: w * CGFloat(cStart))
                    }
                    Capsule(style: .continuous)
                        .fill(Color(rgbHex: 0xFFB74D, alpha: highlightGold ? 0.85 : 0.55))
                        .frame(width: segW, height: trackH)
                        .offset(x: w * CGFloat(cStart))
                }

                // 4. 已播进度渐变轨
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentColor.opacity(0.62), accentColor, secondaryAccent],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(playFraction > 0.002 ? trackH : 0, thumbX), height: trackH)

                // 5. 柔和彗星拖尾光流
                if wakeW > 6 {
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.clear,
                                    accentColor.opacity(0.24),
                                    secondaryAccent.opacity(0.42),
                                    Color.white.opacity(isDragging ? 0.52 : 0.36)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: wakeW, height: trackH * (isDragging ? 1.55 : 1.9))
                        .blur(radius: isDragging ? 2.8 : 2.0)
                        .offset(x: max(0, thumbX - wakeW))
                        .allowsHitTesting(false)
                }

                // 6. 彗星端点柔晕光环（常态微光，拖拽时舒展）
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(isDragging ? 0.90 : 0.65),
                                secondaryAccent.opacity(isDragging ? 0.58 : 0.36),
                                accentColor.opacity(0.14),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: trackH * 0.25,
                            endRadius: haloD * 0.5
                        )
                    )
                    .frame(width: haloD, height: haloD)
                    .offset(x: thumbX - haloD * 0.5)
                    .allowsHitTesting(false)

                // 7. Apple Music 式拖拽显现炽白滑块核心（常态隐去保持极简液态条）
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbD, height: thumbD)
                    .opacity(isDragging ? 1.0 : 0.0)
                    .shadow(color: accentColor.opacity(isDragging ? 0.85 : 0.0), radius: isDragging ? 8 : 0)
                    .offset(x: min(max(thumbX - thumbD * 0.5, 0), max(0, w - thumbD)))
                    .allowsHitTesting(false)
            }
            .frame(height: hitH)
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

        // 跨越整分节点时附以极轻触觉吸附提示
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

// MARK: - Stage I2 Helpers (Matched Geometry + Dynamic Drag Mask + iOS 18+ Presentation Sizing)

private extension View {
    @ViewBuilder
    func breezeMatchedGeometry<ID: Hashable>(
        id: ID,
        in namespace: Namespace.ID,
        properties: MatchedGeometryProperties = .frame,
        enabled: Bool
    ) -> some View {
        if enabled {
            self.matchedGeometryEffect(id: id, in: namespace, properties: properties)
        } else {
            self
        }
    }

    @ViewBuilder
    func breezeConditionalRoundedMask(cornerRadius: CGFloat) -> some View {
        if cornerRadius > 0.5 {
            self.mask {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .ignoresSafeArea()
            }
        } else {
            self
        }
    }

    @ViewBuilder
    func breezePlayerSubSheetSizing(for sheet: ActivePlayerSubSheet) -> some View {
        if #available(iOS 18.0, *) {
            switch sheet {
            case .lyricPoster, .hdArtwork:
                self.presentationSizing(.page)
            default:
                self.presentationSizing(.form)
            }
        } else {
            self
        }
    }
}

// MARK: - Android-Parity Borderless Plump Canvas Glyphs (1:1 NowPlayingPlumpIcons.kt & NowPlayingCanvasControls.kt)

private struct PlumpHeartGlyph: View {
    let isFavorite: Bool
    let color: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            var path = Path()
            path.move(to: CGPoint(x: w * 0.50, y: h * 0.85))
            path.addCurve(
                to: CGPoint(x: w * 0.28, y: h * 0.16),
                control1: CGPoint(x: w * 0.10, y: h * 0.60),
                control2: CGPoint(x: w * 0.06, y: h * 0.25)
            )
            path.addCurve(
                to: CGPoint(x: w * 0.50, y: h * 0.28),
                control1: CGPoint(x: w * 0.42, y: h * 0.10),
                control2: CGPoint(x: w * 0.50, y: h * 0.22)
            )
            path.addCurve(
                to: CGPoint(x: w * 0.72, y: h * 0.16),
                control1: CGPoint(x: w * 0.50, y: h * 0.22),
                control2: CGPoint(x: w * 0.58, y: h * 0.10)
            )
            path.addCurve(
                to: CGPoint(x: w * 0.50, y: h * 0.85),
                control1: CGPoint(x: w * 0.94, y: h * 0.25),
                control2: CGPoint(x: w * 0.90, y: h * 0.60)
            )
            path.closeSubpath()

            if isFavorite {
                context.fill(path, with: .color(color))
            } else {
                let strokeW = max(2.0, min(w, h) * 0.105)
                context.stroke(
                    path,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PlumpPlaylistAddGlyph: View {
    let color: Color
    let accentColor: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            let strokeW = max(2.0, min(w, h) * 0.102)
            let style = StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)

            var linesPath = Path()
            linesPath.move(to: CGPoint(x: w * 0.14, y: h * 0.26))
            linesPath.addLine(to: CGPoint(x: w * 0.78, y: h * 0.26))
            linesPath.move(to: CGPoint(x: w * 0.14, y: h * 0.50))
            linesPath.addLine(to: CGPoint(x: w * 0.56, y: h * 0.50))
            linesPath.move(to: CGPoint(x: w * 0.14, y: h * 0.74))
            linesPath.addLine(to: CGPoint(x: w * 0.46, y: h * 0.74))
            context.stroke(linesPath, with: .color(color), style: style)

            var plusPath = Path()
            plusPath.move(to: CGPoint(x: w * 0.74, y: h * 0.52))
            plusPath.addLine(to: CGPoint(x: w * 0.74, y: h * 0.84))
            plusPath.move(to: CGPoint(x: w * 0.58, y: h * 0.68))
            plusPath.addLine(to: CGPoint(x: w * 0.90, y: h * 0.68))
            context.stroke(plusPath, with: .color(accentColor), style: style)
        }
        .accessibilityHidden(true)
    }
}

private struct PlumpPosterSparkleGlyph: View {
    let color: Color
    let accentColor: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            let strokeW = max(1.9, min(w, h) * 0.098)
            let style = StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)

            let frameRect = CGRect(x: w * 0.12, y: h * 0.12, width: w * 0.76, height: h * 0.76)
            context.stroke(
                Path(roundedRect: frameRect, cornerRadius: w * 0.24, style: .continuous),
                with: .color(color),
                style: style
            )

            var topLine = Path()
            topLine.move(to: CGPoint(x: w * 0.28, y: h * 0.44))
            topLine.addLine(to: CGPoint(x: w * 0.68, y: h * 0.44))
            context.stroke(topLine, with: .color(color), style: style)

            var botLine = Path()
            botLine.move(to: CGPoint(x: w * 0.28, y: h * 0.62))
            botLine.addLine(to: CGPoint(x: w * 0.54, y: h * 0.62))
            context.stroke(botLine, with: .color(accentColor), style: style)

            let sparkleR = w * 0.085
            let sparkleRect = CGRect(
                x: w * 0.68 - sparkleR,
                y: h * 0.28 - sparkleR,
                width: sparkleR * 2.0,
                height: sparkleR * 2.0
            )
            context.fill(Path(ellipseIn: sparkleRect), with: .color(accentColor))
        }
        .accessibilityHidden(true)
    }
}

private struct PlumpLandscapeModeGlyph: View {
    let color: Color
    let accentColor: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            let strokeW = max(1.9, min(w, h) * 0.092)
            let frameStyle = StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)
            let arrowStyle = StrokeStyle(lineWidth: strokeW * 0.90, lineCap: .round, lineJoin: .round)

            let screenRect = CGRect(x: w * 0.10, y: h * 0.24, width: w * 0.80, height: h * 0.52)
            context.stroke(
                Path(roundedRect: screenRect, cornerRadius: w * 0.16, style: .continuous),
                with: .color(color),
                style: frameStyle
            )

            var blArrow = Path()
            blArrow.move(to: CGPoint(x: w * 0.26, y: h * 0.58))
            blArrow.addLine(to: CGPoint(x: w * 0.42, y: h * 0.40))
            blArrow.move(to: CGPoint(x: w * 0.26, y: h * 0.58))
            blArrow.addLine(to: CGPoint(x: w * 0.40, y: h * 0.58))
            blArrow.move(to: CGPoint(x: w * 0.26, y: h * 0.58))
            blArrow.addLine(to: CGPoint(x: w * 0.26, y: h * 0.44))
            context.stroke(blArrow, with: .color(accentColor), style: arrowStyle)

            var trArrow = Path()
            trArrow.move(to: CGPoint(x: w * 0.74, y: h * 0.42))
            trArrow.addLine(to: CGPoint(x: w * 0.58, y: h * 0.60))
            trArrow.move(to: CGPoint(x: w * 0.74, y: h * 0.42))
            trArrow.addLine(to: CGPoint(x: w * 0.60, y: h * 0.42))
            trArrow.move(to: CGPoint(x: w * 0.74, y: h * 0.42))
            trArrow.addLine(to: CGPoint(x: w * 0.74, y: h * 0.56))
            context.stroke(trArrow, with: .color(color), style: arrowStyle)
        }
        .accessibilityHidden(true)
    }
}

private struct PlumpPipLyricGlyph: View {
    let enabled: Bool
    let color: Color
    let accentColor: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            let strokeW = max(1.9, min(w, h) * 0.095)
            let style = StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)
            let cardRect = CGRect(x: w * 0.12, y: h * 0.18, width: w * 0.76, height: h * 0.64)
            let cardPath = Path(roundedRect: cardRect, cornerRadius: w * 0.22, style: .continuous)

            if enabled {
                context.fill(cardPath, with: .color(color.opacity(0.20)))
            }
            context.stroke(cardPath, with: .color(color), style: style)

            var line1 = Path()
            line1.move(to: CGPoint(x: w * 0.28, y: h * 0.42))
            line1.addLine(to: CGPoint(x: w * 0.72, y: h * 0.42))
            context.stroke(line1, with: .color(color), style: style)

            var line2 = Path()
            line2.move(to: CGPoint(x: w * 0.28, y: h * 0.60))
            line2.addLine(to: CGPoint(x: w * 0.56, y: h * 0.60))
            context.stroke(line2, with: .color(enabled ? accentColor : color), style: style)
        }
        .accessibilityHidden(true)
    }
}

private struct PlumpAudioWaveGlyph: View {
    let color: Color
    let accentColor: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            let barW = w * 0.115
            let xs: [CGFloat] = [0.10, 0.27, 0.44, 0.61, 0.78]
            let hs: [CGFloat] = [0.34, 0.76, 0.54, 0.68, 0.36]
            for idx in 0 ..< xs.count {
                let bh = h * hs[idx]
                let topY = (h - bh) * 0.5
                let rect = CGRect(x: w * xs[idx], y: topY, width: barW, height: bh)
                let fill = (idx == 1 || idx == 3) ? accentColor : color
                context.fill(
                    Path(roundedRect: rect, cornerRadius: barW * 0.5, style: .continuous),
                    with: .color(fill)
                )
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PlumpCommentBubbleGlyph: View {
    let inkColor: Color
    let accentColor: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            let strokeW = max(1.8, min(w, h) * 0.091)
            var bubblePath = Path()
            bubblePath.move(to: CGPoint(x: w * 0.20, y: h * 0.22))
            bubblePath.addLine(to: CGPoint(x: w * 0.80, y: h * 0.22))
            bubblePath.addQuadCurve(
                to: CGPoint(x: w * 0.90, y: h * 0.36),
                control: CGPoint(x: w * 0.90, y: h * 0.22)
            )
            bubblePath.addLine(to: CGPoint(x: w * 0.90, y: h * 0.65))
            bubblePath.addQuadCurve(
                to: CGPoint(x: w * 0.78, y: h * 0.77),
                control: CGPoint(x: w * 0.90, y: h * 0.77)
            )
            bubblePath.addLine(to: CGPoint(x: w * 0.44, y: h * 0.77))
            bubblePath.addLine(to: CGPoint(x: w * 0.24, y: h * 0.91))
            bubblePath.addLine(to: CGPoint(x: w * 0.26, y: h * 0.77))
            bubblePath.addLine(to: CGPoint(x: w * 0.20, y: h * 0.77))
            bubblePath.addQuadCurve(
                to: CGPoint(x: w * 0.10, y: h * 0.65),
                control: CGPoint(x: w * 0.10, y: h * 0.77)
            )
            bubblePath.addLine(to: CGPoint(x: w * 0.10, y: h * 0.36))
            bubblePath.addQuadCurve(
                to: CGPoint(x: w * 0.20, y: h * 0.22),
                control: CGPoint(x: w * 0.10, y: h * 0.22)
            )
            bubblePath.closeSubpath()

            context.stroke(
                bubblePath,
                with: .color(inkColor),
                style: StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)
            )

            let dotR = max(1.3, min(w, h) * 0.066)
            let dots: [(CGFloat, Color)] = [
                (0.36, accentColor),
                (0.50, inkColor),
                (0.64, inkColor)
            ]
            for (xr, c) in dots {
                let rect = CGRect(x: w * xr - dotR, y: h * 0.49 - dotR, width: dotR * 2, height: dotR * 2)
                context.fill(Path(ellipseIn: rect), with: .color(c))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PlumpMoreDotsGlyph: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            let r = w * 0.088
            for xr: CGFloat in [0.23, 0.50, 0.77] {
                let rect = CGRect(x: w * xr - r, y: h * 0.50 - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: rect), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PlumpPlayModeGlyph: View {
    let playMode: PlayMode
    let inkColor: Color
    let accentColor: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            let strokeW = max(1.9, min(w, h) * 0.095)
            let style = StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)
            let center = CGPoint(x: w * 0.5, y: h * 0.5)
            let arcR = min(w, h) * 0.36

            switch playMode {
            case .repeatAll:
                var arcs = Path()
                arcs.addArc(center: center, radius: arcR, startAngle: .degrees(-155), endAngle: .degrees(-25), clockwise: false)
                context.stroke(arcs, with: .color(inkColor), style: style)

                var botArc = Path()
                botArc.addArc(center: center, radius: arcR, startAngle: .degrees(25), endAngle: .degrees(155), clockwise: false)
                context.stroke(botArc, with: .color(inkColor), style: style)

                let arrowLen = w * 0.16
                let topTip = CGPoint(x: w * 0.79, y: h * 0.28)
                var topHead = Path()
                topHead.move(to: CGPoint(x: topTip.x - arrowLen, y: topTip.y - arrowLen * 0.22))
                topHead.addLine(to: topTip)
                topHead.addLine(to: CGPoint(x: topTip.x - arrowLen * 0.22, y: topTip.y + arrowLen))
                context.stroke(topHead, with: .color(inkColor), style: style)

                let botTip = CGPoint(x: w * 0.21, y: h * 0.72)
                var botHead = Path()
                botHead.move(to: CGPoint(x: botTip.x + arrowLen, y: botTip.y + arrowLen * 0.22))
                botHead.addLine(to: botTip)
                botHead.addLine(to: CGPoint(x: botTip.x + arrowLen * 0.22, y: botTip.y - arrowLen))
                context.stroke(botHead, with: .color(inkColor), style: style)

            case .repeatOne:
                var topArc = Path()
                topArc.addArc(center: center, radius: arcR, startAngle: .degrees(-155), endAngle: .degrees(-25), clockwise: false)
                context.stroke(topArc, with: .color(accentColor), style: style)

                var botArc = Path()
                botArc.addArc(center: center, radius: arcR, startAngle: .degrees(25), endAngle: .degrees(155), clockwise: false)
                context.stroke(botArc, with: .color(accentColor), style: style)

                var onePath = Path()
                onePath.move(to: CGPoint(x: w * 0.42, y: h * 0.41))
                onePath.addLine(to: CGPoint(x: w * 0.50, y: h * 0.34))
                onePath.addLine(to: CGPoint(x: w * 0.50, y: h * 0.66))
                context.stroke(onePath, with: .color(inkColor), style: StrokeStyle(lineWidth: strokeW * 1.05, lineCap: .round, lineJoin: .round))

            case .shuffle:
                var path1 = Path()
                path1.move(to: CGPoint(x: w * 0.15, y: h * 0.32))
                path1.addCurve(
                    to: CGPoint(x: w * 0.85, y: h * 0.68),
                    control1: CGPoint(x: w * 0.45, y: h * 0.32),
                    control2: CGPoint(x: w * 0.55, y: h * 0.68)
                )
                context.stroke(path1, with: .color(inkColor), style: style)

                var path2 = Path()
                path2.move(to: CGPoint(x: w * 0.15, y: h * 0.68))
                path2.addCurve(
                    to: CGPoint(x: w * 0.85, y: h * 0.32),
                    control1: CGPoint(x: w * 0.45, y: h * 0.68),
                    control2: CGPoint(x: w * 0.55, y: h * 0.32)
                )
                context.stroke(path2, with: .color(accentColor), style: style)

                let dx = w * 0.14
                let dy = h * 0.12
                let tipTop = CGPoint(x: w * 0.86, y: h * 0.32)
                var headTop = Path()
                headTop.move(to: CGPoint(x: tipTop.x - dx, y: tipTop.y - dy))
                headTop.addLine(to: tipTop)
                headTop.addLine(to: CGPoint(x: tipTop.x - dx, y: tipTop.y + dy))
                context.stroke(headTop, with: .color(accentColor), style: style)

                let tipBot = CGPoint(x: w * 0.86, y: h * 0.68)
                var headBot = Path()
                headBot.move(to: CGPoint(x: tipBot.x - dx, y: tipBot.y - dy))
                headBot.addLine(to: tipBot)
                headBot.addLine(to: CGPoint(x: tipBot.x - dx, y: tipBot.y + dy))
                context.stroke(headBot, with: .color(inkColor), style: style)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PlumpSkipGlyph: View {
    let isNext: Bool
    let color: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            if !isNext {
                context.translateBy(x: w * 0.5, y: h * 0.5)
                context.rotate(by: .degrees(180))
                context.translateBy(x: -w * 0.5, y: -h * 0.5)
            }

            let triSize = min(w, h) * 0.66
            let triPath = Self.makeRoundedTriangle(
                centerX: w * 0.40,
                centerY: h * 0.50,
                size: triSize
            )
            context.fill(triPath, with: .color(color))

            let barW = w * 0.145
            let barH = h * 0.60
            let barRect = CGRect(x: w * 0.72, y: (h - barH) * 0.5, width: barW, height: barH)
            context.fill(
                Path(roundedRect: barRect, cornerRadius: barW * 0.5, style: .continuous),
                with: .color(color)
            )
        }
        .accessibilityHidden(true)
    }

    private static func makeRoundedTriangle(centerX: CGFloat, centerY: CGFloat, size: CGFloat) -> Path {
        let halfH = size * 0.50
        let leftX = centerX - size * 0.42
        let rightX = centerX + size * 0.48
        let topY = centerY - halfH
        let bottomY = centerY + halfH
        let corner = size * 0.19

        let p1 = CGPoint(x: leftX, y: topY)
        let p2 = CGPoint(x: rightX, y: centerY)
        let p3 = CGPoint(x: leftX, y: bottomY)

        func moveAlong(from: CGPoint, to: CGPoint, dist: CGFloat) -> CGPoint {
            let dx = Double(to.x - from.x)
            let dy = Double(to.y - from.y)
            let len = max(Foundation.sqrt(dx * dx + dy * dy), 0.001)
            let ratio = CGFloat(min(max(Double(dist) / len, 0.0), 0.45))
            return CGPoint(
                x: from.x + (to.x - from.x) * ratio,
                y: from.y + (to.y - from.y) * ratio
            )
        }

        let p1a = moveAlong(from: p1, to: p3, dist: corner)
        let p1b = moveAlong(from: p1, to: p2, dist: corner)
        let p2a = moveAlong(from: p2, to: p1, dist: corner)
        let p2b = moveAlong(from: p2, to: p3, dist: corner)
        let p3a = moveAlong(from: p3, to: p2, dist: corner)
        let p3b = moveAlong(from: p3, to: p1, dist: corner)

        var path = Path()
        path.move(to: p1b)
        path.addLine(to: p2a)
        path.addQuadCurve(to: p2b, control: p2)
        path.addLine(to: p3a)
        path.addQuadCurve(to: p3b, control: p3)
        path.addLine(to: p1a)
        path.addQuadCurve(to: p1b, control: p1)
        path.closeSubpath()
        return path
    }
}
