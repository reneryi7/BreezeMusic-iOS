import AVFoundation
import BreezeCore
import Foundation
import MediaPlayer
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Audio Route Port Descriptor (Testable Pure Model, Pure Native Audio Route)

/// Platform-agnostic descriptor extracted from `AVAudioSessionPortDescription`.
/// Pure native route detection relies exclusively on `.carAudio` hardware port
/// type and Bluetooth port names/UIDs classified by `BreezeCore.BluetoothDeviceClassifier`.
public struct AudioRoutePortDescriptor: Codable, Hashable, Sendable {
    public var portTypeRaw: String
    public var portName: String
    public var uid: String

    public init(portTypeRaw: String, portName: String, uid: String) {
        self.portTypeRaw = portTypeRaw
        self.portName = portName
        self.uid = uid
    }

    #if os(iOS) || os(tvOS) || os(visionOS)
    public init(port: AVAudioSessionPortDescription) {
        self.portTypeRaw = port.portType.rawValue
        self.portName = port.portName
        self.uid = port.uid
    }
    #endif

    public var isHardwareCarAudioPort: Bool {
        portTypeRaw == AVAudioSession.Port.carAudio.rawValue
    }

    public var isBluetoothAudioPort: Bool {
        portTypeRaw == AVAudioSession.Port.bluetoothA2DP.rawValue
            || portTypeRaw == AVAudioSession.Port.bluetoothHFP.rawValue
            || portTypeRaw == AVAudioSession.Port.bluetoothLE.rawValue
    }

    public var isUsbAudioPort: Bool {
        portTypeRaw == AVAudioSession.Port.usbAudio.rawValue
    }

    public var isHeadphoneOrExternalDAC: Bool {
        portTypeRaw == AVAudioSession.Port.headphones.rawValue
            || isUsbAudioPort
            || isBluetoothAudioPort
    }
}

// MARK: - AudioSessionController

public struct AudioSessionStatusSnapshot: Hashable, Sendable {
    public var focusMode: AudioFocusMode
    public var limitationNotice: String?
    public var isNavDuckingActive: Bool
    public var activeDuckGain: Float
    public var navSpectralDuckActive: Bool
    public var activeOutputPorts: [AudioRoutePortDescriptor]
    public var activeSampleRate: Double

    public init(
        focusMode: AudioFocusMode = .exclusive,
        limitationNotice: String? = nil,
        isNavDuckingActive: Bool = false,
        activeDuckGain: Float = 1.0,
        navSpectralDuckActive: Bool = false,
        activeOutputPorts: [AudioRoutePortDescriptor] = [],
        activeSampleRate: Double = 48_000.0
    ) {
        self.focusMode = focusMode
        self.limitationNotice = limitationNotice
        self.isNavDuckingActive = isNavDuckingActive
        self.activeDuckGain = activeDuckGain
        self.navSpectralDuckActive = navSpectralDuckActive
        self.activeOutputPorts = activeOutputPorts
        self.activeSampleRate = activeSampleRate
    }
}

/// Manages `AVAudioSession` category/mode/options, external USB-C DAC sample-rate matching,
/// call/WeChat voice interruptions, headphone disconnect auto-pause, and navigation
/// `silenceSecondaryAudioHintNotification` 350ms anti-breathing hold + 1.85 kHz spectral ducking.
@MainActor
public final class AudioSessionController {
    /// 350ms hold period preventing volume pumping between back-to-back navigation announcements.
    public static let navDuckReleaseHoldNanoseconds: UInt64 = 350_000_000

    public private(set) var status: AudioSessionStatusSnapshot = AudioSessionStatusSnapshot()
    public private(set) var isRecognitionSessionActive: Bool = false

    public var onInterruptionBegan: (() -> Void)?
    public var onInterruptionEndedShouldResume: (() -> Void)?
    public var onOldDeviceUnavailableAutoPause: (() -> Void)?
    public var onOutputPortsChanged: (([AudioRoutePortDescriptor], _ newlyAddedRoute: Bool) -> Void)?
    public var onDuckingChanged: ((_ gain: Float, _ spectralDuckActive: Bool) -> Void)?
    public var onMediaServicesReset: (() -> Void)?
    public var onStatusChanged: ((AudioSessionStatusSnapshot) -> Void)?

    /// Dynamic parameters provided by `CarSessionAudioCoordinator`.
    public var navDuckTargetGainProvider: () -> Float = { 0.28 }
    public var navSpectralDuckEnabledProvider: () -> Bool = { true }
    public var isCarModeActiveProvider: () -> Bool = { false }

    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var navDuckReleaseTask: Task<Void, Never>?
    private var lastConfiguredSampleRate: Double?
    private var lastConfiguredIOBufferDuration: TimeInterval = 0.005

    public init() {}

