import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import BreezeRecommendation
import Foundation
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - Local Listen Stats -> Recommendation Adapter

/// Bridges `@MainActor` `BreezeLocalListenStatsStore` into `BreezeRecommendation`'s
/// `Sendable` `RecommendationListenStatsProvider` contract without tight coupling.
private final class LocalListenStatsRecommendationAdapter: RecommendationListenStatsProvider, @unchecked Sendable {
    private let statsStore: BreezeLocalListenStatsStore

    init(statsStore: BreezeLocalListenStatsStore) {
        self.statsStore = statsStore
    }

    func queryAllTimeRank(userId: String?, nowMs: Int64) async -> RecommendationListenStatsSnapshot {
        await MainActor.run {
            let ranked = statsStore.rankedSongs(withinDays: nil)
            return RecommendationListenStatsSnapshot(
                songs: ranked.items,
                totalPlayedMs: ranked.totalPlayedMs
            )
        }
    }

    func queryRankSince(userId: String?, sinceMs: Int64, nowMs: Int64) async -> RecommendationListenStatsSnapshot {
        await MainActor.run {
            let ranked = statsStore.rankedSongs(withinDays: nil)
            let filtered = ranked.items.filter { $0.lastPlayedAtMs > sinceMs }
            let filteredMs = filtered.reduce(Int64(0)) { $0 + max(0, $1.playedMs) }
            return RecommendationListenStatsSnapshot(
                songs: filtered,
                totalPlayedMs: filteredMs
            )
        }
    }

    func queryRecentWeekRank(userId: String?, nowMs: Int64) async -> RecommendationListenStatsSnapshot {
        await MainActor.run {
            let ranked = statsStore.rankedSongs(withinDays: 7)
            return RecommendationListenStatsSnapshot(
                songs: ranked.items,
                totalPlayedMs: ranked.totalPlayedMs
            )
        }
    }
}

// MARK: - BreezeAppContainer (Single Authoritative Composition Root)

/// Global `@Observable` application composition root wiring all 6 local Swift Packages,
/// 8 Feature ViewModels, 6 System Integrations, Universal iPhone/iPad navigation state,
/// cold-start parallel prewarming, memory pressure trimming, and deep-link / share flows.
@Observable
@MainActor
public final class BreezeAppContainer {
    public static let shared = BreezeAppContainer()

    // MARK: - Core Services & Stores (Immutable Dependency Graph)

    @ObservationIgnored public let permissionCenter: AppPermissionCenter
    @ObservationIgnored public let themeManager: BreezeThemeManager
    @ObservationIgnored public let kugouClient: KugouClient
    @ObservationIgnored public let recommendationCoordinator: BreezeRecommendationCoordinator
    @ObservationIgnored public let streamDiskCache: StreamDiskCache
    @ObservationIgnored public let audioSessionController: AudioSessionController
    @ObservationIgnored public let nowPlayingController: NowPlayingAndRemoteCommandController
    @ObservationIgnored public let carSessionCoordinator: CarSessionAudioCoordinator
    @ObservationIgnored public let playerEngine: BreezeAudioPlayerEngine
    @ObservationIgnored public let localMusicService: LocalMusicLibraryService
    @ObservationIgnored public let downloadService: MusicDownloadService
    @ObservationIgnored public let ambientAndFocusCoordinator: AmbientAndFocusCoordinator
    @ObservationIgnored public let localPlaylistStore: BreezeLocalPlaylistStore
    @ObservationIgnored public let localStatsStore: BreezeLocalListenStatsStore

    // MARK: - Feature ViewModels & Playback Store

    public let playbackStore: PlaybackStore
    public let discoverViewModel: DiscoverViewModel
    public let libraryHomeViewModel: LibraryHomeViewModel
    public let searchViewModel: SearchViewModel
    public let audioRecognizeViewModel: AudioRecognizeViewModel
    public let carInterconnectViewModel: CarInterconnectViewModel
    public let settingsViewModel: SettingsViewModel

    // MARK: - Universal Shell Navigation & Presentation State

    public var selectedTab: BreezeMainTab = .discover
    public var discoverPath: [BreezeRoute] = []
    public var libraryPath: [BreezeRoute] = []
    public var dualPanePath: [BreezeRoute] = []
    public var isDualPaneNavigationActive: Bool = false

    public var isNowPlayingPresented: Bool = false
    public var isCarDrivingModePresented: Bool = false
    public var activeModal: BreezeGlobalModal?
    public var toastMessage: String?

    public private(set) var hasCompletedColdStartPrewarm: Bool = false
    public private(set) var isColdStartPrewarming: Bool = false
    @ObservationIgnored private var hasRestoredHeadlessPlayback: Bool = false

    /// True when the currently presented global modal hosts its own `breezeVerificationHost` sheet
    /// (so the underlying root shell pauses its host modifier to avoid dual-sheet cancellation).
    public var isPresentingSelfHostedVerificationModal: Bool {
        switch activeModal {
        case .login, .vipCenter:
            return true
        default:
            return false
        }
    }

    // MARK: - Private Runtime Coordination

    @ObservationIgnored private let enableSystemObservers: Bool
    @ObservationIgnored private let discoverSwrCacheDir: URL
    @ObservationIgnored private let kugouDiscoverCacheDir: URL
    @ObservationIgnored private var isSyncingPermissions: Bool = false
    @ObservationIgnored private var isSyncingPreferences: Bool = false
    @ObservationIgnored nonisolated(unsafe) private var toastDismissTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var shareResolveTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?

    // MARK: - Initialization

