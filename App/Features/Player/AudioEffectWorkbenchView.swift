import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Foundation
import SwiftUI

// MARK: - AudioEffectWorkbenchView (1:1 Android Official Sound Effects, 513-bin Convolution & 10-Band PEQ Workbench)

/// 64-bit Pure LTI 官方音效中心与声学调音工作台：
/// - 顶部 USB DAC 直连旁路横幅（支持直达控制面板）+ 退出自动清除 A/B 对比旁路；
/// - 一级可左右滑切 3 栏控制台：音效库（5 子栏：精选/内置/社区/耳机/我的）/ 非破坏性声场调音（含 513-bin 卷积浓度、音色冷暖、一键重置与进阶折叠）/ 参量均衡（点击曲线选段、Q 值快捷预设、12 槽命名自制均衡）。
public struct AudioEffectWorkbenchView: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles
    public let onOpenUsbDirectControl: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    @Namespace private var tabCapsuleNamespace

    @State private var selectedMainTab: WorkbenchTab = .library
    @State private var selectedLibrarySubTab: LibrarySubTab = .featured
    @State private var selectedPresetCategory: ViperEffectCategory = .all
    @State private var selectedCommunityTag: String = "全部"
    @State private var selectedBandIndex: Int = 0
    @State private var showAdvancedSoundField: Bool = false
    @State private var showLocalUsbSheet: Bool = false

    // 12 槽命名自制均衡保存/重命名弹窗状态
    @State private var showSaveCustomAlert: Bool = false
    @State private var saveCustomNameDraft: String = ""
    @State private var renamingCustomEffect: SavedCustomSoundEffect?
    @State private var renameCustomNameDraft: String = ""

    private enum WorkbenchTab: Int, CaseIterable, Hashable, Sendable {
        case library = 0
        case spatial = 1
        case eq = 2

        var icon: String {
            switch self {
            case .library: return "waveform"
            case .spatial: return "dot.radiowaves.left.and.right"
            case .eq: return "slider.vertical.3"
            }
        }

        func title(isEnglish: Bool) -> String {
            switch self {
            case .library: return breezeText("音效库", "Library", isEnglish: isEnglish)
            case .spatial: return breezeText("声场调音", "Spatial", isEnglish: isEnglish)
            case .eq: return breezeText("参量均衡", "EQ", isEnglish: isEnglish)
            }
        }
    }

    private enum LibrarySubTab: Int, CaseIterable, Hashable, Sendable {
        case featured = 0
        case builtin = 1
        case community = 2
        case earphone = 3
        case mine = 4

        func title(isEnglish: Bool) -> String {
            switch self {
            case .featured: return breezeText("精选", "Featured", isEnglish: isEnglish)
            case .builtin: return breezeText("内置", "Built-in", isEnglish: isEnglish)
            case .community: return breezeText("社区", "Community", isEnglish: isEnglish)
            case .earphone: return breezeText("耳机", "Earphones", isEnglish: isEnglish)
            case .mine: return breezeText("我的", "Mine", isEnglish: isEnglish)
            }
        }
    }

    private let bassCutoffs: [Int] = [40, 55, 60, 75, 95, 120]
    private let communityTags: [String] = ["全部", "重低音", "环绕", "设备模拟", "人声", "趣味", "其他"]
    private let qFactorPresets: [(label: String, enLabel: String, q: Float)] = [
        ("宽 0.7", "Wide 0.7", 0.70),
        ("标准 1.2", "Std 1.2", 1.20),
        ("精准 2.4", "Fine 2.4", 2.40),
        ("窄带 5.0", "Notch 5.0", 5.00)
    ]
    private let featuredPresets: [EffectPreset] = [
        .viperHiFi, .viper3D, .viperVocal, .viperBass, .viperVinyl, .viperLivehouse
    ]

    public init(
        bindings: PlayerStageBindings,
        roles: CoverColorRoles,
        onOpenUsbDirectControl: (() -> Void)? = nil
    ) {
        self.bindings = bindings
        self.roles = roles
        self.onOpenUsbDirectControl = onOpenUsbDirectControl
    }

    public var body: some View {
        let config = bindings.state.audioEffectConfig
        let usbState = bindings.state.usbDirectState
        let primaryInk = palette.textPrimary
        let secondaryInk = palette.textSecondary
        let accent = palette.brandPrimary
        let cardFill = palette.cardSurface
        let elevatedFill = palette.elevatedCardSurface
        let controlFill = isDark ? Color.white.opacity(0.08) : palette.elevatedCardSurface

        ZStack {
            BreezeStageBackground {
                VStack(spacing: 0) {
                    // 1. 顶栏（当前生效音效名 + A/B 对比 + 主开关 + 关闭）
                    topHeaderBar(
                        config: config,
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk,
                        accent: accent
                    )
                    .padding(.top, 16)
                    .padding(.leading, 20)
                    .padding(.trailing, 14)
                    .padding(.bottom, 8)

                    // 1.5 USB DAC 直连自动旁路提示横幅
                    if usbState.isDirectActive {
                        usbDirectBypassBanner(
                            usbState: usbState,
                            primaryInk: primaryInk
                        )
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                    }

                    // 2. 四维声学进度条总览卡片
                    CompactAcousticSummaryStrip(
                        config: config,
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk,
                        cardFill: cardFill,
                        isDark: isDark,
                        isEnglish: isEnglish
                    )
                    .padding(.horizontal, 16)

                    // 3. 三大声学分区弹性滑动胶囊栏
                    elasticTabBar(
                        secondaryInk: secondaryInk,
                        accent: accent,
                        elevatedFill: elevatedFill
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 6)

                    // 4. 可左右滑切的 3 栏主控制台 (TabView Page Style)
                    TabView(selection: $selectedMainTab) {
                        soundLibraryTab(
                            config: config,
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk,
                            accent: accent,
                            cardFill: cardFill,
                            controlFill: controlFill
                        )
                        .tag(WorkbenchTab.library)

                        spatialTab(
                            config: config,
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk,
                            accent: accent,
                            cardFill: cardFill,
                            controlFill: controlFill
                        )
                        .tag(WorkbenchTab.spatial)

                        parametricEqTab(
                            config: config,
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk,
                            accent: accent,
                            cardFill: cardFill,
                            controlFill: controlFill
                        )
                        .tag(WorkbenchTab.eq)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("breeze.player.audioEffect.sheet")
        .onAppear {
            selectedBandIndex = min(max(config.selectedPeqBandIndex, 0), 9)
            if bindings.state.officialEffectCatalog.communityItems.isEmpty {
                bindings.actions.onLoadOfficialCommunityEffects(3, false)
            }
            if bindings.state.officialEffectCatalog.hotEarphoneEffects.isEmpty
                && bindings.state.officialEffectCatalog.earphoneBrands.isEmpty {
                bindings.actions.onLoadOfficialEarphoneCatalog(false)
            }
        }
        .onDisappear {
            // 退出音效台时自动清除临时 A/B 对比直通态，避免误以为音效失效
            if bindings.state.audioEffectConfig.isAbBypassActive {
                var next = bindings.state.audioEffectConfig
                next.isAbBypassActive = false
                bindings.actions.onUpdateAudioEffectConfig(next)
            }
        }
        .sheet(isPresented: $showLocalUsbSheet) {
            UsbDirectQuickControlSheet(
                usbState: bindings.state.usbDirectState,
                roles: roles,
                onToggleEnabled: bindings.actions.onSetUsbDirectEnabled,
                onRefreshDevices: bindings.actions.onRefreshUsbDirectDevices,
                onToast: bindings.actions.onToast
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
        .alert(
            breezeText("保存自制参量均衡", "Save Custom EQ Preset", isEnglish: isEnglish),
            isPresented: $showSaveCustomAlert
        ) {
            TextField(breezeText("输入方案名称（如：人声清透）", "Preset name", isEnglish: isEnglish), text: $saveCustomNameDraft)
            Button(breezeText("取消", "Cancel", isEnglish: isEnglish), role: .cancel) {}
            Button(breezeText("保存", "Save", isEnglish: isEnglish)) {
                saveNamedCustomEffect(name: saveCustomNameDraft, from: bindings.state.audioEffectConfig)
            }
        } message: {
            Text(breezeText("最多可保存 12 套专属命名 10 段 PEQ 方案，随时在「音效库 → 我的」或参量均衡页调用。", "Save up to 12 named 10-band PEQ profiles.", isEnglish: isEnglish))
        }
        .alert(
            breezeText("重命名自制均衡", "Rename Custom EQ", isEnglish: isEnglish),
            isPresented: Binding(
                get: { renamingCustomEffect != nil },
                set: { if !$0 { renamingCustomEffect = nil } }
            )
        ) {
            TextField(breezeText("输入新名称", "New name", isEnglish: isEnglish), text: $renameCustomNameDraft)
            Button(breezeText("取消", "Cancel", isEnglish: isEnglish), role: .cancel) {
                renamingCustomEffect = nil
            }
            Button(breezeText("确定", "Rename", isEnglish: isEnglish)) {
                if let target = renamingCustomEffect {
                    renameNamedCustomEffect(id: target.id, newName: renameCustomNameDraft, in: bindings.state.audioEffectConfig)
                }
                renamingCustomEffect = nil
            }
        }
    }

    private func usbDirectBypassBanner(
        usbState: UsbDirectAudioState,
        primaryInk: Color
    ) -> some View {
        let mint = Color(rgbHex: 0x00C4A7)
        return Button {
            BreezeHaptics.lightImpact()
            if let onOpenUsbDirectControl {
                onOpenUsbDirectControl()
            } else {
                showLocalUsbSheet = true
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "cable.connector.horizontal")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(mint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(
                        breezeText(
                            "\(usbState.topBarCapsuleText(isEnglish: false)) 生效中 · 软件音效已自动无损旁路",
                            "\(usbState.topBarCapsuleText(isEnglish: true)) Active · Software DSP Bypassed",
                            isEnglish: isEnglish
                        )
                    )
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)
                    Text(
                        breezeText(
                            "点击查看 USB DAC 采样率协商与直连控制面板",
                            "Tap to open USB DAC control panel",
                            isEnglish: isEnglish
                        )
                    )
                    .font(.system(size: 10.5))
                    .foregroundStyle(mint)
                    .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(mint)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(mint.opacity(isDark ? 0.16 : 0.12))
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
    }

    // MARK: - Top Header Bar (Borderless Android Parity)

    private func topHeaderBar(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color
    ) -> some View {
        let subtitleText: String = {
            if bindings.state.usbDirectState.isDirectActive {
                return breezeText("USB 直连旁路中 · 参数将保留", "Bypassed by USB Direct · Settings preserved", isEnglish: isEnglish)
            }
            if config.isEnabled && config.isAbBypassActive {
                return breezeText("A/B 直通对比中 · 原音参考", "A/B Bypass · Direct Reference", isEnglish: isEnglish)
            }
            if config.isEnabled {
                let convBadge = config.isOfficialIrsActive ? " · FFT 卷积" : ""
                let modBadge = config.isSoundFieldModified ? " · 已微调" : ""
                return breezeText(
                    "当前：\(config.activeDisplayName)\(convBadge)\(modBadge)",
                    "Active: \(config.activeDisplayName)\(convBadge)\(modBadge)",
                    isEnglish: isEnglish
                )
            }
            return breezeText("直通模式 · 未开启音效", "Bypass · Direct Output", isEnglish: isEnglish)
        }()

        let subtitleColor: Color = {
            if bindings.state.usbDirectState.isDirectActive {
                return Color(rgbHex: 0x00C4A7)
            }
            if config.isEnabled && config.isAbBypassActive {
                return palette.amberAccent
            }
            return config.isEnabled ? accent : secondaryInk
        }()

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(breezeText("官方音效与声学调音台", "Sound Effects & EQ", isEnglish: isEnglish))
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)

                Text(subtitleText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(subtitleColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                var next = config
                next.isAbBypassActive.toggle()
                BreezeHaptics.selection()
                bindings.actions.onUpdateAudioEffectConfig(next)
            } label: {
                Text(config.isAbBypassActive ? breezeText("原音(B)", "Ref(B)", isEnglish: isEnglish) : "A/B")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(config.isAbBypassActive ? Color.white : accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(config.isAbBypassActive ? accent : accent.opacity(isDark ? 0.18 : 0.12))
                    )
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
            .accessibilityIdentifier("breeze.audioEffect.ab")

            Toggle("", isOn: Binding(
                get: { config.isEnabled },
                set: { enabled in
                    var next = config
                    next.isEnabled = enabled
                    if enabled && next.activeSourceType == .builtinPreset && next.currentPreset == .off {
                        next = next.applying(preset: .viperHiFi)
                    } else if !enabled {
                        next.isAbBypassActive = false
                    }
                    BreezeHaptics.mediumImpact(intensity: 0.72)
                    bindings.actions.onUpdateAudioEffectConfig(next)
                }
            ))
            .labelsHidden()
            .toggleStyle(BreezeCompactToggleStyle(onColor: accent))

            Button {
                BreezeHaptics.selection()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(primaryInk.opacity(0.84))
                    .frame(width: 30, height: 30)
                    .background(
                        Circle().fill(primaryInk.opacity(palette.isDark ? 0.12 : 0.08))
                    )
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
            .accessibilityLabel(breezeText("关闭", "Close", isEnglish: isEnglish))
            .accessibilityIdentifier("breeze.player.sheet.close")
        }
    }

    // MARK: - 3-Tab Elastic Sliding Capsule Bar

    private func elasticTabBar(
        secondaryInk: Color,
        accent: Color,
        elevatedFill: Color
    ) -> some View {
        let motion = BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)

        return HStack(spacing: 6) {
            ForEach(WorkbenchTab.allCases, id: \.self) { tab in
                let isSelected = selectedMainTab == tab
                Button {
                    guard selectedMainTab != tab else { return }
                    BreezeHaptics.selection()
                    withAnimation(motion) {
                        selectedMainTab = tab
                    }
                } label: {
                    ZStack {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(accent)
                                .matchedGeometryEffect(id: "audioEffectWorkbenchTabPill", in: tabCapsuleNamespace)
                        }

                        HStack(spacing: 5) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13.5, weight: isSelected ? .bold : .semibold))
                            Text(tab.title(isEnglish: isEnglish))
                                .font(.system(size: 13, weight: isSelected ? .heavy : .semibold, design: .rounded))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? Color.white : secondaryInk)
                        .scaleEffect(isSelected && !reducedMotion ? 1.03 : 1.0)
                        .padding(.horizontal, 6)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(elevatedFill)
        )
        .animation(motion, value: selectedMainTab)
    }

    // MARK: - Tab 0: Sound Library (5 Sub-Tabs: Featured / Built-in / Community / Earphones / Mine)

    private func soundLibraryTab(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color,
        cardFill: Color,
        controlFill: Color
    ) -> some View {
        let subTabs: [BreezeSlidingCategoryTabItem<LibrarySubTab>] = LibrarySubTab.allCases.map { sub in
            BreezeSlidingCategoryTabItem(
                key: sub,
                label: sub.title(isEnglish: isEnglish),
                accentColor: accent
            )
        }

        return VStack(spacing: 0) {
            BreezeSlidingCategoryTabs(
                tabs: subTabs,
                selectedKey: selectedLibrarySubTab,
                itemSpacing: 18,
                fontSize: 13.5,
                indicatorWidth: 20,
                scrollable: false
            ) { sub in
                BreezeHaptics.selection()
                withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)) {
                    selectedLibrarySubTab = sub
                }
                if sub == .community && bindings.state.officialEffectCatalog.communityItems.isEmpty {
                    bindings.actions.onLoadOfficialCommunityEffects(bindings.state.officialEffectCatalog.communitySort, false)
                } else if sub == .earphone && bindings.state.officialEffectCatalog.hotEarphoneEffects.isEmpty {
                    bindings.actions.onLoadOfficialEarphoneCatalog(false)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 6)

            Group {
                switch selectedLibrarySubTab {
                case .featured:
                    featuredLibrarySubTab(config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: accent, cardFill: cardFill)
                case .builtin:
                    builtinPresetsSubTab(config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: accent, cardFill: cardFill)
                case .community:
                    communityEffectsSubTab(config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: accent, cardFill: cardFill, controlFill: controlFill)
                case .earphone:
                    earphoneEffectsSubTab(config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: accent, cardFill: cardFill, controlFill: controlFill)
                case .mine:
                    myEffectsSubTab(config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: accent, cardFill: cardFill, controlFill: controlFill)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Sub-Tab 0.0: 精选 (Featured)

    private func featuredLibrarySubTab(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color,
        cardFill: Color
    ) -> some View {
        let catalog = bindings.state.officialEffectCatalog
        let gridCols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                // 1. 旗舰内置精选
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionHeader(
                            breezeText("旗舰 64-bit 内置预设", "Flagship 64-bit Built-in Presets", isEnglish: isEnglish),
                            subtitle: breezeText("Pure LTI 零失真母带声学调校", "Pure LTI mastering presets", isEnglish: isEnglish),
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk
                        )
                        Spacer()
                        Button {
                            selectedLibrarySubTab = .builtin
                        } label: {
                            Text(breezeText("全部 36 款", "All 36", isEnglish: isEnglish))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                    }

                    LazyVGrid(columns: gridCols, spacing: 10) {
                        ForEach(featuredPresets) { preset in
                            builtinPresetCard(preset: preset, config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                        }
                    }
                }

                // 2. 官方热门社区卷积精选
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionHeader(
                            breezeText("官方社区热门调音 (513-bin FFT)", "Official Community (513-bin FFT)", isEnglish: isEnglish),
                            subtitle: breezeText("在线下载官方 .irs 脉冲响应与 .vpf 方案", "Official .irs impulse responses & .vpf profiles", isEnglish: isEnglish),
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk
                        )
                        Spacer()
                        Button {
                            selectedLibrarySubTab = .community
                        } label: {
                            Text(breezeText("更多", "More", isEnglish: isEnglish))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                    }

                    if catalog.communityLoading && catalog.communityItems.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    } else if catalog.communityItems.isEmpty {
                        Text(catalog.errorMessage ?? breezeText("暂未拉取到官方社区音效，点击「社区」重试", "Tap Community tab to retry", isEnglish: isEnglish))
                            .font(.system(size: 12))
                            .foregroundStyle(secondaryInk)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(cardFill))
                    } else {
                        VStack(spacing: 8) {
                            ForEach(catalog.communityItems.prefix(4)) { item in
                                officialEffectRowCard(item: item, config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: accent, cardFill: cardFill)
                            }
                        }
                    }
                }

                // 3. 热门耳机专属适配预览
                if !catalog.hotEarphoneEffects.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            sectionHeader(
                                breezeText("热门耳机声学适配", "Popular Earphone Calibrations", isEnglish: isEnglish),
                                subtitle: breezeText("AirPods / Sony / 华为 / 小米等官方型号校准", "Official headphone frequency & IRS calibration", isEnglish: isEnglish),
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk
                            )
                            Spacer()
                            Button {
                                selectedLibrarySubTab = .earphone
                            } label: {
                                Text(breezeText("全部品牌", "Brands", isEnglish: isEnglish))
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(accent)
                            }
                            .buttonStyle(.plain)
                        }

                        VStack(spacing: 8) {
                            ForEach(catalog.hotEarphoneEffects.prefix(3)) { item in
                                officialEffectRowCard(item: item, config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: palette.cyanAccent, cardFill: cardFill)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 26)
        }
    }

    // MARK: Sub-Tab 0.1: 内置 (36 Built-in Viper Presets)

    private func builtinPresetsSubTab(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color,
        cardFill: Color
    ) -> some View {
        let categoryItems: [BreezeSlidingCategoryTabItem<ViperEffectCategory>] = ViperEffectCategory.allCases.map { cat in
            BreezeSlidingCategoryTabItem(
                key: cat,
                label: categoryLabel(cat),
                accentColor: categoryAccent(cat)
            )
        }
        let filteredPresets = EffectPreset.acousticPresets.filter { preset in
            selectedPresetCategory == .all || preset.category == selectedPresetCategory
        }
        let gridCols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

        return VStack(spacing: 0) {
            BreezeSlidingCategoryTabs(
                tabs: categoryItems,
                selectedKey: selectedPresetCategory,
                itemSpacing: 16,
                fontSize: 12.5,
                indicatorWidth: 16,
                scrollable: true
            ) { cat in
                BreezeHaptics.selection()
                withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)) {
                    selectedPresetCategory = cat
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: gridCols, spacing: 10) {
                    ForEach(filteredPresets) { preset in
                        builtinPresetCard(preset: preset, config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
        }
    }

    private func builtinPresetCard(
        preset: EffectPreset,
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        cardFill: Color
    ) -> some View {
        let selected = config.isEnabled && config.activeSourceType == .builtinPreset && config.currentPreset == preset
        let catAccent = categoryAccent(preset.category)

        return Button {
            BreezeHaptics.lightImpact(intensity: 0.72)
            var next = config.applying(preset: preset)
            next.isAbBypassActive = false
            bindings.actions.onUpdateAudioEffectConfig(next)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: presetSymbol(preset))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(catAccent)
                        .frame(width: 32, height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(catAccent.opacity(isDark ? 0.18 : 0.14))
                        )

                    Spacer(minLength: 4)

                    if selected {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .black))
                            Text(breezeText("使用中", "Active", isEnglish: isEnglish))
                                .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                        }
                        .foregroundStyle(Color(rgbHex: 0x0A1018))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(catAccent))
                    } else if let firstTag = preset.acousticTags.first {
                        Text(firstTag)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(catAccent)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(catAccent.opacity(isDark ? 0.14 : 0.10)))
                    }
                }

                Text(preset.label)
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .foregroundStyle(selected ? catAccent : primaryInk)
                    .lineLimit(1)

                Text(preset.desc)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 28, alignment: .topLeading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(selected ? catAccent.opacity(isDark ? 0.22 : 0.14) : cardFill)
            )
            .shadow(color: isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.04), radius: 8, x: 0, y: 2)
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
    }

    // MARK: Sub-Tab 0.2: 社区 (Official Community Sound Effects)

    private func communityEffectsSubTab(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color,
        cardFill: Color,
        controlFill: Color
    ) -> some View {
        let catalog = bindings.state.officialEffectCatalog
        let filteredItems = catalog.communityItems.filter { item in
            selectedCommunityTag == "全部" || item.tagName == selectedCommunityTag
        }

        return VStack(spacing: 8) {
            // 排序 + 分类标签行
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    sortPill(title: breezeText("最热", "Hot", isEnglish: isEnglish), active: catalog.communitySort == 3, accent: accent, controlFill: controlFill, primaryInk: primaryInk) {
                        bindings.actions.onLoadOfficialCommunityEffects(3, false)
                    }
                    sortPill(title: breezeText("最新", "Latest", isEnglish: isEnglish), active: catalog.communitySort == 4, accent: accent, controlFill: controlFill, primaryInk: primaryInk) {
                        bindings.actions.onLoadOfficialCommunityEffects(4, false)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(communityTags, id: \.self) { tag in
                            let selected = selectedCommunityTag == tag
                            Button {
                                BreezeHaptics.selection()
                                selectedCommunityTag = tag
                            } label: {
                                Text(tag)
                                    .font(.system(size: 11.5, weight: selected ? .bold : .medium))
                                    .foregroundStyle(selected ? Color.white : primaryInk)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5.5)
                                    .background(Capsule().fill(selected ? accent : controlFill))
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                        }
                    }
                }
            }
            .padding(.horizontal, 16)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 9) {
                    if catalog.communityLoading && catalog.communityItems.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if filteredItems.isEmpty {
                        VStack(spacing: 8) {
                            Text(catalog.errorMessage ?? breezeText("暂无匹配的官方社区调音", "No community effects found", isEnglish: isEnglish))
                                .font(.system(size: 13))
                                .foregroundStyle(secondaryInk)
                            Button {
                                bindings.actions.onLoadOfficialCommunityEffects(catalog.communitySort, false)
                            } label: {
                                Text(breezeText("重新加载", "Retry", isEnglish: isEnglish))
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(accent.opacity(0.14)))
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    } else {
                        ForEach(filteredItems) { item in
                            officialEffectRowCard(item: item, config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: accent, cardFill: cardFill)
                        }

                        if catalog.hasMoreCommunity {
                            Button {
                                bindings.actions.onLoadOfficialCommunityEffects(catalog.communitySort, true)
                            } label: {
                                HStack(spacing: 6) {
                                    if catalog.communityLoading {
                                        ProgressView().controlSize(.small)
                                    }
                                    Text(breezeText("加载更多官方社区调音", "Load More Community Effects", isEnglish: isEnglish))
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(accent)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(cardFill))
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.97))
                            .disabled(catalog.communityLoading)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 26)
            }
        }
    }

    // MARK: Sub-Tab 0.3: 耳机 (Common Earphone + Hot Earphones + 24 Brands & Models + 5 Reference Curves)

    private func earphoneEffectsSubTab(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color,
        cardFill: Color,
        controlFill: Color
    ) -> some View {
        let catalog = bindings.state.officialEffectCatalog

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                // 1. 通用耳机官方优化
                if let common = catalog.commonEarphoneEffect {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader(
                            breezeText("通用耳机声学优化", "Universal Earphone Calibration", isEnglish: isEnglish),
                            subtitle: breezeText("酷狗声学实验室通用耳机校准", "Official universal earphone tuning", isEnglish: isEnglish),
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk
                        )
                        officialEffectRowCard(item: common, config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: palette.mintAccent, cardFill: cardFill)
                    }
                }

                // 2. 品牌专属型号适配 (24 主流品牌)
                if !catalog.earphoneBrands.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionHeader(
                            breezeText("品牌专属耳机型号库", "Brand Earphone Model Catalog", isEnglish: isEnglish),
                            subtitle: breezeText("点选品牌加载对应型号专属 .irs / .vpf 校准", "Select a brand to load exclusive model tunings", isEnglish: isEnglish),
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk
                        )

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(catalog.earphoneBrands) { brand in
                                    let selected = catalog.selectedEarphoneBrandId == brand.brandId
                                    Button {
                                        BreezeHaptics.selection()
                                        bindings.actions.onSelectOfficialEarphoneBrand(brand)
                                    } label: {
                                        Text("\(brand.brandName) (\(brand.modelCount))")
                                            .font(.system(size: 12, weight: selected ? .bold : .semibold))
                                            .foregroundStyle(selected ? Color.white : primaryInk)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 7)
                                            .background(Capsule().fill(selected ? accent : controlFill))
                                    }
                                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                                }
                            }
                        }

                        if catalog.brandModelsLoading {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                        } else if !catalog.brandModels.isEmpty {
                            VStack(spacing: 8) {
                                ForEach(catalog.brandModels.prefix(24)) { item in
                                    officialEffectRowCard(item: item, config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: accent, cardFill: cardFill)
                                }
                            }
                        }
                    }
                }

                // 3. 热门旗舰耳机适配榜 (classify=6)
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(
                        breezeText("热门官方耳机榜", "Hot Official Earphones", isEnglish: isEnglish),
                        subtitle: breezeText("自动过滤非耳机外设，优先呈现原生 FFT 卷积校准", "Filtered for earphones with native FFT convolution priority", isEnglish: isEnglish),
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk
                    )

                    if catalog.earphoneLoading && catalog.hotEarphoneEffects.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 22)
                    } else if catalog.hotEarphoneEffects.isEmpty {
                        Button {
                            bindings.actions.onLoadOfficialEarphoneCatalog(true)
                        } label: {
                            Text(breezeText("拉取热门耳机校准列表", "Load Hot Earphone Calibrations", isEnglish: isEnglish))
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(cardFill))
                        }
                        .buttonStyle(.plain)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(catalog.hotEarphoneEffects) { item in
                                officialEffectRowCard(item: item, config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: palette.cyanAccent, cardFill: cardFill)
                            }
                        }
                    }
                }

                // 4. 5 大参考耳机目标曲线
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(
                        breezeText("5 大参考耳机目标曲线", "5 Reference Headphone Curves", isEnglish: isEnglish),
                        subtitle: breezeText("自动写入 10 段 PEQ 增益、Q 值与搁架拓扑", "Auto-writes 10-band PEQ gain, Q & shelf topology", isEnglish: isEnglish),
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk
                    )

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(HeadphoneTargetCurve.allCases, id: \.self) { curve in
                                Button {
                                    BreezeHaptics.mediumImpact(intensity: 0.72)
                                    var next = config
                                    next.isEnabled = true
                                    next.isAbBypassActive = false
                                    next.activeSourceType = .builtinPreset
                                    next.activeOfficialEffect = nil
                                    next.activeCustomEffectId = nil
                                    next.currentPreset = .custom
                                    next.tenBandLevels = curve.tenBandMb
                                    next.tenBandQFactors = curve.tenBandQ
                                    next.tenBandFilterTypes = curve.tenBandTypes
                                    next.tenBandCenterHz = AudioEffectConfig.defaultTenBandHz
                                    next.bandLevels = AudioEffectConfig.compressTenToFiveBands(curve.tenBandMb)
                                    bindings.actions.onUpdateAudioEffectConfig(next)
                                    bindings.actions.onToast(
                                        breezeText("已应用「\(curve.label)」参考频响曲线", "Applied \(curve.label) target curve", isEnglish: isEnglish)
                                    )
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Image(systemName: "headphones")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(accent)
                                            Text(curve.label)
                                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                                .foregroundStyle(primaryInk)
                                                .lineLimit(1)
                                        }
                                        Text(curve.subtitle)
                                            .font(.system(size: 11))
                                            .foregroundStyle(secondaryInk)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .frame(width: 180, alignment: .leading)
                                    .padding(12)
                                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 26)
        }
    }

    // MARK: Sub-Tab 0.4: 我的 (Favorites up to 60 + Saved Named Custom EQ up to 12)

    private func myEffectsSubTab(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color,
        cardFill: Color,
        controlFill: Color
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                // 1. 我的自制参量均衡 (最多 12 套)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionHeader(
                            breezeText("自制参量均衡 (\(config.savedCustomEffects.count)/12)", "Saved Custom EQ (\(config.savedCustomEffects.count)/12)", isEnglish: isEnglish),
                            subtitle: breezeText("支持自定义命名、重命名与一键调用", "Named 10-band PEQ profiles", isEnglish: isEnglish),
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk
                        )
                        Spacer()
                        Button {
                            saveCustomNameDraft = "专属均衡 \(config.savedCustomEffects.count + 1)"
                            showSaveCustomAlert = true
                        } label: {
                            Label(breezeText("存当前", "Save", isEnglish: isEnglish), systemImage: "plus")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5.5)
                                .background(Capsule().fill(accent.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                    }

                    if config.savedCustomEffects.isEmpty {
                        Text(breezeText("暂无保存的自制均衡方案，可在「参量均衡」页调校后点击保存。", "No saved custom EQ presets yet.", isEnglish: isEnglish))
                            .font(.system(size: 12))
                            .foregroundStyle(secondaryInk)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill))
                    } else {
                        VStack(spacing: 8) {
                            ForEach(config.savedCustomEffects) { custom in
                                let isActive = config.isEnabled && config.activeSourceType == .customEq && config.activeCustomEffectId == custom.id
                                HStack(spacing: 10) {
                                    Button {
                                        BreezeHaptics.lightImpact()
                                        applyNamedCustomEffect(custom, to: config)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "slider.vertical.3")
                                                .font(.system(size: 14, weight: .bold))
                                                .foregroundStyle(isActive ? Color.white : accent)
                                                .frame(width: 34, height: 34)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                        .fill(isActive ? accent : accent.opacity(0.14))
                                                )
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(custom.name)
                                                    .font(.system(size: 14, weight: .bold))
                                                    .foregroundStyle(isActive ? accent : primaryInk)
                                                Text(String(format: "Preamp %+.1fdB · HPF %dHz", custom.preampGainDb, custom.highPassHz))
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(secondaryInk)
                                            }
                                            Spacer()
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        renameCustomNameDraft = custom.name
                                        renamingCustomEffect = custom
                                    } label: {
                                        Image(systemName: "pencil")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(secondaryInk)
                                            .frame(width: 30, height: 30)
                                            .background(Circle().fill(controlFill))
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        deleteNamedCustomEffect(id: custom.id, from: config)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Color(rgbHex: 0xFF5A6E))
                                            .frame(width: 30, height: 30)
                                            .background(Circle().fill(Color(rgbHex: 0xFF5A6E).opacity(0.12)))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(isActive ? accent.opacity(isDark ? 0.20 : 0.12) : cardFill)
                                )
                            }
                        }
                    }
                }

                // 2. 收藏的官方音效 (最多 60 个)
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(
                        breezeText("收藏的官方音效 (\(config.favoriteOfficialEffects.count)/60)", "Favorite Official Effects (\(config.favoriteOfficialEffects.count)/60)", isEnglish: isEnglish),
                        subtitle: breezeText("一键启用收藏的社区卷积与耳机校准方案", "Your bookmarked official .irs & .vpf effects", isEnglish: isEnglish),
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk
                    )

                    if config.favoriteOfficialEffects.isEmpty {
                        Text(breezeText("在「社区」或「耳机」中点击心形图标即可收藏常用官方音效。", "Tap the heart icon on any official effect to bookmark it.", isEnglish: isEnglish))
                            .font(.system(size: 12))
                            .foregroundStyle(secondaryInk)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill))
                    } else {
                        VStack(spacing: 8) {
                            ForEach(config.favoriteOfficialEffects) { item in
                                officialEffectRowCard(item: item, config: config, primaryInk: primaryInk, secondaryInk: secondaryInk, accent: accent, cardFill: cardFill)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 26)
        }
    }

    private func officialEffectRowCard(
        item: OfficialSoundEffectItem,
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color,
        cardFill: Color
    ) -> some View {
        let isActive = config.isEnabled
            && config.activeSourceType == .officialOnline
            && config.activeOfficialEffect?.effectId == item.effectId
        let isApplying = bindings.state.officialEffectCatalog.applyingEffectId == item.effectId
        let isFav = config.favoriteOfficialEffects.contains(where: { $0.effectId == item.effectId })

        return HStack(spacing: 10) {
            Button {
                BreezeHaptics.lightImpact(intensity: 0.75)
                bindings.actions.onApplyOfficialSoundEffect(item)
            } label: {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(accent.opacity(isDark ? 0.20 : 0.14))
                            .frame(width: 40, height: 40)
                        if isApplying {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: item.supportsIrsConvolution ? "waveform.badge.magnifyingglass" : "headphones")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(accent)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.name)
                                .font(.system(size: 14, weight: .heavy, design: .rounded))
                                .foregroundStyle(isActive ? accent : primaryInk)
                                .lineLimit(1)

                            Text(item.supportsIrsConvolution ? "FFT 卷积" : "VPF 校准")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(item.supportsIrsConvolution ? palette.mintAccent : accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill((item.supportsIrsConvolution ? palette.mintAccent : accent).opacity(isDark ? 0.18 : 0.12))
                                )

                            if isActive {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(accent)
                            }
                        }

                        Text(item.description)
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)

                        Text("\(item.authorName) · \(item.usageText)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(secondaryInk.opacity(0.8))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isApplying)

            Button {
                BreezeHaptics.selection()
                bindings.actions.onToggleFavoriteOfficialEffect(item)
            } label: {
                Image(systemName: isFav ? "heart.fill" : "heart")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isFav ? Color(rgbHex: 0xFF5A6E) : secondaryInk)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(isActive ? accent.opacity(isDark ? 0.20 : 0.13) : cardFill)
        )
    }

    private func sortPill(
        title: String,
        active: Bool,
        accent: Color,
        controlFill: Color,
        primaryInk: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(active ? Color.white : primaryInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(Capsule().fill(active ? accent : controlFill))
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
    }

    // MARK: - Tab 1: Non-Destructive Spatial & Acoustic Field Tuning

    private func spatialTab(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color,
        cardFill: Color,
        controlFill: Color
    ) -> some View {
        let toneBalance = Double(config.trebleAirStrength - config.analogWarmthStrength) / 10.0

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // 0. 非破坏性声场基准状态卡（保留当前预设/官方音效，一键重置声场微调）
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(breezeText("非破坏性声场叠加", "Non-Destructive Soundfield", isEnglish: isEnglish))
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(primaryInk)
                            if config.isSoundFieldModified {
                                Text(breezeText("已微调", "Modified", isEnglish: isEnglish))
                                    .font(.system(size: 9.5, weight: .heavy))
                                    .foregroundStyle(palette.amberAccent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(palette.amberAccent.opacity(0.16)))
                            }
                        }
                        Text(
                            breezeText(
                                "基底方案：\(config.activeDisplayName)（拖动滑块不覆盖原预设）",
                                "Baseline: \(config.activeDisplayName) (sliders preserve active preset)",
                                isEnglish: isEnglish
                            )
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Button {
                        BreezeHaptics.mediumImpact(intensity: 0.65)
                        bindings.actions.onUpdateAudioEffectConfig(config.resettingSoundFieldToBaseline())
                        bindings.actions.onToast(breezeText("已重置声场参数至当前方案基准", "Soundfield reset to baseline", isEnglish: isEnglish))
                    } label: {
                        Text(breezeText("重置基准", "Reset", isEnglish: isEnglish))
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(accent.opacity(isDark ? 0.18 : 0.12)))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                }
                .padding(13)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill))

                // 0.5 官方 513-bin 立体声卷积浓度滑块（仅当 .irs 卷积生效时展示）
                if config.isOfficialIrsActive {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionHeader(
                            breezeText("513-bin 立体声卷积浓度", "513-bin Stereo Convolution Wet Mix", isEnglish: isEnglish),
                            subtitle: breezeText("精确相位对齐干湿比例，零梳状滤波失真", "Phase-aligned dry/wet mix with zero comb filtering", isEnglish: isEnglish),
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk
                        )
                        permilleSlider(
                            breezeText("卷积湿声浓度 (IRS Wet)", "IRS Wet Mix", isEnglish: isEnglish),
                            value: config.irsWetMix,
                            primaryInk: primaryInk,
                            accent: palette.mintAccent
                        ) { v in
                            updateSoundFieldNonDestructive(config) { $0.irsWetMix = v }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
                }

                // 1. 核心声场四维主控（超重低音 / 3D 宽度 / 人声通透 / 音色冷暖）
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader(
                        breezeText("核心声场与音色冷暖", "Core Soundfield & Tone Balance", isEnglish: isEnglish),
                        subtitle: breezeText("实时 64-bit 零爆音平滑过渡，不篡改当前预设身份", "Click-free 64-bit live sculpting", isEnglish: isEnglish),
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk
                    )

                    permilleSlider(breezeText("超重低音下潜", "Bass Boost", isEnglish: isEnglish), value: config.bassBoostStrength, primaryInk: primaryInk, accent: accent) { v in
                        updateSoundFieldNonDestructive(config) { $0.bassBoostStrength = v }
                    }
                    permilleSlider(breezeText("3D 声场宽度", "3D Stage Width", isEnglish: isEnglish), value: config.virtualizerStrength, primaryInk: primaryInk, accent: accent) { v in
                        updateSoundFieldNonDestructive(config) { $0.virtualizerStrength = v }
                    }
                    permilleSlider(breezeText("人声通透度", "Vocal Clarity", isEnglish: isEnglish), value: config.vocalClarityStrength, primaryInk: primaryInk, accent: accent) { v in
                        updateSoundFieldNonDestructive(config) { $0.vocalClarityStrength = v }
                    }

                    // 音色冷暖直观双极滑块（温暖 ↔ 中性 ↔ 清亮）
                    VStack(spacing: 4) {
                        HStack {
                            Text(breezeText("音色冷暖平衡", "Tone Warmth / Air", isEnglish: isEnglish))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            Text(formatToneBalance(toneBalance))
                                .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(toneBalance < -5 ? palette.amberAccent : (toneBalance > 5 ? palette.cyanAccent : accent))
                        }
                        Slider(
                            value: Binding(
                                get: { min(max(toneBalance, -100.0), 100.0) },
                                set: { val in
                                    let snapped = abs(val) < 5.0 ? 0.0 : val
                                    updateSoundFieldNonDestructive(config) { next in
                                        if snapped < 0 {
                                            next.analogWarmthStrength = Int((abs(snapped) * 10.0).rounded())
                                            next.trebleAirStrength = 0
                                        } else if snapped > 0 {
                                            next.trebleAirStrength = Int((snapped * 10.0).rounded())
                                            next.analogWarmthStrength = 0
                                        } else {
                                            next.analogWarmthStrength = 0
                                            next.trebleAirStrength = 0
                                        }
                                    }
                                }
                            ),
                            in: -100.0 ... 100.0,
                            step: 2.0
                        )
                        .tint(toneBalance < 0 ? palette.amberAccent : accent)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 2. Schroeder 立体声混响空间
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader(
                        breezeText("Schroeder 混响空间", "Schroeder Reverb", isEnglish: isEnglish),
                        subtitle: breezeText("全通扩散与立体声梳状滤波反射", "All-pass diffusion & stereo comb reflections", isEnglish: isEnglish),
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk
                    )

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(ReverbMode.allCases, id: \.self) { mode in
                                let selected = config.reverbMode == mode
                                Button {
                                    BreezeHaptics.selection()
                                    updateSoundFieldNonDestructive(config) { $0.reverbMode = mode }
                                } label: {
                                    Text(mode.label)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(selected ? Color.white : primaryInk)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .background(Capsule().fill(selected ? accent : controlFill))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                            }
                        }
                    }

                    if config.reverbMode != .none {
                        permilleSlider(breezeText("混响湿声比例", "Reverb Wet Mix", isEnglish: isEnglish), value: config.reverbWetMix, primaryInk: primaryInk, accent: accent) { v in
                            updateSoundFieldNonDestructive(config) { $0.reverbWetMix = v }
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 3. 进阶精调折叠区（减少视觉压迫，按需展开全部专业声学推子）
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        BreezeHaptics.selection()
                        withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)) {
                            showAdvancedSoundField.toggle()
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(breezeText("进阶母带精调（低频分频 / 齿音 / 交叉馈送 / 响度保护）", "Advanced Mastering Controls", isEnglish: isEnglish))
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(primaryInk)
                                Text(breezeText("展开调节瞬态、Bauer 交叉馈送、360° 环绕、6.2kHz 齿音与响度保护", "Transient, crossfeed, 360° rotation, de-esser & loudness", isEnglish: isEnglish))
                                    .font(.system(size: 11))
                                    .foregroundStyle(secondaryInk)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: showAdvancedSoundField ? "chevron.up" : "chevron.down")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showAdvancedSoundField {
                        Divider().opacity(0.25)

                        permilleSlider(breezeText("低频弹性冲击", "Bass Punch", isEnglish: isEnglish), value: config.bassPunchStrength, primaryInk: primaryInk, accent: accent) { v in
                            updateSoundFieldNonDestructive(config) { $0.bassPunchStrength = v }
                        }
                        permilleSlider(breezeText("鼓点瞬态锐度", "Transient Attack", isEnglish: isEnglish), value: config.transientAttackStrength, primaryInk: primaryInk, accent: accent) { v in
                            updateSoundFieldNonDestructive(config) { $0.transientAttackStrength = v }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(breezeText("低频分频拐点 (\(config.bassCutoffHz) Hz)", "Bass Cutoff (\(config.bassCutoffHz) Hz)", isEnglish: isEnglish))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(secondaryInk)
                            HStack(spacing: 6) {
                                ForEach(bassCutoffs, id: \.self) { hz in
                                    let selected = config.bassCutoffHz == hz
                                    Button {
                                        BreezeHaptics.selection()
                                        updateSoundFieldNonDestructive(config) { $0.bassCutoffHz = hz }
                                    } label: {
                                        Text("\(hz)")
                                            .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(selected ? Color.white : primaryInk)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 7)
                                            .background(Capsule().fill(selected ? accent : controlFill))
                                    }
                                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                                }
                            }
                        }

                        permilleSlider(breezeText("舞台空间纵深", "Stage Depth", isEnglish: isEnglish), value: config.soundstageDepthStrength, primaryInk: primaryInk, accent: accent) { v in
                            updateSoundFieldNonDestructive(config) { $0.soundstageDepthStrength = v }
                        }
                        permilleSlider(breezeText("Bauer 交叉馈送", "Bauer Crossfeed", isEnglish: isEnglish), value: config.crossfeedStrength, primaryInk: primaryInk, accent: accent) { v in
                            updateSoundFieldNonDestructive(config) { $0.crossfeedStrength = v }
                        }
                        intSliderRow(breezeText("360° 动态环绕速度", "360° Rotation Speed", isEnglish: isEnglish), value: config.surroundRotationSpeed, range: 0 ... 100, unit: "%", primaryInk: primaryInk, accent: accent) { v in
                            updateSoundFieldNonDestructive(config) { $0.surroundRotationSpeed = v }
                        }
                        permilleSlider(breezeText("6.2kHz 齿音消除 (De-Esser)", "6.2kHz De-Esser", isEnglish: isEnglish), value: config.deEsserStrength, primaryInk: primaryInk, accent: accent) { v in
                            updateSoundFieldNonDestructive(config) { $0.deEsserStrength = v }
                        }
                        permilleSlider(breezeText("12kHz+ 空气感激励", "12kHz+ Treble Air", isEnglish: isEnglish), value: config.trebleAirStrength, primaryInk: primaryInk, accent: accent) { v in
                            updateSoundFieldNonDestructive(config) { $0.trebleAirStrength = v }
                        }
                        permilleSlider(breezeText("黑胶 / 胆机温暖度", "Vinyl / Tube Warmth", isEnglish: isEnglish), value: config.analogWarmthStrength, primaryInk: primaryInk, accent: accent) { v in
                            updateSoundFieldNonDestructive(config) { $0.analogWarmthStrength = v }
                        }
                        intSliderRow(breezeText("响度激励", "Loudness Gain", isEnglish: isEnglish), value: config.loudnessGainMb / 100, range: 0 ... 15, unit: "dB", primaryInk: primaryInk, accent: accent) { db in
                            updateSoundFieldNonDestructive(config) { $0.loudnessGainMb = db * 100 }
                        }

                        if config.reverbMode != .none {
                            intSliderRow(breezeText("混响预延迟 (Pre-Delay)", "Pre-Delay", isEnglish: isEnglish), value: config.reverbPreDelayMs, range: 0 ... 80, unit: "ms", primaryInk: primaryInk, accent: accent) { v in
                                updateSoundFieldNonDestructive(config) { $0.reverbPreDelayMs = v }
                            }
                            intSliderRow(breezeText("混响高频阻尼 (Damping)", "HF Damping", isEnglish: isEnglish), value: config.reverbDamping, range: 50 ... 900, unit: "‰", primaryInk: primaryInk, accent: accent) { v in
                                updateSoundFieldNonDestructive(config) { $0.reverbDamping = v }
                            }
                        }

                        Divider().opacity(0.25)

                        effectToggleRow(
                            breezeText("自动音量均衡 (ReplayGain)", "ReplayGain Normalization", isEnglish: isEnglish),
                            subtitle: breezeText("平衡不同专辑间的响度跳变", "Smooth loudness transitions across albums", isEnglish: isEnglish),
                            isOn: config.volumeNormalizationEnabled,
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk,
                            accent: accent
                        ) { on in
                            var next = config
                            next.volumeNormalizationEnabled = on
                            bindings.actions.onUpdateAudioEffectConfig(next)
                        }
                        effectToggleRow(
                            breezeText("夜间等响度补偿", "Equal-Loudness Compensation", isEnglish: isEnglish),
                            subtitle: breezeText("小音量聆听时柔润补足人耳敏感高低频", "Gentle bass/treble contour at low volumes", isEnglish: isEnglish),
                            isOn: config.equalLoudnessCompensation,
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk,
                            accent: accent
                        ) { on in
                            var next = config
                            next.equalLoudnessCompensation = on
                            bindings.actions.onUpdateAudioEffectConfig(next)
                        }
                        effectToggleRow(
                            breezeText("真峰值防削波限幅保护", "True-Peak Anti-Clipping", isEnglish: isEnglish),
                            subtitle: breezeText("母带级软削波保护，杜绝大增益爆音失真", "Mastering soft-limiter prevents distortion", isEnglish: isEnglish),
                            isOn: config.antiClippingEnabled,
                            primaryInk: primaryInk,
                            secondaryInk: secondaryInk,
                            accent: accent
                        ) { on in
                            var next = config
                            next.antiClippingEnabled = on
                            bindings.actions.onUpdateAudioEffectConfig(next)
                        }

                        VStack(spacing: 4) {
                            HStack {
                                Text(breezeText("左右声道平衡", "Channel Balance", isEnglish: isEnglish))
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
                                        .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(accent)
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
                            .tint(accent)
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 26)
        }
    }

    // MARK: - Tab 2: 10-Band Full Parametric Equalizer (Interactive Curve + Q Presets + 12 Named Custom Slots)

    private func parametricEqTab(
        config: AudioEffectConfig,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color,
        cardFill: Color,
        controlFill: Color
    ) -> some View {
        let bandIdx = min(max(selectedBandIndex, 0), 9)
        let currentGainDb = Double(config.tenBandLevels.indices.contains(bandIdx) ? config.tenBandLevels[bandIdx] : 0) / 100.0
        let currentHz = Double(config.tenBandCenterHz.indices.contains(bandIdx) ? config.tenBandCenterHz[bandIdx] : AudioEffectConfig.defaultTenBandHz[bandIdx])
        let currentQ = Double(config.tenBandQFactors.indices.contains(bandIdx) ? config.tenBandQFactors[bandIdx] : 1.2)
        let currentType = config.tenBandFilterTypes.indices.contains(bandIdx) ? config.tenBandFilterTypes[bandIdx] : .peak

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // 1. 可直接点选频段的实时 20Hz–20kHz 合成频响曲线画布
                PeqFrequencyResponseCanvas(
                    config: config,
                    selectedBandIndex: bandIdx,
                    accentColor: accent,
                    primaryInk: primaryInk,
                    isDark: isDark,
                    onSelectBand: { idx in
                        guard idx != selectedBandIndex else { return }
                        BreezeHaptics.selection()
                        selectedBandIndex = idx
                        var next = config
                        next.selectedPeqBandIndex = idx
                        bindings.actions.onUpdateAudioEffectConfig(next)
                    }
                )
                .frame(height: 176)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 2. 12 槽命名自制均衡快捷条 + 保存新方案 + 归零
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            BreezeHaptics.selection()
                            saveCustomNameDraft = "自制均衡 \(config.savedCustomEffects.count + 1)"
                            showSaveCustomAlert = true
                        } label: {
                            Label(
                                breezeText("保存命名方案 (\(config.savedCustomEffects.count)/12)", "Save Named (\(config.savedCustomEffects.count)/12)", isEnglish: isEnglish),
                                systemImage: "square.and.arrow.down"
                            )
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8.5)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(isDark ? 0.18 : 0.12)))
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle())

                        Button {
                            BreezeHaptics.selection()
                            updateCustomEq(config) { next in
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
                            Text(breezeText("归零平直", "Flat", isEnglish: isEnglish))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(primaryInk)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8.5)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle())
                    }

                    if !config.savedCustomEffects.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(config.savedCustomEffects) { custom in
                                    let isActive = config.activeSourceType == .customEq && config.activeCustomEffectId == custom.id
                                    Button {
                                        BreezeHaptics.lightImpact(intensity: 0.7)
                                        applyNamedCustomEffect(custom, to: config)
                                    } label: {
                                        Text(custom.name)
                                            .font(.system(size: 11.5, weight: .bold))
                                            .foregroundStyle(isActive ? Color.white : primaryInk)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 6.5)
                                            .background(Capsule().fill(isActive ? accent : cardFill))
                                    }
                                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                                }
                            }
                        }
                    }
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
                            accentColor: accent,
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
                                updateCustomEq(config) { next in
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

                // 4. 当前选中频段全参量精密编辑器（增益 ±0.1dB / 中心频率 / Q 值 + 快捷预设 / 5 拓扑）
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(breezeText("频段 B\(bandIdx + 1) · \(formatHz(Float(currentHz)))", "Band B\(bandIdx + 1) · \(formatHz(Float(currentHz)))", isEnglish: isEnglish))
                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                            Text(currentType.desc)
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryInk)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            stepNudgeButton("-0.1", accent: accent) {
                                nudgeBandGain(config: config, bandIndex: bandIdx, deltaMb: -10)
                            }
                            Text(String(format: "%+.1f dB", currentGainDb))
                                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(accent)
                                .frame(minWidth: 64)
                            stepNudgeButton("+0.1", accent: accent) {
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
                                    updateCustomEq(config) { next in
                                        var types = next.tenBandFilterTypes.count == 10 ? next.tenBandFilterTypes : AudioEffectConfig.defaultTenBandTypes
                                        types[bandIdx] = fType
                                        next.tenBandFilterTypes = types
                                    }
                                } label: {
                                    Text("\(fType.shortTag) · \(fType.label.components(separatedBy: " ").first ?? fType.shortTag)")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(selected ? Color.white : primaryInk)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(selected ? accent : controlFill))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                            }
                        }
                    }

                    // 中心频率对数滑块 (20Hz .. 20kHz)
                    VStack(spacing: 3) {
                        HStack {
                            Text(breezeText("中心频率", "Center Frequency", isEnglish: isEnglish))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(secondaryInk)
                            Spacer()
                            Text(formatHz(Float(currentHz)))
                                .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(accent)
                        }
                        let logMin = log10(20.0)
                        let logMax = log10(20_000.0)
                        Slider(
                            value: Binding(
                                get: { log10(min(max(currentHz, 20.0), 20_000.0)) },
                                set: { logVal in
                                    let hz = Float(pow(10.0, logVal))
                                    updateCustomEq(config) { next in
                                        var centers = next.tenBandCenterHz.count == 10 ? next.tenBandCenterHz : AudioEffectConfig.defaultTenBandHz
                                        centers[bandIdx] = min(max(hz, 20.0), 20_000.0)
                                        next.tenBandCenterHz = centers
                                    }
                                }
                            ),
                            in: logMin ... logMax
                        )
                        .tint(accent)
                    }

                    // 品质因数 Q 值滑块 (0.30 .. 8.00) + 4 档 Q 值快捷预设
                    VStack(spacing: 6) {
                        HStack {
                            Text(breezeText("品质因数 (Q)", "Q Factor", isEnglish: isEnglish))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(secondaryInk)
                            Spacer()
                            Text(String(format: "Q %.2f", currentQ))
                                .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(accent)
                        }
                        Slider(
                            value: Binding(
                                get: { min(max(currentQ, 0.30), 8.0) },
                                set: { q in
                                    updateCustomEq(config) { next in
                                        var qs = next.tenBandQFactors.count == 10 ? next.tenBandQFactors : AudioEffectConfig.defaultTenBandQ
                                        qs[bandIdx] = Float((q * 20.0).rounded() / 20.0)
                                        next.tenBandQFactors = qs
                                    }
                                }
                            ),
                            in: 0.30 ... 8.00,
                            step: 0.05
                        )
                        .tint(accent)

                        HStack(spacing: 6) {
                            ForEach(qFactorPresets, id: \.q) { preset in
                                let isMatch = abs(currentQ - Double(preset.q)) < 0.08
                                Button {
                                    BreezeHaptics.selection()
                                    updateCustomEq(config) { next in
                                        var qs = next.tenBandQFactors.count == 10 ? next.tenBandQFactors : AudioEffectConfig.defaultTenBandQ
                                        qs[bandIdx] = preset.q
                                        next.tenBandQFactors = qs
                                    }
                                } label: {
                                    Text(breezeText(preset.label, preset.enLabel, isEnglish: isEnglish))
                                        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(isMatch ? Color.white : primaryInk)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(isMatch ? accent : controlFill))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                            }
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 5. 独立 HPF / LPF 边界滤波与前级增益 (Preamp)
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader(
                        breezeText("独立高通 / 低通滤波 & 前级增益", "HPF / LPF & Preamp", isEnglish: isEnglish),
                        subtitle: breezeText("2nd-Order Butterworth 边界净空滤波", "2nd-Order Butterworth boundary headroom filter", isEnglish: isEnglish),
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk
                    )

                    intSliderRow(
                        breezeText("高通滤波 (HPF)", "High-Pass (HPF)", isEnglish: isEnglish),
                        value: config.highPassCutoffHz,
                        range: 0 ... 120,
                        unit: config.highPassCutoffHz < 20 ? breezeText("关闭", "Off", isEnglish: isEnglish) : "Hz",
                        primaryInk: primaryInk,
                        accent: accent
                    ) { hz in
                        updateCustomEq(config) { $0.highPassCutoffHz = hz < 20 ? 0 : hz }
                    }

                    intSliderRow(
                        breezeText("低通滤波 (LPF)", "Low-Pass (LPF)", isEnglish: isEnglish),
                        value: config.lowPassCutoffHz,
                        range: 8_000 ... 20_000,
                        unit: config.lowPassCutoffHz >= 20_000 ? breezeText("直通", "Bypass", isEnglish: isEnglish) : "Hz",
                        primaryInk: primaryInk,
                        accent: accent
                    ) { hz in
                        updateCustomEq(config) { $0.lowPassCutoffHz = hz }
                    }

                    VStack(spacing: 3) {
                        HStack {
                            Text(breezeText("前级电平 (Preamp)", "Preamp Gain", isEnglish: isEnglish))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            Text(String(format: "%+.1f dB", config.preampGainDb))
                                .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(accent)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(config.preampGainDb) },
                                set: { db in
                                    let snapped = abs(db) < 0.25 ? 0.0 : (db * 2.0).rounded() / 2.0
                                    updateCustomEq(config) { $0.preampGainDb = Float(snapped) }
                                }
                            ),
                            in: -12.0 ... 12.0,
                            step: 0.5
                        )
                        .tint(accent)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 26)
        }
    }

    // MARK: - Helpers

    private func categoryLabel(_ category: ViperEffectCategory) -> String {
        switch category {
        case .all: return breezeText(category.label, "All", isEnglish: isEnglish)
        case .flagship: return breezeText(category.label, "Flagship", isEnglish: isEnglish)
        case .spatial3D: return breezeText(category.label, "3D Spatial", isEnglish: isEnglish)
        case .retroAnalog: return breezeText(category.label, "Analog", isEnglish: isEnglish)
        case .genreVocal: return breezeText(category.label, "Vocal", isEnglish: isEnglish)
        case .deviceCar: return breezeText(category.label, "Gear & Car", isEnglish: isEnglish)
        }
    }

    private func categoryAccent(_ category: ViperEffectCategory) -> Color {
        switch category {
        case .all: return palette.brandPrimary
        case .flagship: return palette.vipGold
        case .spatial3D: return palette.cyanAccent
        case .retroAnalog: return palette.amberAccent
        case .genreVocal: return palette.violetAccent
        case .deviceCar: return palette.mintAccent
        }
    }

    private func presetSymbol(_ preset: EffectPreset) -> String {
        switch preset {
        case .viper3D, .viper3DRotate, .viperSurround, .viperPanorama51:
            return "dot.radiowaves.left.and.right"
        case .viperBass, .viperCarSubwoofer, .viperEdm, .eqHipHop:
            return "hifispeaker.fill"
        case .viperVocal, .viperGufeng, .viperAcg, .viperFolk, .viperRnb:
            return "music.mic"
        case .viperHiFi, .viperConcert, .viperLivehouse, .viperStudio, .eqClassical:
            return "building.columns.fill"
        case .viperVinyl, .viperBlackDiamond, .viperGramophone:
            return "opticaldisc.fill"
        case .viperTape:
            return "recordingtape"
        case .viperTube:
            return "bolt.fill"
        case .viperIem, .viperHeadphone, .viperTws:
            return "headphones"
        case .viperCarLuxury:
            return "car.fill"
        default:
            return "waveform"
        }
    }

    /// 非破坏性声场微调：不覆盖 `currentPreset` / `activeSourceType` / `activeOfficialEffect`！
    private func updateSoundFieldNonDestructive(_ base: AudioEffectConfig, mutate: (inout AudioEffectConfig) -> Void) {
        var next = base
        next.isEnabled = true
        next.isAbBypassActive = false
        next.isSoundFieldModified = true
        mutate(&next)
        bindings.actions.onUpdateAudioEffectConfig(next)
    }

    /// 参量均衡修改：若当前并非官方在线卷积模式则切至自定义均衡；若处于官方卷积模式则叠加微调而不丢弃卷积。
    private func updateCustomEq(_ base: AudioEffectConfig, mutate: (inout AudioEffectConfig) -> Void) {
        var next = base
        next.isEnabled = true
        next.isAbBypassActive = false
        if next.activeSourceType != .officialOnline {
            next.activeSourceType = .customEq
            next.currentPreset = .custom
        }
        mutate(&next)
        bindings.actions.onUpdateAudioEffectConfig(next)
    }

    private func nudgeBandGain(config: AudioEffectConfig, bandIndex: Int, deltaMb: Int) {
        BreezeHaptics.selection()
        updateCustomEq(config) { next in
            var levels = next.tenBandLevels.count == 10 ? next.tenBandLevels : Array(repeating: 0, count: 10)
            levels[bandIndex] = min(max(levels[bandIndex] + deltaMb, -1000), 1000)
            next.tenBandLevels = levels
            next.bandLevels = AudioEffectConfig.compressTenToFiveBands(levels)
        }
    }

    private func saveNamedCustomEffect(name: String, from config: AudioEffectConfig) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "自制均衡 \(config.savedCustomEffects.count + 1)" : String(cleanName.prefix(24))
        var next = config
        if next.savedCustomEffects.count >= AudioEffectConfig.maxSavedCustomEffects {
            bindings.actions.onToast(breezeText("最多可保存 12 套命名均衡方案，请先删除旧方案", "Maximum 12 custom EQ presets reached", isEnglish: isEnglish))
            return
        }
        let item = SavedCustomSoundEffect(
            name: finalName,
            tenBandLevels: config.tenBandLevels.count == 10 ? config.tenBandLevels : Array(repeating: 0, count: 10),
            tenBandQFactors: config.tenBandQFactors.count == 10 ? config.tenBandQFactors : AudioEffectConfig.defaultTenBandQ,
            tenBandCenterHz: config.tenBandCenterHz.count == 10 ? config.tenBandCenterHz : AudioEffectConfig.defaultTenBandHz,
            tenBandFilterTypes: config.tenBandFilterTypes.count == 10 ? config.tenBandFilterTypes : AudioEffectConfig.defaultTenBandTypes,
            preampGainDb: config.preampGainDb,
            highPassHz: config.highPassCutoffHz,
            lowPassHz: config.lowPassCutoffHz
        )
        next.savedCustomEffects.insert(item, at: 0)
        next.activeSourceType = .customEq
        next.activeCustomEffectId = item.id
        next.activeOfficialEffect = nil
        next.currentPreset = .custom
        next.isEnabled = true
        next.isAbBypassActive = false
        bindings.actions.onUpdateAudioEffectConfig(next)
        bindings.actions.onToast(breezeText("已保存自制均衡「\(finalName)」", "Saved custom EQ \"\(finalName)\"", isEnglish: isEnglish))
    }

    private func applyNamedCustomEffect(_ custom: SavedCustomSoundEffect, to config: AudioEffectConfig) {
        var next = config
        next.isEnabled = true
        next.isAbBypassActive = false
        next.activeSourceType = .customEq
        next.activeCustomEffectId = custom.id
        next.activeOfficialEffect = nil
        next.currentPreset = .custom
        next.tenBandLevels = custom.tenBandLevels
        next.tenBandQFactors = custom.tenBandQFactors
        next.tenBandCenterHz = custom.tenBandCenterHz
        next.tenBandFilterTypes = custom.tenBandFilterTypes
        next.bandLevels = AudioEffectConfig.compressTenToFiveBands(custom.tenBandLevels)
        next.preampGainDb = custom.preampGainDb
        next.highPassCutoffHz = custom.highPassHz
        next.lowPassCutoffHz = custom.lowPassHz
        bindings.actions.onUpdateAudioEffectConfig(next)
        bindings.actions.onToast(breezeText("已启用自制均衡「\(custom.name)」", "Applied custom EQ \"\(custom.name)\"", isEnglish: isEnglish))
    }

    private func renameNamedCustomEffect(id: String, newName: String, in config: AudioEffectConfig) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var next = config
        if let idx = next.savedCustomEffects.firstIndex(where: { $0.id == id }) {
            next.savedCustomEffects[idx].name = String(clean.prefix(24))
            bindings.actions.onUpdateAudioEffectConfig(next)
        }
    }

    private func deleteNamedCustomEffect(id: String, from config: AudioEffectConfig) {
        var next = config
        next.savedCustomEffects.removeAll { $0.id == id }
        if next.activeCustomEffectId == id {
            next.activeCustomEffectId = nil
        }
        bindings.actions.onUpdateAudioEffectConfig(next)
        bindings.actions.onToast(breezeText("已删除自制均衡方案", "Custom EQ deleted", isEnglish: isEnglish))
    }

    private func formatToneBalance(_ val: Double) -> String {
        if abs(val) < 5.0 {
            return breezeText("中性平衡", "Neutral", isEnglish: isEnglish)
        }
        if val < 0 {
            return breezeText("温暖 +\(Int(abs(val).rounded()))%", "Warm +\(Int(abs(val).rounded()))%", isEnglish: isEnglish)
        }
        return breezeText("清亮 +\(Int(val.rounded()))%", "Bright +\(Int(val.rounded()))%", isEnglish: isEnglish)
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

    private func permilleSlider(_ title: String, value: Int, primaryInk: Color, accent: Color, onChange: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(primaryInk)
                Spacer()
                Text("\(min(max(value, 0), 1000) / 10)%")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(accent)
            }
            Slider(
                value: Binding(
                    get: { Double(min(max(value, 0), 1000)) },
                    set: { onChange(Int(($0 / 10.0).rounded()) * 10) }
                ),
                in: 0 ... 1000,
                step: 10
            )
            .tint(accent)
        }
    }

    private func intSliderRow(
        _ title: String,
        value: Int,
        range: ClosedRange<Int>,
        unit: String,
        primaryInk: Color,
        accent: Color,
        onChange: @escaping (Int) -> Void
    ) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(primaryInk)
                Spacer()
                Text((unit == "关闭" || unit == "直通" || unit == "Off" || unit == "Bypass") ? unit : "\(value) \(unit)")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(accent)
            }
            Slider(
                value: Binding(
                    get: { Double(min(max(value, range.lowerBound), range.upperBound)) },
                    set: { onChange(Int($0.rounded())) }
                ),
                in: Double(range.lowerBound) ... Double(range.upperBound)
            )
            .tint(accent)
        }
    }

    private func effectToggleRow(
        _ title: String,
        subtitle: String,
        isOn: Bool,
        primaryInk: Color,
        secondaryInk: Color,
        accent: Color,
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
            .toggleStyle(BreezeCompactToggleStyle(onColor: accent))
        }
    }

    private func stepNudgeButton(_ title: String, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Capsule().fill(accent.opacity(isDark ? 0.18 : 0.12)))
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.92))
    }

    private func formatBalance(_ balance: Float) -> String {
        if abs(balance) < 0.03 { return breezeText("居中 (0)", "Center (0)", isEnglish: isEnglish) }
        let pct = Int((abs(balance) * 100).rounded())
        return balance < 0
            ? breezeText("偏左 L\(pct)%", "Left L\(pct)%", isEnglish: isEnglish)
            : breezeText("偏右 R\(pct)%", "Right R\(pct)%", isEnglish: isEnglish)
    }

    private func formatHz(_ hz: Float) -> String {
        if hz >= 1000 {
            let k = hz / 1000.0
            return abs(k - k.rounded()) < 0.05 ? String(format: "%.0fkHz", k) : String(format: "%.1fkHz", k)
        }
        return String(format: "%.0fHz", hz)
    }
}

