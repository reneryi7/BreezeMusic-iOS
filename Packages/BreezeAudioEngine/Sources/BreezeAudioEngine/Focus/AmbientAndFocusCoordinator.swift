import BreezeCore
import BreezeDspCore
import Foundation

/// Coordinates the 4-channel procedural Flow Ambient Sound Mixer and Pomodoro Focus Pod state machine.
///
/// Mirrors Android's `AmbientSoundManager` & `FocusPodManager`, upgraded to Apple's unified single
/// `AVAudioEngine` clock domain (zero dual-AudioTrack focus contention):
/// - Supports both "sync with music" and "standalone sleep/focus ambient" (keeping `AVAudioEngine`
///   and `AVAudioSession` active in background even when music is paused);
/// - Manages Pomodoro countdowns using monotonic uptime, China-timezone (`Asia/Shanghai`) daily stats
///   rollover, and lossless takeover/restoration of ambient state when a focus pod starts/stops.
@MainActor
public final class AmbientAndFocusCoordinator {
    public static let ambientStateRelativePath = "ambient_mixer_state_v1.json"
    public static let focusStateRelativePath = "focus_pod_persisted_v1.json"

    private struct PersistedFocusData: Codable {
        var statsDay: String
        var completedPodsToday: Int
        var totalFocusMinutesToday: Int
        var autoMixAmbient: Bool
        var autoPlaySceneMusic: Bool
        var selectedPreset: FocusPreset
    }

    private let store: AtomicFileStore
    private weak var playerEngine: BreezeAudioPlayerEngine?
    private weak var audioSessionController: AudioSessionController?
    private let ambientParamsSink: ((_ params: BreezeAmbientParams, _ keepEngineAliveForStandalone: Bool) -> Void)?
    private let chinaDayProvider: () -> String

    public private(set) var ambientState: AmbientMixerState
    public private(set) var focusState: FocusPodState

    private var isMusicCurrentlyPlaying: Bool = false
    private var currentDuckScale: Float = 1.0
    private var coexistWithAppMusic: Bool = false

    // Focus pod takeover bookkeeping
    private var podSessionSeq: UInt64 = 0
    nonisolated(unsafe) private var timerTask: Task<Void, Never>?
    nonisolated(unsafe) private var ambientSaveDebounceTask: Task<Void, Never>?
    private var currentStatsDay: String = ""
    private var hasUnsavedMinuteDelta: Bool = false
    private var ambientTakenOverByPod: Bool = false
    private var prePodSyncWithMusic: Bool?
    private var prePodMasterEnabled: Bool?

    // UI & Lifecycle callbacks
    public var onAmbientStateChanged: ((AmbientMixerState) -> Void)?
    public var onFocusStateChanged: ((FocusPodState) -> Void)?
    public var onPlaySceneRequested: ((_ sceneId: String) -> Void)?
    public var onFocusPodCompleted: ((_ preset: FocusPreset, _ completedPodsToday: Int, _ totalMinutesToday: Int) -> Void)?

    public init(
        store: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic")),
        playerEngine: BreezeAudioPlayerEngine? = nil,
        audioSessionController: AudioSessionController? = nil,
        ambientParamsSink: ((_ params: BreezeAmbientParams, _ keepEngineAliveForStandalone: Bool) -> Void)? = nil,
        chinaDayProvider: (() -> String)? = nil
    ) {
        self.store = store
        self.playerEngine = playerEngine
        self.audioSessionController = audioSessionController
        self.ambientParamsSink = ambientParamsSink
        self.chinaDayProvider = chinaDayProvider ?? { Self.currentChinaDayString() }

        let loadedAmbient = store.readCodable(AmbientMixerState.self, fromRelativePath: Self.ambientStateRelativePath)
            ?? AmbientMixerState()
        self.ambientState = loadedAmbient

        let todayStr = self.chinaDayProvider()
        self.currentStatsDay = todayStr
        if let savedFocus = store.readCodable(PersistedFocusData.self, fromRelativePath: Self.focusStateRelativePath) {
            let sameDay = (savedFocus.statsDay == todayStr)
            let preset = savedFocus.selectedPreset
            self.focusState = FocusPodState(
                isRunning: false,
                selectedPreset: preset,
                remainingSeconds: Int64(preset.minutes) * 60,
                totalSeconds: Int64(preset.minutes) * 60,
                autoMixAmbient: savedFocus.autoMixAmbient,
                autoPlaySceneMusic: savedFocus.autoPlaySceneMusic,
                completedPodsToday: sameDay ? max(0, savedFocus.completedPodsToday) : 0,
                totalFocusMinutesToday: sameDay ? max(0, savedFocus.totalFocusMinutesToday) : 0,
                activeTracks: Self.extractActiveTrackNames(from: loadedAmbient)
            )
            if !sameDay && !savedFocus.statsDay.isEmpty {
                persistFocusData()
            }
        } else {
            self.focusState = FocusPodState(
                activeTracks: Self.extractActiveTrackNames(from: loadedAmbient)
            )
        }
    }

