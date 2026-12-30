import AVFoundation
import AudioToolbox
import BreezeAudioUnitObjC
import BreezeCore
import BreezeDspCore
import Foundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Playback Engine State & Events

/// Sleep timer state mirroring Android `ServiceSleepTimerController`.
public struct SleepTimerState: Hashable, Sendable {
    public var remainingSeconds: Int64
    public var stopAfterCurrentSong: Bool
    public var pendingStopAtTrackEnd: Bool

    public init(
        remainingSeconds: Int64 = 0,
        stopAfterCurrentSong: Bool = false,
        pendingStopAtTrackEnd: Bool = false
    ) {
        self.remainingSeconds = max(0, remainingSeconds)
        self.stopAfterCurrentSong = stopAfterCurrentSong
        self.pendingStopAtTrackEnd = pendingStopAtTrackEnd
    }

    public var isActive: Bool {
        remainingSeconds > 0 || pendingStopAtTrackEnd
    }

    public var isInFinalFade: Bool {
        !stopAfterCurrentSong && (1 ... 5).contains(remainingSeconds)
    }
}

/// Real-time immutable playback engine state snapshot published to `@MainActor` stores and UI.
public struct BreezePlaybackEngineState: Hashable, Sendable {
    public var currentSong: Song?
    public var isPlaying: Bool
    public var isBuffering: Bool
    public var positionMs: Int64
    public var durationMs: Int64
    public var bufferedPositionMs: Int64
    public var playbackSpeed: Float
    public var pitchSemitones: Float
    public var crossfadeSeconds: Int
    public var manualSkipCrossfadeEnabled: Bool
    public var fadeOnPlayPauseEnabled: Bool
    public var isRepeatOneMode: Bool
    public var isUsbDirectBypassActive: Bool
    public var activeGraphSampleRateHz: Double
    public var climaxModeEnabled: Bool
    public var isPureBypass: Bool
    public var formatInfo: BreezeAudioFormatInfo?
    public var sleepTimer: SleepTimerState
    public var consecutiveUnavailableSkips: Int

    public init(
        currentSong: Song? = nil,
        isPlaying: Bool = false,
        isBuffering: Bool = false,
        positionMs: Int64 = 0,
        durationMs: Int64 = 0,
        bufferedPositionMs: Int64 = 0,
        playbackSpeed: Float = 1.0,
        pitchSemitones: Float = 0.0,
        crossfadeSeconds: Int = 0,
        manualSkipCrossfadeEnabled: Bool = false,
        fadeOnPlayPauseEnabled: Bool = true,
        isRepeatOneMode: Bool = false,
        isUsbDirectBypassActive: Bool = false,
        activeGraphSampleRateHz: Double = 48_000.0,
        climaxModeEnabled: Bool = false,
        isPureBypass: Bool = true,
        formatInfo: BreezeAudioFormatInfo? = nil,
        sleepTimer: SleepTimerState = SleepTimerState(),
        consecutiveUnavailableSkips: Int = 0
    ) {
        self.currentSong = currentSong
        self.isPlaying = isPlaying
        self.isBuffering = isBuffering
        self.positionMs = max(0, positionMs)
        self.durationMs = max(0, durationMs)
        self.bufferedPositionMs = max(0, bufferedPositionMs)
        self.playbackSpeed = playbackSpeed
        self.pitchSemitones = pitchSemitones
        self.crossfadeSeconds = max(0, crossfadeSeconds)
        self.manualSkipCrossfadeEnabled = manualSkipCrossfadeEnabled
        self.fadeOnPlayPauseEnabled = fadeOnPlayPauseEnabled
        self.isRepeatOneMode = isRepeatOneMode
        self.isUsbDirectBypassActive = isUsbDirectBypassActive
        self.activeGraphSampleRateHz = max(8_000.0, activeGraphSampleRateHz)
        self.climaxModeEnabled = climaxModeEnabled
        self.isPureBypass = isPureBypass
        self.formatInfo = formatInfo
        self.sleepTimer = sleepTimer
        self.consecutiveUnavailableSkips = max(0, consecutiveUnavailableSkips)
    }
}

public enum BreezePlaybackEvent: Sendable {
    case stateChanged(BreezePlaybackEngineState)
    case trackFinished(song: Song?, stoppedBySleepTimer: Bool)
    case preloadStandbyRequested(song: Song, remainingMs: Int64)
    case crossfadeTriggerRequested(song: Song, remainingMs: Int64)
    case playbackError(song: Song?, message: String, isCopyrightOrUnavailable: Bool, reachedSkipCap: Bool)
    case hardwareFormatChanged(BreezeAudioFormatInfo)
    case preferredIOBufferDurationChanged(TimeInterval)
}

// MARK: - Dual-Deck Internal Representation

private enum DeckSlot: Int {
    case deckA = 0
    case deckB = 1

    var opposite: DeckSlot {
        self == .deckA ? .deckB : .deckA
    }
}

@MainActor
private final class DeckState {
    let slot: DeckSlot
    private var _playerNode: AVAudioPlayerNode?
    var existingPlayerNode: AVAudioPlayerNode? { _playerNode }
    var playerNode: AVAudioPlayerNode {
        if let existing = _playerNode {
            return existing
        }
        let created = AVAudioPlayerNode()
        _playerNode = created
        return created
    }
    let pipeline: BreezeAudioDecoderPipeline
    var gainAVAudioUnit: AVAudioUnit?
    var gainAudioUnit: BreezeCrossfadeGainAUAudioUnit?
    var song: Song?
    var formatInfo: BreezeAudioFormatInfo?
    var outputFormat: AVAudioFormat?
    var generation: UInt64 = 0
    var anchorFramePosition: AVAudioFramePosition = 0
    var inFlightBuffers: Int = 0
    var reachedEOF: Bool = false
    var isDecodingNext: Bool = false
    var isPreloadedStandby: Bool = false
    var feedTask: Task<Void, Never>?

    init(slot: DeckSlot, streamCache: StreamDiskCache) {
        self.slot = slot
        self.pipeline = BreezeAudioDecoderPipeline(streamCache: streamCache)
    }
}

// MARK: - BreezeAudioPlayerEngine

/// High-resolution native iOS audio player built on a single unified `AVAudioEngine` graph:
///
/// ```
/// Deck A (AVAudioPlayerNode) ─┐
///                             ├──> deckMixer ──> AVAudioUnitTimePitch (0.5x–2.0x / ±12st)
/// Deck B (AVAudioPlayerNode) ─┘                         │
///                                                       ▼
///                                      BreezeMasteringAUAudioUnit (64-bit C++17 DSP)
///                                                       │
///                                                       ▼
///              BreezeAmbientSynthHost (AVAudioSourceNode) ──> mainMixerNode ──> outputNode
/// ```
@MainActor
public final class BreezeAudioPlayerEngine {
    public static let maxConsecutiveUnavailableSkips: Int = 10
    private static let decodeChunkFrames: AVAudioFrameCount = 8192
    private static let targetInFlightBuffers: Int = 4

    public let streamCache: StreamDiskCache
    public private(set) var state: BreezePlaybackEngineState = BreezePlaybackEngineState()

    public var onEvent: ((BreezePlaybackEvent) -> Void)?

    // Audio graph components (lazily allocated on first playback/graph preparation to avoid 20s+ CoreAudio HAL stalls in idle/test states)
    nonisolated(unsafe) private var _audioEngine: AVAudioEngine?
    nonisolated(unsafe) private var configChangeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?
    private let deckA: DeckState
    private let deckB: DeckState
    private var _deckMixer: AVAudioMixerNode?
    private var _timePitchNode: AVAudioUnitTimePitch?
    private var masteringAVAudioUnit: AVAudioUnit?
    private var masteringAudioUnit: BreezeMasteringAUAudioUnit?
    nonisolated(unsafe) private let ambientHost: BreezeAmbientSynthHost
    private var ambientSourceNode: AVAudioSourceNode?

