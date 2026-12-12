import AVFoundation
import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Foundation
import Observation
import SwiftUI

// MARK: - CarInterconnectViewModel (@Observable @MainActor)

/// Bridges `CarSessionAudioCoordinator` and `AudioSessionController` into reactive SwiftUI state
/// for `CarInterconnectSettingsView` using phone-side audio route & Bluetooth history.
@Observable
@MainActor
public final class CarInterconnectViewModel {
    public private(set) var carState: CarInterconnectState
    public private(set) var activeOutputPorts: [AudioRoutePortDescriptor]
    public var feedbackBannerMessage: String?

    @ObservationIgnored public let coordinator: CarSessionAudioCoordinator
    @ObservationIgnored public let audioSessionController: AudioSessionController?
    @ObservationIgnored public var onSyncLyricOffset: (() -> Void)?

    public init(
        coordinator: CarSessionAudioCoordinator,
        audioSessionController: AudioSessionController? = nil,
        onSyncLyricOffset: (() -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.audioSessionController = audioSessionController
        self.onSyncLyricOffset = onSyncLyricOffset
        self.carState = coordinator.state
        self.activeOutputPorts = audioSessionController?.currentOutputPorts()
            ?? AVAudioSession.sharedInstance().currentRoute.outputs.map { AudioRoutePortDescriptor(port: $0) }
    }

    public func refreshActiveRoute() {
        let ports = audioSessionController?.currentOutputPorts()
            ?? AVAudioSession.sharedInstance().currentRoute.outputs.map { AudioRoutePortDescriptor(port: $0) }
        activeOutputPorts = ports
        coordinator.updateConnectedOutputPorts(ports, newlyAddedRoute: false, isInitialBoot: false)
        carState = coordinator.state
    }

    public func setFeatureEnabled(_ enabled: Bool) {
        coordinator.setFeatureEnabled(enabled)
        carState = coordinator.state
        onSyncLyricOffset?()
    }

    public func setManualDrivingModeActive(_ active: Bool) {
        if active && !coordinator.state.featureEnabled {
            coordinator.setFeatureEnabled(true)
        }
        coordinator.setManualDrivingModeActive(active)
        carState = coordinator.state
        onSyncLyricOffset?()
        feedbackBannerMessage = active
            ? "已进入车载座舱预览（退出后自动无感还原手机日常音效）"
            : "已退出车载座舱预览并还原手机日常音效"
    }

    public func disconnectCurrentCarSessionTemporarily() {
        coordinator.disconnectCurrentCarSessionTemporarily()
        carState = coordinator.state
        onSyncLyricOffset?()
        feedbackBannerMessage = "已临时退出车载模式并还原手机日常音效"
    }

    public func setCabinAcousticMode(_ mode: CarCabinAcousticMode) {
        coordinator.setCabinAcousticMode(mode)
        carState = coordinator.state
    }

    public func setSmartNavDuckingEnabled(_ enabled: Bool) {
        coordinator.setSmartNavDuckingEnabled(enabled)
        carState = coordinator.state
    }

    public func setNavDuckingTargetGain(_ gain: Float) {
        coordinator.setNavDuckingTargetGain(gain)
        carState = coordinator.state
    }

    public func setNavSpectralDuckingEnabled(_ enabled: Bool) {
        coordinator.setNavSpectralDuckingEnabled(enabled)
        carState = coordinator.state
    }

    public func setCarBluetoothLyricEnabled(_ enabled: Bool) {
        coordinator.setCarBluetoothLyricEnabled(enabled)
        carState = coordinator.state
        onSyncLyricOffset?()
    }

    public func setCarInterludeStyle(_ style: CarInterludeStyle) {
        coordinator.setCarInterludeStyle(style)
        carState = coordinator.state
        onSyncLyricOffset?()
    }

    public func setCarLyricOffsetMs(_ offsetMs: Int64) {
        coordinator.setCarLyricOffsetMs(offsetMs)
        carState = coordinator.state
        onSyncLyricOffset?()
    }

    public func setAutoPlayOnCarConnect(_ enabled: Bool) {
        coordinator.setAutoPlayOnCarConnect(enabled)
        carState = coordinator.state
    }

    public func markDevice(
        deviceKey: String,
        displayName: String,
        portUID: String,
        as classification: CarDeviceClassification
    ) {
        coordinator.setDeviceClassification(
            deviceKey: deviceKey,
            displayName: displayName,
            portUID: portUID,
            classification: classification
        )
        carState = coordinator.state
        onSyncLyricOffset?()
        feedbackBannerMessage = classification == .confirmedCar
            ? "已将「\(displayName)」标记为车机，下次连接自动生效"
            : "已将「\(displayName)」改回普通外设，不再自动进入车载模式"
    }

    public func removeKnownDevice(deviceKey: String) {
        coordinator.removeKnownDevice(deviceKey: deviceKey)
        carState = coordinator.state
        onSyncLyricOffset?()
    }
}

// MARK: - Merged Route & Device Candidate Row Model

private struct CarBluetoothDeviceCandidate: Identifiable, Hashable {
    let deviceKey: String
    let displayName: String
    let portUID: String
    let isConnectedNow: Bool
    let isHardwareCarPort: Bool
    let autoCategory: BluetoothDeviceCategory

