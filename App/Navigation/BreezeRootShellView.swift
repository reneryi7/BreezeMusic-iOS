import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - BreezeRootShellView (Theme + Adaptive Layout + Verification + PiP Host)

/// Top-level Universal iPhone / iPadOS shell root view.
/// Injects theme palette, real window adaptive geometry, verification WebView coordinator,
/// and the persistent 1x1 `PipLyricHostView` before rendering `BreezeRootShellContentView`.
public struct BreezeRootShellView: View {
    public let container: BreezeAppContainer

    public init(container: BreezeAppContainer) {
        self.container = container
    }

    public var body: some View {
        BreezeRootShellContentView(container: container)
            .background(alignment: .bottomLeading) {
                // Keep AVSampleBufferDisplayLayer mounted in the window hierarchy for instant PiP startup
                PipLyricHostView(engine: PipFloatingLyricEngine.shared)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .breezeVerificationHost(
                coordinator: container.kugouClient.verificationCoordinator,
                isEnabled: !container.isPresentingSelfHostedVerificationModal
            )
            .breezeProvideAdaptiveLayout()
            .breezeTheme(manager: container.themeManager)
    }
}

// MARK: - Adaptive Shell Content (Bottom-Bar Dual Stack & iPad Landscape Dual-Pane)

private struct BreezeRootShellContentView: View {
    @Bindable var container: BreezeAppContainer

    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var hasMountedLibraryTab: Bool = false

    private var isDualPaneMode: Bool {
        adaptiveLayout.navigationMode == .dualPaneHome
    }

    private var isAtRootOfCurrentNavigation: Bool {
        if isDualPaneMode {
            return container.dualPanePath.isEmpty
        }
        switch container.selectedTab {
        case .discover:
            return container.discoverPath.isEmpty
        case .library:
            return container.libraryPath.isEmpty
        }
    }

    private var activeTopRoute: BreezeRoute? {
        if isDualPaneMode {
            return container.dualPanePath.last
        }
        switch container.selectedTab {
        case .discover:
            return container.discoverPath.last
        case .library:
            return container.libraryPath.last
        }
    }

    private var isCurrentRouteHidingMiniPlayer: Bool {
        switch activeTopRoute {
        case .settings, .accountManagement:
            return true
        default:
            return false
        }
    }

    private var shouldShowFloatingMiniPlayer: Bool {
        container.playbackStore.currentSong != nil
            && !container.isNowPlayingPresented
            && !container.isCarDrivingModePresented
            && !isCurrentRouteHidingMiniPlayer
    }

    private var shouldShowBottomTabBar: Bool {
        !isDualPaneMode
            && isAtRootOfCurrentNavigation
            && !container.isNowPlayingPresented
            && !container.isCarDrivingModePresented
    }

    private var shouldShowPhoneDockedBottomBar: Bool {
        shouldShowBottomTabBar && !adaptiveLayout.isLargeScreenDevice
    }

    private var shouldShowTabletVerticalNavCapsule: Bool {
        shouldShowBottomTabBar && adaptiveLayout.isLargeScreenDevice
    }

    private var dynamicBottomContentInset: CGFloat {
        if shouldShowPhoneDockedBottomBar && shouldShowFloatingMiniPlayer {
            return 154
        }
        if shouldShowPhoneDockedBottomBar {
            return 88
        }
        if shouldShowFloatingMiniPlayer {
            return isDualPaneMode ? 104 : 96
        }
        return 28
    }

    private var bottomScrollEdgeFadeHeight: CGFloat {
        if shouldShowPhoneDockedBottomBar && shouldShowFloatingMiniPlayer {
            return 196
        }
        if shouldShowPhoneDockedBottomBar {
            return 126
        }
        if shouldShowFloatingMiniPlayer {
            return 132
        }
        return 0
    }

    private var activeTabIndex: Double {
        container.selectedTab == .library ? 1.0 : 0.0
    }

    private var activeCoverTintSRGB: SRGBColor? {
        guard container.themeManager.dynamicCoverColorEnabled,
              let cached = CoverPaletteExtractor.shared.resolveCachedSync(for: container.playbackStore.currentSong?.coverUrl) else {
            return nil
        }
        return cached.dominantAccentSRGB
    }

    private var activeCoverRoles: CoverColorRoles {
        let seed: SRGBColor
        if container.themeManager.dynamicCoverColorEnabled,
           let cached = CoverPaletteExtractor.shared.resolveCachedSync(for: container.playbackStore.currentSong?.coverUrl) {
            seed = cached.dominantAccentSRGB
        } else {
            seed = palette.brandPrimarySRGB
        }
        return CoverColorRolesEngine.resolveRoles(seed: seed, isDark: isDark)
    }

    private var sheetModalBinding: Binding<BreezeGlobalModal?> {
        Binding(
            get: {
                guard let modal = container.activeModal, !modal.prefersFullScreenPresentation else {
                    return nil
                }
                return modal
            },
            set: { nextValue in
                if nextValue == nil,
                   let current = container.activeModal,
                   !current.prefersFullScreenPresentation {
                    container.activeModal = nil
                } else if let nextValue {
                    container.activeModal = nextValue
                }
            }
        )
    }

    private var fullScreenModalBinding: Binding<BreezeGlobalModal?> {
        Binding(
            get: {
                guard let modal = container.activeModal, modal.prefersFullScreenPresentation else {
                    return nil
                }
                return modal
            },
            set: { nextValue in
                if nextValue == nil,
                   let current = container.activeModal,
                   current.prefersFullScreenPresentation {
                    container.activeModal = nil
                } else if let nextValue {
                    container.activeModal = nextValue
                }
            }
        )
    }

    var body: some View {
        ZStack {
            BreezeStageBackground {
                if isDualPaneMode {
                    dualPaneNavigationHost
                } else {
                    bottomBarNavigationHost
                }
            }
            .environment(\.breezeBottomContentInset, dynamicBottomContentInset)

            // Soft theme-adaptive bottom scroll-edge fade extending cleanly through the bottom safe area
            if bottomScrollEdgeFadeHeight > 0 {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    BreezeBottomScrollEdgeFade(height: bottomScrollEdgeFadeHeight)
                }
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
                .zIndex(19)
            }

            // Tablet portrait / Split View left-edge vertically centered floating nav capsule
            ZStack(alignment: .leading) {
                if shouldShowTabletVerticalNavCapsule {
                    tabletLeftVerticalNavCapsule
                        .padding(.leading, 12)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .leading).combined(with: .opacity)
                        )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .animation(
                BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion),
                value: shouldShowTabletVerticalNavCapsule
            )
            .zIndex(20)

