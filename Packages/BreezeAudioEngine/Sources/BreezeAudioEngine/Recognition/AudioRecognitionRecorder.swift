import Foundation
import AVFoundation
import BreezeCore
#if canImport(UIKit)
import UIKit
#endif

/// Pure on-device audio recognition PCM capture engine tailored for Kugou fingerprint matching.
///
/// Design invariants:
/// - Target format strictly locked to **8000 Hz / Mono / 16-bit Signed Little-Endian PCM**;
/// - Strictly in-memory ring/append buffer capped at **12 seconds (192,000 bytes)** — zero disk writes;
/// - Uses `AVAudioSession` category `.playAndRecord` with `.measurement` mode (disables aggressive voice
///   denoising & AGC to preserve flat music spectrum, matching Android `VOICE_RECOGNITION`);
/// - Uses `AVAudioEngine.inputNode` + `AVAudioConverter` anti-aliasing downsampling with software fallback;
/// - Supports non-blocking `snapshotPcmData()` & `recordedDurationMs()` mid-capture for progressive
///   3.6s / 6.6s / 9.6s / 12s streaming fingerprint recognition;
/// - Immediately releases microphone and restores `.playback` route on stop, interruption, or backgrounding.
public final class AudioRecognitionRecorder: @unchecked Sendable {
    public static let targetSampleRate: Int = 8_000
    public static let bytesPerSample: Int = 2
    public static let maxRecordSeconds: Int = 12
    public static let maxPcmBytes: Int = targetSampleRate * bytesPerSample * maxRecordSeconds // 192,000 bytes
    private static let zeroInputTimeoutNs: UInt64 = 1_500_000_000 // 1.5s watchdog

    public struct Callbacks: Sendable {
        public var onAudioLevel: (@Sendable (Float) -> Void)?
        public var onMaxDurationReached: (@Sendable () -> Void)?
        public var onHardwareError: (@Sendable (String) -> Void)?
        public var onWillStartCapture: (@Sendable () -> Void)?
        public var onDidStopCapture: (@Sendable () -> Void)?

        public init(
            onAudioLevel: (@Sendable (Float) -> Void)? = nil,
            onMaxDurationReached: (@Sendable () -> Void)? = nil,
            onHardwareError: (@Sendable (String) -> Void)? = nil,
            onWillStartCapture: (@Sendable () -> Void)? = nil,
            onDidStopCapture: (@Sendable () -> Void)? = nil
        ) {
            self.onAudioLevel = onAudioLevel
            self.onMaxDurationReached = onMaxDurationReached
            self.onHardwareError = onHardwareError
            self.onWillStartCapture = onWillStartCapture
            self.onDidStopCapture = onDidStopCapture
        }
    }

    private let lifecycleLock = NSLock()
    private let bufferLock = NSLock()

    private var sessionId: UInt64 = 0
    private var recordingFlag: Bool = false
    private var captureEngine: AVAudioEngine?
    private var pcmStorage = Data()
    private var smoothedLevel: Float = 0
    private var lastNonEmptyInputTimeNs: UInt64 = 0
    private var watchdogTask: Task<Void, Never>?
    private var notificationObservers: [NSObjectProtocol] = []
    private var activeCallbacks = Callbacks()

    private weak var audioSessionController: AudioSessionController?
    private var didAcquireAudioSession: Bool = false

    public init(audioSessionController: AudioSessionController? = nil) {
        self.audioSessionController = audioSessionController
        self.pcmStorage.reserveCapacity(Self.targetSampleRate * Self.bytesPerSample * 6)
    }

    deinit {
        stopAndRelease()
    }

    // MARK: - Public Pure DSP / Conversion Helpers (Unit-Testable)

