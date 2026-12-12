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

// MARK: - NowPlayingSheet (Flagship Full-Screen Stage: Portrait 2-Page + Landscape/iPad Dual-Pane)

/// 旗舰全屏播放舞台（同时内置竖屏 2 页 [封面舞台 ↔ 全屏逐字歌词] 与 iPhone 横屏 / iPad 合并式宽屏双栏舞台）。
///
/// 核心架构契约：
/// - 挂载 `BreezeAmbientBackgroundView`（4 款 GPU/Metal 动态背景 + 680ms OKLab 溶色 + 0 FPS 停帧门控）
///   与 `.breezeAnimatedCoverColorRoles(...)`（480ms OKLab 界面色平稳溶解）；
/// - 缓存 `lastActiveSong` 防止清空队列退场瞬间闪烁，严格 `.clipped()` 杜绝跟手下拉期间背景越界色层；
/// - 集成原生 `BreezeAirPlayRoutePickerView`（AirPlay 2）、彗星进度条（含 Climax 30s 区间标亮与触觉吸附）、
///   红心、评论角标、音质、分享、手机端车载驾驶模式入口及全部配套弹窗工作台。
public struct NowPlayingSheet: View {
    public let bindings: PlayerStageBindings
    public let isPresented: Bool
    public let onDismiss: () -> Void

    @Environment(\.breezeThemePalette) private var themePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var lastActiveSong: Song?
    @State private var extractedPalette: CoverMeshColors = .defaultStatic
    @State private var selectedPortraitPage: Int = 0 // 0 = 封面舞台, 1 = 全屏歌词
    @State private var landscapePreferVinyl: Bool = true
    @State private var activeSubSheet: ActivePlayerSubSheet?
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
            selectedPortraitPage: $selectedPortraitPage,
            landscapePreferVinyl: $landscapePreferVinyl,
            activeSubSheet: $activeSubSheet,
            showHdArtworkCover: $showHdArtworkCover,
            dismissDragOffsetY: $dismissDragOffsetY,
            isDismissDragging: $isDismissDragging,
            routeMonitor: routeMonitor,
            onDismiss: onDismiss
        )
        .breezeAnimatedCoverColorRoles(targetRoles: targetRoles)
        .clipped()
        .onAppear {
            if let song = state.currentSong {
                lastActiveSong = song
            }
            landscapePreferVinyl = state.coverStyle != .square
            syncIdleTimer(song: activeSong, state: state)
        }
        .onDisappear {
            #if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
        }
        .onChange(of: state.currentSong) { _, newSong in
            if let newSong {
                lastActiveSong = newSong
            }
            syncIdleTimer(song: newSong ?? lastActiveSong, state: state)
        }
        .onChange(of: selectedPortraitPage) { _, _ in
            syncIdleTimer(song: activeSong, state: state)
        }
        .onChange(of: state.lyricPreferences.keepScreenOn) { _, _ in
            syncIdleTimer(song: activeSong, state: state)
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

    private func syncIdleTimer(song: Song?, state: PlayerStageState) {
        #if canImport(UIKit)
        let shouldKeepAwake = isPresented && song != nil && state.isPlaying
            && state.lyricPreferences.keepScreenOn
            && selectedPortraitPage == 1
        UIApplication.shared.isIdleTimerDisabled = shouldKeepAwake
        #endif
    }
}

// MARK: - NowPlayingStageInner (Consumes Live 480ms OKLab Animated CoverColorRoles)

private struct NowPlayingStageInner: View {
    let song: Song?
    let bindings: PlayerStageBindings
    let meshColors: CoverMeshColors
    let isPresented: Bool
    @Binding var selectedPortraitPage: Int
    @Binding var landscapePreferVinyl: Bool
    @Binding var activeSubSheet: ActivePlayerSubSheet?
    @Binding var showHdArtworkCover: Bool
    @Binding var dismissDragOffsetY: CGFloat
    @Binding var isDismissDragging: Bool
    let routeMonitor: PlayerAudioRouteMonitor
    let onDismiss: () -> Void

    @Environment(\.breezeCoverColorRoles) private var roles
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let state = bindings.state
        let isImmersiveMode = state.coverStyle == .immersive
        let immersiveInk = ImmersiveInkPalette.resolve(from: meshColors)