    var id: String { deviceKey }
}

// MARK: - CarInterconnectSettingsView (Phone Driving Mode + 64-bit Cabin Acoustics + iOS Bluetooth Route History)

/// Dedicated settings screen for phone-side driving mode, 64-bit cabin acoustics,
/// navigation ducking (including 1.85kHz spectral ducking), Bluetooth AVRCP lyrics,
/// and active/historical `AVAudioSession` Bluetooth route records for phone-side driving mode.
public struct CarInterconnectSettingsView: View {
    @Environment(\.breezeThemePalette) private var palette

    public let viewModel: CarInterconnectViewModel
    public var onEnterDrivingModePreview: (() -> Void)?

    @State private var showManualOffsetAlert = false
    @State private var manualOffsetInputText = ""

    public init(
        viewModel: CarInterconnectViewModel,
        onEnterDrivingModePreview: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.onEnterDrivingModePreview = onEnterDrivingModePreview
    }

    private var carState: CarInterconnectState {
        viewModel.carState
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let banner = viewModel.feedbackBannerMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(palette.cyanAccent)
                        Text(banner)
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            viewModel.feedbackBannerMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundStyle(palette.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(palette.cyanAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                // 1. Driving mode status & master controls
                overviewAndMasterControlCard

                // 2. 4-mode 64-bit cabin acoustics
                cabinAcousticsCard

                // 3. Navigation smart ducking & 1.85kHz spectral ducking
                navigationDuckingCard

                // 4. Bluetooth AVRCP car lyrics & latency calibration
                bluetoothAvrcpLyricCard

                // 5. Active AVAudioSession route & connected Bluetooth history (iOS privacy-transparent)
                bluetoothRouteHistoryCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(BreezeStageBackground { Color.clear })
        .navigationTitle("车载互联与座舱声学")
        .navigationBarTitleDisplayMode(.large)
        .onAppear {
            viewModel.refreshActiveRoute()
        }
        .alert("手动输入车载歌词延迟 (ms)", isPresented: $showManualOffsetAlert) {
            TextField("-5000 至 +5000", text: $manualOffsetInputText)
                .keyboardType(.numbersAndPunctuation)
            Button("取消", role: .cancel) {}
            Button("确定") {
                if let parsed = Int64(manualOffsetInputText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    viewModel.setCarLyricOffsetMs(min(max(parsed, -5_000), 5_000))
                }
            }
        } message: {
            Text("车机屏幕歌词慢于歌声请填正数（如 +1200 提前推送）；车机声音慢于歌词请填负数（如 -1200 延后推送）。范围：-5000 至 +5000 ms。")
        }
    }

    // MARK: - Section 1: Overview & Master Controls

    private var overviewAndMasterControlCard: some View {
        settingsCard(title: "驾驶模式与互联总控", symbol: "car.fill", accent: palette.cyanAccent) {
            VStack(alignment: .leading, spacing: 12) {
                // Live connection summary banner
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(carState.isCarModeActive ? palette.cyanAccent : palette.textTertiary)
                            .frame(width: 9, height: 9)
                        Text(
                            carState.isCarModeActive
                                ? "\(carState.activeConnectionSource.label) · \(carState.activeCarDeviceName.isEmpty ? "座舱运行中" : carState.activeCarDeviceName)"
                                : "当前为手机日常模式 · 已记忆车机 \(carState.confirmedCarCount) 台"
                        )
                        .breezeFont(.titleMedium)
                        .foregroundStyle(carState.isCarModeActive ? palette.cyanAccent : palette.textPrimary)
                        .lineLimit(1)
                    }

                    Text(
                        carState.isCarModeActive
                            ? "已开启「\(carState.cabinAcousticMode.label)」64-bit 座舱声场，断开车机或退出驾驶模式后将自动无感还原你的日常耳机音效。"
                            : "专为手机支架驾驶场景与车载蓝牙音响打造：自动区分车机、耳机、音箱与手表，进入座舱时临时叠加 64-bit 声学并保护日常调音快照。"
                    )
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)

                    HStack(spacing: 10) {
                        if let onEnterDrivingModePreview {
                            Button {
                                BreezeHaptics.mediumImpact()
                                onEnterDrivingModePreview()
                            } label: {
                                Label("进入车载驾驶模式", systemImage: "steeringwheel")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(palette.cyanAccent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        if carState.isCarModeActive {
                            Button {
                                BreezeHaptics.lightImpact()
                                viewModel.disconnectCurrentCarSessionTemporarily()
                            } label: {
                                Label(
                                    carState.manualPreviewActive ? "退出声学预览" : "临时退出车载",
                                    systemImage: "power"
                                )
                                .font(.subheadline.bold())
                                .foregroundStyle(palette.coralAccent)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(palette.coralAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                BreezeHaptics.lightImpact()
                                viewModel.setManualDrivingModeActive(true)
                            } label: {
                                Label("试听座舱声学", systemImage: "waveform")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(palette.cyanAccent)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(palette.cyanAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .background(
                    LinearGradient(
                        colors: carState.isCarModeActive
                            ? [palette.cyanAccent.opacity(0.18), palette.brandPrimary.opacity(0.12)]
                            : [palette.elevatedCardSurface, palette.cardSurface],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )

                Toggle(isOn: Binding(
                    get: { carState.featureEnabled },
                    set: { viewModel.setFeatureEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("启用车载互联与路由自动识别")
                            .breezeFont(.titleMedium)
                            .foregroundStyle(palette.textPrimary)
                        Text("连接已识别的车载音频路由时自动启用座舱声场、导航闪避与车载歌词；普通耳机与音箱静默保持原音质")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                .tint(palette.cyanAccent)

                Divider().overlay(palette.divider)

                Toggle(isOn: Binding(
                    get: { carState.autoPlayOnCarConnect },
                    set: { viewModel.setAutoPlayOnCarConnect($0) }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("连上车机蓝牙后自动续播")
                            .breezeFont(.titleMedium)
                            .foregroundStyle(palette.textPrimary)
                        Text("默认关闭以防上车突然出声；开启后在应用处于活跃音频会话期间连上车机自动恢复播放")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                .tint(palette.mintAccent)
            }
        }
    }

    // MARK: - Section 2: 4-Mode 64-bit Cabin Acoustics

    private var cabinAcousticsCard: some View {
        settingsCard(title: "64-bit 车载座舱声学", symbol: "waveform.path.ecg", accent: palette.mintAccent) {
            VStack(alignment: .leading, spacing: 10) {
                Text("在纯双精度 64-bit DSP 引擎中实时补偿车厢反射、车门共振与行驶路噪，下车自动恢复日常音效：")
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)

                ForEach(CarCabinAcousticMode.allCases, id: \.self) { mode in
                    let selected = carState.cabinAcousticMode == mode
                    Button {
                        BreezeHaptics.selection()
                        viewModel.setCabinAcousticMode(mode)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(mode.label)
                                        .breezeFont(.titleMedium)
                                        .foregroundStyle(selected ? palette.mintAccent : palette.textPrimary)
                                    if mode == .driverSweetSpot {
                                        Text("左舵主驾推荐 · 2.25ms ITD")
                                            .font(.caption2.bold())
                                            .foregroundStyle(palette.cyanAccent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(palette.cyanAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    }
                                }
                                Text(mode.subtitle)
                                    .breezeFont(.bodySmall)
                                    .foregroundStyle(palette.textSecondary)
                                    .multilineTextAlignment(.leading)

                                if mode != .directBypass {
                                    HStack(spacing: 8) {
                                        acousticSpecTag("人声抬升 +\(String(format: "%.1f", mode.stageLiftDb))dB")
                                        acousticSpecTag("路噪低频 +\(String(format: "%.1f", mode.roadNoiseSubBoostDb))dB")
                                        acousticSpecTag("车门抑振 \(String(format: "%.1f", mode.doorAntiBoomCutDb))dB")
                                    }
                                    .padding(.top, 2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(selected ? palette.mintAccent : palette.textTertiary)
                        }
                        .padding(13)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(selected ? palette.mintAccent.opacity(0.14) : palette.elevatedCardSurface.opacity(0.65))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func acousticSpecTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(palette.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(palette.divider, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    // MARK: - Section 3: Navigation Smart Ducking & 1.85kHz Spectral Ducking

    private var navigationDuckingCard: some View {
        settingsCard(title: "导航语音智能闪避", symbol: "location.north.line.fill", accent: palette.coralAccent) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(
                    get: { carState.smartNavDuckingEnabled },
                    set: { viewModel.setSmartNavDuckingEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("导航播报时柔和压低背景音乐")
                            .breezeFont(.titleMedium)
                            .foregroundStyle(palette.textPrimary)
                        Text("地图语音提示时平滑淡出并在 350ms 防呼吸保持后自然恢复，连续播报不忽大忽小")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                .tint(palette.coralAccent)

                if carState.smartNavDuckingEnabled {
                    Divider().overlay(palette.divider)

                    let gainPct = Int((carState.navDuckingTargetGain * 100).rounded())
                    HStack {
                        Text("导航播报时背景音乐保留比例")
                            .breezeFont(.bodyLarge)
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Text("\(gainPct)%")
                            .font(.subheadline.bold().monospacedDigit())
                            .foregroundStyle(palette.coralAccent)
                    }

                    Slider(
                        value: Binding(
                            get: { Double(carState.navDuckingTargetGain) },
                            set: { viewModel.setNavDuckingTargetGain(Float($0)) }
                        ),
                        in: 0.15 ... 0.50
                    )
                    .tint(palette.coralAccent)

                    HStack(spacing: 8) {
                        duckPresetPill("轻柔 20%", gain: 0.20)
                        duckPresetPill("均衡 28%", gain: 0.28)
                        duckPresetPill("饱满 40%", gain: 0.40)
                    }

                    Divider().overlay(palette.divider)

                    Toggle(isOn: Binding(
                        get: { carState.navSpectralDuckingEnabled },
                        set: { viewModel.setNavSpectralDuckingEnabled($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("1.85 kHz 谱闪避（自动让出导航人声）")
                                .breezeFont(.titleMedium)
                                .foregroundStyle(palette.textPrimary)
                            Text("播报期间精准柔和凹陷 1.85kHz 人声频段，既保留鼓点律动又能听清每句路况提示")
                                .breezeFont(.bodySmall)
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                    .tint(palette.coralAccent)
                }
            }
        }
    }

    private func duckPresetPill(_ title: String, gain: Float) -> some View {
        let selected = abs(carState.navDuckingTargetGain - gain) < 0.02
        return Button {
            BreezeHaptics.selection()
            viewModel.setNavDuckingTargetGain(gain)
        } label: {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(selected ? palette.coralAccent : palette.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(selected ? palette.coralAccent.opacity(0.18) : palette.elevatedCardSurface)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section 4: Bluetooth AVRCP Car Lyrics & -5000..+5000ms Calibration

    private var bluetoothAvrcpLyricCard: some View {
        settingsCard(title: "蓝牙 AVRCP 车载同步歌词", symbol: "text.bubble.fill", accent: palette.cyanAccent) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(
                    get: { carState.carBluetoothLyricEnabled },
                    set: { viewModel.setCarBluetoothLyricEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("开启蓝牙 AVRCP 车载歌词推送")
                            .breezeFont(.titleMedium)
                            .foregroundStyle(palette.textPrimary)
                        Text("通过系统媒体元数据向车载蓝牙中控/仪表盘同步滚动唱词；暂停或关闭后立即还原原曲名")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                .tint(palette.cyanAccent)

                if carState.carBluetoothLyricEnabled {
                    Divider().overlay(palette.divider)

                    Text("超过 5 秒长间奏中控显示样式")
                        .breezeFont(.bodyLarge)
                        .foregroundStyle(palette.textPrimary)

                    HStack(spacing: 8) {
                        ForEach(CarInterludeStyle.allCases, id: \.self) { style in
                            let selected = carState.carInterludeStyle == style
                            Button {
                                BreezeHaptics.selection()
                                viewModel.setCarInterludeStyle(style)
                            } label: {
                                Text(style.label)
                                    .font(.caption.bold())
                                    .foregroundStyle(selected ? palette.cyanAccent : palette.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(selected ? palette.cyanAccent.opacity(0.18) : palette.elevatedCardSurface)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Divider().overlay(palette.divider)

                    HStack {
                        Text("车载蓝牙歌词延迟校准")
                            .breezeFont(.bodyLarge)
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Button {
                            manualOffsetInputText = String(carState.carLyricOffsetMs)
                            showManualOffsetAlert = true
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(carState.carLyricOffsetMs > 0 ? "+" : "")\(carState.carLyricOffsetMs) ms")
                                    .font(.subheadline.bold().monospacedDigit())
                                Image(systemName: "pencil")
                                    .font(.caption.bold())
                            }
                            .foregroundStyle(palette.cyanAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.cyanAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Text("车机歌词比歌声慢 → 调正值（提前推送）；车机声音比歌词慢 → 调负值（延后推送）；轻点数值可精确输入")
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)

                    Slider(
                        value: Binding(
                            get: { Double(carState.carLyricOffsetMs) },
                            set: { raw in
                                let snapped = Int64((raw / 50.0).rounded()) * 50
                                viewModel.setCarLyricOffsetMs(min(max(snapped, -5_000), 5_000))
                            }
                        ),
                        in: -5_000 ... 5_000
                    )
                    .tint(palette.cyanAccent)

                    HStack(spacing: 6) {
                        offsetStepPill("-200", target: carState.carLyricOffsetMs - 200)
                        offsetStepPill("-50", target: carState.carLyricOffsetMs - 50)
                        offsetStepPill("默认 -250", target: -250, highlighted: carState.carLyricOffsetMs == -250)
                        offsetStepPill("+50", target: carState.carLyricOffsetMs + 50)
                        offsetStepPill("+200", target: carState.carLyricOffsetMs + 200)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([-2000, -1000, -500, 0, 500, 1000, 2000] as [Int64], id: \.self) { presetMs in
                                let selected = carState.carLyricOffsetMs == presetMs
                                Button {
                                    BreezeHaptics.selection()
                                    viewModel.setCarLyricOffsetMs(presetMs)
                                } label: {
                                    Text(presetMs > 0 ? "+\(presetMs)ms" : "\(presetMs)ms")
                                        .font(.caption2.bold().monospacedDigit())
                                        .foregroundStyle(selected ? palette.cyanAccent : palette.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(selected ? palette.cyanAccent.opacity(0.18) : palette.elevatedCardSurface)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func offsetStepPill(_ title: String, target: Int64, highlighted: Bool = false) -> some View {
        Button {
            BreezeHaptics.selection()
            viewModel.setCarLyricOffsetMs(min(max(target, -5_000), 5_000))
        } label: {
            Text(title)
                .font(.caption2.bold())
                .foregroundStyle(highlighted ? palette.cyanAccent : palette.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(highlighted ? palette.cyanAccent.opacity(0.18) : palette.elevatedCardSurface)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section 5: Active AVAudioSession Route & Historical Bluetooth Devices (iOS Privacy Boundary)

    private var bluetoothRouteHistoryCard: some View {
        let mergedDevices = buildMergedBluetoothCandidates()

        return settingsCard(title: "当前音频路由与蓝牙设备记录", symbol: "dot.radiowaves.left.and.right", accent: palette.brandPrimary) {
            VStack(alignment: .leading, spacing: 12) {
                // Transparent iOS privacy boundary notice
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "hand.raised.shield.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(palette.brandPrimary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("iOS 隐私透明说明")
                            .font(.caption.bold())
                            .foregroundStyle(palette.brandPrimary)
                        Text("遵循 iOS 隐私边界，微风音乐无需定位权限、也不扫描附近或系统未连接蓝牙列表；此处仅展示当前 AVAudioSession 活跃音频输出以及曾经连接过的蓝牙音频设备记录，您可随时手动标记车机或普通外设。")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                .padding(12)
                .background(palette.brandPrimary.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                // Current active AVAudioSession output ports summary
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前活跃音频输出")
                            .font(.caption.bold())
                            .foregroundStyle(palette.textSecondary)
                        Text(activeRouteSummaryText)
                            .breezeFont(.titleMedium)
                            .foregroundStyle(palette.textPrimary)
                    }
                    Spacer()
                    Button {
                        BreezeHaptics.lightImpact()
                        viewModel.refreshActiveRoute()
                    } label: {
                        Label("刷新路由", systemImage: "arrow.clockwise")
                            .font(.caption.bold())
                            .foregroundStyle(palette.brandPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.brandPrimary.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Divider().overlay(palette.divider)

                if mergedDevices.isEmpty {
                    Text("暂未记录蓝牙音频设备。连上您的车载蓝牙、耳机或音箱播放音乐后，系统会自动识别类型并记录在此，方便随时调整标记。")
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 10) {
                        ForEach(mergedDevices) { candidate in
                            deviceRecordRow(candidate)
                        }
                    }
                }
            }
        }
    }

    private var activeRouteSummaryText: String {
        if viewModel.activeOutputPorts.isEmpty {
            return "本机扬声器"
        }
        return viewModel.activeOutputPorts.map { port in
            let name = port.portName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? port.portTypeRaw : name
        }.joined(separator: " + ")
    }

    private func buildMergedBluetoothCandidates() -> [CarBluetoothDeviceCandidate] {
        var result: [CarBluetoothDeviceCandidate] = []
        var seenKeys = Set<String>()

        for sink in carState.currentBluetoothSinks {
            if seenKeys.insert(sink.deviceKey).inserted {
                result.append(
                    CarBluetoothDeviceCandidate(
                        deviceKey: sink.deviceKey,
                        displayName: sink.displayName,
                        portUID: sink.portUID,
                        isConnectedNow: true,
                        isHardwareCarPort: sink.isHardwareCarAudioPort,
                        autoCategory: sink.detectedCategory
                    )
                )
            }
        }

        for rec in carState.knownDevices {
            if seenKeys.insert(rec.deviceKey).inserted {
                let classified = BluetoothDeviceClassifier.classify(displayName: rec.displayName)
                result.append(
                    CarBluetoothDeviceCandidate(
                        deviceKey: rec.deviceKey,
                        displayName: rec.displayName,
                        portUID: rec.portUID,
                        isConnectedNow: false,
                        isHardwareCarPort: false,
                        autoCategory: classified.category
                    )
                )
            }
        }
        return result
    }

    private func deviceRecordRow(_ candidate: CarBluetoothDeviceCandidate) -> some View {
        let existing = carState.knownDevices.first {
            $0.deviceKey == candidate.deviceKey
                || (!candidate.portUID.isEmpty && $0.portUID.caseInsensitiveCompare(candidate.portUID) == .orderedSame)
        }
        let isManuallyCar = existing?.classification == .confirmedCar
        let isManuallyNonCar = existing?.classification == .ignoredNonCar
        let isEffectiveCar = isManuallyCar
            || (!isManuallyNonCar && (candidate.isHardwareCarPort || candidate.autoCategory == .carHeadUnit))

        let displayCategory: BluetoothDeviceCategory
        if isManuallyCar {
            displayCategory = .carHeadUnit
        } else if isManuallyNonCar && candidate.autoCategory == .carHeadUnit {
            displayCategory = .unknownPeripheral
        } else {
            displayCategory = candidate.autoCategory
        }

        let badgeColor = colorForBluetoothCategory(displayCategory)
        let statusLine: String = {
            var parts: [String] = []
            if candidate.isConnectedNow { parts.append("当前已连接") }
            if isManuallyCar {
                parts.append("已手动标记为车机")
            } else if isManuallyNonCar {
                parts.append("已手动设为普通外设 · 不触发车载模式")
            } else if candidate.isHardwareCarPort || candidate.autoCategory == .carHeadUnit {
                parts.append("自动识别为车机 · 连接自动生效")
            } else {
                parts.append("自动识别为\(candidate.autoCategory.label) · 保持原音质")
            }
            return parts.joined(separator: " · ")
        }()

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: symbolForBluetoothCategory(displayCategory))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(isEffectiveCar ? palette.cyanAccent : badgeColor)

                    Text(candidate.displayName)
                        .font(.subheadline.bold())
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    Text(displayCategory.badgeText)
                        .font(.caption2.bold())
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }

                Text(statusLine)
                    .font(.caption2)
                    .foregroundStyle(isEffectiveCar ? palette.cyanAccent : palette.textSecondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button {
                    BreezeHaptics.selection()
                    viewModel.markDevice(
                        deviceKey: existing?.deviceKey ?? candidate.deviceKey,
                        displayName: candidate.displayName,
                        portUID: candidate.portUID,
                        as: isEffectiveCar ? .ignoredNonCar : .confirmedCar
                    )
                } label: {
                    Text(isEffectiveCar ? "改回外设" : "标记车机")
                        .font(.caption.bold())
                        .foregroundStyle(isEffectiveCar ? palette.coralAccent : palette.cyanAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            (isEffectiveCar ? palette.coralAccent : palette.cyanAccent).opacity(0.16),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                }
                .buttonStyle(.plain)

                if !candidate.isConnectedNow, let rec = existing {
                    Button {
                        BreezeHaptics.lightImpact()
                        viewModel.removeKnownDevice(deviceKey: rec.deviceKey)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption.bold())
                            .foregroundStyle(palette.textTertiary)
                            .frame(width: 28, height: 28)
                            .background(palette.divider, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除历史设备记录")
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isEffectiveCar ? palette.cyanAccent.opacity(0.12) : palette.elevatedCardSurface.opacity(0.65))
        )
    }

    private func symbolForBluetoothCategory(_ category: BluetoothDeviceCategory) -> String {
        switch category {
        case .carHeadUnit: return "car.fill"
        case .headphone: return "headphones"
        case .speaker: return "hifispeaker.fill"
        case .watchWearable: return "applewatch"
        case .unknownPeripheral: return "dot.radiowaves.left.and.right"
        }
    }

    private func colorForBluetoothCategory(_ category: BluetoothDeviceCategory) -> Color {
        switch category {
        case .carHeadUnit: return palette.cyanAccent
        case .headphone: return palette.brandPrimary
        case .speaker: return palette.mintAccent
        case .watchWearable: return palette.amberAccent
        case .unknownPeripheral: return palette.textSecondary
        }
    }

    // MARK: - Card Shell Helper

    private func settingsCard<Content: View>(
        title: String,
        symbol: String,
        accent: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 30, height: 30)
                    .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(title)
                    .breezeFont(.titleLarge)
                    .foregroundStyle(palette.textPrimary)
                Spacer()
            }

            content()
        }
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(palette.outlineVariant.opacity(0.75), lineWidth: 0.75)
        )
    }
}