    /// Downsamples 16-bit Signed Mono PCM to 8000 Hz Signed 16-bit Little-Endian bytes using box anti-aliasing.
    public static func downsampleMono16BitTo8kHzBytes(
        samples: [Int16],
        sampleCount: Int? = nil,
        sourceSampleRate: Int
    ) -> Data {
        let safeCount = max(0, min(sampleCount ?? samples.count, samples.count))
        guard safeCount > 0 else { return Data() }
        if sourceSampleRate <= targetSampleRate {
            return shortsToLittleEndianData(samples: samples, count: safeCount)
        }
        // Fast integer 2:1 path for 16 kHz -> 8 kHz (zero floating-point conversion)
        if sourceSampleRate == targetSampleRate * 2 {
            let outCount = max(1, safeCount >> 1)
            var out = Data(count: outCount * 2)
            out.withUnsafeMutableBytes { rawOut in
                let dst = rawOut.bindMemory(to: UInt8.self)
                for i in 0 ..< outCount {
                    let idx0 = i << 1
                    let s0 = Int32(samples[idx0])
                    let s1 = (idx0 + 1 < safeCount) ? Int32(samples[idx0 + 1]) : s0
                    let avg = (s0 + s1) >> 1
                    let bits = UInt16(bitPattern: Int16(clamping: avg))
                    dst[i << 1] = UInt8(bits & 0xFF)
                    dst[(i << 1) + 1] = UInt8((bits >> 8) & 0xFF)
                }
            }
            return out
        }

        let ratio = Double(sourceSampleRate) / Double(targetSampleRate)
        let outCount = max(1, Int(Double(safeCount) / ratio))
        var out = Data(count: outCount * 2)
        out.withUnsafeMutableBytes { rawOut in
            let dst = rawOut.bindMemory(to: UInt8.self)
            for i in 0 ..< outCount {
                let start = max(0, min(Int(Double(i) * ratio), safeCount - 1))
                let end = max(start + 1, min(Int(Double(i + 1) * ratio), safeCount))
                var sum: Int64 = 0
                for j in start ..< end {
                    sum += Int64(samples[j])
                }
                let avg = Int32(clamping: sum / Int64(end - start))
                let bits = UInt16(bitPattern: Int16(clamping: avg))
                dst[i * 2] = UInt8(bits & 0xFF)
                dst[i * 2 + 1] = UInt8((bits >> 8) & 0xFF)
            }
        }
        return out
    }

    /// Downsamples interleaved/mono Float32 PCM (`[-1, 1]`) directly to 8000 Hz Mono Int16 LE bytes.
    public static func downsampleFloat32To8kHzInt16LE(
        samples: [Float],
        sourceSampleRate: Int,
        channelCount: Int = 1
    ) -> Data {
        let channels = max(1, channelCount)
        let frameCount = samples.count / channels
        guard frameCount > 0, sourceSampleRate > 0 else { return Data() }

        var monoShorts = [Int16](repeating: 0, count: frameCount)
        if channels == 1 {
            for i in 0 ..< frameCount {
                let clamped = max(-1.0, min(1.0, samples[i]))
                let scaled = (clamped * 32767.0).rounded()
                monoShorts[i] = Int16(clamping: Int32(scaled))
            }
        } else {
            let invChannels = 1.0 / Float(channels)
            for frame in 0 ..< frameCount {
                var sum: Float = 0
                let base = frame * channels
                for ch in 0 ..< channels {
                    sum += samples[base + ch]
                }
                let clamped = max(-1.0, min(1.0, sum * invChannels))
                let scaled = (clamped * 32767.0).rounded()
                monoShorts[frame] = Int16(clamping: Int32(scaled))
            }
        }
        return downsampleMono16BitTo8kHzBytes(
            samples: monoShorts,
            sampleCount: frameCount,
            sourceSampleRate: sourceSampleRate
        )
    }

    /// Encodes `Int16` samples into strict Little-Endian byte order.
    public static func shortsToLittleEndianData(samples: [Int16], count: Int? = nil) -> Data {
        let safeCount = max(0, min(count ?? samples.count, samples.count))
        guard safeCount > 0 else { return Data() }
        var out = Data(count: safeCount * 2)
        out.withUnsafeMutableBytes { rawOut in
            let dst = rawOut.bindMemory(to: UInt8.self)
            for i in 0 ..< safeCount {
                let bits = UInt16(bitPattern: samples[i])
                dst[i * 2] = UInt8(bits & 0xFF)
                dst[i * 2 + 1] = UInt8((bits >> 8) & 0xFF)
            }
        }
        return out
    }