    deinit {
        timerTask?.cancel()
        ambientSaveDebounceTask?.cancel()
    }

    // MARK: - Player & Session Sync Hooks

    public func attach(playerEngine: BreezeAudioPlayerEngine, audioSessionController: AudioSessionController? = nil) {
        self.playerEngine = playerEngine
        self.audioSessionController = audioSessionController
        pushAmbientParamsToEngine()
    }

    public func onMusicPlayStateChanged(isPlaying: Bool) {
        guard isMusicCurrentlyPlaying != isPlaying else { return }
        isMusicCurrentlyPlaying = isPlaying
        pushAmbientParamsToEngine()
    }

    public func onDuckGainChanged(_ gain: Float) {
        let clamped = min(max(gain, 0.05), 1.0)
        guard abs(currentDuckScale - clamped) > 0.001 else { return }
        currentDuckScale = clamped
        pushAmbientParamsToEngine()
    }

    // MARK: - Ambient Mixer Controls

    public func setAmbientMasterEnabled(_ enabled: Bool) {
        guard ambientState.masterEnabled != enabled else { return }
        ambientState.masterEnabled = enabled
        persistAmbientImmediate()
        syncAmbientDerivedStateAndPush()
    }

    public func setSyncWithMusic(_ sync: Bool) {
        guard ambientState.syncWithMusic != sync else { return }
        ambientState.syncWithMusic = sync
        persistAmbientImmediate()
        syncAmbientDerivedStateAndPush()
    }

    public func setChannelLevel(_ channel: AmbientSoundChannel, level: Float) {
        let clamped = min(max(level, 0), 1)
        switch channel {
        case .rain: ambientState.rainLevel = clamped
        case .vinyl: ambientState.vinylLevel = clamped
        case .campfire: ambientState.campfireLevel = clamped
        case .ocean: ambientState.oceanLevel = clamped
        }
        if clamped > 0.02 && !ambientState.masterEnabled {
            ambientState.masterEnabled = true
        }
        scheduleDebouncedAmbientPersist()
        syncAmbientDerivedStateAndPush()
    }

    public func applyQuickScene(_ sceneKey: String) {
        ambientState = ambientState.applyingQuickScene(sceneKey)
        persistAmbientImmediate()
        syncAmbientDerivedStateAndPush()
    }

    public var isAmbientActivelyAudible: Bool {
        ambientState.masterEnabled
            && ambientState.hasActiveChannel
            && (!ambientState.syncWithMusic || isMusicCurrentlyPlaying)
    }

    public var isStandaloneAmbientModeActive: Bool {
        ambientState.masterEnabled
            && ambientState.hasActiveChannel
            && !ambientState.syncWithMusic
            && !isMusicCurrentlyPlaying
    }

    // MARK: - Focus Pod Controls

    public func selectPreset(_ preset: FocusPreset) {
        guard !focusState.isRunning else { return }
        focusState.selectedPreset = preset
        focusState.totalSeconds = Int64(preset.minutes) * 60
        focusState.remainingSeconds = Int64(preset.minutes) * 60
        persistFocusData()
        onFocusStateChanged?(focusState)
    }

    public func setAutoMixAmbient(_ enabled: Bool) {
        focusState.autoMixAmbient = enabled
        persistFocusData()
        onFocusStateChanged?(focusState)
    }

    public func setAutoPlaySceneMusic(_ enabled: Bool) {
        focusState.autoPlaySceneMusic = enabled
        persistFocusData()
        onFocusStateChanged?(focusState)
    }

