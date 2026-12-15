import AVFoundation
import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeRecommendation
import Observation
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - Playback & Local Library Preferences

/// 音质、播放控制与本地曲库设置持久快照。
public struct SettingsPlaybackPreferences: Codable, Hashable, Sendable {
    public var defaultOnlineQuality: AudioQuality
    public var cellularDataSaverEnabled: Bool
    public var cellularMaxQuality: AudioQuality
    public var volumeNormalizationEnabled: Bool
    public var antiClipEnabled: Bool
    public var crossfadeSeconds: Int
    public var autoResumeOnLaunch: Bool
    public var climaxPreviewEnabled: Bool
    public var audioFocusMode: AudioFocusMode
    public var pauseOnHeadphoneUnplug: Bool
    public var avrcpLockScreenLyricEnabled: Bool
    public var localCloudDefaultTab: LocalCloudDefaultTab
    public var localMissingLyricOnlineFillEnabled: Bool

    public init(
        defaultOnlineQuality: AudioQuality = .lossless,
        cellularDataSaverEnabled: Bool = true,
        cellularMaxQuality: AudioQuality = .high,
        volumeNormalizationEnabled: Bool = true,
        antiClipEnabled: Bool = true,
        crossfadeSeconds: Int = 0,
        autoResumeOnLaunch: Bool = true,
        climaxPreviewEnabled: Bool = false,
        audioFocusMode: AudioFocusMode = .exclusive,
        pauseOnHeadphoneUnplug: Bool = true,
        avrcpLockScreenLyricEnabled: Bool = true,
        localCloudDefaultTab: LocalCloudDefaultTab = .local,
        localMissingLyricOnlineFillEnabled: Bool = true
    ) {
        self.defaultOnlineQuality = defaultOnlineQuality
        self.cellularDataSaverEnabled = cellularDataSaverEnabled
        self.cellularMaxQuality = cellularMaxQuality
        self.volumeNormalizationEnabled = volumeNormalizationEnabled
        self.antiClipEnabled = antiClipEnabled
        self.crossfadeSeconds = min(max(crossfadeSeconds, 0), 12)
        self.autoResumeOnLaunch = autoResumeOnLaunch
        self.climaxPreviewEnabled = climaxPreviewEnabled
        self.audioFocusMode = audioFocusMode
        self.pauseOnHeadphoneUnplug = pauseOnHeadphoneUnplug
        self.avrcpLockScreenLyricEnabled = avrcpLockScreenLyricEnabled
        self.localCloudDefaultTab = localCloudDefaultTab
        self.localMissingLyricOnlineFillEnabled = localMissingLyricOnlineFillEnabled
    }
}

// MARK: - Decoupled Recommendation Binding Contract

/// 面向 `BreezeRecommendation` 的简洁值快照与动作回调绑定（零强耦合）。
public struct SettingsRecommendationBinding: Sendable {
    public var preference: RecommendationPreference
    public var tasteSummaryText: String
    public var learnedArtistCount: Int
    public var positiveEventCount: Int
    public var quickSkipCount: Int
    public var isSyncingCloud: Bool

    public var onUpdateMode: (@MainActor @Sendable (RecommendationMode) -> Void)?
    public var onToggleAutoRefill: (@MainActor @Sendable (Bool) -> Void)?
    public var onUpdateSongLangWeight: (@MainActor @Sendable (SongLangTag, PreferenceIntensity) -> String?)?
    public var onToggleStyleTag: (@MainActor @Sendable (StylePrefTag) -> Void)?
    public var onRemoveBlacklistedSong: (@MainActor @Sendable (BlacklistEntry) -> Void)?
    public var onRemoveBlacklistedSinger: (@MainActor @Sendable (BlacklistEntry) -> Void)?
    public var onResetTasteProfile: (@MainActor @Sendable () -> Void)?
    public var onRefreshFromCloud: (@MainActor @Sendable () async -> Void)?

    public init(
        preference: RecommendationPreference = RecommendationPreference(),
        tasteSummaryText: String = "随着听歌与红心行为积累，端侧将持续校准你的专属音乐品味。",
        learnedArtistCount: Int = 0,
        positiveEventCount: Int = 0,
        quickSkipCount: Int = 0,
        isSyncingCloud: Bool = false,
        onUpdateMode: (@MainActor @Sendable (RecommendationMode) -> Void)? = nil,
        onToggleAutoRefill: (@MainActor @Sendable (Bool) -> Void)? = nil,
        onUpdateSongLangWeight: (@MainActor @Sendable (SongLangTag, PreferenceIntensity) -> String?)? = nil,
        onToggleStyleTag: (@MainActor @Sendable (StylePrefTag) -> Void)? = nil,
        onRemoveBlacklistedSong: (@MainActor @Sendable (BlacklistEntry) -> Void)? = nil,
        onRemoveBlacklistedSinger: (@MainActor @Sendable (BlacklistEntry) -> Void)? = nil,
        onResetTasteProfile: (@MainActor @Sendable () -> Void)? = nil,
        onRefreshFromCloud: (@MainActor @Sendable () async -> Void)? = nil
    ) {
        self.preference = preference
        self.tasteSummaryText = tasteSummaryText
        self.learnedArtistCount = max(0, learnedArtistCount)
        self.positiveEventCount = max(0, positiveEventCount)
        self.quickSkipCount = max(0, quickSkipCount)
        self.isSyncingCloud = isSyncingCloud
        self.onUpdateMode = onUpdateMode
        self.onToggleAutoRefill = onToggleAutoRefill
        self.onUpdateSongLangWeight = onUpdateSongLangWeight
        self.onToggleStyleTag = onToggleStyleTag
        self.onRemoveBlacklistedSong = onRemoveBlacklistedSong
        self.onRemoveBlacklistedSinger = onRemoveBlacklistedSinger
        self.onResetTasteProfile = onResetTasteProfile
        self.onRefreshFromCloud = onRefreshFromCloud
    }
}

