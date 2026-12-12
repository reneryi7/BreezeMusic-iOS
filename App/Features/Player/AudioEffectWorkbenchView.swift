import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Foundation
import SwiftUI

// MARK: - AudioEffectWorkbenchView (Acoustic Soundstage + 10-Band Full Parametric EQ)

/// 64-bit Pure LTI 声场调音工作台 & 专业 10 段参量均衡器 (PEQ)。
public struct AudioEffectWorkbenchView: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss

    @State private var selectedMainTab: WorkbenchTab = .soundstage
    @State private var selectedPresetCategory: ViperEffectCategory = .all
    @State private var selectedBandIndex: Int = 0

    private enum WorkbenchTab: String, CaseIterable {
        case soundstage = "声效与声场"
        case peq = "10段参量均衡"
    }

    private let bassCutoffs: [Int] = [40, 55, 60, 75, 95, 120]

    public init(bindings: PlayerStageBindings, roles: CoverColorRoles) {
        self.bindings = bindings
        self.roles = roles
    }

    public var body: some View {
        let config = bindings.state.audioEffectConfig
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.08 : 0.05)

        BreezePlayerSheetScaffold(
            title: "64-bit 声学调音台",
            subtitle: config.isEnabled
                ? (config.isAbBypassActive ? "A/B 直通对比中（原音参考）" : "Pure LTI 引擎激活 · \(config.currentPreset.label)")
                : "直通输出 · 零染色母带解码",
            roles: roles,
            onDismiss: { dismiss() },
            headerTrailing: {
                HStack(spacing: 8) {
                    Button {
                        var next = config
                        next.isAbBypassActive.toggle()
                        BreezeHaptics.selection()
                        bindings.actions.onUpdateAudioEffectConfig(next)
                    } label: {
                        Text(config.isAbBypassActive ? "原音(B)" : "A/B")
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(config.isAbBypassActive ? roles.onPrimary : roles.controlAccent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                Capsule().fill(config.isAbBypassActive ? roles.controlAccent : roles.controlAccent.opacity(0.16))
                            )
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())

                    Toggle("", isOn: Binding(
                        get: { config.isEnabled },
                        set: { enabled in
                            var next = config
                            next.isEnabled = enabled
                            if enabled && next.currentPreset == .off {
                                next = next.applying(preset: .viperHiFi)
                            } else if !enabled {
                                next.isAbBypassActive = false
                            }
                            BreezeHaptics.mediumImpact(intensity: 0.72)
                            bindings.actions.onUpdateAudioEffectConfig(next)
                        }
                    ))
                    .labelsHidden()
                    .tint(roles.toggleOnTrack)
                }
            }
        ) {
            VStack(spacing: 0) {
                // 顶部 4 指标概览条 + 主 Tab 分段器
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        metricBadge("引擎", config.isEnabled && !config.isAbBypassActive ? "64-bit DSP" : "直通", primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                        metricBadge("低音", "\(config.bassBoostStrength / 10)%", primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                        metricBadge("3D声场", "\(config.virtualizerStrength / 10)%", primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                        metricBadge("混响", config.reverbMode == .none ? "关闭" : config.reverbMode.label, primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                    }

                    Picker("调音模式", selection: $selectedMainTab) {
                        ForEach(WorkbenchTab.allCases, id: \.self) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)

                if selectedMainTab == .soundstage {
                    soundstageTab(config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                } else {
                    parametricEqTab(config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                }
            }
        }
        .onAppear {
            selectedBandIndex = min(max(config.selectedPeqBandIndex, 0), 9)
        }
    }

    // MARK: - Tab 1: Soundstage & 36 Viper Presets + 5 Target Curves

    private func soundstageTab(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        cardFill: Color
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                // 1. 36 款酷狗蝰蛇官方音效预设矩阵（按 6 分类筛选）
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("36 款官方声学矩阵", subtitle: "一键载入全链 64-bit 参数", primaryInk: primaryInk, secondaryInk: secondaryInk)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(ViperEffectCategory.allCases, id: \.self) { cat in
                                let selected = selectedPresetCategory == cat
                                Button {
                                    BreezeHaptics.selection()
                                    selectedPresetCategory = cat
                                } label: {
                                    Text(cat.label)
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                        .foregroundStyle(selected ? roles.onPrimary : primaryInk)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6.5)
                                        .background(Capsule().fill(selected ? roles.controlAccent : cardFill))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                            }
                        }
                    }

                    let filteredPresets = EffectPreset.acousticPresets.filter { preset in
                        selectedPresetCategory == .all || preset.category == selectedPresetCategory
                    }

                    let gridCols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                    LazyVGrid(columns: gridCols, spacing: 10) {
                        ForEach(filteredPresets) { preset in
                            let selected = config.isEnabled && config.currentPreset == preset
                            Button {
                                BreezeHaptics.lightImpact(intensity: 0.72)
                                var next = config.applying(preset: preset)
                                next.isAbBypassActive = false
                                bindings.actions.onUpdateAudioEffectConfig(next)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(preset.label)
                                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                            .foregroundStyle(selected ? roles.controlAccent : primaryInk)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 13))
                                                .foregroundStyle(roles.controlAccent)
                                        }
                                    }
                                    Text(preset.usageBadge)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(selected ? roles.controlAccent.opacity(0.9) : secondaryInk)
                                    Text(preset.desc)
                                        .font(.system(size: 11))
                                        .foregroundStyle(secondaryInk)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(11)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .fill(selected ? roles.controlAccent.opacity(roles.isDark ? 0.18 : 0.11) : cardFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .strokeBorder(selected ? roles.controlAccent.opacity(0.65) : Color.clear, lineWidth: 1.1)
                                )
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
                        }
                    }
                }

                // 2. 5 大参考耳机目标曲线
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("5 大参考耳机目标曲线", subtitle: "自动写入 10 段 PEQ 增益、Q 值与搁架拓扑", primaryInk: primaryInk, secondaryInk: secondaryInk)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(HeadphoneTargetCurve.allCases, id: \.self) { curve in
                                Button {
                                    BreezeHaptics.mediumImpact(intensity: 0.72)
                                    var next = config
                                    next.isEnabled = true
                                    next.isAbBypassActive = false
                                    next.currentPreset = .custom
                                    next.tenBandLevels = curve.tenBandMb
                                    next.tenBandQFactors = curve.tenBandQ
                                    next.tenBandFilterTypes = curve.tenBandTypes
                                    next.tenBandCenterHz = AudioEffectConfig.defaultTenBandHz
                                    next.bandLevels = AudioEffectConfig.compressTenToFiveBands(curve.tenBandMb)
                                    bindings.actions.onUpdateAudioEffectConfig(next)
                                    bindings.actions.onToast("已应用「\(curve.label)」参考频响曲线")
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(curve.label)
                                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                            .foregroundStyle(primaryInk)
                                        Text(curve.subtitle)
                                            .font(.system(size: 11))
                                            .foregroundStyle(secondaryInk)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .frame(width: 174, alignment: .leading)
                                    .padding(12)
                                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(cardFill))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                            }
                        }
                    }
                }

                // 3. 超重低音、弹性冲击、分频点与瞬态脉冲
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader("超重低音与瞬态", subtitle: "Pure LTI 低频搁架与鼓点瞬态整形", primaryInk: primaryInk, secondaryInk: secondaryInk)

                    permilleSlider("超重低音下潜", value: config.bassBoostStrength, primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.bassBoostStrength = v }
                    }
                    permilleSlider("低频弹性冲击", value: config.bassPunchStrength, primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.bassPunchStrength = v }
                    }
                    permilleSlider("鼓点瞬态锐度", value: config.transientAttackStrength, primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.transientAttackStrength = v }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("低频分频拐点 (\(config.bassCutoffHz) Hz)")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(secondaryInk)
                        HStack(spacing: 6) {
                            ForEach(bassCutoffs, id: \.self) { hz in
                                let selected = config.bassCutoffHz == hz
                                Button {
                                    BreezeHaptics.selection()
                                    updateCustom(config) { $0.bassCutoffHz = hz }
                                } label: {
                                    Text("\(hz)")
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(selected ? roles.onPrimary : primaryInk)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background(Capsule().fill(selected ? roles.controlAccent : primaryInk.opacity(0.08)))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                            }
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 4. 3D 空间声场、纵深、Bauer 交叉馈送与 360° 旋转
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader("3D 空间声场 & Bauer 交叉馈送", subtitle: "M/S 声场拓宽与消除耳机头中效应", primaryInk: primaryInk, secondaryInk: secondaryInk)

                    permilleSlider("3D 声场宽度", value: config.virtualizerStrength, primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.virtualizerStrength = v }
                    }
                    permilleSlider("舞台空间纵深", value: config.soundstageDepthStrength, primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.soundstageDepthStrength = v }
                    }
                    permilleSlider("Bauer 交叉馈送", value: config.crossfeedStrength, primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.crossfeedStrength = v }
                    }
                    intSliderRow("360° 动态环绕速度", value: config.surroundRotationSpeed, range: 0 ... 100, unit: "%", primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.surroundRotationSpeed = v }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 5. Schroeder 立体声混响引擎
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader("Schroeder 混响空间", subtitle: "全通扩散与立体声梳状滤波反射", primaryInk: primaryInk, secondaryInk: secondaryInk)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(ReverbMode.allCases, id: \.self) { mode in
                                let selected = config.reverbMode == mode
                                Button {
                                    BreezeHaptics.selection()
                                    updateCustom(config) { $0.reverbMode = mode }
                                } label: {
                                    Text(mode.label)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(selected ? roles.onPrimary : primaryInk)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .background(Capsule().fill(selected ? roles.controlAccent : primaryInk.opacity(0.08)))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                            }
                        }
                    }

                    if config.reverbMode != .none {
                        permilleSlider("混响湿声比例", value: config.reverbWetMix, primaryInk: primaryInk) { v in
                            updateCustom(config) { $0.reverbWetMix = v }
                        }
                        intSliderRow("预延迟 (Pre-Delay)", value: config.reverbPreDelayMs, range: 0 ... 80, unit: "ms", primaryInk: primaryInk) { v in
                            updateCustom(config) { $0.reverbPreDelayMs = v }
                        }
                        intSliderRow("高频阻尼 (Damping)", value: config.reverbDamping, range: 50 ... 900, unit: "‰", primaryInk: primaryInk) { v in
                            updateCustom(config) { $0.reverbDamping = v }
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 6. 人声精修、6.2kHz De-Esser、空气感与模拟胆机温暖度
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader("人声精修 & 模拟母带质感", subtitle: "6.2kHz 齿音柔化与 12kHz+ 泛音空气感", primaryInk: primaryInk, secondaryInk: secondaryInk)

                    permilleSlider("人声通透度", value: config.vocalClarityStrength, primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.vocalClarityStrength = v }
                    }
                    permilleSlider("6.2kHz 齿音消除 (De-Esser)", value: config.deEsserStrength, primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.deEsserStrength = v }
                    }
                    permilleSlider("12kHz+ 空气感激励", value: config.trebleAirStrength, primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.trebleAirStrength = v }
                    }
                    permilleSlider("黑胶 / 胆机温暖度", value: config.analogWarmthStrength, primaryInk: primaryInk) { v in
                        updateCustom(config) { $0.analogWarmthStrength = v }
                    }
                    intSliderRow("响度激励", value: config.loudnessGainMb / 100, range: 0 ... 15, unit: "dB", primaryInk: primaryInk) { db in
                        updateCustom(config) { $0.loudnessGainMb = db * 100 }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 7. 响度保护、夜间等响度与声道平衡
                VStack(spacing: 12) {
                    effectToggleRow("自动音量均衡 (ReplayGain)", subtitle: "平衡不同专辑间的响度跳变", isOn: config.volumeNormalizationEnabled, primaryInk: primaryInk, secondaryInk: secondaryInk) { on in
                        var next = config
                        next.volumeNormalizationEnabled = on
                        bindings.actions.onUpdateAudioEffectConfig(next)
                    }
                    effectToggleRow("夜间等响度补偿", subtitle: "小音量聆听时柔润补足人耳敏感高低频", isOn: config.equalLoudnessCompensation, primaryInk: primaryInk, secondaryInk: secondaryInk) { on in
                        var next = config
                        next.equalLoudnessCompensation = on
                        bindings.actions.onUpdateAudioEffectConfig(next)
                    }
                    effectToggleRow("真峰值防削波限幅保护", subtitle: "母带级软削波保护，杜绝大增益爆音失真", isOn: config.antiClippingEnabled, primaryInk: primaryInk, secondaryInk: secondaryInk) { on in
                        var next = config
                        next.antiClippingEnabled = on
                        bindings.actions.onUpdateAudioEffectConfig(next)
                    }

                    Rectangle().fill(primaryInk.opacity(0.08)).frame(height: 0.7)

                    VStack(spacing: 4) {
                        HStack {
                            Text("左右声道平衡")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            Button {
                                BreezeHaptics.selection()
                                var next = config
                                next.channelBalance = 0
                                bindings.actions.onUpdateAudioEffectConfig(next)
                            } label: {
                                Text(formatBalance(config.channelBalance))
                                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(roles.controlAccent)
                            }
                            .buttonStyle(.plain)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(config.channelBalance) },
                                set: { raw in
                                    let val = abs(raw) < 0.04 ? 0.0 : raw
                                    if val == 0 && abs(config.channelBalance) >= 0.04 {
                                        BreezeHaptics.selection()
                                    }
                                    var next = config
                                    next.channelBalance = Float(val)
                                    bindings.actions.onUpdateAudioEffectConfig(next)
                                }
                            ),
                            in: -1.0 ... 1.0,
                            step: 0.02
                        )
                        .tint(roles.sliderActiveTrack)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 22)
        }
    }

    // MARK: - Tab 2: 10-Band Full Parametric Equalizer (PEQ + Real-Time C++17 Frequency Response Curve)

    private func parametricEqTab(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        cardFill: Color
    ) -> some View {
        let bandIdx = min(max(selectedBandIndex, 0), 9)
        let currentGainDb = Double(config.tenBandLevels.indices.contains(bandIdx) ? config.tenBandLevels[bandIdx] : 0) / 100.0
        let currentHz = Double(config.tenBandCenterHz.indices.contains(bandIdx) ? config.tenBandCenterHz[bandIdx] : AudioEffectConfig.defaultTenBandHz[bandIdx])
        let currentQ = Double(config.tenBandQFactors.indices.contains(bandIdx) ? config.tenBandQFactors[bandIdx] : 1.2)
        let currentType = config.tenBandFilterTypes.indices.contains(bandIdx) ? config.tenBandFilterTypes[bandIdx] : .peak

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // 1. 实时 20Hz–20kHz 合成频响曲线 Canvas（直接调用 AudioEffectParameterMapper.computePeqCurveDb）
                PeqFrequencyResponseCanvas(
                    config: config,
                    selectedBandIndex: bandIdx,
                    accentColor: roles.controlAccent,
                    primaryInk: primaryInk,
                    isDark: roles.isDark
                )
                .frame(height: 176)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 2. A / B / C 记忆槽 + 归零平直快捷操作栏
                HStack(spacing: 8) {
                    ForEach(0 ..< 3, id: \.self) { slotIdx in
                        let slotLetter = ["A", "B", "C"][slotIdx]
                        let savedSlot = config.customPeqSlots.first { $0.slotIndex == slotIdx }
                        HStack(spacing: 4) {
                            Button {
                                if let savedSlot {
                                    BreezeHaptics.lightImpact(intensity: 0.7)
                                    applyPeqSlot(savedSlot, to: config)
                                    bindings.actions.onToast("已加载 PEQ 记忆槽 \(slotLetter)")
                                } else {
                                    BreezeHaptics.selection()
                                    savePeqSlot(slotIndex: slotIdx, name: "记忆 \(slotLetter)", from: config)
                                    bindings.actions.onToast("已保存当前 PEQ 至记忆槽 \(slotLetter)")
                                }
                            } label: {
                                Text(savedSlot == nil ? "存槽 \(slotLetter)" : "槽位 \(slotLetter)")
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(savedSlot != nil ? roles.controlAccent : primaryInk)
                            }
                            .buttonStyle(.plain)

                            if savedSlot != nil {
                                Button {
                                    BreezeHaptics.selection()
                                    savePeqSlot(slotIndex: slotIdx, name: "记忆 \(slotLetter)", from: config)
                                    bindings.actions.onToast("已覆盖更新记忆槽 \(slotLetter)")
                                } label: {
                                    Image(systemName: "square.and.arrow.down")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(secondaryInk)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("覆写记忆槽 \(slotLetter)")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
                    }

                    Button {
                        BreezeHaptics.selection()
                        updateCustom(config) { next in
                            next.tenBandLevels = Array(repeating: 0, count: 10)
                            next.tenBandCenterHz = AudioEffectConfig.defaultTenBandHz
                            next.tenBandQFactors = AudioEffectConfig.defaultTenBandQ
                            next.tenBandFilterTypes = AudioEffectConfig.defaultTenBandTypes
                            next.bandLevels = [0, 0, 0, 0, 0]
                            next.highPassCutoffHz = 0
                            next.lowPassCutoffHz = 20_000
                            next.preampGainDb = 0
                        }
                    } label: {
                        Text("归零")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(primaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())
                }

                // 3. 10 段独立垂直高精密滑块 (-10.0 .. +10.0 dB, 0.1 dB 步进, 0 dB 触觉吸附)
                HStack(spacing: 4) {
                    ForEach(0 ..< 10, id: \.self) { idx in
                        let mb = config.tenBandLevels.indices.contains(idx) ? config.tenBandLevels[idx] : 0
                        let fc = config.tenBandCenterHz.indices.contains(idx) ? config.tenBandCenterHz[idx] : AudioEffectConfig.defaultTenBandHz[idx]
                        let fType = config.tenBandFilterTypes.indices.contains(idx) ? config.tenBandFilterTypes[idx] : .peak
                        PeqVerticalBandSlider(
                            bandIndex: idx,
                            gainMb: mb,
                            centerHz: fc,
                            filterTag: fType.shortTag,
                            isSelected: idx == bandIdx,
                            accentColor: roles.controlAccent,
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk,
                            onSelect: {
                                selectedBandIndex = idx
                                var next = config
                                next.selectedPeqBandIndex = idx
                                bindings.actions.onUpdateAudioEffectConfig(next)
                            },
                            onChangeGainMb: { newMb in
                                selectedBandIndex = idx
                                updateCustom(config) { next in
                                    var levels = next.tenBandLevels.count == 10 ? next.tenBandLevels : Array(repeating: 0, count: 10)
                                    levels[idx] = min(max(newMb, -1000), 1000)
                                    next.tenBandLevels = levels
                                    next.bandLevels = AudioEffectConfig.compressTenToFiveBands(levels)
                                    next.selectedPeqBandIndex = idx
                                }
                            }
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 4. 当前选中频段全参量精密编辑器（增益 ±0.1dB / 中心频率 / Q 值 / 5 拓扑）
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("频段 B\(bandIdx + 1) · \(formatHz(Float(currentHz)))")
                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                            Text(currentType.desc)
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryInk)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            stepNudgeButton("-0.1") {
                                nudgeBandGain(config: config, bandIndex: bandIdx, deltaMb: -10)
                            }
                            Text(String(format: "%+.1f dB", currentGainDb))
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .foregroundStyle(roles.controlAccent)
                                .frame(minWidth: 64)
                            stepNudgeButton("+0.1") {
                                nudgeBandGain(config: config, bandIndex: bandIdx, deltaMb: 10)
                            }
                        }
                    }

                    // 5 滤波器拓扑选择
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(PeqFilterType.allCases, id: \.self) { fType in
                                let selected = currentType == fType
                                Button {
                                    BreezeHaptics.selection()
                                    updateCustom(config) { next in
                                        var types = next.tenBandFilterTypes.count == 10 ? next.tenBandFilterTypes : AudioEffectConfig.defaultTenBandTypes
                                        types[bandIdx] = fType
                                        next.tenBandFilterTypes = types
                                    }
                                } label: {
                                    Text("\(fType.shortTag) · \(fType.label.components(separatedBy: " ").first ?? fType.shortTag)")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(selected ? roles.onPrimary : primaryInk)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(selected ? roles.controlAccent : primaryInk.opacity(0.08)))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                            }
                        }
                    }

                    // 中心频率对数滑块 (20Hz .. 20kHz)
                    VStack(spacing: 3) {
                        HStack {
                            Text("中心频率")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(secondaryInk)
                            Spacer()
                            Text(formatHz(Float(currentHz)))
                                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(roles.controlAccent)
                        }
                        let logMin = log10(20.0)
                        let logMax = log10(20_000.0)
                        Slider(
                            value: Binding(
                                get: { log10(min(max(currentHz, 20.0), 20_000.0)) },
                                set: { logVal in
                                    let hz = Float(pow(10.0, logVal))
                                    updateCustom(config) { next in
                                        var centers = next.tenBandCenterHz.count == 10 ? next.tenBandCenterHz : AudioEffectConfig.defaultTenBandHz
                                        centers[bandIdx] = min(max(hz, 20.0), 20_000.0)
                                        next.tenBandCenterHz = centers
                                    }
                                }
                            ),
                            in: logMin ... logMax
                        )
                        .tint(roles.sliderActiveTrack)
                    }

                    // 品质因数 Q 值滑块 (0.30 .. 8.00)
                    VStack(spacing: 3) {
                        HStack {
                            Text("品质因数 (Q)")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(secondaryInk)
                            Spacer()
                            Text(String(format: "Q %.2f", currentQ))
                                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(roles.controlAccent)
                        }
                        Slider(
                            value: Binding(
                                get: { min(max(currentQ, 0.30), 8.0) },
                                set: { q in
                                    updateCustom(config) { next in
                                        var qs = next.tenBandQFactors.count == 10 ? next.tenBandQFactors : AudioEffectConfig.defaultTenBandQ
                                        qs[bandIdx] = Float((q * 20.0).rounded() / 20.0)
                                        next.tenBandQFactors = qs
                                    }
                                }
                            ),
                            in: 0.30 ... 8.00,
                            step: 0.05
                        )
                        .tint(roles.sliderActiveTrack)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 5. 独立 HPF / LPF 边界滤波与前级增益 (Preamp)
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader("独立高通 / 低通滤波 & 前级增益", subtitle: "2nd-Order Butterworth 边界净空滤波", primaryInk: primaryInk, secondaryInk: secondaryInk)

                    intSliderRow(
                        "高通滤波 (HPF)",
                        value: config.highPassCutoffHz,
                        range: 0 ... 120,
                        unit: config.highPassCutoffHz < 20 ? "关闭" : "Hz",
                        primaryInk: primaryInk
                    ) { hz in
                        updateCustom(config) { $0.highPassCutoffHz = hz < 20 ? 0 : hz }
                    }

                    intSliderRow(
                        "低通滤波 (LPF)",
                        value: config.lowPassCutoffHz,
                        range: 8_000 ... 20_000,
                        unit: config.lowPassCutoffHz >= 20_000 ? "直通" : "Hz",
                        primaryInk: primaryInk
                    ) { hz in
                        updateCustom(config) { $0.lowPassCutoffHz = hz }
                    }

                    VStack(spacing: 3) {
                        HStack {
                            Text("前级电平 (Preamp)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            Text(String(format: "%+.1f dB", config.preampGainDb))
                                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(roles.controlAccent)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(config.preampGainDb) },
                                set: { db in
                                    let snapped = abs(db) < 0.25 ? 0.0 : (db * 2.0).rounded() / 2.0
                                    updateCustom(config) { $0.preampGainDb = Float(snapped) }
                                }
                            ),
                            in: -12.0 ... 12.0,
                            step: 0.5
                        )
                        .tint(roles.sliderActiveTrack)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 22)
        }
    }

    // MARK: - Helpers

    private func updateCustom(_ base: AudioEffectConfig, mutate: (inout AudioEffectConfig) -> Void) {
        var next = base
        next.isEnabled = true
        next.isAbBypassActive = false
        next.currentPreset = .custom
        mutate(&next)
        bindings.actions.onUpdateAudioEffectConfig(next)
    }

    private func nudgeBandGain(config: AudioEffectConfig, bandIndex: Int, deltaMb: Int) {
        BreezeHaptics.selection()
        updateCustom(config) { next in
            var levels = next.tenBandLevels.count == 10 ? next.tenBandLevels : Array(repeating: 0, count: 10)
            levels[bandIndex] = min(max(levels[bandIndex] + deltaMb, -1000), 1000)
            next.tenBandLevels = levels
            next.bandLevels = AudioEffectConfig.compressTenToFiveBands(levels)
        }
    }

    private func savePeqSlot(slotIndex: Int, name: String, from config: AudioEffectConfig) {
        var next = config
        let slot = CustomPeqSlot(
            slotIndex: slotIndex,
            name: name,
            tenBandLevels: config.tenBandLevels.count == 10 ? config.tenBandLevels : Array(repeating: 0, count: 10),
            tenBandQFactors: config.tenBandQFactors.count == 10 ? config.tenBandQFactors : AudioEffectConfig.defaultTenBandQ,
            tenBandCenterHz: config.tenBandCenterHz.count == 10 ? config.tenBandCenterHz : AudioEffectConfig.defaultTenBandHz,
            tenBandFilterTypes: config.tenBandFilterTypes.count == 10 ? config.tenBandFilterTypes : AudioEffectConfig.defaultTenBandTypes,
            preampGainDb: config.preampGainDb,
            highPassHz: config.highPassCutoffHz,
            lowPassHz: config.lowPassCutoffHz
        )
        next.customPeqSlots.removeAll { $0.slotIndex == slotIndex }
        next.customPeqSlots.append(slot)
        next.customPeqSlots.sort { $0.slotIndex < $1.slotIndex }
        bindings.actions.onUpdateAudioEffectConfig(next)
    }

    private func applyPeqSlot(_ slot: CustomPeqSlot, to config: AudioEffectConfig) {
        updateCustom(config) { next in
            next.tenBandLevels = slot.tenBandLevels
            next.tenBandQFactors = slot.tenBandQFactors
            next.tenBandCenterHz = slot.tenBandCenterHz
            next.tenBandFilterTypes = slot.tenBandFilterTypes
            next.bandLevels = AudioEffectConfig.compressTenToFiveBands(slot.tenBandLevels)
            next.preampGainDb = slot.preampGainDb
            next.highPassCutoffHz = slot.highPassHz
            next.lowPassCutoffHz = slot.lowPassHz
        }
    }

    private func metricBadge(_ label: String, _ value: String, primaryInk: Color, secondaryInk: Color, cardFill: Color) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(secondaryInk)
            Text(value)
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .foregroundStyle(primaryInk)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
    }

    private func sectionHeader(_ title: String, subtitle: String, primaryInk: Color, secondaryInk: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                .foregroundStyle(primaryInk)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(secondaryInk)
        }
    }

    private func permilleSlider(_ title: String, value: Int, primaryInk: Color, onChange: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(primaryInk)
                Spacer()
                Text("\(min(max(value, 0), 1000) / 10)%")
                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(roles.controlAccent)
            }
            Slider(
                value: Binding(
                    get: { Double(min(max(value, 0), 1000)) },
                    set: { onChange(Int(($0 / 10.0).rounded()) * 10) }
                ),
                in: 0 ... 1000,
                step: 10
            )
            .tint(roles.sliderActiveTrack)
        }
    }

    private func intSliderRow(
        _ title: String,
        value: Int,
        range: ClosedRange<Int>,
        unit: String,
        primaryInk: Color,
        onChange: @escaping (Int) -> Void
    ) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(primaryInk)
                Spacer()
                Text((unit == "关闭" || unit == "直通") ? unit : "\(value) \(unit)")
                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(roles.controlAccent)
            }
            Slider(
                value: Binding(
                    get: { Double(min(max(value, range.lowerBound), range.upperBound)) },
                    set: { onChange(Int($0.rounded())) }
                ),
                in: Double(range.lowerBound) ... Double(range.upperBound)
            )
            .tint(roles.sliderActiveTrack)
        }
    }

    private func effectToggleRow(
        _ title: String,
        subtitle: String,
        isOn: Bool,
        primaryInk: Color,
        secondaryInk: Color,
        onChange: @escaping (Bool) -> Void
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(primaryInk)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryInk)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { isOn },
                set: { v in
                    BreezeHaptics.selection()
                    onChange(v)
                }
            ))
            .labelsHidden()
            .tint(roles.toggleOnTrack)
        }
    }

    private func stepNudgeButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundStyle(roles.controlAccent)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Capsule().fill(roles.controlAccent.opacity(0.15)))
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.92))
    }

    private func formatBalance(_ balance: Float) -> String {
        if abs(balance) < 0.03 { return "居中 (0)" }
        let pct = Int((abs(balance) * 100).rounded())
        return balance < 0 ? "偏左 L\(pct)%" : "偏右 R\(pct)%"
    }

    private func formatHz(_ hz: Float) -> String {
        if hz >= 1000 {
            let k = hz / 1000.0
            return abs(k - k.rounded()) < 0.05 ? String(format: "%.0fkHz", k) : String(format: "%.1fkHz", k)
        }
        return String(format: "%.0fHz", hz)
    }
}