    public init(
        storageBaseDirectory: URL? = nil,
        keychain: KeychainStore = KeychainStore(),
        userDefaults: UserDefaults? = nil,
        enableSystemObservers: Bool = true
    ) {
        self.enableSystemObservers = enableSystemObservers

        // 1. Storage containers (isolated sandbox when `storageBaseDirectory != nil`)
        let settingsStore: AtomicFileStore
        let playbackStoreFile: AtomicFileStore
        let discoverStoreFile: AtomicFileStore
        let libraryStoreFile: AtomicFileStore
        let statsStoreFile: AtomicFileStore
        let searchStoreFile: AtomicFileStore
        let recognizeStoreFile: AtomicFileStore
        let carSessionStoreFile: AtomicFileStore
        let ambientStoreFile: AtomicFileStore
        let localMusicStoreFile: AtomicFileStore
        let downloadStoreFile: AtomicFileStore
        let streamCacheDir: URL?
        let sharedDocsDir: URL?
        let downloadStagingDir: URL?

        if let base = storageBaseDirectory {
            settingsStore = AtomicFileStore(baseDirectory: base.appendingPathComponent("Settings", isDirectory: true))
            playbackStoreFile = AtomicFileStore(baseDirectory: base.appendingPathComponent("Playback", isDirectory: true))
            discoverStoreFile = AtomicFileStore(baseDirectory: base.appendingPathComponent("DiscoverHome", isDirectory: true))
            libraryStoreFile = AtomicFileStore(baseDirectory: base.appendingPathComponent("Library", isDirectory: true))
            statsStoreFile = AtomicFileStore(baseDirectory: base.appendingPathComponent("Stats", isDirectory: true))
            searchStoreFile = AtomicFileStore(baseDirectory: base.appendingPathComponent("Search", isDirectory: true))
            recognizeStoreFile = AtomicFileStore(baseDirectory: base.appendingPathComponent("AudioRecognize", isDirectory: true))
            carSessionStoreFile = AtomicFileStore(baseDirectory: base.appendingPathComponent("CarSession", isDirectory: true))
            ambientStoreFile = AtomicFileStore(baseDirectory: base.appendingPathComponent("AmbientFocus", isDirectory: true))
            localMusicStoreFile = AtomicFileStore(baseDirectory: base.appendingPathComponent("LocalMusic", isDirectory: true))
            downloadStoreFile = AtomicFileStore(baseDirectory: base.appendingPathComponent("Download", isDirectory: true))
            streamCacheDir = base.appendingPathComponent("AudioStreamCache", isDirectory: true)
            sharedDocsDir = base.appendingPathComponent("Documents", isDirectory: true)
            downloadStagingDir = base.appendingPathComponent("DownloadStaging", isDirectory: true)
        } else {
            settingsStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Settings"))
            playbackStoreFile = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Playback"))
            discoverStoreFile = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/DiscoverHome"))
            libraryStoreFile = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Library"))
            statsStoreFile = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Stats"))
            searchStoreFile = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/Search"))
            recognizeStoreFile = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/AudioRecognize"))
            carSessionStoreFile = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/CarSession"))
            ambientStoreFile = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/AmbientFocus"))
            localMusicStoreFile = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic"))
            downloadStoreFile = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic"))
            streamCacheDir = nil
            sharedDocsDir = nil
            downloadStagingDir = nil
        }

        // 2. Permission center & visual theme manager
        let permissionCenter = AppPermissionCenter(store: settingsStore)
        let themeManager = userDefaults != nil ? BreezeThemeManager(userDefaults: userDefaults) : BreezeThemeManager.shared

        // 3. Protocol stack & hybrid recommendation coordinator
        let kugouClient = KugouClient(
            keychain: keychain,
            storageBaseDirectory: storageBaseDirectory?.appendingPathComponent("KugouKit", isDirectory: true),
            networkGate: permissionCenter.networkGate
        )
        let recommendationCoordinator = BreezeRecommendationCoordinator(
            cloudClient: kugouClient,
            storageBaseDirectory: storageBaseDirectory?.appendingPathComponent("Recommendation", isDirectory: true)
        )

        // 4. High-res audio engine, disk cache, session/now-playing, car acoustic, local & download services
        let streamDiskCache = StreamDiskCache(
            cacheDirectory: streamCacheDir,
            networkPermissionProvider: {
                permissionCenter.isEnabledNonisolated(.networkAccess)
            }
        )
        let audioSessionController = AudioSessionController()
        let nowPlayingController = NowPlayingAndRemoteCommandController()
        let carSessionCoordinator = CarSessionAudioCoordinator(store: carSessionStoreFile)
        let playerEngine = BreezeAudioPlayerEngine(streamCache: streamDiskCache)
        let localMusicService = LocalMusicLibraryService(
            store: localMusicStoreFile,
            sharedDocumentsURL: sharedDocsDir,
            krcLyricDecoder: { data in
                guard let plain = try? KrcDecoder.decodeBinaryKrc(data) else { return nil }
                let parsed = KrcDecoder.parseKrcText(plain)
                return parsed.lines.isEmpty ? nil : parsed
            }
        )
        let downloadDependencies = Self.makeDownloadDependencies(
            permissionCenter: permissionCenter,
            kugouClient: kugouClient
        )
        let downloadService = MusicDownloadService(
            dependencies: downloadDependencies,
            store: downloadStoreFile,
            documentsRootURL: sharedDocsDir,
            stagingDirectoryURL: downloadStagingDir
        )
        let ambientAndFocusCoordinator = AmbientAndFocusCoordinator(
            store: ambientStoreFile,
            playerEngine: playerEngine,
            audioSessionController: audioSessionController
        )

        // 5. Local playlist & listening stats stores
        let localPlaylistStore = storageBaseDirectory != nil
            ? BreezeLocalPlaylistStore(fileStore: libraryStoreFile)
            : BreezeLocalPlaylistStore.shared
        let localStatsStore = storageBaseDirectory != nil
            ? BreezeLocalListenStatsStore(fileStore: statsStoreFile)
            : BreezeLocalListenStatsStore.shared

        // 6. Central PlaybackStore
        let playbackStore = PlaybackStore(
            engine: playerEngine,
            audioSessionController: audioSessionController,
            nowPlayingController: nowPlayingController,
            carSessionCoordinator: carSessionCoordinator,
            streamCache: streamDiskCache,
            ambientAndFocusCoordinator: ambientAndFocusCoordinator,
            kugouClient: kugouClient,
            recommendationCoordinator: recommendationCoordinator,
            localMusicService: localMusicService,
            downloadService: downloadService,
            permissionCenter: permissionCenter,
            themeManager: themeManager,
            pipEngine: PipFloatingLyricEngine.shared,
            liveActivityManager: LiveActivityLyricsManager.shared,
            localStatsStore: localStatsStore,
            persistenceStore: playbackStoreFile
        )

        // 7. Feature ViewModels
        let statsAdapter = LocalListenStatsRecommendationAdapter(statsStore: localStatsStore)
        let discoverViewModel = DiscoverViewModel(
            kugouClient: kugouClient,
            recommendationCoordinator: recommendationCoordinator,
            cacheStore: discoverStoreFile,
            listenStatsProvider: statsAdapter,
            likedSongsProvider: { [weak playbackStore] in
                playbackStore?.likedSongsSnapshot ?? []
            },
            recentHistoryProvider: { [weak localStatsStore] in
                localStatsStore?.rankedSongs(withinDays: 14).items.map(\.song) ?? []
            }
        )
        let libraryHomeViewModel = LibraryHomeViewModel(
            kugouClient: kugouClient,
            localMusicService: localMusicService,
            downloadService: downloadService,
            localPlaylistStore: localPlaylistStore,
            localStatsStore: localStatsStore
        )
        let searchViewModel = SearchViewModel(
            kugouClient: kugouClient,
            historyStore: searchStoreFile
        )
        let audioRecognizeViewModel = AudioRecognizeViewModel(
            kugouClient: kugouClient,
            audioSessionController: audioSessionController,
            historyStore: recognizeStoreFile,
            onPauseMainMusic: { [weak playbackStore] in
                playbackStore?.pause()
            }
        )
        let carInterconnectViewModel = CarInterconnectViewModel(
            coordinator: carSessionCoordinator,
            audioSessionController: audioSessionController,
            onSyncLyricOffset: { [weak playbackStore] in
                guard let playbackStore else { return }
                playbackStore.applyLyricPreferences(playbackStore.lyricPreferences, notifySettings: false)
            }
        )
        let settingsViewModel = SettingsViewModel(
            themeManager: themeManager,
            pipEngine: PipFloatingLyricEngine.shared,
            liveActivityManager: LiveActivityLyricsManager.shared,
            vipScheduler: VipBackgroundScheduler.shared,
            carInterconnectViewModel: carInterconnectViewModel,
            streamDiskCache: streamDiskCache,
            downloadService: downloadService,
            updateService: AppUpdateService.shared,
            recommendationBinding: nil,
            settingsStore: settingsStore
        )

        // Assign stored properties
        self.discoverSwrCacheDir = discoverStoreFile.baseDirectory
        self.kugouDiscoverCacheDir = storageBaseDirectory != nil
            ? storageBaseDirectory!.appendingPathComponent("KugouKit/Discover", isDirectory: true)
            : AtomicFileStore.resolveDirectoryURL(for: .applicationSupport(subdirectory: "BreezeMusic/Discover"))
        self.permissionCenter = permissionCenter
        self.themeManager = themeManager
        self.kugouClient = kugouClient
        self.recommendationCoordinator = recommendationCoordinator
        self.streamDiskCache = streamDiskCache
        self.audioSessionController = audioSessionController
        self.nowPlayingController = nowPlayingController
        self.carSessionCoordinator = carSessionCoordinator
        self.playerEngine = playerEngine
        self.localMusicService = localMusicService
        self.downloadService = downloadService
        self.ambientAndFocusCoordinator = ambientAndFocusCoordinator
        self.localPlaylistStore = localPlaylistStore
        self.localStatsStore = localStatsStore
        self.playbackStore = playbackStore
        self.discoverViewModel = discoverViewModel
        self.libraryHomeViewModel = libraryHomeViewModel
        self.searchViewModel = searchViewModel
        self.audioRecognizeViewModel = audioRecognizeViewModel
        self.carInterconnectViewModel = carInterconnectViewModel
        self.settingsViewModel = settingsViewModel

        // 8. Wire cross-store contracts, permissions, settings, deep-links, clipboard & lifecycle observers
        wireInternalBindings()
        if enableSystemObservers {
            wireSystemIntegrations()
        }
    }

    deinit {
        toastDismissTask?.cancel()
        shareResolveTask?.cancel()
        if let token = memoryWarningObserver {
            NotificationCenter.default.removeObserver(token)
        }
    }

    // MARK: - Cold-Start Parallel Prewarm