    /// Computes perceptual normalized energy `[0, 1]` from 16-bit PCM samples (`-54 dBFS .. -6 dBFS -> 0..1`).
    public static func computeNormalizedEnergy(samples: [Int16], sampleCount: Int? = nil) -> Float {
        let safeCount = max(0, min(sampleCount ?? samples.count, samples.count))
        guard safeCount > 0 else { return 0 }
        var sumSq: Int64 = 0
        for i in 0 ..< safeCount {
            let v = Int64(samples[i])
            sumSq &+= v &* v
        }
        let rms = sqrt(Double(sumSq) / (Double(safeCount) * 1_073_741_824.0))
        return rmsToNormalizedEnergy(rms)
    }

    /// Computes perceptual normalized energy `[0, 1]` from normalized Float32 samples (`[-1, 1]`).
    public static func computeNormalizedEnergy(floatSamples: UnsafeBufferPointer<Float>) -> Float {
        let count = floatSamples.count
        guard count > 0 else { return 0 }
        var sumSq: Double = 0
        for i in 0 ..< count {
            let v = Double(floatSamples[i])
            sumSq += v * v
        }
        let rms = sqrt(sumSq / Double(count))
        return rmsToNormalizedEnergy(rms)
    }

    /// Computes perceptual normalized energy `[0, 1]` from a Float32 array.
    public static func computeNormalizedEnergy(floatSamples: [Float]) -> Float {
        floatSamples.withUnsafeBufferPointer { computeNormalizedEnergy(floatSamples: $0) }
    }

    private static func rmsToNormalizedEnergy(_ rms: Double) -> Float {
        guard rms > 1e-5, rms.isFinite else { return 0 }
        let db = 20.0 * log10(rms)
        let normalized = Float((db + 54.0) / 48.0)
        return min(max(normalized, 0), 1)
    }

    // MARK: - Microphone Permission Helper

    public static func hasMicrophonePermission() -> Bool {
        #if os(iOS) || os(tvOS) || os(visionOS)
        return AVAudioApplication.shared.recordPermission == .granted
        #else
        return true
        #endif
    }

    public static func requestMicrophonePermission() async -> Bool {
        #if os(iOS) || os(tvOS) || os(visionOS)
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
        #else
        return true
        #endif
    }

    // MARK: - Recording State & Snapshots

    public var isRecording: Bool {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        return recordingFlag
    }

    /// Non-blocking snapshot of accumulated 8000 Hz / Mono / Int16 LE PCM data.
    /// Suitable for progressive 3.6s / 6.6s / 9.6s / 12s fingerprint matching while recording continues.
    public func snapshotPcmData() -> Data {
        bufferLock.lock()
        defer { bufferLock.unlock() }
        return pcmStorage
    }

    /// Returns accumulated recording duration in milliseconds.
    public func recordedDurationMs() -> Int64 {
        bufferLock.lock()
        let byteCount = pcmStorage.count
        bufferLock.unlock()
        let bytesPerSecond = Int64(Self.targetSampleRate * Self.bytesPerSample)
        guard bytesPerSecond > 0 else { return 0 }
        return (Int64(byteCount) * 1000) / bytesPerSecond
    }

    /// Clears the in-memory PCM buffer.
    public func clearBuffer() {
        bufferLock.lock()
        pcmStorage.removeAll(keepingCapacity: true)
        bufferLock.unlock()
    }

    // MARK: - Lifecycle Control