    /// Starts the Pomodoro focus timer, optionally taking over ambient mixer & requesting scene music.
    public func startFocusPod(durationOverrideSeconds: Int64? = nil) {
        let startDay = chinaDayProvider()
        let rolledOverAtStart = checkAndAdvanceStatsDay(to: startDay)

        podSessionSeq &+= 1
        let mySession = podSessionSeq
        timerTask?.cancel()
        timerTask = nil

        let preset = focusState.selectedPreset
        let durationSec = max(1, durationOverrideSeconds ?? (Int64(preset.minutes) * 60))
        let shouldAutoMix = focusState.autoMixAmbient
        let shouldAutoScene = focusState.autoPlaySceneMusic

        if rolledOverAtStart {
            focusState.completedPodsToday = 0
            focusState.totalFocusMinutesToday = 0
        }
        focusState.isRunning = true
        focusState.totalSeconds = durationSec
        focusState.remainingSeconds = durationSec

        if shouldAutoMix && !ambientTakenOverByPod {
            prePodSyncWithMusic = ambientState.syncWithMusic
            prePodMasterEnabled = ambientState.masterEnabled
            ambientTakenOverByPod = true
        }

        if rolledOverAtStart {
            persistFocusData()
        }
        onFocusStateChanged?(focusState)

        if shouldAutoMix {
            coexistWithAppMusic = shouldAutoScene
            ambientState.syncWithMusic = false
            ambientState = ambientState.applyingQuickScene(preset.ambientSceneKey)
            persistAmbientImmediate()
            syncAmbientDerivedStateAndPush()
        }
        if shouldAutoScene {
            onPlaySceneRequested?(preset.sceneId)
        }

        let startUptime = ProcessInfo.processInfo.systemUptime
        let endUptime = startUptime + Double(durationSec)

        timerTask = Task { @MainActor [weak self] in
            var recordedMinutes: Int64 = 0
            var lastPersistedMinutes: Int64 = 0

            while !Task.isCancelled {
                guard let self, self.podSessionSeq == mySession, self.focusState.remainingSeconds > 0 else {
                    return
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, self.podSessionSeq == mySession else { return }

                let nowUptime = ProcessInfo.processInfo.systemUptime
                let nextRemaining: Int64
                if nowUptime > startUptime {
                    let remDouble = max(0.0, endUptime - nowUptime)
                    nextRemaining = min(durationSec, Int64(ceil(remDouble)))
                } else {
                    nextRemaining = max(0, self.focusState.remainingSeconds - 1)
                }

                let elapsedMinutes = (durationSec - nextRemaining) / 60
                let deltaMinutes = Int(max(0, elapsedMinutes - recordedMinutes))
                if deltaMinutes > 0 {
                    recordedMinutes = elapsedMinutes
                }

                let tickDay = self.chinaDayProvider()
                let rolledOver = self.checkAndAdvanceStatsDay(to: tickDay)
                if rolledOver {
                    self.focusState.completedPodsToday = 0
                    self.focusState.totalFocusMinutesToday = 0
                }
                if deltaMinutes > 0 {
                    self.focusState.totalFocusMinutesToday += deltaMinutes
                    self.hasUnsavedMinuteDelta = true
                }
                self.focusState.remainingSeconds = nextRemaining

                if rolledOver || (recordedMinutes - lastPersistedMinutes) >= 5 {
                    lastPersistedMinutes = recordedMinutes
                    self.hasUnsavedMinuteDelta = false
                    self.persistFocusData()
                }
                self.onFocusStateChanged?(self.focusState)

                if nextRemaining <= 0 {
                    break
                }
            }

            guard let self, !Task.isCancelled, self.podSessionSeq == mySession else { return }
            self.completeFocusPod(preset: preset)
        }
    }

    /// Manually stops the running Pomodoro session, flushes unsaved minutes, and restores prior ambient state.
    public func stopFocusPod() {
        podSessionSeq &+= 1
        timerTask?.cancel()
        timerTask = nil

        if hasUnsavedMinuteDelta {
            hasUnsavedMinuteDelta = false
            persistFocusData()
        }

        let preset = focusState.selectedPreset
        focusState.isRunning = false
        focusState.totalSeconds = Int64(preset.minutes) * 60
        focusState.remainingSeconds = Int64(preset.minutes) * 60
        onFocusStateChanged?(focusState)

        releasePodAmbientTakeover()
    }

    // MARK: - Internal Focus Completion & Ambient Restoration

    private func completeFocusPod(preset: FocusPreset) {
        let finishDay = chinaDayProvider()
        let rolledOver = checkAndAdvanceStatsDay(to: finishDay)
        if rolledOver {
            focusState.completedPodsToday = 0
            focusState.totalFocusMinutesToday = 0
        }
        focusState.completedPodsToday += 1
        focusState.isRunning = false
        focusState.totalSeconds = Int64(preset.minutes) * 60
        focusState.remainingSeconds = Int64(preset.minutes) * 60
        hasUnsavedMinuteDelta = false
        timerTask = nil

        persistFocusData()
        onFocusStateChanged?(focusState)
        releasePodAmbientTakeover()
        onFocusPodCompleted?(preset, focusState.completedPodsToday, focusState.totalFocusMinutesToday)
    }

    private func releasePodAmbientTakeover() {
        guard ambientTakenOverByPod else { return }
        ambientTakenOverByPod = false
        coexistWithAppMusic = false

        if let restoreSync = prePodSyncWithMusic {
            ambientState.syncWithMusic = restoreSync
        }
        ambientState.masterEnabled = prePodMasterEnabled ?? false
        prePodSyncWithMusic = nil
        prePodMasterEnabled = nil

        persistAmbientImmediate()
        syncAmbientDerivedStateAndPush()
    }

    // MARK: - Ambient Engine Dispatch

    private func syncAmbientDerivedStateAndPush() {
        let names = Self.extractActiveTrackNames(from: ambientState)
        if focusState.activeTracks != names {
            focusState.activeTracks = names
            onFocusStateChanged?(focusState)
        }
        onAmbientStateChanged?(ambientState)
        pushAmbientParamsToEngine()
    }

    private func pushAmbientParamsToEngine() {
        let params = AudioEffectParameterMapper.mapAmbientParams(
            state: ambientState,
            isMusicPlaying: isMusicCurrentlyPlaying,
            duckScale: currentDuckScale
        )
        let keepAliveStandalone = isStandaloneAmbientModeActive
        if keepAliveStandalone {
            audioSessionController?.configurePlaybackSession(
                focusMode: audioSessionController?.status.focusMode ?? .exclusive
            )
        }
        if let sink = ambientParamsSink {
            sink(params, keepAliveStandalone)
        } else {
            playerEngine?.updateAmbientParams(params, keepEngineAliveForStandalone: keepAliveStandalone)
        }
    }

    // MARK: - Persistence & China Timezone Day Rollover

    private func scheduleDebouncedAmbientPersist() {
        ambientSaveDebounceTask?.cancel()
        ambientSaveDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.persistAmbientImmediate()
        }
    }

