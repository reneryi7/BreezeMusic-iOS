import BreezeAudioEngine
import BreezeCore
import BreezeKugouKit
import Foundation
import Observation

// MARK: - AudioRecognizePhase

public enum AudioRecognizePhase: String, Hashable, Sendable {
    case idle = "IDLE"
    case permissionRequired = "PERMISSION_REQUIRED"
    case permissionDisabledInApp = "PERMISSION_DISABLED_IN_APP"
    case listening = "LISTENING"
    case matching = "MATCHING"
    case matched = "MATCHED"
    case noMatch = "NO_MATCH"
    case error = "ERROR"
}

// MARK: - AudioRecognizeViewModel (@Observable @MainActor)

/// 端侧免登录听歌识曲状态机与流式分段匹配调度器（对标 Android `AudioRecognizeViewModel.kt`）：
/// - 启动前自动暂停主播放器音乐，避免扬声器串音干扰声纹采集；
/// - 录音期间在 `3.6s / 6.6s / 9.6s` 自动取内存快照并基于同一 `fpid` 静默发起流式递进比对，
///   命中高置信度（`>= 68%`）立即早停释放麦克风并出歌；12s 自动提交完整片段；
/// - 若命中歌曲缺失可播 Hash，自动在端侧执行一次轻量关键词检索补全并合并高质量封面与元数据；
/// - 退页、切后台 (`scenePhase != .active`) 或销毁时瞬间停录释放硬件并还原 `.playback` 音频会话；
/// - 本地原子持久化最近 20 条 `RecognizedSongRecord`（仅存于设备端，零云端上传）。
@Observable
@MainActor
public final class AudioRecognizeViewModel {
    public static let minManualMatchMs: Int64 = 2_200
    public static let minPcmSubmitBytes: Int = 16_000
    public static let progressiveEarlyStopConfidence: Int = 68
    public static let progressiveCheckpointsMs: [Int64] = [3_600, 6_600, 9_600]
    public nonisolated static let maxHistoryRecords: Int = 20
    private nonisolated static let historyFileName = "audio_recognize_history_v1.json"

    // MARK: - Observable UI State

    public private(set) var phase: AudioRecognizePhase = .idle
    public private(set) var elapsedMs: Int64 = 0
    public let maxDurationMs: Int64 = Int64(AudioRecognitionRecorder.maxRecordSeconds) * 1_000
    public private(set) var audioLevel: Float = 0
    public private(set) var statusHint: String = "轻点声纹按钮，开始聆听周围旋律"
    public private(set) var subHint: String = "请将手机靠近音源，保持周围相对清晰"
    public private(set) var candidates: [AudioMatchCandidate] = []
    public private(set) var serverTimeMs: Int = 0
    public private(set) var errorMessage: String = ""
    public private(set) var recentHistory: [RecognizedSongRecord] = []

    public var bestMatch: AudioMatchCandidate? {
        candidates.first
    }

    public var isRecognizingActive: Bool {
        phase == .listening || phase == .matching
    }

    // MARK: - Host Gate & Playback Callbacks

    @ObservationIgnored public var isMicrophonePermissionEnabledProvider: () -> Bool = { true }
    @ObservationIgnored public var isNetworkAccessEnabledProvider: () -> Bool = { true }
    @ObservationIgnored public var onPauseMainMusic: () -> Void = {}

    // MARK: - Dependencies & Session State

    @ObservationIgnored private let audioMatchRepo: KugouAudioMatchRepository
    @ObservationIgnored private let catalogRepo: KugouSearchAndCatalogRepository
    @ObservationIgnored private let recorder: AudioRecognitionRecorder
    @ObservationIgnored private let historyStore: AtomicFileStore

    @ObservationIgnored private var sessionSeq: UInt64 = 0
    @ObservationIgnored private var activeSessionFpid: Int64 = 0
    @ObservationIgnored private var isProgressiveMatchInFlight: Bool = false
    @ObservationIgnored private var hasHydratedHistory: Bool = false

    @ObservationIgnored nonisolated(unsafe) private var timerTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var matchTask: Task<Void, Never>?

