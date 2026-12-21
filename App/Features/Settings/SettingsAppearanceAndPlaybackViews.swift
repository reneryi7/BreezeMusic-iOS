import BreezeCore
import BreezeDesignSystem
import BreezeRecommendation
import SwiftUI

// MARK: - 1. 外观与播放样式 (`SettingsAppearanceView`)

/// 外观与播放样式设置页（1:1 复刻 Android `04b_android_settings_appearance.png`）：
/// - 语言 / Language（跟随系统 / 简体中文 / English 实时热切换）；
/// - 主题与色彩（幽邃微蓝 / 水彩浸润 / 跟随系统）；
/// - 播放页视觉样式（封面样式 & 4 款动态背景无边框点选胶囊）；
/// - 封面动态取色与播放页屏幕常亮。
public struct SettingsAppearanceView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        BreezeSettingsPageContainer(
            title: breezeText("外观与播放样式", "Appearance & Player Style", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit,
            backAccessibilityIdentifier: "breeze.settings.subpage.back"
        ) {
            // 1. 语言 / Language (1:1 Android Top Section)
            BreezeSettingsSectionCard(
                title: "语言 / Language",
                symbolName: "globe",
                accentColor: palette.violetAccent
            ) {
                languageOptionRow(
                    mode: .followSystem,
                    title: "跟随系统 / System",
                    subtitle: breezeText(
                        "系统为英文时自动展示极简英文界面",
                        "Automatically follows system language",
                        isEnglish: isEnglish
                    )
                )
                languageOptionRow(
                    mode: .chinese,
                    title: "简体中文",
                    subtitle: nil
                )
                languageOptionRow(
                    mode: .english,
                    title: "English",
                    subtitle: breezeText(
                        "极简英文界面（保留高频项）",
                        "Streamlined English UI",
                        isEnglish: isEnglish
                    )
                )
            }

            // 2. 主题与色彩 (1:1 Android Radio Cards with Swatch)
            BreezeSettingsSectionCard(
                title: breezeText("主题与色彩", "Theme & Palette", isEnglish: isEnglish),
                symbolName: "paintpalette.fill",
                accentColor: palette.violetAccent
            ) {
                ForEach(BreezeThemeMode.allCases) { mode in
                    BreezeSettingsRadioCardRow(
                        title: localizedThemeTitle(mode),
                        subtitle: isEnglish ? nil : mode.subtitle,
                        isSelected: viewModel.themeManager.themeMode == mode,
                        accentColor: mode == .followSystem ? palette.brandPrimary : palette.violetAccent,
                        leading: {
                            themePreviewSwatch(for: mode)
                                .frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    ) {
                        viewModel.themeManager.themeMode = mode
                    }
                }
            }

            // 3. 播放页视觉样式 (1:1 Android Borderless Choice Pills)
            BreezeSettingsSectionCard(
                title: breezeText("播放页视觉样式", "Player Stage Visuals", isEnglish: isEnglish),
                symbolName: "opticaldisc.fill",
                accentColor: palette.violetAccent,
                footerNote: breezeText(
                    "所有动态背景均由 Metal 着色器与原生渐变硬件加速渲染，并遵循系统「减弱动态效果」无障碍设置。",
                    "All dynamic backgrounds are hardware-accelerated with Metal shaders and respect Reduce Motion.",
                    isEnglish: isEnglish
                )
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(breezeText("封面样式", "Cover Style", isEnglish: isEnglish))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)

                    BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(BreezeDesignSystem.CoverStyle.allCases) { style in
                            BreezeBorderlessChoicePill(
                                label: localizedCoverStyleLabel(style),
                                isSelected: viewModel.themeManager.coverStyle == style,
                                accentColor: palette.violetAccent
                            ) {
                                viewModel.themeManager.coverStyle = style
                            }
                        }
                    }
                }

                BreezeSettingsRowDivider()

                VStack(alignment: .leading, spacing: 8) {
                    let isImmersiveCover = viewModel.themeManager.coverStyle == .immersive
                    HStack(spacing: 8) {
                        Text(breezeText("播放页背景效果", "Stage Background", isEnglish: isEnglish))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)

                        Spacer()

                        if isImmersiveCover {
                            Text(breezeText("沉浸渐变已接管", "Immersive Active", isEnglish: isEnglish))
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .foregroundStyle(palette.violetAccent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    palette.violetAccent.opacity(palette.isDark ? 0.18 : 0.12),
                                    in: Capsule()
                                )
                        }
                    }

                    if isImmersiveCover {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.violetAccent)
                                .padding(.top, 1.5)

                            Text(
                                breezeText(
                                    "当前「沉浸渐变」封面自带全屏融色背景；切回「黑胶封面」或「圆角方形」后可自由选择 4 款动态背景。",
                                    "Immersive Fade blends full-screen cover colors automatically. Switch to Vinyl or Square to customize background effects.",
                                    isEnglish: isEnglish
                                )
                            )
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            palette.surfaceVariant.opacity(palette.isDark ? 0.65 : 0.58),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )
                    } else {
                        BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                            ForEach(BreezeDesignSystem.PlayerBackgroundStyle.allCases) { bg in
                                BreezeBorderlessChoicePill(
                                    label: localizedBgStyleLabel(bg),
                                    isSelected: viewModel.themeManager.playerBackgroundStyle == bg,
                                    accentColor: palette.violetAccent
                                ) {
                                    viewModel.themeManager.playerBackgroundStyle = bg
                                }
                            }
                        }
                    }
                }
            }

            // 4. 氛围与屏幕行为
            BreezeSettingsSectionCard(
                title: breezeText("氛围与屏幕行为", "Ambient & Screen", isEnglish: isEnglish),
                symbolName: "sparkles",
                accentColor: palette.violetAccent
            ) {
                BreezeSettingsToggleRow(
                    title: breezeText("封面动态取色", "Dynamic Cover Accent", isEnglish: isEnglish),
                    subtitle: isEnglish ? nil : "基于 OKLab 色彩算法实时提取封面主色，自动校准 WCAG 对比度",
                    isOn: Binding(
                        get: { viewModel.themeManager.dynamicCoverColorEnabled },
                        set: { newValue in
                            BreezeHaptics.selection()
                            viewModel.themeManager.dynamicCoverColorEnabled = newValue
                        }
                    ),
                    accentColor: palette.violetAccent
                )

                BreezeSettingsRowDivider()

                BreezeSettingsToggleRow(
                    title: breezeText("播放页屏幕常亮", "Keep Screen Awake in Player", isEnglish: isEnglish),
                    subtitle: isEnglish ? nil : "停留在沉浸播放页欣赏歌词或桌面摆台时保持屏幕不自动熄灭",
                    isOn: Binding(
                        get: { viewModel.themeManager.keepScreenAwake },
                        set: { newValue in
                            BreezeHaptics.selection()
                            viewModel.themeManager.keepScreenAwake = newValue
                        }
                    ),
                    accentColor: palette.violetAccent
                )
            }
        }
    }

    private func languageOptionRow(
        mode: BreezeAppLanguageMode,
        title: String,
        subtitle: String?
    ) -> some View {
        BreezeSettingsRadioCardRow(
            title: title,
            subtitle: subtitle,
            isSelected: viewModel.languageManager.languageMode == mode,
            accentColor: palette.violetAccent
        ) {
            viewModel.languageManager.languageMode = mode
        }
        .accessibilityIdentifier("breeze.settings.language.\(mode.rawValue.lowercased())")
    }

    private func localizedThemeTitle(_ mode: BreezeThemeMode) -> String {
        guard isEnglish else { return mode.label }
        switch mode {
        case .darkAbyss: return "Abyssal Blue (Dark)"
        case .lightWatercolor: return "Watercolor Wash (Light)"
        case .followSystem: return "Follow System"
        }
    }

    private func localizedCoverStyleLabel(_ style: BreezeDesignSystem.CoverStyle) -> String {
        guard isEnglish else { return style.label }
        switch style {
        case .vinyl: return "Vinyl Disc"
        case .square: return "Rounded Square"
        case .immersive: return "Immersive Fade"
        }
    }

    private func localizedBgStyleLabel(_ style: BreezeDesignSystem.PlayerBackgroundStyle) -> String {
        guard isEnglish else { return style.label }
        switch style {
        case .coverBlur: return "Cover Blur"
        case .fluidAurora: return "Fluid Aurora"
        case .rhythmHalo: return "Rhythm Halo"
        case .nightStardust: return "Night Stardust"
        }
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
        case .lightWatercolor:
            LinearGradient(
                colors: [Color(rgbHex: 0xE7F3FF), Color(rgbHex: 0xBCE3FA)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .followSystem:
            LinearGradient(
                colors: [Color(rgbHex: 0x0F1C35), Color(rgbHex: 0x2B8CFF)],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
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
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let prefs = viewModel.lyricPreferences

        BreezeSettingsPageContainer(
            title: breezeText("歌词显示", "Lyrics Display", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            BreezeSettingsSectionCard(
                title: breezeText("实时排版预览", "Live Typography Preview", isEnglish: isEnglish),
                symbolName: "text.quote",
                accentColor: palette.cyanAccent
            ) {
                lyricLivePreviewCard(prefs)
            }

            BreezeSettingsSectionCard(
                title: breezeText("全屏歌词样式", "Full-Screen Lyric Style", isEnglish: isEnglish),
                symbolName: "textformat.size",
                accentColor: palette.cyanAccent
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(breezeText("歌词字号", "Font Size", isEnglish: isEnglish))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Text("\(Int(prefs.fontSize)) pt")
                            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(palette.cyanAccent)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(prefs.fontSize) },
                            set: { val in
                                let stepped = Float(val.rounded())
                                if stepped != prefs.fontSize {
                                    BreezeHaptics.selection()
                                }
                                viewModel.updateLyricPreferences { $0.fontSize = stepped }
                            }
                        ),
                        in: 16 ... 34,
                        step: 1
                    )
                    .tint(palette.cyanAccent)
                }

                BreezeSettingsRowDivider()

                VStack(alignment: .leading, spacing: 8) {
                    Text(breezeText("对齐方式", "Alignment", isEnglish: isEnglish))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                    BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(LyricAlignment.allCases, id: \.self) { align in
                            BreezeBorderlessChoicePill(
                                label: align.label,
                                isSelected: prefs.alignment == align,
                                accentColor: palette.cyanAccent
                            ) {
                                viewModel.updateLyricPreferences { $0.alignment = align }
                            }
                        }
                    }
                }

                BreezeSettingsRowDivider()

                VStack(alignment: .leading, spacing: 8) {
                    Text(breezeText("高亮配色", "Highlight Theme", isEnglish: isEnglish))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                    BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(LyricHighlightTheme.allCases, id: \.self) { theme in
                            BreezeBorderlessChoicePill(
                                label: theme.label,
                                isSelected: prefs.highlightTheme == theme,
                                accentColor: Color(argbHex: theme.primaryHex)
                            ) {
                                viewModel.updateLyricPreferences { $0.highlightTheme = theme }
                            }
                        }
                    }
                }

                BreezeSettingsRowDivider()

                BreezeSettingsToggleRow(
                    title: breezeText("显示双语译文", "Show Translation", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { prefs.showTranslation },
                        set: { v in viewModel.updateLyricPreferences { $0.showTranslation = v } }
                    ),
                    accentColor: palette.cyanAccent
                )
                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("显示日韩罗马音注音", "Show Phonetics", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { prefs.showPhonetic },
                        set: { v in viewModel.updateLyricPreferences { $0.showPhonetic = v } }
                    ),
                    accentColor: palette.cyanAccent
                )
                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("KRC 逐字流光卡拉 OK", "Word-by-Word Karaoke Sweep", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { prefs.wordByWord },
                        set: { v in viewModel.updateLyricPreferences { $0.wordByWord = v } }
                    ),
                    accentColor: palette.cyanAccent
                )
                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("非当前行阶梯景深柔焦", "Depth-of-Field Lyric Blur", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { prefs.blurEnabled },
                        set: { v in viewModel.updateLyricPreferences { $0.blurEnabled = v } }
                    ),
                    accentColor: palette.cyanAccent
                )
            }

            BreezeSettingsSectionCard(
                title: breezeText("蓝牙耳机 / 音箱歌词偏移校准", "Bluetooth Lyric Delay Sync", isEnglish: isEnglish),
                symbolName: "dot.radiowaves.left.and.right",
                accentColor: palette.cyanAccent,
                footerNote: breezeText(
                    "负值表示歌词提前显示（用于抵消蓝牙音频编码延迟），仅在连接蓝牙设备时自动叠加生效。",
                    "Negative values advance lyrics to offset Bluetooth codec latency when connected.",
                    isEnglish: isEnglish
                )
            ) {
                BreezeSettingsToggleRow(
                    title: breezeText("连接蓝牙耳机 / 音箱时自动补偿偏移", "Auto Bluetooth Offset Compensation", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { prefs.bluetoothOffsetEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updateLyricPreferences { $0.bluetoothOffsetEnabled = v }
                        }
                    ),
                    accentColor: palette.cyanAccent
                )

                if prefs.bluetoothOffsetEnabled {
                    BreezeSettingsRowDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(breezeText("蓝牙偏移量", "Bluetooth Offset", isEnglish: isEnglish))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                            Spacer()
                            Text(formattedOffsetMs(prefs.bluetoothOffsetMs))
                                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(palette.cyanAccent)
                        }

                        Slider(
                            value: Binding(
                                get: { Double(prefs.bluetoothOffsetMs) },
                                set: { v in
                                    let stepped = Int64((v / 50.0).rounded() * 50.0)
                                    if stepped != prefs.bluetoothOffsetMs {
                                        BreezeHaptics.selection()
                                    }
                                    viewModel.updateLyricPreferences { $0.bluetoothOffsetMs = stepped }
                                }
                            ),
                            in: -5000 ... 5000,
                            step: 50
                        )
                        .tint(palette.cyanAccent)

                        BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                            BreezeBorderlessChoicePill(label: "-100ms", isSelected: false, accentColor: palette.cyanAccent) {
                                viewModel.updateLyricPreferences { $0.bluetoothOffsetMs = max(-5000, $0.bluetoothOffsetMs - 100) }
                            }
                            BreezeBorderlessChoicePill(label: breezeText("默认 -200ms", "Default -200ms", isEnglish: isEnglish), isSelected: prefs.bluetoothOffsetMs == -200, accentColor: palette.cyanAccent) {
                                viewModel.updateLyricPreferences { $0.bluetoothOffsetMs = -200 }
                            }
                            BreezeBorderlessChoicePill(label: breezeText("归零", "Reset 0", isEnglish: isEnglish), isSelected: prefs.bluetoothOffsetMs == 0, accentColor: palette.cyanAccent) {
                                viewModel.updateLyricPreferences { $0.bluetoothOffsetMs = 0 }
                            }
                            BreezeBorderlessChoicePill(label: "+100ms", isSelected: false, accentColor: palette.cyanAccent) {
                                viewModel.updateLyricPreferences { $0.bluetoothOffsetMs = min(5000, $0.bluetoothOffsetMs + 100) }
                            }
                        }
                    }
                }
            }

            BreezeSettingsSectionCard(
                title: breezeText("画中画与系统外设歌词", "PiP Floating & AVRCP Lyrics", isEnglish: isEnglish),
                symbolName: "pip.enter",
                accentColor: palette.cyanAccent,
                footerNote: breezeText(
                    "通过 iOS 原生画中画（CVPixelBufferPool 零分配复用）呈现 60fps 悬浮逐字歌词，并同步至蓝牙外设及锁屏媒体中心。",
                    "Renders 60fps word-by-word lyrics in native iOS PiP and syncs with AVRCP / Lock Screen metadata.",
                    isEnglish: isEnglish
                )
            ) {
                BreezeSettingsToggleRow(
                    title: breezeText("启用 PiP 画中画悬浮歌词", "Enable PiP Floating Lyrics", isEnglish: isEnglish),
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
                    ),
                    accentColor: palette.cyanAccent,
                    isDisabled: !viewModel.permissions.pipFloatingLyricEnabled
                )

                if viewModel.pipEngine.preferences.enabled {
                    BreezeSettingsRowDivider()
                    BreezeSettingsToggleRow(
                        title: breezeText("切回桌面自动拉起画中画", "Auto Start PiP on Background", isEnglish: isEnglish),
                        isOn: Binding(
                            get: { viewModel.pipEngine.preferences.autoStartInBackground },
                            set: { v in viewModel.pipEngine.preferences.autoStartInBackground = v }
                        ),
                        accentColor: palette.cyanAccent
                    )

                    BreezeSettingsRowDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(breezeText("画中画行模式", "PiP Line Mode", isEnglish: isEnglish))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                        BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                            ForEach(DesktopLyricLineMode.allCases, id: \.self) { mode in
                                BreezeBorderlessChoicePill(
                                    label: mode.label,
                                    isSelected: viewModel.pipEngine.preferences.lineMode == mode,
                                    accentColor: palette.cyanAccent
                                ) {
                                    viewModel.pipEngine.preferences.lineMode = mode
                                }
                            }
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
                            viewModel.pipEngine.isPictureInPictureActive
                                ? breezeText("关闭画中画窗口", "Close PiP Window", isEnglish: isEnglish)
                                : breezeText("立即预览画中画悬浮歌词", "Preview PiP Floating Lyrics", isEnglish: isEnglish),
                            systemImage: viewModel.pipEngine.isPictureInPictureActive ? "pip.exit" : "pip.enter"
                        )
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.cyanAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(palette.cyanAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
                }

                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("锁屏与蓝牙 AVRCP 实时歌词", "Lock Screen & AVRCP Lyrics", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { viewModel.playbackPreferences.avrcpLockScreenLyricEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.avrcpLockScreenLyricEnabled = v }
                        }
                    ),
                    accentColor: palette.cyanAccent
                )
            }

            BreezeSettingsSectionCard(
                title: breezeText("实验性灵动岛歌词", "Dynamic Island Live Lyrics", isEnglish: isEnglish),
                symbolName: "sparkles.rectangle.stack.fill",
                accentColor: palette.amberAccent
            ) {
                BreezeSettingsToggleRow(
                    title: breezeText("灵动岛 Live Activity 歌词", "Live Activity Lyrics", isEnglish: isEnglish),
                    subtitle: viewModel.liveActivityManager.statusDescription,
                    badgeText: breezeText("实验性", "Beta", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { viewModel.liveActivityManager.isEnabled },
                        set: { enabled in
                            BreezeHaptics.selection()
                            viewModel.liveActivityManager.isEnabled = enabled
                            viewModel.liveActivityManager.refreshSystemAuthorizationStatus()
                        }
                    ),
                    accentColor: palette.amberAccent
                )

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(palette.brandPrimary)
                        .padding(.top, 2)
                    Text("iOS 节流机制说明：为遵循系统 ActivityKit 刷新预算与续航要求，灵动岛歌词严格执行「换句最小 3.5 秒节流」策略，不逐字推流；暂停超过 90 秒将自动优雅收起。如需 60fps 逐字流光请优先使用上方 PiP 画中画歌词。")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                }
                .padding(12)
                .background(palette.surfaceVariant.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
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
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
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

        BreezeSettingsPageContainer(
            title: breezeText("桌面小组件", "Home & Lock Widgets", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            BreezeSettingsSectionCard(
                title: breezeText("实时交互预览（\(selectedSizeFamily.label)）", "Live Preview (\(selectedSizeFamily.gridSpec))", isEnglish: isEnglish),
                symbolName: "square.grid.2x2.fill",
                accentColor: palette.brandPrimary
            ) {
                VStack(spacing: 12) {
                    HStack {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(BreezeWidgetSizeFamily.allCases, id: \.self) { family in
                                    BreezeBorderlessChoicePill(
                                        label: family.gridSpec,
                                        isSelected: selectedSizeFamily == family,
                                        accentColor: palette.brandPrimary
                                    ) {
                                        selectedSizeFamily = family
                                    }
                                }
                            }
                        }

                        Button {
                            BreezeHaptics.lightImpact()
                            previewOnDarkWallpaper.toggle()
                        } label: {
                            Image(systemName: previewOnDarkWallpaper ? "moon.stars.fill" : "sun.max.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(previewOnDarkWallpaper ? palette.amberAccent : palette.brandPrimary)
                                .frame(width: 32, height: 32)
                                .background(palette.surfaceVariant, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("切换模拟壁纸明暗")
                    }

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
            }

            BreezeSettingsSectionCard(
                title: breezeText("5 款精选一键预设", "5 Curated Presets", isEnglish: isEnglish),
                symbolName: "wand.and.stars",
                accentColor: palette.brandPrimary
            ) {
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
                                .frame(width: 136, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(isMatched ? palette.brandPrimary.opacity(0.18) : palette.surfaceVariant.opacity(0.8))
                                )
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                        }
                    }
                }
            }

            BreezeSettingsSectionCard(
                title: breezeText("小组件外观自定义", "Widget Appearance", isEnglish: isEnglish),
                symbolName: "slider.horizontal.3",
                accentColor: palette.brandPrimary
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(breezeText("卡片风格", "Card Style", isEnglish: isEnglish))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                    BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(BreezeWidgetStyle.allCases, id: \.self) { style in
                            BreezeBorderlessChoicePill(
                                label: style.shortLabel,
                                isSelected: cfg.style == style,
                                accentColor: palette.brandPrimary
                            ) {
                                viewModel.updateWidgetConfig { $0.style = style }
                            }
                        }
                    }
                    Text(cfg.style.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                }

                BreezeSettingsRowDivider()

                VStack(alignment: .leading, spacing: 8) {
                    Text(breezeText("配色主题", "Widget Theme", isEnglish: isEnglish))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                    BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(BreezeWidgetThemeMode.allCases, id: \.self) { mode in
                            BreezeBorderlessChoicePill(
                                label: mode.label,
                                isSelected: cfg.themeMode == mode,
                                accentColor: palette.brandPrimary
                            ) {
                                viewModel.updateWidgetConfig { $0.themeMode = mode }
                            }
                        }
                    }
                }

                BreezeSettingsRowDivider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(breezeText("卡片不透明度", "Card Opacity", isEnglish: isEnglish))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Text("\(Int(round(cfg.sanitizedBackgroundAlpha * 100)))%")
                            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(palette.brandPrimary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(cfg.sanitizedBackgroundAlpha) },
                            set: { v in
                                let prevPercent = Int(round(cfg.sanitizedBackgroundAlpha * 100))
                                let nextPercent = Int(round(v * 100))
                                if prevPercent != nextPercent {
                                    BreezeHaptics.selection()
                                }
                                viewModel.updateWidgetConfig { $0.backgroundAlpha = Float(v) }
                            }
                        ),
                        in: Double(BreezeWidgetConfig.minBackgroundAlpha) ... Double(BreezeWidgetConfig.maxBackgroundAlpha),
                        step: 0.02
                    )
                    .tint(palette.brandPrimary)
                }

                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("封面动态取色", "Dynamic Cover Tint", isEnglish: isEnglish),
                    isOn: Binding(get: { cfg.dynamicCoverColor }, set: { v in viewModel.updateWidgetConfig { $0.dynamicCoverColor = v } }),
                    accentColor: palette.brandPrimary
                )
                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("显示同步歌词", "Show Synced Lyrics", isEnglish: isEnglish),
                    isOn: Binding(get: { cfg.showLyric }, set: { v in viewModel.updateWidgetConfig { $0.showLyric = v } }),
                    accentColor: palette.brandPrimary
                )
                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("显示无损 / Hi-Res 音质徽标", "Show Quality Badge", isEnglish: isEnglish),
                    isOn: Binding(get: { cfg.showQualityBadge }, set: { v in viewModel.updateWidgetConfig { $0.showQualityBadge = v } }),
                    accentColor: palette.brandPrimary
                )
                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("显示播放进度条", "Show Progress Bar", isEnglish: isEnglish),
                    isOn: Binding(get: { cfg.showProgressBar }, set: { v in viewModel.updateWidgetConfig { $0.showProgressBar = v } }),
                    accentColor: palette.brandPrimary
                )
            }

            BreezeSettingsSectionCard(
                title: breezeText("iOS 主屏 / 锁屏添加 3 步指南", "How to Add to Home Screen", isEnglish: isEnglish),
                symbolName: "plus.square.on.square",
                accentColor: palette.brandPrimary
            ) {
                guideStepRow(number: 1, title: "长按主屏幕空白区域", detail: "待桌面图标开始抖动后，轻点左上角「+」按钮（iOS 18 点击「编辑 → 添加小组件」）。")
                guideStepRow(number: 2, title: "搜索「微风音乐」", detail: "左右滑动选择 2×2 海报方卡、4×2 杂志宽卡或 4×4 全景歌词台。")
                guideStepRow(number: 3, title: "直接桌面交互控歌", detail: "支持 iOS 17+ 交互式小组件，直接在桌面轻点播放/暂停、切歌或收藏红心，无需打开 App。")
            }
        }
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
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let prefs = viewModel.playbackPreferences

        BreezeSettingsPageContainer(
            title: breezeText("音质与音效", "Audio Quality & DSP", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            BreezeSettingsSectionCard(
                title: breezeText("默认在线播放音质", "Default Streaming Quality", isEnglish: isEnglish),
                symbolName: "hifispeaker.fill",
                accentColor: palette.mintAccent
            ) {
                ForEach(AudioQuality.allCases, id: \.self) { quality in
                    BreezeSettingsRadioCardRow(
                        title: quality.label,
                        subtitle: breezeText("参考码率 ~\(quality.nominalBitrateKbps) kbps · 缺档自动顺延", "~\(quality.nominalBitrateKbps) kbps · Auto fallback", isEnglish: isEnglish),
                        isSelected: prefs.defaultOnlineQuality == quality,
                        accentColor: palette.mintAccent
                    ) {
                        viewModel.updatePlaybackPreferences { $0.defaultOnlineQuality = quality }
                    }
                }
            }

            BreezeSettingsSectionCard(
                title: breezeText("移动网络省流策略", "Cellular Data Saver", isEnglish: isEnglish),
                symbolName: "antenna.radiowaves.left.and.right",
                accentColor: palette.mintAccent,
                footerNote: breezeText(
                    "通过系统 NWPathMonitor 实时感知 Wi-Fi 与蜂窝切换，无损曲目在已命中的磁盘缓存中仍可零流量播放。",
                    "Detects Wi-Fi/Cellular switches via NWPathMonitor; cached lossless tracks play with zero data.",
                    isEnglish: isEnglish
                )
            ) {
                BreezeSettingsToggleRow(
                    title: breezeText("蜂窝移动网络自动省流", "Limit Quality on Cellular", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { prefs.cellularDataSaverEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.cellularDataSaverEnabled = v }
                        }
                    ),
                    accentColor: palette.mintAccent
                )

                if prefs.cellularDataSaverEnabled {
                    BreezeSettingsRowDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(breezeText("蜂窝最高音质上限", "Cellular Max Quality", isEnglish: isEnglish))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                        BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                            ForEach([AudioQuality.standard, .high, .lossless], id: \.self) { q in
                                BreezeBorderlessChoicePill(
                                    label: q.label,
                                    isSelected: prefs.cellularMaxQuality == q,
                                    accentColor: palette.mintAccent
                                ) {
                                    viewModel.updatePlaybackPreferences { $0.cellularMaxQuality = q }
                                }
                            }
                        }
                    }
                }
            }

            BreezeSettingsSectionCard(
                title: breezeText("64-bit 声学调音工作台", "64-bit Mastering DSP Studio", isEnglish: isEnglish),
                symbolName: "slider.vertical.3",
                accentColor: palette.mintAccent
            ) {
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
                            Text(breezeText("打开 64-bit 母带声学工作台", "Open Mastering DSP Workbench", isEnglish: isEnglish))
                                .font(.system(size: 14.5, weight: .bold))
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
                    .padding(12)
                    .background(palette.surfaceVariant.opacity(0.65), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.97))

                BreezeSettingsRowDivider()

                BreezeSettingsToggleRow(
                    title: breezeText("音量响度均衡 (ReplayGain)", "Volume Normalization (ReplayGain)", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { prefs.volumeNormalizationEnabled },
                        set: { v in viewModel.updatePlaybackPreferences { $0.volumeNormalizationEnabled = v } }
                    ),
                    accentColor: palette.mintAccent
                )

                BreezeSettingsRowDivider()

                BreezeSettingsToggleRow(
                    title: breezeText("64-bit 防削波母带限幅", "64-bit Anti-Clipping Limiter", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { prefs.antiClipEnabled },
                        set: { v in viewModel.updatePlaybackPreferences { $0.antiClipEnabled = v } }
                    ),
                    accentColor: palette.mintAccent
                )
            }
        }
    }
}