// MARK: - PeqFrequencyResponseCanvas (Live 20Hz–20kHz C++17 Analytical Curve)

/// 实时 20Hz–20kHz 合成频响曲线画布：直接调用 `AudioEffectParameterMapper.computePeqCurveDb(...)` 采样 128 个对数频点并丝滑绘制。
private struct PeqFrequencyResponseCanvas: View {
    let config: AudioEffectConfig
    let selectedBandIndex: Int
    let accentColor: Color
    let primaryInk: Color
    let isDark: Bool

    private static let sampleCount = 128
    private static let logFreqGrid: [Float] = {
        let logMin = log10(20.0)
        let logMax = log10(20_000.0)
        return (0 ..< sampleCount).map { idx in
            let frac = Double(idx) / Double(sampleCount - 1)
            return Float(pow(10.0, logMin + (logMax - logMin) * frac))
        }
    }()

    private static let guideFreqs: [(Float, String)] = [
        (31.25, "31"), (62.5, "63"), (125, "125"), (250, "250"), (500, "500"),
        (1000, "1k"), (2000, "2k"), (4000, "4k"), (8000, "8k"), (16000, "16k")
    ]

    var body: some View {
        let responseDb = AudioEffectParameterMapper.computePeqCurveDb(
            config: config,
            sampleRate: 48_000.0,
            frequenciesHz: Self.logFreqGrid
        )

        Canvas { context, size in
            let padLeft: CGFloat = 28
            let padRight: CGFloat = 8
            let padTop: CGFloat = 12
            let padBottom: CGFloat = 20
            let plotW = max(size.width - padLeft - padRight, 20)
            let plotH = max(size.height - padTop - padBottom, 20)
            let plotRect = CGRect(x: padLeft, y: padTop, width: plotW, height: plotH)

            let logMin = log10(20.0)
            let logMax = log10(20_000.0)
            let dbSpan: Double = 14.0 // -14 dB .. +14 dB

            func xForHz(_ hz: Float) -> CGFloat {
                let clamped = min(max(Double(hz), 20.0), 20_000.0)
                let norm = (log10(clamped) - logMin) / (logMax - logMin)
                return plotRect.minX + plotRect.width * CGFloat(norm)
            }

            func yForDb(_ db: Double) -> CGFloat {
                let clamped = min(max(db, -dbSpan), dbSpan)
                let norm = 0.5 - (clamped / (2.0 * dbSpan))
                return plotRect.minY + plotRect.height * CGFloat(norm)
            }

            // 1. 水平 dB 参考线 (+12, +6, 0, -6, -12)
            for dbTick in [-12, -6, 0, 6, 12] {
                let y = yForDb(Double(dbTick))
                var line = Path()
                line.move(to: CGPoint(x: plotRect.minX, y: y))
                line.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                context.stroke(
                    line,
                    with: .color(primaryInk.opacity(dbTick == 0 ? 0.24 : 0.08)),
                    style: StrokeStyle(lineWidth: dbTick == 0 ? 1.0 : 0.6, dash: dbTick == 0 ? [] : [3, 3])
                )
                let label = Text(dbTick == 0 ? "0" : "\(dbTick > 0 ? "+" : "")\(dbTick)")
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundColor(primaryInk.opacity(0.45))
                context.draw(label, at: CGPoint(x: 13, y: y))
            }

            // 2. 垂直对数频率刻度线
            for (hz, tag) in Self.guideFreqs {
                let x = xForHz(hz)
                var vLine = Path()
                vLine.move(to: CGPoint(x: x, y: plotRect.minY))
                vLine.addLine(to: CGPoint(x: x, y: plotRect.maxY))
                context.stroke(vLine, with: .color(primaryInk.opacity(0.06)), lineWidth: 0.6)

                let tagText = Text(tag)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundColor(primaryInk.opacity(0.46))
                context.draw(tagText, at: CGPoint(x: x, y: plotRect.maxY + 10))
            }

            // 3. 绘制 C++17 计算出的合成频响曲线与渐变填充
            guard responseDb.count == Self.logFreqGrid.count else { return }
            var curvePath = Path()
            var fillPath = Path()
            let zeroY = yForDb(0)

            for i in 0 ..< responseDb.count {
                let pt = CGPoint(x: xForHz(Self.logFreqGrid[i]), y: yForDb(Double(responseDb[i])))
                if i == 0 {
                    curvePath.move(to: pt)
                    fillPath.move(to: CGPoint(x: pt.x, y: zeroY))
                    fillPath.addLine(to: pt)
                } else {
                    curvePath.addLine(to: pt)
                    fillPath.addLine(to: pt)
                }
            }
            if let lastHz = Self.logFreqGrid.last {
                fillPath.addLine(to: CGPoint(x: xForHz(lastHz), y: zeroY))
                fillPath.closeSubpath()
            }

            let curveTint = config.isAbBypassActive ? primaryInk.opacity(0.45) : accentColor
            context.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [curveTint.opacity(0.32), curveTint.opacity(0.05)]),
                    startPoint: CGPoint(x: plotRect.midX, y: plotRect.minY),
                    endPoint: CGPoint(x: plotRect.midX, y: plotRect.maxY)
                )
            )
            context.stroke(
                curvePath,
                with: .color(curveTint),
                style: StrokeStyle(
                    lineWidth: 2.2,
                    lineCap: .round,
                    lineJoin: .round,
                    dash: config.isAbBypassActive ? [5, 4] : []
                )
            )

            // 4. 绘制 10 个控制节点（当前选中频段发光高亮）
            for idx in 0 ..< 10 {
                let fc = config.tenBandCenterHz.indices.contains(idx) ? config.tenBandCenterHz[idx] : AudioEffectConfig.defaultTenBandHz[idx]
                let mb = config.tenBandLevels.indices.contains(idx) ? config.tenBandLevels[idx] : 0
                let cx = xForHz(fc)
                let cy = yForDb(Double(mb) / 100.0)
                let isSelected = idx == selectedBandIndex

                if isSelected {
                    var guide = Path()
                    guide.move(to: CGPoint(x: cx, y: plotRect.minY))
                    guide.addLine(to: CGPoint(x: cx, y: plotRect.maxY))
                    context.stroke(guide, with: .color(accentColor.opacity(0.32)), lineWidth: 1.0)

                    let haloRect = CGRect(x: cx - 8, y: cy - 8, width: 16, height: 16)
                    context.fill(Path(ellipseIn: haloRect), with: .color(accentColor.opacity(0.28)))
                }

                let r: CGFloat = isSelected ? 4.4 : 2.8
                let dotRect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: dotRect), with: .color(isSelected ? accentColor : primaryInk.opacity(0.75)))
                if isSelected {
                    context.stroke(Path(ellipseIn: dotRect), with: .color(isDark ? .white : .black), lineWidth: 1.0)
                }
            }
        }
    }
}

