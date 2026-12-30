import AVFoundation
import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeDspCore
import BreezeKugouKit
import BreezeRecommendation
import Foundation
import Network
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - Persisted Playback Envelope

private struct PersistedPlaybackEnvelope: Codable, Sendable {
    var version: Int = 1
    var snapshot: PlaybackSnapshot = PlaybackSnapshot()
    var recentQueues: [SavedPlayQueue] = []
    var linkPitchToSpeed: Bool = false
}

// MARK: - PlaybackStore (@Observable @MainActor : PlayerStageViewModelProtocol)

/// Global playback state machine & orchestration hub for BreezeMusic-iOS.
///
/// Responsibilities:
/// - Owns and coordinates `BreezeAudioPlayerEngine` (SFBAudioEngine + AVAudioEngine + C++17 64-bit DSP),
///   `AudioSessionController`, `NowPlayingAndRemoteCommandController`, `CarSessionAudioCoordinator`,
///   `StreamDiskCache`, `AmbientAndFocusCoordinator`, `LocalMusicLibraryService`, `MusicDownloadService`,
///   `PipFloatingLyricEngine`, and `LiveActivityLyricsManager`;
/// - Manages play queue, play modes, recent queue history, atomic persistence & cold-start restoration;
/// - Runs single-flight track resolution (Local file / Cloud Disk / Online Hi-Res·SQ·HQ·Standard with
///   cellular data-saver cap / KTV accompaniment) + silent background next-track prefetching;
/// - Drives the 5-tier local lyric pipeline + dual-channel online KRC/LRC pipeline, syncing live frames
///   to PiP floating lyrics, Dynamic Island Live Activity (3.5s throttled), Bluetooth AVRCP titles,
///   and App Group WidgetKit snapshots + cover thumbnails;
/// - Settles verified listening duration into offline `BreezeLocalListenStatsStore`, Kugou `KugouCsccReporter`,
///   and `PersonalFmFeedbackBridge`, and auto-refills Personal FM near queue tail.
@Observable
@MainActor
public final class PlaybackStore: PlayerStageViewModelProtocol {
    private nonisolated static let persistenceFileName = "playback_state_v1.json"
    private nonisolated static let effectConfigFileName = "audio_effect_config_v1.json"
    private static let maxRecentQueuesCount = 16
    private static let widgetLyricReloadMinIntervalSec: TimeInterval = 4.0

    // MARK: - Core Injected Services

    @ObservationIgnored public let engine: BreezeAudioPlayerEngine
    @ObservationIgnored public let audioSessionController: AudioSessionController
    @ObservationIgnored public let nowPlayingController: NowPlayingAndRemoteCommandController
    @ObservationIgnored public let carSessionCoordinator: CarSessionAudioCoordinator
    @ObservationIgnored public let streamCache: StreamDiskCache
    @ObservationIgnored public let ambientAndFocusCoordinator: AmbientAndFocusCoordinator
    @ObservationIgnored public let kugouClient: KugouClient
    @ObservationIgnored public let recommendationCoordinator: BreezeRecommendationCoordinator
    @ObservationIgnored public let localMusicService: LocalMusicLibraryService
    @ObservationIgnored public let downloadService: MusicDownloadService
    @ObservationIgnored public let permissionCenter: AppPermissionCenter
    @ObservationIgnored public let themeManager: BreezeThemeManager
    @ObservationIgnored public let pipEngine: PipFloatingLyricEngine
    @ObservationIgnored public let liveActivityManager: LiveActivityLyricsManager
    @ObservationIgnored public let localStatsStore: BreezeLocalListenStatsStore
    @ObservationIgnored public let usbDirectManager: UsbDirectAudioManager
    @ObservationIgnored public let officialEffectAssetStore: OfficialEffectAssetStore
    @ObservationIgnored private let persistenceStore: AtomicFileStore

    // MARK: - Observable Playback & Queue State

    public private(set) var currentSong: Song?
    public private(set) var queue: [Song] = []
    public private(set) var currentIndex: Int = 0
    public private(set) var recentQueues: [SavedPlayQueue] = []
    public private(set) var activeQueueId: String = ""
    public private(set) var activeQueueSourceKey: String = ""
    public private(set) var isPersonalFmQueue: Bool = false

    public private(set) var isPlaying: Bool = false
    public private(set) var isBuffering: Bool = false
    public private(set) var positionMs: Int64 = 0
    public private(set) var durationMs: Int64 = 0
    public private(set) var bufferedPositionMs: Int64 = 0
    public private(set) var playMode: PlayMode = .repeatAll

    public private(set) var preferredQuality: AudioQuality = .lossless
    public private(set) var currentQualityLabel: String = "SQ"
    public private(set) var playbackSpeed: Float = 1.0
    public private(set) var pitchSemitones: Float = 0.0
    public private(set) var linkPitchToSpeed: Bool = false

    public private(set) var isFavorite: Bool = false
    public private(set) var commentCount: Int = 0
    public private(set) var songDetail: SongDetailInfo?

    public private(set) var climaxModeEnabled: Bool = false
    public private(set) var climaxUnlockedForCurrentSong: Bool = false
    public private(set) var accompanyModeEnabled: Bool = false
    public private(set) var sleepTimer: SleepTimerState = SleepTimerState()

    public private(set) var lyricData: LyricData = .empty
    public private(set) var currentLyricIndex: Int = -1
    public private(set) var lyricPreferences: LyricDisplayPreferences = LyricDisplayPreferences()
    public private(set) var playbackPreferences: SettingsPlaybackPreferences = SettingsPlaybackPreferences()

    public private(set) var audioEffectConfig: AudioEffectConfig = AudioEffectConfig()
    public private(set) var officialEffectCatalog: OfficialEffectCatalogState = OfficialEffectCatalogState()
    public private(set) var usbDirectState: UsbDirectAudioState = UsbDirectAudioState()
    public private(set) var ambientMixerState: AmbientMixerState = AmbientMixerState()
    public private(set) var focusPodState: FocusPodState = FocusPodState()
    public private(set) var carState: CarInterconnectState = CarInterconnectState()

    public private(set) var isBluetoothOutputConnected: Bool = false
    public private(set) var outputRouteLabel: String = "立体声扬声器"
    public private(set) var isOnCellularNetwork: Bool = false
    public private(set) var downloadOptions: PlayerDownloadOptions = PlayerDownloadOptions()
    public private(set) var currentCoverAccentHex: UInt32 = 0xFF2B8CFF
    public private(set) var currentCoverSecondaryHex: UInt32 = 0xFF00C4A7

    // MARK: - Host Navigation & Cross-Feature Callbacks

    @ObservationIgnored public var onOpenComments: ((Song) -> Void)?
    @ObservationIgnored public var onOpenArtist: ((Song, String?) -> Void)?
    @ObservationIgnored public var onOpenAlbum: ((Song) -> Void)?
    @ObservationIgnored public var onShareSong: ((Song) -> Void)?
    @ObservationIgnored public var onAddToPlaylist: ((Song) -> Void)?
    @ObservationIgnored public var onOpenCarDrivingMode: (() -> Void)?
    @ObservationIgnored public var onOpenCarSettings: (() -> Void)?
    @ObservationIgnored public var onToast: ((String) -> Void)?
    @ObservationIgnored public var onPlayFocusScene: ((String) -> Void)?
    @ObservationIgnored public var onRequestPersonalFmRefill: ((_ anchorSong: Song?) async -> [Song])?
    @ObservationIgnored public var onCurrentSongChanged: ((Song?) -> Void)?
    @ObservationIgnored public var onLikedSongsChanged: (([Song]) -> Void)?
    @ObservationIgnored public var onLyricPreferencesUpdated: ((LyricDisplayPreferences) -> Void)?
    @ObservationIgnored public var onPlaybackPreferencesUpdated: ((SettingsPlaybackPreferences) -> Void)?
    @ObservationIgnored public var onPlaybackControlStateUpdated: ((Float, Float, Bool, SleepTimerState) -> Void)?
    @ObservationIgnored public var onCarModeStateUpdated: ((CarInterconnectState) -> Void)?
    @ObservationIgnored public var onUsbDirectStateUpdated: ((UsbDirectAudioState) -> Void)?

    // MARK: - Internal Bookkeeping, Single-Flight Tasks & Settlement

    @ObservationIgnored private var loadGeneration: UInt64 = 0
    @ObservationIgnored nonisolated(unsafe) private var activeLoadTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var lyricFetchTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var metadataTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var widgetCoverSyncTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var persistDebounceTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var effectPersistTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var officialEffectApplyTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var standbyPreloadTask: Task<Void, Never>?
    @ObservationIgnored private var fmRefillInFlight: Bool = false
    @ObservationIgnored private var hasRestoredPersistedState: Bool = false
    @ObservationIgnored private var autoSkippedSongIdsInChain: Set<String> = []
    @ObservationIgnored private var lastManualSkipDirection: Int = 1
    @ObservationIgnored private var commentCountNeedsRetry: Bool = false

    // Liked songs cache for O(1) heart state lookup and cloud toggle
    @ObservationIgnored private var likedPlaylistId: Int64 = 0
    @ObservationIgnored private var likedSongsByKey: [String: Song] = [:]
    @ObservationIgnored private var cachedLikedSongsList: [Song] = []

    // Active song listening settlement tracking
    @ObservationIgnored private var activeTrackSessionSong: Song?
    @ObservationIgnored private var activeTrackSessionIsPersonalFm: Bool = false
    @ObservationIgnored private var activeTrackAccumulatedMs: Int64 = 0
    @ObservationIgnored private var activeTrackPlayStartMonotonicSec: Double?
    @ObservationIgnored private var activeTrackSettled: Bool = false
    @ObservationIgnored private var activeTrackWasRepeated: Bool = false
    @ObservationIgnored private var didReportHistoryForActiveSong: Bool = false

    // Security-scoped local folder lifetime guard for currently playing external local track
    @ObservationIgnored nonisolated(unsafe) private var activeScopedFolderURL: URL?

    // Interruption auto-resume memory
    @ObservationIgnored private var wasPlayingBeforeInterruption: Bool = false

    // Widget / LiveActivity throttling
    @ObservationIgnored private var lastWidgetLyricReloadDate: Date = .distantPast
    @ObservationIgnored private var lastPublishedWidgetLine: String = ""
    @ObservationIgnored private var lastSyncedWidgetCoverSongId: String = ""
    @ObservationIgnored private var cachedWidgetPrimaryCoverRelPath: String = ""

    // Network path monitor for cellular data-saver quality cap
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let pathMonitorQueue = DispatchQueue(label: "com.concept.music.ios.network.path", qos: .utility)

    // Pre-allocated rhythm beat detector state (lock-free, main-actor read)
    @ObservationIgnored private var smoothedLowForBeat: Double = 0.08