        GeometryReader { geo in
            let isWideDualPane = geo.size.width > geo.size.height && geo.size.width >= 560
            let showLyricOverlay = !isWideDualPane && selectedPortraitPage == 1
            let useImmersiveForeground = isImmersiveMode && !isWideDualPane && !showLyricOverlay

            let topPrimaryInk = useImmersiveForeground ? immersiveInk.topPrimary : Color.white
            let topSecondaryInk = useImmersiveForeground ? immersiveInk.topSecondary : Color.white.opacity(0.68)
            let topFill = useImmersiveForeground ? immersiveInk.topSurfaceTint : Color.white.opacity(0.13)

            let bottomPrimaryInk = useImmersiveForeground ? immersiveInk.bottomPrimary : Color.white
            let bottomSecondaryInk = useImmersiveForeground ? immersiveInk.bottomSecondary : Color.white.opacity(0.68)
            let bottomControlFill = useImmersiveForeground ? immersiveInk.bottomControlFill : Color.white.opacity(0.14)
            let bottomTrackBg = useImmersiveForeground ? immersiveInk.bottomTrackBg : Color.white.opacity(0.22)
            let stageAccent = useImmersiveForeground ? immersiveInk.bottomAccent : roles.controlAccent

            let dragProgress = min(max(Double(dismissDragOffsetY) / 360.0, 0), 1)
            let dragCornerRadius: CGFloat = isDismissDragging ? CGFloat(min(36.0, dragProgress * 44.0)) : 0
            let dragScale: CGFloat = isDismissDragging ? CGFloat(1.0 - dragProgress * 0.045) : 1.0

            ZStack {
                // 1. 底层动态舞台背景（沉浸渐变封面模式 vs 4 款 Metal/GPU 氛围背景）
                if isImmersiveMode && !isWideDualPane {
                    ImmersiveFadeCoverStageView(
                        coverUrl: song?.coverUrl ?? "",
                        palette: meshColors,
                        showLyricOverlay: showLyricOverlay,
                        lyricDimAlpha: Double(state.lyricPreferences.backgroundDim),
                        topSafeInset: geo.safeAreaInsets.top
                    )
                } else {
                    BreezeAmbientBackgroundView(
                        style: state.backgroundStyle,
                        palette: meshColors,
                        isPlaying: state.isPlaying,
                        isVisible: isPresented,
                        isObscured: activeSubSheet != nil || showHdArtworkCover,
                        showLyricOverlay: showLyricOverlay,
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
                }

                // 2. 前景核心交互舞台
                if isWideDualPane {
                    landscapeDualPaneStage(
                        geo: geo,
                        state: state,
                        stageAccent: roles.controlAccent
                    )
                } else {
            portraitTwoPageStage(
                geo: geo,
                state: state,
                isImmersiveMode: isImmersiveMode,
                isLightBottomSurface: useImmersiveForeground && immersiveInk.isLightBottom,
                topPrimaryInk: topPrimaryInk,
                topSecondaryInk: topSecondaryInk,
                topFill: topFill,
                bottomPrimaryInk: bottomPrimaryInk,
                bottomSecondaryInk: bottomSecondaryInk,
                bottomControlFill: bottomControlFill,
                bottomTrackBg: bottomTrackBg,
                stageAccent: stageAccent
            )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: dragCornerRadius, style: .continuous))
            .clipped()
            .scaleEffect(dragScale)
            .offset(y: max(0, dismissDragOffsetY))
            .preferredColorScheme(useImmersiveForeground && immersiveInk.isLightTop ? .light : .dark)
        }
        .sheet(item: $activeSubSheet) { sheet in
            subSheetDestination(for: sheet)
                .presentationDetents(detentsForSubSheet(sheet))
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(28)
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

    // MARK: - Portrait 2-Page Stage (Cover Stage <-> Full-Screen Dedicated Lyrics)

    private func portraitTwoPageStage(
        geo: GeometryProxy,
        state: PlayerStageState,
        isImmersiveMode: Bool,
        isLightBottomSurface: Bool,
        topPrimaryInk: Color,
        topSecondaryInk: Color,
        topFill: Color,
        bottomPrimaryInk: Color,
        bottomSecondaryInk: Color,
        bottomControlFill: Color,
        bottomTrackBg: Color,
        stageAccent: Color
    ) -> some View {
        VStack(spacing: 0) {
            // 顶栏（支持下拉跟手收起）
            portraitTopBar(
                state: state,
                primaryInk: topPrimaryInk,
                secondaryInk: topSecondaryInk,
                pillFill: topFill
            )
            .padding(.top, max(geo.safeAreaInsets.top, 12) + 4)
            .padding(.horizontal, 18)
            .padding(.bottom, 6)
            .gesture(pullToDismissGesture)

            // 竖屏 2 页主内容：Page 0 封面舞台 ↔ Page 1 统一全屏逐字歌词
            TabView(selection: $selectedPortraitPage) {
                    portraitCoverMainPage(
                        geo: geo,
                        state: state,
                        isImmersiveMode: isImmersiveMode,
                        isLightBottomSurface: isLightBottomSurface,
                        primaryInk: bottomPrimaryInk,
                        secondaryInk: bottomSecondaryInk,
                        controlFill: bottomControlFill,
                        trackBg: bottomTrackBg,
                        stageAccent: stageAccent
                    )
                .tag(0)

                DedicatedLyricView(
                    bindings: bindings,
                    roles: roles,
                    meshColors: meshColors,
                    isLandscapeCompactPane: false,
                    onTapReturnToCover: {
                        withAnimation(BreezeMotion.resolved(BreezeMotion.coplanarTab, reducedMotion: reduceMotion)) {
                            selectedPortraitPage = 0
                        }
                    },
                    onOpenLyricSettings: { activeSubSheet = .lyricSettings },
                    onOpenLyricPoster: { activeSubSheet = .lyricPoster }
                )
                .padding(.bottom, max(geo.safeAreaInsets.bottom, 10))
                .tag(1)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea(edges: .bottom)
        }
    }

    private func portraitTopBar(
        state: PlayerStageState,
        primaryInk: Color,
        secondaryInk: Color,
        pillFill: Color
    ) -> some View {
        HStack(spacing: 10) {
            // 左侧下拉收起钮
            Button {
                BreezeHaptics.selection()
                onDismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(primaryInk)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(pillFill))
            }
            .buttonStyle(BreezeSoftPressButtonStyle())
            .accessibilityLabel("收起播放页")

            Spacer(minLength: 4)

            // 中央「歌曲 | 歌词」双页切换胶囊
            HStack(spacing: 2) {
                topPagePill("歌曲", isSelected: selectedPortraitPage == 0, primaryInk: primaryInk, secondaryInk: secondaryInk) {
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.resolved(BreezeMotion.coplanarTab, reducedMotion: reduceMotion)) {
                        selectedPortraitPage = 0
                    }
                }
                topPagePill("歌词", isSelected: selectedPortraitPage == 1, primaryInk: primaryInk, secondaryInk: secondaryInk) {
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.resolved(BreezeMotion.coplanarTab, reducedMotion: reduceMotion)) {
                        selectedPortraitPage = 1
                    }
                }
            }
            .padding(3)
            .background(Capsule().fill(pillFill))

            Spacer(minLength: 4)

            // 右侧：车载驾驶模式（纯手机 UI）+ 原生 AirPlay 2 投射 + 分享
            HStack(spacing: 6) {
                Button {
                    BreezeHaptics.lightImpact(intensity: 0.7)
                    bindings.actions.onOpenCarDrivingMode()
                } label: {
                    Image(systemName: "car.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(state.isCarModeActive ? roles.controlAccent : primaryInk.opacity(0.88))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(pillFill))
                }
                .buttonStyle(BreezeSoftPressButtonStyle())
                .accessibilityLabel("车载驾驶模式")

                ZStack {
                    Circle().fill(pillFill).frame(width: 34, height: 34)
                    BreezeAirPlayRoutePickerView(tintColor: primaryInk, activeTintColor: roles.controlAccent)
                        .frame(width: 26, height: 26)
                }
                .accessibilityLabel("AirPlay 与音频输出路由")

                if let song {
                    Button {
                        BreezeHaptics.lightImpact(intensity: 0.7)
                        bindings.actions.onShareSong(song)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(primaryInk)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(pillFill))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())
                    .accessibilityLabel("分享歌曲")
                }
            }
        }
    }

