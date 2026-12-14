import BreezeCore
import BreezeDesignSystem
import BreezeRecommendation
import SwiftUI

// MARK: - 1. 外观与播放样式 (`SettingsAppearanceView`)

/// 外观与播放样式设置页：
/// - 主题模式（幽邃微蓝 / 水彩浸润 / 跟随系统）；
/// - 播放页封面样式（黑胶 / 圆角方形 / 沉浸渐变）；
/// - 4 款动态背景（封面虚化 / 流体极光 / 律动光晕 / 暗夜星尘）；
/// - 封面动态取色与播放页屏幕常亮。
public struct SettingsAppearanceView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    ForEach(BreezeThemeMode.allCases) { mode in
                        themeModeCard(mode)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("应用主题")
            } footer: {
                Text(viewModel.themeManager.themeMode.subtitle)
            }

            Section {
                ForEach(BreezeDesignSystem.CoverStyle.allCases) { style in
                    coverStyleRow(style)
                }
            } header: {
                Text("播放页封面样式")
            } footer: {
                Text("在全屏播放舞台实时切换精密 S 臂黑胶唱机、2.5D 棱镜方封或无界沉浸渐变。")
            }

            Section {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(BreezeDesignSystem.PlayerBackgroundStyle.allCases) { bg in
                        backgroundStyleCard(bg)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("播放页动态背景（4 款）")
            } footer: {
                Text("所有动态背景均由 Metal 着色器与原生渐变硬件加速渲染，遵循系统「减弱动态效果」无障碍设置。")
            }

            Section("氛围与屏幕行为") {
                Toggle(
                    isOn: Binding(
                        get: { viewModel.themeManager.dynamicCoverColorEnabled },
                        set: { newValue in
                            BreezeHaptics.selection()
                            viewModel.themeManager.dynamicCoverColorEnabled = newValue
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("封面动态取色")
                            .font(.system(size: 15, weight: .medium))
                        Text("基于 OKLab 色彩算法实时提取封面主色，自动校准 WCAG 对比度")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                Toggle(
                    isOn: Binding(
                        get: { viewModel.themeManager.keepScreenAwake },
                        set: { newValue in
                            BreezeHaptics.selection()
                            viewModel.themeManager.keepScreenAwake = newValue
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("播放页屏幕常亮")
                            .font(.system(size: 15, weight: .medium))
                        Text("停留在沉浸播放页欣赏歌词或桌面摆台时保持屏幕不自动熄灭")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("外观与播放样式")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func themeModeCard(_ mode: BreezeThemeMode) -> some View {
        let isSelected = viewModel.themeManager.themeMode == mode
        return Button {
            BreezeHaptics.selection()
            viewModel.themeManager.themeMode = mode
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    themePreviewSwatch(for: mode)
                        .frame(height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    isSelected ? palette.brandPrimary : palette.divider,
                                    lineWidth: isSelected ? 2 : 0.8
                                )
                        )

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white, palette.brandPrimary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .padding(5)
                    }
                }

                Text(mode.label)
                    .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? palette.brandPrimary : palette.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func themePreviewSwatch(for mode: BreezeThemeMode) -> some View {
        switch mode {
        case .darkAbyss:
            LinearGradient(
                colors: [Color(rgbHex: 0x0A0E17), Color(rgbHex: 0x162844)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay(
                Circle()
                    .fill(Color(rgbHex: 0x2B8CFF).opacity(0.65))
                    .frame(width: 18, height: 18)
            )
        case .lightWatercolor:
            LinearGradient(
                colors: [Color(rgbHex: 0xF5F8FC), Color(rgbHex: 0xDCEBFA)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay(
                Circle()
                    .fill(Color(rgbHex: 0x1A73E8).opacity(0.65))
                    .frame(width: 18, height: 18)
            )
        case .followSystem:
            HStack(spacing: 0) {
                Color(rgbHex: 0x121926)
                Color(rgbHex: 0xEEF4FB)
            }
            .overlay(
                Image(systemName: "circle.lefthalf.filled")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.brandPrimary)
            )
        }
    }

    private func coverStyleRow(_ style: BreezeDesignSystem.CoverStyle) -> some View {
        let isSelected = viewModel.themeManager.coverStyle == style
        let symbol: String = switch style {
        case .vinyl: "opticaldisc.fill"
        case .square: "square.fill"
        case .immersive: "rectangle.portrait.inset.filled"
        }

        return Button {
            BreezeHaptics.selection()
            viewModel.themeManager.coverStyle = style
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isSelected ? palette.brandPrimary : palette.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(
                        (isSelected ? palette.brandPrimary : palette.textTertiary).opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(style.label)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text(style.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.brandPrimary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func backgroundStyleCard(_ style: BreezeDesignSystem.PlayerBackgroundStyle) -> some View {
        let isSelected = viewModel.themeManager.playerBackgroundStyle == style
        let gradientColors: [Color] = switch style {
        case .coverBlur:
            [Color(rgbHex: 0x1E3A5F), Color(rgbHex: 0x0F172A)]
        case .fluidAurora:
            [Color(rgbHex: 0x00C4A7), Color(rgbHex: 0x2B8CFF), Color(rgbHex: 0x4C1D95)]
        case .rhythmHalo:
            [Color(rgbHex: 0xFF6B8B), Color(rgbHex: 0x6C5CE7), Color(rgbHex: 0x0A0E17)]
        case .nightStardust:
            [Color(rgbHex: 0x090D16), Color(rgbHex: 0x162447), Color(rgbHex: 0x1F4068)]
        }

        return Button {
            BreezeHaptics.selection()
            viewModel.themeManager.playerBackgroundStyle = style
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    LinearGradient(
                        colors: gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isSelected ? palette.brandPrimary : palette.divider,
                                lineWidth: isSelected ? 2 : 0.7
                            )
                    )

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white, palette.brandPrimary)
                            .padding(6)
                    }
                }

                Text(style.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSelected ? palette.brandPrimary : palette.textPrimary)
                Text(style.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 2. 歌词与悬浮显示 (`SettingsLyricsView`)

/// 歌词显示与悬浮能力设置页：
/// - 全屏字号、双语译文、注音、对齐方式、逐字流光、高亮配色与阶梯景深；
/// - 蓝牙耳机 / 音箱歌词偏移校准；
/// - PiP 画中画悬浮歌词控制与预览；
/// - 锁屏 / 蓝牙 AVRCP 实时歌词；
/// - 实验性灵动岛 Live Activity 歌词（附清晰 3.5s 节流与省电说明）。
public struct SettingsLyricsView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let prefs = viewModel.lyricPreferences

        List {
            Section("实时排版预览") {
                lyricLivePreviewCard(prefs)
                    .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
            }

            Section("全屏歌词样式") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("歌词字号")
                            .font(.system(size: 15, weight: .medium))
                        Spacer()
                        Text("\(Int(prefs.fontSize)) pt")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.brandPrimary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(prefs.fontSize) },
                            set: { val in
                                viewModel.updateLyricPreferences { $0.fontSize = Float(val) }
                            }
                        ),
                        in: 16 ... 34,
                        step: 1
                    )
                }

                Picker(
                    "对齐方式",
                    selection: Binding(
                        get: { prefs.alignment },
                        set: { align in
                            BreezeHaptics.selection()
                            viewModel.updateLyricPreferences { $0.alignment = align }
                        }
                    )
                ) {
                    ForEach(LyricAlignment.allCases, id: \.self) { align in
                        Text(align.label).tag(align)
                    }
                }
                .pickerStyle(.segmented)

                Picker(
                    "高亮配色",
                    selection: Binding(
                        get: { prefs.highlightTheme },
                        set: { theme in
                            BreezeHaptics.selection()
                            viewModel.updateLyricPreferences { $0.highlightTheme = theme }
                        }
                    )
                ) {
                    ForEach(LyricHighlightTheme.allCases, id: \.self) { theme in
                        Text(theme.label).tag(theme)
                    }
                }

                Toggle(
                    "显示双语译文",
                    isOn: Binding(
                        get: { prefs.showTranslation },
                        set: { v in viewModel.updateLyricPreferences { $0.showTranslation = v } }
                    )
                )

                Toggle(
                    "显示日韩罗马音注音",
                    isOn: Binding(
                        get: { prefs.showPhonetic },
                        set: { v in viewModel.updateLyricPreferences { $0.showPhonetic = v } }
                    )
                )

                Toggle(
                    "KRC 逐字流光卡拉 OK",
                    isOn: Binding(
                        get: { prefs.wordByWord },
                        set: { v in viewModel.updateLyricPreferences { $0.wordByWord = v } }
                    )
                )

                Toggle(
                    "非当前行阶梯景深柔焦",
                    isOn: Binding(
                        get: { prefs.blurEnabled },
                        set: { v in viewModel.updateLyricPreferences { $0.blurEnabled = v } }
                    )
                )
            }

            Section {
                Toggle(
                    "连接蓝牙耳机 / 音箱时自动补偿偏移",
                    isOn: Binding(
                        get: { prefs.bluetoothOffsetEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updateLyricPreferences { $0.bluetoothOffsetEnabled = v }
                        }
                    )
                )

                if prefs.bluetoothOffsetEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("蓝牙偏移量")
                                .font(.system(size: 14, weight: .medium))
                            Spacer()
                            Text(formattedOffsetMs(prefs.bluetoothOffsetMs))
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(palette.brandPrimary)
                        }

                        Slider(
                            value: Binding(
                                get: { Double(prefs.bluetoothOffsetMs) },
                                set: { v in
                                    viewModel.updateLyricPreferences { $0.bluetoothOffsetMs = Int64(v) }
                                }
                            ),
                            in: -5000 ... 5000,
                            step: 50
                        )

                        HStack(spacing: 8) {
                            offsetQuickStepButton("-100ms") {
                                viewModel.updateLyricPreferences {
                                    $0.bluetoothOffsetMs = max(-5000, $0.bluetoothOffsetMs - 100)
                                }
                            }
                            offsetQuickStepButton("默认 -200ms") {
                                viewModel.updateLyricPreferences { $0.bluetoothOffsetMs = -200 }
                            }
                            offsetQuickStepButton("归零") {
                                viewModel.updateLyricPreferences { $0.bluetoothOffsetMs = 0 }
                            }
                            offsetQuickStepButton("+100ms") {
                                viewModel.updateLyricPreferences {
                                    $0.bluetoothOffsetMs = min(5000, $0.bluetoothOffsetMs + 100)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("蓝牙耳机 / 音箱歌词偏移校准")
            } footer: {
                Text("负值表示歌词提前显示（用于抵消蓝牙音频编码延迟），仅在连接蓝牙设备时自动叠加生效。")
            }

            Section {
                Toggle(
                    "启用 PiP 画中画悬浮歌词",
                    isOn: Binding(
                        get: { viewModel.pipEngine.preferences.enabled },
                        set: { enabled in
                            BreezeHaptics.selection()
                            if enabled && !viewModel.permissions.pipFloatingLyricEnabled {
                                viewModel.showToast("请先在「权限与隐私中心」开启画中画悬浮歌词能力")
                                return
                            }
                            viewModel.pipEngine.setEnabled(enabled, startImmediatelyIfPlaying: false)
                        }
                    )
                )
                .disabled(!viewModel.permissions.pipFloatingLyricEnabled)

                if viewModel.pipEngine.preferences.enabled {
                    Toggle(
                        "切回桌面自动拉起画中画",
                        isOn: Binding(
                            get: { viewModel.pipEngine.preferences.autoStartInBackground },
                            set: { v in viewModel.pipEngine.preferences.autoStartInBackground = v }
                        )
                    )

                    Picker(
                        "画中画行模式",
                        selection: Binding(
                            get: { viewModel.pipEngine.preferences.lineMode },
                            set: { v in viewModel.pipEngine.preferences.lineMode = v }
                        )
                    ) {
                        ForEach(DesktopLyricLineMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }

                    Button {
                        BreezeHaptics.lightImpact()
                        if viewModel.pipEngine.isPictureInPictureActive {
                            viewModel.pipEngine.stopPictureInPicture()
                        } else {
                            viewModel.pipEngine.startPictureInPicture()
                        }
                    } label: {
                        Label(
                            viewModel.pipEngine.isPictureInPictureActive ? "关闭画中画窗口" : "立即预览画中画悬浮歌词",
                            systemImage: viewModel.pipEngine.isPictureInPictureActive ? "pip.exit" : "pip.enter"
                        )
                    }
                }

                Toggle(
                    "锁屏与蓝牙 AVRCP 实时歌词",
                    isOn: Binding(
                        get: { viewModel.playbackPreferences.avrcpLockScreenLyricEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.avrcpLockScreenLyricEnabled = v }
                        }
                    )
                )
            } header: {
                Text("画中画与系统外设歌词")
            } footer: {
                Text("通过 iOS 原生画中画（CVPixelBufferPool 零分配复用）呈现 60fps 悬浮逐字歌词，并同步至蓝牙外设及锁屏媒体中心。")
            }

            Section {
                Toggle(
                    isOn: Binding(
                        get: { viewModel.liveActivityManager.isEnabled },
                        set: { enabled in
                            BreezeHaptics.selection()
                            viewModel.liveActivityManager.isEnabled = enabled
                            viewModel.liveActivityManager.refreshSystemAuthorizationStatus()
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("灵动岛 Live Activity 歌词")
                                .font(.system(size: 15, weight: .medium))
                            Text("实验性")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(palette.amberAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.amberAccent.opacity(0.16), in: Capsule())
                        }
                        Text(viewModel.liveActivityManager.statusDescription)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(palette.brandPrimary)
                        .padding(.top, 2)
                    Text("iOS 节流机制说明：为遵循系统 ActivityKit 刷新预算与续航要求，灵动岛歌词严格执行「换句最小 3.5 秒节流」策略，不逐字推流；暂停超过 90 秒将自动优雅收起。如需 60fps 逐字流光请优先使用上方 PiP 画中画歌词。")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                }
                .padding(.vertical, 4)
            } header: {
                Text("实验性灵动岛歌词")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("歌词与悬浮显示")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            viewModel.liveActivityManager.refreshSystemAuthorizationStatus()
        }
    }

    private func lyricLivePreviewCard(_ prefs: LyricDisplayPreferences) -> some View {
        let align: HorizontalAlignment = switch prefs.alignment {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
        let textAlign: TextAlignment = switch prefs.alignment {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
        let accentStart = Color(argbHex: prefs.highlightTheme.primaryHex)
        let accentEnd = Color(argbHex: prefs.highlightTheme.secondaryHex)
        let previewFontSize = min(max(CGFloat(prefs.fontSize) * 0.78, 15), 24)

        return VStack(alignment: align, spacing: 6) {
            Text("晚风吹过海岸线")
                .font(.system(size: previewFontSize * 0.76, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .blur(radius: prefs.blurEnabled ? 1.4 : 0)

            VStack(alignment: align, spacing: 3) {
                if prefs.showPhonetic {
                    Text("wǎn fēng qīng fú · yīn lǜ liú guāng")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                }

                Text("此刻旋律在耳畔缓缓流淌")
                    .font(.system(size: previewFontSize, weight: .bold))
                    .foregroundStyle(
                        prefs.wordByWord
                            ? AnyShapeStyle(
                                LinearGradient(
                                    colors: [accentStart, accentEnd],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            : AnyShapeStyle(accentStart)
                    )

                if prefs.showTranslation {
                    Text("Melodies drift gently beside the evening breeze")
                        .font(.system(size: max(12, previewFontSize * CGFloat(prefs.translationScale) * 0.65)))
                        .foregroundStyle(.white.opacity(0.76))
                }
            }

            Text("把喧嚣留给夜色与远方")
                .font(.system(size: previewFontSize * 0.76, weight: .medium))
                .foregroundStyle(.white.opacity(0.42))
                .blur(radius: prefs.blurEnabled ? 1.8 : 0)
        }
        .multilineTextAlignment(textAlign)
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: align, vertical: .center))
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .background(
            LinearGradient(
                colors: [Color(rgbHex: 0x0C1524), Color(rgbHex: 0x162947)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private func offsetQuickStepButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.brandPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(palette.brandPrimary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func formattedOffsetMs(_ ms: Int64) -> String {
        if ms == 0 { return "0 ms" }
        return ms > 0 ? "+\(ms) ms" : "\(ms) ms"
    }
}

// MARK: - 3. 桌面小组件工坊 (`SettingsWidgetStudioView`)

/// 桌面与锁屏小组件工坊：
/// - 5 款精选一键预设 (`BreezeWidgetPreset.allPresets`)；
/// - 液态杂志 / 水彩画廊双风格 + 2×2 / 4×2 / 4×4 / 锁屏小组件实时交互预览；
/// - 所有参数实时同步写入 `BreezeAppGroupBridge` 并刷新 `WidgetCenter`；
/// - 简洁原生 iOS 3 步主屏添加指南。
public struct SettingsWidgetStudioView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.colorScheme) private var systemColorScheme
    @Bindable public var viewModel: SettingsViewModel

    @State private var selectedSizeFamily: BreezeWidgetSizeFamily = .medium4x2
    @State private var previewOnDarkWallpaper: Bool = true
    @State private var demoIsPlaying: Bool = true
    @State private var demoIsFavorite: Bool = true

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let cfg = viewModel.widgetConfig

        List {
            Section {
                VStack(spacing: 12) {
                    // 规格切换与模拟壁纸明暗切换
                    HStack {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(BreezeWidgetSizeFamily.allCases, id: \.self) { family in
                                    let active = selectedSizeFamily == family
                                    Button {
                                        BreezeHaptics.selection()
                                        selectedSizeFamily = family
                                    } label: {
                                        Text(family.gridSpec)
                                            .font(.system(size: 12, weight: active ? .bold : .medium))
                                            .foregroundStyle(active ? .white : palette.textSecondary)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(
                                                Capsule()
                                                    .fill(active ? palette.brandPrimary : palette.surfaceVariant)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Button {
                            BreezeHaptics.lightImpact()
                            previewOnDarkWallpaper.toggle()
                        } label: {
                            Image(systemName: previewOnDarkWallpaper ? "moon.stars.fill" : "sun.max.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(previewOnDarkWallpaper ? palette.amberAccent : palette.brandPrimary)
                                .frame(width: 30, height: 30)
                                .background(palette.surfaceVariant, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("切换模拟壁纸明暗")
                    }

                    // 模拟 iOS 桌面壁纸上的小组件实时预览
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(
                                previewOnDarkWallpaper
                                    ? LinearGradient(
                                        colors: [Color(rgbHex: 0x0B1220), Color(rgbHex: 0x1D2D4E), Color(rgbHex: 0x121C30)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    : LinearGradient(
                                        colors: [Color(rgbHex: 0xDDEEFF), Color(rgbHex: 0xF2E9FF), Color(rgbHex: 0xE2F7F2)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                            )

                        widgetInteractivePreviewCard(config: cfg)
                            .padding(16)
                    }
                    .frame(minHeight: selectedSizeFamily == .large4x4 ? 255 : 185)
                }
                .padding(.vertical, 6)
                .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
            } header: {
                Text("实时交互预览（\(selectedSizeFamily.label)）")
            }

            Section("5 款精选一键预设") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(BreezeWidgetPreset.allPresets) { preset in
                            let isMatched = preset.config == cfg
                            Button {
                                BreezeHaptics.mediumImpact()
                                viewModel.applyWidgetPreset(preset)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(preset.label)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(isMatched ? palette.brandPrimary : palette.textPrimary)
                                        Spacer(minLength: 4)
                                        if isMatched {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 13))
                                                .foregroundStyle(palette.brandPrimary)
                                        }
                                    }
                                    Text(preset.tagline)
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(width: 132, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(isMatched ? palette.brandPrimary.opacity(0.14) : palette.surfaceVariant)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(
                                                    isMatched ? palette.brandPrimary : palette.divider,
                                                    lineWidth: isMatched ? 1.2 : 0.7
                                                )
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("小组件外观自定义") {
                Picker(
                    "卡片风格",
                    selection: Binding(
                        get: { cfg.style },
                        set: { style in
                            BreezeHaptics.selection()
                            viewModel.updateWidgetConfig { $0.style = style }
                        }
                    )
                ) {
                    ForEach(BreezeWidgetStyle.allCases, id: \.self) { style in
                        Text(style.shortLabel).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                Text(cfg.style.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)

                Picker(
                    "配色主题",
                    selection: Binding(
                        get: { cfg.themeMode },
                        set: { mode in
                            BreezeHaptics.selection()
                            viewModel.updateWidgetConfig { $0.themeMode = mode }
                        }
                    )
                ) {
                    ForEach(BreezeWidgetThemeMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("卡片不透明度")
                            .font(.system(size: 15, weight: .medium))
                        Spacer()
                        Text("\(Int(round(cfg.sanitizedBackgroundAlpha * 100)))%")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.brandPrimary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(cfg.sanitizedBackgroundAlpha) },
                            set: { v in viewModel.updateWidgetConfig { $0.backgroundAlpha = Float(v) } }
                        ),
                        in: Double(BreezeWidgetConfig.minBackgroundAlpha) ... Double(BreezeWidgetConfig.maxBackgroundAlpha),
                        step: 0.02
                    )
                }

                Toggle(
                    "封面动态取色",
                    isOn: Binding(
                        get: { cfg.dynamicCoverColor },
                        set: { v in viewModel.updateWidgetConfig { $0.dynamicCoverColor = v } }
                    )
                )

                Toggle(
                    "显示同步歌词",
                    isOn: Binding(
                        get: { cfg.showLyric },
                        set: { v in viewModel.updateWidgetConfig { $0.showLyric = v } }
                    )
                )

                Toggle(
                    "显示无损 / Hi-Res 音质徽标",
                    isOn: Binding(
                        get: { cfg.showQualityBadge },
                        set: { v in viewModel.updateWidgetConfig { $0.showQualityBadge = v } }
                    )
                )

                Toggle(
                    "显示播放进度条",
                    isOn: Binding(
                        get: { cfg.showProgressBar },
                        set: { v in viewModel.updateWidgetConfig { $0.showProgressBar = v } }
                    )
                )
            }

            Section("iOS 主屏 / 锁屏添加 3 步指南") {
                guideStepRow(number: 1, title: "长按主屏幕空白区域", detail: "待桌面图标开始抖动后，轻点左上角「+」按钮（iOS 18 点击「编辑 → 添加小组件」）。")
                guideStepRow(number: 2, title: "搜索「微风音乐」", detail: "左右滑动选择 2×2 海报方卡、4×2 杂志宽卡或 4×4 全景歌词台。")
                guideStepRow(number: 3, title: "直接桌面交互控歌", detail: "支持 iOS 17+ 交互式小组件，直接在桌面轻点播放/暂停、切歌或收藏红心，无需打开 App。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("桌面与锁屏小组件")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            viewModel.reloadWidgetPreviewSnapshot()
        }
    }

    private func resolveWidgetIsDark(_ cfg: BreezeWidgetConfig) -> Bool {
        switch cfg.themeMode {
        case .darkAbyss: return true
        case .lightWatercolor: return false
        case .followSystem: return systemColorScheme == .dark
        case .followApp: return viewModel.themeManager.themeMode.resolveIsDark(systemColorScheme: systemColorScheme)
        }
    }

    @ViewBuilder
    private func widgetInteractivePreviewCard(config: BreezeWidgetConfig) -> some View {
        let isDarkCard = resolveWidgetIsDark(config)
        let snap = viewModel.widgetPreviewSnapshot
        let title = snap.hasActiveSong ? snap.title : "微风拂过海面"
        let artist = snap.hasActiveSong ? snap.artist : "微风音乐 · 无损试听"
        let lyric = snap.currentLyric.isEmpty ? "此刻旋律在耳畔缓缓流淌" : snap.currentLyric
        let badge = snap.qualityBadge.isEmpty ? "Hi-Res" : snap.qualityBadge
        let alpha = Double(config.sanitizedBackgroundAlpha)

        let baseColor: Color = if config.style == .watercolorGallery {
            isDarkCard ? Color(rgbHex: 0x161E2E) : Color(rgbHex: 0xFBF8F3)
        } else {
            isDarkCard ? Color(rgbHex: 0x101A2C) : Color(rgbHex: 0xF2F7FD)
        }
        let accentColor: Color = config.dynamicCoverColor
            ? (snap.coverPrimaryHex.map { Color(argbHex: $0) } ?? Color(rgbHex: 0x2B8CFF))
            : palette.brandPrimary
        let fgPrimary: Color = isDarkCard ? .white : Color(rgbHex: 0x0F172A)
        let fgSecondary: Color = isDarkCard ? .white.opacity(0.70) : Color(rgbHex: 0x475569)

        switch selectedSizeFamily {
        case .lockScreenCircular:
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 68, height: 68)
                    .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1.5))
                VStack(spacing: 2) {
                    Image(systemName: "waveform")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                    Text("识曲")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }

        case .lockScreenRectangular:
            HStack(spacing: 10) {
                Image(systemName: "music.note")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(config.showLyric ? lyric : artist)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: 240)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

        case .small2x2:
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    widgetCoverThumb(size: 48, accent: accentColor, tilted: config.style == .watercolorGallery)
                    Spacer()
                    if config.showQualityBadge {
                        Text(badge)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accentColor.opacity(0.16), in: Capsule())
                    }
                }
                Spacer(minLength: 4)
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(fgPrimary)
                    .lineLimit(1)
                Text(config.showLyric ? lyric : artist)
                    .font(.system(size: 11))
                    .foregroundStyle(fgSecondary)
                    .lineLimit(1)

                HStack {
                    widgetDemoButton(systemName: demoIsFavorite ? "heart.fill" : "heart", tint: demoIsFavorite ? palette.roseAccent : fgSecondary) {
                        demoIsFavorite.toggle()
                    }
                    Spacer()
                    widgetDemoButton(systemName: demoIsPlaying ? "pause.fill" : "play.fill", tint: accentColor) {
                        demoIsPlaying.toggle()
                    }
                }
            }
            .padding(14)
            .frame(width: 158, height: 158)
            .background(widgetCardSurface(base: baseColor, accent: accentColor, alpha: alpha, style: config.style))

        case .medium4x2:
            HStack(spacing: 14) {
                widgetCoverThumb(size: 92, accent: accentColor, tilted: config.style == .watercolorGallery)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(fgPrimary)
                            .lineLimit(1)
                        if config.showQualityBadge {
                            Text(badge)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(accentColor.opacity(0.16), in: Capsule())
                        }
                    }

                    Text(artist)
                        .font(.system(size: 12))
                        .foregroundStyle(fgSecondary)
                        .lineLimit(1)

                    if config.showLyric {
                        Text("“\(lyric)”")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                    }

                    if config.showProgressBar {
                        Capsule()
                            .fill(fgSecondary.opacity(0.2))
                            .frame(height: 3)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(accentColor)
                                    .frame(width: 78, height: 3)
                            }
                    }

                    HStack(spacing: 16) {
                        widgetDemoButton(systemName: "backward.fill", tint: fgPrimary) {}
                        widgetDemoButton(systemName: demoIsPlaying ? "pause.circle.fill" : "play.circle.fill", tint: accentColor, size: 24) {
                            demoIsPlaying.toggle()
                        }
                        widgetDemoButton(systemName: "forward.fill", tint: fgPrimary) {}
                        Spacer()
                        widgetDemoButton(systemName: demoIsFavorite ? "heart.fill" : "heart", tint: demoIsFavorite ? palette.roseAccent : fgSecondary) {
                            demoIsFavorite.toggle()
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(14)
            .frame(maxWidth: 320, minHeight: 146)
            .background(widgetCardSurface(base: baseColor, accent: accentColor, alpha: alpha, style: config.style))

        case .large4x4:
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    widgetCoverThumb(size: 72, accent: accentColor, tilted: config.style == .watercolorGallery)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(fgPrimary)
                            .lineLimit(1)
                        Text(artist)
                            .font(.system(size: 13))
                            .foregroundStyle(fgSecondary)
                            .lineLimit(1)
                        if config.showQualityBadge {
                            Text(badge)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(accentColor.opacity(0.16), in: Capsule())
                        }
                    }
                    Spacer()
                }

                if config.showLyric {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(config.style == .watercolorGallery ? "“\(lyric)”" : lyric)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(fgPrimary)
                            .lineLimit(2)
                        Text("微风拂过耳畔，无损旋律始终相伴")
                            .font(.system(size: 12))
                            .foregroundStyle(fgSecondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 4)
                }

                if config.showProgressBar {
                    Capsule()
                        .fill(fgSecondary.opacity(0.2))
                        .frame(height: 4)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(accentColor)
                                .frame(width: 140, height: 4)
                        }
                }

                HStack(spacing: 22) {
                    widgetDemoButton(systemName: demoIsFavorite ? "heart.fill" : "heart", tint: demoIsFavorite ? palette.roseAccent : fgSecondary) {
                        demoIsFavorite.toggle()
                    }
                    Spacer()
                    widgetDemoButton(systemName: "backward.fill", tint: fgPrimary) {}
                    widgetDemoButton(systemName: demoIsPlaying ? "pause.circle.fill" : "play.circle.fill", tint: accentColor, size: 28) {
                        demoIsPlaying.toggle()
                    }
                    widgetDemoButton(systemName: "forward.fill", tint: fgPrimary) {}
                    Spacer()
                    Image(systemName: "waveform")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accentColor)
                }
            }
            .padding(16)
            .frame(maxWidth: 310)
            .background(widgetCardSurface(base: baseColor, accent: accentColor, alpha: alpha, style: config.style))
        }
    }

    private func widgetCardSurface(
        base: Color,
        accent: Color,
        alpha: Double,
        style: BreezeWidgetStyle
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(base.opacity(alpha))
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            accent.opacity(style == .watercolorGallery ? 0.18 : 0.22),
                            .clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
        }
        .shadow(color: Color.black.opacity(0.22), radius: 12, x: 0, y: 6)
    }

    private func widgetCoverThumb(size: CGFloat, accent: Color, tilted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [accent, palette.cyanAccent],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.36, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
            )
            .rotationEffect(.degrees(tilted ? -4 : 0))
            .shadow(color: accent.opacity(0.32), radius: 6, x: 0, y: 3)
    }

    private func widgetDemoButton(
        systemName: String,
        tint: Color,
        size: CGFloat = 15,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.lightImpact()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
    }

    private func guideStepRow(number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(palette.brandPrimary, in: Circle())
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 4. 音质与声学调音 (`SettingsAudioQualityView`)

/// 音质与声学调音设置页：
/// - 默认在线播放音质、蜂窝移动网络省流策略；
/// - 64-bit Pure LTI 声学调音工作台入口；
/// - 音量均衡与防削波保护。
public struct SettingsAudioQualityView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let prefs = viewModel.playbackPreferences

        List {
            Section {
                ForEach(AudioQuality.allCases, id: \.self) { quality in
                    let isSelected = prefs.defaultOnlineQuality == quality
                    Button {
                        BreezeHaptics.selection()
                        viewModel.updatePlaybackPreferences { $0.defaultOnlineQuality = quality }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(quality.label)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                Text("参考码率 ~\(quality.nominalBitrateKbps) kbps · 缺档自动顺延")
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(palette.brandPrimary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("默认在线播放音质")
            }

            Section {
                Toggle(
                    "蜂窝移动网络自动省流",
                    isOn: Binding(
                        get: { prefs.cellularDataSaverEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.cellularDataSaverEnabled = v }
                        }
                    )
                )

                if prefs.cellularDataSaverEnabled {
                    Picker(
                        "蜂窝最高音质上限",
                        selection: Binding(
                            get: { prefs.cellularMaxQuality },
                            set: { q in
                                BreezeHaptics.selection()
                                viewModel.updatePlaybackPreferences { $0.cellularMaxQuality = q }
                            }
                        )
                    ) {
                        Text(AudioQuality.standard.label).tag(AudioQuality.standard)
                        Text(AudioQuality.high.label).tag(AudioQuality.high)
                        Text(AudioQuality.lossless.label).tag(AudioQuality.lossless)
                    }
                }
            } header: {
                Text("移动网络省流策略")
            } footer: {
                Text("通过系统 NWPathMonitor 实时感知 Wi-Fi 与蜂窝切换，无损曲目在已命中的磁盘缓存中仍可零流量播放。")
            }

            Section("64-bit 声学调音工作台") {
                Button {
                    BreezeHaptics.mediumImpact()
                    if let openStudio = viewModel.onOpenAudioEffectStudio {
                        openStudio()
                    } else {
                        viewModel.showToast("可在播放页直接调起 64-bit 声学调音工作台")
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "slider.vertical.3")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(
                                LinearGradient(
                                    colors: [palette.brandPrimary, palette.cyanAccent],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            Text("打开 64-bit 母带声学工作台")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                            Text("36 款官方预设 · 10 段参量 PEQ · 哈曼参考曲线 · 零失真硬限幅")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.textSecondary)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Toggle(
                    "音量响度均衡 (ReplayGain)",
                    isOn: Binding(
                        get: { prefs.volumeNormalizationEnabled },
                        set: { v in viewModel.updatePlaybackPreferences { $0.volumeNormalizationEnabled = v } }
                    )
                )

                Toggle(
                    "64-bit 防削波母带限幅",
                    isOn: Binding(
                        get: { prefs.antiClipEnabled },
                        set: { v in viewModel.updatePlaybackPreferences { $0.antiClipEnabled = v } }
                    )
                )
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("音质与声学调音")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 5. 播放与外设控制 (`SettingsPlaybackControlView`)

/// 播放行为、Crossfade、音频焦点共存与耳机外设控制设置页。
public struct SettingsPlaybackControlView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let prefs = viewModel.playbackPreferences

        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Crossfade 跨曲淡入淡出")
                            .font(.system(size: 15, weight: .medium))
                        Spacer()
                        Text(prefs.crossfadeSeconds == 0 ? "关闭" : "\(prefs.crossfadeSeconds) 秒")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.brandPrimary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(prefs.crossfadeSeconds) },
                            set: { v in
                                viewModel.updatePlaybackPreferences { $0.crossfadeSeconds = Int(round(v)) }
                            }
                        ),
                        in: 0 ... 12,
                        step: 1
                    )
                }

                Toggle(
                    isOn: Binding(
                        get: { prefs.autoResumeOnLaunch },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.autoResumeOnLaunch = v }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("启动自动恢复上次播放进度")
                            .font(.system(size: 15, weight: .medium))
                        Text("冷启动时预加载上次播放曲目与磁盘缓存窗口，实现零等待续播")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                Toggle(
                    isOn: Binding(
                        get: { prefs.climaxPreviewEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.climaxPreviewEnabled = v }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("高潮速刷模式")
                            .font(.system(size: 15, weight: .medium))
                        Text("在发现歌单或私人 FM 浏览时直达歌曲副歌高潮片段")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                    }
                }
            } header: {
                Text("播放衔接与探索体验")
            }

            Section {
                ForEach(AudioFocusMode.allCases, id: \.self) { mode in
                    let isSelected = prefs.audioFocusMode == mode
                    Button {
                        BreezeHaptics.selection()
                        viewModel.updatePlaybackPreferences { $0.audioFocusMode = mode }
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(mode.label)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.textPrimary)
                                    if mode.isExperimentalOnIOS {
                                        Text("实验")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(palette.amberAccent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(palette.amberAccent.opacity(0.16), in: Capsule())
                                    }
                                }
                                Text(mode.subtitle)
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(palette.brandPrimary)
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if let limitation = prefs.audioFocusMode.iosLimitationNotice {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(palette.amberAccent)
                            .padding(.top, 2)
                        Text(limitation)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("音频焦点共存模式 (AVAudioSession)")
            }

            Section {
                Toggle(
                    isOn: Binding(
                        get: { prefs.pauseOnHeadphoneUnplug },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.pauseOnHeadphoneUnplug = v }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("耳机断开或拔出时自动暂停")
                            .font(.system(size: 15, weight: .medium))
                        Text("监听系统路由变更通知，断开蓝牙或有线耳机瞬间立即暂停防外放")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                    }
                }
            } header: {
                Text("耳机与外设控制")
            } footer: {
                Text("蓝牙耳机单双击切歌、AirPods 摘戴检测与控制中心播控由 iOS 系统原生 MPRemoteCommandCenter 统一接管。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("播放与外设控制")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 6. 推荐偏好设置 (`SettingsRecommendationPreferenceView`)

/// 端云混合推荐偏好与口味画像管理页（低耦合对接 `BreezeRecommendation`）：
/// - 推荐模式（平衡 / 熟悉 / 尝鲜）+ 私人 FM 自动续杯；
/// - 6 语种 + 4 内容形态 4 档强度调节（含官方防呆保护）；
/// - 15 项偏好曲风标签自由勾选；
/// - 黑名单歌曲与歌手管理；
/// - 净盘重置端侧口味画像。
public struct SettingsRecommendationPreferenceView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Bindable public var viewModel: SettingsViewModel
    @State private var showResetConfirmDialog: Bool = false

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let binding = viewModel.recommendationBinding
        let pref = binding.preference

        List {
            // 口味画像概览
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("端侧口味画像", systemImage: "sparkles")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(palette.brandPrimary)
                        Spacer()
                        if let refresh = binding.onRefreshFromCloud {
                            Button {
                                BreezeHaptics.lightImpact()
                                Task { await refresh() }
                            } label: {
                                if binding.isSyncingCloud {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("同步云端", systemImage: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    Text(binding.tasteSummaryText)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)

                    HStack(spacing: 10) {
                        tasteMetricChip(label: "已学歌手", value: "\(binding.learnedArtistCount)")
                        tasteMetricChip(label: "正向完播", value: "\(binding.positiveEventCount)")
                        tasteMetricChip(label: "快速跳过", value: "\(binding.quickSkipCount)")
                    }
                }
                .padding(.vertical, 4)

                if let feedback = viewModel.recommendationFeedbackMessage, !feedback.isEmpty {
                    Text(feedback)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.brandPrimary)
                }
            }

            // 推荐模式 & FM 续杯
            Section("推荐模式与私人 FM") {
                ForEach(RecommendationMode.allCases, id: \.self) { mode in
                    let isSelected = pref.mode == mode
                    Button {
                        BreezeHaptics.selection()
                        viewModel.updateRecommendationMode(mode)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.label)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                Text(mode.shortDesc)
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(palette.brandPrimary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Toggle(
                    "私人 FM 队列末尾自动续杯",
                    isOn: Binding(
                        get: { pref.autoRefillEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updateRecommendationAutoRefill(v)
                        }
                    )
                )
            }

            // 6 语种权重
            Section {
                ForEach(SongLangTag.languageTags, id: \.self) { tag in
                    intensityRow(for: tag, current: pref.intensityFor(tag))
                }
            } header: {
                Text("音乐语种权重")
            } footer: {
                Text("至少保留 1 项未屏蔽的主语种，系统将依据权重动态调节猜你喜欢与每日推荐占比。")
            }

            // 4 内容形态权重
            Section("内容形态过滤与权重") {
                ForEach(SongLangTag.contentTags, id: \.self) { tag in
                    intensityRow(for: tag, current: pref.intensityFor(tag))
                }
            }

            // 15 曲风偏好标签
            Section {
                BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(StylePrefTag.allCases, id: \.self) { tag in
                        let enabled = pref.enabledStyleIds.contains(tag.id)
                        Button {
                            BreezeHaptics.selection()
                            viewModel.toggleStyleTag(tag)
                        } label: {
                            Text(tag.label)
                                .font(.system(size: 13, weight: enabled ? .semibold : .medium))
                                .foregroundStyle(enabled ? .white : palette.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule()
                                        .fill(enabled ? palette.brandPrimary : palette.surfaceVariant)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            } header: {
                Text("偏好曲风标签（已选 \(pref.enabledStyleIds.count) 项）")
            }

            // 屏蔽黑名单管理
            Section("推荐屏蔽黑名单") {
                if pref.blacklistedSongs.isEmpty && pref.blacklistedSingers.isEmpty {
                    Text("暂无屏蔽的歌曲或歌手。播放私人 FM 点击「不喜欢」后会自动加入此处管理。")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                } else {
                    ForEach(pref.blacklistedSongs) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.system(size: 14, weight: .medium))
                                Text("已屏蔽单曲")
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            Button("移出") {
                                BreezeHaptics.lightImpact()
                                viewModel.removeBlacklistedSong(entry)
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .buttonStyle(.borderless)
                        }
                    }

                    ForEach(pref.blacklistedSingers) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.system(size: 14, weight: .medium))
                                Text("已屏蔽歌手")
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            Button("移出") {
                                BreezeHaptics.lightImpact()
                                viewModel.removeBlacklistedSinger(entry)
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }

            // 净盘重置口味画像
            Section {
                Button(role: .destructive) {
                    BreezeHaptics.warning()
                    showResetConfirmDialog = true
                } label: {
                    Label("净盘重置本地口味画像", systemImage: "arrow.counterclockwise.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                }
            } footer: {
                Text("重置将清空端侧 BetaBandit 探索臂、歌手隐式信号与时段偏好缓存，不会影响已收藏歌单与红心歌曲。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("推荐偏好与口味画像")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "确认净盘重置本地口味画像？",
            isPresented: $showResetConfirmDialog,
            titleVisibility: .visible
        ) {
            Button("确认重置口味画像", role: .destructive) {
                BreezeHaptics.mediumImpact()
                viewModel.resetRecommendationTasteProfile()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("重置后将重新依据你接下来的完整聆听与红心行为学习口味，已收藏歌单不受影响。")
        }
    }

    private func tasteMetricChip(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(palette.textPrimary)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(palette.surfaceVariant, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func intensityRow(for tag: SongLangTag, current: PreferenceIntensity) -> some View {
        HStack {
            Text(tag.label)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.textPrimary)
            Spacer(minLength: 10)
            Picker(
                tag.label,
                selection: Binding(
                    get: { current },
                    set: { newIntensity in
                        BreezeHaptics.selection()
                        viewModel.updateSongLangWeight(tag: tag, intensity: newIntensity)
                    }
                )
            ) {
                ForEach(PreferenceIntensity.allCases, id: \.self) { level in
                    Text(level.label).tag(level)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 210)
        }
    }
}