    /// Starts real-time microphone capture into memory (max 12s / 192KB).
    /// Returns `true` when hardware capture is running.
    @MainActor
    @discardableResult
    public func start(callbacks: Callbacks) -> Bool {
        stopAndRelease()

        let mySessionId: UInt64
        lifecycleLock.lock()
        sessionId &+= 1
        mySessionId = sessionId
        activeCallbacks = callbacks
        smoothedLevel = 0
        lastNonEmptyInputTimeNs = DispatchTime.now().uptimeNanoseconds
        lifecycleLock.unlock()

        clearBuffer()

        #if os(iOS) || os(tvOS) || os(visionOS)
        guard Self.hasMicrophonePermission() else {
            callbacks.onHardwareError?("未获得麦克风录音权限，请在「设置 → 隐私与安全性 → 麦克风」中允许微风音乐访问")
            return false
        }
        #endif

        callbacks.onWillStartCapture?()

        do {
            try configureRecognitionAudioSessionOnMain()
        } catch {
            callbacks.onHardwareError?("无法切换至听歌识曲音频通道：\(error.localizedDescription)")
            return false
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            restorePlaybackAudioSessionIfNeeded()
            callbacks.onHardwareError?("无法初始化麦克风，请检查系统录音权限或确认麦克风未被其他应用占用")
            return false
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: Double(Self.targetSampleRate),
            channels: 1,
            interleaved: true
        ) else {
            restorePlaybackAudioSessionIfNeeded()
            callbacks.onHardwareError?("音频格式初始化失败")
            return false
        }

        let converter = AVAudioConverter(from: hwFormat, to: targetFormat)
        converter?.sampleRateConverterQuality = AVFoundation.AVAudioQuality.high.rawValue
        let tapFrameCount = AVAudioFrameCount(max(512, Int(hwFormat.sampleRate * 0.04))) // ~40ms cadence

        inputNode.installTap(onBus: 0, bufferSize: tapFrameCount, format: hwFormat) { [weak self] buffer, _ in
            self?.handleIncomingAudioBuffer(
                buffer,
                hwFormat: hwFormat,
                targetFormat: targetFormat,
                converter: converter,
                sessionId: mySessionId
            )
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            engine.stop()
            restorePlaybackAudioSessionIfNeeded()
            callbacks.onHardwareError?("麦克风启动失败：\(error.localizedDescription)")
            return false
        }

        lifecycleLock.lock()
        guard sessionId == mySessionId else {
            lifecycleLock.unlock()
            inputNode.removeTap(onBus: 0)
            engine.stop()
            restorePlaybackAudioSessionIfNeeded()
            return false
        }
        captureEngine = engine
        recordingFlag = true
        installSystemSafetyObservers(sessionId: mySessionId)
        startNoInputWatchdog(sessionId: mySessionId)
        lifecycleLock.unlock()

        return true
    }

    /// Non-blocking stop signal safe to invoke from UI/background transitions.
    public func signalStopNonBlocking() {
        stopAndRelease()
    }

    /// Idempotent synchronous release of `AVAudioEngine`, tap, observers, and `.playback` session restoration.
    public func stopAndRelease() {
        let engineToStop: AVAudioEngine?
        let observersToRemove: [NSObjectProtocol]
        let watchdogToCancel: Task<Void, Never>?
        let shouldRestoreSession: Bool
        let didStopCallback: (@Sendable () -> Void)?
        let levelCallback: (@Sendable (Float) -> Void)?
        let wasRecording: Bool

        lifecycleLock.lock()
        sessionId &+= 1
        wasRecording = recordingFlag
        recordingFlag = false
        smoothedLevel = 0
        engineToStop = captureEngine
        captureEngine = nil
        observersToRemove = notificationObservers
        notificationObservers.removeAll()
        watchdogToCancel = watchdogTask
        watchdogTask = nil
        shouldRestoreSession = didAcquireAudioSession
        didAcquireAudioSession = false
        didStopCallback = activeCallbacks.onDidStopCapture
        levelCallback = activeCallbacks.onAudioLevel
        lifecycleLock.unlock()

        watchdogToCancel?.cancel()
        for token in observersToRemove {
            NotificationCenter.default.removeObserver(token)
        }

        if let engine = engineToStop {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            engine.reset()
        }

        if shouldRestoreSession {
            restorePlaybackAudioSession()
        }

        if wasRecording {
            levelCallback?(0)
            didStopCallback?()
        }
    }

    // MARK: - Real-Time Input Tap Processing

    private func handleIncomingAudioBuffer(
        _ buffer: AVAudioPCMBuffer,
        hwFormat: AVAudioFormat,
        targetFormat: AVAudioFormat,
        converter: AVAudioConverter?,
        sessionId expectedSessionId: UInt64
    ) {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }

        lifecycleLock.lock()
        guard recordingFlag, sessionId == expectedSessionId else {
            lifecycleLock.unlock()
            return
        }
        lastNonEmptyInputTimeNs = DispatchTime.now().uptimeNanoseconds
        let callbacks = activeCallbacks
        lifecycleLock.unlock()

