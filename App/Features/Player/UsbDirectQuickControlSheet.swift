import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Foundation
import SwiftUI

// MARK: - UsbDirectQuickControlSheet (iOS Native USB DAC Direct / Non-Destructive DSP Bypass)

/// 播放页顶栏「USB 直连」胶囊与音效台横幅共用的外接 USB DAC 快捷控制面板（对齐安卓 `UsbExclusiveQuickControlSheet.kt`）：
/// - 实时展示外接 USB DAC 设备名称、协商采样率、源轨规格与 I/O 缓冲延迟；
/// - 透明说明 iOS CoreAudio 硬件采样率协商、解除 `AVAudioUnitTimePitch` >96kHz 限制以及系统混音边界；
/// - 支持一键开启/关闭 USB DAC 源码直连（自动非破坏性旁路 64-bit DSP、响度均衡与交叉淡入淡出）与手动刷新外设。
public struct UsbDirectQuickControlSheet: View {
    public let usbState: UsbDirectAudioState
    public let roles: CoverColorRoles
    public let onToggleEnabled: @MainActor (Bool) -> Void
    public let onRefreshDevices: @MainActor () -> Void
    public let onToast: @MainActor (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish

    public init(
        usbState: UsbDirectAudioState,
        roles: CoverColorRoles,
        onToggleEnabled: @escaping @MainActor (Bool) -> Void,
        onRefreshDevices: @escaping @MainActor () -> Void,
        onToast: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.usbState = usbState
        self.roles = roles
        self.onToggleEnabled = onToggleEnabled
        self.onRefreshDevices = onRefreshDevices
        self.onToast = onToast
    }

    public var body: some View {
        let primaryInk = palette.textPrimary
        let secondaryInk = palette.textSecondary
        let cardFill = palette.cardSurface
        let isActive = usbState.isDirectActive
        let isConnected = usbState.connectedUsbDevice != nil
        let badgeColor: Color = isActive
            ? Color(rgbHex: 0x00C4A7)
            : (isConnected ? roles.controlAccent : secondaryInk)
        let badgeLabel: String = {
            if isActive {
                return breezeText("USB 源码直连", "USB Direct Active", isEnglish: isEnglish)
            }
            if isConnected {
                return breezeText("DAC 已接入", "DAC Ready", isEnglish: isEnglish)
            }
            return breezeText("未接入", "Not Connected", isEnglish: isEnglish)
        }()

        let deviceSubtitle: String = usbState.connectedUsbDevice?.portName
            ?? breezeText("未检测到外接 USB DAC / 解码耳放", "No USB DAC detected", isEnglish: isEnglish)

        BreezeStageBackground {
            VStack(spacing: 0) {
                // 顶栏
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(badgeColor.opacity(isDark ? 0.20 : 0.14))
                            .frame(width: 38, height: 38)
                        Image(systemName: "cable.connector.horizontal")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(badgeColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(breezeText("USB DAC 源码直连", "USB DAC Direct Output", isEnglish: isEnglish))
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .foregroundStyle(primaryInk)
                            .lineLimit(1)
                        Text(deviceSubtitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Button {
                        BreezeHaptics.lightImpact()
                        onRefreshDevices()
                        onToast(breezeText("已重新扫描外接 USB 音频设备", "USB audio route refreshed", isEnglish: isEnglish))
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(secondaryInk)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(cardFill))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                    .accessibilityLabel(breezeText("重新探测外设", "Refresh USB DAC", isEnglish: isEnglish))

                    Button {
                        BreezeHaptics.selection()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(primaryInk.opacity(0.84))
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(primaryInk.opacity(isDark ? 0.12 : 0.08)))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                    .accessibilityLabel(breezeText("关闭", "Close", isEnglish: isEnglish))
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 14)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 12) {
                        // 1. 硬件路由与采样率协商状态卡
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(breezeText("当前输出路由", "Output Route", isEnglish: isEnglish))
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(secondaryInk)
                                Spacer()
                                Text(badgeLabel)
                                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                                    .foregroundStyle(badgeColor)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(badgeColor.opacity(isDark ? 0.18 : 0.13))
                                    )
                            }

                            let negotiatedStr = UsbDirectAudioState.formatSampleRateShortLabel(
                                usbState.negotiatedSampleRateHz > 0
                                    ? usbState.negotiatedSampleRateHz
                                    : (usbState.connectedUsbDevice?.activeSampleRateHz ?? 0)
                            )
                            let trackRateStr = UsbDirectAudioState.formatSampleRateShortLabel(usbState.trackSampleRateHz)
                            let bitStr = usbState.trackBitDepth > 0 ? "\(usbState.trackBitDepth)-bit" : ""
                            let specLine = [negotiatedStr, bitStr].filter { !$0.isEmpty }.joined(separator: " · ")

                            if !specLine.isEmpty {
                                HStack {
                                    Text(breezeText("硬件协商规格", "Negotiated Output", isEnglish: isEnglish))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(secondaryInk)
                                    Spacer()
                                    Text(specLine)
                                        .font(.system(size: 13, weight: .heavy, design: .rounded).monospacedDigit())
                                        .foregroundStyle(isActive ? badgeColor : primaryInk)
                                }
                            }

                            if !trackRateStr.isEmpty {
                                HStack {
                                    Text(breezeText("当前曲目采样率", "Track Sample Rate", isEnglish: isEnglish))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(secondaryInk)
                                    Spacer()
                                    Text(trackRateStr)
                                        .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(primaryInk)
                                }
                            }

                            if let dac = usbState.connectedUsbDevice {
                                HStack {
                                    Text(breezeText("硬件通道 / 缓冲", "Channels / Buffer", isEnglish: isEnglish))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(secondaryInk)
                                    Spacer()
                                    Text(String(format: "%dch · %.1f ms", dac.outputChannels, dac.ioBufferDurationMs))
                                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(secondaryInk)
                                }
                            }

                            if usbState.isDspBypassedByUsb {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "waveform.path.ecg")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(badgeColor)
                                        .padding(.top, 1)
                                    Text(
                                        breezeText(
                                            "已非破坏性自动旁路 64-bit DSP、响度均衡与双轨交叉，并解除 TimePitch 96kHz 限制；关闭或拔出 USB DAC 后瞬时恢复原有音效。",
                                            "64-bit DSP, loudness normalization & crossfade are auto-bypassed with >96kHz TimePitch unlocked. Restores automatically on unplug.",
                                            isEnglish: isEnglish
                                        )
                                    )
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(primaryInk.opacity(0.88))
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(badgeColor.opacity(isDark ? 0.14 : 0.10))
                                )
                            }

                            if !usbState.statusReason.isEmpty {
                                Text(usbState.statusReason)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                        // 2. 一键开关卡
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(breezeText("启用 USB DAC 源码直连", "Enable USB DAC Direct Mode", isEnglish: isEnglish))
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundStyle(primaryInk)
                                Text(
                                    breezeText(
                                        "优先按曲目原生采样率协商 USB 外设输出（最高 384kHz）并自动旁路软件音效",
                                        "Negotiates native sample rate up to 384kHz and bypasses software DSP cleanly",
                                        isEnglish: isEnglish
                                    )
                                )
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Toggle("", isOn: Binding(
                                get: { usbState.isPreferenceEnabled },
                                set: { enabled in
                                    BreezeHaptics.mediumImpact(intensity: 0.72)
                                    onToggleEnabled(enabled)
                                    onToast(
                                        enabled
                                            ? breezeText("已开启 USB DAC 源码直连模式", "USB DAC Direct enabled", isEnglish: isEnglish)
                                            : breezeText("已关闭 USB 直连并恢复软件音效", "USB Direct disabled, DSP restored", isEnglish: isEnglish)
                                    )
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(BreezeCompactToggleStyle(onColor: Color(rgbHex: 0x00C4A7)))
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                        // 3. iOS CoreAudio 透明技术边界说明卡
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(roles.controlAccent)
                                .padding(.top, 1)
                            Text(
                                breezeText(
                                    "iOS 平台说明：本模式通过物理摘除 AVAudioUnitTimePitch 与硬旁路 C++ DSP 实现 8kHz–384kHz 无损通路并主动协商 AVAudioSession 采样率；受 iOS CoreAudio 安全沙箱约束，系统混音器不支持 Android 14 的硬件独占绕过，仍会保留来电与系统提示音混流。",
                                    "iOS Note: This mode physically removes AVAudioUnitTimePitch and hard-bypasses DSP for up to 384kHz pass-through with AVAudioSession sample-rate negotiation. Due to iOS CoreAudio sandbox design, the system mixer still retains alert mixing.",
                                    isEnglish: isEnglish
                                )
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(cardFill.opacity(0.75)))
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 22)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("breeze.player.usbDirect.sheet")
        .onAppear {
            onRefreshDevices()
        }
    }
}