    private func topPagePill(
        _ title: String,
        isSelected: Bool,
        primaryInk: Color,
        secondaryInk: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .bold : .medium, design: .rounded))
                .foregroundStyle(isSelected ? primaryInk : secondaryInk)
                .padding(.horizontal, 14)
                .padding(.vertical, 5.5)
                .background(
                    Capsule().fill(isSelected ? primaryInk.opacity(0.16) : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private func portraitCoverMainPage(
        geo: GeometryProxy,
        state: PlayerStageState,
        isImmersiveMode: Bool,
        isLightBottomSurface: Bool,
        primaryInk: Color,
        secondaryInk: Color,
        controlFill: Color,
        trackBg: Color,
        stageAccent: Color
    ) -> some View {
        let usableW = geo.size.width
        let usableH = max(geo.size.height - geo.safeAreaInsets.top - geo.safeAreaInsets.bottom - 56, 460)
        let adaptiveDiscD = min(max(usableW * 0.74, 232), min(304, usableH * 0.42))
        let adaptiveSquareD = min(max(usableW * 0.76, 236), min(312, usableH * 0.44))
        let durMs = max(state.durationMs, song?.durationMs ?? 0)
        let progRatio = durMs > 0 ? min(max(Double(state.positionMs) / Double(durMs), 0), 1) : 0

        return VStack(spacing: 0) {
            // 1. 封面视觉主舞台（3 款风格自由切换）
            Group {
                if isImmersiveMode {
                    // 沉浸渐变封面模式下，封面已全出血铺在底层，前景留出可点/长按/轻扫赏析区
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: max(220, usableH * 0.41))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            BreezeHaptics.selection()
                            withAnimation(BreezeMotion.coplanarTab) { selectedPortraitPage = 1 }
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
                            withAnimation(BreezeMotion.coplanarTab) { selectedPortraitPage = 1 }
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
                            withAnimation(BreezeMotion.coplanarTab) { selectedPortraitPage = 1 }
                        },
                        onLongPressArtwork: { showHdArtworkCover = true },
                        onPrevious: bindings.actions.onPrevious,
                        onNext: bindings.actions.onNext
                    )
                    .padding(.vertical, 10)
                }
            }
            .frame(maxWidth: .infinity)
            .simultaneousGesture(pullToDismissGesture)

            Spacer(minLength: 6)

            // 2. 歌名 / 歌手 + 红心 + 评论角标行
            trackMetadataAndActionRow(
                state: state,
                primaryInk: primaryInk,
                secondaryInk: secondaryInk,
                accent: stageAccent
            )
            .padding(.horizontal, 24)

            // 3. 实时 2–3 行精选歌词预览带（点击进全屏逐字歌词）
            PortraitLyricPreviewStrip(
                bindings: bindings,
                roles: roles,
                meshColors: meshColors,
                primaryInk: primaryInk,
                secondaryInk: secondaryInk
            ) {
                withAnimation(BreezeMotion.resolved(BreezeMotion.coplanarTab, reducedMotion: reduceMotion)) {
                    selectedPortraitPage = 1
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 4)

            // 4. 快捷功能徽章行（音质 / 音效 / 专注舱 / 路由 / Climax 解锁全曲）
            utilityBadgeStrip(
                state: state,
                primaryInk: primaryInk,
                controlFill: controlFill,
                accent: stageAccent
            )
            .padding(.horizontal, 22)
            .padding(.top, 8)

            // 5. 高精度彗星进度条（含 Climax 30s 区间标注 + 触觉吸附）
            BreezeCometProgressBar(
                song: song,
                state: state,
                livePositionMsProvider: bindings.actions.livePositionMsProvider,
                accentColor: stageAccent,
                trackColor: trackBg,
                textColor: secondaryInk,
                onSeekToMs: bindings.actions.onSeekToMs
            )
            .padding(.horizontal, 24)
            .padding(.top, 12)

            // 6. 主播控栏（模式 / 上一首 / 主播停 / 下一首 / 队列）
            primaryTransportBar(
                state: state,
                primaryInk: primaryInk,
                playButtonGlyphColor: isLightBottomSurface ? Color.white : Color(rgbHex: 0x0A101D),
                controlFill: controlFill,
                accent: stageAccent,
                isCompact: false
            )
            .padding(.horizontal, 22)
            .padding(.top, 12)

            // 7. 底部次级快捷栏（PiP 悬浮歌词 / 2K 歌词海报 / 睡眠定时 / 更多控制）
            HStack(spacing: 0) {
                bottomIconChip(
                    icon: "pip.enter",
                    label: "悬浮词",
                    isActive: state.lyricSyncExtras.pipFloatingLyricEnabled,
                    primaryInk: secondaryInk,
                    accent: stageAccent
                ) {
                    BreezeHaptics.lightImpact(intensity: 0.7)
                    bindings.actions.onTogglePipFloatingLyric()
                }

                bottomIconChip(
                    icon: "photo.artframe",
                    label: "海报",
                    isActive: false,
                    primaryInk: secondaryInk,
                    accent: stageAccent
                ) {
                    BreezeHaptics.selection()
                    activeSubSheet = .lyricPoster
                }

                bottomIconChip(
                    icon: "moon.zzz",
                    label: state.sleepTimer.isActive ? "定时中" : "定时",
                    isActive: state.sleepTimer.isActive,
                    primaryInk: secondaryInk,
                    accent: stageAccent
                ) {
                    BreezeHaptics.selection()
                    activeSubSheet = .sleepTimer
                }

                bottomIconChip(
                    icon: "ellipsis.circle",
                    label: "更多",
                    isActive: false,
                    primaryInk: secondaryInk,
                    accent: stageAccent
                ) {
                    BreezeHaptics.selection()
                    activeSubSheet = .more
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, max(geo.safeAreaInsets.bottom, 12) + 6)
        }
    }

    // MARK: - Landscape / iPad Merged Dual-Pane Stage

    private func landscapeDualPaneStage(
        geo: GeometryProxy,
        state: PlayerStageState,
        stageAccent: Color
    ) -> some View {
        let leftW = min(max(geo.size.width * 0.44, 310), 470)
        let coverSide = min(max(geo.size.height * 0.42, 168), min(leftW - 56, 286))
        let durMs = max(state.durationMs, song?.durationMs ?? 0)
        let progRatio = durMs > 0 ? min(max(Double(state.positionMs) / Double(durMs), 0), 1) : 0

        return HStack(spacing: 0) {
            // 左栏：顶栏控制 + 封面/黑胶舞台 + 紧凑播控 Dock
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        BreezeHaptics.selection()
                        onDismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())

                    Spacer()

                    // 横屏专属：一键切换精密黑胶 / 棱镜方封
                    Button {
                        BreezeHaptics.selection()
                        withAnimation(BreezeMotion.expressiveMicro) {
                            landscapePreferVinyl.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: landscapePreferVinyl ? "opticaldisc" : "square.roundedbottom")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(landscapePreferVinyl ? "黑胶" : "方封")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.white.opacity(0.88))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())

                    ZStack {
                        Circle().fill(Color.white.opacity(0.14)).frame(width: 34, height: 34)
                        BreezeAirPlayRoutePickerView(tintColor: .white, activeTintColor: stageAccent)
                            .frame(width: 24, height: 24)
                    }

                    Button {
                        BreezeHaptics.selection()
                        activeSubSheet = .more
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())
                }
                .padding(.top, max(geo.safeAreaInsets.top, 10) + 4)
                .padding(.horizontal, 18)

                Spacer(minLength: 6)

                // 横屏视觉封面
                if landscapePreferVinyl {
                    MasterVinylTurntableView(
                        coverUrl: song?.coverUrl ?? "",
                        songId: song?.id ?? "",
                        accentColor: stageAccent,
                        isPlaying: state.isPlaying,
                        isBuffering: state.isBuffering,
                        playbackProgress: progRatio,
                        baseDiscDiameter: coverSide,
                        canSwipeSwitch: state.queue.count > 1,
                        onTapStage: { showHdArtworkCover = true },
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
                        size: coverSide,
                        canSwipeSwitch: state.queue.count > 1,
                        onTapStage: { showHdArtworkCover = true },
                        onLongPressArtwork: { showHdArtworkCover = true },
                        onPrevious: bindings.actions.onPrevious,
                        onNext: bindings.actions.onNext
                    )
                }

                Spacer(minLength: 6)

                // 横屏底部集成播控 Dock
                VStack(spacing: 8) {
                    trackMetadataAndActionRow(
                        state: state,
                        primaryInk: .white,
                        secondaryInk: Color.white.opacity(0.68),
                        accent: stageAccent
                    )

                    utilityBadgeStrip(
                        state: state,
                        primaryInk: .white,
                        controlFill: Color.white.opacity(0.14),
                        accent: stageAccent
                    )

                    BreezeCometProgressBar(
                        song: song,
                        state: state,
                        livePositionMsProvider: bindings.actions.livePositionMsProvider,
                        accentColor: stageAccent,
                        trackColor: Color.white.opacity(0.22),
                        textColor: Color.white.opacity(0.68),
                        onSeekToMs: bindings.actions.onSeekToMs
                    )

                    primaryTransportBar(
                        state: state,
                        primaryInk: .white,
                        playButtonGlyphColor: Color(rgbHex: 0x0A101D),
                        controlFill: Color.white.opacity(0.14),
                        accent: stageAccent,
                        isCompact: true
                    )
                }
                .padding(.horizontal, 18)
                .padding(.bottom, max(geo.safeAreaInsets.bottom, 12) + 4)
            }
            .frame(width: leftW)
            .padding(.leading, geo.safeAreaInsets.leading)

            // 精致纵向分隔细线
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 0.7)
                .padding(.vertical, 24)

            // 右栏：全高实时逐字流光歌词舞台
            DedicatedLyricView(
                bindings: bindings,
                roles: roles,
                meshColors: meshColors,
                isLandscapeCompactPane: true,
                onTapReturnToCover: nil,
                onOpenLyricSettings: { activeSubSheet = .lyricSettings },
                onOpenLyricPoster: { activeSubSheet = .lyricPoster }
            )
            .padding(.top, max(geo.safeAreaInsets.top, 10))
            .padding(.bottom, max(geo.safeAreaInsets.bottom, 10))
            .padding(.trailing, geo.safeAreaInsets.trailing)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Shared Interactive Sub-Sections

    private func trackMetadataAndActionRow(
        state: PlayerStageState,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                BreezeMarqueeText(
                    text: song?.title.isEmpty == false ? (song?.title ?? "") : "微风音乐",
                    font: .system(size: 21, weight: .bold, design: .rounded),
                    color: primaryInk,
                    alignment: .leading,
                    isActive: isPresented && scenePhase == .active
                )

                HStack(spacing: 6) {
                    Button {
                        if let song {
                            BreezeHaptics.selection()
                            let first = PlayerFormatting.parseArtistNames(song.artist).first
                            bindings.actions.onOpenArtist(song, first)
                        }
                    } label: {
                        Text(song?.artist.isEmpty == false ? (song?.artist ?? "") : "轻点挑选歌曲")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)

                    if let song {
                        let cleanAlbum = PlayerFormatting.sanitizeAlbumName(song.album)
                        if !cleanAlbum.isEmpty {
                            Text("·")
                                .foregroundStyle(secondaryInk.opacity(0.6))
                            Button {
                                BreezeHaptics.selection()
                                bindings.actions.onOpenAlbum(song)
                            } label: {
                                Text(cleanAlbum)
                                    .font(.system(size: 13, weight: .regular))
                                    .foregroundStyle(secondaryInk.opacity(0.82))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // 评论入口带计数角标
            if let song {
                Button {
                    BreezeHaptics.lightImpact(intensity: 0.68)
                    bindings.actions.onOpenComments(song)
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "bubble.right")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(primaryInk.opacity(0.86))
                            .frame(width: 38, height: 38)

                        let badge = PlayerFormatting.formatCommentCount(state.commentCount)
                        if !badge.isEmpty {
                            Text(badge)
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(accent.opacity(0.85)))
                                .offset(x: 4, y: 1)
                        }
                    }
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                .accessibilityLabel("查看评论")
            }

            // 红心收藏按钮
            Button {
                BreezeHaptics.favoritePop()
                bindings.actions.onToggleFavorite()
            } label: {
                Image(systemName: state.isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(state.isFavorite ? Color(rgbHex: 0xFF4D79) : primaryInk.opacity(0.86))
                    .scaleEffect(state.isFavorite ? 1.08 : 1.0)
                    .animation(BreezeMotion.expressiveMicro, value: state.isFavorite)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.86))
            .accessibilityLabel(state.isFavorite ? "取消喜欢" : "收藏喜欢")
        }
    }

    private func utilityBadgeStrip(
        state: PlayerStageState,
        primaryInk: Color,
        controlFill: Color,
        accent: Color
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // 音质切换徽章
                badgeButton(
                    icon: "hifispeaker.2",
                    title: state.currentQualityLabel.isEmpty ? state.preferredQuality.shortBadge : state.currentQualityLabel,
                    isHighlighted: state.preferredQuality >= .lossless,
                    primaryInk: primaryInk,
                    fill: controlFill,
                    accent: accent
                ) {
                    BreezeHaptics.selection()
                    activeSubSheet = .quality
                }

                // 声场与 10 段 PEQ 工作台
                badgeButton(
                    icon: "waveform.path.ecg",
                    title: state.audioEffectConfig.isEnabled ? state.audioEffectConfig.currentPreset.label : "音效",
                    isHighlighted: state.audioEffectConfig.isEnabled,
                    primaryInk: primaryInk,
                    fill: controlFill,
                    accent: accent
                ) {
                    BreezeHaptics.selection()
                    activeSubSheet = .audioEffect
                }

                // 心流白噪音与专注舱
                badgeButton(
                    icon: "cloud.rain",
                    title: state.focusPodState.isRunning
                        ? state.focusPodState.formattedRemaining
                        : (state.ambientMixerState.masterEnabled ? "白噪音" : "专注舱"),
                    isHighlighted: state.focusPodState.isRunning || state.ambientMixerState.masterEnabled,
                    primaryInk: primaryInk,
                    fill: controlFill,
                    accent: accent
                ) {
                    BreezeHaptics.selection()
                    activeSubSheet = .focusPod
                }

                // Climax 30s 副歌速刷一键解锁全曲
                if state.climaxModeEnabled && !state.climaxUnlockedForCurrentSong {
                    badgeButton(
                        icon: "flame.fill",
                        title: "解锁完整版",
                        isHighlighted: true,
                        primaryInk: primaryInk,
                        fill: controlFill,
                        accent: accent
                    ) {
                        BreezeHaptics.mediumImpact()
                        bindings.actions.onUnlockFullTrack()
                    }
                }

                // 外部蓝牙/USB DAC 路由实时显示
                if routeMonitor.isExternalBluetoothOrAirPlay {
                    HStack(spacing: 4) {
                        Image(systemName: routeMonitor.routeSymbolName)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(routeMonitor.routeLabel)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(primaryInk.opacity(0.82))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(Capsule().fill(controlFill))
                }
            }
        }
    }

    private func badgeButton(
        icon: String,
        title: String,
        isHighlighted: Bool,
        primaryInk: Color,
        fill: Color,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(isHighlighted ? accent : primaryInk.opacity(0.86))
            .padding(.horizontal, 10.5)
            .padding(.vertical, 5.5)
            .background(
                Capsule(style: .continuous)
                    .fill(isHighlighted ? accent.opacity(0.18) : fill)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isHighlighted ? accent.opacity(0.45) : Color.clear, lineWidth: 0.7)
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
    }

    private func primaryTransportBar(
        state: PlayerStageState,
        primaryInk: Color,
        playButtonGlyphColor: Color,
        controlFill: Color,
        accent: Color,
        isCompact: Bool
    ) -> some View {
        let playBtnSize: CGFloat = isCompact ? 56 : 68
        let skipIconSize: CGFloat = isCompact ? 22 : 26
        let sideIconSize: CGFloat = isCompact ? 18 : 20

        return HStack(spacing: 0) {
            // 播放模式
            Button {
                BreezeHaptics.selection()
                bindings.actions.onCyclePlayMode()
            } label: {
                Image(systemName: playModeSymbol(state.playMode))
                    .font(.system(size: sideIconSize, weight: .semibold))
                    .foregroundStyle(primaryInk.opacity(0.84))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
            .accessibilityLabel("切换播放模式，当前 \(state.playMode.label)")

            Spacer()

            // 上一首
            Button {
                BreezeHaptics.lightImpact(intensity: 0.78)
                bindings.actions.onPrevious()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: skipIconSize, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
            .accessibilityLabel("上一首")

            Spacer()

            // 主播停圆形光感主按钮
            Button {
                BreezeHaptics.mediumImpact(intensity: 0.82)
                bindings.actions.onTogglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(primaryInk)
                        .frame(width: playBtnSize, height: playBtnSize)
                        .shadow(color: accent.opacity(0.32), radius: 14, x: 0, y: 6)

                    if state.isBuffering {
                        ProgressView()
                            .tint(playButtonGlyphColor)
                    } else {
                        PlayerPlayPauseMorphGlyph(
                            isPlaying: state.isPlaying,
                            color: playButtonGlyphColor,
                            size: isCompact ? 20 : 24
                        )
                    }
                }
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
            .accessibilityLabel(state.isPlaying ? "暂停播放" : "开始播放")

            Spacer()

            // 下一首
            Button {
                BreezeHaptics.lightImpact(intensity: 0.78)
                bindings.actions.onNext()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: skipIconSize, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
            .accessibilityLabel("下一首")

            Spacer()

            // 播放队列
            Button {
                BreezeHaptics.selection()
                activeSubSheet = .queue
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: sideIconSize, weight: .semibold))
                    .foregroundStyle(primaryInk.opacity(0.84))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
            .accessibilityLabel("打开播放队列")
        }
    }

    private func bottomIconChip(
        icon: String,
        label: String,
        isActive: Bool,
        primaryInk: Color,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16.5, weight: .medium))
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(isActive ? accent : primaryInk)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
    }

    // MARK: - Pull-To-Dismiss Physics Gesture

    private var pullToDismissGesture: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .global)
            .onChanged { value in
                let dy = value.translation.height
                let dx = value.translation.width
                guard dy > 0 && abs(dy) > abs(dx) * 1.15 else { return }
                isDismissDragging = true
                dismissDragOffsetY = dy
            }
            .onEnded { value in
                guard isDismissDragging else { return }
                let dy = value.translation.height
                let projectedDy = value.predictedEndTranslation.height
                if dy >= 118 || projectedDy >= 220 {
                    BreezeHaptics.lightImpact(intensity: 0.65)
                    dismissDragOffsetY = 0
                    isDismissDragging = false
                    onDismiss()
                } else {
                    withAnimation(BreezeMotion.resolved(BreezeMotion.gentleBounce, reducedMotion: reduceMotion)) {
                        dismissDragOffsetY = 0
                        isDismissDragging = false
                    }
                }
            }
    }

    // MARK: - Sub-Sheet Routing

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
                    onOpenHdArtwork: {
                        Task {
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showHdArtworkCover = true
                        }
                    },
                    onOpenLyricPoster: { openChained(.lyricPoster) }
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
        Task {
            try? await Task.sleep(nanoseconds: 240_000_000)
            activeSubSheet = target
        }
    }

    private func detentsForSubSheet(_ sheet: ActivePlayerSubSheet) -> Set<PresentationDetent> {
        switch sheet {
        case .quality, .speedPitch, .sleepTimer, .songDetail, .songDownload:
            return [.medium, .large]
        case .queue, .more, .lyricSettings:
            return [.fraction(0.74), .large]
        case .lyricPoster, .audioEffect, .focusPod, .hdArtwork:
            return [.large]
        }
    }

    private func playModeSymbol(_ mode: PlayMode) -> String {
        switch mode {
        case .repeatAll: return "repeat"
        case .repeatOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }
}