    public init(
        kugouClient: KugouClient = KugouClient(),
        audioSessionController: AudioSessionController? = nil,
        historyStore: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/AudioRecognize")
        ),
        onPauseMainMusic: @escaping () -> Void = {}
    ) {
        self.audioMatchRepo = kugouClient.audioMatch
        self.catalogRepo = kugouClient.searchAndCatalog
        self.recorder = AudioRecognitionRecorder(audioSessionController: audioSessionController)
        self.historyStore = historyStore
        self.onPauseMainMusic = onPauseMainMusic
    }

    public init(
        audioMatchRepo: KugouAudioMatchRepository,
        catalogRepo: KugouSearchAndCatalogRepository,
        recorder: AudioRecognitionRecorder,
        historyStore: AtomicFileStore = AtomicFileStore(
            container: .applicationSupport(subdirectory: "BreezeMusic/AudioRecognize")
        ),
        onPauseMainMusic: @escaping () -> Void = {}
    ) {
        self.audioMatchRepo = audioMatchRepo
        self.catalogRepo = catalogRepo
        self.recorder = recorder
        self.historyStore = historyStore
        self.onPauseMainMusic = onPauseMainMusic
    }

    deinit {
        timerTask?.cancel()
        matchTask?.cancel()
        recorder.stopAndRelease()
    }

    // MARK: - History Hydration & Management (Local-Only, Zero Cloud Upload)

    public func ensureHistoryLoaded() {
        guard !hasHydratedHistory else { return }
        hasHydratedHistory = true
        let store = historyStore
        Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) {
                (store.readCodable([RecognizedSongRecord].self, fromRelativePath: Self.historyFileName) ?? [])
                    .map { $0.sanitized() }
            }.value
            guard let self else { return }
            self.recentHistory = Array(loaded.prefix(Self.maxHistoryRecords))
        }
    }

    public func removeHistoryRecord(_ record: RecognizedSongRecord) {
        recentHistory.removeAll { $0.id == record.id }
        persistHistory(recentHistory)
    }

    public func clearHistory() {
        recentHistory = []
        let store = historyStore
        Task.detached(priority: .utility) {
            try? store.delete(relativePath: Self.historyFileName)
        }
    }

    // MARK: - Permission & Lifecycle Helpers

    public func refreshPermissionAfterForegroundReturn() {
        if phase == .permissionRequired && AudioRecognitionRecorder.hasMicrophonePermission() {
            if isMicrophonePermissionEnabledProvider() {
                resetToIdle()
            } else {
                markDisabledInAppPermission()
            }
        }
    }

    public func resetToIdle() {
        phase = .idle
        elapsedMs = 0
        audioLevel = 0
        statusHint = "轻点声纹按钮，开始聆听周围旋律"
        subHint = "请将手机靠近音源，保持周围相对清晰"
        errorMessage = ""
    }

    public func markPermissionRequired(
        message: String = "未获得系统麦克风权限，无法采集环境旋律。请前往「设置 → 隐私与安全性 → 麦克风」开启后重试。"
    ) {
        stopListeningInternal(resetToIdle: false)
        phase = .permissionRequired
        elapsedMs = 0
        statusHint = "需要麦克风权限"
        subHint = message
        errorMessage = ""
    }

    public func markDisabledInAppPermission() {
        stopListeningInternal(resetToIdle: false)
        phase = .permissionDisabledInApp
        elapsedMs = 0
        statusHint = "麦克风拾音开关已关闭"
        subHint = "您已在「设置 → 权限与隐私中心」关闭了听歌识曲麦克风能力，开启后即可使用。"
        errorMessage = ""
    }

    /// 切后台或锁屏瞬间调用：立即释放麦克风并还原 `.playback` 会话。
    public func handleBackgroundTransition() {
        if isRecognizingActive || recorder.isRecording {
            stopListening(resetToIdle: true)
        }
    }

    // MARK: - Start Recognition Flow (Permission -> Auto-Pause -> 3.6/6.6/9.6/12s Progressive Match)

    public func requestPermissionAndStart() {
        ensureHistoryLoaded()

        guard isMicrophonePermissionEnabledProvider() else {
            markDisabledInAppPermission()
            return
        }
        guard isNetworkAccessEnabledProvider() else {
            stopListeningInternal(resetToIdle: false)
            phase = .error
            statusHint = "网络访问已关闭"
            subHint = "请先在「设置 → 权限与隐私中心」中开启网络访问权限"
            errorMessage = "已关闭网络访问权限"
            return
        }

        if AudioRecognitionRecorder.hasMicrophonePermission() {
            startListening()
            return
        }

        Task { [weak self] in
            let granted = await AudioRecognitionRecorder.requestMicrophonePermission()
            guard let self else { return }
            if granted {
                self.startListening()
            } else {
                self.markPermissionRequired()
            }
        }
    }

    public func startListening() {
        ensureHistoryLoaded()

        guard isMicrophonePermissionEnabledProvider() else {
            markDisabledInAppPermission()
            return
        }
        guard isNetworkAccessEnabledProvider() else {
            stopListeningInternal(resetToIdle: false)
            phase = .error
            statusHint = "网络访问已关闭"
            subHint = "请先在「设置 → 权限与隐私中心」中开启网络访问权限"
            errorMessage = "已关闭网络访问权限"
            return
        }
        guard AudioRecognitionRecorder.hasMicrophonePermission() else {
            markPermissionRequired()
            return
        }

        // 1. 立即暂停当前主音乐播放，防止串音
        onPauseMainMusic()

        // 2. 清理上一轮会话并递增 sessionSeq + 生成本轮唯一 fpid
        timerTask?.cancel()
        timerTask = nil
        matchTask?.cancel()
        matchTask = nil
        sessionSeq &+= 1
        let currentSession = sessionSeq
        let fpid = Int64(Date().timeIntervalSince1970 * 1000)
        activeSessionFpid = fpid
        isProgressiveMatchInFlight = false
        recorder.stopAndRelease()

        audioLevel = 0
        elapsedMs = 0
        candidates = []
        serverTimeMs = 0
        errorMessage = ""
        phase = .listening
        statusHint = "正在聆听周围旋律…"
        subHint = "请将手机靠近音源，保持环境相对清晰"

        let callbacks = AudioRecognitionRecorder.Callbacks(
            onAudioLevel: { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, self.sessionSeq == currentSession, self.phase == .listening else { return }
                    self.audioLevel = level
                }
            },
            onMaxDurationReached: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.sessionSeq == currentSession, self.phase == .listening else { return }
                    let fullPcm = self.recorder.snapshotPcmData()
                    self.triggerFinalMatch(sessionId: currentSession, fpid: fpid, pcmData: fullPcm)
                }
            },
            onHardwareError: { [weak self] message in
                Task { @MainActor [weak self] in
                    guard let self, self.sessionSeq == currentSession else { return }
                    self.stopListeningInternal(resetToIdle: false)
                    self.phase = .error
                    self.statusHint = "麦克风启动受阻"
                    self.subHint = message
                    self.errorMessage = message
                }
            }
        )

        let started = recorder.start(callbacks: callbacks)
        guard sessionSeq == currentSession else { return }

        if !started {
            if phase == .listening {
                phase = .error
                elapsedMs = 0
                statusHint = "麦克风启动受阻"
                subHint = "未能初始化麦克风录音，请重试或确认麦克风未被其他应用占用"
                errorMessage = "未能初始化麦克风录音"
            }
            return
        }

        // 3. 启动 80ms 节拍计时与 3.6s / 6.6s / 9.6s 流式递进探测
        let startDate = Date()
        var triggeredCheckpoints = Array(repeating: false, count: Self.progressiveCheckpointsMs.count)
        let capMs = maxDurationMs

        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.sessionSeq == currentSession, self.phase == .listening, self.recorder.isRecording else {
                    return
                }

                let nowElapsed = min(max(Int64(Date().timeIntervalSince(startDate) * 1000.0), 0), capMs)
                self.elapsedMs = nowElapsed

                let nextHint: String
                if nowElapsed < 3_600 {
                    nextHint = "正在聆听周围旋律…"
                } else if nowElapsed < 6_600 {
                    nextHint = "正在提取声纹特征…"
                } else if nowElapsed < 9_600 {
                    nextHint = "正在精准比对曲库…"
                } else {
                    nextHint = "正在进行深度识别…"
                }
                if self.statusHint != nextHint {
                    self.statusHint = nextHint
                }

                for idx in Self.progressiveCheckpointsMs.indices {
                    if !triggeredCheckpoints[idx] && nowElapsed >= Self.progressiveCheckpointsMs[idx] {
                        triggeredCheckpoints[idx] = true
                        if !self.isProgressiveMatchInFlight {
                            self.isProgressiveMatchInFlight = true
                            let snapshot = self.recorder.snapshotPcmData()
                            self.launchProgressiveMatch(sessionId: currentSession, fpid: fpid, pcmData: snapshot)
                        }
                    }
                }

                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
    }

    /// 用户在聆听中途（>= 2.2s）主动点击「立即识别」。
    @discardableResult
    public func finishEarlyAndMatch() -> Bool {
        guard phase == .listening else { return false }
        let recorded = max(elapsedMs, recorder.recordedDurationMs())
        guard recorded >= Self.minManualMatchMs else { return false }

        let currentSession = sessionSeq
        let fpid = activeSessionFpid > 0 ? activeSessionFpid : Int64(Date().timeIntervalSince1970 * 1000)
        let pcm = recorder.snapshotPcmData()
        timerTask?.cancel()
        timerTask = nil
        recorder.stopAndRelease()
        audioLevel = 0
        triggerFinalMatch(sessionId: currentSession, fpid: fpid, pcmData: pcm)
        return true
    }

    /// 停止识别并立即释放麦克风资源与还原 `.playback` 会话。
    public func stopListening(resetToIdle: Bool = true) {
        stopListeningInternal(resetToIdle: resetToIdle)
    }

    // MARK: - Progressive & Final Fingerprint Matching

    private func launchProgressiveMatch(sessionId: UInt64, fpid: Int64, pcmData: Data) {
        guard pcmData.count >= Self.minPcmSubmitBytes else {
            isProgressiveMatchInFlight = false
            return
        }

        matchTask?.cancel()
        let repo = audioMatchRepo
        matchTask = Task { [weak self] in
            defer {
                if let self {
                    self.isProgressiveMatchInFlight = false
                }
            }
            do {
                let response = try await repo.recognizeAudioPcm(pcmData, fpid: fpid, enrichMetadata: true)
                guard !Task.isCancelled, let self, self.sessionSeq == sessionId else { return }
                let topConfidence = response.candidates.first?.confidencePercent ?? 0
                if !response.candidates.isEmpty && topConfidence >= Self.progressiveEarlyStopConfidence {
                    let hydrated = await self.ensurePlayableHashes(for: response.candidates)
                    guard !Task.isCancelled, self.sessionSeq == sessionId else { return }
                    self.onMatchedSuccess(
                        sessionId: sessionId,
                        candidates: hydrated,
                        serverTimeMs: response.serverTimeMs
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                // 分段探测遇网络抖动静默忽略，等待下一检查点或 12 秒最终完整提交
            }
        }
    }

    private func triggerFinalMatch(sessionId: UInt64, fpid: Int64, pcmData: Data) {
        guard sessionSeq == sessionId else { return }
        timerTask?.cancel()
        timerTask = nil
        matchTask?.cancel()
        matchTask = nil
        isProgressiveMatchInFlight = false
        recorder.stopAndRelease()
        audioLevel = 0

        guard pcmData.count >= Self.minPcmSubmitBytes else {
            phase = .noMatch
            statusHint = "声音片段过短"
            subHint = "未采集到足够清晰的音乐信号，请靠近扬声器再试一次"
            return
        }

        phase = .matching
        statusHint = "正在最终匹配曲库…"
        subHint = "即将揭晓识别结果"

        let repo = audioMatchRepo
        matchTask = Task { [weak self] in
            do {
                let response = try await repo.recognizeAudioPcm(pcmData, fpid: fpid, enrichMetadata: true)
                guard !Task.isCancelled, let self, self.sessionSeq == sessionId else { return }

                if !response.candidates.isEmpty {
                    let hydrated = await self.ensurePlayableHashes(for: response.candidates)
                    guard !Task.isCancelled, self.sessionSeq == sessionId else { return }
                    self.onMatchedSuccess(
                        sessionId: sessionId,
                        candidates: hydrated,
                        serverTimeMs: response.serverTimeMs
                    )
                } else {
                    self.phase = .noMatch
                    self.statusHint = "暂未识别到匹配歌曲"
                    self.subHint = "环境嘈杂、人声干扰或纯清唱可能影响声纹命中，建议靠近音源重试"
                    self.candidates = []
                    self.serverTimeMs = response.serverTimeMs
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.sessionSeq == sessionId else { return }
                let msg = error.localizedDescription.isEmpty ? "网络连接异常，请稍后重试" : error.localizedDescription
                self.phase = .error
                self.statusHint = "识别暂时失败"
                self.subHint = msg
                self.errorMessage = msg
            }
        }
    }

    /// 缺失 Hash 二次兜底补全：保障最佳匹配及前排候选立即可播。
    private func ensurePlayableHashes(for rawCandidates: [AudioMatchCandidate]) async -> [AudioMatchCandidate] {
        var result = rawCandidates
        let limit = min(3, result.count)
        for i in 0 ..< limit {
            if Task.isCancelled { break }
            let song = result[i].song
            let hasHash = !song.hash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !song.hash128.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !song.hash320.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !song.hashFlac.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if hasHash { continue }

            let keyword = "\(song.title) \(song.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { continue }
            if let searched = try? await catalogRepo.searchSongs(keyword: keyword, page: 1, pageSize: 5).songs,
               let hit = searched.first(where: { $0.title.localizedCaseInsensitiveContains(song.title) }) ?? searched.first {
                var patched = hit
                if patched.coverUrl.isEmpty { patched.coverUrl = song.coverUrl }
                if patched.album.isEmpty { patched.album = song.album }
                result[i] = AudioMatchCandidate(
                    song: patched,
                    confidencePercent: result[i].confidencePercent,
                    rawDist: result[i].rawDist,
                    versionSuffix: result[i].versionSuffix,
                    hitScore: result[i].hitScore
                )
            }
        }
        return result
    }

    private func onMatchedSuccess(
        sessionId: UInt64,
        candidates: [AudioMatchCandidate],
        serverTimeMs: Int
    ) {
        guard sessionSeq == sessionId else { return }
        timerTask?.cancel()
        timerTask = nil
        recorder.stopAndRelease()
        audioLevel = 0

        if let top = candidates.first {
            appendLocalHistoryRecord(song: top.song, confidencePercent: top.confidencePercent)
        }

        self.candidates = candidates
        self.serverTimeMs = serverTimeMs
        self.phase = .matched
        self.statusHint = "识别成功"
        self.subHint = candidates.count > 1
            ? "为你找到 \(candidates.count) 个匹配版本"
            : "已精准锁定曲库原声"
        self.errorMessage = ""
    }

    private func stopListeningInternal(resetToIdle: Bool) {
        sessionSeq &+= 1
        activeSessionFpid = 0
        timerTask?.cancel()
        timerTask = nil
        matchTask?.cancel()
        matchTask = nil
        isProgressiveMatchInFlight = false
        recorder.stopAndRelease()
        audioLevel = 0

        if resetToIdle && (phase == .listening || phase == .matching) {
            self.resetToIdle()
        }
    }

    private func appendLocalHistoryRecord(song: Song, confidencePercent: Int) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let record = RecognizedSongRecord(
            song: song.sanitized(),
            confidencePercent: confidencePercent,
            recognizedAtMs: nowMs
        )
        let dedupKey = song.hash.isEmpty ? song.id.lowercased() : song.hash.lowercased()
        var updated = recentHistory.filter { existing in
            let k = existing.song.hash.isEmpty ? existing.song.id.lowercased() : existing.song.hash.lowercased()
            return k != dedupKey
        }
        updated.insert(record, at: 0)
        if updated.count > Self.maxHistoryRecords {
            updated = Array(updated.prefix(Self.maxHistoryRecords))
        }
        recentHistory = updated
        persistHistory(updated)
    }

    private func persistHistory(_ records: [RecognizedSongRecord]) {
        let store = historyStore
        Task.detached(priority: .utility) {
            try? store.writeCodable(records, toRelativePath: Self.historyFileName)
        }
    }
}