        // 1. Perceptual RMS energy calculation & asymmetric envelope smoothing (0.42 attack / 0.18 release)
        let rawEnergy = computeBufferEnergy(buffer)
        lifecycleLock.lock()
        let prev = smoothedLevel
        let alpha: Float = rawEnergy > prev ? 0.42 : 0.18
        let next = min(max(prev + (rawEnergy - prev) * alpha, 0), 1)
        let finalLevel: Float = abs(next) < 0.002 ? 0 : next
        smoothedLevel = finalLevel
        let stillValid = recordingFlag && sessionId == expectedSessionId
        lifecycleLock.unlock()

        if stillValid {
            callbacks.onAudioLevel?(finalLevel)
        }

        // 2. Resample to 8000 Hz / Mono / Int16 LE PCM
        let pcmChunk = convertBufferTo8kHzMonoInt16LE(
            buffer: buffer,
            hwFormat: hwFormat,
            targetFormat: targetFormat,
            converter: converter
        )
        guard !pcmChunk.isEmpty else { return }

        // 3. Append to in-memory buffer with strict 192KB ceiling
        var hitMax = false
        bufferLock.lock()
        lifecycleLock.lock()
        let canWrite = recordingFlag && sessionId == expectedSessionId
        lifecycleLock.unlock()
        if canWrite {
            let remaining = max(0, Self.maxPcmBytes - pcmStorage.count)
            if remaining > 0 {
                if pcmChunk.count <= remaining {
                    pcmStorage.append(pcmChunk)
                } else {
                    pcmStorage.append(pcmChunk.prefix(remaining))
                }
            }
            if pcmStorage.count >= Self.maxPcmBytes {
                hitMax = true
            }
        }
        bufferLock.unlock()