    public init(
        engine: BreezeAudioPlayerEngine,
        audioSessionController: AudioSessionController,
        nowPlayingController: NowPlayingAndRemoteCommandController,
        carSessionCoordinator: CarSessionAudioCoordinator,
        streamCache: StreamDiskCache,
        ambientAndFocusCoordinator: AmbientAndFocusCoordinator,
        kugouClient: KugouClient,
        recommendationCoordinator: BreezeRecommendationCoordinator,
        localMusicService: LocalMusicLibraryService,
        downloadService: MusicDownloadService,
        permissionCenter: AppPermissionCenter,
        themeManager: BreezeThemeManager? = nil,
        pipEngine: PipFloatingLyricEngine? = nil,
        liveActivityManager: LiveActivityLyricsManager? = nil,
        localStatsStore: BreezeLocalListenStatsStore? = nil,
        persistenceStore: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/Playback")
        )
    ) {
        self.engine = engine
        self.audioSessionController = audioSessionController
        self.nowPlayingController = nowPlayingController
        self.carSessionCoordinator = carSessionCoordinator
        self.streamCache = streamCache
        self.ambientAndFocusCoordinator = ambientAndFocusCoordinator
        self.kugouClient = kugouClient
        self.recommendationCoordinator = recommendationCoordinator
        self.localMusicService = localMusicService
        self.downloadService = downloadService
        self.permissionCenter = permissionCenter
        self.themeManager = themeManager ?? .shared
        self.pipEngine = pipEngine ?? .shared
        self.liveActivityManager = liveActivityManager ?? .shared
        self.localStatsStore = localStatsStore ?? .shared
        self.usbDirectManager = UsbDirectAudioManager()
        self.officialEffectAssetStore = OfficialEffectAssetStore(
            isNetworkAllowed: { [weak permissionCenter] in
                await MainActor.run { permissionCenter?.isNetworkAccessEnabled ?? true }
            }
        )
        self.persistenceStore = persistenceStore

        self.ambientMixerState = ambientAndFocusCoordinator.ambientState
        self.focusPodState = ambientAndFocusCoordinator.focusState
        self.carState = carSessionCoordinator.state
        self.usbDirectState = usbDirectManager.state

        if let savedEffect = persistenceStore.readCodable(AudioEffectConfig.self, fromRelativePath: Self.effectConfigFileName) {
            self.audioEffectConfig = savedEffect
        }

        wireInternalSubsystems()
        startNetworkPathMonitoring()
        rehydrateSavedOfficialEffectIfNeeded()
    }

    deinit {
        pathMonitor.cancel()
        activeLoadTask?.cancel()
        lyricFetchTask?.cancel()
        metadataTask?.cancel()
        prefetchTask?.cancel()
        widgetCoverSyncTask?.cancel()
        persistDebounceTask?.cancel()
        effectPersistTask?.cancel()
        officialEffectApplyTask?.cancel()
        standbyPreloadTask?.cancel()
        activeScopedFolderURL?.stopAccessingSecurityScopedResource()
    }

    // MARK: - Public Liked Songs Accessors (Feeds Recommendation Engine)

    public var likedSongsSnapshot: [Song] {
        cachedLikedSongsList
    }

    public func isSongFavorite(_ song: Song) -> Bool {
        if song.isLocalSong { return false }
        for key in Self.songMatchKeys(for: song) {
            if likedSongsByKey[key] != nil {
                return true
            }
        }
        return song.isFavorite
    }

    // MARK: - Cold-Start Restore & Settings Synchronization

    /// Restores persisted queue, DSP effect parameters, car self-healing snapshot, and 132px cover warmup.
    public func restorePersistedStateAndPrewarmCover() async {
        guard !hasRestoredPersistedState else { return }
        hasRestoredPersistedState = true

        // 1. Ensure local music service has pure-Swift KRC decoder wired
        await localMusicService.setKrcLyricDecoder { data in
            KrcDecoder.parseAuto(data: data)
        }

        // 2. Apply restored 64-bit DSP config & car cold-start self-healing
        engine.updateAudioEffectConfig(audioEffectConfig)
        engine.setCrossfadeSeconds(playbackPreferences.crossfadeSeconds)
        engine.setManualSkipCrossfadeEnabled(playbackPreferences.manualSkipCrossfadeEnabled)
        engine.setFadeOnPlayPauseEnabled(playbackPreferences.fadeOnPlayPauseEnabled)
        audioSessionController.startObserving()
        audioSessionController.configurePlaybackSession(focusMode: playbackPreferences.audioFocusMode)
        nowPlayingController.registerRemoteCommands()
        let initialPorts = audioSessionController.currentOutputPorts()
        updateRouteSummary(from: initialPorts)
        carSessionCoordinator.performColdStartEvaluation(currentPorts: initialPorts)
        carState = carSessionCoordinator.state

        // 3. Always restore persisted queue & last track metadata; `autoResumeOnLaunch` only controls auto-play
        let store = persistenceStore
        let envelope = await Task.detached(priority: .utility) {
            store.readCodable(PersistedPlaybackEnvelope.self, fromRelativePath: Self.persistenceFileName)
        }.value

        if let envelope {
            let snap = envelope.snapshot
            let restoredQueue = snap.queue.map { $0.sanitized() }
            self.recentQueues = envelope.recentQueues
            self.playMode = snap.playMode
            self.preferredQuality = snap.preferredQuality
            self.playbackSpeed = min(max(snap.playbackSpeed, 0.5), 2.0)
            self.pitchSemitones = min(max(snap.playbackPitchSemitones, -12.0), 12.0)
            self.linkPitchToSpeed = envelope.linkPitchToSpeed
            self.climaxModeEnabled = snap.climaxModeEnabled
            self.accompanyModeEnabled = snap.accompanyModeEnabled
            self.activeQueueId = snap.activeQueueId
            self.activeQueueSourceKey = snap.activeQueueSourceKey
            self.isPersonalFmQueue = snap.isPersonalFmQueue

            engine.setPlaybackSpeed(self.playbackSpeed)
            engine.setPitchSemitones(self.pitchSemitones)
            engine.setClimaxModeEnabled(self.climaxModeEnabled)
            onPlaybackControlStateUpdated?(self.playbackSpeed, self.pitchSemitones, self.linkPitchToSpeed, self.sleepTimer)

            if !restoredQueue.isEmpty {
                let safeIdx = min(max(snap.currentIndex, 0), restoredQueue.count - 1)
                let restoredSong = snap.currentSong?.sanitized() ?? restoredQueue[safeIdx]
                self.queue = restoredQueue
                self.currentIndex = safeIdx
                self.currentSong = restoredSong
                self.positionMs = max(0, snap.positionMs)
                self.durationMs = max(snap.durationMs, restoredSong.durationMs)
                self.currentQualityLabel = Self.resolveQualityBadge(for: restoredSong, actual: snap.activeQuality)
                self.isFavorite = isSongFavorite(restoredSong)

                onCurrentSongChanged?(restoredSong)
                nowPlayingController.updateCommandFeedbackStates(isFavorite: isFavorite, playMode: playMode)
                nowPlayingController.updateNowPlaying(
                    song: restoredSong,
                    isPlaying: false,
                    positionMs: positionMs,
                    durationMs: durationMs,
                    playbackRate: playbackSpeed
                )

                // Prewarm mini-player 132px cover & palette without blocking main launch
                prewarmCoverAndPalette(for: restoredSong)
                loadLyricsForCurrentSong(restoredSong)
                syncWidgetSnapshot(forceReload: false, includeCoverUpdate: true)

                // Only start actual audio playback automatically when `autoResumeOnLaunch` is enabled
                // and we are not running in automated UI test mode.
                let isUITestMode = ProcessInfo.processInfo.arguments.contains("-BreezeUITestMode")
                let canAutoPlayRestoredTrack = restoredSong.isLocalSong || permissionCenter.isNetworkAccessEnabled
                if playbackPreferences.autoResumeOnLaunch && !isUITestMode && canAutoPlayRestoredTrack {
                    startLoadingTrack(
                        song: restoredSong,
                        startPositionMs: positionMs,
                        autoPlay: true,
                        allowCrossfade: false
                    )
                }
            }
        }

        await refreshDownloadOptionsFromService()
        await refreshCloudLikedSongsIndex()
    }

    public func applyPlaybackPreferences(_ prefs: SettingsPlaybackPreferences) {
        let focusChanged = playbackPreferences.audioFocusMode != prefs.audioFocusMode
        let volNormChanged = playbackPreferences.volumeNormalizationEnabled != prefs.volumeNormalizationEnabled
        let nightLoudnessChanged = playbackPreferences.nightLoudnessCompensationEnabled != prefs.nightLoudnessCompensationEnabled
        let antiClipChanged = playbackPreferences.antiClipEnabled != prefs.antiClipEnabled
        playbackPreferences = prefs

        preferredQuality = prefs.defaultOnlineQuality
        engine.setCrossfadeSeconds(prefs.crossfadeSeconds)
        engine.setManualSkipCrossfadeEnabled(prefs.manualSkipCrossfadeEnabled)
        engine.setFadeOnPlayPauseEnabled(prefs.fadeOnPlayPauseEnabled)
        engine.setRepeatOneMode(playMode == .repeatOne)
        if usbDirectManager.state.isPreferenceEnabled != prefs.usbDirectAudioEnabled {
            usbDirectManager.setPreferenceEnabled(prefs.usbDirectAudioEnabled)
        }
        if climaxModeEnabled != prefs.climaxPreviewEnabled {
            climaxModeEnabled = prefs.climaxPreviewEnabled
            engine.setClimaxModeEnabled(prefs.climaxPreviewEnabled)
        }

        if volNormChanged || nightLoudnessChanged || antiClipChanged {
            var nextEffect = audioEffectConfig
            nextEffect.volumeNormalizationEnabled = prefs.volumeNormalizationEnabled
            nextEffect.equalLoudnessCompensation = prefs.nightLoudnessCompensationEnabled
            nextEffect.antiClippingEnabled = prefs.antiClipEnabled
            updateAudioEffectConfig(nextEffect)
            if volNormChanged {
                carSessionCoordinator.notifyUserManuallyChangedVolumeNormalization(prefs.volumeNormalizationEnabled)
            }
        }

        if focusChanged {
            audioSessionController.configurePlaybackSession(focusMode: prefs.audioFocusMode)
        }

        syncAvrcpLyricIfNeeded(force: true)
    }

    public func applyLyricPreferences(_ prefs: LyricDisplayPreferences, notifySettings: Bool = false) {
        guard lyricPreferences != prefs else { return }
        lyricPreferences = prefs
        pipEngine.syncFromMainLyricPreferences(prefs)
        syncPipTrackMetadata()
        syncAvrcpLyricIfNeeded(force: true)
        if notifySettings {
            onLyricPreferencesUpdated?(prefs)
        }
    }

    public func refreshDownloadOptionsFromService() async {
        let snap = await downloadService.currentSnapshot()
        let cfg = snap.config
        downloadOptions = PlayerDownloadOptions(
            embedHdCover: cfg.embedHdCover,
            embedLyrics: cfg.embedLyrics,
            saveStandaloneLrcFile: cfg.saveStandaloneLrcFile,
            defaultDownloadQuality: cfg.defaultDownloadQuality,
            downloadDirectoryHint: cfg.downloadDirectoryPath.isEmpty ? "文件 / 微风音乐 / Downloads" : cfg.downloadDirectoryPath,
            lyricDirectoryHint: cfg.lyricDirectoryPath.isEmpty ? "文件 / 微风音乐 / Lyrics" : cfg.lyricDirectoryPath
        )
    }

    /// Synchronizes user's cloud "我喜欢" playlist tracks for O(1) heart state lookup & recommendation feeds.
    public func refreshCloudLikedSongsIndex() async {
        let acc = await kugouClient.sessionManager.currentAccountState()
        guard acc.auth == .ready else {
            likedPlaylistId = 0
            likedSongsByKey.removeAll()
            cachedLikedSongsList = []
            if let song = currentSong {
                isFavorite = song.isFavorite
            }
            onLikedSongsChanged?([])
            return
        }

        guard let playlists = try? await kugouClient.playlistsAndAssets.fetchUserPlaylists(),
              let likedPl = playlists.first(where: \.isLiked) else {
            return
        }
        likedPlaylistId = likedPl.resolveEffectiveListId()
        if let result = try? await kugouClient.playlistsAndAssets.fetchPlaylistSongsDetailed(playlist: likedPl) {
            var map: [String: Song] = [:]
            map.reserveCapacity(result.songs.count * 2)
            for s in result.songs {
                for key in Self.songMatchKeys(for: s) {
                    map[key] = s
                }
            }
            likedSongsByKey = map
            cachedLikedSongsList = result.songs
            if let current = currentSong {
                let fav = isSongFavorite(current)
                if fav != isFavorite {
                    isFavorite = fav
                    nowPlayingController.updateCommandFeedbackStates(isFavorite: fav, playMode: playMode)
                    syncWidgetSnapshot(forceReload: true)
                }
            }
            onLikedSongsChanged?(result.songs)
        }
    }

    // MARK: - Primary Playback & Queue Entrypoints

    public func play(
        song: Song,
        in contextQueue: [Song],
        sourceKey: String = "manual",
        queueTitle: String? = nil,
        isPersonalFm: Bool = false,
        startPositionMs: Int64 = 0,
        autoPlay: Bool = true
    ) {
        let sanitizedQueue = contextQueue.isEmpty ? [song.sanitized()] : contextQueue.map { $0.sanitized() }
        let targetIdx = sanitizedQueue.firstIndex(where: { Self.isSameSong($0, song) }) ?? 0
        playQueue(
            songs: sanitizedQueue,
            startIndex: targetIdx,
            sourceKey: sourceKey,
            queueTitle: queueTitle,
            isPersonalFm: isPersonalFm,
            startPositionMs: startPositionMs,
            autoPlay: autoPlay
        )
    }

    public func playQueue(
        songs: [Song],
        startIndex: Int = 0,
        sourceKey: String = "queue",
        queueTitle: String? = nil,
        isPersonalFm: Bool = false,
        startPositionMs: Int64 = 0,
        autoPlay: Bool = true
    ) {
        guard !songs.isEmpty else { return }

        // Settle previous track before switching
        settleActiveTrackIfNeeded(isNaturalComplete: false, isManualSkip: true)

        let sanitizedList = songs.map { $0.sanitized() }
        let safeIdx = min(max(startIndex, 0), sanitizedList.count - 1)
        let targetSong = sanitizedList[safeIdx]

        // Archive previous queue into recentQueues if distinct
        archiveCurrentQueueIfDistinct(nextSourceKey: sourceKey, nextIsPersonalFm: isPersonalFm)

        queue = sanitizedList
        currentIndex = safeIdx
        isPersonalFmQueue = isPersonalFm
        activeQueueSourceKey = sourceKey
        let newQueueId = sourceKey.isEmpty ? "q_\(Int64(Date().timeIntervalSince1970 * 1000))" : sourceKey
        activeQueueId = newQueueId
        upsertRecentQueue(
            id: newQueueId,
            title: queueTitle ?? Self.defaultQueueTitle(for: sourceKey, isPersonalFm: isPersonalFm, fallbackSong: targetSong),
            songs: sanitizedList,
            currentIndex: safeIdx,
            isPersonalFm: isPersonalFm,
            sourceKey: sourceKey
        )

        climaxUnlockedForCurrentSong = false
        accompanyModeEnabled = false
        autoSkippedSongIdsInChain.removeAll()
        lastManualSkipDirection = 1
        engine.resetConsecutiveSkipCounter()

        startLoadingTrack(
            song: targetSong,
            startPositionMs: startPositionMs,
            autoPlay: autoPlay,
            allowCrossfade: false
        )
        schedulePersistPlaybackState()
    }

    public func enqueueNext(_ songs: [Song]) {
        let valid = songs.map { $0.sanitized() }
        guard !valid.isEmpty else { return }

        if queue.isEmpty || currentSong == nil {
            playQueue(songs: valid, startIndex: 0, sourceKey: "enqueue_next", queueTitle: "下一首队列")
            return
        }

        var updated = queue
        var insertCursor = min(currentIndex + 1, updated.count)
        for song in valid {
            // Avoid duplicating next to active track unless currently playing
            if let existingIdx = updated.firstIndex(where: { Self.isSameSong($0, song) }), existingIdx != currentIndex {
                updated.remove(at: existingIdx)
                if existingIdx < currentIndex {
                    currentIndex = max(0, currentIndex - 1)
                }
                if existingIdx < insertCursor {
                    insertCursor = max(currentIndex + 1, insertCursor - 1)
                }
            }
            updated.insert(song, at: min(insertCursor, updated.count))
            insertCursor += 1
        }
        queue = updated
        syncActiveRecentQueueEntry()
        schedulePersistPlaybackState()
        prefetchNextTrackIfPossible()
        onToast?(valid.count == 1 ? "已添加到下一首播放" : "已将 \(valid.count) 首歌曲添加到下一首播放")
    }

    public func togglePlayPause() {
        guard let song = currentSong else {
            if !queue.isEmpty {
                playQueue(songs: queue, startIndex: 0, sourceKey: activeQueueSourceKey, isPersonalFm: isPersonalFmQueue)
            }
            return
        }

        if isPlaying {
            pause()
        } else {
            if engine.state.currentSong?.id == song.id && engine.state.formatInfo != nil {
                audioSessionController.configurePlaybackSession(focusMode: playbackPreferences.audioFocusMode)
                engine.play()
                beginPlayAccumulationClock()
            } else {
                // Restored track after cold launch: lazily resolve & start from saved position
                startLoadingTrack(
                    song: song,
                    startPositionMs: positionMs,
                    autoPlay: true,
                    allowCrossfade: false
                )
            }
        }
    }

    public func play() {
        if !isPlaying {
            togglePlayPause()
        }
    }

    public func pause() {
        pausePlayAccumulationClock()
        engine.pause()
        isPlaying = false
        ambientAndFocusCoordinator.onMusicPlayStateChanged(isPlaying: false)
        syncExternalNowPlayingAndLyrics(forceWidgetReload: true)
        schedulePersistPlaybackState()
    }

    public func playNext(isManualSkip: Bool = true, allowCrossfade: Bool = false) {
        playNextInternal(isManualSkip: isManualSkip, allowCrossfade: allowCrossfade, isAutoSkip: false)
    }

    private func playNextInternal(isManualSkip: Bool, allowCrossfade: Bool, isAutoSkip: Bool) {
        guard !queue.isEmpty else { return }

        if isManualSkip && !isAutoSkip {
            lastManualSkipDirection = 1
            autoSkippedSongIdsInChain.removeAll()
            engine.resetConsecutiveSkipCounter()
        }

        // Handle Repeat One on natural completion
        if !isManualSkip && !isAutoSkip && playMode == .repeatOne, let current = currentSong {
            activeTrackWasRepeated = true
            settleActiveTrackIfNeeded(isNaturalComplete: true, isManualSkip: false, isRepeat: true)
            startLoadingTrack(song: current, startPositionMs: 0, autoPlay: true, allowCrossfade: false)
            return
        }

        settleActiveTrackIfNeeded(isNaturalComplete: !isManualSkip && !isAutoSkip, isManualSkip: isManualSkip)

        // Personal FM auto-refill check when advancing near tail
        if isPersonalFmQueue && (queue.count - 1 - currentIndex) <= 2 {
            triggerPersonalFmRefillIfNeeded()
        }

        let nextIdx = resolveNextTrackIndex(skippingAlreadyFailed: isAutoSkip)
        guard queue.indices.contains(nextIdx) else { return }

        let previousSongId = currentSong?.id
        let wasPlayingBeforeSkip = isPlaying
        currentIndex = nextIdx
        let nextSong = queue[nextIdx]
        climaxUnlockedForCurrentSong = false
        accompanyModeEnabled = false
        syncActiveRecentQueueEntry()

        let useManualCrossfade = isManualSkip && !isAutoSkip && CrossfadePolicy.shouldTriggerManualSkipCrossfade(
            manualSkipEnabled: playbackPreferences.manualSkipCrossfadeEnabled,
            isPrimaryActivelyPlaying: wasPlayingBeforeSkip,
            currentSongKey: previousSongId,
            targetSongKey: nextSong.id,
            startPositionMs: 0,
            climaxModeEnabled: climaxModeEnabled,
            usbDirectActive: usbDirectState.isDirectActive
        )
        let shouldAllowCrossfade = allowCrossfade || useManualCrossfade
        let durationOverrideMs: Int64? = useManualCrossfade ? CrossfadePolicy.manualSkipCrossfadeMs : nil

        startLoadingTrack(
            song: nextSong,
            startPositionMs: 0,
            autoPlay: true,
            allowCrossfade: shouldAllowCrossfade,
            crossfadeDurationOverrideMs: durationOverrideMs
        )
        schedulePersistPlaybackState()
    }

    public func playPrevious() {
        playPreviousInternal(isAutoSkip: false)
    }

    private func playPreviousInternal(isAutoSkip: Bool) {
        guard !queue.isEmpty else { return }

        // If > 4s into track and not forced skip, rewind to start like Apple Music when queue has 1 track
        if queue.count == 1 {
            seek(toMs: 0)
            return
        }

        if !isAutoSkip {
            lastManualSkipDirection = -1
            autoSkippedSongIdsInChain.removeAll()
            engine.resetConsecutiveSkipCounter()
        }

        settleActiveTrackIfNeeded(isNaturalComplete: false, isManualSkip: !isAutoSkip)

        let prevIdx = resolvePreviousTrackIndex(skippingAlreadyFailed: isAutoSkip)
        guard queue.indices.contains(prevIdx) else { return }

        let previousSongId = currentSong?.id
        let wasPlayingBeforeSkip = isPlaying
        currentIndex = prevIdx
        let prevSong = queue[prevIdx]
        climaxUnlockedForCurrentSong = false
        accompanyModeEnabled = false
        syncActiveRecentQueueEntry()

        let useManualCrossfade = !isAutoSkip && CrossfadePolicy.shouldTriggerManualSkipCrossfade(
            manualSkipEnabled: playbackPreferences.manualSkipCrossfadeEnabled,
            isPrimaryActivelyPlaying: wasPlayingBeforeSkip,
            currentSongKey: previousSongId,
            targetSongKey: prevSong.id,
            startPositionMs: 0,
            climaxModeEnabled: climaxModeEnabled,
            usbDirectActive: usbDirectState.isDirectActive
        )

        startLoadingTrack(
            song: prevSong,
            startPositionMs: 0,
            autoPlay: true,
            allowCrossfade: useManualCrossfade,
            crossfadeDurationOverrideMs: useManualCrossfade ? CrossfadePolicy.manualSkipCrossfadeMs : nil
        )
        schedulePersistPlaybackState()
    }

    public func seek(toMs targetMs: Int64) {
        let clamped = min(max(0, targetMs), max(durationMs, 0))
        positionMs = clamped
        updateActiveLyricIndex(forPositionMs: clamped, forceExternalPush: true)
        Task { [weak self] in
            guard let self else { return }
            await self.engine.seek(toMs: clamped)
            self.syncExternalNowPlayingAndLyrics(forceWidgetReload: false)
        }
    }

    public func seekToLyricLine(_ lineIndex: Int) {
        guard lyricData.lines.indices.contains(lineIndex) else { return }
        let lineStart = lyricData.lines[lineIndex].startTimeMs
        let targetMs = max(0, lineStart - effectiveLyricOffsetMs)
        seek(toMs: targetMs)
    }

    public func cyclePlayMode() {
        playMode = playMode.next()
        engine.setRepeatOneMode(playMode == .repeatOne)
        nowPlayingController.updateCommandFeedbackStates(isFavorite: isFavorite, playMode: playMode)
        syncWidgetSnapshot(forceReload: true)
        schedulePersistPlaybackState()
        onToast?("播放模式：\(playMode.label)")
    }

    public func toggleShuffleMode() {
        playMode = (playMode == .shuffle) ? .repeatAll : .shuffle
        engine.setRepeatOneMode(playMode == .repeatOne)
        nowPlayingController.updateCommandFeedbackStates(isFavorite: isFavorite, playMode: playMode)
        syncWidgetSnapshot(forceReload: true)
        schedulePersistPlaybackState()
    }

    public func playQueueSong(_ song: Song) {
        guard let idx = queue.firstIndex(where: { Self.isSameSong($0, song) }) else { return }
        if idx == currentIndex && currentSong != nil {
            if !isPlaying { togglePlayPause() }
            return
        }
        let previousSongId = currentSong?.id
        let wasPlayingBeforeTap = isPlaying
        settleActiveTrackIfNeeded(isNaturalComplete: false, isManualSkip: true)
        currentIndex = idx
        let targetSong = queue[idx]
        climaxUnlockedForCurrentSong = false
        accompanyModeEnabled = false
        autoSkippedSongIdsInChain.removeAll()
        lastManualSkipDirection = 1
        engine.resetConsecutiveSkipCounter()
        syncActiveRecentQueueEntry()
        let useManualCrossfade = CrossfadePolicy.shouldTriggerManualSkipCrossfade(
            manualSkipEnabled: playbackPreferences.manualSkipCrossfadeEnabled,
            isPrimaryActivelyPlaying: wasPlayingBeforeTap,
            currentSongKey: previousSongId,
            targetSongKey: targetSong.id,
            startPositionMs: 0,
            climaxModeEnabled: climaxModeEnabled,
            usbDirectActive: usbDirectState.isDirectActive
        )
        startLoadingTrack(
            song: targetSong,
            startPositionMs: 0,
            autoPlay: true,
            allowCrossfade: useManualCrossfade,
            crossfadeDurationOverrideMs: useManualCrossfade ? CrossfadePolicy.manualSkipCrossfadeMs : nil
        )
        schedulePersistPlaybackState()
    }

    public func removeFromQueue(_ song: Song) {
        guard let idx = queue.firstIndex(where: { Self.isSameSong($0, song) }) else { return }
        let removingActive = (idx == currentIndex)
        queue.remove(at: idx)

        if queue.isEmpty {
            clearQueue()
            return
        }

        if removingActive {
            settleActiveTrackIfNeeded(isNaturalComplete: false, isManualSkip: true)
            let nextIdx = min(idx, queue.count - 1)
            currentIndex = nextIdx
            startLoadingTrack(song: queue[nextIdx], startPositionMs: 0, autoPlay: isPlaying, allowCrossfade: false)
        } else if idx < currentIndex {
            currentIndex = max(0, currentIndex - 1)
        }
        syncActiveRecentQueueEntry()
        schedulePersistPlaybackState()
    }

    public func clearQueue() {
        settleActiveTrackIfNeeded(isNaturalComplete: false, isManualSkip: false)
        loadGeneration &+= 1
        activeLoadTask?.cancel()
        activeLoadTask = nil
        lyricFetchTask?.cancel()
        lyricFetchTask = nil
        metadataTask?.cancel()
        metadataTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil

        releaseActiveSecurityScope()
        engine.stop()
        queue = []
        currentIndex = 0
        currentSong = nil
        isPlaying = false
        isBuffering = false
        positionMs = 0
        durationMs = 0
        bufferedPositionMs = 0
        lyricData = .empty
        currentLyricIndex = -1
        commentCount = 0
        songDetail = nil
        isFavorite = false
        isPersonalFmQueue = false
        accompanyModeEnabled = false

        ambientAndFocusCoordinator.onMusicPlayStateChanged(isPlaying: false)
        nowPlayingController.updateNowPlaying(song: nil, isPlaying: false, positionMs: 0, durationMs: 0)
        pipEngine.updatePlaybackState(isPlaying: false, positionMs: 0, durationMs: 0)
        liveActivityManager.endAllActivitiesImmediately()
        BreezeAppGroupBridge.shared.clearWidgetCover(slot: .primary)
        cachedWidgetPrimaryCoverRelPath = ""
        lastSyncedWidgetCoverSongId = ""
        syncWidgetSnapshot(forceReload: true)
        onCurrentSongChanged?(nil)
        schedulePersistPlaybackState()
    }

    public func moveQueueItem(fromIndex: Int, toIndex: Int) {
        guard queue.indices.contains(fromIndex),
              queue.indices.contains(toIndex),
              fromIndex != toIndex else {
            return
        }
        let activeSong = currentSong
        let moved = queue.remove(at: fromIndex)
        queue.insert(moved, at: toIndex)
        if let activeSong, let newIdx = queue.firstIndex(where: { Self.isSameSong($0, activeSong) }) {
            currentIndex = newIdx
        }
        syncActiveRecentQueueEntry()
        schedulePersistPlaybackState()
    }

    public func switchRecentQueue(id: String) {
        guard let target = recentQueues.first(where: { $0.id == id }), !target.songs.isEmpty else { return }
        playQueue(
            songs: target.songs,
            startIndex: min(max(target.currentIndex, 0), target.songs.count - 1),
            sourceKey: target.sourceKey.isEmpty ? target.id : target.sourceKey,
            queueTitle: target.title,
            isPersonalFm: target.isPersonalFm,
            startPositionMs: 0,
            autoPlay: true
        )
    }

    public func deleteRecentQueue(id: String) {
        recentQueues.removeAll { $0.id == id }
        schedulePersistPlaybackState()
    }

    // MARK: - Quality, Speed/Pitch, Climax, Accompany, Favorite & Audio Effects

    public func selectQuality(_ quality: AudioQuality) {
        preferredQuality = quality
        guard let song = currentSong, !song.isLocalSong else { return }
        let resumeMs = positionMs
        let wasPlaying = isPlaying
        startLoadingTrack(
            song: song,
            startPositionMs: resumeMs,
            autoPlay: wasPlaying,
            allowCrossfade: false,
            bypassUrlCache: true
        )
        onToast?("正在切换至 \(quality.label)")
        schedulePersistPlaybackState()
    }

    public func setPlaybackSpeed(_ speed: Float) {
        let clamped = min(max(speed, 0.5), 2.0)
        playbackSpeed = clamped
        engine.setPlaybackSpeed(clamped)
        if linkPitchToSpeed {
            let linkedSt = Float(12.0 * log2(Double(clamped)))
            pitchSemitones = min(max(linkedSt, -12.0), 12.0)
            engine.setPitchSemitones(pitchSemitones)
        }
        pipEngine.updatePlaybackState(isPlaying: isPlaying, positionMs: positionMs, durationMs: durationMs, playbackSpeed: playbackSpeed)
        nowPlayingController.updateNowPlaying(song: currentSong, isPlaying: isPlaying, positionMs: positionMs, durationMs: durationMs, playbackRate: playbackSpeed)
        onPlaybackControlStateUpdated?(playbackSpeed, pitchSemitones, linkPitchToSpeed, sleepTimer)
        schedulePersistPlaybackState()
    }

    public func setPitchSemitones(_ semitones: Float) {
        let clamped = min(max(semitones, -12.0), 12.0)
        pitchSemitones = clamped
        engine.setPitchSemitones(clamped)
        onPlaybackControlStateUpdated?(playbackSpeed, pitchSemitones, linkPitchToSpeed, sleepTimer)
        schedulePersistPlaybackState()
    }

    public func setLinkPitchToSpeed(_ linked: Bool) {
        linkPitchToSpeed = linked
        if linked {
            let linkedSt = Float(12.0 * log2(Double(max(0.5, playbackSpeed))))
            pitchSemitones = min(max(linkedSt, -12.0), 12.0)
            engine.setPitchSemitones(pitchSemitones)
        }
        onPlaybackControlStateUpdated?(playbackSpeed, pitchSemitones, linkPitchToSpeed, sleepTimer)
        schedulePersistPlaybackState()
    }

    public func resetSpeedAndPitch() {
        playbackSpeed = 1.0
        pitchSemitones = 0.0
        linkPitchToSpeed = false
        engine.setPlaybackSpeed(1.0)
        engine.setPitchSemitones(0.0)
        pipEngine.updatePlaybackState(isPlaying: isPlaying, positionMs: positionMs, durationMs: durationMs, playbackSpeed: 1.0)
        nowPlayingController.updateNowPlaying(song: currentSong, isPlaying: isPlaying, positionMs: positionMs, durationMs: durationMs, playbackRate: 1.0)
        onPlaybackControlStateUpdated?(playbackSpeed, pitchSemitones, linkPitchToSpeed, sleepTimer)
        schedulePersistPlaybackState()
    }

    public func toggleClimaxMode() {
        climaxModeEnabled.toggle()
        climaxUnlockedForCurrentSong = false
        engine.setClimaxModeEnabled(climaxModeEnabled)
        if climaxModeEnabled, let song = currentSong {
            seek(toMs: song.effectiveClimaxStartMs)
            onToast?("已开启副歌高潮速刷模式")
        } else {
            onToast?("已关闭副歌速刷，恢复完整播放")
        }
        schedulePersistPlaybackState()
    }

    public func unlockFullTrackForCurrentClimax() {
        climaxUnlockedForCurrentSong = true
        engine.setClimaxModeEnabled(false)
        onToast?("本首已解锁完整播放")
    }

    public func toggleAccompanyMode() {
        guard let song = currentSong else { return }
        guard !song.isLocalSong else {
            onToast?("本地音频文件不支持云端伴奏切换")
            return
        }
        accompanyModeEnabled.toggle()
        let resumeMs = positionMs
        let wasPlaying = isPlaying
        startLoadingTrack(
            song: song,
            startPositionMs: resumeMs,
            autoPlay: wasPlaying,
            allowCrossfade: false,
            bypassUrlCache: false
        )
        onToast?(accompanyModeEnabled ? "正在切换至 KTV 伴奏通道" : "已切回原唱人声")
    }

    public func toggleFavoriteCurrentSong() {
        guard let song = currentSong else { return }
        toggleFavorite(song: song)
    }

    public func toggleFavorite(song: Song) {
        guard !song.isLocalSong else {
            onToast?("本地音频请通过「添加到歌单」收藏至纯本地歌单")
            return
        }

        let currentlyFav = isSongFavorite(song)
        let nextFav = !currentlyFav

        // Capture server-assigned playlist fileId BEFORE optimistic removal from `likedSongsByKey`
        var existingCloudFileId = song.fileId
        if existingCloudFileId <= 0 {
            for key in Self.songMatchKeys(for: song) {
                if let matched = likedSongsByKey[key], matched.fileId > 0 {
                    existingCloudFileId = matched.fileId
                    break
                }
            }
        }

        // Optimistic update
        var updatedSong = song
        updatedSong.isFavorite = nextFav
        if nextFav {
            for key in Self.songMatchKeys(for: song) {
                likedSongsByKey[key] = updatedSong
            }
            if !cachedLikedSongsList.contains(where: { Self.isSameSong($0, song) }) {
                cachedLikedSongsList.insert(updatedSong, at: 0)
            }
        } else {
            for key in Self.songMatchKeys(for: song) {
                likedSongsByKey.removeValue(forKey: key)
            }
            cachedLikedSongsList.removeAll { Self.isSameSong($0, song) }
        }

        if Self.isSameSong(currentSong, song) {
            isFavorite = nextFav
            currentSong?.isFavorite = nextFav
            nowPlayingController.updateCommandFeedbackStates(isFavorite: nextFav, playMode: playMode)
            syncExternalNowPlayingAndLyrics(forceWidgetReload: true)
        }
        onLikedSongsChanged?(cachedLikedSongsList)
        onToast?(nextFav ? "已添加到「我喜欢」" : "已从「我喜欢」移除")

        // Sync recommendation feedback bridge & Kugou cloud "我喜欢" playlist
        let fromFm = isPersonalFmQueue && Self.isSameSong(currentSong, song)
        Task { [weak self] in
            guard let self else { return }
            let acc = await self.kugouClient.sessionManager.currentAccountState()
            await self.recommendationCoordinator.feedbackBridge.onFavoriteToggled(
                song: song,
                isLikedNow: nextFav,
                isFromPersonalFm: fromFm,
                userId: acc.currentId
            )

            guard acc.auth == .ready else { return }
            var targetListId = self.likedPlaylistId
            if targetListId <= 0,
               let playlists = try? await self.kugouClient.playlistsAndAssets.fetchUserPlaylists(),
               let liked = playlists.first(where: \.isLiked) {
                targetListId = liked.resolveEffectiveListId()
                self.likedPlaylistId = targetListId
            }
            guard targetListId > 0 else { return }

            if nextFav {
                if let addResult = try? await self.kugouClient.playlistsAndAssets.addSongToPlaylistDetailed(listId: targetListId, song: song),
                   addResult.success {
                    if addResult.fileId > 0 {
                        var patched = updatedSong
                        patched.fileId = addResult.fileId
                        for key in Self.songMatchKeys(for: song) {
                            self.likedSongsByKey[key] = patched
                        }
                        if let listIdx = self.cachedLikedSongsList.firstIndex(where: { Self.isSameSong($0, song) }) {
                            self.cachedLikedSongsList[listIdx].fileId = addResult.fileId
                        }
                        if let cur = self.currentSong, Self.isSameSong(cur, song) {
                            self.currentSong?.fileId = addResult.fileId
                        }
                    } else {
                        await self.refreshCloudLikedSongsIndex()
                    }
                }
            } else {
                var targetSong = song
                if targetSong.fileId <= 0 && existingCloudFileId > 0 {
                    targetSong.fileId = existingCloudFileId
                }
                _ = try? await self.kugouClient.playlistsAndAssets.removeSongFromPlaylist(
                    listId: targetListId,
                    song: targetSong
                )
            }
        }
    }

    public func updateAudioEffectConfig(_ config: AudioEffectConfig) {
        let volNormChanged = audioEffectConfig.volumeNormalizationEnabled != config.volumeNormalizationEnabled
        var normalized = config
        if !normalized.isEnabled || normalized.activeSourceType != .officialOnline {
            if !normalized.activeIrsLoadedEffectId.isEmpty {
                normalized.activeIrsLoadedEffectId = ""
            }
            engine.clearImpulseResponse()
        }
        audioEffectConfig = normalized
        engine.updateAudioEffectConfig(normalized)
        if volNormChanged {
            carSessionCoordinator.notifyUserManuallyChangedVolumeNormalization(normalized.volumeNormalizationEnabled)
        }
        schedulePersistEffectConfig()
    }

    // MARK: - Official Online Sound Effects (.irs / .wav / .vpf) & USB DAC Direct Controls

    public func loadOfficialCommunityEffects(sort: Int = 3, loadMore: Bool = false) {
        guard permissionCenter.isNetworkAccessEnabled else {
            officialEffectCatalog.errorMessage = "当前处于离线模式，请在权限中心开启网络访问"
            return
        }
        if officialEffectCatalog.communityLoading { return }
        let sortChanged = (officialEffectCatalog.communitySort != sort)
        let targetPage = (loadMore && !sortChanged) ? (officialEffectCatalog.communityPage + 1) : 1
        officialEffectCatalog.communitySort = sort
        officialEffectCatalog.communityLoading = true
        officialEffectCatalog.errorMessage = nil

        let repo = kugouClient.officialEffects
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.officialEffectCatalog.communityLoading = false }
            do {
                let (total, items) = try await repo.fetchCommunitySoundEffects(page: targetPage, pageSize: 30, sort: sort)
                if targetPage == 1 || sortChanged {
                    self.officialEffectCatalog.communityItems = items
                } else {
                    let existing = Set(self.officialEffectCatalog.communityItems.map(\.effectId))
                    self.officialEffectCatalog.communityItems.append(contentsOf: items.filter { !existing.contains($0.effectId) })
                }
                self.officialEffectCatalog.communityTotal = max(total, self.officialEffectCatalog.communityItems.count)
                self.officialEffectCatalog.communityPage = targetPage
            } catch {
                self.officialEffectCatalog.errorMessage = error.localizedDescription
            }
        }
    }

    public func loadOfficialEarphoneCatalog(forceRefresh: Bool = false) {
        guard permissionCenter.isNetworkAccessEnabled else {
            officialEffectCatalog.errorMessage = "当前处于离线模式，请在权限中心开启网络访问"
            return
        }
        if officialEffectCatalog.earphoneLoading { return }
        if !forceRefresh && (!officialEffectCatalog.hotEarphoneEffects.isEmpty || !officialEffectCatalog.earphoneBrands.isEmpty) {
            return
        }
        officialEffectCatalog.earphoneLoading = true
        officialEffectCatalog.errorMessage = nil

        let repo = kugouClient.officialEffects
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.officialEffectCatalog.earphoneLoading = false }
            async let commonTask: OfficialSoundEffectItem? = try? await repo.fetchCommonEarphoneEffect()
            async let hotTask: [OfficialSoundEffectItem] = (try? await repo.fetchHotOfficialEarphoneEffects(limit: 32)) ?? []
            async let brandsTask: [OfficialEarphoneBrand] = (try? await repo.fetchHotEarphoneBrands(limit: 24)) ?? []
            let (commonItem, hotItems, brands) = await (commonTask, hotTask, brandsTask)
            self.officialEffectCatalog.commonEarphoneEffect = commonItem
            self.officialEffectCatalog.hotEarphoneEffects = hotItems
            self.officialEffectCatalog.earphoneBrands = brands
        }
    }

    public func selectOfficialEarphoneBrand(_ brand: OfficialEarphoneBrand) {
        if officialEffectCatalog.selectedEarphoneBrandId == brand.brandId && !officialEffectCatalog.brandModels.isEmpty {
            return
        }
        officialEffectCatalog.selectedEarphoneBrandId = brand.brandId
        officialEffectCatalog.brandModels = []
        officialEffectCatalog.brandModelsLoading = true

        let repo = kugouClient.officialEffects
        let brandId = brand.brandId
        let brandName = brand.brandName
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.officialEffectCatalog.selectedEarphoneBrandId == brandId {
                    self.officialEffectCatalog.brandModelsLoading = false
                }
            }
            let models = (try? await repo.fetchEarphoneBrandModels(brandId: brandId, brandName: brandName, page: 1, pageSize: 100)) ?? []
            guard self.officialEffectCatalog.selectedEarphoneBrandId == brandId else { return }
            self.officialEffectCatalog.brandModels = models
        }
    }

    public func applyOfficialSoundEffect(_ item: OfficialSoundEffectItem) {
        officialEffectApplyTask?.cancel()
        officialEffectCatalog.applyingEffectId = item.effectId
        let assetStore = officialEffectAssetStore

        officialEffectApplyTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let loaded = await assetStore.loadOfficialAsset(
                effectId: item.effectId,
                irsUrls: item.irsUrls,
                vpfUrls: item.vpfUrls
            )
            guard !Task.isCancelled else { return }
            self.officialEffectCatalog.applyingEffectId = nil

            guard let loaded, loaded.hasPlayablePayload else {
                self.onToast?("未能加载「\(item.name)」官方声学文件，请稍后重试")
                return
            }

            if let ir = loaded.impulseResponse {
                let installed = self.engine.setImpulseResponse(ir)
                guard installed else {
                    self.onToast?("卷积脉冲响应预计算失败，请尝试其他音效")
                    return
                }
                var next = self.audioEffectConfig
                next.isEnabled = true
                next.isAbBypassActive = false
                next.activeSourceType = .officialOnline
                next.activeOfficialEffect = item
                next.activeCustomEffectId = nil
                next.activeIrsLoadedEffectId = item.effectId
                next.isSoundFieldModified = false
                // Start from clean neutral EQ/soundfield baseline so the pure 513-bin UPOLS IR shines
                next.tenBandLevels = Array(repeating: 0, count: 10)
                next.tenBandQFactors = AudioEffectConfig.defaultTenBandQ
                next.tenBandCenterHz = AudioEffectConfig.defaultTenBandHz
                next.tenBandFilterTypes = AudioEffectConfig.defaultTenBandTypes
                next.bandLevels = [0, 0, 0, 0, 0]
                next.preampGainDb = 0
                next.highPassCutoffHz = 0
                next.lowPassCutoffHz = 20_000
                next = next.resettingSoundFieldToBaseline()
                self.audioEffectConfig = next
                self.engine.updateAudioEffectConfig(next)
                self.schedulePersistEffectConfig()
                self.onToast?("已启用 513-bin 卷积音效「\(item.name)」")
            } else if let vpf = loaded.vpfProfile {
                self.engine.clearImpulseResponse()
                var next = self.audioEffectConfig
                next.isEnabled = true
                next.isAbBypassActive = false
                next.activeSourceType = .officialOnline
                next.activeOfficialEffect = item
                next.activeCustomEffectId = nil
                next.activeIrsLoadedEffectId = ""
                next.isSoundFieldModified = false
                next.bassCutoffHz = vpf.bassCutoffHz
                next.bassBoostStrength = vpf.bassBoostStrength
                next.bassPunchStrength = 0
                next.vocalClarityStrength = vpf.vocalClarityStrength
                next.virtualizerStrength = vpf.virtualizerStrength
                next.soundstageDepthStrength = vpf.soundstageDepthStrength
                next.crossfeedStrength = 0
                next.trebleAirStrength = 0
                next.analogWarmthStrength = 0
                next.transientAttackStrength = 0
                next.surroundRotationSpeed = 0
                next.loudnessGainMb = 0
                next.tenBandLevels = vpf.tenBandLevelsMb.count == 10 ? vpf.tenBandLevelsMb : Array(repeating: 0, count: 10)
                next.tenBandQFactors = AudioEffectConfig.defaultTenBandQ
                next.tenBandCenterHz = AudioEffectConfig.defaultTenBandHz
                next.tenBandFilterTypes = AudioEffectConfig.defaultTenBandTypes
                next.bandLevels = AudioEffectConfig.compressTenToFiveBands(next.tenBandLevels)
                next.reverbMode = vpf.reverbMode
                next.reverbWetMix = vpf.reverbWetMix
                next.preampGainDb = vpf.preampGainDb
                next.highPassCutoffHz = 0
                next.lowPassCutoffHz = 20_000
                self.audioEffectConfig = next
                self.engine.updateAudioEffectConfig(next)
                self.schedulePersistEffectConfig()
                self.onToast?("已启用官方校准音效「\(item.name)」")
            }
        }
    }

    public func toggleFavoriteOfficialEffect(_ item: OfficialSoundEffectItem) {
        var next = audioEffectConfig
        if let idx = next.favoriteOfficialEffects.firstIndex(where: { $0.effectId == item.effectId }) {
            next.favoriteOfficialEffects.remove(at: idx)
            onToast?("已取消收藏「\(item.name)」")
        } else {
            next.favoriteOfficialEffects.insert(item, at: 0)
            if next.favoriteOfficialEffects.count > AudioEffectConfig.maxFavoriteOfficialEffects {
                next.favoriteOfficialEffects = Array(next.favoriteOfficialEffects.prefix(AudioEffectConfig.maxFavoriteOfficialEffects))
            }
            onToast?("已收藏官方音效「\(item.name)」")
        }
        audioEffectConfig = next
        schedulePersistEffectConfig()
    }

    public func setUsbDirectEnabled(_ enabled: Bool) {
        usbDirectManager.setPreferenceEnabled(enabled)
        if playbackPreferences.usbDirectAudioEnabled != enabled {
            playbackPreferences.usbDirectAudioEnabled = enabled
            onPlaybackPreferencesUpdated?(playbackPreferences)
        }
    }

    public func refreshUsbDirectDevices() {
        usbDirectManager.refreshFromSession()
    }

    private func rehydrateSavedOfficialEffectIfNeeded() {
        guard audioEffectConfig.isEnabled,
              audioEffectConfig.activeSourceType == .officialOnline,
              let official = audioEffectConfig.activeOfficialEffect,
              !official.irsUrls.isEmpty else {
            return
        }
        let assetStore = officialEffectAssetStore
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let loaded = await assetStore.loadOfficialAsset(
                effectId: official.effectId,
                irsUrls: official.irsUrls,
                vpfUrls: official.vpfUrls
            ), let ir = loaded.impulseResponse {
                guard self.audioEffectConfig.activeSourceType == .officialOnline,
                      self.audioEffectConfig.activeOfficialEffect?.effectId == official.effectId else {
                    return
                }
                _ = self.engine.setImpulseResponse(ir)
                self.audioEffectConfig.activeIrsLoadedEffectId = official.effectId
                self.engine.updateAudioEffectConfig(self.audioEffectConfig)
            }
        }
    }

    public func updateAmbientMixerState(_ state: AmbientMixerState) {
        ambientAndFocusCoordinator.setSyncWithMusic(state.syncWithMusic)
        for ch in AmbientSoundChannel.allCases {
            ambientAndFocusCoordinator.setChannelLevel(ch, level: state.level(for: ch))
        }
        ambientAndFocusCoordinator.setAmbientMasterEnabled(state.masterEnabled)
        ambientMixerState = ambientAndFocusCoordinator.ambientState
        focusPodState = ambientAndFocusCoordinator.focusState
    }

    public func togglePipFloatingLyric() {
        guard permissionCenter.isPipFloatingLyricEnabled else {
            onToast?("「画中画悬浮歌词」已在权限中心关闭，请前往设置开启")
            return
        }
        let nextEnabled = !pipEngine.preferences.enabled
        pipEngine.setEnabled(nextEnabled, startImmediatelyIfPlaying: nextEnabled && isPlaying)
        if nextEnabled {
            syncPipTrackMetadata()
            pipEngine.updatePlaybackState(isPlaying: isPlaying, positionMs: positionMs, durationMs: durationMs, playbackSpeed: playbackSpeed)
            onToast?("已开启画中画悬浮逐字歌词")
        } else {
            onToast?("已关闭画中画悬浮歌词")
        }
    }

    public func triggerDownload(song: Song, quality: AudioQuality, options: PlayerDownloadOptions) {
        guard permissionCenter.isMusicDownloadAndLyricSaveEnabled else {
            onToast?("请在「设置 → 权限与隐私中心」开启音乐下载与歌词保存")
            return
        }
        guard !song.isLocalSong else {
            onToast?("本地曲目已在设备中，无需重复下载")
            return
        }
        downloadOptions = options
        Task { [weak self] in
            guard let self else { return }
            await self.downloadService.updateConfig { cfg in
                cfg.embedHdCover = options.embedHdCover
                cfg.embedLyrics = options.embedLyrics
                cfg.saveStandaloneLrcFile = options.saveStandaloneLrcFile
                cfg.defaultDownloadQuality = quality
            }
            let result = await self.downloadService.enqueueDownload(song: song, quality: quality)
            switch result {
            case .enqueued:
                self.onToast?("已加入下载队列：《\(song.title)》（\(quality.shortBadge)）")
            case .duplicateActive:
                self.onToast?("《\(song.title)》正在下载队列中")
            case .permissionDenied(let reason):
                self.onToast?(reason)
            }
        }
    }

    /// Persists queue & position snapshot immediately (safe for transient `.inactive` transitions
    /// like Notification Center pull-down without prematurely locking `activeTrackSettled`).
    public func persistPlaybackStateOnly() {
        persistPlaybackStateImmediate()
    }

    public func flushPlaybackPersistenceAndSettlement() {
        persistPlaybackStateImmediate()
        if activeTrackAccumulatedMs >= 5_000 {
            settleActiveTrackIfNeeded(isNaturalComplete: false, isManualSkip: false)
        }
    }

    // MARK: - PlayerStageViewModelProtocol Conformance

    public var playerStageState: PlayerStageState {
        let syncExtras = PlayerLyricSyncExtras(
            pipFloatingLyricEnabled: pipEngine.preferences.enabled,
            pipPermissionAllowed: permissionCenter.isPipFloatingLyricEnabled,
            lockScreenAndAvrcpLyricEnabled: playbackPreferences.avrcpLockScreenLyricEnabled,
            isBluetoothOutputConnected: isBluetoothOutputConnected,
            isCarBluetoothCompensationActive: carState.isCarModeActive && carState.carBluetoothLyricEnabled
        )
        return PlayerStageState(
            currentSong: currentSong,
            queue: queue,
            currentIndex: currentIndex,
            recentQueues: recentQueues,
            activeQueueId: activeQueueId,
            isPlaying: isPlaying,
            isBuffering: isBuffering,
            positionMs: positionMs,
            durationMs: durationMs,
            bufferedPositionMs: bufferedPositionMs,
            playMode: playMode,
            currentQualityLabel: currentQualityLabel,
            preferredQuality: preferredQuality,
            playbackSpeed: playbackSpeed,
            pitchSemitones: pitchSemitones,
            linkPitchToSpeed: linkPitchToSpeed,
            isFavorite: isFavorite,
            commentCount: commentCount,
            songDetail: songDetail,
            climaxModeEnabled: climaxModeEnabled,
            climaxUnlockedForCurrentSong: climaxUnlockedForCurrentSong,
            accompanyModeEnabled: accompanyModeEnabled,
            sleepTimer: sleepTimer,
            lyricData: lyricData,
            currentLyricIndex: currentLyricIndex,
            lyricPreferences: lyricPreferences,
            lyricSyncExtras: syncExtras,
            coverStyle: themeManager.coverStyle,
            backgroundStyle: themeManager.playerBackgroundStyle,
            landscapeCoverStyle: themeManager.landscapeCoverStyle,
            landscapeBackgroundStyle: themeManager.landscapeBackgroundStyle,
            landscapeImmersiveBackgroundStyle: themeManager.landscapeImmersiveBackgroundStyle,
            dynamicCoverAccentEnabled: themeManager.dynamicCoverColorEnabled,
            audioEffectConfig: audioEffectConfig,
            ambientMixerState: ambientMixerState,
            focusPodState: focusPodState,
            isCarModeActive: carState.isCarModeActive,
            carCabinAcousticMode: carState.cabinAcousticMode,
            carState: carState,
            isMusicDownloadEnabled: permissionCenter.isMusicDownloadAndLyricSaveEnabled,
            isPhotoLibraryAddAllowed: permissionCenter.isPhotoLibraryAddEnabled,
            downloadOptions: downloadOptions,
            outputRouteLabel: outputRouteLabel,
            usbDirectState: usbDirectState,
            officialEffectCatalog: officialEffectCatalog
        )
    }

    public var playerStageActions: PlayerStageActions {
        PlayerStageActions(
            onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
            onPrevious: { [weak self] in self?.playPrevious() },
            onNext: { [weak self] in self?.playNext(isManualSkip: true) },
            onSeekToMs: { [weak self] ms in self?.seek(toMs: ms) },
            onSeekToLyricLine: { [weak self] idx in self?.seekToLyricLine(idx) },
            onCyclePlayMode: { [weak self] in self?.cyclePlayMode() },
            onPlayQueueSong: { [weak self] song in self?.playQueueSong(song) },
            onRemoveFromQueue: { [weak self] song in self?.removeFromQueue(song) },
            onClearQueue: { [weak self] in self?.clearQueue() },
            onMoveQueueItem: { [weak self] from, to in self?.moveQueueItem(fromIndex: from, toIndex: to) },
            onSwitchRecentQueue: { [weak self] id in self?.switchRecentQueue(id: id) },
            onDeleteRecentQueue: { [weak self] id in self?.deleteRecentQueue(id: id) },
            onSelectQuality: { [weak self] q in self?.selectQuality(q) },
            onSetPlaybackSpeed: { [weak self] s in self?.setPlaybackSpeed(s) },
            onSetPitchSemitones: { [weak self] st in self?.setPitchSemitones(st) },
            onSetLinkPitchToSpeed: { [weak self] linked in self?.setLinkPitchToSpeed(linked) },
            onResetSpeedAndPitch: { [weak self] in self?.resetSpeedAndPitch() },
            onSetSleepTimer: { [weak self] minutes, stopAfter in
                self?.engine.startSleepTimer(minutes: minutes, stopAfterCurrentSong: stopAfter)
                if minutes > 0 {
                    self?.onToast?("睡眠定时已开启：\(minutes) 分钟后停止")
                } else if stopAfter {
                    self?.onToast?("将在本首播完后自动停止")
                }
            },
            onSetSleepStopAfterCurrentSong: { [weak self] stopAfter in
                self?.engine.setSleepTimerStopAfterCurrentSong(stopAfter)
            },
            onCancelSleepTimer: { [weak self] in
                self?.engine.cancelSleepTimer()
                self?.onToast?("已取消睡眠定时")
            },
            onToggleClimaxMode: { [weak self] in self?.toggleClimaxMode() },
            onUnlockFullTrack: { [weak self] in self?.unlockFullTrackForCurrentClimax() },
            onToggleAccompanyMode: { [weak self] in self?.toggleAccompanyMode() },
            onToggleFavorite: { [weak self] in self?.toggleFavoriteCurrentSong() },
            onAddToPlaylist: { [weak self] song in self?.onAddToPlaylist?(song) },
            onOpenComments: { [weak self] song in self?.onOpenComments?(song) },
            onOpenArtist: { [weak self] song, name in self?.onOpenArtist?(song, name) },
            onOpenAlbum: { [weak self] song in self?.onOpenAlbum?(song) },
            onShareSong: { [weak self] song in self?.onShareSong?(song) },
            onOpenCarDrivingMode: { [weak self] in self?.onOpenCarDrivingMode?() },
            onSetManualCarModeActive: { [weak self] active in
                guard let self else { return }
                if active && !self.carSessionCoordinator.state.featureEnabled {
                    self.carSessionCoordinator.setFeatureEnabled(true)
                }
                self.carSessionCoordinator.setManualDrivingModeActive(active)
                self.carState = self.carSessionCoordinator.state
                self.syncAvrcpLyricIfNeeded(force: true)
            },
            onSelectCarCabinMode: { [weak self] mode in
                guard let self else { return }
                self.carSessionCoordinator.setCabinAcousticMode(mode)
                self.carState = self.carSessionCoordinator.state
            },
            onSetCarBluetoothLyricEnabled: { [weak self] enabled in
                guard let self else { return }
                self.carSessionCoordinator.setCarBluetoothLyricEnabled(enabled)
                self.carState = self.carSessionCoordinator.state
                self.syncAvrcpLyricIfNeeded(force: true)
            },
            onSetCarLyricOffsetMs: { [weak self] offsetMs in
                guard let self else { return }
                self.carSessionCoordinator.setCarLyricOffsetMs(offsetMs)
                self.carState = self.carSessionCoordinator.state
                self.syncAvrcpLyricIfNeeded(force: true)
            },
            onSetCarSmartNavDuckingEnabled: { [weak self] enabled in
                guard let self else { return }
                self.carSessionCoordinator.setSmartNavDuckingEnabled(enabled)
                self.carState = self.carSessionCoordinator.state
            },
            onDisconnectCarSessionTemporarily: { [weak self] in
                guard let self else { return }
                self.carSessionCoordinator.disconnectCurrentCarSessionTemporarily()
                self.carState = self.carSessionCoordinator.state
                self.syncAvrcpLyricIfNeeded(force: true)
                self.onToast?("已退出车载状态并还原日常音效")
            },
            onOpenCarSettings: { [weak self] in
                self?.onOpenCarSettings?()
            },
            onSelectCoverStyle: { [weak self] style in self?.themeManager.coverStyle = style },
            onSelectBackgroundStyle: { [weak self] style in self?.themeManager.playerBackgroundStyle = style },
            onSelectLandscapeCoverStyle: { [weak self] style in self?.themeManager.landscapeCoverStyle = style },
            onSelectLandscapeBackgroundStyle: { [weak self] style in self?.themeManager.landscapeBackgroundStyle = style },
            onSelectLandscapeImmersiveBackgroundStyle: { [weak self] style in self?.themeManager.landscapeImmersiveBackgroundStyle = style },
            onSetDynamicCoverAccentEnabled: { [weak self] on in self?.themeManager.dynamicCoverColorEnabled = on },
            onUpdateLyricPreferences: { [weak self] prefs in self?.applyLyricPreferences(prefs, notifySettings: true) },
            onTogglePipFloatingLyric: { [weak self] in self?.togglePipFloatingLyric() },
            onSetLockScreenAndAvrcpLyricEnabled: { [weak self] on in
                guard let self else { return }
                self.playbackPreferences.avrcpLockScreenLyricEnabled = on
                self.onPlaybackPreferencesUpdated?(self.playbackPreferences)
                self.syncAvrcpLyricIfNeeded(force: true)
            },
            onUpdateAudioEffectConfig: { [weak self] cfg in self?.updateAudioEffectConfig(cfg) },
            onLoadOfficialCommunityEffects: { [weak self] sort, loadMore in
                self?.loadOfficialCommunityEffects(sort: sort, loadMore: loadMore)
            },
            onLoadOfficialEarphoneCatalog: { [weak self] force in
                self?.loadOfficialEarphoneCatalog(forceRefresh: force)
            },
            onSelectOfficialEarphoneBrand: { [weak self] brand in
                self?.selectOfficialEarphoneBrand(brand)
            },
            onApplyOfficialSoundEffect: { [weak self] item in
                self?.applyOfficialSoundEffect(item)
            },
            onToggleFavoriteOfficialEffect: { [weak self] item in
                self?.toggleFavoriteOfficialEffect(item)
            },
            onSetUsbDirectEnabled: { [weak self] enabled in
                self?.setUsbDirectEnabled(enabled)
            },
            onRefreshUsbDirectDevices: { [weak self] in
                self?.refreshUsbDirectDevices()
            },
            onUpdateAmbientMixerState: { [weak self] st in self?.updateAmbientMixerState(st) },
            onApplyAmbientQuickScene: { [weak self] key in
                self?.ambientAndFocusCoordinator.applyQuickScene(key)
                self?.ambientMixerState = self?.ambientAndFocusCoordinator.ambientState ?? AmbientMixerState()
                self?.focusPodState = self?.ambientAndFocusCoordinator.focusState ?? FocusPodState()
            },
            onSelectFocusPreset: { [weak self] preset in
                self?.ambientAndFocusCoordinator.selectPreset(preset)
                self?.focusPodState = self?.ambientAndFocusCoordinator.focusState ?? FocusPodState()
            },
            onSetFocusAutoMixAmbient: { [weak self] on in
                self?.ambientAndFocusCoordinator.setAutoMixAmbient(on)
                self?.focusPodState = self?.ambientAndFocusCoordinator.focusState ?? FocusPodState()
            },
            onSetFocusAutoPlaySceneMusic: { [weak self] on in
                self?.ambientAndFocusCoordinator.setAutoPlaySceneMusic(on)
                self?.focusPodState = self?.ambientAndFocusCoordinator.focusState ?? FocusPodState()
            },
            onStartFocusPod: { [weak self] in
                self?.ambientAndFocusCoordinator.startFocusPod()
                self?.focusPodState = self?.ambientAndFocusCoordinator.focusState ?? FocusPodState()
            },
            onStopFocusPod: { [weak self] in
                self?.ambientAndFocusCoordinator.stopFocusPod()
                self?.focusPodState = self?.ambientAndFocusCoordinator.focusState ?? FocusPodState()
            },
            onDownloadSong: { [weak self] song, quality, options in
                self?.triggerDownload(song: song, quality: quality, options: options)
            },
            onUpdateDownloadOptions: { [weak self] options in
                guard let self else { return }
                self.downloadOptions = options
                Task {
                    await self.downloadService.updateConfig { cfg in
                        cfg.embedHdCover = options.embedHdCover
                        cfg.embedLyrics = options.embedLyrics
                        cfg.saveStandaloneLrcFile = options.saveStandaloneLrcFile
                        cfg.defaultDownloadQuality = options.defaultDownloadQuality
                    }
                }
            },
            onToast: { [weak self] msg in self?.onToast?(msg) },
            livePositionMsProvider: { [weak self] in
                self?.engine.state.positionMs ?? self?.positionMs ?? 0
            },
            rhythmEnergyProvider: { [weak self] in
                self?.sampleRhythmEnergySnapshot() ?? .idle
            }
        )
    }

    // MARK: - Car Driving Mode Stage Bindings (`CarDrivingModeView`)

    public func makeCarDrivingStageState(quickPlaylists: [Playlist]) -> CarDrivingStageState {
        let activeLine = lyricData.lines.indices.contains(currentLyricIndex) ? lyricData.lines[currentLyricIndex] : nil
        let nextLine = lyricData.lines.indices.contains(currentLyricIndex + 1) ? lyricData.lines[currentLyricIndex + 1] : nil
        let secondaryText: String
        if let trans = activeLine?.translation?.trimmingCharacters(in: .whitespacesAndNewlines), !trans.isEmpty {
            secondaryText = trans
        } else {
            secondaryText = nextLine?.text ?? ""
        }
        return CarDrivingStageState(
            song: currentSong,
            isPlaying: isPlaying,
            isFavorite: isFavorite,
            playMode: playMode,
            positionMs: positionMs,
            durationMs: durationMs,
            currentLyric: activeLine?.text ?? "",
            secondaryLyric: secondaryText,
            coverAccentHex: currentCoverAccentHex,
            carState: carState,
            quickPlaylists: quickPlaylists
        )
    }

    public func makeCarDrivingStageActions(
        onSelectQuickSource: @escaping (CarQuickMusicSource) -> Void,
        onSelectPlaylist: @escaping (Playlist) -> Void,
        onExitDrivingMode: @escaping () -> Void
    ) -> CarDrivingStageActions {
        CarDrivingStageActions(
            onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
            onPreviousTrack: { [weak self] in self?.playPrevious() },
            onNextTrack: { [weak self] in self?.playNext(isManualSkip: true) },
            onToggleFavorite: { [weak self] in self?.toggleFavoriteCurrentSong() },
            onCyclePlayMode: { [weak self] in self?.cyclePlayMode() },
            onSelectCabinMode: { [weak self] mode in
                self?.carSessionCoordinator.setCabinAcousticMode(mode)
                self?.carState = self?.carSessionCoordinator.state ?? CarInterconnectState()
            },
            onToggleBluetoothLyric: { [weak self] enabled in
                self?.carSessionCoordinator.setCarBluetoothLyricEnabled(enabled)
                self?.carState = self?.carSessionCoordinator.state ?? CarInterconnectState()
                self?.syncAvrcpLyricIfNeeded(force: true)
            },
            onUpdateCarLyricOffsetMs: { [weak self] offsetMs in
                self?.carSessionCoordinator.setCarLyricOffsetMs(offsetMs)
                self?.carState = self?.carSessionCoordinator.state ?? CarInterconnectState()
                self?.syncAvrcpLyricIfNeeded(force: true)
            },
            onToggleSmartNavDucking: { [weak self] enabled in
                self?.carSessionCoordinator.setSmartNavDuckingEnabled(enabled)
                self?.carState = self?.carSessionCoordinator.state ?? CarInterconnectState()
            },
            onSelectQuickSource: onSelectQuickSource,
            onSelectPlaylist: onSelectPlaylist,
            onOpenCarSettings: onOpenCarSettings,
            onExitDrivingMode: { [weak self] in
                self?.carSessionCoordinator.setManualDrivingModeActive(false)
                self?.carState = self?.carSessionCoordinator.state ?? CarInterconnectState()
                onExitDrivingMode()
            }
        )
    }

    // MARK: - Single-Flight Source Resolution & Audio Loading Pipeline

    private func startLoadingTrack(
        song: Song,
        startPositionMs: Int64,
        autoPlay: Bool,
        allowCrossfade: Bool,
        bypassUrlCache: Bool = false,
        crossfadeDurationOverrideMs: Int64? = nil
    ) {
        loadGeneration &+= 1
        let myGen = loadGeneration
        activeLoadTask?.cancel()

        currentSong = song
        isBuffering = true
        positionMs = max(0, startPositionMs)
        durationMs = max(0, song.durationMs)
        bufferedPositionMs = 0
        isFavorite = isSongFavorite(song)
        currentQualityLabel = Self.resolveQualityBadge(for: song, actual: song.actualPlayQuality)
        commentCount = 0
        songDetail = nil

        beginTrackSettlementSession(song: song, isPersonalFm: isPersonalFmQueue)
        onCurrentSongChanged?(song)
        nowPlayingController.updateCommandFeedbackStates(isFavorite: isFavorite, playMode: playMode)
        nowPlayingController.updateNowPlaying(
            song: song,
            isPlaying: autoPlay,
            positionMs: positionMs,
            durationMs: durationMs,
            playbackRate: playbackSpeed
        )
        prewarmCoverAndPalette(for: song)
        loadLyricsForCurrentSong(song)
        loadSupplementalSongMetadata(song)
        syncWidgetSnapshot(forceReload: true, includeCoverUpdate: true)

        activeLoadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resolved = try await self.resolveAudioSource(
                    for: song,
                    bypassUrlCache: bypassUrlCache
                )
                guard !Task.isCancelled, self.loadGeneration == myGen else { return }

                var enrichedSong = song
                if let actualQuality = resolved.actualQuality {
                    enrichedSong.actualPlayQuality = actualQuality
                }
                if resolved.bitrateKbps > 0 {
                    enrichedSong.bitrateKbps = resolved.bitrateKbps
                }
                if resolved.fileSizeByte > 0 {
                    enrichedSong.fileSizeByte = resolved.fileSizeByte
                }
                if resolved.climaxStartMs > 0 {
                    enrichedSong.climaxStartMs = resolved.climaxStartMs
                    enrichedSong.climaxEndMs = resolved.climaxEndMs
                }
                enrichedSong.isFreePart = resolved.isFreePart
                self.currentSong = enrichedSong
                if self.queue.indices.contains(self.currentIndex),
                   Self.isSameSong(self.queue[self.currentIndex], enrichedSong) {
                    self.queue[self.currentIndex] = enrichedSong
                }
                self.currentQualityLabel = Self.resolveQualityBadge(for: enrichedSong, actual: resolved.actualQuality)

                if resolved.isFreePart {
                    self.onToast?("当前曲目为试听片段，登录概念版 VIP 可畅听完整无损")
                }

                self.audioSessionController.configurePlaybackSession(
                    focusMode: self.playbackPreferences.audioFocusMode
                )

                await self.engine.loadAndPlay(
                    song: enrichedSong,
                    source: resolved.audioSource,
                    startPositionMs: startPositionMs,
                    autoPlay: autoPlay,
                    allowCrossfade: allowCrossfade,
                    crossfadeDurationOverrideMs: crossfadeDurationOverrideMs
                )

                guard !Task.isCancelled, self.loadGeneration == myGen else { return }
                let nextUpcomingIdx = self.resolveNextTrackIndex(skippingAlreadyFailed: false)
                if self.queue.indices.contains(nextUpcomingIdx), nextUpcomingIdx != self.currentIndex {
                    self.engine.setNextTrackDurationHintMs(self.queue[nextUpcomingIdx].durationMs)
                } else {
                    self.engine.setNextTrackDurationHintMs(0)
                }
                self.autoSkippedSongIdsInChain.removeAll()
                if autoPlay && self.engine.state.isPlaying {
                    self.beginPlayAccumulationClock()
                    if !enrichedSong.isLocalSong && self.permissionCenter.isNetworkAccessEnabled {
                        let reporter = self.kugouClient.csccReporter
                        Task(priority: .utility) {
                            _ = await reporter.reportSongStart(song: enrichedSong)
                        }
                    }
                }
                self.prefetchNextTrackIfPossible()
            } catch is CancellationError {
                return
            } catch {
                guard self.loadGeneration == myGen else { return }
                // KTV accompaniment fallback: seamlessly revert to vocal track instead of skipping song
                if self.accompanyModeEnabled {
                    self.accompanyModeEnabled = false
                    self.onToast?("未找到伴奏轨，已自动切回原唱")
                    self.startLoadingTrack(
                        song: song,
                        startPositionMs: startPositionMs,
                        autoPlay: autoPlay,
                        allowCrossfade: false,
                        bypassUrlCache: false
                    )
                    return
                }
                self.isBuffering = false
                self.isPlaying = false
                let msg = error.localizedDescription
                let isUnavailable = BreezeAudioPlayerEngine.isCopyrightOrUnavailableError(
                    song: song,
                    error: error,
                    message: msg
                )
                let reachedCap = isUnavailable
                    ? self.engine.recordUnavailableSkipFailure()
                    : (self.engine.state.consecutiveUnavailableSkips >= BreezeAudioPlayerEngine.maxConsecutiveUnavailableSkips)
                self.handlePlaybackLoadFailure(
                    song: song,
                    message: msg,
                    isUnavailable: isUnavailable,
                    reachedSkipCap: reachedCap
                )
            }
        }
    }

    private struct PreparedAudioLoad {
        let audioSource: BreezeAudioSource
        let actualQuality: AudioQuality?
        let bitrateKbps: Int
        let fileSizeByte: Int64
        let climaxStartMs: Int64
        let climaxEndMs: Int64
        let isFreePart: Bool
    }

    private func resolveAudioSource(
        for song: Song,
        bypassUrlCache: Bool
    ) async throws -> PreparedAudioLoad {
        // 1. Local audio track (100% offline capable, handles Security-Scoped Bookmarks)
        if song.isLocalSong {
            let localTrack = await localMusicService.track(byId: song.localTrackId)
            if let localTrack,
               let resolved = await localMusicService.resolvePlayableURL(for: localTrack) {
                replaceActiveSecurityScope(with: resolved.scopedFolderURL)
                return PreparedAudioLoad(
                    audioSource: .localFile(url: resolved.url, securityScoped: false),
                    actualQuality: song.actualPlayQuality ?? song.highestQuality,
                    bitrateKbps: song.bitrateKbps,
                    fileSizeByte: song.fileSizeByte,
                    climaxStartMs: 0,
                    climaxEndMs: 0,
                    isFreePart: false
                )
            }

            if let directURL = URL(string: song.localUri), directURL.isFileURL,
               FileManager.default.fileExists(atPath: directURL.path) {
                releaseActiveSecurityScope()
                return PreparedAudioLoad(
                    audioSource: .localFile(url: directURL, securityScoped: false),
                    actualQuality: song.actualPlayQuality ?? song.highestQuality,
                    bitrateKbps: song.bitrateKbps,
                    fileSizeByte: song.fileSizeByte,
                    climaxStartMs: 0,
                    climaxEndMs: 0,
                    isFreePart: false
                )
            }
            let pathURL = URL(fileURLWithPath: song.localUri)
            if !song.localUri.isEmpty && FileManager.default.fileExists(atPath: pathURL.path) {
                releaseActiveSecurityScope()
                return PreparedAudioLoad(
                    audioSource: .localFile(url: pathURL, securityScoped: false),
                    actualQuality: song.actualPlayQuality ?? song.highestQuality,
                    bitrateKbps: song.bitrateKbps,
                    fileSizeByte: song.fileSizeByte,
                    climaxStartMs: 0,
                    climaxEndMs: 0,
                    isFreePart: false
                )
            }
            throw NSError(
                domain: "BreezeLocalPlayback",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "本地音频文件路径已失效，请重新扫描目录"]
            )
        }

        releaseActiveSecurityScope()

        // 2. Effective requested quality (apply cellular data saver cap when on cellular)
        let targetQuality = effectiveRequestedQuality(for: song)

        // 3. Offline cached file fast-path (works even when networkAccess permission is OFF)
        let candidateHash = song.hash(for: targetQuality).isEmpty ? song.hash : song.hash(for: targetQuality)
        if !candidateHash.isEmpty && !accompanyModeEnabled {
            let directCacheKey = StreamDiskCache.buildCacheKey(
                hash: candidateHash,
                qualityApiValue: targetQuality.apiValue,
                isFreePart: false
            )
            if let cachedURL = await streamCache.cachedFileURLIfComplete(key: directCacheKey) {
                return PreparedAudioLoad(
                    audioSource: .cachedFile(url: cachedURL, cacheKey: directCacheKey),
                    actualQuality: targetQuality,
                    bitrateKbps: song.bitrateKbps,
                    fileSizeByte: song.fileSizeByte,
                    climaxStartMs: song.climaxStartMs,
                    climaxEndMs: song.climaxEndMs,
                    isFreePart: false
                )
            }
        }

        guard permissionCenter.isNetworkAccessEnabled else {
            throw StreamDiskCacheError.networkPermissionDisabled
        }

        // 4. Cloud Disk 3-tier resolution vs Online Concept Edition resolution
        let resolved: ResolvedPlaybackSource
        if song.isCloudSong && !accompanyModeEnabled {
            resolved = try await kugouClient.cloudDisk.resolveUserCloudPlayback(
                song: song,
                preferredQuality: targetQuality,
                allowCatalogFallback: true
            )
        } else {
            resolved = try await kugouClient.playback.resolvePlayback(
                song: song,
                preferredQuality: targetQuality,
                useAccompaniment: accompanyModeEnabled,
                bypassCache: bypassUrlCache
            )
        }

        guard let streamURL = URL(string: resolved.url), !resolved.url.isEmpty else {
            throw NSError(
                domain: "BreezePlayback",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "暂未获取到播放链接"]
            )
        }

        let effectiveCacheKey: String
        if !resolved.cacheKey.isEmpty {
            effectiveCacheKey = resolved.cacheKey
        } else {
            let hashForKey = resolved.resolvedHash.isEmpty ? song.hash : resolved.resolvedHash
            effectiveCacheKey = StreamDiskCache.buildCacheKey(
                hash: hashForKey,
                qualityApiValue: resolved.actualQuality.apiValue,
                isFreePart: resolved.isFreePart
            )
        }

        if let completeURL = await streamCache.cachedFileURLIfComplete(key: effectiveCacheKey) {
            return PreparedAudioLoad(
                audioSource: .cachedFile(url: completeURL, cacheKey: effectiveCacheKey),
                actualQuality: resolved.actualQuality,
                bitrateKbps: resolved.bitrateKbps,
                fileSizeByte: resolved.fileSizeByte,
                climaxStartMs: resolved.climaxStartMs,
                climaxEndMs: resolved.climaxEndMs,
                isFreePart: resolved.isFreePart
            )
        }

        return PreparedAudioLoad(
            audioSource: .remoteStream(
                url: streamURL,
                cacheKey: effectiveCacheKey,
                headers: resolved.headers,
                mimeTypeHint: nil,
                expectedSizeBytes: resolved.fileSizeByte
            ),
            actualQuality: resolved.actualQuality,
            bitrateKbps: resolved.bitrateKbps,
            fileSizeByte: resolved.fileSizeByte,
            climaxStartMs: resolved.climaxStartMs,
            climaxEndMs: resolved.climaxEndMs,
            isFreePart: resolved.isFreePart
        )
    }

    private func effectiveRequestedQuality(for song: Song) -> AudioQuality {
        if song.isCloudSong {
            return song.actualPlayQuality ?? song.highestQuality
        }
        var target = preferredQuality
        if isOnCellularNetwork && playbackPreferences.cellularDataSaverEnabled {
            if target > playbackPreferences.cellularMaxQuality {
                target = playbackPreferences.cellularMaxQuality
            }
        }
        return target
    }

    private func prefetchNextTrackIfPossible() {
        prefetchTask?.cancel()
        // Never speculatively prefetch 3MB next-track audio over metered cellular networks
        guard permissionCenter.isNetworkAccessEnabled, !isOnCellularNetwork, queue.count > 1 else { return }
        let nextIdx = resolveNextTrackIndex()
        guard queue.indices.contains(nextIdx), nextIdx != currentIndex else { return }
        let upcoming = queue[nextIdx]
        guard !upcoming.isLocalSong, !upcoming.isCloudSong else { return }

        let targetQuality = effectiveRequestedQuality(for: upcoming)
        let client = kugouClient
        let cache = streamCache

        prefetchTask = Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            guard let resolved = try? await client.playback.resolvePlayback(
                song: upcoming,
                preferredQuality: targetQuality,
                useAccompaniment: false,
                bypassCache: false
            ),
            let url = URL(string: resolved.url),
            !resolved.url.isEmpty else {
                return
            }
            let key = resolved.cacheKey.isEmpty
                ? StreamDiskCache.buildCacheKey(
                    hash: resolved.resolvedHash.isEmpty ? upcoming.hash : resolved.resolvedHash,
                    qualityApiValue: resolved.actualQuality.apiValue,
                    isFreePart: resolved.isFreePart
                )
                : resolved.cacheKey
            _ = await cache.prefetchNext(url: url, cacheKey: key, headers: resolved.headers)
        }
    }

    // MARK: - 5-Tier Local Lyric + Dual-Channel Online KRC/LRC Pipeline

    private func loadLyricsForCurrentSong(_ song: Song) {
        lyricFetchTask?.cancel()
        lyricData = .empty
        currentLyricIndex = -1
        syncPipTrackMetadata()

        let songId = song.id
        let allowOnlineFill = playbackPreferences.localMissingLyricOnlineFillEnabled
        let networkAllowed = permissionCenter.isNetworkAccessEnabled
        let localService = localMusicService
        let lyricRepo = kugouClient.lyrics

        lyricFetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var resolvedLyric: LyricData = .empty

            if song.isLocalSong {
                // Tiers 1–4: Manual binding > Sidecar (.krc/.lrc) > External lyric folder > Embedded tag
                if let localTrack = await localService.track(byId: song.localTrackId),
                   let localRes = await localService.resolveLocalLyric(for: localTrack),
                   !localRes.lyric.isEmpty {
                    resolvedLyric = localRes.lyric
                }
                // Tier 5: Optional online fill when local tiers yield no lyric
                if resolvedLyric.isEmpty && allowOnlineFill && networkAllowed {
                    if let online = try? await lyricRepo.fetchLyrics(for: song), !online.isEmpty {
                        resolvedLyric = online
                    }
                }
            } else if networkAllowed {
                if let online = try? await lyricRepo.fetchLyrics(for: song), !online.isEmpty {
                    resolvedLyric = online
                }
            }

            guard !Task.isCancelled, self.currentSong?.id == songId else { return }
            self.lyricData = resolvedLyric
            self.updateActiveLyricIndex(forPositionMs: self.positionMs, forceExternalPush: true)
            self.syncPipTrackMetadata()
        }
    }

    private func loadSupplementalSongMetadata(_ song: Song) {
        metadataTask?.cancel()
        guard !song.isLocalSong, permissionCenter.isNetworkAccessEnabled else { return }

        let songId = song.id
        let client = kugouClient

        metadataTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if let strictCount = await client.comments.fetchSongCommentCountStrict(for: song) {
                guard !Task.isCancelled, self.currentSong?.id == songId else { return }
                self.commentCount = max(0, strictCount)
                self.commentCountNeedsRetry = false
            } else {
                guard !Task.isCancelled, self.currentSong?.id == songId else { return }
                self.commentCountNeedsRetry = true
            }

            if let tech = await client.playback.cachedTechMeta(for: song) {
                let quality = song.actualPlayQuality ?? song.highestQuality
                let spec = tech.specs[quality] ?? tech.specs.values.first
                let sampleText: String
                if let spec, spec.sampleRateHz > 0 && spec.bitDepth > 0 {
                    sampleText = String(format: "%.1f kHz / %d bit", Double(spec.sampleRateHz) / 1000.0, spec.bitDepth)
                } else if let hw = self.engine.state.formatInfo {
                    sampleText = String(format: "%.1f kHz / %d bit", hw.sampleRate / 1000.0, hw.bitDepth)
                } else {
                    sampleText = song.isHiRes ? "96.0 kHz / 24 bit" : "44.1 kHz / 16 bit"
                }
                let bitrate = spec?.bitrateKbps ?? song.bitrateKbps
                let sizeBytes = spec?.sizeBytes ?? song.fileSizeByte
                self.songDetail = SongDetailInfo(
                    song: song,
                    albumName: tech.albumName.isEmpty ? song.album : tech.albumName,
                    singerName: song.artist,
                    publishTime: tech.publishDate.isEmpty ? song.publishDate : tech.publishDate,
                    company: tech.company.isEmpty ? "酷狗概念版曲库" : tech.company,
                    audioQuality: quality.label,
                    sampleRate: sampleText,
                    bitRate: bitrate > 0 ? "\(bitrate) kbps" : "\(quality.nominalBitrateKbps) kbps",
                    fileSize: sizeBytes > 0 ? PlayerFormatting.formatBytes(sizeBytes) : "在线流式缓冲",
                    fileHash: (spec?.hash.isEmpty == false ? spec?.hash : nil) ?? song.hash
                )
            }
        }
    }

    // MARK: - Live Lyric Synchronization (PiP + Live Activity + Bluetooth AVRCP + WidgetKit)

    private var effectiveLyricOffsetMs: Int64 {
        lyricPreferences.effectiveOffsetMs(isBluetoothConnected: isBluetoothOutputConnected)
    }

    private func updateActiveLyricIndex(forPositionMs posMs: Int64, forceExternalPush: Bool = false) {
        let adjustedMs = max(0, posMs + effectiveLyricOffsetMs)
        let nextIndex = lyricData.lineIndex(at: adjustedMs)
        let indexChanged = (nextIndex != currentLyricIndex)
        if indexChanged {
            currentLyricIndex = nextIndex
        }

        if indexChanged || forceExternalPush {
            syncAvrcpLyricIfNeeded(force: forceExternalPush)
            syncLiveActivityIfNeeded()
            syncWidgetSnapshotOnLyricChange(force: forceExternalPush)
            if pipEngine.preferences.enabled && !pipEngine.isPictureInPictureActive {
                pipEngine.requestImmediateRender()
            }
        }
    }

    private func syncPipTrackMetadata() {
        let song = currentSong
        pipEngine.updateTrack(
            title: song?.title ?? BreezeBuildInfo.appDisplayName,
            artist: song?.artist ?? "",
            lyricData: lyricData,
            durationMs: durationMs,
            coverPrimaryHex: currentCoverAccentHex,
            coverSecondaryHex: currentCoverSecondaryHex,
            lyricOffsetMs: effectiveLyricOffsetMs
        )
    }

    private func syncAvrcpLyricIfNeeded(force: Bool) {
        let isCarLyricActive = carState.isCarModeActive && carState.carBluetoothLyricEnabled
        let isGeneralBluetoothLyricActive = playbackPreferences.avrcpLockScreenLyricEnabled && isBluetoothOutputConnected
        let enabled = isCarLyricActive || isGeneralBluetoothLyricActive

        guard enabled, !lyricData.isEmpty else {
            nowPlayingController.updateBluetoothAvrcpLyric(
                lyricLine: nil,
                isInterlude: false,
                interludeStyle: carState.carInterludeStyle,
                enabled: false,
                force: force
            )
            return
        }

        let offsetMs = isCarLyricActive ? carState.carLyricOffsetMs : effectiveLyricOffsetMs
        let adjustedMs = max(0, positionMs + offsetMs)
        let idx = lyricData.lineIndex(at: adjustedMs)
        let isInterlude = lyricData.isLongInterlude(at: adjustedMs)
        let lineText = lyricData.lines.indices.contains(idx) ? lyricData.lines[idx].text : nil

        nowPlayingController.updateBluetoothAvrcpLyric(
            lyricLine: lineText,
            isInterlude: isInterlude,
            interludeStyle: carState.carInterludeStyle,
            enabled: true,
            force: force
        )
    }

    private func syncLiveActivityIfNeeded() {
        let activeLine = lyricData.lines.indices.contains(currentLyricIndex) ? lyricData.lines[currentLyricIndex] : nil
        liveActivityManager.handlePlaybackUpdate(
            song: currentSong,
            lyricLine: activeLine?.text ?? "",
            translationLine: activeLine?.translation ?? "",
            isPlaying: isPlaying,
            isFavorite: isFavorite,
            accentHex: currentCoverAccentHex
        )
    }

    private func syncExternalNowPlayingAndLyrics(forceWidgetReload: Bool) {
        nowPlayingController.updateNowPlaying(
            song: currentSong,
            isPlaying: isPlaying,
            positionMs: positionMs,
            durationMs: durationMs,
            playbackRate: playbackSpeed
        )
        pipEngine.updatePlaybackState(
            isPlaying: isPlaying,
            positionMs: positionMs,
            durationMs: durationMs,
            playbackSpeed: playbackSpeed
        )
        syncAvrcpLyricIfNeeded(force: forceWidgetReload)
        syncLiveActivityIfNeeded()
        syncWidgetSnapshot(forceReload: forceWidgetReload)
    }

    private func syncWidgetSnapshotOnLyricChange(force: Bool) {
        let activeText = lyricData.lines.indices.contains(currentLyricIndex) ? lyricData.lines[currentLyricIndex].text : ""
        let now = Date()
        let shouldReload = force
            || (activeText != lastPublishedWidgetLine && now.timeIntervalSince(lastWidgetLyricReloadDate) >= Self.widgetLyricReloadMinIntervalSec)
        if shouldReload {
            lastPublishedWidgetLine = activeText
            lastWidgetLyricReloadDate = now
            syncWidgetSnapshot(forceReload: true)
        } else {
            syncWidgetSnapshot(forceReload: false)
        }
    }

    private func syncWidgetSnapshot(forceReload: Bool, includeCoverUpdate: Bool = false) {
        let next1Idx = queue.count > 1 ? (currentIndex + 1) % queue.count : -1
        let next2Idx = queue.count > 2 ? (currentIndex + 2) % queue.count : -1
        let next1 = queue.indices.contains(next1Idx) ? queue[next1Idx] : nil
        let next2 = queue.indices.contains(next2Idx) ? queue[next2Idx] : nil

        let prevLine = lyricData.lines.indices.contains(currentLyricIndex - 1) ? lyricData.lines[currentLyricIndex - 1].text : ""
        let currLine = lyricData.lines.indices.contains(currentLyricIndex) ? lyricData.lines[currentLyricIndex].text : ""
        let nextLine = lyricData.lines.indices.contains(currentLyricIndex + 1) ? lyricData.lines[currentLyricIndex + 1].text : ""
        let transLine = lyricData.lines.indices.contains(currentLyricIndex) ? (lyricData.lines[currentLyricIndex].translation ?? "") : ""

        let snapshot = WidgetPlaybackSnapshot.fromSong(
            currentSong,
            nextSong1: next1,
            nextSong2: next2,
            isPlaying: isPlaying,
            isFavorite: isFavorite,
            playMode: playMode,
            prevLyric: prevLine,
            currentLyric: currLine,
            nextLyric: nextLine,
            lyricTranslation: transLine,
            positionMs: positionMs,
            durationMs: durationMs,
            cachedCoverRelativePath: cachedWidgetPrimaryCoverRelPath,
            coverPrimaryHex: currentCoverAccentHex,
            coverSecondaryHex: currentCoverSecondaryHex
        )
        BreezeAppGroupBridge.shared.saveWidgetSnapshot(snapshot, notify: forceReload)

        if forceReload {
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        }

        if includeCoverUpdate, let song = currentSong, song.id != lastSyncedWidgetCoverSongId {
            lastSyncedWidgetCoverSongId = song.id
            syncWidgetCoverThumbnails(primary: song, next1: next1, next2: next2)
        }
    }

    private func syncWidgetCoverThumbnails(primary: Song, next1: Song?, next2: Song?) {
        widgetCoverSyncTask?.cancel()
        let songId = primary.id
        let primaryUrl = primary.coverUrl
        let next1Url = next1?.coverUrl ?? ""
        let next2Url = next2?.coverUrl ?? ""
        let allowNetwork = permissionCenter.isNetworkAccessEnabled

        widgetCoverSyncTask = Task.detached(priority: .utility) { [weak self] in
            if let data = await Self.fetchCoverBytesForWidget(rawUrl: primaryUrl, allowNetwork: allowNetwork),
               let relPath = BreezeAppGroupBridge.shared.saveWidgetCoverData(data, slot: .primary) {
                await MainActor.run { [weak self] in
                    guard let self, self.currentSong?.id == songId else { return }
                    self.cachedWidgetPrimaryCoverRelPath = relPath
                    self.syncWidgetSnapshot(forceReload: true, includeCoverUpdate: false)
                }
            }
            if !next1Url.isEmpty,
               let data1 = await Self.fetchCoverBytesForWidget(rawUrl: next1Url, allowNetwork: allowNetwork) {
                _ = BreezeAppGroupBridge.shared.saveWidgetCoverData(data1, slot: .next1)
            }
            if !next2Url.isEmpty,
               let data2 = await Self.fetchCoverBytesForWidget(rawUrl: next2Url, allowNetwork: allowNetwork) {
                _ = BreezeAppGroupBridge.shared.saveWidgetCoverData(data2, slot: .next2)
            }
        }
    }

    private nonisolated static func fetchCoverBytesForWidget(rawUrl: String, allowNetwork: Bool) async -> Data? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("file://"), let fileURL = URL(string: trimmed) {
            return try? Data(contentsOf: fileURL)
        }
        if FileManager.default.fileExists(atPath: trimmed) {
            return try? Data(contentsOf: URL(fileURLWithPath: trimmed))
        }
        guard allowNetwork else { return nil }
        let upgraded = PlayerFormatting.upgradeCoverURL(trimmed, sizeToken: "240")
        guard SecurityGuards.isSafeExternalMediaUrl(upgraded), let url = URL(string: upgraded) else {
            return nil
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200 ... 299).contains(http.statusCode),
              SecurityGuards.isSafeImagePayload(data, maxBytes: 4 * 1024 * 1024) else {
            return nil
        }
        return data
    }

    private func prewarmCoverAndPalette(for song: Song) {
        let coverUrl = song.coverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !coverUrl.isEmpty else {
            currentCoverAccentHex = themeManager.resolvedPalette(systemColorScheme: .dark).brandPrimarySRGB.argbHex
            currentCoverSecondaryHex = themeManager.resolvedPalette(systemColorScheme: .dark).cyanAccentSRGB.argbHex
            return
        }
        if let hit = CoverPaletteExtractor.shared.resolveCachedSync(for: coverUrl) {
            currentCoverAccentHex = hit.dominantAccentSRGB.argbHex
            currentCoverSecondaryHex = hit.secondaryAccentSRGB.argbHex
            return
        }
        guard permissionCenter.isNetworkAccessEnabled || coverUrl.hasPrefix("file://") || FileManager.default.fileExists(atPath: coverUrl) else {
            return
        }
        let songId = song.id
        let upgraded = PlayerFormatting.upgradeCoverURL(coverUrl, sizeToken: "150")
        Task { @MainActor [weak self] in
            if let extracted = await CoverPaletteExtractor.shared.extractAsync(from: upgraded) {
                guard let self, self.currentSong?.id == songId else { return }
                self.currentCoverAccentHex = extracted.dominantAccentSRGB.argbHex
                self.currentCoverSecondaryHex = extracted.secondaryAccentSRGB.argbHex
                self.syncPipTrackMetadata()
            }
        }
    }

    // MARK: - Listening Settlement, CSCC Reporting & Personal FM Auto-Refill

    private func beginTrackSettlementSession(song: Song, isPersonalFm: Bool) {
        activeTrackSessionSong = song
        activeTrackSessionIsPersonalFm = isPersonalFm
        activeTrackAccumulatedMs = 0
        activeTrackPlayStartMonotonicSec = nil
        activeTrackSettled = false
        activeTrackWasRepeated = false
        didReportHistoryForActiveSong = false
    }

    private func beginPlayAccumulationClock() {
        if activeTrackPlayStartMonotonicSec == nil {
            activeTrackPlayStartMonotonicSec = ProcessInfo.processInfo.systemUptime
        }
    }

    private func pausePlayAccumulationClock() {
        guard let startSec = activeTrackPlayStartMonotonicSec else { return }
        let elapsedSec = max(0.0, ProcessInfo.processInfo.systemUptime - startSec)
        activeTrackAccumulatedMs += Int64(elapsedSec * 1000.0)
        activeTrackPlayStartMonotonicSec = nil
    }

    private func currentTotalAccumulatedMs() -> Int64 {
        var total = activeTrackAccumulatedMs
        if let startSec = activeTrackPlayStartMonotonicSec {
            let elapsedSec = max(0.0, ProcessInfo.processInfo.systemUptime - startSec)
            total += Int64(elapsedSec * 1000.0)
        }
        return total
    }

    private func settleActiveTrackIfNeeded(
        isNaturalComplete: Bool,
        isManualSkip: Bool,
        isRepeat: Bool = false
    ) {
        pausePlayAccumulationClock()
        guard !activeTrackSettled, let song = activeTrackSessionSong else { return }
        let playedMs = activeTrackAccumulatedMs
        let trackDurationMs = max(durationMs, song.durationMs)
        let fromFm = activeTrackSessionIsPersonalFm
        let repeated = isRepeat || activeTrackWasRepeated

        guard playedMs >= 2_500 else { return }
        activeTrackSettled = true

        // 1. Offline local listen rank stats (always available without login/network)
        if playedMs >= 5_000 {
            localStatsStore.recordPlay(song: song, playedMs: playedMs)
        }

        // 2. Recommendation taste feedback bridge + Kugou CSCC listening time & cloud history
        let feedbackBridge = recommendationCoordinator.feedbackBridge
        let cscc = kugouClient.csccReporter
        let sessionMgr = kugouClient.sessionManager
        let networkAllowed = permissionCenter.isNetworkAccessEnabled
        let shouldUploadHistory = !didReportHistoryForActiveSong && playedMs >= 10_000
        if shouldUploadHistory {
            didReportHistoryForActiveSong = true
        }

        Task(priority: .utility) {
            let ctx = await sessionMgr.context()
            await feedbackBridge.onTrackSettled(
                song: song,
                playedMs: playedMs,
                durationMs: trackDurationMs,
                isFromPersonalFm: fromFm,
                isNaturalComplete: isNaturalComplete,
                isRepeat: repeated,
                isManualSkip: isManualSkip,
                userId: ctx?.session.userId,
                expectedAccountContext: ctx
            )

            guard networkAllowed, let ctx else { return }
            let deltaSec = playedMs / 1000
            if deltaSec >= 5 && !song.isLocalSong {
                _ = await cscc.reportListeningDuration(
                    song: song,
                    deltaSeconds: deltaSec,
                    force: isNaturalComplete,
                    expectedContext: ctx
                )
            }
            if shouldUploadHistory && !song.isLocalSong {
                _ = await cscc.uploadPlayHistory(song: song, expectedContext: ctx)
            }
        }
    }

    private func triggerPersonalFmRefillIfNeeded() {
        guard isPersonalFmQueue, !fmRefillInFlight, let refillHandler = onRequestPersonalFmRefill else { return }
        fmRefillInFlight = true
        let anchor = queue.last ?? currentSong
        Task { @MainActor [weak self] in
            defer { self?.fmRefillInFlight = false }
            let appended = await refillHandler(anchor)
            guard let self, self.isPersonalFmQueue, !appended.isEmpty else { return }
            let existingKeys = Set(self.queue.flatMap { Self.songMatchKeys(for: $0) })
            let fresh = appended.filter { song in
                let keys = Self.songMatchKeys(for: song)
                return !keys.contains(where: { existingKeys.contains($0) })
            }
            if !fresh.isEmpty {
                self.queue.append(contentsOf: fresh.map { $0.sanitized() })
                self.syncActiveRecentQueueEntry()
                self.schedulePersistPlaybackState()
            }
        }
    }

    // MARK: - Internal Subsystem Wiring

    private func wireInternalSubsystems() {
        // 1. BreezeAudioPlayerEngine events
        engine.onEvent = { [weak self] event in
            self?.handleEngineEvent(event)
        }

        // 2. AudioSessionController interruptions, route changes, navigation ducking & media reset
        audioSessionController.navDuckTargetGainProvider = { [weak self] in
            self?.carSessionCoordinator.state.navDuckingTargetGain ?? 0.28
        }
        audioSessionController.navSpectralDuckEnabledProvider = { [weak self] in
            guard let self else { return false }
            return self.carSessionCoordinator.state.smartNavDuckingEnabled
                && self.carSessionCoordinator.state.navSpectralDuckingEnabled
        }
        audioSessionController.isCarModeActiveProvider = { [weak self] in
            self?.carSessionCoordinator.state.isCarModeActive ?? false
        }
        audioSessionController.onInterruptionBegan = { [weak self] in
            guard let self else { return }
            self.wasPlayingBeforeInterruption = self.isPlaying
            if self.isPlaying {
                self.pause()
            }
        }
        audioSessionController.onInterruptionEndedShouldResume = { [weak self] in
            guard let self else { return }
            if self.wasPlayingBeforeInterruption {
                self.wasPlayingBeforeInterruption = false
                self.play()
            }
        }
        audioSessionController.onOldDeviceUnavailableAutoPause = { [weak self] in
            guard let self else { return }
            if self.playbackPreferences.pauseOnHeadphoneUnplug && self.isPlaying {
                self.pause()
            }
        }
        audioSessionController.onOutputPortsChanged = { [weak self] ports, newlyAdded in
            guard let self else { return }
            self.updateRouteSummary(from: ports)
            self.usbDirectManager.refreshFromSession(outputPorts: ports)
            self.carSessionCoordinator.updateConnectedOutputPorts(ports, newlyAddedRoute: newlyAdded, isInitialBoot: false)
        }
        usbDirectManager.onStateChanged = { [weak self] nextUsbState in
            guard let self else { return }
            self.usbDirectState = nextUsbState
            self.onUsbDirectStateUpdated?(nextUsbState)
        }
        usbDirectManager.onDirectBypassChanged = { [weak self] active, negotiatedRate in
            guard let self else { return }
            Task { @MainActor [weak self] in
                await self?.engine.setUsbDirectBypass(active, preferredSampleRateHz: negotiatedRate)
            }
        }
        audioSessionController.onDuckingChanged = { [weak self] gain, spectralDuck in
            guard let self else { return }
            self.engine.updateDuckingState(gain: gain, navSpectralDuckActive: spectralDuck)
            self.ambientAndFocusCoordinator.onDuckGainChanged(gain)
        }
        audioSessionController.onMediaServicesReset = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                self.audioSessionController.configurePlaybackSession(
                    focusMode: self.playbackPreferences.audioFocusMode,
                    forceResetSession: true
                )
                await self.engine.handleMediaServicesReset()
            }
        }

        // 3. MPRemoteCommandCenter zero-latency controls
        nowPlayingController.onPlay = { [weak self] in self?.play() }
        nowPlayingController.onPause = { [weak self] in self?.pause() }
        nowPlayingController.onTogglePlayPause = { [weak self] in self?.togglePlayPause() }
        nowPlayingController.onNextTrack = { [weak self] in self?.playNext(isManualSkip: true) }
        nowPlayingController.onPreviousTrack = { [weak self] in self?.playPrevious() }
        nowPlayingController.onSeekToSeconds = { [weak self] sec in self?.seek(toMs: Int64(sec * 1000.0)) }
        nowPlayingController.onToggleLike = { [weak self] _ in self?.toggleFavoriteCurrentSong() }
        nowPlayingController.onCycleRepeatMode = { [weak self] in self?.cyclePlayMode() }
        nowPlayingController.onToggleShuffleMode = { [weak self] in self?.toggleShuffleMode() }

        // 4. CarSessionAudioCoordinator 64-bit cabin DSP overlay & snapshot self-healing
        carSessionCoordinator.currentEverydayConfigProvider = { [weak self] in
            guard let self else { return (AudioEffectConfig(), .exclusive) }
            return (self.audioEffectConfig, self.playbackPreferences.audioFocusMode)
        }
        carSessionCoordinator.onApplyCarCabinOverlay = { [weak self] overlay in
            self?.engine.updateCarCabinOverlay(overlay)
        }
        carSessionCoordinator.onSetTransientCarVolumeNormalization = { [weak self] enabled in
            guard let self else { return }
            var transient = self.audioEffectConfig
            transient.volumeNormalizationEnabled = enabled
            self.engine.updateAudioEffectConfig(transient)
        }
        carSessionCoordinator.onRestoreEverydaySnapshot = { [weak self] _, restoredConfig, restoredFocus in
            guard let self else { return }
            self.audioEffectConfig = restoredConfig
            self.engine.updateAudioEffectConfig(restoredConfig)
            self.audioSessionController.configurePlaybackSession(focusMode: restoredFocus)
            self.schedulePersistEffectConfig()
        }
        carSessionCoordinator.onCarModeChanged = { [weak self] active in
            guard let self else { return }
            self.syncAvrcpLyricIfNeeded(force: true)
            if active {
                self.onToast?("已切换至车载座舱声学模式")
            }
        }
        carSessionCoordinator.onTriggerAutoPlayOnCarConnect = { [weak self] in
            guard let self, !self.isPlaying, self.currentSong != nil else { return }
            self.play()
        }
        carSessionCoordinator.onStateChanged = { [weak self] nextCarState in
            guard let self else { return }
            self.carState = nextCarState
            self.onCarModeStateUpdated?(nextCarState)
        }

        // 5. Ambient & Focus Pod Coordinator
        ambientAndFocusCoordinator.attach(playerEngine: engine, audioSessionController: audioSessionController)
        ambientAndFocusCoordinator.onAmbientStateChanged = { [weak self] state in
            self?.ambientMixerState = state
        }
        ambientAndFocusCoordinator.onFocusStateChanged = { [weak self] state in
            self?.focusPodState = state
        }
        ambientAndFocusCoordinator.onPlaySceneRequested = { [weak self] sceneId in
            self?.onPlayFocusScene?(sceneId)
        }
        ambientAndFocusCoordinator.onFocusPodCompleted = { [weak self] preset, count, mins in
            self?.onToast?("已完成「\(preset.title)」专注 · 今日累计 \(count) 次 / \(mins) 分钟")
        }

        // 6. Picture-in-Picture floating lyrics transport callbacks
        pipEngine.onTogglePlayPause = { [weak self] in self?.togglePlayPause() }
        pipEngine.onNextTrack = { [weak self] in self?.playNext(isManualSkip: true) }
        pipEngine.onPreviousTrack = { [weak self] in self?.playPrevious() }
    }

    private func handleEngineEvent(_ event: BreezePlaybackEvent) {
        switch event {
        case .stateChanged(let engState):
            let wasPlaying = isPlaying
            isPlaying = engState.isPlaying
            isBuffering = engState.isBuffering
            if engState.durationMs > 0 || engState.isPlaying || engState.positionMs > 0 {
                positionMs = engState.positionMs
                bufferedPositionMs = engState.bufferedPositionMs
            }
            if engState.durationMs > 0 {
                durationMs = engState.durationMs
            }
            if sleepTimer != engState.sleepTimer {
                sleepTimer = engState.sleepTimer
                onPlaybackControlStateUpdated?(playbackSpeed, pitchSemitones, linkPitchToSpeed, sleepTimer)
            } else {
                sleepTimer = engState.sleepTimer
            }

            if wasPlaying != isPlaying {
                if isPlaying {
                    beginPlayAccumulationClock()
                } else {
                    pausePlayAccumulationClock()
                }
                ambientAndFocusCoordinator.onMusicPlayStateChanged(isPlaying: isPlaying)
                syncExternalNowPlayingAndLyrics(forceWidgetReload: true)
            } else if isPlaying {
                updateActiveLyricIndex(forPositionMs: engState.positionMs, forceExternalPush: false)
                // Periodic upload of play history after 10s continuous listening
                if !didReportHistoryForActiveSong && currentTotalAccumulatedMs() >= 10_000,
                   let song = currentSong, !song.isLocalSong, permissionCenter.isNetworkAccessEnabled {
                    didReportHistoryForActiveSong = true
                    let reporter = kugouClient.csccReporter
                    Task(priority: .utility) {
                        _ = await reporter.uploadPlayHistory(song: song)
                    }
                }
            }

        case .trackFinished(_, let stoppedBySleepTimer):
            pausePlayAccumulationClock()
            if stoppedBySleepTimer {
                settleActiveTrackIfNeeded(isNaturalComplete: true, isManualSkip: false)
                isPlaying = false
                ambientAndFocusCoordinator.onMusicPlayStateChanged(isPlaying: false)
                syncExternalNowPlayingAndLyrics(forceWidgetReload: true)
                onToast?("睡眠定时已触发，已在本首结束后停止播放")
            } else {
                playNext(isManualSkip: false, allowCrossfade: false)
            }

        case .preloadStandbyRequested:
            if playMode != .repeatOne && queue.count > 1 && !usbDirectState.isDirectActive {
                preloadNextTrackOnStandbyDeck()
            }

        case .crossfadeTriggerRequested:
            if playMode != .repeatOne && queue.count > 1 && !usbDirectState.isDirectActive {
                playNext(isManualSkip: false, allowCrossfade: true)
            }

        case .playbackError(let song, let message, let isUnavailable, let reachedSkipCap):
            handlePlaybackLoadFailure(
                song: song,
                message: message,
                isUnavailable: isUnavailable,
                reachedSkipCap: reachedSkipCap
            )

        case .hardwareFormatChanged(let formatInfo):
            usbDirectManager.updateTrackFormat(formatInfo)
            audioSessionController.configurePlaybackSession(
                focusMode: playbackPreferences.audioFocusMode,
                preferredSampleRate: formatInfo.sampleRate
            )

        case .preferredIOBufferDurationChanged(let duration):
            audioSessionController.updatePreferredIOBufferDuration(duration)
        }
    }

    private func handlePlaybackLoadFailure(
        song: Song?,
        message: String,
        isUnavailable: Bool,
        reachedSkipCap: Bool
    ) {
        pausePlayAccumulationClock()
        isPlaying = false
        isBuffering = false
        ambientAndFocusCoordinator.onMusicPlayStateChanged(isPlaying: false)

        if let song, isUnavailable {
            let skipKey = Self.unavailableSkipChainKey(for: song)
            autoSkippedSongIdsInChain.insert(skipKey)
            for idx in queue.indices where Self.isSameSong(queue[idx], song) {
                queue[idx].copyrightUnavailable = true
            }
            if let cur = currentSong, Self.isSameSong(cur, song) {
                currentSong?.copyrightUnavailable = true
            }
        }

        let hasUntriedCandidate = queue.contains { candidate in
            !autoSkippedSongIdsInChain.contains(Self.unavailableSkipChainKey(for: candidate))
        }

        if isUnavailable && !reachedSkipCap && queue.count > 1 && hasUntriedCandidate {
            let title = song?.title ?? "当前曲目"
            let skipBackward = (lastManualSkipDirection < 0)
            onToast?(skipBackward ? "《\(title)》暂不可播，已自动切换上一首" : "《\(title)》暂不可播，已自动切换下一首")
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard let self else { return }
                if skipBackward {
                    self.playPreviousInternal(isAutoSkip: true)
                } else {
                    self.playNextInternal(isManualSkip: false, allowCrossfade: false, isAutoSkip: true)
                }
            }
        } else {
            autoSkippedSongIdsInChain.removeAll()
            let finalMsg: String
            if reachedSkipCap || (isUnavailable && !hasUntriedCandidate) {
                finalMsg = "连续多首曲目暂不可播，已暂停播放"
            } else {
                finalMsg = message
            }
            onToast?(finalMsg)
            syncExternalNowPlayingAndLyrics(forceWidgetReload: true)
        }
    }

    /// Retries song comment count lazily when a previous fetch hit HTTP 429/5xx or offline.
    public func retryCommentCountIfNeeded() {
        guard commentCountNeedsRetry, let song = currentSong, !song.isLocalSong,
              permissionCenter.isNetworkAccessEnabled else { return }
        let songId = song.id
        let commentsRepo = kugouClient.comments
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let strictCount = await commentsRepo.fetchSongCommentCountStrict(for: song) {
                guard self.currentSong?.id == songId else { return }
                self.commentCount = max(0, strictCount)
                self.commentCountNeedsRetry = false
            }
        }
    }

    // MARK: - Helpers (Route, Rhythm Telemetry, Network Monitor, Persistence)

    private func sampleRhythmEnergySnapshot() -> BreezeRhythmEnergySnapshot {
        guard isPlaying else { return .idle }
        let raw = engine.readRhythmTelemetry()
        let low = Double(raw.lowEnergy)
        let mid = Double(raw.midEnergy)
        let high = Double(raw.highEnergy)
        let delta = max(0.0, low - smoothedLowForBeat)
        smoothedLowForBeat = smoothedLowForBeat * 0.82 + low * 0.18
        let impulse = min(max(delta * 3.2, 0.0), 1.0)
        return BreezeRhythmEnergySnapshot(
            lowEnergy: low,
            midEnergy: mid,
            highEnergy: high,
            beatImpulse: impulse
        )
    }

    /// Preloads the next song onto the standby deck (`D + 5s` ahead of crossfade) without disturbing active security scopes.
    private func preloadNextTrackOnStandbyDeck() {
        guard queue.count > 1, !usbDirectState.isDirectActive, !climaxModeEnabled else { return }
        let nextIdx = resolveNextTrackIndex(skippingAlreadyFailed: true)
        guard queue.indices.contains(nextIdx), nextIdx != currentIndex else { return }
        let nextSong = queue[nextIdx]

        standbyPreloadTask?.cancel()
        let targetQuality = effectiveRequestedQuality(for: nextSong)
        let allowNetwork = permissionCenter.isNetworkAccessEnabled && !isOnCellularNetwork
        let client = kugouClient
        let cache = streamCache

        standbyPreloadTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            let audioSource: BreezeAudioSource?
            if nextSong.isLocalSong {
                if let directURL = URL(string: nextSong.localUri), directURL.isFileURL,
                   FileManager.default.fileExists(atPath: directURL.path) {
                    audioSource = .localFile(url: directURL, securityScoped: false)
                } else if !nextSong.localUri.isEmpty && FileManager.default.fileExists(atPath: nextSong.localUri) {
                    audioSource = .localFile(url: URL(fileURLWithPath: nextSong.localUri), securityScoped: false)
                } else {
                    audioSource = nil
                }
            } else {
                let candidateHash = nextSong.hash(for: targetQuality).isEmpty ? nextSong.hash : nextSong.hash(for: targetQuality)
                let directCacheKey = StreamDiskCache.buildCacheKey(
                    hash: candidateHash,
                    qualityApiValue: targetQuality.apiValue,
                    isFreePart: false
                )
                if !candidateHash.isEmpty,
                   let cachedURL = await cache.cachedFileURLIfComplete(key: directCacheKey) {
                    audioSource = .cachedFile(url: cachedURL, cacheKey: directCacheKey)
                } else if allowNetwork {
                    let resolved: ResolvedPlaybackSource?
                    if nextSong.isCloudSong {
                        resolved = try? await client.cloudDisk.resolveUserCloudPlayback(
                            song: nextSong,
                            preferredQuality: targetQuality,
                            allowCatalogFallback: true
                        )
                    } else {
                        resolved = try? await client.playback.resolvePlayback(
                            song: nextSong,
                            preferredQuality: targetQuality,
                            useAccompaniment: false,
                            bypassCache: false
                        )
                    }
                    if let resolved, let streamURL = URL(string: resolved.url), !resolved.url.isEmpty {
                        let cacheKey = resolved.cacheKey.isEmpty
                            ? StreamDiskCache.buildCacheKey(
                                hash: resolved.resolvedHash.isEmpty ? nextSong.hash : resolved.resolvedHash,
                                qualityApiValue: resolved.actualQuality.apiValue,
                                isFreePart: resolved.isFreePart
                            )
                            : resolved.cacheKey
                        audioSource = .remoteStream(
                            url: streamURL,
                            cacheKey: cacheKey,
                            headers: resolved.headers,
                            expectedFileSize: resolved.fileSizeByte > 0 ? resolved.fileSizeByte : nil
                        )
                    } else {
                        audioSource = nil
                    }
                } else {
                    audioSource = nil
                }
            }
            guard !Task.isCancelled, let audioSource else { return }
            await self.engine.preloadStandbyDeck(song: nextSong, source: audioSource)
        }
    }

    private func updateRouteSummary(from ports: [AudioRoutePortDescriptor]) {
        isBluetoothOutputConnected = ports.contains { $0.isBluetoothAudioPort || $0.isHardwareCarAudioPort }
        if let first = ports.first {
            let name = first.portName.trimmingCharacters(in: .whitespacesAndNewlines)
            if first.isHardwareCarAudioPort {
                outputRouteLabel = name.isEmpty ? "车载音频直连" : "车载 · \(name)"
            } else if first.isUsbAudioPort {
                outputRouteLabel = name.isEmpty ? "USB DAC" : "USB · \(name)"
            } else if first.isBluetoothAudioPort {
                outputRouteLabel = name.isEmpty ? "蓝牙音频" : "蓝牙 · \(name)"
            } else if first.portTypeRaw == AVAudioSession.Port.airPlay.rawValue {
                outputRouteLabel = name.isEmpty ? "AirPlay 2" : "AirPlay · \(name)"
            } else if first.portTypeRaw == AVAudioSession.Port.headphones.rawValue {
                outputRouteLabel = "Hi-Fi 有线耳机"
            } else {
                outputRouteLabel = "立体声扬声器"
            }
        } else {
            outputRouteLabel = "立体声扬声器"
        }
        syncPipTrackMetadata()
        syncAvrcpLyricIfNeeded(force: true)
    }

    private func startNetworkPathMonitoring() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let cellular = path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi)
            let satisfied = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isOnCellularNetwork = cellular
                if satisfied && self.commentCountNeedsRetry {
                    self.retryCommentCountIfNeeded()
                }
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)
    }

    private func resolveNextTrackIndex(skippingAlreadyFailed: Bool = false) -> Int {
        guard !queue.isEmpty else { return 0 }
        if queue.count == 1 { return 0 }
        if playMode == .shuffle {
            let untriedIndices = queue.indices.filter { idx in
                idx != currentIndex && (!skippingAlreadyFailed || !autoSkippedSongIdsInChain.contains(Self.unavailableSkipChainKey(for: queue[idx])))
            }
            if let picked = untriedIndices.randomElement() {
                return picked
            }
        }
        for step in 1 ... queue.count {
            let idx = (currentIndex + step) % queue.count
            if !skippingAlreadyFailed || !autoSkippedSongIdsInChain.contains(Self.unavailableSkipChainKey(for: queue[idx])) {
                return idx
            }
        }
        return (currentIndex + 1) % queue.count
    }

    private func resolvePreviousTrackIndex(skippingAlreadyFailed: Bool = false) -> Int {
        guard !queue.isEmpty else { return 0 }
        if queue.count == 1 { return 0 }
        if playMode == .shuffle && !skippingAlreadyFailed {
            var candidate = Int.random(in: 0 ..< queue.count)
            if candidate == currentIndex {
                candidate = (currentIndex - 1 + queue.count) % queue.count
            }
            return candidate
        }
        for step in 1 ... queue.count {
            let idx = (currentIndex - step + queue.count) % queue.count
            if !skippingAlreadyFailed || !autoSkippedSongIdsInChain.contains(Self.unavailableSkipChainKey(for: queue[idx])) {
                return idx
            }
        }
        return (currentIndex - 1 + queue.count) % queue.count
    }

    private static func unavailableSkipChainKey(for song: Song) -> String {
        let h = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !h.isEmpty { return "h:\(h)" }
        let cleanId = song.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return cleanId.isEmpty ? "t:\(song.title.lowercased())|\(song.artist.lowercased())" : "id:\(cleanId)"
    }

    private func archiveCurrentQueueIfDistinct(nextSourceKey: String, nextIsPersonalFm: Bool) {
        guard !queue.isEmpty else { return }
        if !activeQueueId.isEmpty && activeQueueSourceKey == nextSourceKey && isPersonalFmQueue == nextIsPersonalFm {
            return
        }
        syncActiveRecentQueueEntry()
    }

    private func upsertRecentQueue(
        id: String,
        title: String,
        songs: [Song],
        currentIndex: Int,
        isPersonalFm: Bool,
        sourceKey: String
    ) {
        let entry = SavedPlayQueue(
            id: id,
            title: title,
            songs: Array(songs.prefix(200)),
            currentIndex: min(max(currentIndex, 0), max(0, songs.count - 1)),
            updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            isPersonalFm: isPersonalFm,
            sourceKey: sourceKey
        )
        recentQueues.removeAll { $0.id == id }
        recentQueues.insert(entry, at: 0)
        if recentQueues.count > Self.maxRecentQueuesCount {
            recentQueues = Array(recentQueues.prefix(Self.maxRecentQueuesCount))
        }
    }

    private func syncActiveRecentQueueEntry() {
        guard !activeQueueId.isEmpty, !queue.isEmpty else { return }
        let existingTitle = recentQueues.first(where: { $0.id == activeQueueId })?.title
            ?? Self.defaultQueueTitle(for: activeQueueSourceKey, isPersonalFm: isPersonalFmQueue, fallbackSong: currentSong)
        upsertRecentQueue(
            id: activeQueueId,
            title: existingTitle,
            songs: queue,
            currentIndex: currentIndex,
            isPersonalFm: isPersonalFmQueue,
            sourceKey: activeQueueSourceKey
        )
    }

    private func schedulePersistPlaybackState() {
        persistDebounceTask?.cancel()
        persistDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self?.persistPlaybackStateImmediate()
        }
    }

    private func persistPlaybackStateImmediate() {
        persistDebounceTask?.cancel()
        persistDebounceTask = nil
        let snap = PlaybackSnapshot(
            currentSong: currentSong,
            queue: Array(queue.prefix(300)),
            currentIndex: currentIndex,
            isPlaying: false,
            positionMs: positionMs,
            durationMs: durationMs,
            bufferedPositionMs: bufferedPositionMs,
            playMode: playMode,
            preferredQuality: preferredQuality,
            activeQuality: currentSong?.actualPlayQuality,
            playbackSpeed: playbackSpeed,
            playbackPitchSemitones: pitchSemitones,
            climaxModeEnabled: climaxModeEnabled,
            accompanyModeEnabled: accompanyModeEnabled,
            audioFocusMode: playbackPreferences.audioFocusMode,
            sleepTimerRemainingSec: sleepTimer.remainingSeconds,
            sleepStopAfterCurrentSong: sleepTimer.stopAfterCurrentSong,
            activeQueueId: activeQueueId,
            activeQueueSourceKey: activeQueueSourceKey,
            isPersonalFmQueue: isPersonalFmQueue
        )
        let envelope = PersistedPlaybackEnvelope(
            snapshot: snap,
            recentQueues: recentQueues,
            linkPitchToSpeed: linkPitchToSpeed
        )
        let store = persistenceStore
        Task.detached(priority: .utility) {
            try? store.writeCodable(envelope, toRelativePath: Self.persistenceFileName)
        }
    }

    private func schedulePersistEffectConfig() {
        effectPersistTask?.cancel()
        let snapshot = audioEffectConfig
        let store = persistenceStore
        effectPersistTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                try? store.writeCodable(snapshot, toRelativePath: Self.effectConfigFileName)
            }.value
        }
    }

    private func replaceActiveSecurityScope(with folderURL: URL?) {
        guard activeScopedFolderURL != folderURL else { return }
        activeScopedFolderURL?.stopAccessingSecurityScopedResource()
        activeScopedFolderURL = nil
        if let folderURL, folderURL.startAccessingSecurityScopedResource() {
            activeScopedFolderURL = folderURL
        }
    }

    private func releaseActiveSecurityScope() {
        activeScopedFolderURL?.stopAccessingSecurityScopedResource()
        activeScopedFolderURL = nil
    }

    // MARK: - UI Test Offline Preview Seed (Strictly Launch-Argument Gated)

    /// Seeds deterministic in-memory track, queue, and synced KRC preview lyrics for automated
    /// `XCUITest` visual inspection without touching disk persistence, audio hardware, or network.
    public func seedUITestPreviewState(coverURLs: [String] = []) {
        let cover0 = coverURLs.indices.contains(0) ? coverURLs[0] : ""
        let cover1 = coverURLs.indices.contains(1) ? coverURLs[1] : cover0
        let cover2 = coverURLs.indices.contains(2) ? coverURLs[2] : cover0

        let primarySong = Song(
            id: "uitest_preview_001",
            hash: "UITESTPREVIEW0000000000000000001",
            title: "微风序曲 · Breeze Overture",
            artist: "微风概念测试乐团",
            album: "Pure Native iOS 17+",
            coverUrl: cover0,
            durationMs: 228_000,
            isLossless: true,
            quality: "Hi-Res",
            isHiRes: true,
            isFavorite: true,
            availableQualities: [.standard, .high, .lossless, .hiRes],
            actualPlayQuality: .hiRes,
            bitrateKbps: 2400,
            climaxStartMs: 92_000,
            climaxEndMs: 122_000,
            sampleRateHz: 96_000,
            bitDepth: 24
        )
        let secondSong = Song(
            id: "uitest_preview_002",
            hash: "UITESTPREVIEW0000000000000000002",
            title: "幽邃微蓝之夜",
            artist: "深海光影工作室",
            album: "Fluid Aurora",
            coverUrl: cover1,
            durationMs: 245_000,
            isLossless: true,
            quality: "SQ",
            availableQualities: [.standard, .high, .lossless],
            actualPlayQuality: .lossless,
            bitrateKbps: 960
        )
        let thirdSong = Song(
            id: "uitest_preview_003",
            hash: "UITESTPREVIEW0000000000000000003",
            title: "水彩浸润晨光",
            artist: "微风电台计划",
            album: "Watercolor Morning",
            coverUrl: cover2,
            durationMs: 201_000,
            quality: "320",
            availableQualities: [.standard, .high],
            actualPlayQuality: .high,
            bitrateKbps: 320
        )

        let previewLyrics = LyricData(
            lines: [
                LyricLine(
                    startTimeMs: 12_000,
                    durationMs: 14_000,
                    text: "晚风拂过深海微蓝的星河",
                    words: [
                        LyricWord(startTimeMs: 12_000, durationMs: 3_500, text: "晚风拂过"),
                        LyricWord(startTimeMs: 15_500, durationMs: 4_500, text: "深海微蓝的"),
                        LyricWord(startTimeMs: 20_000, durationMs: 6_000, text: "星河")
                    ],
                    translation: "Evening breeze drifts across the deep blue galaxy"
                ),
                LyricLine(
                    startTimeMs: 30_000,
                    durationMs: 16_000,
                    text: "纯原生声场在耳畔轻轻流淌",
                    words: [
                        LyricWord(startTimeMs: 30_000, durationMs: 5_000, text: "纯原生声场"),
                        LyricWord(startTimeMs: 35_000, durationMs: 5_000, text: "在耳畔"),
                        LyricWord(startTimeMs: 40_000, durationMs: 6_000, text: "轻轻流淌")
                    ],
                    translation: "Pure native soundstage flows gently by your ear"
                ),
                LyricLine(
                    startTimeMs: 52_000,
                    durationMs: 18_000,
                    text: "每一个音符都泛起水彩般的光泽",
                    words: [
                        LyricWord(startTimeMs: 52_000, durationMs: 5_500, text: "每一个音符"),
                        LyricWord(startTimeMs: 57_500, durationMs: 6_000, text: "都泛起"),
                        LyricWord(startTimeMs: 63_500, durationMs: 6_500, text: "水彩般的光泽")
                    ],
                    translation: "Every single note shimmers with a watercolor glow"
                ),
                LyricLine(
                    startTimeMs: 74_000,
                    durationMs: 16_000,
                    text: "在逐字律动里听见夜色渐明",
                    words: [
                        LyricWord(startTimeMs: 74_000, durationMs: 8_000, text: "在逐字律动里"),
                        LyricWord(startTimeMs: 82_000, durationMs: 8_000, text: "听见夜色渐明")
                    ],
                    translation: "Hearing dawn break inside word-by-word rhythm"
                ),
                LyricLine(
                    startTimeMs: 96_000,
                    durationMs: 18_000,
                    text: "把此刻的旋律留给明天继续前行",
                    translation: "Keep this melody for tomorrow's journey"
                )
            ],
            rawText: "微风序曲 · Breeze Overture",
            isKrc: true
        )

        self.queue = [primarySong, secondSong, thirdSong]
        self.currentIndex = 0
        self.currentSong = primarySong
        self.durationMs = primarySong.durationMs
        self.positionMs = 64_500
        self.bufferedPositionMs = 180_000
        self.isPlaying = false
        self.isBuffering = false
        self.isFavorite = true
        self.commentCount = 128
        self.currentQualityLabel = "Hi-Res"
        self.lyricData = previewLyrics
        self.currentLyricIndex = previewLyrics.lineIndex(at: self.positionMs)
        self.currentCoverAccentHex = 0xFF2B8CFF
        self.currentCoverSecondaryHex = 0xFF00C4A7
    }

    // MARK: - Static Matching & Label Helpers

    public static func isSameSong(_ lhs: Song?, _ rhs: Song?) -> Bool {
        guard let lhs, let rhs else { return false }
        if !lhs.id.isEmpty && lhs.id == rhs.id { return true }
        let h1 = lhs.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let h2 = rhs.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !h1.isEmpty && h1 == h2 { return true }
        if lhs.isLocalSong && rhs.isLocalSong && !lhs.localUri.isEmpty && lhs.localUri == rhs.localUri {
            return true
        }
        return false
    }

    public static func songMatchKeys(for song: Song) -> [String] {
        var keys: [String] = []
        let h = song.hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !h.isEmpty { keys.append("h:\(h)") }
        if !song.hash128.isEmpty { keys.append("h:\(song.hash128.lowercased())") }
        if !song.hash320.isEmpty { keys.append("h:\(song.hash320.lowercased())") }
        if !song.hashFlac.isEmpty { keys.append("h:\(song.hashFlac.lowercased())") }
        if song.albumAudioId > 0 { keys.append("aa:\(song.albumAudioId)") }
        if !song.id.isEmpty { keys.append("id:\(song.id.lowercased())") }
        return keys
    }

    private static func resolveQualityBadge(for song: Song, actual: AudioQuality?) -> String {
        if song.isLocalSong {
            return song.localQualityBadgeLabel
        }
        if let actual {
            return actual.shortBadge
        }
        return song.highestQuality.shortBadge
    }

    private static func defaultQueueTitle(for sourceKey: String, isPersonalFm: Bool, fallbackSong: Song?) -> String {
        if isPersonalFm || sourceKey.contains("personal_fm") {
            return "猜你喜欢 · 私人 FM"
        }
        if sourceKey.hasPrefix("daily") { return "每日推荐" }
        if sourceKey.hasPrefix("rank:") { return "官方巅峰榜" }
        if sourceKey.hasPrefix("new_song:") { return "新歌速递" }
        if sourceKey.hasPrefix("radio:") { return "随心听电台" }
        if sourceKey.hasPrefix("local") { return "本地音乐" }
        if sourceKey.hasPrefix("cloud") { return "音乐云盘" }
        if sourceKey.hasPrefix("search") { return "搜索播放列表" }
        if let title = fallbackSong?.title, !title.isEmpty {
            return "播放队列 · \(title)"
        }
        return "播放队列"
    }
}