// MARK: - PeqVerticalBandSlider (-10..+10 dB, 0.1 dB Precision, 0 dB Haptic Magnetic Snap)

/// 单段垂直参量推杆（-10.0 .. +10.0 dB，0.1 dB 步进，经 0 dB 自动磁吸与触觉反馈）。
private struct PeqVerticalBandSlider: View {
    let bandIndex: Int
    let gainMb: Int
    let centerHz: Float
    let filterTag: String
    let isSelected: Bool
    let accentColor: Color
    let primaryInk: Color
    let secondaryInk: Color
    let onSelect: () -> Void
    let onChangeGainMb: (Int) -> Void

    @State private var lastSnappedZero: Bool = false

    private let trackHeight: CGFloat = 132

    var body: some View {
        let clampedMb = min(max(gainMb, -1000), 1000)
        let db = Double(clampedMb) / 100.0
        let normalized = 1.0 - (db + 10.0) / 20.0 // 0 = top (+10dB), 1 = bottom (-10dB)

        VStack(spacing: 5) {
            Text(String(format: "%+.1f", db))
                .font(.system(size: 8.5, weight: isSelected ? .bold : .medium, design: .monospaced))
                .foregroundStyle(isSelected ? accentColor : secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            GeometryReader { geo in
                let h = max(geo.size.height, 40)
                let midY = h * 0.5
                let thumbY = min(max(h * CGFloat(normalized), 7), h - 7)

                ZStack {
                    // 垂直底轨
                    Capsule()
                        .fill(primaryInk.opacity(isSelected ? 0.18 : 0.10))
                        .frame(width: 4)

                    // 中心 0dB 基准刻度
                    Rectangle()
                        .fill(primaryInk.opacity(0.30))
                        .frame(width: 10, height: 1)
                        .position(x: geo.size.width * 0.5, y: midY)

                    // 从 0dB 向当前值延伸的高亮柱
                    let barTop = min(midY, thumbY)
                    let barH = max(abs(thumbY - midY), 1)
                    Capsule()
                        .fill(isSelected ? accentColor : accentColor.opacity(0.65))
                        .frame(width: 4.5, height: barH)
                        .position(x: geo.size.width * 0.5, y: barTop + barH * 0.5)

                    // 推杆圆帽
                    Circle()
                        .fill(isSelected ? accentColor : primaryInk)
                        .frame(width: isSelected ? 14 : 11, height: isSelected ? 14 : 11)
                        .shadow(color: accentColor.opacity(isSelected ? 0.45 : 0), radius: 5)
                        .position(x: geo.size.width * 0.5, y: thumbY)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let yRatio = min(max(value.location.y / h, 0), 1)
                            let rawDb = (1.0 - Double(yRatio)) * 20.0 - 10.0
                            let snappedDb: Double
                            if abs(rawDb) <= 0.35 {
                                snappedDb = 0.0
                                if !lastSnappedZero {
                                    lastSnappedZero = true
                                    BreezeHaptics.selection()
                                }
                            } else {
                                lastSnappedZero = false
                                snappedDb = (rawDb * 10.0).rounded() / 10.0
                            }
                            onChangeGainMb(Int((snappedDb * 100.0).rounded()))
                        }
                )
            }
            .frame(height: trackHeight)

            Text(shortFreqLabel(centerHz))
                .font(.system(size: 9, weight: isSelected ? .bold : .medium, design: .monospaced))
                .foregroundStyle(isSelected ? accentColor : primaryInk.opacity(0.76))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(filterTag)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(isSelected ? accentColor : secondaryInk.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? accentColor.opacity(0.11) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            BreezeHaptics.selection()
            onSelect()
        }
    }

    private func shortFreqLabel(_ hz: Float) -> String {
        if hz >= 1000 {
            let k = hz / 1000.0
            return abs(k - k.rounded()) < 0.05 ? String(format: "%.0fk", k) : String(format: "%.1fk", k)
        }
        return String(format: "%.0f", hz)
    }
}

// MARK: - FocusPodSheet (4-Channel Ambient Sound Mixer + Pomodoro Focus Ring)

/// 心流白噪音混音台与番茄钟专注舱（4 路独立白噪音 + 4 快捷场景 + 随音乐同步/独立助眠开关 + 番茄钟环形倒计时）。
public struct FocusPodSheet: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: FocusTab = .pomodoro