// MARK: - 5. 播放与外设控制 (`SettingsPlaybackControlView`)

/// 播放行为、Crossfade、音频焦点共存与耳机外设控制设置页。
public struct SettingsPlaybackControlView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let prefs = viewModel.playbackPreferences

        BreezeSettingsPageContainer(
            title: breezeText("播放与外设", "Playback & Peripherals", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            BreezeSettingsSectionCard(
                title: breezeText("播放衔接与探索体验", "Transitions & Playback", isEnglish: isEnglish),
                symbolName: "waveform.path",
                accentColor: palette.coralAccent
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(breezeText("Crossfade 跨曲淡入淡出", "Crossfade Duration", isEnglish: isEnglish))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Text(prefs.crossfadeSeconds == 0 ? breezeText("关闭", "Off", isEnglish: isEnglish) : "\(prefs.crossfadeSeconds) s")
                            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(palette.coralAccent)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(prefs.crossfadeSeconds) },
                            set: { v in
                                let stepped = Int(round(v))
                                if stepped != prefs.crossfadeSeconds {
                                    BreezeHaptics.selection()
                                }
                                viewModel.updatePlaybackPreferences { $0.crossfadeSeconds = stepped }
                            }
                        ),
                        in: 0 ... 12,
                        step: 1
                    )
                    .tint(palette.coralAccent)
                }

                BreezeSettingsRowDivider()

                BreezeSettingsToggleRow(
                    title: breezeText("启动自动恢复上次播放进度", "Resume Playback on Launch", isEnglish: isEnglish),
                    subtitle: isEnglish ? nil : "冷启动时预加载上次播放曲目与磁盘缓存窗口，实现零等待续播",
                    isOn: Binding(
                        get: { prefs.autoResumeOnLaunch },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.autoResumeOnLaunch = v }
                        }
                    ),
                    accentColor: palette.coralAccent
                )

                BreezeSettingsRowDivider()

                BreezeSettingsToggleRow(
                    title: breezeText("高潮速刷模式", "Chorus 30s Preview Mode", isEnglish: isEnglish),
                    subtitle: isEnglish ? nil : "在发现歌单或私人 FM 浏览时直达歌曲副歌高潮片段",
                    isOn: Binding(
                        get: { prefs.climaxPreviewEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.climaxPreviewEnabled = v }
                        }
                    ),
                    accentColor: palette.coralAccent
                )
            }

            BreezeSettingsSectionCard(
                title: breezeText("音频焦点共存模式 (AVAudioSession)", "Audio Focus & Mixing", isEnglish: isEnglish),
                symbolName: "speaker.wave.3.fill",
                accentColor: palette.coralAccent
            ) {
                ForEach(AudioFocusMode.allCases, id: \.self) { mode in
                    BreezeSettingsRadioCardRow(
                        title: mode.label,
                        subtitle: mode.subtitle,
                        badgeText: mode.isExperimentalOnIOS ? breezeText("实验", "Beta", isEnglish: isEnglish) : nil,
                        isSelected: prefs.audioFocusMode == mode,
                        accentColor: palette.coralAccent
                    ) {
                        viewModel.updatePlaybackPreferences { $0.audioFocusMode = mode }
                    }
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
                    .padding(12)
                    .background(palette.surfaceVariant.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }

            BreezeSettingsSectionCard(
                title: breezeText("耳机与外设控制", "Headphones & Remotes", isEnglish: isEnglish),
                symbolName: "headphones",
                accentColor: palette.coralAccent,
                footerNote: breezeText(
                    "蓝牙耳机单双击切歌、AirPods 摘戴检测与控制中心播控由 iOS 系统原生 MPRemoteCommandCenter 统一接管。",
                    "Bluetooth remote controls, AirPods ear detection, and Control Center are handled natively via MPRemoteCommandCenter.",
                    isEnglish: isEnglish
                )
            ) {
                BreezeSettingsToggleRow(
                    title: breezeText("耳机断开或拔出时自动暂停", "Pause on Headphone Disconnect", isEnglish: isEnglish),
                    subtitle: isEnglish ? nil : "监听系统路由变更通知，断开蓝牙或有线耳机瞬间立即暂停防外放",
                    isOn: Binding(
                        get: { prefs.pauseOnHeadphoneUnplug },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.pauseOnHeadphoneUnplug = v }
                        }
                    ),
                    accentColor: palette.coralAccent
                )
            }
        }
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
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel
    @State private var showResetConfirmDialog: Bool = false

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let binding = viewModel.recommendationBinding
        let pref = binding.preference

        BreezeSettingsPageContainer(
            title: breezeText("推荐偏好", "Recommendations", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            // 口味画像概览
            BreezeSettingsSectionCard(
                title: breezeText("端侧口味画像", "On-Device Taste Profile", isEnglish: isEnglish),
                symbolName: "sparkles",
                accentColor: palette.mintAccent
            ) {
                HStack {
                    Text(binding.tasteSummaryText)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                    Spacer(minLength: 8)
                    if let refresh = binding.onRefreshFromCloud {
                        Button {
                            BreezeHaptics.lightImpact()
                            Task { await refresh() }
                        } label: {
                            if binding.isSyncingCloud {
                                ProgressView().controlSize(.small)
                            } else {
                                Label(breezeText("同步云端", "Sync", isEnglish: isEnglish), systemImage: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(palette.mintAccent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(palette.mintAccent.opacity(0.14), in: Capsule())
                            }
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                    }
                }

                HStack(spacing: 10) {
                    tasteMetricChip(label: breezeText("已学歌手", "Artists", isEnglish: isEnglish), value: "\(binding.learnedArtistCount)")
                    tasteMetricChip(label: breezeText("正向完播", "Completed", isEnglish: isEnglish), value: "\(binding.positiveEventCount)")
                    tasteMetricChip(label: breezeText("快速跳过", "Skips", isEnglish: isEnglish), value: "\(binding.quickSkipCount)")
                }

                if let feedback = viewModel.recommendationFeedbackMessage, !feedback.isEmpty {
                    Text(feedback)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.brandPrimary)
                }
            }

            // 推荐模式 & FM 续杯
            BreezeSettingsSectionCard(
                title: breezeText("推荐模式与私人 FM", "Mode & Personal FM", isEnglish: isEnglish),
                symbolName: "slider.horizontal.3",
                accentColor: palette.mintAccent
            ) {
                ForEach(RecommendationMode.allCases, id: \.self) { mode in
                    BreezeSettingsRadioCardRow(
                        title: mode.label,
                        subtitle: mode.shortDesc,
                        isSelected: pref.mode == mode,
                        accentColor: palette.mintAccent
                    ) {
                        viewModel.updateRecommendationMode(mode)
                    }
                }

                BreezeSettingsRowDivider()

                BreezeSettingsToggleRow(
                    title: breezeText("私人 FM 队列末尾自动续杯", "Auto-Refill Personal FM Queue", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { pref.autoRefillEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updateRecommendationAutoRefill(v)
                        }
                    ),
                    accentColor: palette.mintAccent
                )
            }

            // 6 语种权重
            BreezeSettingsSectionCard(
                title: breezeText("音乐语种权重", "Language Weights", isEnglish: isEnglish),
                symbolName: "globe.asia.australia.fill",
                accentColor: palette.mintAccent,
                footerNote: breezeText(
                    "至少保留 1 项未屏蔽的主语种，系统将依据权重动态调节猜你喜欢与每日推荐占比。",
                    "Keep at least 1 unblocked language so recommendation pools stay active.",
                    isEnglish: isEnglish
                )
            ) {
                ForEach(Array(SongLangTag.languageTags.enumerated()), id: \.element) { idx, tag in
                    intensityRow(for: tag, current: pref.intensityFor(tag))
                    if idx < SongLangTag.languageTags.count - 1 {
                        BreezeSettingsRowDivider()
                    }
                }
            }

            // 4 内容形态权重
            BreezeSettingsSectionCard(
                title: breezeText("内容形态过滤与权重", "Content Type Weights", isEnglish: isEnglish),
                symbolName: "line.3.horizontal.decrease.circle.fill",
                accentColor: palette.mintAccent
            ) {
                ForEach(Array(SongLangTag.contentTags.enumerated()), id: \.element) { idx, tag in
                    intensityRow(for: tag, current: pref.intensityFor(tag))
                    if idx < SongLangTag.contentTags.count - 1 {
                        BreezeSettingsRowDivider()
                    }
                }
            }

            // 15 曲风偏好标签
            BreezeSettingsSectionCard(
                title: breezeText("偏好曲风标签（已选 \(pref.enabledStyleIds.count) 项）", "Preferred Genres (\(pref.enabledStyleIds.count))", isEnglish: isEnglish),
                symbolName: "music.quarternote.3",
                accentColor: palette.violetAccent
            ) {
                BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(StylePrefTag.allCases, id: \.self) { tag in
                        BreezeBorderlessChoicePill(
                            label: tag.label,
                            isSelected: pref.enabledStyleIds.contains(tag.id),
                            accentColor: palette.violetAccent
                        ) {
                            viewModel.toggleStyleTag(tag)
                        }
                    }
                }
            }

            // 屏蔽黑名单管理
            BreezeSettingsSectionCard(
                title: breezeText("推荐屏蔽黑名单", "Blocked Songs & Artists", isEnglish: isEnglish),
                symbolName: "hand.raised.slash.fill",
                accentColor: palette.coralAccent
            ) {
                if pref.blacklistedSongs.isEmpty && pref.blacklistedSingers.isEmpty {
                    Text("暂无屏蔽的歌曲或歌手。播放私人 FM 点击「不喜欢」后会自动加入此处管理。")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                } else {
                    ForEach(pref.blacklistedSongs) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                Text("已屏蔽单曲")
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            Button("移出") {
                                BreezeHaptics.lightImpact()
                                viewModel.removeBlacklistedSong(entry)
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.coralAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.coralAccent.opacity(0.14), in: Capsule())
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.92))
                        }
                    }

                    ForEach(pref.blacklistedSingers) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                Text("已屏蔽歌手")
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            Button("移出") {
                                BreezeHaptics.lightImpact()
                                viewModel.removeBlacklistedSinger(entry)
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.coralAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.coralAccent.opacity(0.14), in: Capsule())
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.92))
                        }
                    }
                }
            }

            // 净盘重置口味画像
            BreezeSettingsSectionCard(
                title: breezeText("画像重置", "Reset Profile", isEnglish: isEnglish),
                symbolName: "arrow.counterclockwise.circle.fill",
                accentColor: palette.coralAccent,
                footerNote: "重置将清空端侧 BetaBandit 探索臂、歌手隐式信号与时段偏好缓存，不会影响已收藏歌单与红心歌曲。"
            ) {
                Button {
                    BreezeHaptics.warning()
                    showResetConfirmDialog = true
                } label: {
                    Label(breezeText("净盘重置本地口味画像", "Reset On-Device Taste Profile", isEnglish: isEnglish), systemImage: "arrow.counterclockwise.circle.fill")
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.coralAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(palette.coralAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
            }
        }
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
                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(palette.textPrimary)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(palette.surfaceVariant.opacity(0.8), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func intensityRow(for tag: SongLangTag, current: PreferenceIntensity) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tag.label)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
            BreezeFlowChipLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(PreferenceIntensity.allCases, id: \.self) { level in
                    let pillAccent: Color = (level == .blocked) ? palette.coralAccent : palette.mintAccent
                    BreezeBorderlessChoicePill(
                        label: level.label,
                        isSelected: current == level,
                        accentColor: pillAccent
                    ) {
                        viewModel.updateSongLangWeight(tag: tag, intensity: level)
                    }
                }
            }
        }
    }
}