    deinit {
        navDuckReleaseTask?.cancel()
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    public func startObserving() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default

        observers.append(
            nc.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] note in
                let userInfo = note.userInfo
                let typeRaw = (userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                let optionsRaw = (userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
                Task { @MainActor [weak self] in
                    self?.handleInterruption(typeRaw: typeRaw, optionsRaw: optionsRaw)
                }
            }
        )

        observers.append(
            nc.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] note in
                let reasonRaw = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
                Task { @MainActor [weak self] in
                    self?.handleRouteChange(reasonRaw: reasonRaw)
                }
            }
        )

        observers.append(
            nc.addObserver(
                forName: AVAudioSession.silenceSecondaryAudioHintNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] note in
                let hintRaw = (note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? NSNumber)?.uintValue
                Task { @MainActor [weak self] in
                    self?.handleSecondaryAudioHint(hintRaw: hintRaw)
                }
            }
        )

        observers.append(
            nc.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.onMediaServicesReset?()
                }
            }
        )

        refreshCurrentRouteSnapshot(newlyAddedRoute: false)
    }

    public func stopObserving() {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
        observers.removeAll()
        navDuckReleaseTask?.cancel()
        navDuckReleaseTask = nil
    }

    /// Configures `AVAudioSession` for standard `.playback` (full Now Playing + Remote Commands)
    /// or experimental `.duck` / `.mix` coexistence with a full deactivation reset cycle.
    public func configurePlaybackSession(
        focusMode: AudioFocusMode,
        preferredSampleRate: Double? = nil,
        preferredIOBufferDuration: TimeInterval? = nil,
        forceResetSession: Bool = false
    ) {
        guard !isRecognitionSessionActive else { return }

        let session = AVAudioSession.sharedInstance()
        let modeChanged = status.focusMode != focusMode

        if modeChanged || forceResetSession {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }

        let options: AVAudioSession.CategoryOptions
        switch focusMode {
        case .exclusive:
            options = []
        case .duck:
            options = [.duckOthers]
        case .mix:
            options = [.mixWithOthers]
        }

        try? session.setCategory(.playback, mode: .default, options: options)

        if let sr = preferredSampleRate, sr >= 8_000.0 && sr <= 384_000.0 {
            lastConfiguredSampleRate = sr
            let currentPorts = currentOutputPorts()
            let hasUsbOrHiResPath = currentPorts.contains(where: { $0.isUsbAudioPort }) || sr >= 44_100.0
            if hasUsbOrHiResPath {
                try? session.setPreferredSampleRate(sr)
            }
        }

        if let ioDuration = preferredIOBufferDuration, ioDuration > 0 {
            lastConfiguredIOBufferDuration = ioDuration
            try? session.setPreferredIOBufferDuration(ioDuration)
        }

        try? session.setActive(true)

        status.focusMode = focusMode
        status.limitationNotice = focusMode.iosLimitationNotice
        status.activeSampleRate = session.sampleRate
        status.activeOutputPorts = currentOutputPorts()
        onStatusChanged?(status)
    }

    /// Applies background low-power IO buffer duration without interrupting active playback.
    public func updatePreferredIOBufferDuration(_ duration: TimeInterval) {
        guard !isRecognitionSessionActive else { return }
        lastConfiguredIOBufferDuration = duration
        try? AVAudioSession.sharedInstance().setPreferredIOBufferDuration(duration)
    }

    /// Temporarily yields the audio session to `.playAndRecord` + `.measurement` for audio recognition.
    public func beginRecognitionAudioSession() throws {
        isRecognitionSessionActive = true
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .measurement,
            options: [.defaultToSpeaker, .allowBluetoothA2DP]
        )
        try session.setPreferredIOBufferDuration(0.010)
        try session.setActive(true)
    }

    /// Immediately restores `.playback` routing after recognition completes, is interrupted, or enters background.
    public func endRecognitionAudioSessionAndRestorePlayback() {
        guard isRecognitionSessionActive else { return }
        isRecognitionSessionActive = false
        configurePlaybackSession(
            focusMode: status.focusMode,
            preferredSampleRate: lastConfiguredSampleRate,
            preferredIOBufferDuration: lastConfiguredIOBufferDuration,
            forceResetSession: true
        )
    }

    public func currentOutputPorts() -> [AudioRoutePortDescriptor] {
        AVAudioSession.sharedInstance().currentRoute.outputs.map { AudioRoutePortDescriptor(port: $0) }
    }

    // MARK: - Notification Handlers

    private func handleInterruption(typeRaw: UInt?, optionsRaw: UInt) {
        guard let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        switch type {
        case .began:
            onInterruptionBegan?()
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            if options.contains(.shouldResume) {
                try? AVAudioSession.sharedInstance().setActive(true)
                onInterruptionEndedShouldResume?()
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reasonRaw: UInt?) {
        let reason = reasonRaw.flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
        if reason == .oldDeviceUnavailable {
            onOldDeviceUnavailableAutoPause?()
        }
        let newlyAdded = (reason == .newDeviceAvailable)
        refreshCurrentRouteSnapshot(newlyAddedRoute: newlyAdded)
    }

    private func refreshCurrentRouteSnapshot(newlyAddedRoute: Bool) {
        let ports = currentOutputPorts()
        status.activeOutputPorts = ports
        status.activeSampleRate = AVAudioSession.sharedInstance().sampleRate
        onStatusChanged?(status)
        onOutputPortsChanged?(ports, newlyAddedRoute)
    }

    /// Testable handler for navigation / voice prompt secondary audio ducking with 350ms hold.
    public func handleSecondaryAudioHint(isSilenced: Bool) {
        navDuckReleaseTask?.cancel()
        navDuckReleaseTask = nil

        if isSilenced {
            let isCar = isCarModeActiveProvider()
            let targetGain = isCar
                ? min(max(navDuckTargetGainProvider(), 0.15), 0.50)
                : 0.30
            let useSpectral = isCar && navSpectralDuckEnabledProvider()
            status.isNavDuckingActive = true
            status.activeDuckGain = targetGain
            status.navSpectralDuckActive = useSpectral
            onDuckingChanged?(targetGain, useSpectral)
            onStatusChanged?(status)
        } else {
            // 350ms anti-breathing hold: keep ducked briefly across consecutive navigation clauses
            navDuckReleaseTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: Self.navDuckReleaseHoldNanoseconds)
                guard let self, !Task.isCancelled else { return }
                self.status.isNavDuckingActive = false
                self.status.activeDuckGain = 1.0
                self.status.navSpectralDuckActive = false
                self.onDuckingChanged?(1.0, false)
                self.onStatusChanged?(self.status)
            }
        }
    }

    private func handleSecondaryAudioHint(hintRaw: UInt?) {
        guard let hintRaw, let hint = AVAudioSession.SilenceSecondaryAudioHintType(rawValue: hintRaw) else {
            return
        }
        handleSecondaryAudioHint(isSilenced: hint == .begin)
    }
}