// MARK: - CompactAcousticSummaryStrip (1:1 Android AudioEffectDialog.kt L309–350)

/// 轻量级四维声学进度条总览浮卡：低频 (Coral) / 声场 (Cyan) / 人声 (Primary) / 谐波 (Gold)。
private struct CompactAcousticSummaryStrip: View {
    let config: AudioEffectConfig
    let primaryInk: Color
    let secondaryInk: Color
    let cardFill: Color
    let isDark: Bool
    let isEnglish: Bool

    var body: some View {
        let isEffective = config.isEnabled && !config.isAbBypassActive && (config.activeSourceType != .builtinPreset || config.currentPreset != .off)
        let bassPct = isEffective ? min(max(config.bassBoostStrength / 10, 0), 100) : 0
        let stagePct = isEffective ? min(max(config.virtualizerStrength / 10, 0), 100) : 0
        let vocalPct = isEffective ? min(max(config.vocalClarityStrength / 10, 0), 100) : 0
        let warmthPct = isEffective ? min(max(config.analogWarmthStrength / 10, 0), 100) : 0

        HStack(spacing: 12) {
            AcousticMetricMiniBar(
                label: breezeText("低频", "Bass", isEnglish: isEnglish),
                percent: bassPct,
                color: Color(rgbHex: 0xFF5C77),
                primaryInk: primaryInk,
                secondaryInk: secondaryInk
            )
            AcousticMetricMiniBar(
                label: breezeText("声场", "Stage", isEnglish: isEnglish),
                percent: stagePct,
                color: Color(rgbHex: 0x00C4A7),
                primaryInk: primaryInk,
                secondaryInk: secondaryInk
            )
            AcousticMetricMiniBar(
                label: breezeText("人声", "Vocal", isEnglish: isEnglish),
                percent: vocalPct,
                color: Color(rgbHex: 0x2B8CFF),
                primaryInk: primaryInk,
                secondaryInk: secondaryInk
            )
            AcousticMetricMiniBar(
                label: breezeText("谐波", "Warmth", isEnglish: isEnglish),
                percent: warmthPct,
                color: Color(rgbHex: 0xF5A623),
                primaryInk: primaryInk,
                secondaryInk: secondaryInk
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(cardFill)
        )
        .shadow(
            color: isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.045),
            radius: 10,
            x: 0,
            y: 3
        )
    }
}