    /// Foreground cold-start parallel warmup (mirrors Android `ConceptMusicApp` staged bootstrap):
    /// safely idempotent and never runs UI prewarming if triggered purely in background refresh.
    public func performForegroundColdStartPrewarm() async {
        guard !hasCompletedColdStartPrewarm && !isColdStartPrewarming else { return }
        isColdStartPrewarming = true
        defer {
            isColdStartPrewarming = false
            hasCompletedColdStartPrewarm = true
            hasRestoredHeadlessPlayback = true
        }

        // Apply saved playback & lyric preferences before restoring persisted queue
        playbackStore.applyPlaybackPreferences(settingsViewModel.playbackPreferences)
        playbackStore.applyLyricPreferences(settingsViewModel.lyricPreferences, notifySettings: false)

        // Run independent IO & identity warmup stages concurrently
        let client = kugouClient
        let cache = streamDiskCache
        let localService = localMusicService

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                _ = await client.warmUpDeviceIdentity()
            }
            group.addTask {
                await cache.ensureLoaded()
            }
            group.addTask { @MainActor [weak self] in
                guard let self else { return }
                await self.playbackStore.restorePersistedStateAndPrewarmCover()
            }
            let allowLocalFiles = permissionCenter.isEnabled(.localFilesAndBookmarks)
            if allowLocalFiles {
                group.addTask {
                    _ = await localService.scanSharedDocumentsFolder()
                }
            }
            group.addTask { @MainActor [weak self] in
                guard let self else { return }
                await self.playbackStore.refreshDownloadOptionsFromService()
            }
            group.addTask { @MainActor [weak self] in
                guard let self else { return }
                await self.syncRecommendationBindingToSettings()
            }
        }

        // Start feature observers & SWR home/library hydration
        discoverViewModel.bootstrapIfNeeded()
        libraryHomeViewModel.startObserving()

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.libraryHomeViewModel.refreshAll()
            await self.playbackStore.refreshCloudLikedSongsIndex()
        }

        if enableSystemObservers {
            // Drain any pending cross-process commands, Share Extension payloads, or cold-start deep links
            BreezeDeepLinkRouter.shared.drainPendingWidgetCommands()
            drainPendingShareExtensionPayloads()
            if let pending = BreezeDeepLinkRouter.shared.consumePendingAction() {
                handleDeepLinkAction(pending)
            }

            // Tier-1 foreground zero-latency VIP catch-up (only when permission enabled)
            if permissionCenter.isEnabled(.backgroundPlaybackAndVip) {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let sessionActive = await self.kugouClient.sessionManager.context() != nil
                    guard sessionActive else { return }
                    _ = await VipBackgroundScheduler.shared.triggerForegroundCatchUpIfNeeded(
                        permissionEnabled: self.permissionCenter.isEnabled(.backgroundPlaybackAndVip)
                    )
                }
            }

            // Zero-prompt foreground clipboard URL pattern inspection
            SmartClipboardMonitor.shared.inspectClipboardOnForeground(
                permissionEnabled: permissionCenter.isEnabled(.clipboardSmartDetect)
            )
        }
    }

    /// Lightweight headless hydration when iOS wakes the app in `.background` for an `AudioPlaybackIntent`
    /// (Home Screen Widget, Lock Screen, Control Center, or Action Button).
    public func ensureHeadlessPlaybackReadyIfNeeded() async {
        guard !hasCompletedColdStartPrewarm && !hasRestoredHeadlessPlayback else {
            if enableSystemObservers {
                BreezeDeepLinkRouter.shared.drainPendingWidgetCommands()
                if let pending = BreezeDeepLinkRouter.shared.consumePendingAction() {
                    handleDeepLinkAction(pending)
                }
            }
            return
        }
        hasRestoredHeadlessPlayback = true
        playbackStore.applyPlaybackPreferences(settingsViewModel.playbackPreferences)
        playbackStore.applyLyricPreferences(settingsViewModel.lyricPreferences, notifySettings: false)
        await streamDiskCache.ensureLoaded()
        await playbackStore.restorePersistedStateAndPrewarmCover()
        if enableSystemObservers {
            BreezeDeepLinkRouter.shared.drainPendingWidgetCommands()
            if let pending = BreezeDeepLinkRouter.shared.consumePendingAction() {
                handleDeepLinkAction(pending)
            }
        }
    }

    // MARK: - Scene Lifecycle & Memory Pressure Trimming

    public func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            playerEngine.setBackgroundLowPowerHint(isBackgroundOrScreenOff: false)
            carInterconnectViewModel.refreshActiveRoute()
            audioRecognizeViewModel.refreshPermissionAfterForegroundReturn()

            if enableSystemObservers {
                SmartClipboardMonitor.shared.inspectClipboardOnForeground(
                    permissionEnabled: permissionCenter.isEnabled(.clipboardSmartDetect)
                )
                BreezeDeepLinkRouter.shared.drainPendingWidgetCommands()
                drainPendingShareExtensionPayloads()
                if permissionCenter.isEnabled(.backgroundPlaybackAndVip) {
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let hasSession = await self.kugouClient.sessionManager.context() != nil
                        guard hasSession else { return }
                        _ = await VipBackgroundScheduler.shared.triggerForegroundCatchUpIfNeeded(
                            permissionEnabled: self.permissionCenter.isEnabled(.backgroundPlaybackAndVip)
                        )
                    }
                }
            }

        case .inactive:
            // Persist queue & playhead snapshot only; do NOT lock `activeTrackSettled` on transient Notification/Control Center pull-downs
            playbackStore.persistPlaybackStateOnly()

        case .background:
            // Stop active microphone capture on backgrounding to protect user privacy & audio session
            audioRecognizeViewModel.handleBackgroundTransition()
            playbackStore.flushPlaybackPersistenceAndSettlement()
            playerEngine.setBackgroundLowPowerHint(isBackgroundOrScreenOff: true)
            trimNonPlayingImageAndPaletteCaches()

        @unknown default:
            break
        }
    }

    /// Trims volatile caches under iOS memory pressure while exempting active playback state & current cover palette.
    public func handleMemoryWarning() {
        trimNonPlayingImageAndPaletteCaches()
        URLCache.shared.removeAllCachedResponses()

        Task { [recommendationCoordinator, kugouClient] in
            let uid = await kugouClient.sessionManager.context()?.session.userId
            await recommendationCoordinator.tasteProfileRepository.trimMemoryCaches(activeUserId: uid)
        }
    }

    private func trimNonPlayingImageAndPaletteCaches() {
        let activeCoverKey = playbackStore.currentSong?.coverUrl
        let preservedPalette = CoverPaletteExtractor.shared.resolveCachedSync(for: activeCoverKey)
        CoverPaletteExtractor.shared.clearCache()
        if let preservedPalette, let activeCoverKey, !activeCoverKey.isEmpty {
            CoverPaletteExtractor.shared.store(preservedPalette, for: activeCoverKey)
        }
    }

    // MARK: - Universal Navigation Helpers

    public func navigate(to route: BreezeRoute) {
        guard route.isValidDestination else {
            showToast("目标页面参数无效")
            return
        }

        // Pre-select Settings category when navigating straight to a specific settings sub-section
        if case .settings(let initialCategory) = route, let initialCategory {
            if !initialCategory.requiresDownloadPermission || permissionCenter.isEnabled(.musicDownloadAndLyricSave) {
                settingsViewModel.selectedCategory = initialCategory
            }
        }

        // Dismiss full-screen player or driving mode so the pushed route is immediately visible
        if isNowPlayingPresented {
            isNowPlayingPresented = false
        }
        if isCarDrivingModePresented {
            isCarDrivingModePresented = false
        }

        if isDualPaneNavigationActive {
            if dualPanePath.last != route {
                dualPanePath.append(route)
            }
        } else {
            switch selectedTab {
            case .discover:
                if discoverPath.last != route {
                    discoverPath.append(route)
                }
            case .library:
                if libraryPath.last != route {
                    libraryPath.append(route)
                }
            }
        }
    }

    /// Migrates active detail stack smoothly when iPad rotates or Split View crosses the dual-pane breakpoint.
    public func transitionNavigationMode(toDualPane: Bool) {
        guard isDualPaneNavigationActive != toDualPane else { return }
        if toDualPane {
            let activeCompactStack = selectedTab == .discover ? discoverPath : libraryPath
            if dualPanePath.isEmpty && !activeCompactStack.isEmpty {
                dualPanePath = activeCompactStack
                if selectedTab == .discover {
                    discoverPath.removeAll()
                } else {
                    libraryPath.removeAll()
                }
            }
        } else {
            if !dualPanePath.isEmpty {
                if selectedTab == .discover {
                    if discoverPath.isEmpty { discoverPath = dualPanePath }
                } else {
                    if libraryPath.isEmpty { libraryPath = dualPanePath }
                }
                dualPanePath.removeAll()
            }
        }
        isDualPaneNavigationActive = toDualPane
    }

    public func popCurrentRoute() {
        if isDualPaneNavigationActive {
            if !dualPanePath.isEmpty {
                dualPanePath.removeLast()
            }
        } else {
            switch selectedTab {
            case .discover:
                if !discoverPath.isEmpty { discoverPath.removeLast() }
            case .library:
                if !libraryPath.isEmpty { libraryPath.removeLast() }
            }
        }
    }

    public func popToRootOfActiveTab() {
        if isDualPaneNavigationActive {
            dualPanePath.removeAll()
        } else {
            switch selectedTab {
            case .discover:
                discoverPath.removeAll()
            case .library:
                libraryPath.removeAll()
            }
        }
    }

    /// Strict empty-song guard preventing accidental blank NowPlaying expansion or flash.
    public func openNowPlaying() {
        guard playbackStore.currentSong != nil else {
            showToast("当前播放队列为空")
            return
        }
        if isCarDrivingModePresented {
            isCarDrivingModePresented = false
        }
        isNowPlayingPresented = true
    }

    public func toggleNowPlaying() {
        if isNowPlayingPresented {
            isNowPlayingPresented = false
        } else {
            openNowPlaying()
        }
    }

    public func openCarDrivingMode() {
        isCarDrivingModePresented = false
        carInterconnectViewModel.setManualDrivingModeActive(true)
        if playbackStore.currentSong != nil {
            isNowPlayingPresented = true
        } else {
            navigate(to: .settings(initialCategory: .carInterconnect))
        }
    }

    public func exitCarDrivingMode() {
        carInterconnectViewModel.disconnectCurrentCarSessionTemporarily()
        isCarDrivingModePresented = false
    }

    public func openAudioRecognize(autoStart: Bool = true) {
        isNowPlayingPresented = false
        activeModal = .audioRecognize(autoStart: autoStart)
    }

    public func openPlaylist(
        byId rawId: String,
        fallbackTitle: String = "精选歌单",
        coverUrl: String = "",
        creatorName: String = "",
        trackCount: Int = 0
    ) {
        let cleanId = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return }

        if let existing = libraryHomeViewModel.allManageablePlaylists.first(where: {
            $0.id == cleanId || $0.globalCollectionId == cleanId || $0.specialId == cleanId
        }) {
            navigate(to: .playlistDetail(existing))
            return
        }

        let isCollection = cleanId.lowercased().hasPrefix("collection_")
        let isNumeric = cleanId.allSatisfy(\.isNumber)
        let placeholder = Playlist(
            id: cleanId,
            title: fallbackTitle.isEmpty ? "歌单详情" : fallbackTitle,
            coverUrl: coverUrl,
            trackCount: trackCount,
            creatorName: creatorName,
            isCreatedByMe: false,
            globalCollectionId: isCollection ? cleanId : "",
            specialId: isNumeric ? cleanId : ""
        )
        navigate(to: .playlistDetail(placeholder))
    }

    public func openPlaylist(from item: PlaylistItem) {
        openPlaylist(
            byId: item.id,
            fallbackTitle: item.name,
            coverUrl: item.coverUrl,
            creatorName: item.creatorName,
            trackCount: item.trackCount
        )
    }

    public func openArtist(id: String, name: String) {
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanId.isEmpty && cleanId != "0" {
            navigate(to: .artistDetail(id: cleanId, name: cleanName))
            return
        }
        guard !cleanName.isEmpty else {
            showToast("暂无歌手信息")
            return
        }
        // Fallback: jump to search pre-filled with artist name if artistId is unavailable
        searchViewModel.search(cleanName, initialTab: .artist)
        navigate(to: .search)
    }

    public func openArtist(from song: Song, preferredName: String? = nil) {
        let targetName = (preferredName ?? song.artist).trimmingCharacters(in: .whitespacesAndNewlines)
        let firstSinger = targetName
            .split(whereSeparator: { $0 == "、" || $0 == "/" || $0 == "&" || $0 == "," })
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? targetName

        let candidateId: String = {
            if let preferred = preferredName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !preferred.isEmpty,
               preferred != song.artist {
                return ""
            }
            return song.artistId
        }()
        openArtist(id: candidateId, name: firstSinger)
    }

    public func openAlbum(from song: Song) {
        let cleanId = song.albumId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanId.isEmpty && cleanId != "0" {
            navigate(to: .albumDetail(id: cleanId, name: song.album))
            return
        }
        let cleanName = song.album.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty {
            searchViewModel.search(cleanName, initialTab: .album)
            navigate(to: .search)
        } else {
            showToast("暂无专辑信息")
        }
    }

    public func presentShare(for song: Song) {
        if song.isLocalSong {
            let item = BreezeShareActivityItem(
                title: song.title,
                subtitle: song.artist,
                coverUrl: song.coverUrl,
                fallbackText: "我正在微风音乐收听本地无损曲目《\(song.title)》- \(song.artist)"
            )
            activeModal = .shareActivity(item)
            return
        }
        let payload = KugouShareManager.buildSongSharePayload(song: song)
        let item = BreezeShareActivityItem(
            title: payload.title,
            subtitle: payload.subtitle,
            coverUrl: payload.coverUrl,
            payload: payload
        )
        activeModal = .shareActivity(item)
    }

    public func presentShare(for playlist: Playlist) {
        if playlist.isPureLocalPlaylist {
            let item = BreezeShareActivityItem(
                title: playlist.title,
                subtitle: "纯本地歌单 · \(playlist.trackCount) 首曲目",
                coverUrl: playlist.coverUrl,
                fallbackText: "我在微风音乐整理了本地歌单《\(playlist.title)》（共 \(playlist.trackCount) 首）"
            )
            activeModal = .shareActivity(item)
            return
        }
        let payload = KugouShareManager.buildPlaylistSharePayload(playlist: playlist)
        let item = BreezeShareActivityItem(
            title: payload.title,
            subtitle: payload.subtitle,
            coverUrl: payload.coverUrl,
            payload: payload
        )
        activeModal = .shareActivity(item)
    }

    public func addSongs(_ songs: [Song], to targetPlaylist: Playlist) {
        guard !songs.isEmpty else { return }

        if targetPlaylist.isPureLocalPlaylist {
            let added = localPlaylistStore.attachTracks(songs, to: targetPlaylist)
            showToast(added > 0 ? "已添加 \(added) 首到本地歌单「\(targetPlaylist.title)」" : "歌曲已在歌单中")
            return
        }

        let localSongs = songs.filter(\.isLocalSong)
        let cloudSongs = songs.filter { !$0.isLocalSong }
        var localAdded = 0
        if !localSongs.isEmpty {
            localAdded = localPlaylistStore.attachTracks(localSongs, to: targetPlaylist)
        }

        let effectiveListId = targetPlaylist.resolveEffectiveListId()
        if !cloudSongs.isEmpty && effectiveListId > 0 {
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let cloudAdded = try await self.kugouClient.playlistsAndAssets.addSongsToPlaylist(
                        listId: effectiveListId,
                        songs: cloudSongs
                    )
                    let total = cloudAdded + localAdded
                    self.showToast(total > 0 ? "已添加到歌单「\(targetPlaylist.title)」" : "歌曲已存在于该歌单")
                    await self.libraryHomeViewModel.refreshAll()
                } catch {
                    if localAdded > 0 {
                        self.showToast("已本地挂载 \(localAdded) 首，云端同步失败：\(error.localizedDescription)")
                    } else {
                        self.showToast("添加到歌单失败：\(error.localizedDescription)")
                    }
                }
            }
        } else if localAdded > 0 {
            showToast("已本地挂载 \(localAdded) 首到「\(targetPlaylist.title)」（零云同步）")
        } else {
            showToast("该歌单暂不支持直接添加云端曲目")
        }
    }

    public func importSharedPlaylistLocally(title: String, songs: [Song]) {
        guard !songs.isEmpty else { return }
        let playlist = localPlaylistStore.createPureLocalPlaylist(
            title: title,
            description: "由外部分享口令导入（纯本地零云同步）"
        )
        let added = localPlaylistStore.attachTracks(songs, to: playlist)
        showToast("已导入「\(playlist.title)」（\(added) 首）到我的本地歌单")
        Task { @MainActor [weak self] in
            await self?.libraryHomeViewModel.refreshAll()
        }
    }

    public func showToast(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        toastDismissTask?.cancel()
        toastMessage = trimmed
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            if self?.toastMessage == trimmed {
                self?.toastMessage = nil
            }
        }
    }

    // MARK: - Incoming URL, Quick Actions, DeepLink & Share Extension Routing

    /// Handles `breezemusic://...` deep links, local audio files ("Open in BreezeMusic"),
    /// and direct Kugou HTTP(S) share URLs.
    @discardableResult
    public func handleIncomingURL(_ url: URL) -> Bool {
        if url.isFileURL {
            importAndPlayExternalAudioFile(url)
            return true
        }

        if BreezeDeepLinkRouter.shared.handleIncomingURL(url) {
            return true
        }

        let rawString = url.absoluteString
        if KugouShareLinkParser.containsKugouShareSignal(rawString) {
            resolveAndPresentSharedMusicText(rawString)
            return true
        }

        return false
    }

    /// Handles iOS Home Screen Quick Actions (`UIApplicationShortcutItem`).
    @discardableResult
    public func handleShortcutItemType(_ type: String) -> Bool {
        guard let action = BreezeDeepLinkAction.fromShortcutType(type) else {
            return false
        }
        handleDeepLinkAction(action)
        return true
    }

    public func handleDeepLinkAction(_ action: BreezeDeepLinkAction) {
        switch action {
        case .openPlayer:
            if playbackStore.currentSong != nil {
                openNowPlaying()
            }

        case .openRecognize:
            openAudioRecognize(autoStart: true)

        case .playDailyRecommend:
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.discoverViewModel.loadDailyRecommend(forceRefresh: false)
                let songs = self.discoverViewModel.activeDailySongs
                if !songs.isEmpty {
                    self.playbackStore.playQueue(songs: songs, startIndex: 0, sourceKey: "daily_recommend")
                    self.showToast("开始播放今日每日推荐")
                } else {
                    self.navigate(to: .dailyRecommend)
                }
            }

        case .playPersonalFm:
            Task { @MainActor [weak self] in
                guard let self else { return }
                let cards = self.discoverViewModel.personalFmCards.isEmpty
                    ? await self.discoverViewModel.refreshPersonalFm(force: false)
                    : self.discoverViewModel.personalFmCards
                let songs = cards.map(\.song)
                if !songs.isEmpty {
                    self.playbackStore.playQueue(
                        songs: songs,
                        startIndex: 0,
                        sourceKey: "personal_fm",
                        isPersonalFm: true
                    )
                    self.showToast("已开启私人 FM")
                } else {
                    self.showToast("暂未获取到私人 FM 推荐曲目")
                }
            }

        case .importSharedContent:
            drainPendingShareExtensionPayloads()

        case .openCarDrivingMode:
            openCarDrivingMode()

        case .claimDailyVip:
            Task { @MainActor [weak self] in
                guard let self else { return }
                let result = await self.performDailyVipClaim(triggerSource: "快捷入口触发")
                self.showToast(result.message)
            }

        case .togglePlayPause:
            performPlaybackIntentAction { $0.togglePlayPause() }

        case .nextTrack:
            performPlaybackIntentAction { $0.playNext(isManualSkip: true) }

        case .previousTrack:
            performPlaybackIntentAction { $0.playPrevious() }

        case .toggleFavorite:
            performPlaybackIntentAction { $0.toggleFavoriteCurrentSong() }

        case .cyclePlayMode:
            performPlaybackIntentAction { $0.cyclePlayMode() }
        }
    }

    private func performPlaybackIntentAction(_ action: @escaping @MainActor (PlaybackStore) -> Void) {
        if hasCompletedColdStartPrewarm || hasRestoredHeadlessPlayback {
            action(playbackStore)
        } else {
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.ensureHeadlessPlaybackReadyIfNeeded()
                action(self.playbackStore)
            }
        }
    }

    public func handleCarQuickMusicSource(_ source: CarQuickMusicSource) {
        switch source {
        case .dailyRecommend:
            handleDeepLinkAction(.playDailyRecommend)
        case .personalFm:
            handleDeepLinkAction(.playPersonalFm)
        case .myPlaylists:
            if let liked = libraryHomeViewModel.likedPlaylist ?? libraryHomeViewModel.allManageablePlaylists.first {
                playEntirePlaylist(liked)
            } else {
                showToast("暂无可快速播放的歌单")
            }
        case .localMusic:
            Task { @MainActor [weak self] in
                guard let self else { return }
                let snapshot = await self.localMusicService.currentSnapshot()
                let songs = snapshot.tracks.map { $0.toSong() }
                if !songs.isEmpty {
                    self.playbackStore.playQueue(songs: songs, startIndex: 0, sourceKey: "car_local_music")
                    self.showToast("正在播放本地音乐（\(songs.count) 首）")
                } else {
                    self.showToast("本地曲库暂无曲目")
                }
            }
        }
    }

    public func playEntirePlaylist(_ playlist: Playlist) {
        if playlist.isPureLocalPlaylist {
            let songs = localPlaylistStore.attachedLocalTracks(for: playlist)
            if !songs.isEmpty {
                playbackStore.playQueue(songs: songs, startIndex: 0, sourceKey: "playlist:\(playlist.id)")
            } else {
                showToast("该本地歌单暂无曲目")
            }
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.kugouClient.playlistsAndAssets.fetchPlaylistSongsDetailed(
                    playlist: playlist
                )
                let merged = self.localPlaylistStore.mergeSongs(cloudSongs: result.songs, for: playlist)
                if !merged.isEmpty {
                    self.playbackStore.playQueue(songs: merged, startIndex: 0, sourceKey: "playlist:\(playlist.id)")
                } else {
                    self.showToast("该歌单暂无可播放曲目")
                }
            } catch {
                self.showToast("加载歌单失败：\(error.localizedDescription)")
            }
        }
    }

    public func resolveAndPresentSharedMusicText(
        _ rawText: String,
        fallbackToSearchIfUnrecognized: Bool = false
    ) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        shareResolveTask?.cancel()
        showToast("正在解析分享内容…")
        shareResolveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let resolved = await self.kugouClient.share.resolveSharedMusicText(trimmed)
            guard !Task.isCancelled else { return }
            if let resolved {
                self.activeModal = .sharedMusicImport(resolved)
            } else if fallbackToSearchIfUnrecognized {
                self.navigate(to: .search)
                self.searchViewModel.search(trimmed)
                self.showToast("已将分享文本填入搜索")
            } else {
                self.showToast("未能识别该链接中的歌曲或歌单")
            }
        }
    }

    public func drainPendingShareExtensionPayloads() {
        let payloads = BreezeAppGroupBridge.shared.drainPendingSharePayloads()
        guard !payloads.isEmpty else { return }

        for payload in payloads {
            switch payload.kind {
            case .kugouLink:
                let candidateText = !payload.rawText.isEmpty
                    ? payload.rawText
                    : (payload.extractedUrls.first ?? "")
                if !candidateText.isEmpty {
                    resolveAndPresentSharedMusicText(candidateText, fallbackToSearchIfUnrecognized: false)
                }

            case .plainText:
                let candidateText = !payload.rawText.isEmpty
                    ? payload.rawText
                    : (payload.extractedUrls.first ?? "")
                if !candidateText.isEmpty {
                    resolveAndPresentSharedMusicText(candidateText, fallbackToSearchIfUnrecognized: true)
                }

            case .audioFiles:
                importSharedInboxAudioFiles(payload.audioFiles)
            }
        }
    }

    private func importSharedInboxAudioFiles(_ items: [BreezePendingAudioFileItem]) {
        guard !items.isEmpty else { return }
        guard permissionCenter.isEnabled(.localFilesAndBookmarks) else {
            for item in items {
                BreezeAppGroupBridge.shared.cleanupSharedInboxFile(relativePath: item.relativeInboxPath)
            }
            showToast("「本地文件与外部目录书签」权限已关闭，请先在权限与隐私中心开启")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            var importedSongs: [Song] = []
            for item in items {
                defer {
                    BreezeAppGroupBridge.shared.cleanupSharedInboxFile(relativePath: item.relativeInboxPath)
                }
                guard let stagedURL = BreezeAppGroupBridge.shared.resolveSharedInboxFileURL(
                    relativePath: item.relativeInboxPath
                ) else { continue }
                if let track = try? await self.localMusicService.importSingleAudioFile(
                    sourceURL: stagedURL,
                    copyIntoDocumentsIfExternal: true
                ) {
                    importedSongs.append(track.toSong())
                }
            }
            if !importedSongs.isEmpty {
                await self.libraryHomeViewModel.refreshAll()
                self.playbackStore.playQueue(
                    songs: importedSongs,
                    startIndex: 0,
                    sourceKey: "share_extension_audio"
                )
                self.showToast("已导入并播放 \(importedSongs.count) 首外部音频")
            }
        }
    }

    private func importAndPlayExternalAudioFile(_ url: URL) {
        guard permissionCenter.isEnabled(.localFilesAndBookmarks) else {
            showToast("「本地文件与外部目录书签」权限已关闭，请先在权限与隐私中心开启")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let track = try await self.localMusicService.importSingleAudioFile(
                    sourceURL: url,
                    copyIntoDocumentsIfExternal: true
                )
                let song = track.toSong()
                await self.libraryHomeViewModel.refreshAll()
                self.playbackStore.playQueue(songs: [song], startIndex: 0, sourceKey: "open_in_file")
                self.showToast("已导入本地音乐「\(song.title)」")
            } catch {
                self.showToast("无法导入音频文件：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - Daily VIP Claim Executor

    public func performDailyVipClaim(
        triggerSource: String = "微风音乐",
        recordInScheduler: Bool = true
    ) async -> VipClaimResult {
        guard permissionCenter.isEnabled(.networkAccess) else {
            return VipClaimResult(outcome: .failed, message: "网络访问已关闭，无法领取每日 VIP")
        }
        guard let activeContext = await kugouClient.sessionManager.context() else {
            return VipClaimResult(outcome: .failed, message: "尚未登录酷狗账号，请先登录后再领取 VIP")
        }
        do {
            let result = try await kugouClient.accountAndVip.ensureTodayVipClaimed(expectedContext: activeContext)
            if recordInScheduler {
                VipBackgroundScheduler.shared.recordClaimAttempt(result: result, triggerSource: triggerSource)
            }
            await libraryHomeViewModel.refreshAll()
            return result
        } catch {
            let failed = VipClaimResult(outcome: .failed, message: "每日领 VIP 失败：\(error.localizedDescription)")
            if recordInScheduler {
                VipBackgroundScheduler.shared.recordClaimAttempt(result: failed, triggerSource: triggerSource)
            }
            return failed
        }
    }

    // MARK: - Internal Subsystems & Cross-Feature Wiring

    private func wireInternalBindings() {
        // 1. Permission Center -> Services & SettingsViewModel bidirectional sync
        permissionCenter.attachConsumers(
            downloadService: downloadService,
            pipEngine: PipFloatingLyricEngine.shared,
            vipScheduler: VipBackgroundScheduler.shared,
            clipboardMonitor: SmartClipboardMonitor.shared
        )

        permissionCenter.onStateChanged = { [weak self] nextState in
            guard let self, !self.isSyncingPermissions else { return }
            self.isSyncingPermissions = true
            defer { self.isSyncingPermissions = false }
            if self.settingsViewModel.permissions != nextState {
                self.settingsViewModel.permissions = nextState
            }
            Task { @MainActor [weak self] in
                await self?.playbackStore.refreshDownloadOptionsFromService()
            }
        }

        settingsViewModel.onPermissionsChanged = { [weak self] nextState in
            guard let self, !self.isSyncingPermissions else { return }
            self.isSyncingPermissions = true
            defer { self.isSyncingPermissions = false }
            self.permissionCenter.applyExternalState(nextState)
            Task { @MainActor [weak self] in
                await self?.playbackStore.refreshDownloadOptionsFromService()
            }
        }

        // Align SettingsViewModel with the authoritative AppPermissionCenter state on startup
        if settingsViewModel.permissions != permissionCenter.state {
            isSyncingPermissions = true
            settingsViewModel.permissions = permissionCenter.state
            isSyncingPermissions = false
        }

        // 2. SettingsViewModel <-> PlaybackStore & Modal Workbench / Car Mode / Caches
        settingsViewModel.onPlaybackPreferencesChanged = { [weak self] prefs in
            guard let self, !self.isSyncingPreferences else { return }
            self.isSyncingPreferences = true
            defer { self.isSyncingPreferences = false }
            self.playbackStore.applyPlaybackPreferences(prefs)
        }

        settingsViewModel.onLyricPreferencesChanged = { [weak self] prefs in
            guard let self, !self.isSyncingPreferences else { return }
            self.isSyncingPreferences = true
            defer { self.isSyncingPreferences = false }
            self.playbackStore.applyLyricPreferences(prefs, notifySettings: false)
        }

        settingsViewModel.onOpenAudioEffectStudio = { [weak self] in
            self?.activeModal = .audioEffectWorkbench
        }

        settingsViewModel.onOpenCarDrivingModePreview = { [weak self] in
            self?.openCarDrivingMode()
        }

        settingsViewModel.usbDirectState = playbackStore.usbDirectState
        settingsViewModel.onSetUsbDirectEnabled = { [weak self] enabled in
            self?.playbackStore.setUsbDirectEnabled(enabled)
        }
        settingsViewModel.onRefreshUsbDirectDevices = { [weak self] in
            self?.playbackStore.refreshUsbDirectDevices()
        }
        settingsViewModel.applyLivePlaybackControlState(
            speed: playbackStore.playbackSpeed,
            pitchSemitones: playbackStore.pitchSemitones,
            linkPitchToSpeed: playbackStore.linkPitchToSpeed,
            sleepTimer: playbackStore.sleepTimer
        )
        settingsViewModel.onSetPlaybackSpeed = { [weak self] speed in
            self?.playbackStore.setPlaybackSpeed(speed)
        }
        settingsViewModel.onSetPitchSemitones = { [weak self] semitones in
            self?.playbackStore.setPitchSemitones(semitones)
        }
        settingsViewModel.onSetLinkPitchToSpeed = { [weak self] linked in
            self?.playbackStore.setLinkPitchToSpeed(linked)
        }
        settingsViewModel.onResetSpeedAndPitch = { [weak self] in
            self?.playbackStore.resetSpeedAndPitch()
        }
        settingsViewModel.onStartSleepTimer = { [weak self] minutes, stopAfter in
            self?.playbackStore.engine.startSleepTimer(minutes: minutes, stopAfterCurrentSong: stopAfter)
        }
        settingsViewModel.onSetSleepTimerStopAfterCurrentSong = { [weak self] stopAfter in
            self?.playbackStore.engine.setSleepTimerStopAfterCurrentSong(stopAfter)
        }
        settingsViewModel.onCancelSleepTimer = { [weak self] in
            self?.playbackStore.engine.cancelSleepTimer()
        }
        playbackStore.onPlaybackControlStateUpdated = { [weak self] speed, pitch, linked, timer in
            self?.settingsViewModel.applyLivePlaybackControlState(
                speed: speed,
                pitchSemitones: pitch,
                linkPitchToSpeed: linked,
                sleepTimer: timer
            )
        }
        playbackStore.onUsbDirectStateUpdated = { [weak self] nextUsbState in
            guard let self else { return }
            self.settingsViewModel.usbDirectState = nextUsbState
            if !self.isSyncingPreferences && self.settingsViewModel.playbackPreferences.usbDirectAudioEnabled != nextUsbState.isPreferenceEnabled {
                self.isSyncingPreferences = true
                self.settingsViewModel.playbackPreferences.usbDirectAudioEnabled = nextUsbState.isPreferenceEnabled
                self.isSyncingPreferences = false
            }
        }

        settingsViewModel.onFetchExternalCacheBreakdown = { [weak self] in
            let imageMem = Int64(URLCache.shared.currentMemoryUsage)
            let imageDisk = Int64(URLCache.shared.currentDiskUsage)
            let lyricCount = await self?.kugouClient.lyrics.cachedEntryCount() ?? 0
            let discoverDir = self?.discoverSwrCacheDir
            let kugouDiscoverDir = self?.kugouDiscoverCacheDir
            let (discoverBytes, discoverFileCount) = await Task.detached(priority: .utility) { () -> (Int64, Int) in
                var totalBytes: Int64 = 0
                var count = 0
                let fm = FileManager.default
                for dir in [discoverDir, kugouDiscoverDir].compactMap({ $0 }) {
                    guard let enumerator = fm.enumerator(
                        at: dir,
                        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                        options: [.skipsHiddenFiles]
                    ) else { continue }
                    for case let fileURL as URL in enumerator {
                        guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                              values.isRegularFile == true else { continue }
                        totalBytes += Int64(values.fileSize ?? 0)
                        count += 1
                    }
                }
                return (totalBytes, count)
            }.value
            let tagCacheStats = await self?.recommendationCoordinator.tagMetadataCache.cachedEntryCount() ?? 0
            return DetailedCacheStats(
                imageDiskCacheBytes: imageDisk,
                imageMemoryCacheBytes: imageMem,
                swrPlaylistDiskBytes: 0,
                swrPlaylistCount: 0,
                swrDiscoverBytes: discoverBytes,
                lyricCacheCount: lyricCount,
                lyricEstimatedBytes: Int64(lyricCount) * 6_144,
                runtimeMetaCacheCount: discoverFileCount + tagCacheStats
            )
        }

        settingsViewModel.onClearExternalImageCache = {
            URLCache.shared.removeAllCachedResponses()
            await MainActor.run {
                CoverPaletteExtractor.shared.clearCache()
            }
        }

        settingsViewModel.onClearExternalMetadataCache = { [weak self] in
            await self?.recommendationCoordinator.tagMetadataCache.clear()
            let discoverDir = self?.discoverSwrCacheDir
            let kugouDiscoverDir = self?.kugouDiscoverCacheDir
            await Task.detached(priority: .utility) {
                let fm = FileManager.default
                for dir in [discoverDir, kugouDiscoverDir].compactMap({ $0 }) {
                    guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
                    for fileURL in items where fileURL.pathExtension.lowercased() == "json" {
                        try? fm.removeItem(at: fileURL)
                    }
                }
            }.value
        }

        settingsViewModel.onClearExternalLyricCache = { [weak self] in
            await self?.kugouClient.lyrics.clearCache()
        }

        // 3. PlaybackStore -> Global Shell Navigation, Focus Scene, FM Refill & Discover Sync
        playbackStore.onOpenComments = { [weak self] song in
            self?.navigate(to: .comments(song: song))
        }

        playbackStore.onOpenArtist = { [weak self] song, preferredName in
            self?.openArtist(from: song, preferredName: preferredName)
        }

        playbackStore.onOpenAlbum = { [weak self] song in
            self?.openAlbum(from: song)
        }

        playbackStore.onShareSong = { [weak self] song in
            self?.presentShare(for: song)
        }

        playbackStore.onAddToPlaylist = { [weak self] song in
            self?.activeModal = .addToPlaylist([song])
        }

        playbackStore.onOpenCarDrivingMode = { [weak self] in
            self?.openCarDrivingMode()
        }

        playbackStore.onOpenCarSettings = { [weak self] in
            self?.navigate(to: .settings(initialCategory: .carInterconnect))
        }

        playbackStore.onCarModeStateUpdated = { [weak self] _ in
            self?.carInterconnectViewModel.syncFromCoordinator()
        }

        playbackStore.onToast = { [weak self] message in
            self?.showToast(message)
        }

        playbackStore.onCurrentSongChanged = { [weak self] song in
            self?.discoverViewModel.syncCurrentPlayingSong(song)
            if song == nil && self?.isNowPlayingPresented == true {
                self?.isNowPlayingPresented = false
            }
        }

        playbackStore.onLikedSongsChanged = { [weak self] likedSongs in
            self?.discoverViewModel.syncLikedSongs(likedSongs)
        }

        playbackStore.onLyricPreferencesUpdated = { [weak self] nextPrefs in
            guard let self, !self.isSyncingPreferences else { return }
            guard self.settingsViewModel.lyricPreferences != nextPrefs else { return }
            self.isSyncingPreferences = true
            defer { self.isSyncingPreferences = false }
            self.settingsViewModel.updateLyricPreferences { $0 = nextPrefs }
        }

        playbackStore.onPlaybackPreferencesUpdated = { [weak self] nextPrefs in
            guard let self, !self.isSyncingPreferences else { return }
            guard self.settingsViewModel.playbackPreferences != nextPrefs else { return }
            self.isSyncingPreferences = true
            defer { self.isSyncingPreferences = false }
            self.settingsViewModel.updatePlaybackPreferences { $0 = nextPrefs }
        }

        playbackStore.onRequestPersonalFmRefill = { [weak self] anchorSong in
            guard let self else { return [] }
            let cards = await self.discoverViewModel.refillPersonalFmIfNeeded(anchorSong: anchorSong)
            return cards.map(\.song)
        }

        playbackStore.onPlayFocusScene = { [weak self] sceneId in
            guard let self else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let channels = await self.discoverViewModel.loadSceneCategories(forceRefresh: false)
                if let matched = channels.first(where: { $0.id == sceneId }) ?? channels.first {
                    self.navigate(to: .inspirationPlaylists(tab: .scenes, sceneId: matched.id))
                } else {
                    self.navigate(to: .inspirationPlaylists(tab: .scenes, sceneId: sceneId))
                }
            }
        }

        // 4. SearchViewModel & AudioRecognizeViewModel permission & share hooks
        searchViewModel.onResolvedSharedSong = { [weak self] song in
            self?.activeModal = .sharedMusicImport(.sharedSong(song))
        }

        searchViewModel.onResolvedSharedPlaylist = { [weak self] playlistId, fallbackSongs in
            self?.activeModal = .sharedMusicImport(
                .sharedPlaylist(playlistId: playlistId, playlist: nil, fallbackSongs: fallbackSongs)
            )
        }

        audioRecognizeViewModel.isMicrophonePermissionEnabledProvider = { [weak self] in
            self?.permissionCenter.isEnabled(.microphoneRecognition) ?? true
        }

        audioRecognizeViewModel.isNetworkAccessEnabledProvider = { [weak self] in
            self?.permissionCenter.isEnabled(.networkAccess) ?? true
        }
    }

    private func wireSystemIntegrations() {
        // 1. Cross-process Darwin bridge (WidgetKit & Share Extension) + DeepLink routing
        BreezeDeepLinkRouter.shared.onActionDispatched = { [weak self] action in
            self?.handleDeepLinkAction(action)
        }

        BreezeDeepLinkRouter.shared.vipClaimExecutor = { [weak self] in
            guard let self else {
                return VipClaimResult(outcome: .failed, message: "应用实例未就绪")
            }
            guard self.permissionCenter.isEnabledNonisolated(.backgroundPlaybackAndVip) else {
                return VipClaimResult(outcome: .pending, message: "「后台播放与每日领 VIP」已在权限中心关闭，请前往设置开启")
            }
            guard self.permissionCenter.isEnabledNonisolated(.networkAccess) else {
                return VipClaimResult(outcome: .failed, message: "网络访问权限已关闭，无法执行每日领 VIP")
            }
            return await self.performDailyVipClaim(triggerSource: "快捷指令自动化")
        }

        BreezeDeepLinkRouter.shared.startObservingCrossProcessBridges()

        // 2. VipBackgroundScheduler claim handler & permission gate
        VipBackgroundScheduler.shared.isPermissionEnabledProvider = { [weak self] in
            self?.permissionCenter.isEnabled(.backgroundPlaybackAndVip) ?? true
        }
        VipBackgroundScheduler.shared.claimHandler = { [weak self] in
            guard let self else {
                return VipClaimResult(outcome: .failed, message: "应用实例未就绪")
            }
            guard self.permissionCenter.isEnabledNonisolated(.backgroundPlaybackAndVip) else {
                return VipClaimResult(outcome: .pending, message: "后台 VIP 自动续期已在权限中心关闭")
            }
            return await self.performDailyVipClaim(triggerSource: "后台定时刷新", recordInScheduler: false)
        }

        // 3. SmartClipboardMonitor zero-prompt paste callback
        SmartClipboardMonitor.shared.onKugouShareTextPasted = { [weak self] detection in
            self?.resolveAndPresentSharedMusicText(detection.rawText)
        }

        // 4. ThemeManager & LanguageManager -> WidgetKit timeline sync
        themeManager.onThemeChangedForWidgets = {
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        }
        BreezeLanguageManager.shared.onLanguageChangedForWidgets = {
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        }

        // 5. System memory warning observer
        #if canImport(UIKit)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleMemoryWarning()
            }
        }
        #endif
    }

    // MARK: - Recommendation Binding Synchronization (SettingsViewModel <-> BreezeRecommendation)

    public func syncRecommendationBindingToSettings() async {
        let sessionCtx = await kugouClient.sessionManager.context()
        let userId = sessionCtx?.session.userId
        let isLoggedIn = sessionCtx != nil

        let pref = await recommendationCoordinator.preferenceRepository.currentPreference(userId: userId)
        let profile = await recommendationCoordinator.tasteProfileRepository.currentProfile(userId: userId)

        let learnedArtistCount = profile.artistSignals.count
        let positiveCount = profile.fmPositiveTotal
        let quickSkipCount = profile.fmQuickSkipTotal
        let summaryText: String
        if learnedArtistCount == 0 && positiveCount == 0 && quickSkipCount == 0 {
            summaryText = "随着听歌、完播与红心行为积累，端侧将持续校准你的专属音乐品味。"
        } else {
            summaryText = "已学习 \(learnedArtistCount) 位偏好歌手 · \(positiveCount) 次正向完播/红心 · \(quickSkipCount) 次快速跳过收敛"
        }

        let binding = SettingsRecommendationBinding(
            preference: pref,
            tasteSummaryText: summaryText,
            learnedArtistCount: learnedArtistCount,
            positiveEventCount: positiveCount,
            quickSkipCount: quickSkipCount,
            isSyncingCloud: false,
            onUpdateMode: { [weak self] nextMode in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = await self.recommendationCoordinator.preferenceRepository.updateMode(
                        userId: userId,
                        mode: nextMode,
                        cloudClient: self.kugouClient,
                        isLoggedIn: isLoggedIn
                    )
                    _ = await self.discoverViewModel.switchPersonalFmMode(nextMode)
                    await self.syncRecommendationBindingToSettings()
                }
            },
            onToggleAutoRefill: { [weak self] enabled in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = await self.recommendationCoordinator.preferenceRepository.setAutoRefillEnabled(
                        enabled,
                        userId: userId
                    )
                    await self.discoverViewModel.setAutoRefillEnabled(enabled)
                    await self.syncRecommendationBindingToSettings()
                }
            },
            onUpdateSongLangWeight: { [weak self] tag, intensity in
                guard let self else { return nil }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let result = await self.recommendationCoordinator.preferenceRepository.updateSongLangWeight(
                        userId: userId,
                        tag: tag,
                        weight: intensity.weight,
                        cloudClient: self.kugouClient,
                        isLoggedIn: isLoggedIn
                    )
                    if !result.valid, !result.message.isEmpty {
                        self.settingsViewModel.showToast(result.message)
                    }
                    await self.syncRecommendationBindingToSettings()
                }
                return nil
            },
            onToggleStyleTag: { [weak self] styleTag in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = await self.recommendationCoordinator.preferenceRepository.toggleStyleTag(
                        userId: userId,
                        styleTag: styleTag,
                        cloudClient: self.kugouClient,
                        isLoggedIn: isLoggedIn
                    )
                    await self.syncRecommendationBindingToSettings()
                }
            },
            onRemoveBlacklistedSong: { [weak self] entry in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = await self.recommendationCoordinator.preferenceRepository.removeBlacklistEntry(
                        userId: userId,
                        entry: entry,
                        cloudClient: self.kugouClient,
                        isLoggedIn: isLoggedIn
                    )
                    await self.syncRecommendationBindingToSettings()
                }
            },
            onRemoveBlacklistedSinger: { [weak self] entry in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = await self.recommendationCoordinator.preferenceRepository.removeBlacklistEntry(
                        userId: userId,
                        entry: entry,
                        cloudClient: self.kugouClient,
                        isLoggedIn: isLoggedIn
                    )
                    await self.syncRecommendationBindingToSettings()
                }
            },
            onResetTasteProfile: { [weak self] in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.recommendationCoordinator.engine.resetCleanSlate(
                        userId: userId,
                        tasteProfileRepo: self.recommendationCoordinator.tasteProfileRepository
                    )
                    await self.syncRecommendationBindingToSettings()
                    await self.discoverViewModel.refreshAll(forceNetwork: true)
                    self.showToast("端侧音乐品味画像已净盘重置并刷新推荐")
                }
            },
            onRefreshFromCloud: { [weak self] in
                guard let self else { return }
                _ = await self.recommendationCoordinator.preferenceRepository.syncFromCloud(
                    userId: userId,
                    cloudClient: self.kugouClient
                )
                await self.syncRecommendationBindingToSettings()
            }
        )

        settingsViewModel.recommendationBinding = binding
    }

    // MARK: - Download Dependencies Builder

    private static func makeDownloadDependencies(
        permissionCenter: AppPermissionCenter,
        kugouClient: KugouClient
    ) -> MusicDownloadDependencies {
        MusicDownloadDependencies(
            isPermissionEnabled: { permission in
                permissionCenter.isEnabledNonisolated(permission)
            },
            resolveStream: { song, quality in
                let resolved: ResolvedPlaybackSource
                if song.isCloudSong {
                    resolved = try await kugouClient.cloudDisk.resolveUserCloudPlayback(
                        song: song,
                        preferredQuality: quality,
                        allowCatalogFallback: true
                    )
                } else {
                    resolved = try await kugouClient.playback.resolvePlayback(
                        song: song,
                        preferredQuality: quality,
                        useAccompaniment: false,
                        bypassCache: true
                    )
                }
                guard !resolved.url.isEmpty else {
                    throw NSError(
                        domain: "BreezeDownload",
                        code: 404,
                        userInfo: [NSLocalizedDescriptionKey: "未获取到可下载的音源链接"]
                    )
                }
                return ResolvedDownloadStream(
                    url: resolved.url,
                    actualQuality: resolved.actualQuality,
                    resolvedHash: resolved.resolvedHash.isEmpty ? song.hash : resolved.resolvedHash,
                    fileSizeBytes: resolved.fileSizeByte,
                    enrichedSong: song,
                    headers: resolved.headers
                )
            },
            fetchLyricForExport: { song, includeTranslation in
                guard let lyric = try? await kugouClient.lyrics.fetchLyrics(for: song),
                      !lyric.lines.isEmpty else {
                    return ""
                }
                return Self.formatLyricDataAsLrc(lyric, includeTranslation: includeTranslation)
            },
            fetchAlbumCoverUrl: { albumId in
                guard !albumId.isEmpty, albumId != "0" else { return nil }
                let detail = try? await kugouClient.searchAndCatalog.fetchAlbumDetail(albumId: albumId)
                let cover = detail?.coverUrl.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return cover.isEmpty ? nil : cover
            }
        )
    }

    /// Formats `LyricData` into standard timestamped `.lrc` text for download embedding or standalone export.
    private nonisolated static func formatLyricDataAsLrc(_ lyric: LyricData, includeTranslation: Bool) -> String {
        var rows: [String] = []
        rows.reserveCapacity(lyric.lines.count * (includeTranslation ? 2 : 1))
        for line in lyric.lines {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let ms = max(0, line.startTimeMs)
            let minutes = ms / 60_000
            let seconds = (ms % 60_000) / 1_000
            let centis = (ms % 1_000) / 10
            let stamp = String(format: "[%02lld:%02lld.%02lld]", minutes, seconds, centis)
            rows.append("\(stamp)\(text)")

            if includeTranslation,
               let trans = line.translation?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trans.isEmpty {
                rows.append("\(stamp)\(trans)")
            }
        }
        return rows.joined(separator: "\n")
    }
}