// MARK: - NowPlayingAndRemoteCommandController

/// Coordinates `MPNowPlayingInfoCenter` (1000P -> 480P -> 400P artwork + optional Bluetooth AVRCP lyric title)
/// and zero-latency `MPRemoteCommandCenter` callbacks (no artificial single-tap delay on AirPods/headsets).
@MainActor
public final class NowPlayingAndRemoteCommandController {
    /// Minimum interval between Bluetooth AVRCP title-lyric updates to prevent head-unit flicker.
    public static let minAvrcpLyricThrottleSec: TimeInterval = 0.90

    public var onPlay: (() -> Void)?
    public var onPause: (() -> Void)?
    public var onTogglePlayPause: (() -> Void)?
    public var onNextTrack: (() -> Void)?
    public var onPreviousTrack: (() -> Void)?
    public var onSeekToSeconds: ((TimeInterval) -> Void)?
    public var onToggleLike: ((Bool) -> Void)?
    public var onCycleRepeatMode: (() -> Void)?
    public var onToggleShuffleMode: (() -> Void)?

    private let artworkCache = BoundedLruCache<String, Data>(maxEntries: 32)
    private let artworkSession: URLSession
    private let redirectDelegate = SafeMediaRedirectDelegate(maxRedirects: 4)
    nonisolated(unsafe) private var artworkFetchTask: Task<Void, Never>?
    private var currentArtworkKey: String = ""
    #if canImport(UIKit)
    private var currentArtwork: MPMediaItemArtwork?
    #endif

    private var commandsRegistered: Bool = false
    private var currentSong: Song?
    private var currentIsPlaying: Bool = false
    private var currentPositionSec: TimeInterval = 0
    private var currentDurationSec: TimeInterval = 0
    private var currentPlaybackRate: Float = 1.0
    private var avrcpTitleOverride: String?
    private var lastAvrcpPushDate: Date = .distantPast