    private enum FocusTab: String, CaseIterable {
        case pomodoro = "番茄钟专注舱"
        case ambient = "4路心流白噪音"
    }

    private let quickScenes: [(key: String, title: String, icon: String, desc: String)] = [
        ("rain_study", "雨夜自习", "cloud.rain.fill", "细雨 55% + 黑胶 20%"),
        ("retro_vinyl", "复古黑胶", "opticaldisc.fill", "黑胶 50% + 篝火 15%"),
        ("camp_night", "林间夜营", "flame.fill", "篝火 60% + 细雨 20%"),
        ("deep_ocean", "深海静谧", "water.waves", "潮汐 65% + 细雨 15%")
    ]

    public init(bindings: PlayerStageBindings, roles: CoverColorRoles) {
        self.bindings = bindings
        self.roles = roles
    }

    public var body: some View {
        let state = bindings.state
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.08 : 0.05)

        BreezePlayerSheetScaffold(
            title: "心流白噪音 & 专注舱",
            subtitle: state.focusPodState.isRunning
                ? "专注进行中 · 剩余 \(state.focusPodState.formattedRemaining)"
                : (state.ambientMixerState.masterEnabled ? "白噪音合成运行中" : "零分配 C++17 程序化自然白噪音"),
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            VStack(spacing: 0) {
                Picker("专注舱模块", selection: $selectedTab) {
                    ForEach(FocusTab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)

                if selectedTab == .pomodoro {
                    pomodoroTab(pod: state.focusPodState, primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                } else {
                    ambientMixerTab(mixer: state.ambientMixerState, primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                }
            }
        }
    }

    private func pomodoroTab(
        pod: FocusPodState,
        primaryInk: Color,
        secondaryInk: Color,
        cardFill: Color
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                // 1. 环形番茄钟倒计时舞台
                ZStack {
                    Circle()
                        .stroke(primaryInk.opacity(0.12), lineWidth: 10)
                        .frame(width: 196, height: 196)

                    Circle()
                        .trim(from: 0, to: CGFloat(pod.isRunning ? max(0.02, pod.progressFraction) : 0))
                        .stroke(
                            AngularGradient(
                                colors: [roles.controlAccent, roles.primary, roles.controlAccent],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: 196, height: 196)
                        .animation(.easeInOut(duration: 0.35), value: pod.progressFraction)

                    VStack(spacing: 6) {
                        Text(pod.selectedPreset.title.components(separatedBy: " · ").last ?? "专注")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(roles.controlAccent)
                        Text(pod.formattedRemaining)
                            .font(.system(size: 38, weight: .bold, design: .monospaced))
                            .foregroundStyle(primaryInk)
                        Text(pod.isRunning ? "心流守护进行中" : "准备开启专注")
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryInk)
                    }
                }
                .padding(.top, 8)

                // 启动 / 终止主按钮
                Button {
                    BreezeHaptics.mediumImpact(intensity: 0.78)
                    if pod.isRunning {
                        bindings.actions.onStopFocusPod()
                    } else {
                        bindings.actions.onStartFocusPod()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: pod.isRunning ? "stop.fill" : "play.fill")
                        Text(pod.isRunning ? "结束本次专注" : "开启 \(pod.selectedPreset.minutes) 分钟心流专注")
                    }
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(roles.onPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13.5)
                    .background(Capsule().fill(pod.isRunning ? Color(rgbHex: 0xFF5A6E) : roles.controlAccent))
                }
                .buttonStyle(BreezeSoftPressButtonStyle())

                // 今日专注统计卡
                HStack(spacing: 10) {
                    focusStatCard("今日完成专注", value: "\(pod.completedPodsToday) 次", primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                    focusStatCard("今日累计专注", value: "\(pod.totalFocusMinutesToday) 分钟", primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                }

                // 4 套预设番茄钟场景
                VStack(alignment: .leading, spacing: 8) {
                    Text("选择专注场景")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(secondaryInk)

                    let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                    LazyVGrid(columns: cols, spacing: 10) {
                        ForEach(FocusPreset.allCases) { preset in
                            let selected = pod.selectedPreset == preset
                            Button {
                                BreezeHaptics.selection()
                                bindings.actions.onSelectFocusPreset(preset)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(preset.title)
                                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(selected ? roles.controlAccent : primaryInk)
                                        .lineLimit(1)
                                    Text(preset.subtitle)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(secondaryInk)
                                        .lineLimit(1)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .fill(selected ? roles.controlAccent.opacity(0.16) : cardFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .strokeBorder(selected ? roles.controlAccent : Color.clear, lineWidth: 1.1)
                                )
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
                        }
                    }
                }

                // 联动选项
                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开启专注时自动混入场景白噪音")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Text("一键叠加雨声、黑胶或潮汐营造沉浸环境")
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryInk)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { pod.autoMixAmbient },
                            set: { on in
                                BreezeHaptics.selection()
                                bindings.actions.onSetFocusAutoMixAmbient(on)
                            }
                        ))
                        .labelsHidden()
                        .tint(roles.toggleOnTrack)
                    }

                    Rectangle().fill(primaryInk.opacity(0.08)).frame(height: 0.6)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开启专注时自动播放轻音歌单")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Text("匹配当前专注场景自动续播纯音旋律")
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryInk)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { pod.autoPlaySceneMusic },
                            set: { on in
                                BreezeHaptics.selection()
                                bindings.actions.onSetFocusAutoPlaySceneMusic(on)
                            }
                        ))
                        .labelsHidden()
                        .tint(roles.toggleOnTrack)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 22)
        }
    }

    private func ambientMixerTab(
        mixer: AmbientMixerState,
        primaryInk: Color,
        secondaryInk: Color,
        cardFill: Color
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                // 1. 总开关 + 随音乐同步/独立助眠开关
                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("心流白噪音主开关")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                            Text("直混 AVAudioEngine 主总线 · 同音频时钟零断音")
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryInk)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { mixer.masterEnabled },
                            set: { enabled in
                                var next = mixer
                                next.masterEnabled = enabled
                                if enabled && !next.hasActiveChannel {
                                    next.rainLevel = 0.45
                                }
                                BreezeHaptics.mediumImpact(intensity: 0.72)
                                bindings.actions.onUpdateAmbientMixerState(next)
                            }
                        ))
                        .labelsHidden()
                        .tint(roles.toggleOnTrack)
                    }

                    Rectangle().fill(primaryInk.opacity(0.08)).frame(height: 0.6)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mixer.syncWithMusic ? "随音乐同步启停" : "独立助眠模式（暂停音乐仍发声）")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Text(mixer.syncWithMusic ? "音乐暂停时白噪音同步渐弱休眠" : "纯白噪音独立后台发声，适合冥想与入眠")
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryInk)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { mixer.syncWithMusic },
                            set: { sync in
                                var next = mixer
                                next.syncWithMusic = sync
                                BreezeHaptics.selection()
                                bindings.actions.onUpdateAmbientMixerState(next)
                            }
                        ))
                        .labelsHidden()
                        .tint(roles.toggleOnTrack)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 2. 4 快捷氛围场景
                VStack(alignment: .leading, spacing: 9) {
                    Text("一键氛围配方")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(secondaryInk)

                    let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                    LazyVGrid(columns: cols, spacing: 10) {
                        ForEach(quickScenes, id: \.key) { scene in
                            Button {
                                BreezeHaptics.lightImpact()
                                bindings.actions.onApplyAmbientQuickScene(scene.key)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: scene.icon)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(roles.controlAccent)
                                        .frame(width: 32, height: 32)
                                        .background(Circle().fill(roles.controlAccent.opacity(0.15)))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(scene.title)
                                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                            .foregroundStyle(primaryInk)
                                        Text(scene.desc)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(secondaryInk)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(cardFill))
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                        }
                    }
                }

                // 3. 4 路独立程序化白噪音混音推杆
                VStack(spacing: 14) {
                    ForEach(AmbientSoundChannel.allCases) { channel in
                        let level = mixer.level(for: channel)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Image(systemName: ambientSymbol(channel))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(level > 0.01 ? roles.controlAccent : secondaryInk)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(channel.title)
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .foregroundStyle(primaryInk)
                                    Text(channel.subtitle)
                                        .font(.system(size: 11))
                                        .foregroundStyle(secondaryInk)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text("\(Int((level * 100).rounded()))%")
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundStyle(roles.controlAccent)
                            }

                            Slider(
                                value: Binding(
                                    get: { Double(level) },
                                    set: { newLevel in
                                        var next = mixer
                                        let clamped = Float(min(max(newLevel, 0), 1))
                                        switch channel {
                                        case .rain: next.rainLevel = clamped
                                        case .vinyl: next.vinylLevel = clamped
                                        case .campfire: next.campfireLevel = clamped
                                        case .ocean: next.oceanLevel = clamped
                                        }
                                        if clamped > 0.01 && !next.masterEnabled {
                                            next.masterEnabled = true
                                        }
                                        bindings.actions.onUpdateAmbientMixerState(next)
                                    }
                                ),
                                in: 0 ... 1,
                                step: 0.02
                            )
                            .tint(roles.sliderActiveTrack)
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 22)
        }
    }

    private func focusStatCard(
        _ title: String,
        value: String,
        primaryInk: Color,
        secondaryInk: Color,
        cardFill: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(secondaryInk)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(primaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(cardFill))
    }

    private func ambientSymbol(_ channel: AmbientSoundChannel) -> String {
        switch channel {
        case .rain: return "cloud.rain.fill"
        case .vinyl: return "opticaldisc.fill"
        case .campfire: return "flame.fill"
        case .ocean: return "water.waves"
        }
    }
}