    private func persistAmbientImmediate() {
        ambientSaveDebounceTask?.cancel()
        ambientSaveDebounceTask = nil
        try? store.writeCodable(ambientState, toRelativePath: Self.ambientStateRelativePath)
    }

    private func persistFocusData() {
        let payload = PersistedFocusData(
            statsDay: currentStatsDay.isEmpty ? chinaDayProvider() : currentStatsDay,
            completedPodsToday: focusState.completedPodsToday,
            totalFocusMinutesToday: focusState.totalFocusMinutesToday,
            autoMixAmbient: focusState.autoMixAmbient,
            autoPlaySceneMusic: focusState.autoPlaySceneMusic,
            selectedPreset: focusState.selectedPreset
        )
        try? store.writeCodable(payload, toRelativePath: Self.focusStateRelativePath)
    }

    private func checkAndAdvanceStatsDay(to currentDay: String) -> Bool {
        let rolledOver = !currentStatsDay.isEmpty && currentStatsDay != currentDay
        currentStatsDay = currentDay
        return rolledOver
    }

    public static func currentChinaDayString(date: Date = Date()) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: date)
    }

    private static func extractActiveTrackNames(from state: AmbientMixerState) -> [String] {
        guard state.masterEnabled else { return [] }
        return AmbientSoundChannel.allCases.compactMap { ch in
            state.level(for: ch) > 0.02 ? ch.title : nil
        }
    }
}