    public init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 20
        self.artworkSession = URLSession(configuration: cfg, delegate: redirectDelegate, delegateQueue: nil)
    }

    deinit {
        artworkFetchTask?.cancel()
    }

    /// Registers all `MPRemoteCommandCenter` handlers with 0ms pass-through latency.
    public func registerRemoteCommands() {
        guard !commandsRegistered else { return }
        commandsRegistered = true
        let cc = MPRemoteCommandCenter.shared()

        cc.playCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onPlay?() }
            return .success
        }

        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onPause?() }
            return .success
        }

        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onTogglePlayPause?() }
            return .success
        }

        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onNextTrack?() }
            return .success
        }

        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onPreviousTrack?() }
            return .success
        }

        cc.changePlaybackPositionCommand.isEnabled = true
        cc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let target = posEvent.positionTime
            Task { @MainActor [weak self] in self?.onSeekToSeconds?(target) }
            return .success
        }

        cc.likeCommand.isEnabled = true
        cc.likeCommand.localizedTitle = "我喜欢"
        cc.likeCommand.addTarget { [weak self] event in
            let nextLiked = !((event as? MPFeedbackCommandEvent)?.isNegative ?? false)
            Task { @MainActor [weak self] in self?.onToggleLike?(nextLiked) }
            return .success
        }

        cc.changeRepeatModeCommand.isEnabled = true
        cc.changeRepeatModeCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onCycleRepeatMode?() }
            return .success
        }

        cc.changeShuffleModeCommand.isEnabled = true
        cc.changeShuffleModeCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onToggleShuffleMode?() }
            return .success
        }
    }

    public func updateCommandFeedbackStates(isFavorite: Bool, playMode: PlayMode) {
        let cc = MPRemoteCommandCenter.shared()
        cc.likeCommand.isActive = isFavorite
        switch playMode {
        case .repeatAll:
            cc.changeRepeatModeCommand.currentRepeatType = .all
            cc.changeShuffleModeCommand.currentShuffleType = .off
        case .repeatOne:
            cc.changeRepeatModeCommand.currentRepeatType = .one
            cc.changeShuffleModeCommand.currentShuffleType = .off
        case .shuffle:
            cc.changeRepeatModeCommand.currentRepeatType = .all
            cc.changeShuffleModeCommand.currentShuffleType = .items
        }
    }

    /// Updates `MPNowPlayingInfoCenter` metadata, progress, and asynchronous multi-tier artwork (1000P -> 480P -> 400P).
    public func updateNowPlaying(
        song: Song?,
        isPlaying: Bool,
        positionMs: Int64,
        durationMs: Int64,
        playbackRate: Float = 1.0
    ) {
        let songChanged = currentSong?.id != song?.id
        currentSong = song
        currentIsPlaying = isPlaying
        currentPositionSec = Double(max(0, positionMs)) / 1000.0
        currentDurationSec = Double(max(0, durationMs)) / 1000.0
        currentPlaybackRate = playbackRate

        if !isPlaying || songChanged {
            avrcpTitleOverride = nil
        }

        guard let song else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }

        if songChanged {
            loadArtworkForSong(song)
        }
        publishNowPlayingInfo()
    }

    /// Updates optional Bluetooth AVRCP title lyric override while playing; restores original song title cleanly when disabled/paused.
    public func updateBluetoothAvrcpLyric(
        lyricLine: String?,
        isInterlude: Bool,
        interludeStyle: CarInterludeStyle,
        enabled: Bool,
        force: Bool = false
    ) {
        guard enabled, currentIsPlaying, let song = currentSong else {
            if avrcpTitleOverride != nil {
                avrcpTitleOverride = nil
                publishNowPlayingInfo()
            }
            return
        }

        let desiredTitle: String?
        if isInterlude {
            switch interludeStyle {
            case .breathingNotes:
                desiredTitle = "♪  •••  ♪"
            case .songTitleNotes:
                desiredTitle = "♪  \(song.title)  ♪"
            }
        } else {
            let trimmed = lyricLine?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            desiredTitle = trimmed.isEmpty ? nil : trimmed
        }

        guard desiredTitle != avrcpTitleOverride else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastAvrcpPushDate) < Self.minAvrcpLyricThrottleSec {
            return
        }
        avrcpTitleOverride = desiredTitle
        lastAvrcpPushDate = now
        publishNowPlayingInfo()
    }

    /// Generates ordered 1000P -> 480P -> 400P candidate URLs for Kugou / external covers.
    public static func buildArtworkCandidateURLs(rawCoverUrl: String) -> [URL] {
        let trimmed = rawCoverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.hasPrefix("file://"), let fileURL = URL(string: trimmed) {
            return [fileURL]
        }

        func replacingSize(_ raw: String, with size: String) -> String {
            var s = raw.replacingOccurrences(of: "{size}", with: size)
            for pattern in ["/100/", "/120/", "/150/", "/200/", "/240/", "/300/", "/400/", "/480/"] {
                if s.contains(pattern) {
                    s = s.replacingOccurrences(of: pattern, with: "/\(size)/")
                }
            }
            return s
        }

        let rawCandidates = [
            replacingSize(trimmed, with: "1000"),
            replacingSize(trimmed, with: "480"),
            replacingSize(trimmed, with: "400"),
            trimmed
        ]

        var seen = Set<String>()
        var urls: [URL] = []
        for cand in rawCandidates where seen.insert(cand).inserted {
            if SecurityGuards.isSafeExternalMediaUrl(cand), let u = URL(string: cand) {
                urls.append(u)
            }
        }
        return urls
    }

    private func loadArtworkForSong(_ song: Song) {
        let key = song.coverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key != currentArtworkKey else { return }
        currentArtworkKey = key
        artworkFetchTask?.cancel()
        artworkFetchTask = nil
        #if canImport(UIKit)
        currentArtwork = nil
        #endif

        guard !key.isEmpty else { return }

        if let cached = artworkCache.value(forKey: key) {
            applyArtworkData(cached)
            return
        }

        let candidates = Self.buildArtworkCandidateURLs(rawCoverUrl: key)
        guard !candidates.isEmpty else { return }

        artworkFetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for url in candidates {
                if Task.isCancelled { return }
                let data: Data?
                if url.isFileURL {
                    data = try? Data(contentsOf: url)
                } else {
                    var req = URLRequest(url: url)
                    req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
                    if let (fetched, resp) = try? await self.artworkSession.data(for: req),
                       let http = resp as? HTTPURLResponse,
                       (200 ... 299).contains(http.statusCode) {
                        data = fetched
                    } else {
                        data = nil
                    }
                }
                if let validData = data,
                   validData.count > 256,
                   SecurityGuards.isSafeImagePayload(validData) {
                    self.artworkCache.put(validData, forKey: key)
                    if self.currentArtworkKey == key {
                        self.applyArtworkData(validData)
                        self.publishNowPlayingInfo()
                    }
                    return
                }
            }
        }
    }

    private func applyArtworkData(_ data: Data) {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return }
        currentArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        #endif
    }

    private func publishNowPlayingInfo() {
        guard let song = currentSong else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: avrcpTitleOverride ?? song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyAlbumTitle: song.album,
            MPMediaItemPropertyPlaybackDuration: currentDurationSec,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentPositionSec,
            MPNowPlayingInfoPropertyPlaybackRate: currentIsPlaying ? Double(currentPlaybackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(currentPlaybackRate)
        ]
        #if canImport(UIKit)
        if let artwork = currentArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        #endif
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

// MARK: - CarSessionAudioCoordinator (Pure Route + Bluetooth 4-Way + Snapshot Self-Healing)

private struct PersistedCarSettings: Codable, Sendable {
    var featureEnabled: Bool = true
    var cabinAcousticMode: CarCabinAcousticMode = .driverSweetSpot
    var smartNavDuckingEnabled: Bool = true
    var navDuckingTargetGain: Float = 0.28
    var navSpectralDuckingEnabled: Bool = true
    var carBluetoothLyricEnabled: Bool = false
    var carInterludeStyle: CarInterludeStyle = .breathingNotes
    var carLyricOffsetMs: Int64 = -250
    var autoPlayOnCarConnect: Bool = false
    var knownDevices: [CarBluetoothDeviceRecord] = []
}

/// Manages phone-side driving mode detection via `AVAudioSession.routeChangeNotification`
/// (`.carAudio` hardware port & Bluetooth A2DP/HFP/LE ports classified by `BluetoothDeviceClassifier`),
/// 64-bit cabin acoustic overlays, and atomic persistence + cold-start self-healing restore of `PreCarEverydaySnapshot`.
@MainActor
public final class CarSessionAudioCoordinator {
    private static let settingsFileName = "car_interconnect_settings_v1.json"
    private static let pendingSnapshotFileName = "pre_car_everyday_snapshot_v1.json"

    public private(set) var state: CarInterconnectState = CarInterconnectState()

    /// Callbacks bridging to the mastering player engine & audio effect store.
    public var currentEverydayConfigProvider: (() -> (effect: AudioEffectConfig, focusMode: AudioFocusMode))?
    public var onApplyCarCabinOverlay: ((CarCabinDspOverlay) -> Void)?
    public var onSetTransientCarVolumeNormalization: ((Bool) -> Void)?
    public var onRestoreEverydaySnapshot: ((PreCarEverydaySnapshot, AudioEffectConfig, AudioFocusMode) -> Void)?
    public var onCarModeChanged: ((Bool) -> Void)?
    public var onTriggerAutoPlayOnCarConnect: (() -> Void)?
    public var onStateChanged: ((CarInterconnectState) -> Void)?

    private let store: AtomicFileStore
    private var pendingSnapshot: PreCarEverydaySnapshot?
    private var temporarilyDismissedKeys = Set<String>()
    private var userManuallyModifiedVolNormInCarSession: Bool = false

    public init(store: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic/CarSession"))) {
        self.store = store
        loadPersistedState()
    }

    /// Performs cold-start self-healing check: if no car device is connected while a persisted everyday
    /// snapshot remains on disk (e.g., app was terminated in car), immediately restores the user's everyday DSP settings.
    public func performColdStartEvaluation(currentPorts: [AudioRoutePortDescriptor]) {
        updateConnectedOutputPorts(currentPorts, newlyAddedRoute: false, isInitialBoot: true)
    }

    /// Re-evaluates active audio route outputs from `AVAudioSession.currentRoute.outputs`.
    public func updateConnectedOutputPorts(
        _ ports: [AudioRoutePortDescriptor],
        newlyAddedRoute: Bool = false,
        isInitialBoot: Bool = false
    ) {
        let sinks: [ConnectedBluetoothAudioSink] = ports.compactMap { port in
            guard port.isHardwareCarAudioPort || port.isBluetoothAudioPort else { return nil }
            let cleanName = port.portName.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = cleanName.isEmpty ? (port.isHardwareCarAudioPort ? "车载音频" : "蓝牙音频设备") : cleanName
            let key = BluetoothDeviceClassifier.normalizeDeviceKey(portUID: port.uid, displayName: displayName)
            let classified = BluetoothDeviceClassifier.classify(
                displayName: displayName,
                isHardwareCarAudioPort: port.isHardwareCarAudioPort
            )
            return ConnectedBluetoothAudioSink(
                deviceKey: key,
                displayName: displayName,
                portUID: port.uid,
                isHardwareCarAudioPort: port.isHardwareCarAudioPort,
                detectedCategory: classified.category,
                detectedReason: classified.reason
            )
        }

        state.currentBluetoothSinks = sinks
        evaluateAndApplySession(newlyAddedRoute: newlyAddedRoute, isInitialBoot: isInitialBoot)
    }

    public func setFeatureEnabled(_ enabled: Bool) {
        state.featureEnabled = enabled
        if enabled {
            temporarilyDismissedKeys.removeAll()
        }
        persistSettings()
        evaluateAndApplySession(newlyAddedRoute: false, isInitialBoot: false)
    }

    public func setManualDrivingModeActive(_ active: Bool) {
        state.manualPreviewActive = active
        evaluateAndApplySession(newlyAddedRoute: false, isInitialBoot: false)
    }

    public func setCabinAcousticMode(_ mode: CarCabinAcousticMode) {
        state.cabinAcousticMode = mode
        persistSettings()
        if state.isCarModeActive {
            applyActiveCabinOverlay()
        }
        onStateChanged?(state)
    }

    public func setDeviceClassification(
        deviceKey: String,
        displayName: String,
        portUID: String = "",
        classification: CarDeviceClassification
    ) {
        let normalizedKey = deviceKey.isEmpty
            ? BluetoothDeviceClassifier.normalizeDeviceKey(portUID: portUID, displayName: displayName)
            : deviceKey
        if classification == .confirmedCar {
            temporarilyDismissedKeys.remove(normalizedKey)
        }
        let record = CarBluetoothDeviceRecord(
            deviceKey: normalizedKey,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "车载蓝牙设备" : displayName,
            portUID: portUID,
            classification: classification
        )
        state.knownDevices = [record] + state.knownDevices.filter {
            $0.deviceKey != normalizedKey && (portUID.isEmpty || $0.portUID.caseInsensitiveCompare(portUID) != .orderedSame)
        }
        state.pendingPromptCandidate = nil
        persistSettings()
        evaluateAndApplySession(newlyAddedRoute: false, isInitialBoot: false)
    }

    public func removeKnownDevice(deviceKey: String) {
        temporarilyDismissedKeys.remove(deviceKey)
        state.knownDevices.removeAll { $0.deviceKey == deviceKey }
        persistSettings()
        evaluateAndApplySession(newlyAddedRoute: false, isInitialBoot: false)
    }

    public func disconnectCurrentCarSessionTemporarily() {
        state.manualPreviewActive = false
        for sink in state.currentBluetoothSinks where isSinkEffectiveCar(sink) {
            temporarilyDismissedKeys.insert(sink.deviceKey)
        }
        evaluateAndApplySession(newlyAddedRoute: false, isInitialBoot: false)
    }

    public func setSmartNavDuckingEnabled(_ enabled: Bool) {
        state.smartNavDuckingEnabled = enabled
        persistSettings()
        onStateChanged?(state)
    }

    public func setNavDuckingTargetGain(_ gain: Float) {
        state.navDuckingTargetGain = min(max(gain, 0.15), 0.50)
        persistSettings()
        onStateChanged?(state)
    }

    public func setNavSpectralDuckingEnabled(_ enabled: Bool) {
        state.navSpectralDuckingEnabled = enabled
        persistSettings()
        onStateChanged?(state)
    }

    public func setCarBluetoothLyricEnabled(_ enabled: Bool) {
        state.carBluetoothLyricEnabled = enabled
        persistSettings()
        onStateChanged?(state)
    }

    public func setCarInterludeStyle(_ style: CarInterludeStyle) {
        state.carInterludeStyle = style
        persistSettings()
        onStateChanged?(state)
    }

    public func setCarLyricOffsetMs(_ offsetMs: Int64) {
        state.carLyricOffsetMs = min(max(offsetMs, -5_000), 5_000)
        persistSettings()
        onStateChanged?(state)
    }

    public func setAutoPlayOnCarConnect(_ enabled: Bool) {
        state.autoPlayOnCarConnect = enabled
        persistSettings()
        onStateChanged?(state)
    }

    /// Preserves the user's manual volume-normalization override across cabin switches and car exit.
    public func notifyUserManuallyChangedVolumeNormalization(_ enabled: Bool) {
        guard state.isCarModeActive else { return }
        userManuallyModifiedVolNormInCarSession = true
        if var snap = pendingSnapshot, snap.volumeNormalization != enabled {
            snap.volumeNormalization = enabled
            pendingSnapshot = snap
            try? store.writeCodable(snap, toRelativePath: Self.pendingSnapshotFileName)
        }
    }

    public func isSinkEffectiveCar(_ sink: ConnectedBluetoothAudioSink) -> Bool {
        if let matched = matchingRecord(for: sink) {
            return matched.classification == .confirmedCar
        }
        return sink.isHardwareCarAudioPort || sink.detectedCategory == .carHeadUnit
    }

    public var hasPendingEverydaySnapshot: Bool {
        pendingSnapshot != nil
    }

    /// Reconstructs an `AudioEffectConfig` from a persisted `PreCarEverydaySnapshot`.
    public static func restoreEffectConfig(
        from snapshot: PreCarEverydaySnapshot,
        baseConfig: AudioEffectConfig = AudioEffectConfig()
    ) -> AudioEffectConfig {
        var config = baseConfig
        config.isEnabled = snapshot.effectEnabled
        config.currentPreset = EffectPreset(rawValue: snapshot.presetName) ?? .off
        config.bassBoostStrength = snapshot.bassBoost
        config.bassPunchStrength = snapshot.bassPunch
        config.bassCutoffHz = snapshot.bassCutoffHz
        config.virtualizerStrength = snapshot.virt
        config.soundstageDepthStrength = snapshot.depth
        config.crossfeedStrength = snapshot.crossfeed
        config.vocalClarityStrength = snapshot.clarity
        config.deEsserStrength = snapshot.deEsser
        config.trebleAirStrength = snapshot.air
        config.analogWarmthStrength = snapshot.warmth
        config.transientAttackStrength = snapshot.transientAttack
        config.surroundRotationSpeed = snapshot.rotSpeed
        config.loudnessGainMb = snapshot.loudness
        config.preampGainDb = snapshot.preampDb
        config.channelBalance = snapshot.channelBalance
        config.antiClippingEnabled = snapshot.antiClip
        config.equalLoudnessCompensation = snapshot.eqLoudness
        config.volumeNormalizationEnabled = snapshot.volumeNormalization
        config.reverbMode = ReverbMode(rawValue: snapshot.reverbName) ?? .none
        config.reverbWetMix = snapshot.reverbWet
        config.reverbPreDelayMs = snapshot.reverbPreDelay
        config.reverbDamping = snapshot.reverbDamp
        if snapshot.bandLevels.count == 5 {
            config.bandLevels = snapshot.bandLevels
        }
        if snapshot.tenBandLevels.count == 10 {
            config.tenBandLevels = snapshot.tenBandLevels
        }
        if snapshot.tenBandQFactors.count == 10 {
            config.tenBandQFactors = snapshot.tenBandQFactors
        }
        if snapshot.tenBandCenterHz.count == 10 {
            config.tenBandCenterHz = snapshot.tenBandCenterHz
        }
        let parsedTypes = snapshot.tenBandFilterTypeNames.compactMap { PeqFilterType(rawValue: $0) }
        if parsedTypes.count == 10 {
            config.tenBandFilterTypes = parsedTypes
        }
        config.highPassCutoffHz = snapshot.highPassCutoffHz
        config.lowPassCutoffHz = snapshot.lowPassCutoffHz
        config.isAbBypassActive = false
        return config
    }

    // MARK: - Internal Session State Machine

    private func evaluateAndApplySession(newlyAddedRoute: Bool, isInitialBoot: Bool) {
        let wasActive = state.isCarModeActive

        if !state.featureEnabled {
            deactivateCarSession(clearManualPreview: true)
            return
        }

        // Prune temporary dismissal tokens for disconnected devices so re-entering the car auto-activates again
        let activeKeys = Set(state.currentBluetoothSinks.map(\.deviceKey))
        temporarilyDismissedKeys.formIntersection(activeKeys)

        let activeCarSink = state.currentBluetoothSinks.first { sink in
            !temporarilyDismissedKeys.contains(sink.deviceKey) && isSinkEffectiveCar(sink)
        }

        let targetSource: CarConnectionSource
        let targetName: String
        if let sink = activeCarSink {
            targetSource = sink.isHardwareCarAudioPort ? .wiredCarAudio : .confirmedBluetooth
            targetName = sink.displayName
        } else if state.manualPreviewActive {
            targetSource = .manualDrivingMode
            targetName = "手机驾驶模式"
        } else {
            targetSource = .none
            targetName = ""
        }

        if targetSource != .none {
            if !wasActive {
                userManuallyModifiedVolNormInCarSession = false
            }
            captureEverydaySnapshotIfNeeded()
            state.isCarModeActive = true
            state.activeConnectionSource = targetSource
            state.activeCarDeviceName = targetName
            state.pendingPromptCandidate = nil
            applyActiveCabinOverlay()
            onStateChanged?(state)

            if !wasActive {
                onCarModeChanged?(true)
                if !isInitialBoot && newlyAddedRoute && state.autoPlayOnCarConnect
                    && (targetSource == .confirmedBluetooth || targetSource == .wiredCarAudio) {
                    onTriggerAutoPlayOnCarConnect?()
                }
            }
        } else {
            deactivateCarSession(clearManualPreview: false)
        }
    }

    private func deactivateCarSession(clearManualPreview: Bool) {
        let wasActive = state.isCarModeActive
        if clearManualPreview {
            state.manualPreviewActive = false
        }
        state.isCarModeActive = false
        state.activeConnectionSource = .none
        state.activeCarDeviceName = ""
        state.pendingPromptCandidate = nil

        if wasActive {
            onApplyCarCabinOverlay?(.disabled)
        }
        consumeAndRestoreEverydaySnapshotIfPresent()
        onStateChanged?(state)

        if wasActive {
            onCarModeChanged?(false)
        }
    }

    private func applyActiveCabinOverlay() {
        let overlay = CarCabinDspOverlay.forMode(state.cabinAcousticMode, active: true)
        onApplyCarCabinOverlay?(overlay)

        if !userManuallyModifiedVolNormInCarSession {
            if state.cabinAcousticMode != .directBypass {
                onSetTransientCarVolumeNormalization?(true)
            } else if let snap = pendingSnapshot {
                onSetTransientCarVolumeNormalization?(snap.volumeNormalization)
            }
        }
    }

    private func captureEverydaySnapshotIfNeeded() {
        // Never overwrite an unreturned everyday snapshot (e.g. switching between car Bluetooth ports)
        if pendingSnapshot != nil { return }
        if let onDisk = store.readCodable(PreCarEverydaySnapshot.self, fromRelativePath: Self.pendingSnapshotFileName),
           onDisk.isValid {
            pendingSnapshot = onDisk
            return
        }
        guard let current = currentEverydayConfigProvider?() else { return }
        let dsp = current.effect
        let snapshot = PreCarEverydaySnapshot(
            effectEnabled: dsp.isEnabled,
            presetName: dsp.currentPreset.rawValue,
            bassBoost: dsp.bassBoostStrength,
            bassPunch: dsp.bassPunchStrength,
            bassCutoffHz: dsp.bassCutoffHz,
            virt: dsp.virtualizerStrength,
            depth: dsp.soundstageDepthStrength,
            crossfeed: dsp.crossfeedStrength,
            clarity: dsp.vocalClarityStrength,
            deEsser: dsp.deEsserStrength,
            air: dsp.trebleAirStrength,
            warmth: dsp.analogWarmthStrength,
            transientAttack: dsp.transientAttackStrength,
            rotSpeed: dsp.surroundRotationSpeed,
            loudness: dsp.loudnessGainMb,
            preampDb: dsp.preampGainDb,
            channelBalance: dsp.channelBalance,
            antiClip: dsp.antiClippingEnabled,
            eqLoudness: dsp.equalLoudnessCompensation,
            volumeNormalization: dsp.volumeNormalizationEnabled,
            reverbName: dsp.reverbMode.rawValue,
            reverbWet: dsp.reverbWetMix,
            reverbPreDelay: dsp.reverbPreDelayMs,
            reverbDamp: dsp.reverbDamping,
            bandLevels: dsp.bandLevels,
            tenBandLevels: dsp.tenBandLevels,
            tenBandQFactors: dsp.tenBandQFactors,
            tenBandCenterHz: dsp.tenBandCenterHz,
            tenBandFilterTypeNames: dsp.tenBandFilterTypes.map(\.rawValue),
            highPassCutoffHz: dsp.highPassCutoffHz,
            lowPassCutoffHz: dsp.lowPassCutoffHz,
            audioFocusModeName: current.focusMode.rawValue
        )
        pendingSnapshot = snapshot
        try? store.writeCodable(snapshot, toRelativePath: Self.pendingSnapshotFileName)
    }

    private func consumeAndRestoreEverydaySnapshotIfPresent() {
        let loaded = pendingSnapshot
            ?? store.readCodable(PreCarEverydaySnapshot.self, fromRelativePath: Self.pendingSnapshotFileName)
        pendingSnapshot = nil
        userManuallyModifiedVolNormInCarSession = false
        try? store.delete(relativePath: Self.pendingSnapshotFileName)

        guard let snapshot = loaded, snapshot.isValid else { return }
        let baseConfig = currentEverydayConfigProvider?().effect ?? AudioEffectConfig()
        let restoredConfig = Self.restoreEffectConfig(from: snapshot, baseConfig: baseConfig)
        let restoredFocus = AudioFocusMode(rawValue: snapshot.audioFocusModeName) ?? .exclusive
        onRestoreEverydaySnapshot?(snapshot, restoredConfig, restoredFocus)
    }

    private func matchingRecord(for sink: ConnectedBluetoothAudioSink) -> CarBluetoothDeviceRecord? {
        state.knownDevices.first { rec in
            if rec.deviceKey == sink.deviceKey { return true }
            if !rec.portUID.isEmpty && !sink.portUID.isEmpty &&
                rec.portUID.caseInsensitiveCompare(sink.portUID) == .orderedSame {
                return true
            }
            return false
        }
    }

    private func loadPersistedState() {
        if let saved = store.readCodable(PersistedCarSettings.self, fromRelativePath: Self.settingsFileName) {
            state.featureEnabled = saved.featureEnabled
            state.cabinAcousticMode = saved.cabinAcousticMode
            state.smartNavDuckingEnabled = saved.smartNavDuckingEnabled
            state.navDuckingTargetGain = min(max(saved.navDuckingTargetGain, 0.15), 0.50)
            state.navSpectralDuckingEnabled = saved.navSpectralDuckingEnabled
            state.carBluetoothLyricEnabled = saved.carBluetoothLyricEnabled
            state.carInterludeStyle = saved.carInterludeStyle
            state.carLyricOffsetMs = min(max(saved.carLyricOffsetMs, -5_000), 5_000)
            state.autoPlayOnCarConnect = saved.autoPlayOnCarConnect
            state.knownDevices = saved.knownDevices.compactMap { $0.sanitized() }
        }
        if let snap = store.readCodable(PreCarEverydaySnapshot.self, fromRelativePath: Self.pendingSnapshotFileName),
           snap.isValid {
            pendingSnapshot = snap
        }
    }

    private func persistSettings() {
        let payload = PersistedCarSettings(
            featureEnabled: state.featureEnabled,
            cabinAcousticMode: state.cabinAcousticMode,
            smartNavDuckingEnabled: state.smartNavDuckingEnabled,
            navDuckingTargetGain: state.navDuckingTargetGain,
            navSpectralDuckingEnabled: state.navSpectralDuckingEnabled,
            carBluetoothLyricEnabled: state.carBluetoothLyricEnabled,
            carInterludeStyle: state.carInterludeStyle,
            carLyricOffsetMs: state.carLyricOffsetMs,
            autoPlayOnCarConnect: state.autoPlayOnCarConnect,
            knownDevices: state.knownDevices
        )
        try? store.writeCodable(payload, toRelativePath: Self.settingsFileName)
    }
}
