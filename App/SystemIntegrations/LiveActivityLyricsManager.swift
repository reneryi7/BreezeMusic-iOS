import BreezeCore
import Foundation
import Observation

#if canImport(ActivityKit)
import ActivityKit
#endif

// MARK: - LiveActivityLyricsManager

/// Manages the optional Dynamic Island & Lock Screen Live Activity lyrics banner.
///
/// Key engineering safeguards:
/// - **Disabled by default**: requires explicit user opt-in in Settings / Lyric Controls;
/// - **Strict 3.5-second line-change throttler**: never pushes word-by-word frames, protecting
///   the app from exhausting iOS ActivityKit update budget limits;
/// - **Automatic pause convergence**: cleanly ends the Live Activity when playback stops,
///   when paused beyond `pauseAutoEndDelaySeconds`, or when the user disables the feature.
@Observable
@MainActor
public final class LiveActivityLyricsManager {
    public static let shared = LiveActivityLyricsManager()

    /// Minimum interval between lyric-line Live Activity updates to respect ActivityKit budgets.
    public static let minimumLineUpdateIntervalSeconds: TimeInterval = 3.5

    /// Delay after playback pauses before automatically dismissing the Live Activity banner.
    public static let pauseAutoEndDelaySeconds: TimeInterval = 90.0

    private static let enabledKey = "breeze_live_activity_lyrics_enabled_v1"