// MARK: - BreezeCometProgressBar (Climax Range Highlight + Haptic Snap + Tabular Timestamps)

/// 彗星尾迹高精度音乐进度条：
/// - 实时高频进度读取、已缓冲灰轨、Climax 30s 副歌高潮区间高亮段；
/// - 拖动时轨身丝滑增粗、滑块发光膨胀、触达端点/副歌起点自动触发 Taptic Engine 轻点反馈；
/// - 两侧等宽数字时间戳 (`MM:SS`) 防数字宽度抖动。
private struct BreezeCometProgressBar: View {
    let song: Song?
    let state: PlayerStageState
    let livePositionMsProvider: @MainActor () -> Int64
    let accentColor: Color
    let trackColor: Color
    let textColor: Color
    let onSeekToMs: @MainActor (Int64) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isDragging: Bool = false
    @State private var dragFraction: Double = 0
    @State private var lastSnappedMilestone: Int = -1

    var body: some View {
        let totalMs = max(state.durationMs, song?.durationMs ?? 0)
        let shouldTick = state.isPlaying && !isDragging && totalMs > 0 && scenePhase == .active && !reduceMotion

        TimelineView(.animation(paused: !shouldTick)) { _ in
            let livePosMs: Int64 = isDragging
                ? Int64(Double(totalMs) * dragFraction)
                : (state.isPlaying ? livePositionMsProvider() : state.positionMs)
            let safePosMs = min(max(livePosMs, 0), max(totalMs, 1))
            let playFraction = totalMs > 0 ? min(max(Double(safePosMs) / Double(totalMs), 0), 1) : 0
            let bufFraction = totalMs > 0 ? min(max(Double(state.bufferedPositionMs) / Double(totalMs), 0), 1) : 0

            VStack(spacing: 6) {
                GeometryReader { geo in
                    let w = max(geo.size.width, 40)
                    let trackH: CGFloat = isDragging ? 5.5 : 3.5
                    let thumbD: CGFloat = isDragging ? 15.0 : 9.5
                    let thumbX = w * CGFloat(playFraction)

                    ZStack(alignment: .leading) {
                        // 底层轨道
                        Capsule()
                            .fill(trackColor)
                            .frame(height: trackH)

                        // 已缓冲进度轨道
                        if bufFraction > playFraction {
                            Capsule()
                                .fill(Color.white.opacity(0.24))
                                .frame(width: max(0, w * CGFloat(bufFraction)), height: trackH)
                        }

                        // Climax 30s 副歌高潮高亮区间标带
                        if let song, totalMs > 30_000, (state.climaxModeEnabled || song.climaxStartMs > 0) {
                            let cStart = min(max(Double(song.effectiveClimaxStartMs) / Double(totalMs), 0), 1)
                            let cEnd = min(max(Double(song.effectiveClimaxEndMs) / Double(totalMs), cStart), 1)
                            let segW = max(6, w * CGFloat(cEnd - cStart))
                            Capsule()
                                .fill(Color(rgbHex: 0xFFB74D, alpha: 0.55))
                                .frame(width: segW, height: trackH)
                                .offset(x: w * CGFloat(cStart))
                        }

                        // 已播进度彗星渐变轨
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [accentColor.opacity(0.70), accentColor],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(0, thumbX), height: trackH)

                        // 发光拖动圆点
                        Circle()
                            .fill(Color.white)
                            .frame(width: thumbD, height: thumbD)
                            .shadow(color: accentColor.opacity(isDragging ? 0.75 : 0.40), radius: isDragging ? 8 : 4)
                            .offset(x: min(max(thumbX - thumbD * 0.5, 0), w - thumbD))
                    }
                    .frame(height: 26)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard totalMs > 0 else { return }
                                if !isDragging {
                                    isDragging = true
                                    BreezeHaptics.prepareSelection()
                                }
                                let f = min(max(Double(value.location.x / w), 0), 1)
                                dragFraction = f
                                triggerMilestoneHapticIfNeeded(fraction: f, totalMs: totalMs)
                            }
                            .onEnded { value in
                                guard totalMs > 0 else {
                                    isDragging = false
                                    return
                                }
                                let f = min(max(Double(value.location.x / w), 0), 1)
                                let targetMs = Int64((Double(totalMs) * f).rounded())
                                isDragging = false
                                lastSnappedMilestone = -1
                                BreezeHaptics.lightImpact(intensity: 0.6)
                                onSeekToMs(targetMs)
                            }
                    )
                    .animation(.easeOut(duration: 0.14), value: isDragging)
                }
                .frame(height: 26)

                // 等宽时间戳行
                HStack {
                    Text(PlayerFormatting.formatDuration(safePosMs))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isDragging ? accentColor : textColor)
                    Spacer()
                    if state.climaxModeEnabled && !state.climaxUnlockedForCurrentSong {
                        Text("副歌高潮片段")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color(rgbHex: 0xFFB74D))
                    }
                    Spacer()
                    Text(PlayerFormatting.formatDuration(totalMs))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(textColor)
                }
            }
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
    }
}