// MARK: - SettingsViewModel (@Observable @MainActor)

/// 设置中心聚合状态机：
/// - 统一管理外观主题、歌词/PiP/灵动岛、桌面小组件 AppGroup 同步、推荐偏好、音质与播控、
///   车载互联、分项缓存与上限热调整、iOS 8 项透明隐私权限（含下载合规门控）、VIP 守护与官方更新检测。
@Observable
@MainActor
public final class SettingsViewModel {
    private nonisolated static let permissionsFileName = "app_permissions_v1.json"
    private nonisolated static let lyricPrefsFileName = "lyric_display_prefs_v1.json"
    private nonisolated static let playbackPrefsFileName = "playback_settings_v1.json"
    private nonisolated static let localRecommendationPrefFileName = "recommendation_pref_fallback_v1.json"

    // MARK: - Core Observable States

    public var searchQuery: String = ""
    public var selectedCategory: SettingsCategory? = .appearance
    public var detailSubPagePath: [SettingsSubPageTarget] = []

    public var permissions: AppPermissionState
    public var lyricPreferences: LyricDisplayPreferences
    public var playbackPreferences: SettingsPlaybackPreferences
    public var widgetConfig: BreezeWidgetConfig
    public var widgetPreviewSnapshot: WidgetPlaybackSnapshot

    public var recommendationBinding: SettingsRecommendationBinding
    public var recommendationFeedbackMessage: String?

    public private(set) var cacheStats: DetailedCacheStats = DetailedCacheStats()
    public private(set) var audioCacheLimit: AudioCacheLimit = .gb1
    public private(set) var isRefreshingCache: Bool = false
    public private(set) var isClearingCache: Bool = false

    public private(set) var downloadSnapshot: MusicDownloadSnapshot = MusicDownloadSnapshot()
    public private(set) var updateCheckState: AppUpdateCheckState = .idle
    public var presentingUpdateInfo: AppReleaseUpdateInfo?

    public var toastMessage: String?

    // MARK: - Injected Services & Sub-ViewModels

    @ObservationIgnored public let themeManager: BreezeThemeManager
    @ObservationIgnored public let pipEngine: PipFloatingLyricEngine
    @ObservationIgnored public let liveActivityManager: LiveActivityLyricsManager
    @ObservationIgnored public let vipScheduler: VipBackgroundScheduler
    @ObservationIgnored public let carInterconnectViewModel: CarInterconnectViewModel
    @ObservationIgnored public let streamDiskCache: StreamDiskCache?
    @ObservationIgnored public let downloadService: MusicDownloadService?
    @ObservationIgnored public let updateService: AppUpdateService
    @ObservationIgnored private let settingsStore: AtomicFileStore

    // MARK: - Host Navigation & Bridge Callbacks

    @ObservationIgnored public var onOpenAudioEffectStudio: (() -> Void)?
    @ObservationIgnored public var onOpenCarDrivingModePreview: (() -> Void)?
    @ObservationIgnored public var onPermissionsChanged: ((AppPermissionState) -> Void)?
    @ObservationIgnored public var onPlaybackPreferencesChanged: ((SettingsPlaybackPreferences) -> Void)?
    @ObservationIgnored public var onLyricPreferencesChanged: ((LyricDisplayPreferences) -> Void)?
    @ObservationIgnored public var onFetchExternalCacheBreakdown: (@Sendable () async -> DetailedCacheStats)?
    @ObservationIgnored public var onClearExternalImageCache: (@Sendable () async -> Void)?
    @ObservationIgnored public var onClearExternalMetadataCache: (@Sendable () async -> Void)?
    @ObservationIgnored public var onClearExternalLyricCache: (@Sendable () async -> Void)?

    @ObservationIgnored nonisolated(unsafe) private var toastDismissTask: Task<Void, Never>?