            // Bottom chrome: floating Liquid Glass MiniPlayerBar + iPhone floating Liquid Glass capsule tab bar
            VStack(spacing: 0) {
                Spacer(minLength: 0)

                BreezeGlassEffectContainer(spacing: 10) {
                    VStack(spacing: 9) {
                        if shouldShowFloatingMiniPlayer {
                            MiniPlayerBar(
                                viewModel: container.playbackStore,
                                onExpandPlayer: {
                                    container.openNowPlaying()
                                },
                                onOpenQueue: {
                                    container.activeModal = .playQueue
                                }
                            )
                            .padding(.horizontal, isDualPaneMode ? 24 : 14)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .move(edge: .bottom).combined(with: .opacity)
                            )
                        }

                        if shouldShowPhoneDockedBottomBar {
                            phoneDockedBottomTabBar
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .move(edge: .bottom).combined(with: .opacity)
                                )
                        }
                    }
                }
                .padding(.bottom, shouldShowPhoneDockedBottomBar ? 6 : 12)
            }
            .animation(
                BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion),
                value: shouldShowFloatingMiniPlayer
            )
            .animation(
                BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion),
                value: shouldShowPhoneDockedBottomBar
            )
            .zIndex(21)

            // Full-screen NowPlaying immersive stage (strict non-empty currentSong guard)
            if container.isNowPlayingPresented && container.playbackStore.currentSong != nil {
                NowPlayingSheet(
                    viewModel: container.playbackStore,
                    isPresented: container.isNowPlayingPresented,
                    onDismiss: {
                        withAnimation(BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion)) {
                            container.isNowPlayingPresented = false
                        }
                    }
                )
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .bottom).combined(with: .opacity)
                )
                .zIndex(50)
            }

            // Full-screen phone Car Driving Mode stage (pure native phone driving UI)
            if container.isCarDrivingModePresented {
                CarDrivingModeView(
                    stageState: container.playbackStore.makeCarDrivingStageState(
                        quickPlaylists: container.libraryHomeViewModel.allManageablePlaylists
                    ),
                    actions: container.playbackStore.makeCarDrivingStageActions(
                        onSelectQuickSource: { source in
                            container.handleCarQuickMusicSource(source)
                        },
                        onSelectPlaylist: { playlist in
                            container.playEntirePlaylist(playlist)
                        },
                        onExitDrivingMode: {
                            container.exitCarDrivingMode()
                        }
                    )
                )
                .transition(.opacity)
                .zIndex(60)
            }

            // Top overlay: Zero-prompt Smart Clipboard UIPasteControl banner + transient Toast pill
            // (Hidden over Car Driving Mode so toast pills never obscure the top-left exit button.)
            if !container.isCarDrivingModePresented {
                VStack(spacing: 8) {
                    SmartClipboardBannerView(monitor: SmartClipboardMonitor.shared)

                    if let toast = container.toastMessage, !toast.isEmpty {
                        BreezeToastBannerView(message: toast)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .move(edge: .top).combined(with: .opacity)
                            )
                    }

                    Spacer(minLength: 0)
                }
                .padding(.top, 8)
                .padding(.horizontal, 16)
                .animation(
                    BreezeMotion.resolved(BreezeMotion.floatingPopupEnter, reducedMotion: reduceMotion),
                    value: container.toastMessage
                )
                .zIndex(90)
            }
        }
        .animation(
            BreezeMotion.resolved(BreezeMotion.spatialSheetEnter, reducedMotion: reduceMotion),
            value: container.isNowPlayingPresented
        )
        .animation(.easeInOut(duration: 0.24), value: container.isCarDrivingModePresented)
        .onAppear {
            container.isDualPaneNavigationActive = isDualPaneMode
            if container.selectedTab == .library {
                hasMountedLibraryTab = true
            }
            syncIdleTimerPolicy()
        }
        .onChange(of: container.selectedTab) { _, newTab in
            if newTab == .library && !hasMountedLibraryTab {
                hasMountedLibraryTab = true
            }
        }
        .onChange(of: isDualPaneMode) { _, newValue in
            container.transitionNavigationMode(toDualPane: newValue)
        }
        .onChange(of: container.playbackStore.currentSong?.id) { _, newSongId in
            if newSongId == nil && container.isNowPlayingPresented {
                container.isNowPlayingPresented = false
            }
            syncIdleTimerPolicy()
        }
        .onChange(of: container.isNowPlayingPresented) { _, _ in
            syncIdleTimerPolicy()
        }
        .onChange(of: container.isCarDrivingModePresented) { _, _ in
            syncIdleTimerPolicy()
        }
        .onChange(of: container.themeManager.keepScreenAwake) { _, _ in
            syncIdleTimerPolicy()
        }
        .onChange(of: container.playbackStore.isPlaying) { _, _ in
            syncIdleTimerPolicy()
        }
        .onChange(of: container.playbackStore.lyricPreferences.keepScreenOn) { _, _ in
            syncIdleTimerPolicy()
        }
        .onChange(of: scenePhase) { _, _ in
            syncIdleTimerPolicy()
        }
        .sheet(item: sheetModalBinding) { modal in
            modalContentView(for: modal)
        }
        .fullScreenCover(item: fullScreenModalBinding) { modal in
            modalContentView(for: modal)
        }
    }

    // MARK: - Bottom-Bar Dual Persistent NavigationStacks (iPhone & iPad Portrait / Split View)

    private var bottomBarNavigationHost: some View {
        let isDiscoverSelected = container.selectedTab == .discover
        let isLibrarySelected = container.selectedTab == .library
        let shouldMountLibraryStack = hasMountedLibraryTab || isLibrarySelected
        let tabCrossfade: Animation? = reduceMotion ? nil : .easeOut(duration: 0.16)

        return ZStack {
            NavigationStack(path: $container.discoverPath) {
                discoverHomeRoot(showSettingsButton: false)
                    .navigationDestination(for: BreezeRoute.self) { route in
                        destinationView(for: route)
                            .toolbar(route.hidesSystemNavigationBar ? .hidden : .visible, for: .navigationBar)
                            .breezeEnableInteractivePopGesture(route.hidesSystemNavigationBar)
                    }
            }
            .opacity(isDiscoverSelected ? 1.0 : 0.0)
            .zIndex(isDiscoverSelected ? 1 : 0)
            .allowsHitTesting(isDiscoverSelected)
            .accessibilityHidden(!isDiscoverSelected)

            if shouldMountLibraryStack {
                NavigationStack(path: $container.libraryPath) {
                    libraryHomeRoot(showSearchAndSettings: true)
                        .navigationDestination(for: BreezeRoute.self) { route in
                            destinationView(for: route)
                                .toolbar(route.hidesSystemNavigationBar ? .hidden : .visible, for: .navigationBar)
                                .breezeEnableInteractivePopGesture(route.hidesSystemNavigationBar)
                        }
                }
                .opacity(isLibrarySelected ? 1.0 : 0.0)
                .zIndex(isLibrarySelected ? 1 : 0)
                .allowsHitTesting(isLibrarySelected)
                .accessibilityHidden(!isLibrarySelected)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(tabCrossfade, value: container.selectedTab)
    }

    // MARK: - iPadOS Landscape Dual-Pane Home (`navigationMode == .dualPaneHome`)

    private var dualPaneNavigationHost: some View {
        NavigationStack(path: $container.dualPanePath) {
            GeometryReader { proxy in
                let leftWidth = max(440, min(proxy.size.width * 0.54, proxy.size.width - 360))
                HStack(spacing: 0) {
                    discoverHomeRoot(showSettingsButton: false)
                        .frame(width: leftWidth)

                    Rectangle()
                        .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                        .frame(width: 0.75)
                        .ignoresSafeArea(edges: .vertical)

                    libraryHomeRoot(showSearchAndSettings: true)
                        .frame(maxWidth: .infinity)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: BreezeRoute.self) { route in
                destinationView(for: route)
                    .toolbar(route.hidesSystemNavigationBar ? .hidden : .visible, for: .navigationBar)
                    .breezeEnableInteractivePopGesture(route.hidesSystemNavigationBar)
            }
        }
    }

    // MARK: - Root Home Panes

    @ViewBuilder
    private func discoverHomeRoot(showSettingsButton: Bool) -> some View {
        DiscoverHomeView(
            viewModel: container.discoverViewModel,
            currentSong: container.playbackStore.currentSong,
            isPlaying: container.playbackStore.isPlaying,
            showSettingsButton: showSettingsButton,
            onSearchClick: {
                container.navigate(to: .search)
            },
            onRecognizeClick: {
                container.openAudioRecognize(autoStart: true)
            },
            onSettingsClick: {
                container.navigate(to: .settings(initialCategory: nil))
            },
            onOpenDailyRecommend: {
                container.navigate(to: .dailyRecommend)
            },
            onOpenNewSongExpress: {
                container.navigate(to: .newSongExpress(language: nil))
            },
            onOpenRadioSquare: { channelId in
                container.navigate(to: .radioSquare(channelId: channelId))
            },
            onOpenRankSquare: { rankId in
                container.navigate(to: .rankSquare(rankId: rankId))
            },
            onOpenInspirationPlaylists: { tab, sceneId in
                container.navigate(to: .inspirationPlaylists(tab: tab, sceneId: sceneId))
            },
            onOpenPlaylist: { playlistId in
                container.openPlaylist(byId: playlistId)
            },
            onOpenRecommendationPreference: {
                container.navigate(to: .settings(initialCategory: .recommendation))
            },
            onPlaySongs: { song, queue, sourceKey in
                let startIdx = queue.firstIndex(where: { $0.id == song.id || ($0.hash == song.hash && !song.hash.isEmpty) }) ?? 0
                let effectiveQueue = queue.isEmpty ? [song] : queue
                container.playbackStore.playQueue(
                    songs: effectiveQueue,
                    startIndex: startIdx,
                    sourceKey: sourceKey
                )
            },
            onPlayPersonalFm: { song, queue in
                let startIdx = queue.firstIndex(where: { $0.id == song.id || ($0.hash == song.hash && !song.hash.isEmpty) }) ?? 0
                let effectiveQueue = queue.isEmpty ? [song] : queue
                container.playbackStore.playQueue(
                    songs: effectiveQueue,
                    startIndex: startIdx,
                    sourceKey: "personal_fm",
                    isPersonalFm: true
                )
            },
            onTogglePlayPause: {
                container.playbackStore.togglePlayPause()
            },
            onSongMoreClick: { song in
                container.activeModal = .songActions(song)
            },
            onToggleFavoriteSong: { song in
                container.playbackStore.toggleFavorite(song: song)
            }
        )
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private func libraryHomeRoot(showSearchAndSettings: Bool) -> some View {
        LibraryHomeView(
            viewModel: container.libraryHomeViewModel,
            isMusicDownloadEnabled: container.permissionCenter.isEnabled(.musicDownloadAndLyricSave),
            focusPodState: container.playbackStore.focusPodState,
            onOpenLogin: {
                container.activeModal = .login(initialTab: .kugouQr)
            },
            onOpenAccountManagement: {
                container.navigate(to: .accountManagement)
            },
            onOpenVipCenter: {
                container.activeModal = .vipCenter
            },
            onOpenLocalAndCloud: {
                container.navigate(to: .localAndCloud(tab: container.settingsViewModel.playbackPreferences.localCloudDefaultTab))
            },
            onOpenListenRank: {
                container.navigate(to: .listenRank)
            },
            onOpenRecentPlays: {
                container.navigate(to: .userAssets(tab: .recentPlays))
            },
            onOpenUserAssetsHub: {
                container.navigate(to: .userAssets(tab: .followedArtists))
            },
            onOpenPlaylist: { playlist in
                container.navigate(to: .playlistDetail(playlist))
            },
            onOpenSearch: showSearchAndSettings ? {
                container.navigate(to: .search)
            } : nil,
            onOpenSettings: showSearchAndSettings ? {
                container.navigate(to: .settings(initialCategory: nil))
            } : nil,
            onOpenDownloadQueue: container.permissionCenter.isEnabled(.musicDownloadAndLyricSave) ? {
                container.libraryHomeViewModel.markDownloadQueueViewed()
                container.navigate(to: .settings(initialCategory: .download))
            } : nil,
            onOpenFocusPod: {
                container.activeModal = .focusPod
            },
            onOpenArtist: { id, name in
                container.openArtist(id: id, name: name)
            },
            onOpenAlbum: { id, name in
                container.navigate(to: .albumDetail(id: id, name: name))
            },
            onPlaySongs: { song, queue in
                let list = queue.isEmpty ? [song] : queue
                let idx = list.firstIndex(where: { $0.id == song.id }) ?? 0
                container.playbackStore.playQueue(songs: list, startIndex: idx, sourceKey: "library_purchased")
            }
        )
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: - iOS 26 Floating Liquid Glass Capsule Bottom Tab Bar (iPhone)

    private var phoneDockedBottomTabBar: some View {
        let capsuleWidth: CGFloat = isEnglish ? 256 : 236
        let pillWidth: CGFloat = isEnglish ? 116 : 108

        return BreezeFrostedSurface(
            capsuleVariant: .floatingCapsule,
            coverTint: activeCoverTintSRGB,
            isInteractive: true
        ) {
            ZStack {
                BreezeHorizontalNavPillSlider(
                    slideProgress: activeTabIndex,
                    pillBaseWidth: pillWidth,
                    isDark: isDark,
                    primaryColor: palette.brandPrimary,
                    cyanColor: palette.cyanAccent,
                    reduceMotion: reduceMotion
                )

                HStack(spacing: 0) {
                    ForEach(BreezeMainTab.allCases) { tab in
                        let isSelected = container.selectedTab == tab
                        let morphProgress: Double = isSelected ? 1.0 : 0.0
                        let titleText = tab.localizedTitle(isEnglish: isEnglish)
                        let labelColor: Color = isSelected
                            ? palette.brandPrimary
                            : (isDark ? palette.textSecondary.opacity(0.76) : Color(rgbHex: 0x1E2F47).opacity(0.78))

                        Button {
                            BreezeHaptics.selection()
                            if container.selectedTab == tab {
                                container.popToRootOfActiveTab()
                            } else {
                                container.selectedTab = tab
                            }
                        } label: {
                            HStack(spacing: isEnglish ? 5 : 6) {
                                if tab == .discover {
                                    BreezeDiscoverDualStateIcon(progress: morphProgress, isDark: isDark)
                                        .frame(width: 24, height: 24)
                                } else {
                                    BreezeLibraryDualStateIcon(progress: morphProgress, isDark: isDark)
                                        .frame(width: 24, height: 24)
                                }

                                Text(titleText)
                                    .font(.system(size: isEnglish ? 12.5 : 13, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(labelColor)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .scaleEffect((isSelected && !reduceMotion) ? 1.04 : 1.0)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94, pressedOpacity: 0.85))
                        .accessibilityLabel(titleText)
                        .accessibilityIdentifier("breeze.tab.\(tab.rawValue)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, 6)
            .frame(width: capsuleWidth, height: 54)
            .animation(
                BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reduceMotion),
                value: container.selectedTab
            )
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: - Tablet Portrait / Split View Left Floating Liquid Glass Vertical Capsule

    private var tabletLeftVerticalNavCapsule: some View {
        BreezeFrostedSurface(
            variant: .floatingCapsule,
            cornerRadius: 32,
            coverTint: activeCoverTintSRGB,
            isInteractive: true
        ) {
            ZStack {
                BreezeVerticalNavPillSlider(
                    slideProgress: activeTabIndex,
                    pillBaseHeight: 62,
                    isDark: isDark,
                    primaryColor: palette.brandPrimary,
                    cyanColor: palette.cyanAccent,
                    reduceMotion: reduceMotion
                )

                VStack(spacing: 0) {
                    ForEach(BreezeMainTab.allCases) { tab in
                        let isSelected = container.selectedTab == tab
                        let morphProgress: Double = isSelected ? 1.0 : 0.0
                        let titleText = tab.localizedTitle(isEnglish: isEnglish)
                        let labelColor: Color = isSelected
                            ? palette.brandPrimary
                            : (isDark ? palette.textSecondary.opacity(0.76) : Color(rgbHex: 0x1E2F47).opacity(0.78))

                        Button {
                            BreezeHaptics.selection()
                            if container.selectedTab == tab {
                                container.popToRootOfActiveTab()
                            } else {
                                container.selectedTab = tab
                            }
                        } label: {
                            VStack(spacing: 3) {
                                if tab == .discover {
                                    BreezeDiscoverDualStateIcon(progress: morphProgress, isDark: isDark)
                                        .frame(width: 24, height: 24)
                                } else {
                                    BreezeLibraryDualStateIcon(progress: morphProgress, isDark: isDark)
                                        .frame(width: 24, height: 24)
                                }

                                Text(titleText)
                                    .font(.system(
                                        size: isEnglish ? 11.0 : (isSelected ? 12.0 : 11.5),
                                        weight: isSelected ? .semibold : .medium
                                    ))
                                    .foregroundStyle(labelColor)
                                    .lineLimit(1)
                                    .minimumScaleFactor(isEnglish ? 0.85 : 1.0)
                            }
                            .scaleEffect((isSelected && !reduceMotion) ? 1.05 : 1.0)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94, pressedOpacity: 0.85))
                        .hoverEffect(.highlight)
                        .accessibilityLabel(titleText)
                        .accessibilityIdentifier("breeze.tab.\(tab.rawValue)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .frame(width: isEnglish ? 76 : 64, height: 152)
            .animation(
                BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reduceMotion),
                value: container.selectedTab
            )
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: - Complete 16-Route Navigation Destination Mapping

    @ViewBuilder
    private func destinationView(for route: BreezeRoute) -> some View {
        switch route {
        case .search:
            SearchScreenView(
                viewModel: container.searchViewModel,
                currentPlayingSongId: container.playbackStore.currentSong?.id,
                isPlaying: container.playbackStore.isPlaying,
                showBackButton: true,
                bottomContentInset: shouldShowFloatingMiniPlayer ? 116 : 32,
                onBack: {
                    container.popCurrentRoute()
                },
                onOpenAudioRecognize: {
                    container.openAudioRecognize(autoStart: true)
                },
                onPlaySong: { song, contextQueue in
                    let effectiveQueue = contextQueue.isEmpty ? [song] : contextQueue
                    let idx = effectiveQueue.firstIndex(where: { $0.id == song.id || ($0.hash == song.hash && !song.hash.isEmpty) }) ?? 0
                    container.playbackStore.playQueue(songs: effectiveQueue, startIndex: idx, sourceKey: "search")
                },
                onMoreSongAction: { song in
                    container.activeModal = .songActions(song)
                },
                onOpenPlaylist: { item, _ in
                    container.openPlaylist(from: item)
                },
                onOpenAlbum: { album in
                    container.navigate(to: .albumDetail(id: album.id, name: album.name))
                },
                onOpenArtist: { artist in
                    container.openArtist(id: artist.id, name: artist.name)
                }
            )
            .toolbar(.hidden, for: .navigationBar)

        case .dailyRecommend:
            DailyRecommendView(
                viewModel: container.discoverViewModel,
                currentSong: container.playbackStore.currentSong,
                onBack: {
                    container.popCurrentRoute()
                },
                onPlaySongs: { song, queue, sourceKey in
                    let effectiveQueue = queue.isEmpty ? [song] : queue
                    let idx = effectiveQueue.firstIndex(where: { $0.id == song.id || ($0.hash == song.hash && !song.hash.isEmpty) }) ?? 0
                    container.playbackStore.playQueue(songs: effectiveQueue, startIndex: idx, sourceKey: sourceKey)
                },
                onCollectAllSongs: { songs in
                    guard !songs.isEmpty else { return }
                    container.activeModal = .addToPlaylist(songs)
                },
                onToggleFavoriteSong: { song in
                    container.playbackStore.toggleFavorite(song: song)
                },
                onSongMoreClick: { song in
                    container.activeModal = .songActions(song)
                }
            )
            .toolbar(.hidden, for: .navigationBar)

        case .inspirationPlaylists(let tab, let sceneId):
            InspirationPlaylistView(
                viewModel: container.discoverViewModel,
                initialTab: tab,
                initialSceneId: sceneId,
                currentSong: container.playbackStore.currentSong,
                onBack: {
                    container.popCurrentRoute()
                },
                onOpenPlaylist: { playlistId in
                    container.openPlaylist(byId: playlistId)
                },
                onPlaySongs: { song, queue, sourceKey in
                    let effectiveQueue = queue.isEmpty ? [song] : queue
                    let idx = effectiveQueue.firstIndex(where: { $0.id == song.id || ($0.hash == song.hash && !song.hash.isEmpty) }) ?? 0
                    container.playbackStore.playQueue(songs: effectiveQueue, startIndex: idx, sourceKey: sourceKey)
                },
                onSongMoreClick: { song in
                    container.activeModal = .songActions(song)
                }
            )
            .toolbar(.hidden, for: .navigationBar)

        case .radioSquare(let channelId):
            RadioSquareView(
                viewModel: container.discoverViewModel,
                initialChannelId: channelId,
                currentSong: container.playbackStore.currentSong,
                isPlaying: container.playbackStore.isPlaying,
                onBack: {
                    container.popCurrentRoute()
                },
                onPlaySongs: { song, queue, sourceKey in
                    let effectiveQueue = queue.isEmpty ? [song] : queue
                    let idx = effectiveQueue.firstIndex(where: { $0.id == song.id || ($0.hash == song.hash && !song.hash.isEmpty) }) ?? 0
                    container.playbackStore.playQueue(songs: effectiveQueue, startIndex: idx, sourceKey: sourceKey)
                },
                onSongMoreClick: { song in
                    container.activeModal = .songActions(song)
                }
            )
            .toolbar(.hidden, for: .navigationBar)

        case .rankSquare(let rankId):
            RankSquareAndDetailView(
                viewModel: container.discoverViewModel,
                initialRankId: rankId,
                currentSong: container.playbackStore.currentSong,
                onBack: {
                    container.popCurrentRoute()
                },
                onPlaySongs: { song, queue, sourceKey in
                    let effectiveQueue = queue.isEmpty ? [song] : queue
                    let idx = effectiveQueue.firstIndex(where: { $0.id == song.id || ($0.hash == song.hash && !song.hash.isEmpty) }) ?? 0
                    container.playbackStore.playQueue(songs: effectiveQueue, startIndex: idx, sourceKey: sourceKey)
                },
                onSongMoreClick: { song in
                    container.activeModal = .songActions(song)
                }
            )
            .toolbar(.hidden, for: .navigationBar)

        case .newSongExpress(let language):
            NewSongExpressView(
                viewModel: container.discoverViewModel,
                initialLanguage: language,
                currentSong: container.playbackStore.currentSong,
                onBack: {
                    container.popCurrentRoute()
                },
                onPlaySongs: { song, queue, sourceKey in
                    let effectiveQueue = queue.isEmpty ? [song] : queue
                    let idx = effectiveQueue.firstIndex(where: { $0.id == song.id || ($0.hash == song.hash && !song.hash.isEmpty) }) ?? 0
                    container.playbackStore.playQueue(songs: effectiveQueue, startIndex: idx, sourceKey: sourceKey)
                },
                onSongMoreClick: { song in
                    container.activeModal = .songActions(song)
                }
            )
            .toolbar(.hidden, for: .navigationBar)

        case .playlistDetail(let playlist):
            PlaylistDetailRouteHostView(playlist: playlist, container: container)

        case .artistDetail(let id, let name):
            ArtistDetailRouteHostView(artistId: id, artistName: name, container: container)

        case .albumDetail(let id, _):
            AlbumDetailRouteHostView(albumId: id, container: container)

        case .localAndCloud(let tab):
            LocalAndCloudRouteHostView(initialTab: tab, container: container)

        case .listenRank:
            ListenRankRouteHostView(container: container)

        case .userAssets(let tab):
            UserAssetsRouteHostView(initialTab: tab, container: container)

        case .comments(let song):
            CommentsScreenView(
                song: song,
                kugouClient: container.kugouClient,
                dynamicCoverAccentEnabled: container.themeManager.dynamicCoverColorEnabled
            )

        case .resourceComments(let target):
            ResourceCommentsScreenView(
                target: target,
                kugouClient: container.kugouClient,
                dynamicCoverAccentEnabled: container.themeManager.dynamicCoverColorEnabled
            )

        case .accountManagement:
            AccountManagementView(
                kugouClient: container.kugouClient,
                isPhotoLibraryAddEnabled: {
                    container.permissionCenter.isEnabled(.photoLibraryAdd)
                },
                isBackgroundVipEnabled: {
                    container.permissionCenter.isEnabled(.backgroundPlaybackAndVip)
                },
                onAccountChanged: {
                    Task { @MainActor in
                        await container.libraryHomeViewModel.refreshAll()
                        await container.playbackStore.refreshCloudLikedSongsIndex()
                        await container.syncRecommendationBindingToSettings()
                    }
                }
            )

        case .settings:
            SettingsRootView(
                viewModel: container.settingsViewModel,
                onDismiss: {
                    container.popCurrentRoute()
                }
            )
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    // MARK: - Global Modals Content

    @ViewBuilder
    private func modalContentView(for modal: BreezeGlobalModal) -> some View {
        switch modal {
        case .login(let initialTab):
            LoginSheetView(
                kugouClient: container.kugouClient,
                initialTab: initialTab,
                isPhotoLibraryAddEnabled: {
                    container.permissionCenter.isEnabled(.photoLibraryAdd)
                },
                onLoginSucceeded: { _, profile in
                    container.showToast("欢迎回来，\(profile.nickname.isEmpty ? "音乐旅人" : profile.nickname)")
                    Task { @MainActor in
                        await container.libraryHomeViewModel.refreshAll()
                        await container.playbackStore.refreshCloudLikedSongsIndex()
                        await container.syncRecommendationBindingToSettings()
                    }
                },
                onDismiss: {
                    container.activeModal = nil
                }
            )
            .breezeTheme(manager: container.themeManager)

        case .vipCenter:
            VipCenterSheetView(
                kugouClient: container.kugouClient,
                scheduler: VipBackgroundScheduler.shared,
                isBackgroundVipEnabled: {
                    container.permissionCenter.isEnabled(.backgroundPlaybackAndVip)
                },
                onRequestLogin: {
                    container.activeModal = .login(initialTab: .kugouQr)
                }
            )
            .breezeTheme(manager: container.themeManager)

        case .audioRecognize(let autoStart):
            AudioRecognizeView(
                viewModel: container.audioRecognizeViewModel,
                currentSong: container.playbackStore.currentSong,
                autoStartOnAppear: autoStart,
                onBack: {
                    container.audioRecognizeViewModel.stopListening(resetToIdle: true)
                    container.activeModal = nil
                },
                onSongClick: { song, queue in
                    let effectiveQueue = queue.isEmpty ? [song] : queue
                    let idx = effectiveQueue.firstIndex(where: { $0.id == song.id }) ?? 0
                    container.audioRecognizeViewModel.stopListening(resetToIdle: true)
                    container.activeModal = nil
                    container.playbackStore.playQueue(songs: effectiveQueue, startIndex: idx, sourceKey: "audio_recognize")
                },
                onPlayNext: { song in
                    container.playbackStore.enqueueNext([song])
                },
                onSongMoreClick: { song in
                    container.audioRecognizeViewModel.stopListening(resetToIdle: true)
                    container.activeModal = .songActions(song)
                },
                onOpenSearch: {
                    container.audioRecognizeViewModel.stopListening(resetToIdle: true)
                    container.activeModal = nil
                    container.navigate(to: .search)
                },
                onEnableInAppMicrophoneSwitch: {
                    container.permissionCenter.setPermission(.microphoneRecognition, enabled: true)
                    container.audioRecognizeViewModel.requestPermissionAndStart()
                }
            )
            .breezeTheme(manager: container.themeManager)

        case .audioEffectWorkbench:
            AudioEffectWorkbenchView(
                bindings: PlayerStageBindings(viewModel: container.playbackStore),
                roles: activeCoverRoles
            )
            .breezeTheme(manager: container.themeManager)

        case .focusPod:
            FocusPodSheet(
                bindings: PlayerStageBindings(viewModel: container.playbackStore),
                roles: activeCoverRoles
            )
            .breezeTheme(manager: container.themeManager)

        case .playQueue:
            PlayQueueSheet(
                bindings: PlayerStageBindings(viewModel: container.playbackStore),
                roles: activeCoverRoles
            )
            .breezeTheme(manager: container.themeManager)

        case .sharedMusicImport(let target):
            SharedMusicImportSheetView(
                target: target,
                onPlaySong: { song, queue in
                    let effectiveQueue = queue.isEmpty ? [song] : queue
                    let idx = effectiveQueue.firstIndex(where: { $0.id == song.id }) ?? 0
                    container.playbackStore.playQueue(songs: effectiveQueue, startIndex: idx, sourceKey: "shared_import")
                },
                onEnqueueNext: { song in
                    container.playbackStore.enqueueNext([song])
                },
                onOpenPlaylist: { playlist in
                    container.navigate(to: .playlistDetail(playlist))
                },
                onImportLocalPlaylist: { title, songs in
                    container.importSharedPlaylistLocally(title: title, songs: songs)
                },
                onDismiss: {
                    container.activeModal = nil
                }
            )
            .breezeTheme(manager: container.themeManager)

        case .songActions(let song):
            let downloadEnabled = container.permissionCenter.isEnabled(.musicDownloadAndLyricSave)
            SongActionSheet(
                song: song,
                isFavorite: container.playbackStore.isSongFavorite(song),
                isMusicDownloadEnabled: downloadEnabled,
                onPlayNow: {
                    container.activeModal = nil
                    container.playbackStore.play(song: song, in: [song], sourceKey: "song_action_sheet")
                },
                onPlayNext: {
                    container.activeModal = nil
                    container.playbackStore.enqueueNext([song])
                },
                onToggleFavorite: {
                    container.activeModal = nil
                    container.playbackStore.toggleFavorite(song: song)
                },
                onAddToPlaylist: {
                    container.activeModal = .addToPlaylist([song])
                },
                onOpenArtist: {
                    container.activeModal = nil
                    container.openArtist(from: song)
                },
                onOpenAlbum: {
                    container.activeModal = nil
                    container.openAlbum(from: song)
                },
                onOpenComments: song.isLocalSong ? nil : {
                    container.activeModal = nil
                    container.navigate(to: .comments(song: song))
                },
                onShareSong: {
                    container.activeModal = nil
                    container.presentShare(for: song)
                },
                onDownloadSong: (downloadEnabled && !song.isLocalSong) ? {
                    container.activeModal = nil
                    container.playbackStore.triggerDownload(
                        song: song,
                        quality: container.playbackStore.preferredQuality,
                        options: container.playbackStore.downloadOptions
                    )
                } : nil
            )
            .breezeTheme(manager: container.themeManager)

        case .addToPlaylist(let songs):
            AddToPlaylistSheet(
                songs: songs,
                playlists: container.libraryHomeViewModel.allManageablePlaylists,
                onSelectPlaylist: { target in
                    container.activeModal = nil
                    container.addSongs(songs, to: target)
                },
                onCreateNewPlaylist: {
                    container.activeModal = .createPlaylist(pendingSongs: songs)
                }
            )
            .breezeTheme(manager: container.themeManager)

        case .createPlaylist(let pendingSongs):
            CreateOrEditPlaylistSheet(
                editingPlaylist: nil,
                canCreateCloudPlaylist: container.libraryHomeViewModel.isLoggedIn,
                defaultScope: container.libraryHomeViewModel.isLoggedIn ? .cloud : .pureLocal,
                onSubmit: { title, description, scope in
                    let created = await container.libraryHomeViewModel.createPlaylist(
                        title: title,
                        description: description,
                        scope: scope
                    )
                    if created && !pendingSongs.isEmpty {
                        await container.libraryHomeViewModel.refreshAll()
                        if let newlyCreated = container.libraryHomeViewModel.allManageablePlaylists.first(where: { $0.title == title }) {
                            container.addSongs(pendingSongs, to: newlyCreated)
                        }
                    }
                    if created {
                        container.activeModal = nil
                    }
                    return created
                }
            )
            .breezeTheme(manager: container.themeManager)

        case .shareActivity(let item):
            BreezeShareSheetView(
                item: item,
                onCopyToast: { msg in
                    container.showToast(msg)
                },
                onDismiss: {
                    container.activeModal = nil
                }
            )
            .breezeTheme(manager: container.themeManager)
        }
    }

    // MARK: - Screen-Awake Idle Timer Policy

    private func syncIdleTimerPolicy() {
        #if canImport(UIKit)
        let isActiveForeground = (scenePhase == .active)
        let playerKeepAwake = container.isNowPlayingPresented
            && container.playbackStore.currentSong != nil
            && (
                (container.themeManager.keepScreenAwake && container.playbackStore.isPlaying)
                    || container.playbackStore.lyricPreferences.keepScreenOn
            )
        let shouldDisableIdle = isActiveForeground && (playerKeepAwake || container.isCarDrivingModePresented)
        UIApplication.shared.isIdleTimerDisabled = shouldDisableIdle
        #endif
    }
}

// MARK: - Animatable Droplet-Stretch Nav Pill Sliders (1:1 Android BottomNavBar.kt)

/// Borderless horizontal droplet-stretch active indicator for iPhone docked bottom navigation bar.
private struct BreezeHorizontalNavPillSlider: View, Animatable {
    var slideProgress: Double
    let pillBaseWidth: CGFloat
    let isDark: Bool
    let primaryColor: Color
    let cyanColor: Color
    let reduceMotion: Bool

    var animatableData: Double {
        get { slideProgress }
        set { slideProgress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            guard size.width > 1, size.height > 1 else { return }
            let tabSlotWidth = size.width / 2.0
            let clamped = min(max(slideProgress, 0.0), 1.0)
            let midStretch: CGFloat = reduceMotion ? 0.0 : CGFloat(Foundation.sin(clamped * .pi))
            let pillW = min(pillBaseWidth + 18.0 * midStretch, size.width)
            let pillH: CGFloat = min(42.0, max(size.height - 10.0, 34.0))
            let currentSlotCenterX = tabSlotWidth * (CGFloat(slideProgress) + 0.5)
            let leftX = min(max(currentSlotCenterX - pillW / 2.0, 0), max(size.width - pillW, 0))
            let topY = (size.height - pillH) / 2.0
            let rect = CGRect(x: leftX, y: topY, width: pillW, height: pillH)

            let gradientColors: [Color] = isDark
                ? [primaryColor.opacity(0.24), cyanColor.opacity(0.16)]
                : [primaryColor.opacity(0.13), cyanColor.opacity(0.08)]

            context.fill(
                Path(roundedRect: rect, cornerRadius: pillH / 2.0),
                with: .linearGradient(
                    Gradient(colors: gradientColors),
                    startPoint: CGPoint(x: rect.minX, y: rect.midY),
                    endPoint: CGPoint(x: rect.maxX, y: rect.midY)
                )
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Borderless vertical droplet-stretch active indicator for iPad portrait / Split View left floating capsule.
private struct BreezeVerticalNavPillSlider: View, Animatable {
    var slideProgress: Double
    let pillBaseHeight: CGFloat
    let isDark: Bool
    let primaryColor: Color
    let cyanColor: Color
    let reduceMotion: Bool

    var animatableData: Double {
        get { slideProgress }
        set { slideProgress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            guard size.width > 1, size.height > 1 else { return }
            let tabSlotHeight = size.height / 2.0
            let clamped = min(max(slideProgress, 0.0), 1.0)
            let midStretch: CGFloat = reduceMotion ? 0.0 : CGFloat(Foundation.sin(clamped * .pi))
            let pillW = size.width
            let pillH = min(pillBaseHeight + 10.0 * midStretch, size.height)
            let currentSlotCenterY = tabSlotHeight * (CGFloat(slideProgress) + 0.5)
            let topY = min(max(currentSlotCenterY - pillH / 2.0, 0), max(size.height - pillH, 0))
            let rect = CGRect(x: 0, y: topY, width: pillW, height: pillH)

            let gradientColors: [Color] = isDark
                ? [primaryColor.opacity(0.24), cyanColor.opacity(0.16)]
                : [primaryColor.opacity(0.13), cyanColor.opacity(0.08)]

            context.fill(
                Path(roundedRect: rect, cornerRadius: pillW / 2.0),
                with: .linearGradient(
                    Gradient(colors: gradientColors),
                    startPoint: CGPoint(x: rect.midX, y: rect.minY),
                    endPoint: CGPoint(x: rect.midX, y: rect.maxY)
                )
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Stateful Per-Route ViewModel Host Wrappers (Prevent Recreating VMs on Re-Render)

private struct PlaylistDetailRouteHostView: View {
    let container: BreezeAppContainer
    @State private var viewModel: PlaylistDetailViewModel

    init(playlist: Playlist, container: BreezeAppContainer) {
        self.container = container
        self._viewModel = State(
            initialValue: PlaylistDetailViewModel(
                playlist: playlist,
                kugouClient: container.kugouClient,
                localPlaylistStore: container.localPlaylistStore,
                downloadService: container.downloadService
            )
        )
    }

    var body: some View {
        PlaylistDetailView(
            viewModel: viewModel,
            currentPlayingSong: container.playbackStore.currentSong,
            isPlaying: container.playbackStore.isPlaying,
            isMusicDownloadEnabled: container.permissionCenter.isEnabled(.musicDownloadAndLyricSave),
            onPlaySongs: { songs, index in
                container.playbackStore.playQueue(
                    songs: songs,
                    startIndex: index,
                    sourceKey: "playlist:\(viewModel.playlist.id)"
                )
            },
            onPlayNext: { songs in
                container.playbackStore.enqueueNext(songs)
            },
            onOpenArtist: { artistId, artistName in
                container.openArtist(id: artistId, name: artistName)
            },
            onOpenAlbum: { albumId in
                container.navigate(to: .albumDetail(id: albumId, name: ""))
            },
            onOpenComments: { target in
                container.navigate(to: .resourceComments(target: target))
            },
            onShareSong: { song in
                container.presentShare(for: song)
            },
            onSharePlaylist: { playlist in
                container.presentShare(for: playlist)
            }
        )
    }
}

private struct ArtistDetailRouteHostView: View {
    let container: BreezeAppContainer
    @State private var viewModel: ArtistDetailViewModel

    init(artistId: String, artistName: String, container: BreezeAppContainer) {
        self.container = container
        self._viewModel = State(
            initialValue: ArtistDetailViewModel(
                artistId: artistId,
                fallbackName: artistName,
                kugouClient: container.kugouClient
            )
        )
    }

    var body: some View {
        let downloadEnabled = container.permissionCenter.isEnabled(.musicDownloadAndLyricSave)
        ArtistDetailView(
            viewModel: viewModel,
            currentPlayingSong: container.playbackStore.currentSong,
            isPlaying: container.playbackStore.isPlaying,
            isMusicDownloadEnabled: downloadEnabled,
            onPlaySongs: { songs, index in
                container.playbackStore.playQueue(
                    songs: songs,
                    startIndex: index,
                    sourceKey: "artist:\(viewModel.artistId)"
                )
            },
            onPlayNext: { songs in
                container.playbackStore.enqueueNext(songs)
            },
            onOpenAlbum: { albumId in
                container.navigate(to: .albumDetail(id: albumId, name: ""))
            },
            onOpenComments: { target in
                container.navigate(to: .resourceComments(target: target))
            },
            onAddToPlaylist: { songs in
                container.activeModal = .addToPlaylist(songs)
            },
            onShareSong: { song in
                container.presentShare(for: song)
            },
            onDownloadSong: downloadEnabled ? { song in
                container.playbackStore.triggerDownload(
                    song: song,
                    quality: container.playbackStore.preferredQuality,
                    options: container.playbackStore.downloadOptions
                )
            } : nil
        )
    }
}

private struct AlbumDetailRouteHostView: View {
    let container: BreezeAppContainer
    @State private var viewModel: AlbumDetailViewModel

    init(albumId: String, container: BreezeAppContainer) {
        self.container = container
        self._viewModel = State(
            initialValue: AlbumDetailViewModel(
                albumId: albumId,
                kugouClient: container.kugouClient
            )
        )
    }

    var body: some View {
        let downloadEnabled = container.permissionCenter.isEnabled(.musicDownloadAndLyricSave)
        AlbumDetailView(
            viewModel: viewModel,
            currentPlayingSong: container.playbackStore.currentSong,
            isPlaying: container.playbackStore.isPlaying,
            isMusicDownloadEnabled: downloadEnabled,
            onPlaySongs: { songs, index in
                container.playbackStore.playQueue(
                    songs: songs,
                    startIndex: index,
                    sourceKey: "album:\(viewModel.albumId)"
                )
            },
            onPlayNext: { songs in
                container.playbackStore.enqueueNext(songs)
            },
            onOpenArtist: { artistId, artistName in
                container.openArtist(id: artistId, name: artistName)
            },
            onOpenComments: { target in
                container.navigate(to: .resourceComments(target: target))
            },
            onAddToPlaylist: { songs in
                container.activeModal = .addToPlaylist(songs)
            },
            onShareSong: { song in
                container.presentShare(for: song)
            },
            onDownloadSong: downloadEnabled ? { song in
                container.playbackStore.triggerDownload(
                    song: song,
                    quality: container.playbackStore.preferredQuality,
                    options: container.playbackStore.downloadOptions
                )
            } : nil
        )
    }
}

private struct LocalAndCloudRouteHostView: View {
    let container: BreezeAppContainer
    @State private var viewModel: LocalAndCloudMusicViewModel

    init(initialTab: LocalCloudDefaultTab?, container: BreezeAppContainer) {
        self.container = container
        self._viewModel = State(
            initialValue: LocalAndCloudMusicViewModel(
                kugouClient: container.kugouClient,
                localMusicService: container.localMusicService,
                downloadService: container.downloadService,
                localPlaylistStore: container.localPlaylistStore,
                initialTabOverride: initialTab
            )
        )
    }

    var body: some View {
        LocalAndCloudMusicView(
            viewModel: viewModel,
            currentPlayingSong: container.playbackStore.currentSong,
            isPlaying: container.playbackStore.isPlaying,
            isMusicDownloadEnabled: container.permissionCenter.isEnabled(.musicDownloadAndLyricSave),
            onPlaySongs: { songs, index in
                container.playbackStore.playQueue(
                    songs: songs,
                    startIndex: index,
                    sourceKey: "local_and_cloud"
                )
            },
            onPlayNext: { songs in
                container.playbackStore.enqueueNext(songs)
            },
            onOpenLogin: {
                container.activeModal = .login(initialTab: .kugouQr)
            },
            onOpenComments: { target in
                container.navigate(to: .resourceComments(target: target))
            }
        )
    }
}

private struct ListenRankRouteHostView: View {
    let container: BreezeAppContainer
    @State private var viewModel: ListenRankViewModel

    init(container: BreezeAppContainer) {
        self.container = container
        self._viewModel = State(
            initialValue: ListenRankViewModel(
                kugouClient: container.kugouClient,
                localStatsStore: container.localStatsStore
            )
        )
    }

    var body: some View {
        ListenRankView(
            viewModel: viewModel,
            currentPlayingSong: container.playbackStore.currentSong,
            isPlaying: container.playbackStore.isPlaying,
            onPlaySongs: { songs, index in
                container.playbackStore.playQueue(
                    songs: songs,
                    startIndex: index,
                    sourceKey: "listen_rank"
                )
            },
            onOpenArtist: { artistId, artistName in
                container.openArtist(id: artistId, name: artistName)
            },
            onOpenLogin: {
                container.activeModal = .login(initialTab: .kugouQr)
            },
            onMoreSong: { song in
                container.activeModal = .songActions(song)
            }
        )
    }
}

private struct UserAssetsRouteHostView: View {
    let container: BreezeAppContainer
    @State private var viewModel: UserAssetsHubViewModel

    init(initialTab: UserAssetsHubTab, container: BreezeAppContainer) {
        self.container = container
        self._viewModel = State(
            initialValue: UserAssetsHubViewModel(
                kugouClient: container.kugouClient,
                localStatsStore: container.localStatsStore,
                initialTab: initialTab
            )
        )
    }

    var body: some View {
        UserAssetsHubView(
            viewModel: viewModel,
            currentPlayingSong: container.playbackStore.currentSong,
            isPlaying: container.playbackStore.isPlaying,
            onPlaySongs: { songs, index in
                container.playbackStore.playQueue(
                    songs: songs,
                    startIndex: index,
                    sourceKey: "user_assets"
                )
            },
            onOpenArtist: { artistId, artistName in
                container.openArtist(id: artistId, name: artistName)
            },
            onOpenAlbum: { albumId in
                container.navigate(to: .albumDetail(id: albumId, name: ""))
            },
            onOpenLogin: {
                container.activeModal = .login(initialTab: .kugouQr)
            },
            onMoreSong: { song in
                container.activeModal = .songActions(song)
            }
        )
    }
}

// MARK: - Top Auto-Dismiss Toast Pill

private struct BreezeToastBannerView: View {
    let message: String

    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.brandPrimary)
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(isDark ? Color.white : Color(rgbHex: 0x0F172A))
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                    lineWidth: 0.75
                )
        )
        .shadow(color: .black.opacity(isDark ? 0.35 : 0.12), radius: 12, x: 0, y: 6)
        .allowsHitTesting(false)
    }
}

// MARK: - iPadOS & External Hardware Keyboard Shortcuts (`BreezeKeyboardCommands`)

/// Full iPadOS / external keyboard shortcut command set:
/// - `Space`: Play / Pause
/// - `⌘→`: Next Track
/// - `⌘←`: Previous Track
/// - `⌘F`: Search
/// - `⌘,`: Settings
/// - `⌘L`: Expand / Collapse Full-Screen Now Playing
/// - `⌘K`: Audio Recognition
public struct BreezeKeyboardCommands: Commands {
    public let container: BreezeAppContainer?

    public init(container: BreezeAppContainer?) {
        self.container = container
    }

    public var body: some Commands {
        CommandMenu("播放控制") {
            if let container {
                Button("播放 / 暂停") {
                    container.playbackStore.togglePlayPause()
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(container.playbackStore.currentSong == nil)

                Button("下一首") {
                    container.playbackStore.playNext(isManualSkip: true)
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(container.playbackStore.queue.isEmpty)

                Button("上一首") {
                    container.playbackStore.playPrevious()
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(container.playbackStore.queue.isEmpty)

                Divider()

                Button(container.isNowPlayingPresented ? "收起全屏播放页" : "展开全屏播放页") {
                    container.toggleNowPlaying()
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(container.playbackStore.currentSong == nil && !container.isNowPlayingPresented)
            }
        }

        CommandMenu("导航与工具") {
            if let container {
                Button("搜索曲库") {
                    container.navigate(to: .search)
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("听歌识曲") {
                    container.openAudioRecognize(autoStart: true)
                }
                .keyboardShortcut("k", modifiers: .command)

                Divider()

                Button("设置中心") {
                    container.navigate(to: .settings(initialCategory: nil))
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