    public var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled {
                endAllActivitiesImmediately()
            } else if let song = currentSong, currentIsPlaying {
                startOrUpdateActivity(
                    song: song,
                    lyricLine: latestLyricLine,
                    translationLine: latestTranslationLine,
                    isPlaying: currentIsPlaying,
                    isFavorite: currentIsFavorite,
                    accentHex: currentAccentHex,
                    forceImmediate: true
                )
            }
        }
    }

    public private(set) var isActivityRunning: Bool = false
    public private(set) var areSystemLiveActivitiesEnabled: Bool = false
    public private(set) var lastUpdateDate: Date?
    public private(set) var statusDescription: String = "默认关闭（按需开启 · 换句 3.5s 智能节流）"

    #if canImport(ActivityKit)
    @ObservationIgnored private var currentActivity: Activity<BreezeLyricsActivityAttributes>?
    #endif

    @ObservationIgnored private var currentSong: Song?
    @ObservationIgnored private var latestLyricLine: String = ""
    @ObservationIgnored private var latestTranslationLine: String = ""
    @ObservationIgnored private var currentIsPlaying: Bool = false
    @ObservationIgnored private var currentIsFavorite: Bool = false
    @ObservationIgnored private var currentAccentHex: UInt32 = 0xFF2B8CFF

    @ObservationIgnored private var lastSentLine: String = ""
    @ObservationIgnored private var lastSentTranslation: String = ""
    @ObservationIgnored private var lastSentIsPlaying: Bool = false
    @ObservationIgnored private var lastSentIsFavorite: Bool = false
    @ObservationIgnored private var lastPushMonotonicDate: Date = .distantPast

    @ObservationIgnored private var deferredUpdateTask: Task<Void, Never>?
    @ObservationIgnored private var pauseCleanupTask: Task<Void, Never>?
    @ObservationIgnored private var restartTask: Task<Void, Never>?
    @ObservationIgnored private var activityGeneration: UInt64 = 0

    public init() {
        // Strictly disabled by default per architecture policy
        self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        refreshSystemAuthorizationStatus()
    }

    public func refreshSystemAuthorizationStatus() {
        #if canImport(ActivityKit)
        areSystemLiveActivitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        #else
        areSystemLiveActivitiesEnabled = false
        #endif
    }

    /// Primary entrypoint invoked by the player controller whenever track, playback state,
    /// favorite toggle, or active lyric line changes.
    public func handlePlaybackUpdate(
        song: Song?,
        lyricLine: String,
        translationLine: String = "",
        isPlaying: Bool,
        isFavorite: Bool,
        accentHex: UInt32 = 0xFF2B8CFF
    ) {
        let previousSongId = currentSong?.id
        let previousPlaying = currentIsPlaying
        let previousFavorite = currentIsFavorite

        currentSong = song
        latestLyricLine = lyricLine.trimmingCharacters(in: .whitespacesAndNewlines)
        latestTranslationLine = translationLine.trimmingCharacters(in: .whitespacesAndNewlines)
        currentIsPlaying = isPlaying
        currentIsFavorite = isFavorite
        currentAccentHex = accentHex

        guard isEnabled else {
            if isActivityRunning {
                endAllActivitiesImmediately()
            }
            return
        }

        guard let song else {
            endAllActivitiesImmediately()
            return
        }

        let songChanged = previousSongId != song.id
        let transportChanged = (previousPlaying != isPlaying) || (previousFavorite != isFavorite)

        if !isPlaying {
            schedulePauseAutoCleanup()
        } else {
            pauseCleanupTask?.cancel()
            pauseCleanupTask = nil
        }

        startOrUpdateActivity(
            song: song,
            lyricLine: latestLyricLine,
            translationLine: latestTranslationLine,
            isPlaying: isPlaying,
            isFavorite: isFavorite,
            accentHex: accentHex,
            forceImmediate: songChanged || transportChanged
        )
    }

    /// Immediately ends all active BreezeMusic Live Activities (e.g., playback stopped or user toggled off).
    public func endAllActivitiesImmediately() {
        activityGeneration &+= 1
        restartTask?.cancel()
        restartTask = nil
        deferredUpdateTask?.cancel()
        deferredUpdateTask = nil
        pauseCleanupTask?.cancel()
        pauseCleanupTask = nil

        #if canImport(ActivityKit)
        let activeRef = currentActivity
        currentActivity = nil
        isActivityRunning = false
        statusDescription = isEnabled ? "已暂停展示，播放歌曲时自动恢复" : "已关闭"

        Task {
            if let activeRef {
                await activeRef.end(nil, dismissalPolicy: .immediate)
            }
            for stale in Activity<BreezeLyricsActivityAttributes>.activities {
                await stale.end(nil, dismissalPolicy: .immediate)
            }
        }
        #else
        isActivityRunning = false
        #endif
    }

    // MARK: - Internal Throttled ActivityKit Synchronization

    private func startOrUpdateActivity(
        song: Song,
        lyricLine: String,
        translationLine: String,
        isPlaying: Bool,
        isFavorite: Bool,
        accentHex: UInt32,
        forceImmediate: Bool
    ) {
        #if canImport(ActivityKit)
        refreshSystemAuthorizationStatus()
        guard areSystemLiveActivitiesEnabled else {
            statusDescription = "系统设置中未允许微风音乐显示实时活动"
            return
        }

        let effectiveLine = lyricLine.isEmpty ? "\(song.title) · \(song.artist)" : lyricLine

        // If no activity exists or song identity changed, restart with fresh static attributes
        if currentActivity == nil || currentActivity?.attributes.songId != song.id {
            guard isPlaying else { return }
            restartActivityForNewSong(
                song: song,
                currentLine: effectiveLine,
                translationLine: translationLine,
                isPlaying: isPlaying,
                isFavorite: isFavorite,
                accentHex: accentHex
            )
            return
        }

        // Skip redundant payloads
        if effectiveLine == lastSentLine
            && translationLine == lastSentTranslation
            && isPlaying == lastSentIsPlaying
            && isFavorite == lastSentIsFavorite {
            return
        }

        let now = Date()
        let elapsed = now.timeIntervalSince(lastPushMonotonicDate)

        if forceImmediate || elapsed >= Self.minimumLineUpdateIntervalSeconds {
            deferredUpdateTask?.cancel()
            deferredUpdateTask = nil
            pushContentStateNow(
                currentLine: effectiveLine,
                translationLine: translationLine,
                isPlaying: isPlaying,
                isFavorite: isFavorite,
                accentHex: accentHex
            )
        } else {
            // Coalesce rapid line changes into a single update when the 3.5s throttle window opens
            let remaining = max(0.2, Self.minimumLineUpdateIntervalSeconds - elapsed)
            deferredUpdateTask?.cancel()
            deferredUpdateTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                guard let self, !Task.isCancelled, self.isEnabled, let activeSong = self.currentSong else {
                    return
                }
                let pendingLine = self.latestLyricLine.isEmpty
                    ? "\(activeSong.title) · \(activeSong.artist)"
                    : self.latestLyricLine
                self.pushContentStateNow(
                    currentLine: pendingLine,
                    translationLine: self.latestTranslationLine,
                    isPlaying: self.currentIsPlaying,
                    isFavorite: self.currentIsFavorite,
                    accentHex: self.currentAccentHex
                )
            }
        }
        #endif
    }

    #if canImport(ActivityKit)
    private func restartActivityForNewSong(
        song: Song,
        currentLine: String,
        translationLine: String,
        isPlaying: Bool,
        isFavorite: Bool,
        accentHex: UInt32
    ) {
        activityGeneration &+= 1
        let expectedGeneration = activityGeneration
        restartTask?.cancel()
        restartTask = nil
        deferredUpdateTask?.cancel()
        deferredUpdateTask = nil

        let previousActivity = currentActivity
        currentActivity = nil

        let attributes = BreezeLyricsActivityAttributes(
            songId: song.id,
            songTitle: song.title.isEmpty ? BreezeBuildInfo.appDisplayName : song.title,
            artist: song.artist.isEmpty ? "未知歌手" : song.artist,
            album: song.album
        )
        let state = BreezeLyricsActivityAttributes.ContentState(
            currentLine: currentLine,
            translationLine: translationLine,
            isPlaying: isPlaying,
            isFavorite: isFavorite,
            accentHex: accentHex
        )

        restartTask = Task { @MainActor [weak self] in
            if let previousActivity {
                await previousActivity.end(nil, dismissalPolicy: .immediate)
            }
            for stray in Activity<BreezeLyricsActivityAttributes>.activities where stray.attributes.songId != song.id {
                await stray.end(nil, dismissalPolicy: .immediate)
            }
            guard let self,
                  !Task.isCancelled,
                  self.activityGeneration == expectedGeneration,
                  self.isEnabled,
                  self.currentIsPlaying,
                  self.currentSong?.id == song.id else {
                return
            }

            do {
                let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))
                let created = try Activity<BreezeLyricsActivityAttributes>.request(
                    attributes: attributes,
                    content: content,
                    pushType: nil
                )
                guard !Task.isCancelled,
                      self.activityGeneration == expectedGeneration,
                      self.isEnabled,
                      self.currentSong?.id == song.id else {
                    await created.end(nil, dismissalPolicy: .immediate)
                    return
                }
                self.currentActivity = created
                self.isActivityRunning = true
                self.recordSentState(
                    line: currentLine,
                    translation: translationLine,
                    isPlaying: isPlaying,
                    isFavorite: isFavorite
                )
                self.statusDescription = "灵动岛歌词运行中（3.5s 换句节流保护）"
            } catch {
                self.isActivityRunning = false
                self.statusDescription = "启动实时活动失败：\(error.localizedDescription)"
            }
        }
    }

    private func pushContentStateNow(
        currentLine: String,
        translationLine: String,
        isPlaying: Bool,
        isFavorite: Bool,
        accentHex: UInt32
    ) {
        guard let activity = currentActivity else { return }
        let state = BreezeLyricsActivityAttributes.ContentState(
            currentLine: currentLine,
            translationLine: translationLine,
            isPlaying: isPlaying,
            isFavorite: isFavorite,
            accentHex: accentHex
        )
        recordSentState(
            line: currentLine,
            translation: translationLine,
            isPlaying: isPlaying,
            isFavorite: isFavorite
        )

        Task {
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))
            await activity.update(content)
        }
    }

    private func recordSentState(
        line: String,
        translation: String,
        isPlaying: Bool,
        isFavorite: Bool
    ) {
        lastSentLine = line
        lastSentTranslation = translation
        lastSentIsPlaying = isPlaying
        lastSentIsFavorite = isFavorite
        let now = Date()
        lastPushMonotonicDate = now
        lastUpdateDate = now
    }
    #endif

    private func schedulePauseAutoCleanup() {
        pauseCleanupTask?.cancel()
        pauseCleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.pauseAutoEndDelaySeconds * 1_000_000_000))
            guard let self, !Task.isCancelled, !self.currentIsPlaying else { return }
            self.endAllActivitiesImmediately()
        }
    }
}
