import BreezeCore
import BreezeDesignSystem
import BreezeRecommendation
import SwiftUI

/// 「每日推荐」独立详情页（30 首精准对齐 · 7 天官方历史 / 10 天本地快照切换 · 自动黑名单过滤 · iPad 横屏双栏自适应）。
public struct DailyRecommendView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeBottomContentInset) private var bottomContentInset
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: DiscoverViewModel
    public var currentSong: Song?
    public var onBack: (() -> Void)?
    public var onPlaySongs: (Song, [Song], String) -> Void
    public var onCollectAllSongs: (([Song]) -> Void)?
    public var onToggleFavoriteSong: ((Song) -> Void)?
    public var onSongMoreClick: (Song) -> Void

    @State private var isScrolled: Bool = false
    @State private var scrollOffsetPt: CGFloat = 0
    @State private var refreshSpinCount: Int = 0
    @State private var collectedNotice: String?
    @State private var coverPalette = BreezeDetailCoverPaletteModel(
        fallbackDominant: SRGBColor(rgbHex: 0xFF6B6B),
        fallbackSecondary: SRGBColor(rgbHex: 0xFF9F68),
        fallbackTertiary: SRGBColor(rgbHex: 0x6C8CFF)
    )

    private static let topAnchorId = "daily_recommend_top_anchor"
    private static let scrollCoordinateSpaceName = "daily_recommend_scroll_space"
    private static let englishMonthAbbrs = [
        "JAN", "FEB", "MAR", "APR", "MAY", "JUN",
        "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"
    ]

    private var stageAccentColor: Color {
        coverPalette.readableAccent(isDark: palette.isDark)
    }

    private var activeMonthAbbr: String {
        let monthIdx = (Int(activeDateComponents.month) ?? 1) - 1
        if monthIdx >= 0 && monthIdx < Self.englishMonthAbbrs.count {
            return Self.englishMonthAbbrs[monthIdx]
        }
        return "MIX"
    }

    private var totalDurationLabel: String {
        BreezeDetailStageMath.formatTotalDurationLabel(durationsMs: activeSongs.map(\.durationMs))
    }

    private var dailyEyebrowText: String {
        var bits = ["DAILY MIX"]
        if !activeSongs.isEmpty { bits.append(breezeText("\(activeSongs.count) 首", "\(activeSongs.count) tracks", isEnglish: isEnglish)) }
        if !totalDurationLabel.isEmpty { bits.append(totalDurationLabel) }
        return bits.joined(separator: " · ")
    }

    private var showTopBarTitle: Bool {
        adaptiveLayout.useTwoPaneDetailLayout || scrollOffsetPt > 150
    }

    private var showCollapsedPlayPill: Bool {
        !adaptiveLayout.useTwoPaneDetailLayout && scrollOffsetPt > 225 && !activeSongs.isEmpty
    }

    public init(
        viewModel: DiscoverViewModel,
        currentSong: Song? = nil,
        onBack: (() -> Void)? = nil,
        onPlaySongs: @escaping (Song, [Song], String) -> Void,
        onCollectAllSongs: (([Song]) -> Void)? = nil,
        onToggleFavoriteSong: ((Song) -> Void)? = nil,
        onSongMoreClick: @escaping (Song) -> Void = { _ in }
    ) {
        self.viewModel = viewModel
        self.currentSong = currentSong
        self.onBack = onBack
        self.onPlaySongs = onPlaySongs
        self.onCollectAllSongs = onCollectAllSongs
        self.onToggleFavoriteSong = onToggleFavoriteSong
        self.onSongMoreClick = onSongMoreClick
    }

    private var activeSongs: [Song] {
        viewModel.activeDailySongs
    }

    private var isHistoryMode: Bool {
        viewModel.selectedDailyHistory != nil
    }

    private var isBusy: Bool {
        isHistoryMode
            ? viewModel.dailyHistoryLoading
            : (viewModel.dailyRefreshing || viewModel.isInitialLoading)
    }

    private var sourceKey: String {
        if let entry = viewModel.selectedDailyHistory {
            return "daily:history:\(entry.dateLabel)"
        }
        return "daily:today"
    }

    private var activeDateComponents: (month: String, day: String) {
        if let hist = viewModel.selectedDailyHistory {
            let digits = hist.dateLabel.filter(\.isNumber)
            let compact = digits.count >= 8 ? String(digits.prefix(8)) : hist.compactDate.filter(\.isNumber)
            if compact.count >= 8 {
                let month = String(compact.dropFirst(4).prefix(2))
                let day = String(compact.dropFirst(6).prefix(2))
                return (month, day)
            }
        }
        return DiscoverFormatters.todayMonthDayPair()
    }

    private var activeDateDisplayLabel: String {
        DiscoverFormatters.formatDailyHistoryOption(entry: viewModel.selectedDailyHistory).buttonLabel
    }

    private var playingSongId: String? {
        guard let currentSong else { return nil }
        return activeSongs.first(where: { DiscoverFormatters.isSameSong($0, currentSong) })?.id
    }

    public var body: some View {
        BreezeStageBackground {
            ZStack(alignment: .top) {
                BreezeDetailAmbientHeaderWash(
                    dominant: coverPalette.dominant,
                    secondary: coverPalette.secondary,
                    tertiary: coverPalette.tertiary,
                    isDark: palette.isDark,
                    maxHeight: 420
                )

                ZStack {
                    VStack(spacing: 0) {
                        topHeaderBar
                        contentArea
                    }

                    if let toast = collectedNotice ?? viewModel.toastMessage {
                        VStack {
                            Spacer()
                            Text(toast)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(Color.black.opacity(0.76), in: Capsule())
                                .padding(.bottom, max(24, bottomContentInset + 4))
                        }
                        .allowsHitTesting(false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            viewModel.bootstrapIfNeeded()
            let needsDailyLoad = viewModel.dailyRecommendSongs.isEmpty
            async let dailyTask: Void = {
                if needsDailyLoad {
                    await viewModel.loadDailyRecommend(forceRefresh: false)
                }
            }()
            async let historyTask: Void = viewModel.loadDailyHistoryEntries(force: false)
            _ = await (dailyTask, historyTask)
        }
        .task(id: activeSongs.first?.coverUrl ?? "") {
            await coverPalette.loadIfNeeded(
                coverURL: activeSongs.first?.coverUrl,
                fallbackDominant: SRGBColor(rgbHex: 0xFF6B6B),
                fallbackSecondary: SRGBColor(rgbHex: 0xFF9F68),
                fallbackTertiary: palette.brandPrimarySRGB
            )
        }
        .onDisappear {
            if viewModel.selectedDailyHistory != nil {
                Task { @MainActor in
                    await viewModel.selectDailyHistory(nil)
                }
            }
        }
    }

    // MARK: - Top Navigation Bar (Seamless Stage TopBar + Width-Decoupled Marquee + Collapsed Play Pill)

    private var topHeaderBar: some View {
        let heroTitle = isHistoryMode
            ? breezeText("历史日推 · \(activeDateDisplayLabel)", "Past Daily · \(activeDateDisplayLabel)", isEnglish: isEnglish)
            : breezeText("今日推荐", "Daily Mix", isEnglish: isEnglish)
        return BreezeSeamlessTopBar(
            isScrolled: isScrolled && !adaptiveLayout.useTwoPaneDetailLayout,
            matchStageBackdrop: true,
            showScrolledDivider: true
        ) {
            HStack(spacing: 8) {
                Button {
                    BreezeHaptics.selection()
                    if let onBack {
                        onBack()
                    } else {
                        dismiss()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 40, height: 42, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                .accessibilityLabel(breezeText("返回", "Back", isEnglish: isEnglish))
                .accessibilityIdentifier("breeze.daily.back")

                BreezeDetailScrollRevealedMarqueeTitle(
                    title: heroTitle,
                    isVisible: showTopBarTitle,
                    color: palette.textPrimary,
                    fontSize: 18
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                BreezeDetailTopBarCollapsedPlayPill(
                    isVisible: showCollapsedPlayPill,
                    accentSRGB: coverPalette.dominantSRGB
                ) {
                    playAllSongs()
                }

                if !viewModel.dailyHistoryEntries.isEmpty {
                    dateHistoryMenuButton
                }

                Button {
                    BreezeHaptics.lightImpact()
                    refreshSpinCount += 1
                    Task {
                        await performRefresh()
                    }
                } label: {
                    BreezeFluidRefreshIcon(
                        tint: stageAccentColor,
                        isRefreshing: isBusy,
                        spinTrigger: refreshSpinCount,
                        size: 18.5
                    )
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                .disabled(isBusy)
                .accessibilityLabel(breezeText("刷新每日推荐", "Refresh Daily Mix", isEnglish: isEnglish))
            }
            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .animation(.spring(duration: 0.28, bounce: 0.10), value: showCollapsedPlayPill)
        }
    }

    private var dateHistoryMenuButton: some View {
        let activeLabel = DiscoverFormatters.formatDailyHistoryOption(entry: viewModel.selectedDailyHistory)
        return Menu {
            Button {
                BreezeHaptics.selection()
                Task { await viewModel.selectDailyHistory(nil) }
            } label: {
                if viewModel.selectedDailyHistory == nil {
                    Label(
                        "\(DiscoverFormatters.formatDailyHistoryOption(entry: nil).buttonLabel)（今日推荐）",
                        systemImage: "checkmark"
                    )
                } else {
                    Text("\(DiscoverFormatters.formatDailyHistoryOption(entry: nil).buttonLabel)（今日推荐）")
                }
            }

            ForEach(viewModel.dailyHistoryEntries) { entry in
                let formatted = DiscoverFormatters.formatDailyHistoryOption(entry: entry)
                let isSelected = viewModel.selectedDailyHistory?.id == entry.id
                Button {
                    BreezeHaptics.selection()
                    Task { await viewModel.selectDailyHistory(entry) }
                } label: {
                    if isSelected {
                        Label(formatted.buttonLabel, systemImage: "checkmark")
                    } else {
                        Text(formatted.buttonLabel)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.system(size: 12, weight: .bold))
                Text(activeLabel.dateText)
                    .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                if !activeLabel.tagText.isEmpty {
                    Text(activeLabel.tagText)
                        .font(.system(size: 11, weight: .semibold))
                        .opacity(0.86)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
            }
            .foregroundStyle(isHistoryMode ? .white : palette.coralAccent)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                isHistoryMode
                    ? palette.coralAccent
                    : palette.coralAccent.opacity(palette.isDark ? 0.16 : 0.11),
                in: Capsule()
            )
        }
        .accessibilityLabel("切换日推历史日期")
    }

    // MARK: - Main Content Layout (iPad Two-Pane vs Compact Single-Pane)

    @ViewBuilder
    private var contentArea: some View {
        if adaptiveLayout.useTwoPaneDetailLayout {
            twoPanePadLayout
        } else {
            singlePaneCompactLayout
        }
    }

    private var twoPanePadLayout: some View {
        HStack(alignment: .top, spacing: 24) {
            // Left Fixed Cover & Summary Board (3-Card Stage + Frosted Glass Date Stamp)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    BreezeDailyThreeCardStageArtwork(
                        coverURLs: activeSongs.prefix(3).map(\.coverUrl),
                        monthAbbr: activeMonthAbbr,
                        dayText: activeDateComponents.day,
                        accentColor: coverPalette.dominant,
                        primarySize: 154,
                        wingSize: 114,
                        wingOffsetX: 48,
                        scrollProgress: 0
                    ) { url, size, corner in
                        DiscoverArtworkView(
                            urlString: url,
                            size: size,
                            cornerRadius: corner,
                            fallbackIcon: "music.note",
                            fallbackTint: stageAccentColor
                        )
                    }
                    .padding(.top, 6)

                    VStack(spacing: 5) {
                        Text(dailyEyebrowText)
                            .font(.system(size: 11, weight: .heavy, design: .rounded).monospacedDigit())
                            .tracking(0.8)
                            .foregroundStyle(stageAccentColor)

                        Text(isHistoryMode ? "历史日推 · \(activeDateDisplayLabel)" : "今日推荐")
                            .font(.system(size: 21, weight: .heavy, design: .rounded))
                            .foregroundStyle(palette.textPrimary)
                            .multilineTextAlignment(.center)

                        Text(
                            isHistoryMode
                                ? "回溯 \(activeDateDisplayLabel) 的专属推荐"
                                : "循着你的听歌轨迹 · 每日 0:00 焕新"
                        )
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .multilineTextAlignment(.center)
                    }

                    if !isHistoryMode && viewModel.dailyFilteredOutCount > 0 {
                        filteredHardBlockPill
                    }

                    actionButtonsStack(fullWidth: true)

                    if !viewModel.dailyHistoryEntries.isEmpty {
                        Divider().overlay(palette.divider)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("近 10 天日推档案")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(palette.textSecondary)
                            dateCapsuleSelectorStrip(horizontalPadding: 0)
                        }
                    }
                }
                .padding(22)
            }
            .frame(width: 312)
            .frame(maxHeight: .infinity)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.bottom, 96)

            // Right Independent 2-Column Scrollable Track Grid
            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            Color.clear
                                .frame(height: 1)
                                .id(Self.topAnchorId)

                            trackCountSummaryRow

                            if isBusy && activeSongs.isEmpty {
                                loadingStateView
                            } else if activeSongs.isEmpty {
                                emptyStateView
                            } else {
                                let columns = [
                                    GridItem(.flexible(), spacing: 12),
                                    GridItem(.flexible(), spacing: 12)
                                ]
                                LazyVGrid(columns: columns, spacing: 8) {
                                    ForEach(Array(activeSongs.enumerated()), id: \.element.id) { idx, song in
                                        dailySongRowCell(song: song, orderIndex: idx + 1)
                                            .id(song.id)
                                    }
                                }
                            }
                        }
                        .padding(.bottom, bottomContentInset + 16)
                    }
                    .breezeSoftBottomScrollEdge()
                    .refreshable {
                        await performRefresh()
                    }

                    floatingHelperButtons(proxy: proxy)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
        .padding(.top, 4)
    }

    private var singlePaneCompactLayout: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        Color.clear
                            .frame(height: 1)
                            .id(Self.topAnchorId)
                            .background(
                                GeometryReader { geo in
                                    let offset = max(0, -geo.frame(in: .named(Self.scrollCoordinateSpaceName)).minY)
                                    Color.clear
                                        .preference(
                                            key: DailyScrollOffsetPreferenceKey.self,
                                            value: -offset
                                        )
                                        .onChange(of: offset) { _, next in
                                            scrollOffsetPt = next
                                            let crossed = next > 40
                                            if crossed != isScrolled {
                                                isScrolled = crossed
                                            }
                                        }
                                }
                            )

                        compactOpenHeroHeader
                            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

                        if !isHistoryMode && viewModel.dailyFilteredOutCount > 0 {
                            filteredHardBlockPill
                                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                        }

                        if isBusy && activeSongs.isEmpty {
                            loadingStateView
                        } else if activeSongs.isEmpty {
                            emptyStateView
                        } else if adaptiveLayout.useTwoColumnSongOrCardGrid {
                            let columns = [
                                GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)
                            ]
                            LazyVGrid(columns: columns, spacing: 6) {
                                ForEach(Array(activeSongs.enumerated()), id: \.element.id) { idx, song in
                                    dailySongRowCell(song: song, orderIndex: idx + 1)
                                        .id(song.id)
                                }
                            }
                            .padding(.horizontal, max(6, adaptiveLayout.horizontalContentPadding - 8))
                        } else {
                            LazyVStack(spacing: 4) {
                                ForEach(Array(activeSongs.enumerated()), id: \.element.id) { idx, song in
                                    dailySongRowCell(song: song, orderIndex: idx + 1)
                                        .id(song.id)
                                }
                            }
                            .padding(.horizontal, max(6, adaptiveLayout.horizontalContentPadding - 8))
                        }
                    }
                    .frame(maxWidth: adaptiveLayout.singleColumnMaxWidth ?? .infinity, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                    .padding(.bottom, bottomContentInset + 16)
                }
                .breezeSoftBottomScrollEdge()
                .coordinateSpace(name: Self.scrollCoordinateSpaceName)
                .refreshable {
                    await performRefresh()
                }
                .trackDailyScrollState(isScrolled: $isScrolled)

                floatingHelperButtons(proxy: proxy)
            }
        }
    }

    // MARK: - Subviews

    private var compactOpenHeroHeader: some View {
        let heroProgress = Double(min(max(scrollOffsetPt, 0), 300) / 300.0)
        return VStack(spacing: 12) {
            // Centered 3-Card Stage + Frosted Glass Calendar Stamp (1:1 Android DailyCenteredAlbumStageArtwork)
            BreezeDailyThreeCardStageArtwork(
                coverURLs: activeSongs.prefix(3).map(\.coverUrl),
                monthAbbr: activeMonthAbbr,
                dayText: activeDateComponents.day,
                accentColor: coverPalette.dominant,
                primarySize: 166,
                wingSize: 122,
                wingOffsetX: 56,
                scrollProgress: heroProgress
            ) { url, size, corner in
                DiscoverArtworkView(
                    urlString: url,
                    size: size,
                    cornerRadius: corner,
                    fallbackIcon: "music.note",
                    fallbackTint: stageAccentColor
                )
            }

            VStack(spacing: 5) {
                Text(dailyEyebrowText)
                    .font(.system(size: 11, weight: .heavy, design: .rounded).monospacedDigit())
                    .tracking(0.9)
                    .foregroundStyle(stageAccentColor)

                Text(isHistoryMode ? "历史日推 · \(activeDateDisplayLabel)" : "今日推荐")
                    .font(.system(size: 23, weight: .heavy, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                    .multilineTextAlignment(.center)

                Text(
                    isHistoryMode
                        ? "回溯 \(activeDateComponents.month) 月 \(activeDateComponents.day) 日的专属推荐"
                        : "循着你的听歌轨迹 · 每日 0:00 焕新"
                )
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
            }

            actionButtonsStack(fullWidth: false)
                .padding(.top, 4)

            Rectangle()
                .fill(palette.divider.opacity(0.45))
                .frame(height: 0.5)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func actionButtonsStack(fullWidth: Bool) -> some View {
        if fullWidth {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    BreezeDetailWidePrimaryPlayButton(
                        label: "播放全部（\(activeSongs.count)）",
                        accentSRGB: coverPalette.dominantSRGB,
                        secondaryAccentSRGB: coverPalette.secondarySRGB,
                        isEnabled: !activeSongs.isEmpty,
                        height: 46
                    ) {
                        playAllSongs()
                    }

                    BreezeDetailShuffleIconButton(
                        tint: stageAccentColor,
                        size: 46,
                        isEnabled: !activeSongs.isEmpty
                    ) {
                        shufflePlaySongs()
                    }
                }

                Button {
                    collectAllAction()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("收藏全部歌曲")
                            .font(.system(size: 13.5, weight: .bold))
                    }
                    .foregroundStyle(stageAccentColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(
                        stageAccentColor.opacity(palette.isDark ? 0.16 : 0.11),
                        in: Capsule()
                    )
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                .disabled(activeSongs.isEmpty)
            }
        } else {
            HStack(spacing: 12) {
                BreezeDetailWidePrimaryPlayButton(
                    label: "播放全部",
                    accentSRGB: coverPalette.dominantSRGB,
                    secondaryAccentSRGB: coverPalette.secondarySRGB,
                    isEnabled: !activeSongs.isEmpty,
                    height: 48
                ) {
                    playAllSongs()
                }

                BreezeDetailShuffleIconButton(
                    tint: stageAccentColor,
                    size: 48,
                    isEnabled: !activeSongs.isEmpty
                ) {
                    shufflePlaySongs()
                }

                if onCollectAllSongs != nil {
                    Button {
                        collectAllAction()
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(stageAccentColor)
                            .frame(width: 48, height: 48)
                            .background(
                                stageAccentColor.opacity(palette.isDark ? 0.18 : 0.12),
                                in: Circle()
                            )
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                    .disabled(activeSongs.isEmpty)
                    .accessibilityLabel("收藏全部歌曲")
                }
            }
            .frame(maxWidth: 320)
        }
    }

    private func dateCapsuleSelectorStrip(horizontalPadding: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                let todayInfo = DiscoverFormatters.formatDailyHistoryOption(entry: nil)
                dateCapsuleItem(
                    dateText: todayInfo.dateText,
                    tagText: "今日",
                    isSelected: viewModel.selectedDailyHistory == nil
                ) {
                    BreezeHaptics.selection()
                    Task { await viewModel.selectDailyHistory(nil) }
                }

                ForEach(viewModel.dailyHistoryEntries) { entry in
                    let info = DiscoverFormatters.formatDailyHistoryOption(entry: entry)
                    let isSelected = viewModel.selectedDailyHistory?.id == entry.id
                    dateCapsuleItem(
                        dateText: info.dateText,
                        tagText: info.tagText.isEmpty ? "历史" : info.tagText,
                        isSelected: isSelected
                    ) {
                        BreezeHaptics.selection()
                        Task { await viewModel.selectDailyHistory(entry) }
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, horizontalPadding)
        }
        .scrollTargetBehavior(.viewAligned)
    }

    private func dateCapsuleItem(
        dateText: String,
        tagText: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(dateText)
                    .font(.system(size: 12, weight: .heavy).monospacedDigit())
                Text(tagText)
                    .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                    .opacity(isSelected ? 0.92 : 0.78)
            }
            .foregroundStyle(isSelected ? .white : palette.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                isSelected ? palette.coralAccent : palette.elevatedCardSurface,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }

    private var filteredHardBlockPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(palette.mintAccent)
            Text("已自动过滤 \(viewModel.dailyFilteredOutCount) 首屏蔽名单中的曲目")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(palette.mintAccent.opacity(palette.isDark ? 0.14 : 0.10), in: Capsule())
    }

    private var trackCountSummaryRow: some View {
        HStack(spacing: 8) {
            Text(isHistoryMode ? "历史歌单曲目" : "今日为你精选")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(palette.textPrimary)
            Text("\(activeSongs.count) 首")
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .foregroundStyle(palette.coralAccent)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(palette.coralAccent.opacity(palette.isDark ? 0.16 : 0.10), in: Capsule())
            Spacer()
            if isBusy && !activeSongs.isEmpty {
                ProgressView()
                    .tint(palette.coralAccent)
                    .scaleEffect(0.74)
            }
        }
    }

    private func dailySongRowCell(song: Song, orderIndex: Int) -> some View {
        DiscoverSongRow(
            song: song,
            orderIndex: orderIndex,
            isPlaying: DiscoverFormatters.isSameSong(currentSong, song),
            accentColor: palette.coralAccent,
            onTap: {
                onPlaySongs(song, activeSongs, sourceKey)
            },
            onMore: {
                onSongMoreClick(song)
            },
            onToggleFavorite: onToggleFavoriteSong.map { callback in
                { callback(song) }
            }
        )
    }

    private var loadingStateView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(palette.coralAccent)
                .scaleEffect(1.05)
            Text(isHistoryMode ? "正在翻阅历史日推档案..." : "正在为你生成今日 30 首专属推荐...")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 72)
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(palette.textTertiary)
            Text(isHistoryMode ? "该日期暂无历史日推记录" : "暂未获取到今日推荐歌曲")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
            Button {
                BreezeHaptics.lightImpact()
                Task { await performRefresh() }
            } label: {
                Text("重新加载")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(palette.coralAccent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }

    @ViewBuilder
    private func floatingHelperButtons(proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
            if let playingSongId {
                Button {
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                        proxy.scrollTo(playingSongId, anchor: .center)
                    }
                } label: {
                    Image(systemName: "scope")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(palette.coralAccent)
                        .frame(width: 42, height: 42)
                        .background(.ultraThinMaterial, in: Circle())
                        .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("定位当前播放歌曲")
            }

            BreezeFloatingScrollToTopButton(
                isVisible: isScrolled,
                accentColor: palette.coralAccent
            ) {
                BreezeHaptics.selection()
                withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                    proxy.scrollTo(Self.topAnchorId, anchor: .top)
                }
            }
        }
        .padding(.trailing, 18)
        .padding(.bottom, 102)
    }

    // MARK: - Actions

    private func performRefresh() async {
        if let entry = viewModel.selectedDailyHistory {
            await viewModel.selectDailyHistory(entry)
        } else {
            await viewModel.loadDailyRecommend(forceRefresh: true)
            await viewModel.loadDailyHistoryEntries(force: false)
        }
    }

    private func playAllSongs() {
        guard let first = activeSongs.first else { return }
        BreezeHaptics.mediumImpact()
        onPlaySongs(first, activeSongs, sourceKey)
    }

    private func shufflePlaySongs() {
        guard !activeSongs.isEmpty else { return }
        let shuffled = activeSongs.shuffled()
        guard let first = shuffled.first else { return }
        BreezeHaptics.mediumImpact()
        onPlaySongs(first, shuffled, sourceKey)
    }

    private func collectAllAction() {
        guard !activeSongs.isEmpty else { return }
        BreezeHaptics.mediumImpact()
        if let onCollectAllSongs {
            onCollectAllSongs(activeSongs)
        } else {
            collectedNotice = "已准备收藏 \(activeSongs.count) 首日推歌曲"
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                collectedNotice = nil
            }
        }
    }
}

// MARK: - iOS 17 / 18 Adaptive Scroll State Helper

private struct DailyScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private extension View {
    @ViewBuilder
    func trackDailyScrollState(isScrolled: Binding<Bool>) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y > 40
            } action: { _, newValue in
                if isScrolled.wrappedValue != newValue {
                    isScrolled.wrappedValue = newValue
                }
            }
        } else {
            self.onPreferenceChange(DailyScrollOffsetPreferenceKey.self) { minY in
                let next = minY < -40
                if isScrolled.wrappedValue != next {
                    isScrolled.wrappedValue = next
                }
            }
        }
    }
}