        if hitMax {
            stopAndRelease()
            callbacks.onMaxDurationReached?()
        }
    }

    private func computeBufferEnergy(_ buffer: AVAudioPCMBuffer) -> Float {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return 0 }
        if let floatData = buffer.floatChannelData {
            let ptr = UnsafeBufferPointer(start: floatData[0], count: frameCount)
            return Self.computeNormalizedEnergy(floatSamples: ptr)
        }
        if let int16Data = buffer.int16ChannelData {
            let ptr = UnsafeBufferPointer(start: int16Data[0], count: frameCount)
            return Self.computeNormalizedEnergy(samples: Array(ptr), sampleCount: frameCount)
        }
        return 0
    }

    private func convertBufferTo8kHzMonoInt16LE(
        buffer: AVAudioPCMBuffer,
        hwFormat: AVAudioFormat,
        targetFormat: AVAudioFormat,
        converter: AVAudioConverter?
    ) -> Data {
        if let converter {
            let ratio = targetFormat.sampleRate / max(1.0, hwFormat.sampleRate)
            let outCapacity = AVAudioFrameCount(max(64, Int(ceil(Double(buffer.frameLength) * ratio)) + 32))
            if let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) {
                var didSupplyInput = false
                var convertError: NSError?
                let status = converter.convert(to: outBuffer, error: &convertError) { _, outStatus in
                    if didSupplyInput {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    didSupplyInput = true
                    outStatus.pointee = .haveData
                    return buffer
                }
                if (status == .haveData || status == .inputRanDry),
                   convertError == nil,
                   outBuffer.frameLength > 0,
                   let int16Ptr = outBuffer.int16ChannelData {
                    let count = Int(outBuffer.frameLength)
                    let rawPtr = UnsafeBufferPointer(start: int16Ptr[0], count: count)
                    return Self.shortsToLittleEndianData(samples: Array(rawPtr), count: count)
                }
            }
        }

        // Software fallback: mixdown & box anti-aliasing downsample
        let frameCount = Int(buffer.frameLength)
        let channels = max(1, Int(hwFormat.channelCount))
        if let floatChannels = buffer.floatChannelData {
            var monoFloats = [Float](repeating: 0, count: frameCount)
            let inv = 1.0 / Float(channels)
            for f in 0 ..< frameCount {
                var sum: Float = 0
                for ch in 0 ..< channels {
                    sum += floatChannels[ch][f]
                }
                monoFloats[f] = sum * inv
            }
            return Self.downsampleFloat32To8kHzInt16LE(
                samples: monoFloats,
                sourceSampleRate: Int(hwFormat.sampleRate.rounded()),
                channelCount: 1
            )
        }
        if let int16Channels = buffer.int16ChannelData {
            var monoShorts = [Int16](repeating: 0, count: frameCount)
            for f in 0 ..< frameCount {
                var sum: Int32 = 0
                for ch in 0 ..< channels {
                    sum += Int32(int16Channels[ch][f])
                }
                monoShorts[f] = Int16(clamping: sum / Int32(channels))
            }
            return Self.downsampleMono16BitTo8kHzBytes(
                samples: monoShorts,
                sampleCount: frameCount,
                sourceSampleRate: Int(hwFormat.sampleRate.rounded())
            )
        }
        return Data()
    }

    // MARK: - Audio Session & Safety Watchdogs

    @MainActor
    private func configureRecognitionAudioSessionOnMain() throws {
        #if os(iOS) || os(tvOS)
        if let controller = audioSessionController {
            try controller.beginRecognitionAudioSession()
        } else {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .allowBluetoothA2DP]
            )
            try session.setPreferredIOBufferDuration(0.010)
            try session.setActive(true)
        }
        lifecycleLock.lock()
        didAcquireAudioSession = true
        lifecycleLock.unlock()
        #endif
    }

    private func restorePlaybackAudioSessionIfNeeded() {
        lifecycleLock.lock()
        let shouldRestore = didAcquireAudioSession
        didAcquireAudioSession = false
        lifecycleLock.unlock()
        if shouldRestore {
            restorePlaybackAudioSession()
        }
    }

    private func restorePlaybackAudioSession() {
        #if os(iOS) || os(tvOS)
        if let controller = audioSessionController {
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    controller.endRecognitionAudioSessionAndRestorePlayback()
                }
            } else {
                // Immediately switch audio hardware out of playAndRecord before hopping to MainActor
                let session = AVAudioSession.sharedInstance()
                try? session.setCategory(.playback, mode: .default, options: [])
                try? session.setActive(true)
                Task { @MainActor in
                    controller.endRecognitionAudioSessionAndRestorePlayback()
                }
            }
        } else {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .default, options: [])
            try? session.setActive(true)
        }
        #endif
    }

    private func installSystemSafetyObservers(sessionId expectedSessionId: UInt64) {
        let center = NotificationCenter.default
        #if os(iOS) || os(tvOS)
        let interruption = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] notification in
            guard let self else { return }
            let typeRaw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard typeRaw == AVAudioSession.InterruptionType.began.rawValue else { return }
            self.abortForExternalReason(
                expectedSessionId: expectedSessionId,
                errorMessage: "听歌识曲已被来电或其他音频中断，已安全释放麦克风"
            )
        }
        notificationObservers.append(interruption)
        #endif

        #if canImport(UIKit)
        let didBackground = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.abortForExternalReason(
                expectedSessionId: expectedSessionId,
                errorMessage: nil
            )
        }
        notificationObservers.append(didBackground)
        #endif
    }

    private func startNoInputWatchdog(sessionId expectedSessionId: UInt64) {
        watchdogTask?.cancel()
        watchdogTask = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self else { return }
                let (active, elapsedNs): (Bool, UInt64) = self.lifecycleLock.withLock {
                    let isActive = self.recordingFlag && self.sessionId == expectedSessionId
                    let elapsed = DispatchTime.now().uptimeNanoseconds &- self.lastNonEmptyInputTimeNs
                    return (isActive, elapsed)
                }
                guard active else { return }
                if elapsedNs >= Self.zeroInputTimeoutNs {
                    self.abortForExternalReason(
                        expectedSessionId: expectedSessionId,
                        errorMessage: "麦克风长时间无音频数据输入，可能已被系统静音或其他应用占用"
                    )
                    return
                }
            }
        }
    }

    private func abortForExternalReason(expectedSessionId: UInt64, errorMessage: String?) {
        lifecycleLock.lock()
        let isMatching = recordingFlag && sessionId == expectedSessionId
        let callbacks = activeCallbacks
        lifecycleLock.unlock()
        guard isMatching else { return }
        stopAndRelease()
        if let errorMessage, !errorMessage.isEmpty {
            callbacks.onHardwareError?(errorMessage)
        }
    }
}