    private var audioEngine: AVAudioEngine {
        if let existing = _audioEngine {
            return existing
        }
        let created = AVAudioEngine()
        _audioEngine = created
        configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: created,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.handleEngineConfigurationChange()
            }
        }
        return created
    }

    private var deckMixer: AVAudioMixerNode {
        if let existing = _deckMixer {
            return existing
        }
        let created = AVAudioMixerNode()
        _deckMixer = created
        return created
    }

    private var timePitchNode: AVAudioUnitTimePitch {
        if let existing = _timePitchNode {
            return existing
        }
        let created = AVAudioUnitTimePitch()
        _timePitchNode = created
        return created
    }

    private var graphPrepared: Bool = false
    private var graphSampleRate: Double = 48_000.0
    private var isTimePitchConnectedInGraph: Bool = false
    private var activeSlot: DeckSlot = .deckA

    // DSP & mix parameters
    private var currentEffectConfig: AudioEffectConfig = AudioEffectConfig()
    private var currentCarOverlay: CarCabinDspOverlay = .disabled
    private var activeImpulseResponse: ParsedImpulseResponse?
    private var currentReplayGainDb: Float = 0.0
    private var currentPlaybackDuckGain: Float = 1.0
    private var currentNavSpectralDuckActive: Bool = false
    private var userRequestedTelemetry: Bool = true
    private var isBackgroundOrScreenOff: Bool = false
    private var standaloneAmbientActive: Bool = false
    private var sleepFadeVolumeScale: Float = 1.0
    private var climaxFadeVolumeScale: Float = 1.0
    private var climaxFadeOutTriggeredForGen: UInt64 = 0
    private var preloadTriggerDispatchedForGen: UInt64 = 0
    private var crossfadeTriggerDispatchedForGen: UInt64 = 0
    private var nextTrackDurationHintMs: Int64 = 0

    // Background tasks
    nonisolated(unsafe) private var progressTask: Task<Void, Never>?
    nonisolated(unsafe) private var crossfadeTask: Task<Void, Never>?
    nonisolated(unsafe) private var sleepTimerTask: Task<Void, Never>?
    nonisolated(unsafe) private var idleStandbyReclaimTask: Task<Void, Never>?

    public init(streamCache: StreamDiskCache = StreamDiskCache()) {
        self.streamCache = streamCache
        self.deckA = DeckState(slot: .deckA, streamCache: streamCache)
        self.deckB = DeckState(slot: .deckB, streamCache: streamCache)
        self.ambientHost = BreezeAmbientSynthHost(sampleRate: 48_000.0)
        BreezeMasteringAUAudioUnit.registerComponent()
        BreezeCrossfadeGainAUAudioUnit.registerComponent()
        #if canImport(UIKit)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.reclaimIdleStandbyDeck()
            }
        }
        #endif
    }

    deinit {
        progressTask?.cancel()
        crossfadeTask?.cancel()
        sleepTimerTask?.cancel()
        idleStandbyReclaimTask?.cancel()
        if let observer = configChangeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let memObs = memoryWarningObserver {
            NotificationCenter.default.removeObserver(memObs)
        }
        ambientHost.invalidate()
        _audioEngine?.stop()
    }

    private var activeDeck: DeckState {
        activeSlot == .deckA ? deckA : deckB
    }

    private var standbyDeck: DeckState {
        activeSlot == .deckA ? deckB : deckA
    }

    // MARK: - Graph Lifecycle

    /// Computes downstream `AVAudioEngine` graph sample rate:
    /// - When `AVAudioUnitTimePitch` is physically bypassed out of the graph (unity 1.0x/0st or USB Direct),
    ///   passes native Hi-Res / DXD sample rates straight through up to 384 kHz without forced halving;
    /// - Only folds `>96 kHz` cleanly by integer powers of 2 when `AVAudioUnitTimePitch` is actively inserted
    ///   (avoiding CoreAudio `-10868` `SetOutputFormat` failures).
    public static func normalizeDownstreamGraphSampleRate(
        _ requestedRate: Double,
        bypassTimePitch: Bool = true
    ) -> Double {
        guard requestedRate.isFinite, requestedRate >= 8_000.0 else {
            return 48_000.0
        }
        var rate = min(requestedRate, 384_000.0)
        if !bypassTimePitch {
            while rate > 96_000.0 {
                rate *= 0.5
            }
        }
        return max(rate, 8_000.0)
    }

    private var shouldBypassTimePitchInGraph: Bool {
        state.isUsbDirectBypassActive
            || (abs(state.playbackSpeed - 1.0) < 0.005 && abs(state.pitchSemitones) < 0.005)
    }

    /// Lazily instantiates the custom C++17 `BreezeMasteringAUAudioUnit` & per-deck `BreezeCrossfadeGainAUAudioUnit`s
    /// and connects the unified `AVAudioEngine` graph (dynamically bypassing `AVAudioUnitTimePitch` when unity/USB Direct).
    public func prepareAudioGraphIfNeeded(targetSampleRate: Double = 48_000.0) async throws {
        let bypassTP = shouldBypassTimePitchInGraph
        let safeRate = Self.normalizeDownstreamGraphSampleRate(targetSampleRate, bypassTimePitch: bypassTP)
        let topologyMatches = (isTimePitchConnectedInGraph == !bypassTP)
        if graphPrepared && abs(safeRate - graphSampleRate) < 1.0 && topologyMatches {
            return
        }

        if masteringAVAudioUnit == nil {
            let avUnit = try await AVAudioUnit.instantiate(
                with: BreezeMasteringAUAudioUnit.componentDescription,
                options: []
            )
            // Guard against concurrent re-entrancy across the `await` boundary
            if self.masteringAVAudioUnit == nil {
                self.masteringAVAudioUnit = avUnit
                self.masteringAudioUnit = avUnit.auAudioUnit as? BreezeMasteringAUAudioUnit
                self.masteringAudioUnit?.dspBypassed = self.state.isUsbDirectBypassActive
                if let cachedIr = self.activeImpulseResponse {
                    _ = applyImpulseResponseToMasteringUnit(cachedIr)
                }
            }
        }

        await ensureDeckGainUnitInstantiated(for: deckA)
        await ensureDeckGainUnitInstantiated(for: deckB)

        guard let masteringAVAudioUnit else { return }

        if graphPrepared
            && abs(safeRate - graphSampleRate) < 1.0
            && (isTimePitchConnectedInGraph == !bypassTP)
            && masteringAVAudioUnit.engine === audioEngine {
            return
        }

        let wasRunning = audioEngine.isRunning
        if wasRunning {
            audioEngine.pause()
        }

        guard let graphFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: safeRate,
            channels: 2,
            interleaved: false
        ) else {
            throw BreezeDecoderError.failedToAllocateBuffer
        }

        let mainMixer = audioEngine.mainMixerNode

        attachIfNeeded(deckA.playerNode)
        attachIfNeeded(deckB.playerNode)
        if let gA = deckA.gainAVAudioUnit { attachIfNeeded(gA) }
        if let gB = deckB.gainAVAudioUnit { attachIfNeeded(gB) }
        attachIfNeeded(deckMixer)
        attachIfNeeded(masteringAVAudioUnit)

        // Preserve already-connected deck inputs to `deckMixer` so an active outgoing crossfade deck
        // is never severed when the incoming deck triggers a downstream sample-rate reconfiguration.
        safeDisconnectOutput(deckMixer)
        if let tp = _timePitchNode, tp.engine === audioEngine {
            safeDisconnectOutput(tp)
        }
        safeDisconnectOutput(masteringAVAudioUnit)

        if let oldAmb = ambientSourceNode {
            safeDetach(oldAmb)
            ambientSourceNode = nil
        }

        ambientHost.configureSampleRate(safeRate)
        let ambNode = ambientHost.makeSourceNode(with: graphFormat)
        self.ambientSourceNode = ambNode
        attachIfNeeded(ambNode)

        connectDeckToMixerIfNeeded(deckA, fallbackFormat: graphFormat)
        connectDeckToMixerIfNeeded(deckB, fallbackFormat: graphFormat)

        if bypassTP {
            // Physically disconnect `AVAudioUnitTimePitch` out of the graph so >96kHz up to 384kHz passes natively
            audioEngine.connect(deckMixer, to: masteringAVAudioUnit, format: graphFormat)
            isTimePitchConnectedInGraph = false
        } else {
            attachIfNeeded(timePitchNode)
            audioEngine.connect(deckMixer, to: timePitchNode, format: graphFormat)
            audioEngine.connect(timePitchNode, to: masteringAVAudioUnit, format: graphFormat)
            isTimePitchConnectedInGraph = true
        }
        audioEngine.connect(masteringAVAudioUnit, to: mainMixer, format: graphFormat)
        audioEngine.connect(ambNode, to: mainMixer, format: graphFormat)

        graphSampleRate = safeRate
        state.activeGraphSampleRateHz = safeRate
        graphPrepared = true

        applyTimePitchSettings()
        pushDspParamsToAudioUnit()
        refreshPowerOptimizationPolicy()
        updateDeckMixerVolume()

        audioEngine.prepare()
        if wasRunning {
            try? audioEngine.start()
        }
    }

    private func ensureDeckGainUnitInstantiated(for deck: DeckState) async {
        guard deck.gainAVAudioUnit == nil else { return }
        if let avUnit = try? await AVAudioUnit.instantiate(
            with: BreezeCrossfadeGainAUAudioUnit.componentDescription,
            options: []
        ), deck.gainAVAudioUnit == nil {
            deck.gainAVAudioUnit = avUnit
            deck.gainAudioUnit = avUnit.auAudioUnit as? BreezeCrossfadeGainAUAudioUnit
        }
    }

    /// Rebuilds the audio graph cleanly and idempotently after `AVAudioSession.mediaServicesWereResetNotification`.
    public func handleMediaServicesReset() async {
        stopPlaybackInternal(keepSongMetadata: true)
        audioEngine.stop()
        if let oldMastering = masteringAVAudioUnit {
            safeDetach(oldMastering)
        }
        if let oldGA = deckA.gainAVAudioUnit {
            safeDetach(oldGA)
        }
        if let oldGB = deckB.gainAVAudioUnit {
            safeDetach(oldGB)
        }
        if let oldAmb = ambientSourceNode {
            safeDetach(oldAmb)
        }
        safeDisconnectOutput(deckA.playerNode)
        safeDisconnectOutput(deckB.playerNode)
        safeDisconnectOutput(deckMixer)
        if let tp = _timePitchNode {
            safeDisconnectOutput(tp)
        }
        audioEngine.reset()
        graphPrepared = false
        isTimePitchConnectedInGraph = false
        masteringAVAudioUnit = nil
        masteringAudioUnit = nil
        deckA.gainAVAudioUnit = nil
        deckA.gainAudioUnit = nil
        deckB.gainAVAudioUnit = nil
        deckB.gainAudioUnit = nil
        ambientSourceNode = nil
        try? await prepareAudioGraphIfNeeded(targetSampleRate: graphSampleRate)
    }

    /// Recovers the `AVAudioEngine` graph automatically after Bluetooth/AirPods/DAC route or interruption format changes.
    private func handleEngineConfigurationChange() async {
        guard _audioEngine != nil else { return }
        let shouldResumeDeck = state.isPlaying && activeDeck.song != nil
        let shouldKeepAlive = shouldResumeDeck || standaloneAmbientActive
        graphPrepared = false
        guard shouldKeepAlive else { return }
        do {
            try await prepareAudioGraphIfNeeded(targetSampleRate: graphSampleRate)
            try ensureEngineRunning()
            if shouldResumeDeck,
               let node = activeDeck.existingPlayerNode,
               node.engine === _audioEngine,
               !node.isPlaying {
                node.play()
            }
        } catch {
            // Leave state intact for next explicit play/route transition attempt
        }
    }

    private func attachIfNeeded(_ node: AVAudioNode) {
        if node.engine !== audioEngine {
            audioEngine.attach(node)
        }
    }

    private func safeDisconnectOutput(_ node: AVAudioNode) {
        if node.engine === audioEngine {
            audioEngine.disconnectNodeOutput(node)
        }
    }

    private func safeDetach(_ node: AVAudioNode) {
        if node.engine === audioEngine {
            audioEngine.disconnectNodeOutput(node)
            audioEngine.detach(node)
        }
    }

    private func connectDeckToMixerIfNeeded(_ deck: DeckState, fallbackFormat: AVAudioFormat) {
        attachIfNeeded(deck.playerNode)
        attachIfNeeded(deckMixer)
        let format = deck.outputFormat ?? fallbackFormat
        if let gainNode = deck.gainAVAudioUnit {
            attachIfNeeded(gainNode)
            let playerToGain = audioEngine
                .outputConnectionPoints(for: deck.playerNode, outputBus: 0)
                .contains(where: { $0.node === gainNode })
            let gainToMixer = audioEngine
                .outputConnectionPoints(for: gainNode, outputBus: 0)
                .contains(where: { $0.node === deckMixer })
            if !playerToGain || !gainToMixer {
                safeDisconnectOutput(deck.playerNode)
                safeDisconnectOutput(gainNode)
                audioEngine.connect(deck.playerNode, to: gainNode, format: format)
                audioEngine.connect(gainNode, to: deckMixer, format: format)
            }
        } else {
            let isConnectedToMixer = audioEngine
                .outputConnectionPoints(for: deck.playerNode, outputBus: 0)
                .contains(where: { $0.node === deckMixer })
            if !isConnectedToMixer {
                safeDisconnectOutput(deck.playerNode)
                audioEngine.connect(deck.playerNode, to: deckMixer, format: format)
            }
        }
    }

    private func reconnectDeckFormat(_ deck: DeckState, format: AVAudioFormat) {
        if deck.playerNode.engine === audioEngine {
            deck.playerNode.stop()
        }
        attachIfNeeded(deck.playerNode)
        attachIfNeeded(deckMixer)
        safeDisconnectOutput(deck.playerNode)
        if let gainNode = deck.gainAVAudioUnit {
            attachIfNeeded(gainNode)
            safeDisconnectOutput(gainNode)
            audioEngine.connect(deck.playerNode, to: gainNode, format: format)
            audioEngine.connect(gainNode, to: deckMixer, format: format)
        } else {
            audioEngine.connect(deck.playerNode, to: deckMixer, format: format)
        }
    }

    // MARK: - Standby Deck Ahead-of-Time Preloading & Idle Reclamation

    /// Preloads the upcoming track silently into the standby deck (`D + 5s` ahead of crossfade start)
    /// so auto-crossfade launches with zero network/decoder latency.
    public func preloadStandbyDeck(song: Song, source: BreezeAudioSource) async {
        guard !state.isUsbDirectBypassActive,
              !state.climaxModeEnabled,
              !state.sleepTimer.pendingStopAtTrackEnd,
              !state.sleepTimer.isInFinalFade,
              crossfadeTask == nil else {
            return
        }
        let targetDeck = standbyDeck
        if targetDeck.isPreloadedStandby && targetDeck.song?.id == song.id && targetDeck.inFlightBuffers > 0 {
            return
        }

        await teardownDeck(targetDeck)

        do {
            let formatInfo = try await targetDeck.pipeline.open(source: source)
            let decoderFormat = await targetDeck.pipeline.currentOutputFormat
            try await prepareAudioGraphIfNeeded(targetSampleRate: max(graphSampleRate, formatInfo.sampleRate))

            if let decoderFormat {
                let needsReconnect = targetDeck.outputFormat?.sampleRate != decoderFormat.sampleRate
                    || targetDeck.outputFormat?.channelCount != decoderFormat.channelCount
                targetDeck.outputFormat = decoderFormat
                if needsReconnect {
                    reconnectDeckFormat(targetDeck, format: decoderFormat)
                }
            }

            targetDeck.generation &+= 1
            targetDeck.song = song
            targetDeck.formatInfo = formatInfo
            targetDeck.anchorFramePosition = 0
            targetDeck.reachedEOF = false
            targetDeck.inFlightBuffers = 0
            targetDeck.isPreloadedStandby = true
            targetDeck.gainAudioUnit?.setHeldZero()
            targetDeck.playerNode.volume = 1.0

            try await primeDeckBuffers(targetDeck, count: Self.targetInFlightBuffers)
            nextTrackDurationHintMs = formatInfo.durationSeconds > 0
                ? Int64(formatInfo.durationSeconds * 1000.0)
                : max(0, song.durationMs)
            scheduleIdleStandbyReclaim()
        } catch {
            await teardownDeck(targetDeck)
        }
    }

    /// Reclaims idle standby deck buffers and decoder resources (invoked after 45s idle or iOS memory warning).
    public func reclaimIdleStandbyDeck() async {
        guard crossfadeTask == nil else { return }
        idleStandbyReclaimTask?.cancel()
        idleStandbyReclaimTask = nil
        if standbyDeck.song != nil || standbyDeck.inFlightBuffers > 0 || standbyDeck.isPreloadedStandby {
            await teardownDeck(standbyDeck)
        }
    }

    private func scheduleIdleStandbyReclaim() {
        idleStandbyReclaimTask?.cancel()
        idleStandbyReclaimTask = Task { @MainActor [weak self] in
            let delayNs = UInt64(CrossfadePolicy.secondaryIdleReclaimSeconds * 1_000_000_000.0)
            try? await Task.sleep(nanoseconds: delayNs)
            guard let self, !Task.isCancelled else { return }
            if self.crossfadeTask == nil && (!self.state.isPlaying || self.standbyDeck.isPreloadedStandby) {
                await self.reclaimIdleStandbyDeck()
            }
        }
    }

    // MARK: - Loading, Playback & True Dual-Deck Crossfade

    /// Loads a song into the active (or standby crossfade) deck and optionally starts playback immediately.
    /// - Parameter crossfadeDurationOverrideMs: Explicit crossfade duration in ms (e.g. `1000ms` for manual-skip crossfade
    ///   or short-track-adapted auto crossfade). When `nil`, falls back to `CrossfadePolicy.computeEffectiveAutoCrossfadeMs`.
    public func loadAndPlay(
        song: Song,
        source: BreezeAudioSource,
        startPositionMs: Int64 = 0,
        autoPlay: Bool = true,
        allowCrossfade: Bool = false,
        crossfadeDurationOverrideMs: Int64? = nil
    ) async {
        let effectiveCrossfadeMs: Int64
        if allowCrossfade
            && !state.isUsbDirectBypassActive
            && !state.sleepTimer.pendingStopAtTrackEnd
            && !state.sleepTimer.isInFinalFade
            && state.isPlaying
            && autoPlay
            && activeDeck.playerNode.isPlaying {
            if let overrideMs = crossfadeDurationOverrideMs {
                effectiveCrossfadeMs = min(max(overrideMs, 0), Int64(CrossfadePolicy.maxCrossfadeSeconds) * 1000)
            } else {
                effectiveCrossfadeMs = CrossfadePolicy.computeEffectiveAutoCrossfadeMs(
                    configuredSeconds: state.crossfadeSeconds,
                    currentDurationMs: state.durationMs,
                    nextDurationMs: max(song.durationMs, nextTrackDurationHintMs),
                    isRepeatOne: state.isRepeatOneMode,
                    climaxModeEnabled: state.climaxModeEnabled,
                    sleepPendingStopAtTrackEnd: state.sleepTimer.pendingStopAtTrackEnd || state.sleepTimer.isInFinalFade,
                    usbDirectActive: state.isUsbDirectBypassActive
                )
            }
        } else {
            effectiveCrossfadeMs = 0
        }

        let shouldCrossfade = effectiveCrossfadeMs > 0
        let targetDeck = shouldCrossfade ? standbyDeck : activeDeck
        let previousDeck = shouldCrossfade ? activeDeck : nil

        // Fast-path: zero-latency crossfade launch when standby deck was already preloaded at D + 5s
        if shouldCrossfade,
           let previousDeck,
           startPositionMs == 0,
           !state.climaxModeEnabled,
           targetDeck.isPreloadedStandby,
           targetDeck.song?.id == song.id,
           let preloadedInfo = targetDeck.formatInfo,
           targetDeck.inFlightBuffers > 0 {
            do {
                targetDeck.isPreloadedStandby = false
                targetDeck.song = song
                if let gain = song.replayGainDb, gain.isFinite {
                    currentReplayGainDb = Float(gain)
                } else {
                    currentReplayGainDb = 0.0
                }
                pushDspParamsToAudioUnit()

                activeSlot = targetDeck.slot
                try ensureEngineRunning()
                targetDeck.playerNode.volume = 1.0
                if targetDeck.playerNode.engine === audioEngine {
                    targetDeck.playerNode.play()
                }
                startCrossfadeEnvelope(
                    outgoing: previousDeck,
                    incoming: targetDeck,
                    durationMs: effectiveCrossfadeMs
                )

                let durationMs = preloadedInfo.durationSeconds > 0
                    ? Int64(preloadedInfo.durationSeconds * 1000.0)
                    : max(0, song.durationMs)
                climaxFadeOutTriggeredForGen = 0
                preloadTriggerDispatchedForGen = 0
                crossfadeTriggerDispatchedForGen = 0
                nextTrackDurationHintMs = 0
                state.currentSong = song
                state.formatInfo = preloadedInfo
                state.durationMs = durationMs
                state.positionMs = 0
                state.bufferedPositionMs = await targetDeck.pipeline.bufferedDurationMs()
                state.isBuffering = false
                state.isPlaying = true
                state.consecutiveUnavailableSkips = 0
                startProgressLoop()
                onEvent?(.hardwareFormatChanged(preloadedInfo))
                emitState()
                return
            } catch {
                await teardownDeck(targetDeck)
            }
        }

        state.isBuffering = true
        emitState()

        do {
            let formatInfo = try await targetDeck.pipeline.open(source: source)
            let decoderFormat = await targetDeck.pipeline.currentOutputFormat

            try await prepareAudioGraphIfNeeded(targetSampleRate: formatInfo.sampleRate)

            // Reconnect target deck node if source channel count or sample rate changed
            if let decoderFormat {
                let needsReconnect = targetDeck.outputFormat?.sampleRate != decoderFormat.sampleRate
                    || targetDeck.outputFormat?.channelCount != decoderFormat.channelCount
                targetDeck.outputFormat = decoderFormat
                if needsReconnect {
                    reconnectDeckFormat(targetDeck, format: decoderFormat)
                }
            }

            let effectiveStartMs: Int64
            if state.climaxModeEnabled && startPositionMs == 0 {
                effectiveStartMs = song.effectiveClimaxStartMs
            } else {
                effectiveStartMs = max(0, startPositionMs)
            }

            if effectiveStartMs > 0 && formatInfo.supportsSeeking {
                let soughtFrame = try await targetDeck.pipeline.seek(toSeconds: Double(effectiveStartMs) / 1000.0)
                targetDeck.anchorFramePosition = max(0, soughtFrame)
            } else {
                targetDeck.anchorFramePosition = 0
            }

            targetDeck.generation &+= 1
            targetDeck.song = song
            targetDeck.formatInfo = formatInfo
            targetDeck.reachedEOF = false
            targetDeck.inFlightBuffers = 0
            targetDeck.isPreloadedStandby = false
            targetDeck.feedTask?.cancel()
            targetDeck.feedTask = nil
            if targetDeck.playerNode.engine === audioEngine {
                targetDeck.playerNode.stop()
            }

            if !shouldCrossfade {
                crossfadeTask?.cancel()
                crossfadeTask = nil
                await teardownDeck(standbyDeck)
                masteringAudioUnit?.resetDspState()
                targetDeck.gainAudioUnit?.resetToUnity()
                targetDeck.playerNode.volume = 1.0
            } else {
                targetDeck.gainAudioUnit?.setHeldZero()
                targetDeck.playerNode.volume = (targetDeck.gainAudioUnit != nil) ? 1.0 : 0.0
            }

            if let gain = song.replayGainDb, gain.isFinite {
                currentReplayGainDb = Float(gain)
            } else {
                currentReplayGainDb = 0.0
            }
            pushDspParamsToAudioUnit()

            // Prime initial PCM buffers before starting playback for zero-pop instant start
            try await primeDeckBuffers(targetDeck, count: Self.targetInFlightBuffers)

            let durationMs = formatInfo.durationSeconds > 0
                ? Int64(formatInfo.durationSeconds * 1000.0)
                : max(0, song.durationMs)

            if shouldCrossfade, let previousDeck {
                activeSlot = targetDeck.slot
                try ensureEngineRunning()
                if targetDeck.playerNode.engine === audioEngine {
                    targetDeck.playerNode.play()
                }
                startCrossfadeEnvelope(
                    outgoing: previousDeck,
                    incoming: targetDeck,
                    durationMs: effectiveCrossfadeMs
                )
            } else {
                activeSlot = targetDeck.slot
                if autoPlay {
                    try ensureEngineRunning()
                    if state.climaxModeEnabled {
                        climaxFadeVolumeScale = 0.05
                        updateDeckMixerVolume()
                        if targetDeck.playerNode.engine === audioEngine {
                            targetDeck.playerNode.play()
                        }
                        startClimaxFadeIn()
                    } else {
                        climaxFadeVolumeScale = 1.0
                        updateDeckMixerVolume()
                        if state.fadeOnPlayPauseEnabled && !state.isUsbDirectBypassActive {
                            masteringAudioUnit?.requestAntiPopFadeIn(durationMs: 48)
                        }
                        if targetDeck.playerNode.engine === audioEngine {
                            targetDeck.playerNode.play()
                        }
                    }
                }
            }

            climaxFadeOutTriggeredForGen = 0
            preloadTriggerDispatchedForGen = 0
            crossfadeTriggerDispatchedForGen = 0
            nextTrackDurationHintMs = 0
            state.currentSong = song
            state.formatInfo = formatInfo
            state.durationMs = durationMs
            state.positionMs = effectiveStartMs
            state.bufferedPositionMs = await targetDeck.pipeline.bufferedDurationMs()
            state.isBuffering = false
            state.isPlaying = autoPlay
            state.consecutiveUnavailableSkips = 0

            if autoPlay {
                startProgressLoop()
            }

            onEvent?(.hardwareFormatChanged(formatInfo))
            emitState()
        } catch {
            state.isBuffering = false
            let msg = error.localizedDescription
            let isUnavailable = Self.isCopyrightOrUnavailableError(song: song, error: error, message: msg)
            if isUnavailable {
                state.consecutiveUnavailableSkips += 1
            } else {
                state.consecutiveUnavailableSkips = 0
            }
            let reachedCap = state.consecutiveUnavailableSkips >= Self.maxConsecutiveUnavailableSkips
            emitState()
            onEvent?(
                .playbackError(
                    song: song,
                    message: msg,
                    isCopyrightOrUnavailable: isUnavailable,
                    reachedSkipCap: reachedCap
                )
            )
        }
    }

    public func play() {
        guard activeDeck.song != nil,
              graphPrepared,
              let engine = _audioEngine,
              let node = activeDeck.existingPlayerNode,
              node.engine === engine else { return }
        do {
            try ensureEngineRunning()
            if !node.isPlaying {
                if state.fadeOnPlayPauseEnabled && !state.isUsbDirectBypassActive {
                    masteringAudioUnit?.requestAntiPopFadeIn(durationMs: 65)
                }
                node.play()
            }
            state.isPlaying = true
            startProgressLoop()
            emitState()
        } catch {
            onEvent?(
                .playbackError(
                    song: activeDeck.song,
                    message: error.localizedDescription,
                    isCopyrightOrUnavailable: false,
                    reachedSkipCap: false
                )
            )
        }
    }

    public func pause() {
        let hadCrossfade = crossfadeTask != nil
        crossfadeTask?.cancel()
        crossfadeTask = nil
        if let engine = _audioEngine {
            if let activeNode = activeDeck.existingPlayerNode, activeNode.engine === engine {
                if activeNode.isPlaying {
                    activeNode.pause()
                }
                if hadCrossfade {
                    activeNode.volume = 1.0
                    activeDeck.gainAudioUnit?.resetToUnity()
                }
            }
            if let standbyNode = standbyDeck.existingPlayerNode, standbyNode.engine === engine && standbyNode.isPlaying {
                standbyNode.pause()
            }
        }
        if hadCrossfade {
            let outgoing = standbyDeck
            outgoing.gainAudioUnit?.setHeldZero()
            Task { @MainActor [weak self] in
                await self?.teardownDeck(outgoing)
            }
        }
        scheduleIdleStandbyReclaim()
        state.isPlaying = false
        pauseEngineIfIdle()
        emitState()
    }

    public func togglePlayPause() {
        if state.isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func stop() {
        stopPlaybackInternal(keepSongMetadata: false)
    }

    /// Exact millisecond seek on the active deck with clean buffer flush and DSP filter reset.
    public func seek(toMs targetMs: Int64) async {
        let deck = activeDeck
        guard let info = deck.formatInfo, info.supportsSeeking else { return }
        let clampedMs = min(max(0, targetMs), max(0, state.durationMs))
        let wasPlaying = state.isPlaying

        if crossfadeTask != nil {
            crossfadeTask?.cancel()
            crossfadeTask = nil
            standbyDeck.gainAudioUnit?.setHeldZero()
            await teardownDeck(standbyDeck)
        }
        preloadTriggerDispatchedForGen = 0
        crossfadeTriggerDispatchedForGen = 0

        deck.generation &+= 1
        deck.feedTask?.cancel()
        deck.feedTask = nil
        if deck.playerNode.engine === audioEngine {
            deck.playerNode.stop()
            deck.playerNode.volume = 1.0
        }
        deck.gainAudioUnit?.resetToUnity()
        deck.inFlightBuffers = 0
        deck.reachedEOF = false
        masteringAudioUnit?.resetDspState()

        do {
            try await prepareAudioGraphIfNeeded(targetSampleRate: info.sampleRate)
            let soughtFrame = try await deck.pipeline.seek(toSeconds: Double(clampedMs) / 1000.0)
            deck.anchorFramePosition = max(0, soughtFrame)
            try await primeDeckBuffers(deck, count: Self.targetInFlightBuffers)
            state.positionMs = clampedMs
            state.bufferedPositionMs = await deck.pipeline.bufferedDurationMs()
            if wasPlaying && deck.playerNode.engine === audioEngine {
                try ensureEngineRunning()
                if state.fadeOnPlayPauseEnabled && !state.isUsbDirectBypassActive {
                    masteringAudioUnit?.requestAntiPopFadeIn(durationMs: 40)
                }
                deck.playerNode.play()
            }
            emitState()
        } catch {
            onEvent?(
                .playbackError(
                    song: deck.song,
                    message: error.localizedDescription,
                    isCopyrightOrUnavailable: false,
                    reachedSkipCap: false
                )
            )
        }
    }

    // MARK: - Speed, Pitch, Crossfade, Climax, Convolver & USB Direct Controls

    public func setPlaybackSpeed(_ speed: Float) {
        let clamped = speed.isFinite ? min(max(speed, 0.5), 2.0) : 1.0
        state.playbackSpeed = clamped
        applyTimePitchSettings()
        reconfigureTopologyIfTimePitchEligibilityChanged()
        emitState()
    }

    public func setPitchSemitones(_ semitones: Float) {
        let clamped = semitones.isFinite ? min(max(semitones, -12.0), 12.0) : 0.0
        state.pitchSemitones = clamped
        applyTimePitchSettings()
        reconfigureTopologyIfTimePitchEligibilityChanged()
        emitState()
    }

    public func setCrossfadeSeconds(_ seconds: Int) {
        state.crossfadeSeconds = min(max(seconds, CrossfadePolicy.minCrossfadeSeconds), CrossfadePolicy.maxCrossfadeSeconds)
        emitState()
    }

    public func setManualSkipCrossfadeEnabled(_ enabled: Bool) {
        state.manualSkipCrossfadeEnabled = enabled
        emitState()
    }

    public func setFadeOnPlayPauseEnabled(_ enabled: Bool) {
        state.fadeOnPlayPauseEnabled = enabled
        emitState()
    }

    public func setRepeatOneMode(_ isRepeatOne: Bool) {
        state.isRepeatOneMode = isRepeatOne
        emitState()
    }

    public func setNextTrackDurationHintMs(_ durationMs: Int64) {
        nextTrackDurationHintMs = max(0, durationMs)
    }

    public func setClimaxModeEnabled(_ enabled: Bool) {
        state.climaxModeEnabled = enabled
        climaxFadeVolumeScale = 1.0
        updateDeckMixerVolume()
        emitState()
    }

    /// Loads or clears a decoded `.irs`/`.wav` impulse response into the C++17 513-bin UPOLS stereo convolver.
    @discardableResult
    public func setImpulseResponse(_ ir: ParsedImpulseResponse?) -> Bool {
        activeImpulseResponse = ir
        guard let ir else {
            masteringAudioUnit?.clearImpulseResponse()
            pushDspParamsToAudioUnit()
            emitState()
            return true
        }
        let ok = applyImpulseResponseToMasteringUnit(ir)
        pushDspParamsToAudioUnit()
        emitState()
        return ok
    }

    public func clearImpulseResponse() {
        _ = setImpulseResponse(nil)
    }

    private func applyImpulseResponseToMasteringUnit(_ ir: ParsedImpulseResponse) -> Bool {
        guard let unit = masteringAudioUnit, ir.frameCount > 0 else {
            return ir.frameCount > 0
        }
        let count = UInt32(ir.frameCount)
        let ok = ir.leftTaps.withUnsafeBufferPointer { leftBuf in
            ir.rightTaps.withUnsafeBufferPointer { rightBuf in
                guard let lPtr = leftBuf.baseAddress else { return false }
                return unit.setImpulseResponse(
                    left: lPtr,
                    right: rightBuf.baseAddress,
                    count: count,
                    sampleRate: Double(ir.sampleRateHz)
                )
            }
        }
        return ok
    }

    /// Non-destructively activates or deactivates iOS USB DAC Direct bypass:
    /// - Preserves user `AudioEffectConfig` untouched;
    /// - Hard-bypasses 64-bit DSP, loudness, and crossfade while active;
    /// - Physically removes `AVAudioUnitTimePitch` from the graph to unlock native `>96kHz` up to `384kHz`.
    public func setUsbDirectBypass(_ active: Bool, preferredSampleRateHz: Double? = nil) async {
        let changed = (state.isUsbDirectBypassActive != active)
        state.isUsbDirectBypassActive = active

        if active {
            if crossfadeTask != nil {
                crossfadeTask?.cancel()
                crossfadeTask = nil
                activeDeck.gainAudioUnit?.armSmoothRestoreToUnity(durationMs: 32)
                standbyDeck.gainAudioUnit?.setHeldZero()
                await teardownDeck(standbyDeck)
            }
            masteringAudioUnit?.dspBypassed = true
        } else {
            masteringAudioUnit?.dspBypassed = false
        }

        if graphPrepared {
            let targetRate = preferredSampleRateHz
                ?? activeDeck.formatInfo?.sampleRate
                ?? graphSampleRate
            if changed || (active && abs(targetRate - graphSampleRate) > 1.0) {
                try? await prepareAudioGraphIfNeeded(targetSampleRate: targetRate)
            }
        }

        pushDspParamsToAudioUnit()
        refreshPowerOptimizationPolicy()
        emitState()
    }

    private func reconfigureTopologyIfTimePitchEligibilityChanged() {
        guard graphPrepared else { return }
        let wantBypassTP = shouldBypassTimePitchInGraph
        guard isTimePitchConnectedInGraph != !wantBypassTP else { return }
        let targetRate = activeDeck.formatInfo?.sampleRate ?? graphSampleRate
        Task { @MainActor [weak self] in
            try? await self?.prepareAudioGraphIfNeeded(targetSampleRate: targetRate)
        }
    }

    public func setReplayGainDb(_ gainDb: Float) {
        currentReplayGainDb = gainDb.isFinite ? min(max(gainDb, -15.0), 12.0) : 0.0
        pushDspParamsToAudioUnit()
    }

    public func resetConsecutiveSkipCounter() {
        state.consecutiveUnavailableSkips = 0
    }

    /// Records an upstream (e.g. URL resolution) copyright/unavailable skip failure and returns
    /// `true` once `maxConsecutiveUnavailableSkips` is reached so callers can halt skip loops.
    @discardableResult
    public func recordUnavailableSkipFailure() -> Bool {
        state.consecutiveUnavailableSkips += 1
        emitState()
        return state.consecutiveUnavailableSkips >= Self.maxConsecutiveUnavailableSkips
    }

    // MARK: - 64-bit DSP, Car Cabin Overlay, Ducking & Telemetry

    public func updateAudioEffectConfig(_ config: AudioEffectConfig) {
        currentEffectConfig = config
        pushDspParamsToAudioUnit()
        refreshPowerOptimizationPolicy()
        emitState()
    }

    public func updateCarCabinOverlay(_ overlay: CarCabinDspOverlay) {
        currentCarOverlay = overlay
        pushDspParamsToAudioUnit()
        refreshPowerOptimizationPolicy()
        emitState()
    }

    public func updateDuckingState(gain: Float, navSpectralDuckActive: Bool) {
        currentPlaybackDuckGain = gain.isFinite ? min(max(gain, 0.10), 1.0) : 1.0
        currentNavSpectralDuckActive = navSpectralDuckActive
        pushDspParamsToAudioUnit()
        refreshPowerOptimizationPolicy()
    }

    public func setRhythmTelemetryEnabled(_ enabled: Bool) {
        userRequestedTelemetry = enabled
        refreshPowerOptimizationPolicy()
    }

    /// Reads the latest lock-free tri-band rhythm telemetry snapshot (Low / Mid / High in 0..1) for 120Hz Metal shaders.
    public func readRhythmTelemetry() -> BreezeDspRhythmTelemetry {
        masteringAudioUnit?.readTelemetry() ?? BreezeDspRhythmTelemetry(lowEnergy: 0, midEnergy: 0, highEnergy: 0)
    }

    /// Background/screen-off power saver: disables telemetry and raises IO buffer to 23ms when in pure bypass.
    public func setBackgroundLowPowerHint(isBackgroundOrScreenOff: Bool) {
        self.isBackgroundOrScreenOff = isBackgroundOrScreenOff
        refreshPowerOptimizationPolicy()
    }

    // MARK: - Procedural 4-Channel Ambient Sound Mixer Integration

    /// Lock-free update of the 4-channel procedural ambient synthesizer mounted on the shared `AVAudioEngine`.
    public func updateAmbientParams(_ params: BreezeAmbientParams, keepEngineAliveForStandalone: Bool) {
        ambientHost.update(params)
        standaloneAmbientActive = keepEngineAliveForStandalone && params.masterEnabled
        if standaloneAmbientActive {
            Task { @MainActor [weak self] in
                guard let self else { return }
                try? await self.prepareAudioGraphIfNeeded(targetSampleRate: self.graphSampleRate)
                try? self.ensureEngineRunning()
            }
        } else if !state.isPlaying {
            pauseEngineIfIdle()
        }
    }

    // MARK: - Sleep Timer (Final 5s Fade + Stop After Current Song)

    public func startSleepTimer(minutes: Int, stopAfterCurrentSong: Bool) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil

        if minutes <= 0 {
            sleepFadeVolumeScale = 1.0
            updateDeckMixerVolume()
            state.sleepTimer = SleepTimerState(
                remainingSeconds: 0,
                stopAfterCurrentSong: stopAfterCurrentSong,
                pendingStopAtTrackEnd: stopAfterCurrentSong
            )
            emitState()
            return
        }

        let totalSec = Int64(minutes) * 60
        state.sleepTimer = SleepTimerState(
            remainingSeconds: totalSec,
            stopAfterCurrentSong: stopAfterCurrentSong,
            pendingStopAtTrackEnd: stopAfterCurrentSong
        )
        emitState()

        let endTime = Date().addingTimeInterval(TimeInterval(totalSec))
        sleepTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let remaining = max(0.0, endTime.timeIntervalSinceNow)
                let remSec = Int64(ceil(remaining))
                let stopAfterPref = self.state.sleepTimer.stopAfterCurrentSong
                self.state.sleepTimer.remainingSeconds = remSec

                if remSec <= 0 {
                    break
                }

                if remSec <= 5 && !stopAfterPref {
                    self.sleepFadeVolumeScale = min(max(Float(remSec) / 5.0, 0.10), 1.0)
                    self.updateDeckMixerVolume()
                } else if self.sleepFadeVolumeScale != 1.0 {
                    self.sleepFadeVolumeScale = 1.0
                    self.updateDeckMixerVolume()
                }
                self.emitState()

                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }

            guard let self, !Task.isCancelled else { return }
            let shouldWaitTrackEnd = self.state.sleepTimer.stopAfterCurrentSong
            self.state.sleepTimer = SleepTimerState(
                remainingSeconds: 0,
                stopAfterCurrentSong: shouldWaitTrackEnd,
                pendingStopAtTrackEnd: shouldWaitTrackEnd
            )
            self.sleepFadeVolumeScale = 1.0
            self.updateDeckMixerVolume()
            if !shouldWaitTrackEnd {
                self.pause()
            }
            self.emitState()
        }
    }

    public func setSleepTimerStopAfterCurrentSong(_ stopAfter: Bool) {
        var timer = state.sleepTimer
        let nextPending = timer.remainingSeconds > 0 ? stopAfter : (timer.pendingStopAtTrackEnd && stopAfter)
        timer.stopAfterCurrentSong = stopAfter
        timer.pendingStopAtTrackEnd = nextPending
        state.sleepTimer = timer
        if stopAfter {
            sleepFadeVolumeScale = 1.0
            updateDeckMixerVolume()
        }
        emitState()
    }

    public func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepFadeVolumeScale = 1.0
        updateDeckMixerVolume()
        state.sleepTimer = SleepTimerState(
            remainingSeconds: 0,
            stopAfterCurrentSong: state.sleepTimer.stopAfterCurrentSong,
            pendingStopAtTrackEnd: false
        )
        emitState()
    }

    /// Consumes a pending track-end sleep stop when a track completes naturally.
    public func consumePendingSleepTrackEndStop() -> Bool {
        guard state.sleepTimer.pendingStopAtTrackEnd && state.sleepTimer.remainingSeconds == 0 else {
            return false
        }
        state.sleepTimer.pendingStopAtTrackEnd = false
        emitState()
        return true
    }

    // MARK: - Copyright / Unavailable Error Classifier (100% Android Parity)

    /// Distinguishes permanent copyright / unavailable / 403-404-410 errors from transient network outages
    /// so offline interruptions never spin-skip the entire playback queue.
    public static func isCopyrightOrUnavailableError(
        song: Song?,
        error: Error? = nil,
        message: String? = nil
    ) -> Bool {
        let combined = [message ?? "", error?.localizedDescription ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let lower = combined.lowercased()

        let explicitCopyrightKeywords = [
            "暂无播放版权", "暂无版权", "无版权", "无播放版权", "版权限制", "已下架", "版权"
        ]
        if explicitCopyrightKeywords.contains(where: { combined.contains($0) }) {
            return true
        }

        if let streamErr = error as? StreamDiskCacheError {
            switch streamErr {
            case .networkPermissionDisabled, .cancelled:
                return false
            case .invalidHTTPStatus(let code):
                if code == 403 || code == 404 || code == 410 { return true }
            default:
                break
            }
        }

        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut,
                 .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed:
                return false
            case .fileDoesNotExist:
                return true
            default:
                break
            }
        }

        let transientKeywords = [
            "已关闭「网络访问", "离线隔离", "timed out", "timeout", "network connection was lost",
            "internet connection appears to be offline", "could not connect", "cannot find host",
            "网络异常", "网络连接", "请求超时"
        ]
        if transientKeywords.contains(where: { combined.contains($0) || lower.contains($0) }) {
            return false
        }

        if song?.copyrightUnavailable == true {
            return true
        }

        let unavailableHints = [
            "暂未获取到播放链接", "无法获取歌曲播放地址", "无法获取播放地址",
            "无播放链接", "暂无播放源", "无可播放", "音频资源不存在",
            "本地音频文件路径已失效", "http 403", "http 404", "http 410"
        ]
        return unavailableHints.contains(where: { combined.contains($0) || lower.contains($0) })
    }

    // MARK: - Buffer Scheduling & Internal Loops

    private func primeDeckBuffers(_ deck: DeckState, count: Int) async throws {
        let gen = deck.generation
        for _ in 0 ..< max(1, count) {
            if deck.generation != gen || deck.reachedEOF { break }
            guard let chunkBox = try await deck.pipeline.decodeNextChunk(frameCount: Self.decodeChunkFrames) else {
                deck.reachedEOF = true
                break
            }
            scheduleChunk(chunkBox.buffer, on: deck, generation: gen)
        }
    }

    private func scheduleChunk(_ buffer: AVAudioPCMBuffer, on deck: DeckState, generation: UInt64) {
        guard deck.playerNode.engine === audioEngine else { return }
        deck.inFlightBuffers += 1
        deck.playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handleScheduledBufferCompleted(on: deck, generation: generation)
            }
        }
    }

    private func handleScheduledBufferCompleted(on deck: DeckState, generation: UInt64) {
        guard deck.generation == generation else { return }
        deck.inFlightBuffers = max(0, deck.inFlightBuffers - 1)

        if !deck.reachedEOF {
            scheduleTopUpIfNeeded(for: deck, generation: generation)
            return
        }

        if deck.inFlightBuffers == 0 && deck.slot == activeSlot {
            handleActiveDeckFinished(deck: deck, generation: generation)
        }
    }

    private func scheduleTopUpIfNeeded(for deck: DeckState, generation: UInt64) {
        guard deck.generation == generation,
              !deck.reachedEOF,
              !deck.isDecodingNext,
              deck.inFlightBuffers < Self.targetInFlightBuffers else {
            return
        }
        deck.isDecodingNext = true
        deck.feedTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { deck.isDecodingNext = false }
            while deck.generation == generation
                && !deck.reachedEOF
                && deck.inFlightBuffers < Self.targetInFlightBuffers
                && !Task.isCancelled {
                do {
                    guard let chunkBox = try await deck.pipeline.decodeNextChunk(frameCount: Self.decodeChunkFrames) else {
                        deck.reachedEOF = true
                        if deck.inFlightBuffers == 0 && deck.slot == self.activeSlot {
                            self.handleActiveDeckFinished(deck: deck, generation: generation)
                        }
                        break
                    }
                    guard deck.generation == generation else { break }
                    self.scheduleChunk(chunkBox.buffer, on: deck, generation: generation)
                } catch {
                    if deck.generation == generation && deck.slot == self.activeSlot {
                        let msg = error.localizedDescription
                        let isUnavail = Self.isCopyrightOrUnavailableError(song: deck.song, error: error, message: msg)
                        self.onEvent?(
                            .playbackError(
                                song: deck.song,
                                message: msg,
                                isCopyrightOrUnavailable: isUnavail,
                                reachedSkipCap: false
                            )
                        )
                    }
                    break
                }
            }
        }
    }

    private func handleActiveDeckFinished(deck: DeckState, generation: UInt64) {
        guard deck.generation == generation, deck.slot == activeSlot else { return }
        let finishedSong = deck.song
        let stoppedBySleep = consumePendingSleepTrackEndStop()
        state.isPlaying = false
        if state.durationMs > 0 {
            state.positionMs = state.durationMs
        }
        if stoppedBySleep {
            pauseEngineIfIdle()
        }
        emitState()
        onEvent?(.trackFinished(song: finishedSong, stoppedBySleepTimer: stoppedBySleep))
    }

    private func startCrossfadeEnvelope(
        outgoing: DeckState,
        incoming: DeckState,
        durationMs: Int64
    ) {
        crossfadeTask?.cancel()
        idleStandbyReclaimTask?.cancel()
        let clampedMs = min(max(durationMs, 150), Int64(CrossfadePolicy.maxCrossfadeSeconds) * 1000)
        let outgoingGen = outgoing.generation
        let incomingGen = incoming.generation

        if let outGain = outgoing.gainAudioUnit, let inGain = incoming.gainAudioUnit {
            // Pure audio-thread 64-bit sample-accurate equal-power sin/cos crossfade + 420ms silence drain tail
            outgoing.playerNode.volume = 1.0
            incoming.playerNode.volume = 1.0
            outGain.armEqualPowerFadeOut(durationMs: Int32(clampedMs))
            inGain.armEqualPowerFadeIn(durationMs: Int32(clampedMs))

            crossfadeTask = Task { @MainActor [weak self] in
                let totalWaitMs = clampedMs + CrossfadePolicy.silenceDrainTailMs
                try? await Task.sleep(nanoseconds: UInt64(totalWaitMs) * 1_000_000)
                guard let self, !Task.isCancelled else { return }
                if incoming.generation == incomingGen {
                    incoming.gainAudioUnit?.resetToUnity()
                }
                if outgoing.generation == outgoingGen {
                    await self.teardownDeck(outgoing)
                }
                self.crossfadeTask = nil
            }
            return
        }

        // Fallback safety envelope when AUv3 gain nodes are unavailable
        let totalDur = max(0.15, Double(clampedMs) / 1000.0)
        let startTime = Date()
        crossfadeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                let elapsed = Date().timeIntervalSince(startTime)
                let progress = Float(min(max(elapsed / totalDur, 0.0), 1.0))
                let (outG, inG) = CrossfadePolicy.computeEqualPowerGains(progress: progress)
                if outgoing.generation == outgoingGen {
                    outgoing.playerNode.volume = outG
                }
                if incoming.generation == incomingGen {
                    incoming.playerNode.volume = inG
                }
                if progress >= 1.0 {
                    break
                }
                try? await Task.sleep(nanoseconds: 16_666_666)
            }
            try? await Task.sleep(nanoseconds: UInt64(CrossfadePolicy.silenceDrainTailMs) * 1_000_000)
            guard let self, !Task.isCancelled else { return }
            if incoming.generation == incomingGen {
                incoming.playerNode.volume = 1.0
            }
            if outgoing.generation == outgoingGen {
                await self.teardownDeck(outgoing)
            }
            self.crossfadeTask = nil
        }
    }

    private func startClimaxFadeIn() {
        let gen = activeDeck.generation
        Task { @MainActor [weak self] in
            let steps = 24
            for step in 1 ... steps {
                guard let self, self.activeDeck.generation == gen, self.state.climaxModeEnabled else { return }
                self.climaxFadeVolumeScale = min(1.0, Float(step) / Float(steps))
                self.updateDeckMixerVolume()
                try? await Task.sleep(nanoseconds: 50_000_000) // 1.2s total fade-in
            }
        }
    }

    private func startProgressLoop() {
        progressTask?.cancel()
        progressTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.state.isPlaying {
                    return
                }
                let deck = self.activeDeck
                if let sampleRate = deck.formatInfo?.sampleRate, sampleRate > 0,
                   let nodeTime = deck.playerNode.lastRenderTime,
                   let playerTime = deck.playerNode.playerTime(forNodeTime: nodeTime) {
                    let currentFrame = max(0, deck.anchorFramePosition + playerTime.sampleTime)
                    let posMs = Int64((Double(currentFrame) / sampleRate) * 1000.0)
                    let clampedPos = self.state.durationMs > 0 ? min(posMs, self.state.durationMs) : max(0, posMs)
                    self.state.positionMs = clampedPos
                    self.state.bufferedPositionMs = await deck.pipeline.bufferedDurationMs()

                    // Climax 30s chorus envelope monitoring
                    if self.state.climaxModeEnabled, let song = deck.song {
                        let climaxEnd = song.effectiveClimaxEndMs
                        let fadeWindowMs: Int64 = 1_800
                        if clampedPos >= climaxEnd {
                            deck.feedTask?.cancel()
                            deck.feedTask = nil
                            if let engine = self._audioEngine,
                               let node = deck.existingPlayerNode,
                               node.engine === engine {
                                node.stop()
                            }
                            self.climaxFadeVolumeScale = 1.0
                            self.updateDeckMixerVolume()
                            self.handleActiveDeckFinished(deck: deck, generation: deck.generation)
                            return
                        } else if clampedPos >= climaxEnd - fadeWindowMs {
                            let remain = max(0, climaxEnd - clampedPos)
                            self.climaxFadeVolumeScale = max(0.05, Float(remain) / Float(fadeWindowMs))
                            self.updateDeckMixerVolume()
                            self.climaxFadeOutTriggeredForGen = deck.generation
                        }
                    }

                    // Standby D+5s preload + Short-track-adapted crossfade pre-trigger signal near track end
                    if let song = deck.song, self.state.durationMs > 0 {
                        let effectiveXfadeMs = CrossfadePolicy.computeEffectiveAutoCrossfadeMs(
                            configuredSeconds: self.state.crossfadeSeconds,
                            currentDurationMs: self.state.durationMs,
                            nextDurationMs: self.nextTrackDurationHintMs,
                            isRepeatOne: self.state.isRepeatOneMode,
                            climaxModeEnabled: self.state.climaxModeEnabled,
                            sleepPendingStopAtTrackEnd: self.state.sleepTimer.pendingStopAtTrackEnd
                                || self.state.sleepTimer.isInFinalFade,
                            usbDirectActive: self.state.isUsbDirectBypassActive
                        )
                        if effectiveXfadeMs > 0 {
                            let remainingMs = self.state.durationMs - clampedPos
                            let preloadThresholdMs = effectiveXfadeMs + CrossfadePolicy.secondaryPreloadLeadMs
                            if remainingMs > effectiveXfadeMs
                                && remainingMs <= preloadThresholdMs
                                && self.preloadTriggerDispatchedForGen != deck.generation {
                                self.preloadTriggerDispatchedForGen = deck.generation
                                self.onEvent?(.preloadStandbyRequested(song: song, remainingMs: remainingMs))
                            }
                            if remainingMs > 200
                                && remainingMs <= effectiveXfadeMs
                                && self.crossfadeTriggerDispatchedForGen != deck.generation {
                                self.crossfadeTriggerDispatchedForGen = deck.generation
                                self.onEvent?(.crossfadeTriggerRequested(song: song, remainingMs: remainingMs))
                            }
                        }
                    }

                    self.emitState()
                }
                let intervalNs: UInt64 = self.isBackgroundOrScreenOff ? 500_000_000 : 100_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    private func teardownDeck(_ deck: DeckState) async {
        deck.generation &+= 1
        deck.feedTask?.cancel()
        deck.feedTask = nil
        if let engine = _audioEngine,
           let node = deck.existingPlayerNode {
            if node.engine === engine {
                node.stop()
            }
            node.volume = 1.0
        }
        deck.gainAudioUnit?.resetToUnity()
        deck.inFlightBuffers = 0
        deck.reachedEOF = false
        deck.isPreloadedStandby = false
        deck.song = nil
        deck.formatInfo = nil
        await deck.pipeline.close()
    }

    private func stopPlaybackInternal(keepSongMetadata: Bool) {
        progressTask?.cancel()
        progressTask = nil
        crossfadeTask?.cancel()
        crossfadeTask = nil

        let dA = deckA
        let dB = deckB
        dA.generation &+= 1
        dB.generation &+= 1
        dA.feedTask?.cancel()
        dA.feedTask = nil
        dB.feedTask?.cancel()
        dB.feedTask = nil
        if let engine = _audioEngine {
            if let nA = dA.existingPlayerNode {
                if nA.engine === engine { nA.stop() }
                nA.volume = 1.0
            }
            if let nB = dB.existingPlayerNode {
                if nB.engine === engine { nB.stop() }
                nB.volume = 1.0
            }
        }
        dA.inFlightBuffers = 0
        dB.inFlightBuffers = 0
        dA.reachedEOF = false
        dB.reachedEOF = false
        dA.isPreloadedStandby = false
        dB.isPreloadedStandby = false
        dA.gainAudioUnit?.resetToUnity()
        dB.gainAudioUnit?.resetToUnity()
        dA.song = nil
        dB.song = nil
        dA.formatInfo = nil
        dB.formatInfo = nil

        Task {
            await dA.pipeline.close()
            await dB.pipeline.close()
        }

        state.isPlaying = false
        state.isBuffering = false
        state.formatInfo = nil
        state.bufferedPositionMs = 0
        if !keepSongMetadata {
            state.positionMs = 0
            state.currentSong = nil
            state.durationMs = 0
        }
        pauseEngineIfIdle()
        emitState()
    }

    private func applyTimePitchSettings() {
        guard let tp = _timePitchNode else { return }
        let rate = state.playbackSpeed
        let pitchCents = state.pitchSemitones * 100.0
        let isUnity = abs(rate - 1.0) < 0.005 && abs(pitchCents) < 0.5
        tp.rate = rate
        tp.pitch = pitchCents
        tp.bypass = isUnity
    }

    private func pushDspParamsToAudioUnit() {
        let mapped = AudioEffectParameterMapper.mapDspParams(
            config: currentEffectConfig,
            carCabinOverlay: currentCarOverlay,
            trackReplayGainDb: currentReplayGainDb,
            playbackDuckGain: currentPlaybackDuckGain,
            navSpectralDuckActive: currentNavSpectralDuckActive
        )
        masteringAudioUnit?.dspBypassed = state.isUsbDirectBypassActive
        masteringAudioUnit?.update(mapped)
        if state.isUsbDirectBypassActive {
            state.isPureBypass = true
        } else {
            state.isPureBypass = masteringAudioUnit?.isPureBypass
                ?? AudioEffectParameterMapper.isPureBypass(
                    config: currentEffectConfig,
                    carCabinOverlay: currentCarOverlay,
                    trackReplayGainDb: currentReplayGainDb,
                    playbackDuckGain: currentPlaybackDuckGain,
                    navSpectralDuckActive: currentNavSpectralDuckActive
                )
        }
    }

    private func refreshPowerOptimizationPolicy() {
        let pureBypass = masteringAudioUnit?.isPureBypass ?? state.isPureBypass
        let tpBypassed = _timePitchNode?.bypass ?? (abs(state.playbackSpeed - 1.0) < 0.005 && abs(state.pitchSemitones) < 0.005)
        let useLowPowerMode = isBackgroundOrScreenOff && pureBypass && tpBypassed
        masteringAudioUnit?.telemetryEnabled = useLowPowerMode ? false : userRequestedTelemetry
        let preferredIOBuffer: TimeInterval = useLowPowerMode ? 0.023 : 0.005
        onEvent?(.preferredIOBufferDurationChanged(preferredIOBuffer))
    }

    private func updateDeckMixerVolume() {
        _deckMixer?.outputVolume = min(max(sleepFadeVolumeScale * climaxFadeVolumeScale, 0.0), 1.0)
    }

    private func ensureEngineRunning() throws {
        if !audioEngine.isRunning {
            audioEngine.prepare()
            try audioEngine.start()
        }
    }

    private func pauseEngineIfIdle() {
        if !state.isPlaying && !standaloneAmbientActive, let engine = _audioEngine, engine.isRunning {
            engine.pause()
        }
    }

    private func emitState() {
        onEvent?(.stateChanged(state))
    }
}