private struct AcousticMetricMiniBar: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    let label: String
    let percent: Int
    let color: Color
    let primaryInk: Color
    let secondaryInk: Color

    var body: some View {
        let clampedPct = min(max(percent, 0), 100)
        let fraction = CGFloat(clampedPct) / 100.0

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 2) {
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text("\(clampedPct)%")
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: true)
            }

            GeometryReader { geo in
                let w = max(geo.size.width, 0)
                let fillW = min(max(w * fraction, 0), w)
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(primaryInk.opacity(0.10))
                        .frame(height: 4)
                    if fillW > 0.5 {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [color.opacity(0.85), color],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: fillW, height: 4)
                    }
                }
            }
            .frame(height: 4)
            .animation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion), value: clampedPct)
        }
        .frame(maxWidth: .infinity)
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
    let onSelectBand: ((Int) -> Void)?

    init(
        config: AudioEffectConfig,
        selectedBandIndex: Int,
        accentColor: Color,
        primaryInk: Color,
        isDark: Bool,
        onSelectBand: ((Int) -> Void)? = nil
    ) {
        self.config = config
        self.selectedBandIndex = selectedBandIndex
        self.accentColor = accentColor
        self.primaryInk = primaryInk
        self.isDark = isDark
        self.onSelectBand = onSelectBand
    }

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

        GeometryReader { geo in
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
                    .font(.system(size: 8.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(primaryInk.opacity(0.45))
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
                    .font(.system(size: 8.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(primaryInk.opacity(0.46))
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
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard let onSelectBand else { return }
                        let padLeft: CGFloat = 28
                        let padRight: CGFloat = 8
                        let plotW = max(geo.size.width - padLeft - padRight, 20)
                        let logMin = log10(20.0)
                        let logMax = log10(20_000.0)
                        var nearestIdx = selectedBandIndex
                        var bestDist = CGFloat.greatestFiniteMagnitude
                        for idx in 0 ..< 10 {
                            let fc = config.tenBandCenterHz.indices.contains(idx) ? config.tenBandCenterHz[idx] : AudioEffectConfig.defaultTenBandHz[idx]
                            let norm = (log10(min(max(Double(fc), 20.0), 20_000.0)) - logMin) / (logMax - logMin)
                            let bandX = padLeft + plotW * CGFloat(norm)
                            let dist = abs(value.location.x - bandX)
                            if dist < bestDist {
                                bestDist = dist
                                nearestIdx = idx
                            }
                        }
                        onSelectBand(nearestIdx)
                    }
            )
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
                .font(.system(size: 8.5, weight: isSelected ? .bold : .medium, design: .rounded).monospacedDigit())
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
                .font(.system(size: 9, weight: isSelected ? .bold : .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(isSelected ? accentColor : primaryInk.opacity(0.76))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(filterTag)
                .font(.system(size: 8, weight: .bold, design: .rounded).monospacedDigit())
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

// MARK: - FocusPodSheet (1:1 Android Flow Lavender Focus Stage + 4-Column Presets + 4-Channel Ambient Mixer)

/// 心流舱弹窗（1:1 对齐 Android 20_focus_pod.png：顶栏整合今日专注统计、紫雾圆角矩形计时舞台、单行 4 列时长预设方卡、联动开关分组卡与置底全宽主控按钮）。
public struct FocusPodSheet: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    @Namespace private var focusTabNamespace
    @State private var selectedTab: FocusTab = .pomodoro

    private enum FocusTab: String, CaseIterable, Hashable, Sendable {
        case pomodoro = "心流专注定时"
        case ambient = "环境伴音舱"

        var icon: String {
            switch self {
            case .pomodoro: return "timer"
            case .ambient: return "waveform"
            }
        }

        func title(isEnglish: Bool) -> String {
            switch self {
            case .pomodoro: return breezeText("心流专注定时", "Focus Timer", isEnglish: isEnglish)
            case .ambient: return breezeText("环境伴音舱", "Ambient Pod", isEnglish: isEnglish)
            }
        }
    }

    private let quickScenes: [(key: String, title: String, enTitle: String, icon: String, desc: String, enDesc: String)] = [
        ("rain_study", "雨夜自习", "Rain Study", "cloud.rain.fill", "细雨 55% + 黑胶 20%", "Rain 55% + Vinyl 20%"),
        ("retro_vinyl", "复古黑胶", "Retro Vinyl", "opticaldisc.fill", "黑胶 50% + 篝火 15%", "Vinyl 50% + Fire 15%"),
        ("camp_night", "林间夜营", "Night Camp", "flame.fill", "篝火 60% + 细雨 20%", "Fire 60% + Rain 20%"),
        ("deep_ocean", "深海静谧", "Deep Ocean", "water.waves", "潮汐 65% + 细雨 15%", "Ocean 65% + Rain 15%")
    ]

    public init(bindings: PlayerStageBindings, roles: CoverColorRoles) {
        self.bindings = bindings
        self.roles = roles
    }

    private var focusAccent: Color {
        roles.controlAccent
    }

    public var body: some View {
        let state = bindings.state
        let pod = state.focusPodState
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = roles.isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.86)

        let headerSubtitle: String = {
            if pod.isRunning {
                return breezeText(
                    "专注进行中 · 今日累计 \(pod.totalFocusMinutesToday) 分钟",
                    "Focusing · \(pod.totalFocusMinutesToday)m today",
                    isEnglish: isEnglish
                )
            }
            return breezeText(
                "今日专注 \(pod.completedPodsToday) 次 · 累计 \(pod.totalFocusMinutesToday) 分钟",
                "\(pod.completedPodsToday) sessions · \(pod.totalFocusMinutesToday)m today",
                isEnglish: isEnglish
            )
        }()

        BreezePlayerSheetScaffold(
            title: breezeText("心流舱", "Focus Pod", isEnglish: isEnglish),
            subtitle: headerSubtitle,
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            VStack(spacing: 0) {
                focusTabBar(secondaryInk: secondaryInk, cardFill: cardFill)
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 12)

                if selectedTab == .pomodoro {
                    pomodoroTab(pod: pod, primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                } else {
                    ambientMixerTab(mixer: state.ambientMixerState, primaryInk: primaryInk, secondaryInk: secondaryInk, cardFill: cardFill)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("breeze.player.focusPod.sheet")
    }

    private func focusTabBar(secondaryInk: Color, cardFill: Color) -> some View {
        let motion = BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)
        let accent = focusAccent

        return HStack(spacing: 6) {
            ForEach(FocusTab.allCases, id: \.self) { tab in
                let isSelected = selectedTab == tab
                Button {
                    guard selectedTab != tab else { return }
                    BreezeHaptics.selection()
                    withAnimation(motion) {
                        selectedTab = tab
                    }
                } label: {
                    ZStack {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(accent)
                                .matchedGeometryEffect(id: "focusPodSlidingTabPill", in: focusTabNamespace)
                        }

                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13, weight: isSelected ? .bold : .semibold))
                            Text(tab.title(isEnglish: isEnglish))
                                .font(.system(size: 13, weight: isSelected ? .heavy : .semibold, design: .rounded))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? Color.white : secondaryInk)
                        .scaleEffect(isSelected && !reducedMotion ? 1.02 : 1.0)
                        .padding(.horizontal, 8)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(cardFill)
        )
        .animation(motion, value: selectedTab)
    }

    private func pomodoroTab(
        pod: FocusPodState,
        primaryInk: Color,
        secondaryInk: Color,
        cardFill: Color
    ) -> some View {
        let accent = focusAccent

        return VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. 圆润 24pt 薰衣草紫雾倒计时大舞台卡（取代旧版粗笨灰圆环）
                    VStack(spacing: 10) {
                        Text(pod.selectedPreset.title)
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(accent.opacity(roles.isDark ? 0.20 : 0.12))
                            )

                        Text(pod.formattedRemaining)
                            .font(.system(size: 52, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(primaryInk)
                            .contentTransition(.numericText())
                            .padding(.vertical, 2)

                        Text(
                            pod.isRunning
                                ? breezeText("心流守护中 · \(pod.selectedPreset.subtitle)", "Flow Active · \(pod.selectedPreset.subtitle)", isEnglish: isEnglish)
                                : pod.selectedPreset.subtitle
                        )
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(secondaryInk)

                        GeometryReader { geo in
                            let w = max(geo.size.width, 10)
                            let ratio = CGFloat(pod.isRunning ? max(0.03, pod.progressFraction) : 0.0)
                            ZStack(alignment: .leading) {
                                Capsule(style: .continuous)
                                    .fill(accent.opacity(roles.isDark ? 0.18 : 0.13))
                                    .frame(height: 5)

                                if ratio > 0 {
                                    Capsule(style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [accent.opacity(0.75), accent],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .frame(width: min(w, max(6, w * ratio)), height: 5)
                                }
                            }
                        }
                        .frame(height: 5)
                        .padding(.horizontal, 18)
                        .padding(.top, 6)
                    }
                    .padding(.vertical, 22)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        accent.opacity(roles.isDark ? 0.21 : 0.13),
                                        accent.opacity(roles.isDark ? 0.09 : 0.06)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )

                    // 2. 单行 4 列专注时长预设竖卡（25 / 45 / 30 / 60 分钟，无描边纯色阶柔底 1:1 Android 20_focus_pod.png）
                    VStack(alignment: .leading, spacing: 8) {
                        Text(breezeText("专注时长预设", "Duration Presets", isEnglish: isEnglish))
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .foregroundStyle(secondaryInk)

                        HStack(spacing: 8) {
                            ForEach(FocusPreset.allCases) { preset in
                                let selected = pod.selectedPreset == preset
                                let shortTag = preset.title.components(separatedBy: " · ").last ?? preset.title
                                Button {
                                    BreezeHaptics.selection()
                                    bindings.actions.onSelectFocusPreset(preset)
                                } label: {
                                    VStack(spacing: 4) {
                                        Text(breezeText("\(preset.minutes) 分钟", "\(preset.minutes)m", isEnglish: isEnglish))
                                            .font(.system(size: 14, weight: .heavy, design: .rounded).monospacedDigit())
                                            .foregroundStyle(selected ? accent : primaryInk)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                        Text(shortTag)
                                            .font(.system(size: 11, weight: selected ? .bold : .medium))
                                            .foregroundStyle(selected ? accent.opacity(0.92) : secondaryInk)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                                            .fill(selected ? accent.opacity(roles.isDark ? 0.23 : 0.15) : cardFill)
                                    )
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                            }
                        }
                    }

                    // 3. 联动选项分组卡
                    VStack(spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2.5) {
                                Text(breezeText("联动播放场景轻音乐", "Auto-Play Focus Scene Music", isEnglish: isEnglish))
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(primaryInk)
                                Text(breezeText("开始专注时自动调取与预设契合的轻音乐", "Match instrumental playlist to selected preset", isEnglish: isEnglish))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                            }
                            Spacer(minLength: 8)
                            Toggle("", isOn: Binding(
                                get: { pod.autoPlaySceneMusic },
                                set: { on in
                                    BreezeHaptics.selection()
                                    bindings.actions.onSetFocusAutoPlaySceneMusic(on)
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(BreezeCompactToggleStyle(onColor: accent))
                        }

                        Rectangle().fill(primaryInk.opacity(0.07)).frame(height: 0.6)

                        HStack {
                            VStack(alignment: .leading, spacing: 2.5) {
                                Text(breezeText("联动开启环境伴音", "Auto-Mix Ambient Soundscape", isEnglish: isEnglish))
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(primaryInk)
                                Text(breezeText("自动叠加雨夜、黑胶或潮汐自然环境声", "Blend rain, vinyl, or ocean procedural audio", isEnglish: isEnglish))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                            }
                            Spacer(minLength: 8)
                            Toggle("", isOn: Binding(
                                get: { pod.autoMixAmbient },
                                set: { on in
                                    BreezeHaptics.selection()
                                    bindings.actions.onSetFocusAutoMixAmbient(on)
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(BreezeCompactToggleStyle(onColor: accent))
                        }
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(cardFill)
                    )
                    .shadow(
                        color: roles.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.035),
                        radius: 8,
                        x: 0,
                        y: 2
                    )
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }

            // 4. 置底全宽心流紫主控按钮（1:1 Android 20_focus_pod.png）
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
                        .font(.system(size: 14, weight: .bold))
                    Text(
                        pod.isRunning
                            ? breezeText("结束本次专注", "End Focus Session", isEnglish: isEnglish)
                            : breezeText("开启心流专注", "Start Flow Focus", isEnglish: isEnglish)
                    )
                    .font(.system(size: 15.5, weight: .heavy, design: .rounded))
                }
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(pod.isRunning ? Color(rgbHex: 0xFF5A6E) : accent)
                )
                .shadow(
                    color: (pod.isRunning ? Color(rgbHex: 0xFF5A6E) : accent).opacity(0.32),
                    radius: 10,
                    x: 0,
                    y: 4
                )
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.97))
            .accessibilityIdentifier("breeze.focuspod.toggle")
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
    }

    private func ambientMixerTab(
        mixer: AmbientMixerState,
        primaryInk: Color,
        secondaryInk: Color,
        cardFill: Color
    ) -> some View {
        let accent = focusAccent

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                // 1. 总开关 + 随音乐同步/独立助眠开关
                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("心流环境伴音主开关")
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
                        .toggleStyle(BreezeCompactToggleStyle(onColor: accent))
                    }

                    Rectangle().fill(primaryInk.opacity(0.08)).frame(height: 0.6)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mixer.syncWithMusic ? "随音乐同步启停" : "独立助眠模式（暂停音乐仍发声）")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Text(mixer.syncWithMusic ? "音乐暂停时环境伴音同步渐弱休眠" : "纯白噪音独立后台发声，适合冥想与入眠")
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
                        .toggleStyle(BreezeCompactToggleStyle(onColor: accent))
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                // 2. 4 快捷氛围场景
                VStack(alignment: .leading, spacing: 9) {
                    Text(breezeText("一键氛围配方", "Quick Ambient Recipes", isEnglish: isEnglish))
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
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
                                        .font(.system(size: 15.5, weight: .semibold))
                                        .foregroundStyle(accent)
                                        .frame(width: 32, height: 32)
                                        .background(Circle().fill(accent.opacity(0.15)))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(breezeText(scene.title, scene.enTitle, isEnglish: isEnglish))
                                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                            .foregroundStyle(primaryInk)
                                        Text(breezeText(scene.desc, scene.enDesc, isEnglish: isEnglish))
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
                                    .foregroundStyle(level > 0.01 ? accent : secondaryInk)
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
                                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(accent)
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
                            .tint(accent)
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

    private func ambientSymbol(_ channel: AmbientSoundChannel) -> String {
        switch channel {
        case .rain: return "cloud.rain.fill"
        case .vinyl: return "opticaldisc.fill"
        case .campfire: return "flame.fill"
        case .ocean: return "water.waves"
        }
    }
}
