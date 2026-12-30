import AVFoundation
import BreezeCore
import Foundation

// MARK: - iOS Native USB DAC Direct / Non-Destructive DSP Bypass Manager

/// Manages iOS-native USB DAC Direct mode:
/// - Detects USB-C / Lightning external DACs via `AVAudioSession.Port.usbAudio`;
/// - Actively negotiates `AVAudioSession.setPreferredSampleRate` up to 384 kHz (unlocking `>96 kHz`
///   by physically bypassing `AVAudioUnitTimePitch` out of the `AVAudioEngine` graph);
/// - Triggers non-destructive auto-bypass of 64-bit DSP, loudness normalization, and crossfade while active,
///   automatically restoring user effect settings when unplugged or toggled off;
/// - Transparently reports actual negotiated hardware sample rate and iOS CoreAudio system-mixer boundaries.
@MainActor
public final class UsbDirectAudioManager {
    private static let preferenceKey = "breeze_usb_direct_audio_enabled_v1"

    private let userDefaults: UserDefaults
    private var lastTrackSampleRateHz: Int = 0
    private var lastTrackBitDepth: Int = 0

    public private(set) var state: UsbDirectAudioState

    public var onStateChanged: ((UsbDirectAudioState) -> Void)?
    public var onDirectBypassChanged: ((_ isDirectActive: Bool, _ negotiatedSampleRateHz: Double?) -> Void)?

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let savedEnabled = userDefaults.bool(forKey: Self.preferenceKey)
        self.state = UsbDirectAudioState(
            isPreferenceEnabled: savedEnabled,
            statusReason: savedEnabled
                ? "USB DAC 直连已就绪，插入外接解码耳放后将自动协商高采样率并旁路软件音效。"
                : "未检测到外接 USB DAC 设备。"
        )
    }

    // MARK: - Pure Testable State Evaluator

    public static func evaluateState(
        isPreferenceEnabled: Bool,
        outputPorts: [AudioRoutePortDescriptor],
        actualSessionSampleRateHz: Int,
        outputChannels: Int,
        ioBufferDurationSec: TimeInterval,
        trackSampleRateHz: Int,
        trackBitDepth: Int
    ) -> UsbDirectAudioState {
        let usbPort = outputPorts.first(where: { $0.isUsbAudioPort })
        let safeTrackRate = (8_000 ... 384_000).contains(trackSampleRateHz) ? trackSampleRateHz : 0
        let safeActualRate = (8_000 ... 384_000).contains(actualSessionSampleRateHz) ? actualSessionSampleRateHz : 0
        let safeChannels = max(1, outputChannels)
        let safeBufferMs = ioBufferDurationSec.isFinite && ioBufferDurationSec > 0 ? ioBufferDurationSec * 1000.0 : 5.0

        guard let usbPort else {
            let reason = isPreferenceEnabled
                ? "USB DAC 直连开关已开启，插入 USB-C / Lightning 解码耳放后将自动协商采样率并无损旁路软件 DSP。"
                : "未检测到外接 USB DAC 设备。"
            return UsbDirectAudioState(
                isPreferenceEnabled: isPreferenceEnabled,
                connectedUsbDevice: nil,
                activeMode: .inactive,
                negotiatedSampleRateHz: 0,
                trackSampleRateHz: safeTrackRate,
                trackBitDepth: max(0, trackBitDepth),
                statusReason: reason,
                isDspBypassedByUsb: false
            )
        }

        let cleanName = usbPort.portName.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = UsbDacDeviceSnapshot(
            portName: cleanName.isEmpty ? "外接 USB DAC" : cleanName,
            uid: usbPort.uid,
            activeSampleRateHz: safeActualRate > 0 ? safeActualRate : 48_000,
            outputChannels: safeChannels,
            ioBufferDurationMs: safeBufferMs
        )

        guard isPreferenceEnabled else {
            return UsbDirectAudioState(
                isPreferenceEnabled: false,
                connectedUsbDevice: snapshot,
                activeMode: .inactive,
                negotiatedSampleRateHz: safeActualRate,
                trackSampleRateHz: safeTrackRate,
                trackBitDepth: max(0, trackBitDepth),
                statusReason: "已检测到 \(snapshot.portName)，开启 USB 直连后将自动协商高采样率并无损旁路软件音效与交叉淡入淡出。",
                isDspBypassedByUsb: false
            )
        }

        let negotiatedRate = safeActualRate > 0 ? safeActualRate : (safeTrackRate > 0 ? safeTrackRate : 48_000)
        let negotiatedLabel = UsbDirectAudioState.formatSampleRateShortLabel(negotiatedRate)
        let reason: String
        if safeTrackRate > 0 && abs(safeTrackRate - negotiatedRate) > 100 {
            let trackLabel = UsbDirectAudioState.formatSampleRateShortLabel(safeTrackRate)
            reason = "已协商至 \(negotiatedLabel) 硬件输出（源轨 \(trackLabel)，已自动旁路 64-bit DSP、响度均衡与交叉淡入淡出，解除 96kHz 折半限制）。受 iOS CoreAudio 架构约束，系统仍保留提示音混流能力。"
        } else {
            reason = "已协商至 \(negotiatedLabel) 原生硬件输出（非破坏性自动旁路 64-bit DSP、响度均衡与交叉淡入淡出，解除 TimePitch 96kHz 上限）。受 iOS CoreAudio 架构约束，系统仍保留提示音混流能力。"
        }

        return UsbDirectAudioState(
            isPreferenceEnabled: true,
            connectedUsbDevice: snapshot,
            activeMode: .usbDirectHiRes,
            negotiatedSampleRateHz: negotiatedRate,
            trackSampleRateHz: safeTrackRate,
            trackBitDepth: max(0, trackBitDepth),
            statusReason: reason,
            isDspBypassedByUsb: true
        )
    }

    // MARK: - Live Session Integration

    public func setPreferenceEnabled(_ enabled: Bool) {
        userDefaults.set(enabled, forKey: Self.preferenceKey)
        state.isPreferenceEnabled = enabled
        refreshFromSession()
    }

    public func updateTrackFormat(_ formatInfo: BreezeAudioFormatInfo?) {
        let nextRate = formatInfo.map { Int($0.sampleRate.rounded()) } ?? 0
        let nextBits = formatInfo?.bitDepth ?? 0
        guard nextRate != lastTrackSampleRateHz || nextBits != lastTrackBitDepth else { return }
        lastTrackSampleRateHz = nextRate
        lastTrackBitDepth = nextBits
        refreshFromSession()
    }

    public func refreshFromSession(outputPorts: [AudioRoutePortDescriptor]? = nil) {
        let session = AVAudioSession.sharedInstance()
        let ports = outputPorts ?? session.currentRoute.outputs.map { AudioRoutePortDescriptor(port: $0) }
        let hasUsb = ports.contains(where: { $0.isUsbAudioPort })

        // Actively negotiate hardware sample rate when USB DAC Direct is enabled and a USB DAC is present
        if state.isPreferenceEnabled && hasUsb {
            let desiredRate: Double
            if (8_000 ... 384_000).contains(lastTrackSampleRateHz) {
                desiredRate = Double(lastTrackSampleRateHz)
            } else {
                desiredRate = max(48_000.0, session.sampleRate)
            }
            if abs(session.sampleRate - desiredRate) > 1.0 {
                try? session.setPreferredSampleRate(desiredRate)
            }
        }

        let actualRate = Int(session.sampleRate.rounded())
        let channels = max(1, session.outputNumberOfChannels)
        let ioDuration = session.ioBufferDuration

        let prevActive = state.isDirectActive
        let prevNegotiated = state.negotiatedSampleRateHz

        let nextState = Self.evaluateState(
            isPreferenceEnabled: state.isPreferenceEnabled,
            outputPorts: ports,
            actualSessionSampleRateHz: actualRate,
            outputChannels: channels,
            ioBufferDurationSec: ioDuration,
            trackSampleRateHz: lastTrackSampleRateHz,
            trackBitDepth: lastTrackBitDepth
        )

        state = nextState
        onStateChanged?(nextState)

        if nextState.isDirectActive != prevActive ||
            (nextState.isDirectActive && nextState.negotiatedSampleRateHz != prevNegotiated) {
            let rateOpt: Double? = nextState.negotiatedSampleRateHz > 0
                ? Double(nextState.negotiatedSampleRateHz)
                : nil
            onDirectBypassChanged?(nextState.isDirectActive, rateOpt)
        }
    }
}