    public init(
        themeManager: BreezeThemeManager? = nil,
        pipEngine: PipFloatingLyricEngine? = nil,
        liveActivityManager: LiveActivityLyricsManager? = nil,
        vipScheduler: VipBackgroundScheduler? = nil,
        carInterconnectViewModel: CarInterconnectViewModel? = nil,
        streamDiskCache: StreamDiskCache? = nil,
        downloadService: MusicDownloadService? = nil,
        updateService: AppUpdateService = .shared,
        recommendationBinding: SettingsRecommendationBinding? = nil,
        settingsStore: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/Settings")
        )
    ) {
        self.themeManager = themeManager ?? .shared
        self.pipEngine = pipEngine ?? .shared
        self.liveActivityManager = liveActivityManager ?? .shared
        self.vipScheduler = vipScheduler ?? .shared
        self.carInterconnectViewModel = carInterconnectViewModel
            ?? CarInterconnectViewModel(coordinator: CarSessionAudioCoordinator())
        self.streamDiskCache = streamDiskCache
        self.downloadService = downloadService
        self.updateService = updateService
        self.settingsStore = settingsStore

        let savedPermissions = settingsStore.readCodable(
            AppPermissionState.self,
            fromRelativePath: Self.permissionsFileName
        ) ?? AppPermissionState()
        self.permissions = savedPermissions

        let savedLyrics = settingsStore.readCodable(
            LyricDisplayPreferences.self,
            fromRelativePath: Self.lyricPrefsFileName
        ) ?? LyricDisplayPreferences()
        self.lyricPreferences = savedLyrics

        let savedPlayback = settingsStore.readCodable(
            SettingsPlaybackPreferences.self,
            fromRelativePath: Self.playbackPrefsFileName
        ) ?? SettingsPlaybackPreferences()
        self.playbackPreferences = savedPlayback

        self.widgetConfig = BreezeAppGroupBridge.shared.loadWidgetConfig()
        self.widgetPreviewSnapshot = BreezeAppGroupBridge.shared.loadWidgetSnapshot()

        if let recommendationBinding {
            self.recommendationBinding = recommendationBinding
        } else {
            let fallbackPref = settingsStore.readCodable(
                RecommendationPreference.self,
                fromRelativePath: Self.localRecommendationPrefFileName
            ) ?? RecommendationPreference()
            self.recommendationBinding = SettingsRecommendationBinding(preference: fallbackPref)
        }
    }

    deinit {
        toastDismissTask?.cancel()
    }

    // MARK: - Derived Search & Compliance Accessors

    public var isMusicDownloadEnabled: Bool {
        permissions.musicDownloadAndLyricSaveEnabled
    }

    public var filteredSearchEntries: [SettingsSearchEntry] {
        SettingsSearchCatalog.filter(
            rawQuery: searchQuery,
            musicDownloadEnabled: isMusicDownloadEnabled
        )
    }

    public func showToast(_ message: String) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - Permission Controls (With Real-Time Compliance Enforcement)

    public func setPermission(_ type: AppPermissionType, enabled: Bool) {
        let updated = permissions.withPermission(type, enabled: enabled)
        permissions = updated
        if let onPermissionsChanged {
            onPermissionsChanged(updated)
        } else {
            persistPermissions(updated)
        }

        switch type {
        case .musicDownloadAndLyricSave:
            if !enabled {
                if selectedCategory == .download {
                    selectedCategory = .permissions
                }
                detailSubPagePath.removeAll { $0 == .downloadHistory || $0 == .category(.download) }
                if let svc = downloadService {
                    Task { await svc.onPermissionRevoked(.musicDownloadAndLyricSave) }
                }
                showToast("已关闭并隐藏下载功能，进行中的任务已中止")
            } else {
                showToast("已开启「音乐下载与歌词保存」，设置页「下载管理」已显现")
            }

        case .networkAccess:
            if !enabled, let svc = downloadService {
                Task { await svc.onPermissionRevoked(.networkAccess) }
            }
            showToast(enabled ? "已恢复在线网络访问" : "已切换为纯离线模式")

        case .pipFloatingLyric:
            if !enabled {
                pipEngine.setEnabled(false)
            }

        case .backgroundPlaybackAndVip:
            if !enabled {
                vipScheduler.cancelScheduledRefresh()
            } else {
                vipScheduler.scheduleNextRefresh()
            }

        case .microphoneRecognition, .photoLibraryAdd, .localFilesAndBookmarks, .clipboardSmartDetect:
            break
        }
    }

    public func restoreDefaultCorePermissions() {
        let restored = permissions.restoringDefaultCorePermissions()
        permissions = restored
        if let onPermissionsChanged {
            onPermissionsChanged(restored)
        } else {
            persistPermissions(restored)
        }
        showToast("已恢复 7 项核心能力默认开启（保留下载开关状态）")
    }

    // MARK: - Appearance, Lyrics & Playback Updates

    public func updateLyricPreferences(_ transform: (inout LyricDisplayPreferences) -> Void) {
        var next = lyricPreferences
        transform(&next)
        lyricPreferences = next
        pipEngine.syncFromMainLyricPreferences(next)
        persistLyricPreferences(next)
        onLyricPreferencesChanged?(next)
    }

    public func updatePlaybackPreferences(_ transform: (inout SettingsPlaybackPreferences) -> Void) {
        var next = playbackPreferences
        transform(&next)
        next.crossfadeSeconds = min(max(next.crossfadeSeconds, 0), 12)
        playbackPreferences = next
        persistPlaybackPreferences(next)
        onPlaybackPreferencesChanged?(next)
    }

    // MARK: - Widget Studio App Groups Sync

    public func updateWidgetConfig(_ transform: (inout BreezeWidgetConfig) -> Void) {
        var next = widgetConfig
        transform(&next)
        next.backgroundAlpha = next.sanitizedBackgroundAlpha
        widgetConfig = next
        BreezeAppGroupBridge.shared.saveWidgetConfig(next)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    public func applyWidgetPreset(_ preset: BreezeWidgetPreset) {
        widgetConfig = preset.config
        BreezeAppGroupBridge.shared.saveWidgetConfig(preset.config)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        showToast("已应用「\(preset.label)」预设并同步至桌面小组件")
    }

    public func reloadWidgetPreviewSnapshot() {
        widgetPreviewSnapshot = BreezeAppGroupBridge.shared.loadWidgetSnapshot()
    }

    // MARK: - Recommendation Preference Actions

    public func updateRecommendationMode(_ mode: RecommendationMode) {
        var pref = recommendationBinding.preference
        pref.mode = mode
        recommendationBinding.preference = pref
        if let handler = recommendationBinding.onUpdateMode {
            handler(mode)
        } else {
            persistLocalRecommendationPreference(pref)
        }
        recommendationFeedbackMessage = "已切换为「\(mode.label)」推荐模式"
    }

    public func updateRecommendationAutoRefill(_ enabled: Bool) {
        var pref = recommendationBinding.preference
        pref.autoRefillEnabled = enabled
        recommendationBinding.preference = pref
        if let handler = recommendationBinding.onToggleAutoRefill {
            handler(enabled)
        } else {
            persistLocalRecommendationPreference(pref)
        }
    }

    public func updateSongLangWeight(tag: SongLangTag, intensity: PreferenceIntensity) {
        var pref = recommendationBinding.preference
        var proposed = pref.songLangWeights
        proposed[tag.code] = intensity.weight

        // 语种/形态防呆校验：不允许将 6 项主语种全部设为屏蔽
        let remainingLanguages = SongLangTag.languageTags.filter { lang in
            let w = proposed[lang.code] ?? PreferenceIntensity.default.weight
            return w > 0
        }
        if tag.isLanguage && remainingLanguages.isEmpty {
            recommendationFeedbackMessage = "请至少保留 1 种未屏蔽的音乐语种，避免推荐池为空"
            BreezeHaptics.warning()
            return
        }

        if let handler = recommendationBinding.onUpdateSongLangWeight {
            if let validationError = handler(tag, intensity), !validationError.isEmpty {
                recommendationFeedbackMessage = validationError
                BreezeHaptics.warning()
                return
            }
        }
        pref.songLangWeights = proposed
        recommendationBinding.preference = pref
        if recommendationBinding.onUpdateSongLangWeight == nil {
            persistLocalRecommendationPreference(pref)
        }
        recommendationFeedbackMessage = "「\(tag.label)」已调整为「\(intensity.label)」"
    }

    public func toggleStyleTag(_ tag: StylePrefTag) {
        var pref = recommendationBinding.preference
        if pref.enabledStyleIds.contains(tag.id) {
            pref.enabledStyleIds.remove(tag.id)
        } else {
            pref.enabledStyleIds.insert(tag.id)
        }
        recommendationBinding.preference = pref
        if let handler = recommendationBinding.onToggleStyleTag {
            handler(tag)
        } else {
            persistLocalRecommendationPreference(pref)
        }
    }

    public func removeBlacklistedSong(_ entry: BlacklistEntry) {
        recommendationBinding.preference.blacklistedSongs.removeAll { $0.id == entry.id }
        if let handler = recommendationBinding.onRemoveBlacklistedSong {
            handler(entry)
        } else {
            persistLocalRecommendationPreference(recommendationBinding.preference)
        }
        showToast("已将「\(entry.name)」移出歌曲黑名单")
    }

    public func removeBlacklistedSinger(_ entry: BlacklistEntry) {
        recommendationBinding.preference.blacklistedSingers.removeAll { $0.id == entry.id }
        if let handler = recommendationBinding.onRemoveBlacklistedSinger {
            handler(entry)
        } else {
            persistLocalRecommendationPreference(recommendationBinding.preference)
        }
        showToast("已将「\(entry.name)」移出歌手黑名单")
    }

    public func resetRecommendationTasteProfile() {
        recommendationBinding.learnedArtistCount = 0
        recommendationBinding.positiveEventCount = 0
        recommendationBinding.quickSkipCount = 0
        recommendationBinding.tasteSummaryText = "口味画像已净盘重置，接下来每次完整聆听都将重新塑造推荐结果。"
        recommendationBinding.onResetTasteProfile?()
        showToast("已完成端侧口味画像净盘重置")
    }

    // MARK: - Storage & Detailed Cache Stats

    public func refreshCacheStats() async {
        guard !isRefreshingCache else { return }
        isRefreshingCache = true
        defer { isRefreshingCache = false }

        let external = await onFetchExternalCacheBreakdown?()
        let urlCacheDisk = Int64(URLCache.shared.currentDiskUsage)
        let urlCacheMem = Int64(URLCache.shared.currentMemoryUsage)

        if let cache = streamDiskCache {
            let currentLimit = await cache.currentCacheLimit()
            audioCacheLimit = currentLimit
            cacheStats = await cache.detailedStats(
                imageDiskCacheBytes: external?.imageDiskCacheBytes ?? urlCacheDisk,
                imageMemoryCacheBytes: external?.imageMemoryCacheBytes ?? urlCacheMem,
                swrPlaylistDiskBytes: external?.swrPlaylistDiskBytes ?? 0,
                swrPlaylistCount: external?.swrPlaylistCount ?? 0,
                swrDiscoverBytes: external?.swrDiscoverBytes ?? 0,
                lyricCacheCount: external?.lyricCacheCount ?? 0,
                lyricEstimatedBytes: external?.lyricEstimatedBytes ?? 0,
                runtimeMetaCacheCount: external?.runtimeMetaCacheCount ?? 0,
                webViewAndTempBytes: external?.webViewAndTempBytes ?? Self.computeTempDirectoryBytes()
            )
        } else if let external {
            cacheStats = external
        } else {
            cacheStats = DetailedCacheStats(
                audioCacheBytes: 0,
                audioCachedKeysCount: 0,
                audioCacheMaxBytes: audioCacheLimit.maxBytes,
                imageDiskCacheBytes: urlCacheDisk,
                imageMemoryCacheBytes: urlCacheMem,
                webViewAndTempBytes: Self.computeTempDirectoryBytes()
            )
        }
    }

    public func setAudioCacheLimit(_ limit: AudioCacheLimit) async {
        audioCacheLimit = limit
        if let cache = streamDiskCache {
            await cache.setCacheLimit(limit)
        }
        await refreshCacheStats()
        showToast("音频分片缓存上限已热更新为 \(limit.label)")
    }

    public func clearAudioStreamCache() async {
        guard !isClearingCache else { return }
        isClearingCache = true
        defer { isClearingCache = false }
        if let cache = streamDiskCache {
            await cache.clearAudioCache()
        }
        await refreshCacheStats()
        showToast("已清理在线音频分片缓存")
    }

    public func clearImageCache() async {
        guard !isClearingCache else { return }
        isClearingCache = true
        defer { isClearingCache = false }
        URLCache.shared.removeAllCachedResponses()
        await onClearExternalImageCache?()
        await refreshCacheStats()
        showToast("已清理封面与图片缓存")
    }

    public func clearSwrAndLyricCache() async {
        guard !isClearingCache else { return }
        isClearingCache = true
        defer { isClearingCache = false }
        await onClearExternalMetadataCache?()
        await onClearExternalLyricCache?()
        await refreshCacheStats()
        showToast("已清理歌单元数据与歌词缓存")
    }

    public func clearAllCaches() async {
        guard !isClearingCache else { return }
        isClearingCache = true
        defer { isClearingCache = false }
        if let cache = streamDiskCache {
            await cache.clearAudioCache()
        }
        URLCache.shared.removeAllCachedResponses()
        await onClearExternalImageCache?()
        await onClearExternalMetadataCache?()
        await onClearExternalLyricCache?()
        Self.clearTempDirectoryFiles()
        await refreshCacheStats()
        showToast("已一键清空全部分项缓存")
    }

    // MARK: - Music Download Bridge (Only Active When Opted In)

    public func refreshDownloadSnapshot() async {
        guard let svc = downloadService else { return }
        downloadSnapshot = await svc.currentSnapshot()
    }

    public func updateDownloadConfig(_ transform: @escaping @Sendable (inout MusicDownloadConfig) -> Void) async {
        if let svc = downloadService {
            await svc.updateConfig(transform)
            downloadSnapshot = await svc.currentSnapshot()
        } else {
            var copy = downloadSnapshot.config
            transform(&copy)
            downloadSnapshot.config = copy
        }
    }

    public func setCustomDownloadDirectory(url: URL) async {
        guard let svc = downloadService else {
            downloadSnapshot.config.downloadDirectoryPath = url.path
            showToast("已更新下载导出目录")
            return
        }
        do {
            try await svc.setCustomDownloadDirectory(url: url)
            downloadSnapshot = await svc.currentSnapshot()
            showToast("已授权自定义导出目录：\(url.lastPathComponent)")
        } catch {
            showToast("目录授权失败：\(error.localizedDescription)")
        }
    }

    public func resetDownloadDirectoryToDefault() async {
        if let svc = downloadService {
            await svc.resetDownloadDirectoryToDefault()
            downloadSnapshot = await svc.currentSnapshot()
        } else {
            downloadSnapshot.config.customDirectoryBookmarkBase64 = ""
            downloadSnapshot.config.downloadDirectoryPath = MusicDownloadConfig.defaultAudioDownloadRelativePath
            downloadSnapshot.config.lyricDirectoryPath = MusicDownloadConfig.defaultLyricDownloadRelativePath
        }
        showToast("已恢复默认「文件」App 共享下载目录")
    }

    public func retryDownloadTask(taskId: String) async {
        guard let svc = downloadService else { return }
        _ = await svc.retryTask(taskId: taskId)
        downloadSnapshot = await svc.currentSnapshot()
    }

    public func cancelDownloadTask(taskId: String) async {
        guard let svc = downloadService else { return }
        await svc.cancelTask(taskId: taskId, reason: "用户手动取消下载")
        downloadSnapshot = await svc.currentSnapshot()
    }

    public func clearCompletedDownloadHistory() async {
        guard let svc = downloadService else { return }
        await svc.clearCompletedHistory()
        downloadSnapshot = await svc.currentSnapshot()
        showToast("已清空历史下载记录")
    }

    // MARK: - Official GitHub Release Update Checker

    public func checkForUpdates() async {
        guard updateCheckState != .checking else { return }
        updateCheckState = .checking
        let state = await updateService.checkForUpdate(
            currentVersion: BreezeBuildInfo.appVersion,
            networkPermissionEnabled: permissions.networkAccessEnabled
        )
        updateCheckState = state
        switch state {
        case .updateAvailable(let info):
            BreezeHaptics.success()
            presentingUpdateInfo = info
        case .upToDate(let current, _):
            BreezeHaptics.lightImpact()
            showToast("当前已是最新正式版 v\(current)")
        case .failed(let message):
            BreezeHaptics.warning()
            showToast(message)
        case .idle, .checking:
            break
        }
    }

    // MARK: - Persistence & Temp Directory Helpers

    private func persistPermissions(_ state: AppPermissionState) {
        let store = settingsStore
        Task.detached(priority: .utility) {
            try? store.writeCodable(state, toRelativePath: Self.permissionsFileName)
        }
    }

    private func persistLyricPreferences(_ prefs: LyricDisplayPreferences) {
        let store = settingsStore
        Task.detached(priority: .utility) {
            try? store.writeCodable(prefs, toRelativePath: Self.lyricPrefsFileName)
        }
    }

    private func persistPlaybackPreferences(_ prefs: SettingsPlaybackPreferences) {
        let store = settingsStore
        Task.detached(priority: .utility) {
            try? store.writeCodable(prefs, toRelativePath: Self.playbackPrefsFileName)
        }
    }

    private func persistLocalRecommendationPreference(_ pref: RecommendationPreference) {
        let store = settingsStore
        Task.detached(priority: .utility) {
            try? store.writeCodable(pref, toRelativePath: Self.localRecommendationPrefFileName)
        }
    }

    private nonisolated static func computeTempDirectoryBytes() -> Int64 {
        let fm = FileManager.default
        let tempURL = fm.temporaryDirectory
        guard let enumerator = fm.enumerator(
            at: tempURL,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else {
                continue
            }
            total += Int64(size)
        }
        return total
    }

    private nonisolated static func clearTempDirectoryFiles() {
        let fm = FileManager.default
        let tempURL = fm.temporaryDirectory
        guard let children = try? fm.contentsOfDirectory(at: tempURL, includingPropertiesForKeys: nil) else {
            return
        }
        for child in children {
            try? fm.removeItem(at: child)
        }
    }
}

// MARK: - SettingsRootView (iPhone NavigationStack + iPad Landscape NavigationSplitView)

/// 微风音乐设置中心入口：
/// - iPhone 及 iPad 竖屏/分屏：采用原生 `NavigationStack` + `List(.insetGrouped)` + 顶部 `.searchable` 同义词实时搜索；
/// - iPad 横屏宽屏 (`useMasterDetailSettings`)：自动切换为 `NavigationSplitView` 左右 Master-Detail 分栏；
/// - 严格执行下载合规门控：关闭下载权限时自动从主页分组与搜索结果中彻底隐藏「下载管理」与「最近下载记录」；
/// - 车载互联直接桥接手机端驾驶模式与蓝牙路由，无冗余平台碎片化引导项。
public struct SettingsRootView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout

    @Bindable public var viewModel: SettingsViewModel
    public var onDismiss: (() -> Void)?
    public var showsTrailingDismissButton: Bool

    @State private var activePhoneSubPage: SettingsSubPageTarget?

    public init(
        viewModel: SettingsViewModel,
        onDismiss: (() -> Void)? = nil,
        showsTrailingDismissButton: Bool = false
    ) {
        self.viewModel = viewModel
        self.onDismiss = onDismiss
        self.showsTrailingDismissButton = showsTrailingDismissButton
    }

    public var body: some View {
        Group {
            if adaptiveLayout.useMasterDetailSettings {
                iPadMasterDetailView
            } else {
                iPhoneSettingsContentView
            }
        }
        .toolbar(.visible, for: .navigationBar)
        .sheet(item: $viewModel.presentingUpdateInfo) { updateInfo in
            AppUpdateReleaseSheetView(updateInfo: updateInfo)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .overlay(alignment: .bottom) {
            if let toast = viewModel.toastMessage {
                Text(toast)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.82), in: Capsule())
                    .padding(.horizontal, 24)
                    .padding(.bottom, 26)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: viewModel.toastMessage)
        .onChange(of: viewModel.isMusicDownloadEnabled) { _, enabled in
            if !enabled {
                if activePhoneSubPage == .downloadHistory || activePhoneSubPage == .category(.download) {
                    activePhoneSubPage = nil
                }
                if viewModel.selectedCategory == .download {
                    viewModel.selectedCategory = .permissions
                }
            }
        }
    }

    // MARK: - iPhone / Compact Layout (Flat inside Host `NavigationStack`, Zero Nested Stacks)

    private var iPhoneSettingsContentView: some View {
        settingsListContent(isMasterSidebar: false)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showsTrailingDismissButton, let onDismiss {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") {
                            BreezeHaptics.lightImpact()
                            onDismiss()
                        }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("breeze.settings.done")
                    }
                }
            }
            .searchable(
                text: $viewModel.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索设置项"
            )
            .navigationDestination(item: $activePhoneSubPage) { target in
                destinationView(for: target)
            }
    }

    // MARK: - iPad Landscape Master-Detail (Flat Two-Pane inside Host `NavigationStack`)

    private var iPadMasterDetailView: some View {
        HStack(spacing: 0) {
            settingsListContent(isMasterSidebar: true)
                .frame(width: 340)

            Rectangle()
                .fill(palette.divider)
                .frame(width: 0.75)
                .ignoresSafeArea(edges: .vertical)

            Group {
                if let activeDetailTarget = viewModel.detailSubPagePath.last {
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Button {
                                BreezeHaptics.lightImpact()
                                viewModel.detailSubPagePath.removeAll()
                            } label: {
                                Label("返回\(activeDetailTarget.parentCategory.title)", systemImage: "chevron.backward")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(palette.brandPrimary)
                            }
                            .buttonStyle(.plain)
                            Spacer()
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(palette.elevatedCardSurface.opacity(0.65))

                        destinationView(for: activeDetailTarget)
                    }
                } else {
                    categoryDestinationView(for: resolvedDetailCategory())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $viewModel.searchQuery,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "搜索设置项"
        )
        .toolbar {
            if showsTrailingDismissButton, let onDismiss {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        BreezeHaptics.lightImpact()
                        onDismiss()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("breeze.settings.close")
                }
            }
        }
    }

    private func resolvedDetailCategory() -> SettingsCategory {
        if let current = viewModel.selectedCategory {
            if current.requiresDownloadPermission && !viewModel.isMusicDownloadEnabled {
                return .permissions
            }
            return current
        }
        return .appearance
    }

    // MARK: - Shared Categorized List + Live Search Results

    @ViewBuilder
    private func settingsListContent(isMasterSidebar: Bool) -> some View {
        let trimmedQuery = viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        List {
            if !trimmedQuery.isEmpty {
                searchResultsSection(entries: viewModel.filteredSearchEntries, isMasterSidebar: isMasterSidebar)
            } else {
                ForEach(SettingsGroup.allCases) { group in
                    let categories = SettingsCategory.visibleCategories(
                        in: group,
                        musicDownloadEnabled: viewModel.isMusicDownloadEnabled
                    )
                    Section {
                        ForEach(categories) { category in
                            categoryRowButton(category: category, isMasterSidebar: isMasterSidebar)
                        }
                    } header: {
                        Text(group.title)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.automatic)
    }

    @ViewBuilder
    private func searchResultsSection(entries: [SettingsSearchEntry], isMasterSidebar: Bool) -> some View {
        if entries.isEmpty {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(palette.textTertiary)
                    Text("未找到匹配的设置项")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                    Text("可尝试搜索「黑胶」「小组件」「灵动岛」「蓝牙」「缓存」「隐私」「更新」")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textTertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            }
        } else {
            Section("匹配结果（\(entries.count)）") {
                ForEach(entries) { entry in
                    Button {
                        BreezeHaptics.selection()
                        navigate(to: entry.target, isMasterSidebar: isMasterSidebar)
                    } label: {
                        HStack(spacing: 12) {
                            categoryIconBadge(for: entry.category)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                Text(entry.subtitle)
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(2)
                                Text(entry.breadcrumb)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(palette.brandPrimary)
                            }

                            Spacer(minLength: 6)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.textTertiary)
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func categoryRowButton(category: SettingsCategory, isMasterSidebar: Bool) -> some View {
        let isSelected = isMasterSidebar && resolvedDetailCategory() == category

        return Button {
            BreezeHaptics.selection()
            navigate(to: .category(category), isMasterSidebar: isMasterSidebar)
        } label: {
            HStack(spacing: 12) {
                categoryIconBadge(for: category)

                VStack(alignment: .leading, spacing: 2) {
                    Text(category.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isSelected ? palette.brandPrimary : palette.textPrimary)
                    Text(category.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if let trailingValue = trailingBadgeText(for: category) {
                    Text(trailingValue)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                }

                if !isMasterSidebar {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.textTertiary)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("breeze.settings.category.\(category.rawValue)")
        .listRowBackground(
            isSelected
                ? palette.brandPrimary.opacity(palette.isDark ? 0.16 : 0.10)
                : nil
        )
    }

    private func categoryIconBadge(for category: SettingsCategory) -> some View {
        let tint = iconAccentColor(for: category)
        return Image(systemName: category.symbolName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func iconAccentColor(for category: SettingsCategory) -> Color {
        switch category {
        case .appearance: return palette.brandPrimary
        case .lyrics: return palette.cyanAccent
        case .widgets: return palette.violetAccent
        case .recommendation: return palette.roseAccent
        case .audioQuality: return palette.mintAccent
        case .playbackControl: return palette.brandPrimaryDark
        case .carInterconnect: return palette.amberAccent
        case .storage: return Color(rgbHex: 0x3B82F6)
        case .download: return palette.mintAccent
        case .permissions: return Color(rgbHex: 0x10B981)
        case .vipGuardian: return palette.vipGold
        case .about: return Color(rgbHex: 0x64748B)
        }
    }

    private func trailingBadgeText(for category: SettingsCategory) -> String? {
        switch category {
        case .appearance:
            return viewModel.themeManager.themeMode.label
        case .audioQuality:
            return viewModel.playbackPreferences.defaultOnlineQuality.shortBadge
        case .storage:
            return viewModel.audioCacheLimit.label
        case .permissions:
            return "\(viewModel.permissions.enabledCount)/\(viewModel.permissions.totalCount)"
        case .vipGuardian:
            return viewModel.vipScheduler.isTodayAlreadyCompleted ? "今日已签" : "待签到"
        case .about:
            return "v\(BreezeBuildInfo.appVersion)"
        default:
            return nil
        }
    }

    // MARK: - Navigation Dispatcher

    private func navigate(to target: SettingsSubPageTarget, isMasterSidebar: Bool) {
        if target == .openAudioEffectStudio, let openStudio = viewModel.onOpenAudioEffectStudio {
            openStudio()
            return
        }
        if target == .openCarDrivingPreview, let openCar = viewModel.onOpenCarDrivingModePreview {
            openCar()
            return
        }

        if isMasterSidebar {
            viewModel.selectedCategory = target.parentCategory
            switch target {
            case .category:
                viewModel.detailSubPagePath = []
            case .downloadHistory, .changelog, .feedbackGuide, .openAudioEffectStudio, .openCarDrivingPreview:
                viewModel.detailSubPagePath = [target]
            }
        } else {
            activePhoneSubPage = target
        }
    }

    @ViewBuilder
    private func destinationView(for target: SettingsSubPageTarget) -> some View {
        switch target {
        case .category(let category):
            categoryDestinationView(for: category)
        case .downloadHistory:
            SettingsDownloadHistoryView(viewModel: viewModel)
        case .changelog:
            SettingsChangelogView()
        case .feedbackGuide:
            SettingsFeedbackGuideView(viewModel: viewModel)
        case .openAudioEffectStudio:
            SettingsAudioQualityView(viewModel: viewModel)
        case .openCarDrivingPreview:
            CarInterconnectSettingsView(
                viewModel: viewModel.carInterconnectViewModel,
                onEnterDrivingModePreview: viewModel.onOpenCarDrivingModePreview
            )
        }
    }

    @ViewBuilder
    private func categoryDestinationView(for category: SettingsCategory) -> some View {
        switch category {
        case .appearance:
            SettingsAppearanceView(viewModel: viewModel)
        case .lyrics:
            SettingsLyricsView(viewModel: viewModel)
        case .widgets:
            SettingsWidgetStudioView(viewModel: viewModel)
        case .recommendation:
            SettingsRecommendationPreferenceView(viewModel: viewModel)
        case .audioQuality:
            SettingsAudioQualityView(viewModel: viewModel)
        case .playbackControl:
            SettingsPlaybackControlView(viewModel: viewModel)
        case .carInterconnect:
            CarInterconnectSettingsView(
                viewModel: viewModel.carInterconnectViewModel,
                onEnterDrivingModePreview: viewModel.onOpenCarDrivingModePreview
            )
        case .storage:
            SettingsStorageAndCacheView(viewModel: viewModel)
        case .download:
            if viewModel.isMusicDownloadEnabled {
                SettingsDownloadView(viewModel: viewModel)
            } else {
                SettingsPermissionsView(viewModel: viewModel)
            }
        case .permissions:
            SettingsPermissionsView(viewModel: viewModel)
        case .vipGuardian:
            SettingsVipGuardianView(viewModel: viewModel)
        case .about:
            SettingsAboutAndFeedbackView(viewModel: viewModel)
        }
    }
}
