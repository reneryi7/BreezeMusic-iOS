import BreezeCore
import BreezeDesignSystem
import SwiftUI

// MARK: - 1. Official 65 Top Ranks Square & Detail View

/// 65 席官方巅峰榜 5 大分类广场 + 榜单详情页（6 年历史期数回溯 · 排名升降趋势 / NEW 徽章 · 无上限增量分页 · 全部播放）。
public struct RankSquareAndDetailView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeBottomContentInset) private var bottomContentInset
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: DiscoverViewModel
    public var initialRankId: Int?
    public var currentSong: Song?
    public var onBack: (() -> Void)?
    public var onPlaySongs: (Song, [Song], String) -> Void
    public var onSongMoreClick: (Song) -> Void

    // Mode & Square State
    @State private var activeRankId: Int?
    @State private var enteredFromSquare: Bool = false
    @State private var hasAppliedInitialRank: Bool = false
    @State private var selectedSquareCategory: String = "全部"
    @State private var squareSearchText: String = ""
    @State private var loadingPlayRankId: Int?
    @State private var squareRefreshing: Bool = false
    @State private var squareRefreshGeneration: Int = 0

    // Detail State (Unlimited Paging + 6-Year Archive + Trends)
    @State private var detailSongs: [Song] = []
    @State private var detailTrends: [String: RankSongTrend] = [:]
    @State private var detailPage: Int = 0
    @State private var detailHasMore: Bool = false
    @State private var detailLoading: Bool = false
    @State private var detailLoadingMore: Bool = false
    @State private var detailSearchText: String = ""
    @State private var detailIntroExpanded: Bool = false
    @State private var detailLoadGeneration: Int = 0

    // 6-Year Volume Archive State
    @State private var selectedVolume: RankVolumeItem?
    @State private var volumeGroups: [RankVolumeYearGroup] = []
    @State private var volumesLoading: Bool = false
    @State private var showVolumeArchiveSheet: Bool = false
    @State private var showAllRanksPickerSheet: Bool = false

    private static let topAnchorId = "rank_screen_top_anchor"
    private static let detailPageSize = 100

    public init(
        viewModel: DiscoverViewModel,
        initialRankId: Int? = nil,
        currentSong: Song? = nil,
        onBack: (() -> Void)? = nil,
        onPlaySongs: @escaping (Song, [Song], String) -> Void,
        onSongMoreClick: @escaping (Song) -> Void = { _ in }
    ) {
        self.viewModel = viewModel
        self.initialRankId = initialRankId
        self.currentSong = currentSong
        self.onBack = onBack
        self.onPlaySongs = onPlaySongs
        self.onSongMoreClick = onSongMoreClick
    }

    // MARK: - Computed Properties

    private var currentRank: RankItem? {
        guard let activeRankId else { return nil }
        return viewModel.ranks.first(where: { $0.rankId == activeRankId })
            ?? RankItem(rankId: activeRankId, rankName: "巅峰热榜", coverUrl: "", updateFrequency: "每日更新")
    }

    private var activeDetailAccent: Color {
        guard let rank = currentRank else { return palette.amberAccent }
        return DiscoverFormatters.rankAccentColor(for: rank, palette: palette)
    }

    private var filteredSquareRanks: [RankItem] {
        let byCategory: [RankItem]
        if selectedSquareCategory == "全部" {
            byCategory = viewModel.ranks
        } else {
            byCategory = viewModel.ranks.filter {
                ($0.category.isEmpty ? "特色分类" : $0.category) == selectedSquareCategory
            }
        }
        let q = squareSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return byCategory }
        return byCategory.filter { rank in
            rank.rankName.lowercased().contains(q)
                || rank.category.lowercased().contains(q)
                || rank.topSongsPreview.contains(where: { $0.lowercased().contains(q) })
        }
    }

    private var filteredDetailSongs: [Song] {
        let q = detailSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return detailSongs }
        return detailSongs.filter {
            $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
                || $0.album.lowercased().contains(q)
        }
    }

    private var quickSwitchSiblingRanks: [RankItem] {
        guard let rank = currentRank else { return [] }
        let targetCat = rank.category.isEmpty ? "官方热榜" : rank.category
        var siblings = viewModel.ranks.filter { ($0.category.isEmpty ? "官方热榜" : $0.category) == targetCat }
        if siblings.isEmpty {
            siblings = viewModel.ranks
        }
        if !siblings.contains(where: { $0.rankId == rank.rankId }) {
            siblings.insert(rank, at: 0)
        }
        return siblings
    }

    private var detailSourceKey: String {
        let id = activeRankId ?? 0
        let vol = selectedVolume?.volId ?? 0
        let q = detailSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? "rank:\(id):v\(vol)" : "rank:\(id):v\(vol):\(q)"
    }

    // MARK: - Body

    public var body: some View {
        BreezeStageBackground {
            ZStack {
                VStack(spacing: 0) {
                    topNavigationBar
                    if let rank = currentRank {
                        rankDetailContent(rank: rank)
                    } else {
                        rankSquareContent
                    }
                }

                if let toast = viewModel.toastMessage {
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
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await bootstrapRanks()
        }
        .sheet(isPresented: $showVolumeArchiveSheet) {
            rankVolumeArchiveSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAllRanksPickerSheet) {
            allRanksQuickSwitchSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Top Navigation Bar

    private var topNavigationBar: some View {
        let isDetail = currentRank != nil
        let accent = isDetail ? activeDetailAccent : palette.amberAccent

        return HStack(spacing: 10) {
            Button {
                BreezeHaptics.selection()
                if isDetail && enteredFromSquare {
                    withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                        activeRankId = nil
                        enteredFromSquare = false
                    }
                } else if let onBack {
                    onBack()
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 44, height: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
            .accessibilityLabel("返回")
            .accessibilityIdentifier("breeze.rank.back")

            Text(isDetail ? (currentRank?.rankName ?? "巅峰榜单") : "巅峰榜单")
                .font(.system(size: 19, weight: .heavy, design: .rounded))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 6)

            if isDetail {
                Button {
                    BreezeHaptics.lightImpact()
                    if let rank = currentRank {
                        Task { await loadRankDetail(rank: rank, volume: selectedVolume, forceRefresh: true) }
                    }
                } label: {
                    BreezeFluidRefreshIcon(
                        tint: accent,
                        isRefreshing: detailLoading,
                        spinTrigger: detailLoadGeneration,
                        size: 18
                    )
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                .disabled(detailLoading)
                .accessibilityLabel("刷新榜单")

                Button {
                    BreezeHaptics.selection()
                    showAllRanksPickerSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 12, weight: .bold))
                        Text("全部榜单")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(accent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
            } else {
                Button {
                    BreezeHaptics.lightImpact()
                    squareRefreshGeneration &+= 1
                    Task {
                        squareRefreshing = true
                        await viewModel.loadRankList(forceRefresh: true)
                        squareRefreshing = false
                    }
                } label: {
                    BreezeFluidRefreshIcon(
                        tint: palette.amberAccent,
                        isRefreshing: squareRefreshing,
                        spinTrigger: squareRefreshGeneration,
                        size: 18
                    )
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                .disabled(squareRefreshing)
                .accessibilityLabel("刷新榜单广场")
            }
        }
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    // MARK: - Mode A: 65-Chart 5-Category Rank Square

    private var rankSquareContent: some View {
        let columns: [GridItem] = {
            let count = adaptiveLayout.gridColumnCount >= 3 ? 3 : (adaptiveLayout.useTwoColumnSongOrCardGrid ? 2 : 1)
            return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
        }()

        let squareTabs: [BreezeSlidingCategoryTabItem<String>] = viewModel.rankCategories.map { category in
            let accent = category == "全部"
                ? palette.amberAccent
                : DiscoverFormatters.rankCategoryAccentColor(category, palette: palette)
            return BreezeSlidingCategoryTabItem(
                key: category,
                label: category,
                accentColor: accent
            )
        }

        return ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 14) {
                // Search inside 65 official charts (1:1 Android Rounded Floating Capsule)
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.textTertiary)
                    TextField("搜索榜单名称...", text: $squareSearchText)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.textPrimary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !squareSearchText.isEmpty {
                        Button {
                            squareSearchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(palette.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 15)
                .frame(height: 46)
                .background(palette.cardSurface, in: Capsule(style: .continuous))
                .shadow(
                    color: palette.isDark ? .clear : Color(rgbHex: 0x0F1D33, alpha: 0.045),
                    radius: 10,
                    x: 0,
                    y: 3
                )
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

                // 5 Official Categories + All Open Colorful Sliding Tabs (1:1 Android)
                if !squareTabs.isEmpty {
                    VStack(spacing: 0) {
                        BreezeSlidingCategoryTabs(
                            tabs: squareTabs,
                            selectedKey: selectedSquareCategory,
                            itemSpacing: 20,
                            fontSize: 14,
                            indicatorWidth: 18,
                            scrollable: true,
                            onSelectTab: { category in
                                withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)) {
                                    selectedSquareCategory = category
                                }
                            }
                        )
                        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

                        Rectangle()
                            .fill(palette.textPrimary.opacity(0.06))
                            .frame(height: 0.5)
                            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                    }
                }

                if viewModel.ranks.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(palette.amberAccent)
                        Text("正在同步 65 席官方权威巅峰榜...")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 76)
                } else if filteredSquareRanks.isEmpty {
                    Text("没有找到匹配「\(squareSearchText)」的榜单")
                        .font(.system(size: 13.5))
                        .foregroundStyle(palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(filteredSquareRanks) { rank in
                            DiscoverRankCardView(
                                rank: rank,
                                isLoadingPlay: loadingPlayRankId == rank.rankId,
                                onTapCard: {
                                    enteredFromSquare = true
                                    openRankDetail(rank)
                                },
                                onTapPlay: {
                                    Task { await quickPlayRankFromSquare(rank) }
                                }
                            )
                        }
                    }
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, bottomContentInset + 16)
        }
        .breezeSoftBottomScrollEdge()
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await viewModel.loadRankList(forceRefresh: true)
        }
    }

    // MARK: - Mode B: Rank Detail (iPad Two-Pane vs Compact Single-Pane)

    @ViewBuilder
    private func rankDetailContent(rank: RankItem) -> some View {
        if adaptiveLayout.useTwoPaneDetailLayout {
            rankDetailTwoPaneLayout(rank: rank)
        } else {
            rankDetailSinglePaneLayout(rank: rank)
        }
    }

    private func rankDetailTwoPaneLayout(rank: RankItem) -> some View {
        let accent = activeDetailAccent
        return HStack(alignment: .top, spacing: 24) {
            // Left Fixed Rank Summary Board + Sibling Quick Switch
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    let cover = rank.coverUrl.isEmpty ? (detailSongs.first?.coverUrl ?? "") : rank.coverUrl
                    DiscoverArtworkView(
                        urlString: cover,
                        size: 146,
                        cornerRadius: 26,
                        fallbackIcon: "chart.bar.fill",
                        fallbackTint: accent
                    )
                    .shadow(color: accent.opacity(0.26), radius: 12, x: 0, y: 6)

                    VStack(spacing: 5) {
                        Text("\(rank.category.isEmpty ? "官方热榜" : rank.category) · \(rank.updateFrequency)")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(accent)
                        Text(rank.rankName)
                            .font(.system(size: 20, weight: .heavy))
                            .foregroundStyle(palette.textPrimary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }

                    rankMetaBadgesRow(rank: rank, accent: accent)

                    if !rank.intro.isEmpty {
                        Text(rank.intro)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(detailIntroExpanded ? nil : 3)
                            .multilineTextAlignment(.center)
                            .onTapGesture {
                                withAnimation { detailIntroExpanded.toggle() }
                            }
                    }

                    // Play All + 6-Year Archive Buttons
                    VStack(spacing: 9) {
                        Button {
                            playAllDetailSongs()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13.5, weight: .bold))
                                Text("播放全部（\(filteredDetailSongs.count)）")
                                    .font(.system(size: 14, weight: .heavy))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(accent, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(filteredDetailSongs.isEmpty)

                        volumeArchiveTriggerButton(rank: rank, accent: accent, fullWidth: true)
                    }

                    if quickSwitchSiblingRanks.count > 1 {
                        Divider().overlay(palette.divider)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("同分类快捷切榜（\(quickSwitchSiblingRanks.count)）")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(palette.textSecondary)
                            siblingRanksHorizontalStrip(rank: rank, accent: accent, horizontalPadding: 0)
                        }
                    }
                }
                .padding(20)
            }
            .frame(width: 312)
            .frame(maxHeight: .infinity)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.bottom, 96)

            // Right Independent 2-Column Scrollable Song List with Unlimited Pagination
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        Color.clear
                            .frame(height: 1)
                            .id(Self.topAnchorId)

                        detailSearchBar

                        rankDetailSongsCollection(rank: rank, accent: accent, twoColumns: true)
                    }
                    .padding(.bottom, bottomContentInset + 16)
                }
                .breezeSoftBottomScrollEdge()
                .scrollDismissesKeyboard(.interactively)
                .refreshable {
                    await loadRankDetail(rank: rank, volume: selectedVolume, forceRefresh: true)
                }
                .onChange(of: rank.rankId) { _, _ in
                    proxy.scrollTo(Self.topAnchorId, anchor: .top)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
        .padding(.top, 4)
    }

    private func rankDetailSinglePaneLayout(rank: RankItem) -> some View {
        let accent = activeDetailAccent
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Color.clear
                        .frame(height: 1)
                        .id(Self.topAnchorId)

                    if quickSwitchSiblingRanks.count > 1 {
                        siblingRanksHorizontalStrip(
                            rank: rank,
                            accent: accent,
                            horizontalPadding: adaptiveLayout.horizontalContentPadding
                        )
                    }

                    compactRankHeroHeader(rank: rank, accent: accent)
                        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

                    detailSearchBar
                        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

                    rankDetailSongsCollection(
                        rank: rank,
                        accent: accent,
                        twoColumns: adaptiveLayout.useTwoColumnSongOrCardGrid
                    )
                    .padding(.horizontal, max(6, adaptiveLayout.horizontalContentPadding - 8))
                }
                .frame(maxWidth: adaptiveLayout.singleColumnMaxWidth ?? .infinity, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
                .padding(.bottom, bottomContentInset + 16)
            }
            .breezeSoftBottomScrollEdge()
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                await loadRankDetail(rank: rank, volume: selectedVolume, forceRefresh: true)
            }
            .onChange(of: rank.rankId) { _, _ in
                withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                    proxy.scrollTo(Self.topAnchorId, anchor: .top)
                }
            }
        }
    }

    private func compactRankHeroHeader(rank: RankItem, accent: Color) -> some View {
        let cover = rank.coverUrl.isEmpty ? (detailSongs.first?.coverUrl ?? "") : rank.coverUrl
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 15) {
                DiscoverArtworkView(
                    urlString: cover,
                    size: 92,
                    cornerRadius: 20,
                    fallbackIcon: "chart.bar.fill",
                    fallbackTint: accent
                )
                .shadow(color: accent.opacity(0.24), radius: 10, x: 0, y: 4)

                VStack(alignment: .leading, spacing: 6) {
                    Text(rank.rankName)
                        .font(.system(size: 19, weight: .heavy))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(2)

                    rankMetaBadgesRow(rank: rank, accent: accent)

                    HStack(spacing: 8) {
                        Button {
                            playAllDetailSongs()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 12, weight: .bold))
                                Text("播放全部")
                                    .font(.system(size: 13, weight: .heavy))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8.5)
                            .background(accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(filteredDetailSongs.isEmpty)

                        volumeArchiveTriggerButton(rank: rank, accent: accent, fullWidth: false)
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !rank.intro.isEmpty {
                Text(rank.intro)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(detailIntroExpanded ? nil : 2)
                    .onTapGesture {
                        withAnimation { detailIntroExpanded.toggle() }
                    }
            }
        }
    }

    private func rankMetaBadgesRow(rank: RankItem, accent: Color) -> some View {
        HStack(spacing: 6) {
            Text(rank.updateFrequency.isEmpty ? "每日更新" : rank.updateFrequency)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(accent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())

            if rank.isCityRank {
                Text("本地热歌")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(palette.mintAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.mintAccent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())
            }

            if !detailSongs.isEmpty {
                Text("已载 \(detailSongs.count)\(detailHasMore ? "+" : "") 首")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(palette.textSecondary)
            }
        }
    }

    private func volumeArchiveTriggerButton(rank: RankItem, accent: Color, fullWidth: Bool) -> some View {
        let labelText: String = {
            if let vol = selectedVolume {
                return "\(vol.year) · \(vol.volName)"
            }
            return rank.isVol ? "6年历史期数" : "往期回顾"
        }()

        return Button {
            BreezeHaptics.selection()
            openVolumeArchivePicker(for: rank)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .bold))
                Text(labelText)
                    .font(.system(size: 12.5, weight: .bold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
            }
            .foregroundStyle(selectedVolume != nil ? .white : accent)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.horizontal, 12)
            .padding(.vertical, fullWidth ? 11 : 8.5)
            .background(
                selectedVolume != nil
                    ? accent
                    : accent.opacity(palette.isDark ? 0.16 : 0.11),
                in: RoundedRectangle(cornerRadius: fullWidth ? 14 : 999, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择榜单历史期数")
    }

    private func siblingRanksHorizontalStrip(rank: RankItem, accent: Color, horizontalPadding: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 7) {
                ForEach(quickSwitchSiblingRanks) { sibling in
                    let isSelected = sibling.rankId == rank.rankId
                    Button {
                        BreezeHaptics.selection()
                        openRankDetail(sibling)
                    } label: {
                        Text(sibling.rankName)
                            .font(.system(size: 12.5, weight: isSelected ? .heavy : .semibold))
                            .foregroundStyle(isSelected ? .white : palette.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6.5)
                            .background(
                                isSelected ? accent : palette.elevatedCardSurface,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, horizontalPadding)
        }
        .scrollTargetBehavior(.viewAligned)
    }

    private var detailSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.textTertiary)
            TextField("榜内搜索歌名、歌手或专辑", text: $detailSearchText)
                .font(.system(size: 13.5))
                .foregroundStyle(palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !detailSearchText.isEmpty {
                Button {
                    detailSearchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func rankDetailSongsCollection(rank: RankItem, accent: Color, twoColumns: Bool) -> some View {
        if detailLoading && detailSongs.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                    .tint(accent)
                Text("正在同步「\(rank.rankName)」曲目...")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 72)
        } else if filteredDetailSongs.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(palette.textTertiary)
                Text(detailSearchText.isEmpty ? "该榜单本期暂无可播歌曲" : "榜内未搜索到「\(detailSearchText)」")
                    .font(.system(size: 13.5))
                    .foregroundStyle(palette.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 64)
        } else {
            let songs = filteredDetailSongs
            let isUnfiltered = detailSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

            if twoColumns {
                let cols = [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ]
                LazyVGrid(columns: cols, spacing: 6) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                        rankSongRow(song: song, orderIndex: idx + 1, accent: accent, allSongs: songs)
                            .onAppear {
                                maybeTriggerLoadMoreDetail(
                                    index: idx,
                                    total: songs.count,
                                    isUnfiltered: isUnfiltered,
                                    rank: rank
                                )
                            }
                    }
                }
            } else {
                LazyVStack(spacing: 4) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                        rankSongRow(song: song, orderIndex: idx + 1, accent: accent, allSongs: songs)
                            .onAppear {
                                maybeTriggerLoadMoreDetail(
                                    index: idx,
                                    total: songs.count,
                                    isUnfiltered: isUnfiltered,
                                    rank: rank
                                )
                            }
                    }
                }
            }

            // Unlimited Incremental Pagination Footer
            if isUnfiltered {
                HStack {
                    Spacer()
                    if detailLoadingMore {
                        HStack(spacing: 8) {
                            ProgressView()
                                .tint(accent)
                                .scaleEffect(0.8)
                            Text("正在加载更多榜单曲目...")
                                .font(.system(size: 12.5))
                                .foregroundStyle(palette.textSecondary)
                        }
                    } else if detailHasMore {
                        Button {
                            Task { await loadNextRankDetailPage(rank: rank) }
                        } label: {
                            Text("加载更多排名（当前已载 \(detailSongs.count) 首）")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    } else if !detailSongs.isEmpty {
                        Text("— 已完整呈现本期共 \(detailSongs.count) 首曲目 —")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.textTertiary)
                    }
                    Spacer()
                }
                .padding(.vertical, 16)
            }
        }
    }

    private func rankSongRow(
        song: Song,
        orderIndex: Int,
        accent: Color,
        allSongs: [Song]
    ) -> some View {
        let trend = lookupTrend(for: song)
        let reason = (trend?.recommendReason.isEmpty == false) ? trend?.recommendReason : nil
        return DiscoverSongRow(
            song: song,
            orderIndex: orderIndex,
            isPlaying: DiscoverFormatters.isSameSong(currentSong, song),
            accentColor: accent,
            reasonBadge: reason,
            trend: trend,
            onTap: {
                onPlaySongs(song, allSongs, detailSourceKey)
            },
            onMore: {
                onSongMoreClick(song)
            }
        )
    }

    // MARK: - Sheets (6-Year Volume Archive & All 65 Charts Picker)

    private var rankVolumeArchiveSheet: some View {
        let accent = activeDetailAccent
        return NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Button {
                        BreezeHaptics.selection()
                        showVolumeArchiveSheet = false
                        selectedVolume = nil
                        if let rank = currentRank {
                            Task { await loadRankDetail(rank: rank, volume: nil, forceRefresh: false) }
                        }
                    } label: {
                        HStack {
                            Image(systemName: "sparkles")
                                .font(.system(size: 13.5, weight: .bold))
                            Text("最新一期（实时同步）")
                                .font(.system(size: 14, weight: .heavy))
                            Spacer()
                            if selectedVolume == nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 16))
                            }
                        }
                        .foregroundStyle(selectedVolume == nil ? .white : palette.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            selectedVolume == nil ? accent : palette.elevatedCardSurface,
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)

                    if volumesLoading && volumeGroups.isEmpty {
                        VStack(spacing: 10) {
                            ProgressView()
                                .tint(accent)
                            Text("正在检索近 6 年历史期数档案...")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 44)
                    } else if volumeGroups.isEmpty {
                        Text("当前榜单暂未开放往期历史归档")
                            .font(.system(size: 13.5))
                            .foregroundStyle(palette.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
                    } else {
                        let cols = [GridItem(.adaptive(minimum: 116), spacing: 8)]
                        ForEach(volumeGroups) { group in
                            VStack(alignment: .leading, spacing: 9) {
                                HStack(spacing: 6) {
                                    Text("\(group.year) 年")
                                        .font(.system(size: 14.5, weight: .heavy).monospacedDigit())
                                        .foregroundStyle(palette.textPrimary)
                                    Text("\(group.volumes.count) 期")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(accent)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(accent.opacity(0.14), in: Capsule())
                                }

                                LazyVGrid(columns: cols, spacing: 8) {
                                    ForEach(group.volumes) { vol in
                                        let isSelected = selectedVolume?.volId == vol.volId
                                        Button {
                                            BreezeHaptics.selection()
                                            showVolumeArchiveSheet = false
                                            selectedVolume = vol
                                            if let rank = currentRank {
                                                Task { await loadRankDetail(rank: rank, volume: vol, forceRefresh: false) }
                                            }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(vol.volName.isEmpty ? "第 \(vol.volId) 期" : vol.volName)
                                                    .font(.system(size: 12.5, weight: isSelected ? .heavy : .semibold))
                                                    .lineLimit(1)
                                                if !vol.dateText.isEmpty {
                                                    Text(vol.dateText)
                                                        .font(.system(size: 10.5).monospacedDigit())
                                                        .opacity(isSelected ? 0.88 : 0.68)
                                                        .lineLimit(1)
                                                }
                                            }
                                            .foregroundStyle(isSelected ? .white : palette.textPrimary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 9)
                                            .background(
                                                isSelected ? accent : palette.elevatedCardSurface,
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .background(palette.sheetSurface.ignoresSafeArea())
            .navigationTitle("6 年历史期数回溯")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showVolumeArchiveSheet = false }
                }
            }
        }
    }

    private var allRanksQuickSwitchSheet: some View {
        let grouped = groupRanksByCategory(viewModel.ranks)
        let cols = [GridItem(.adaptive(minimum: 140), spacing: 10)]

        return NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Button {
                        BreezeHaptics.selection()
                        showAllRanksPickerSheet = false
                        withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                            activeRankId = nil
                            enteredFromSquare = false
                        }
                    } label: {
                        HStack {
                            Image(systemName: "square.grid.2x2.fill")
                                .font(.system(size: 14, weight: .bold))
                            Text("返回 65 席榜单广场总览")
                                .font(.system(size: 14, weight: .heavy))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(palette.amberAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            palette.amberAccent.opacity(palette.isDark ? 0.16 : 0.11),
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)

                    ForEach(grouped, id: \.category) { section in
                        let catAccent = DiscoverFormatters.rankCategoryAccentColor(section.category, palette: palette)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Text(section.category)
                                    .font(.system(size: 14, weight: .heavy))
                                    .foregroundStyle(palette.textPrimary)
                                Text("\(section.ranks.count)")
                                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                                    .foregroundStyle(catAccent)
                            }

                            LazyVGrid(columns: cols, spacing: 9) {
                                ForEach(section.ranks) { rank in
                                    let isSelected = rank.rankId == activeRankId
                                    Button {
                                        BreezeHaptics.selection()
                                        showAllRanksPickerSheet = false
                                        openRankDetail(rank)
                                    } label: {
                                        HStack(spacing: 8) {
                                            DiscoverArtworkView(
                                                urlString: rank.coverUrl,
                                                size: 36,
                                                cornerRadius: 9,
                                                fallbackIcon: "chart.bar.fill",
                                                fallbackTint: catAccent
                                            )
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(rank.rankName)
                                                    .font(.system(size: 12.5, weight: isSelected ? .heavy : .semibold))
                                                    .foregroundStyle(isSelected ? .white : palette.textPrimary)
                                                    .lineLimit(1)
                                                Text(rank.updateFrequency)
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(isSelected ? .white.opacity(0.84) : palette.textTertiary)
                                                    .lineLimit(1)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .padding(8)
                                        .background(
                                            isSelected ? catAccent : palette.elevatedCardSurface,
                                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .background(palette.sheetSurface.ignoresSafeArea())
            .navigationTitle("全部官方巅峰榜（\(viewModel.ranks.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showAllRanksPickerSheet = false }
                }
            }
        }
    }

    // MARK: - Actions & Paging Orchestration

    private func bootstrapRanks() async {
        viewModel.bootstrapIfNeeded()
        await viewModel.loadRankList(forceRefresh: false)
        if !hasAppliedInitialRank {
            hasAppliedInitialRank = true
            if let initialRankId {
                activeRankId = initialRankId
                enteredFromSquare = false
                if let rank = currentRank {
                    await loadRankDetail(rank: rank, volume: nil, forceRefresh: false)
                }
            }
        }
    }

    private func openRankDetail(_ rank: RankItem) {
        activeRankId = rank.rankId
        selectedVolume = nil
        volumeGroups = []
        detailSearchText = ""
        detailIntroExpanded = false
        Task {
            await loadRankDetail(rank: rank, volume: nil, forceRefresh: false)
        }
    }

    private func openVolumeArchivePicker(for rank: RankItem) {
        showVolumeArchiveSheet = true
        guard volumeGroups.isEmpty && !volumesLoading else { return }
        volumesLoading = true
        Task {
            let loaded = await viewModel.loadRankVolumes(rankId: rank.rankId, apiRankType: rank.apiRankType)
            if activeRankId == rank.rankId {
                volumeGroups = loaded
            }
            volumesLoading = false
        }
    }

    private func loadRankDetail(
        rank: RankItem,
        volume: RankVolumeItem?,
        forceRefresh: Bool
    ) async {
        detailLoadGeneration &+= 1
        let gen = detailLoadGeneration
        let volId = volume?.volId

        if !forceRefresh {
            let cached = viewModel.cachedRankSongs(rankId: rank.rankId, volId: volId)
            let cachedTrends = viewModel.cachedRankTrends(rankId: rank.rankId, volId: volId ?? 0)
            if !cached.isEmpty {
                detailSongs = cached
                detailTrends = cachedTrends
                detailPage = max(1, (cached.count + Self.detailPageSize - 1) / Self.detailPageSize)
                detailHasMore = cached.count >= Self.detailPageSize
                detailLoading = false
                return
            }
        }

        detailSongs = []
        detailTrends = [:]
        detailPage = 0
        detailHasMore = false
        detailLoading = true

        let page1 = await viewModel.loadRankSongsPage(
            rankId: rank.rankId,
            page: 1,
            pageSize: Self.detailPageSize,
            volId: volId,
            apiRankType: rank.apiRankType
        )
        guard detailLoadGeneration == gen else { return }
        detailSongs = page1.songs
        detailTrends = page1.trends
        detailPage = 1
        detailHasMore = page1.hasMore
        detailLoading = false
    }

    private func maybeTriggerLoadMoreDetail(
        index: Int,
        total: Int,
        isUnfiltered: Bool,
        rank: RankItem
    ) {
        guard isUnfiltered,
              detailHasMore,
              !detailLoading,
              !detailLoadingMore,
              index >= max(0, total - 10) else {
            return
        }
        Task { await loadNextRankDetailPage(rank: rank) }
    }

    private func loadNextRankDetailPage(rank: RankItem) async {
        guard detailHasMore, !detailLoadingMore else { return }
        let gen = detailLoadGeneration
        let nextPage = detailPage + 1
        detailLoadingMore = true
        defer {
            if detailLoadGeneration == gen {
                detailLoadingMore = false
            }
        }

        let resp = await viewModel.loadRankSongsPage(
            rankId: rank.rankId,
            page: nextPage,
            pageSize: Self.detailPageSize,
            volId: selectedVolume?.volId,
            apiRankType: rank.apiRankType
        )
        guard detailLoadGeneration == gen else { return }

        var seenIds = Set(detailSongs.map(\.id))
        let uniqueNew = resp.songs.filter { seenIds.insert($0.id).inserted }
        if !uniqueNew.isEmpty {
            detailSongs.append(contentsOf: uniqueNew)
            detailPage = nextPage
            detailHasMore = resp.hasMore
        } else {
            detailHasMore = false
        }
        if !resp.trends.isEmpty {
            detailTrends.merge(resp.trends) { _, latest in latest }
        }
    }

    private func quickPlayRankFromSquare(_ rank: RankItem) async {
        loadingPlayRankId = rank.rankId
        defer {
            if loadingPlayRankId == rank.rankId {
                loadingPlayRankId = nil
            }
        }
        let songs = await viewModel.loadRankSongsForPlayback(
            rankId: rank.rankId,
            apiRankType: rank.apiRankType
        )
        if let first = songs.first {
            onPlaySongs(first, songs, "rank:\(rank.rankId)")
        } else {
            viewModel.showToast("「\(rank.rankName)」暂未拉取到可播曲目")
        }
    }

    private func playAllDetailSongs() {
        guard let first = filteredDetailSongs.first else { return }
        BreezeHaptics.mediumImpact()
        onPlaySongs(first, filteredDetailSongs, detailSourceKey)
    }

    private func lookupTrend(for song: Song) -> RankSongTrend? {
        if let hit = detailTrends[song.id] { return hit }
        if !song.hash.isEmpty, let hit = detailTrends[song.hash.lowercased()] { return hit }
        if !song.hash.isEmpty, let hit = detailTrends[song.hash.uppercased()] { return hit }
        return nil
    }

    private func groupRanksByCategory(_ items: [RankItem]) -> [(category: String, ranks: [RankItem])] {
        var map: [String: [RankItem]] = [:]
        for item in items {
            let cat = item.category.isEmpty ? "特色分类" : item.category
            map[cat, default: []].append(item)
        }
        let orderedCats = DiscoverViewModel.officialRankCategoryOrder.filter { map[$0] != nil }
            + map.keys.filter { !DiscoverViewModel.officialRankCategoryOrder.contains($0) }.sorted()
        return orderedCats.map { ($0, map[$0] ?? []) }
    }
}

// MARK: - 2. New Song Express View (4 Languages + Native Pinned Sticky Timeline + Curtain Collapse)

/// 「新歌速递」（华语 / 欧美 / 日语 / 韩语四大精准语种切换 · `LazyVStack(pinnedViews: [.sectionHeaders])` 原生吸顶日期时间轴 · 一键全部展开/折叠柔顺卷帘动效）。
public struct NewSongExpressView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeBottomContentInset) private var bottomContentInset
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: DiscoverViewModel
    public var initialLanguage: NewSongLanguage?
    public var currentSong: Song?
    public var onBack: (() -> Void)?
    public var onPlaySongs: (Song, [Song], String) -> Void
    public var onSongMoreClick: (Song) -> Void

    @State private var hasAppliedInitialLanguage: Bool = false
    @State private var refreshSpinCount: Int = 0
    @State private var isScrolled: Bool = false

    private static let topAnchorId = "new_song_express_top_anchor"
    private static let scrollSpaceName = "new_song_express_scroll_space"

    public init(
        viewModel: DiscoverViewModel,
        initialLanguage: NewSongLanguage? = nil,
        currentSong: Song? = nil,
        onBack: (() -> Void)? = nil,
        onPlaySongs: @escaping (Song, [Song], String) -> Void,
        onSongMoreClick: @escaping (Song) -> Void = { _ in }
    ) {
        self.viewModel = viewModel
        self.initialLanguage = initialLanguage
        self.currentSong = currentSong
        self.onBack = onBack
        self.onPlaySongs = onPlaySongs
        self.onSongMoreClick = onSongMoreClick
    }

    private var violetAccent: Color {
        palette.isDark ? Color(rgbHex: 0x9688FF) : palette.violetAccent
    }

    private var sourceKey: String {
        "new_song:\(viewModel.selectedNewSongLanguage.rawValue)"
    }

    private var indexedGroups: [(group: NewSongPeriodGroup, startOrder: Int)] {
        var cursor = 1
        return viewModel.currentNewSongGroups.map { group in
            let start = cursor
            cursor += group.songs.count
            return (group, start)
        }
    }

    public var body: some View {
        BreezeStageBackground {
            VStack(spacing: 0) {
                topNavigationBar
                languageTabsBar
                summaryAndCurtainControlBar

                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                                BreezeScrollTopAnchorReporter(coordinateSpaceName: Self.scrollSpaceName)
                                    .id(Self.topAnchorId)

                                if viewModel.newSongsLoading && viewModel.currentNewSongs.isEmpty {
                                    loadingPlaceholder
                                } else if viewModel.currentNewSongGroups.isEmpty {
                                    emptyPlaceholder
                                } else {
                                    ForEach(indexedGroups, id: \.group.id) { item in
                                        let group = item.group
                                        let isCollapsed = viewModel.collapsedNewSongDateKeys.contains(group.key)

                                        Section {
                                            if !isCollapsed {
                                                groupSongsContainer(group: group, startOrder: item.startOrder)
                                                    .transition(
                                                        .asymmetric(
                                                            insertion: .opacity.combined(with: .move(edge: .top)),
                                                            removal: .opacity
                                                        )
                                                    )
                                            }
                                        } header: {
                                            stickyDateTimelineHeader(group: group, isCollapsed: isCollapsed)
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: adaptiveLayout.singleColumnMaxWidth ?? .infinity, alignment: .leading)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, bottomContentInset + 16)
                        }
                        .breezeSoftBottomScrollEdge()
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 36)
                                .onEnded { value in
                                    guard value.startLocation.x > 32 else { return }
                                    let dx = value.translation.width
                                    let dy = value.translation.height
                                    guard abs(dx) > 54, abs(dx) > abs(dy) * 1.45 else { return }
                                    let langs = NewSongLanguage.allCases
                                    guard let idx = langs.firstIndex(of: viewModel.selectedNewSongLanguage) else { return }
                                    let nextIdx = dx < 0 ? min(idx + 1, langs.count - 1) : max(idx - 1, 0)
                                    guard nextIdx != idx else { return }
                                    let nextLang = langs[nextIdx]
                                    BreezeHaptics.selection()
                                    withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                                        viewModel.selectedNewSongLanguage = nextLang
                                    }
                                    Task { await viewModel.selectNewSongLanguage(nextLang, forceRefresh: false) }
                                }
                        )
                        .breezeTrackScrollThreshold(
                            isScrolled: $isScrolled,
                            threshold: 180,
                            coordinateSpaceName: Self.scrollSpaceName
                        )
                        .refreshable {
                            await viewModel.selectNewSongLanguage(
                                viewModel.selectedNewSongLanguage,
                                forceRefresh: true
                            )
                        }
                        .onChange(of: viewModel.selectedNewSongLanguage) { _, _ in
                            isScrolled = false
                            withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                                proxy.scrollTo(Self.topAnchorId, anchor: .top)
                            }
                        }

                        BreezeFloatingScrollToTopButton(
                            isVisible: isScrolled,
                            accentColor: violetAccent
                        ) {
                            BreezeHaptics.selection()
                            withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                                proxy.scrollTo(Self.topAnchorId, anchor: .top)
                            }
                        }
                        .accessibilityIdentifier("breeze.newsong.scrollToTop")
                        .padding(.trailing, 18)
                        .padding(.bottom, 102)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            viewModel.bootstrapIfNeeded()
            if !hasAppliedInitialLanguage {
                hasAppliedInitialLanguage = true
                let targetLang = initialLanguage ?? viewModel.selectedNewSongLanguage
                await viewModel.selectNewSongLanguage(targetLang, forceRefresh: false)
            } else if viewModel.currentNewSongs.isEmpty {
                await viewModel.selectNewSongLanguage(viewModel.selectedNewSongLanguage, forceRefresh: false)
            }
        }
    }

    // MARK: - Header & 4-Language Selector (1:1 Android Borderless)

    private var topNavigationBar: some View {
        HStack(spacing: 10) {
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
                    .frame(width: 44, height: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
            .accessibilityLabel("返回")
            .accessibilityIdentifier("breeze.newsong.back")

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("新歌速递")
                    .font(.system(size: 19, weight: .heavy, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                Text("/ \(DiscoverFormatters.recentSevenDayRangeText())")
                    .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(violetAccent)
            }

            Spacer()

            Button {
                BreezeHaptics.lightImpact()
                refreshSpinCount += 1
                Task {
                    await viewModel.selectNewSongLanguage(
                        viewModel.selectedNewSongLanguage,
                        forceRefresh: true
                    )
                }
            } label: {
                BreezeFluidRefreshIcon(
                    tint: violetAccent,
                    isRefreshing: viewModel.newSongsLoading,
                    spinTrigger: refreshSpinCount,
                    size: 19
                )
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
            .disabled(viewModel.newSongsLoading)
            .accessibilityLabel("刷新新歌速递")
        }
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var languageTabsBar: some View {
        let tabs: [BreezeSlidingCategoryTabItem<NewSongLanguage>] = NewSongLanguage.allCases.map { lang in
            BreezeSlidingCategoryTabItem(
                key: lang,
                label: languageDisplayTitle(lang),
                accentColor: violetAccent
            )
        }

        return VStack(spacing: 0) {
            BreezeSlidingCategoryTabs(
                tabs: tabs,
                selectedKey: viewModel.selectedNewSongLanguage,
                itemSpacing: 24,
                fontSize: 14.5,
                indicatorWidth: 20,
                scrollable: false,
                onSelectTab: { lang in
                    withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                        viewModel.selectedNewSongLanguage = lang
                    }
                    Task {
                        await viewModel.selectNewSongLanguage(lang, forceRefresh: false)
                    }
                }
            )
            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

            Rectangle()
                .fill(palette.textPrimary.opacity(0.06))
                .frame(height: 0.5)
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
        }
    }

    private var summaryAndCurtainControlBar: some View {
        let allCollapsed = viewModel.areAllNewSongDatesCollapsed
        return HStack(spacing: 10) {
            Button {
                guard let first = viewModel.currentNewSongs.first else { return }
                BreezeHaptics.mediumImpact()
                onPlaySongs(first, viewModel.currentNewSongs, sourceKey)
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        Circle()
                            .fill(violetAccent)
                            .frame(width: 34, height: 34)
                            .shadow(color: violetAccent.opacity(0.30), radius: 6, x: 0, y: 3)
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: 1)
                    }
                    Text("播放全部")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
            .disabled(viewModel.currentNewSongs.isEmpty)
            .opacity(viewModel.currentNewSongs.isEmpty ? 0.45 : 1.0)

            Spacer()

            if !viewModel.currentNewSongGroups.isEmpty {
                Button {
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.resolved(BreezeMotion.curtainCollapse, reducedMotion: reducedMotion)) {
                        viewModel.setAllNewSongDatesCollapsed(!allCollapsed)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(allCollapsed ? "展开全部日期" : "折叠全部日期")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                        Image(systemName: allCollapsed ? "chevron.down" : "chevron.up")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(violetAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6.5)
                    .background(violetAccent.opacity(palette.isDark ? 0.16 : 0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(allCollapsed ? "一键展开全部日期" : "一键折叠全部日期")
            }
        }
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
        .padding(.vertical, 9)
    }

    // MARK: - Sticky Date Timeline Header & Collapsible Rows

    private func stickyDateTimelineHeader(group: NewSongPeriodGroup, isCollapsed: Bool) -> some View {
        Button {
            BreezeHaptics.selection()
            withAnimation(BreezeMotion.resolved(BreezeMotion.curtainCollapse, reducedMotion: reducedMotion)) {
                viewModel.toggleNewSongDateCollapsed(group.key)
            }
        } label: {
            HStack(spacing: 9) {
                Capsule()
                    .fill(violetAccent)
                    .frame(width: 3.5, height: 15)

                Text(group.key.isEmpty ? group.label : group.key)
                    .font(.system(size: 14.5, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.textPrimary)

                if group.label != group.key && !group.label.isEmpty {
                    Text(group.label)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(violetAccent)
                }

                Spacer()

                HStack(spacing: 4) {
                    Text(isCollapsed ? "展开" : "收起")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(palette.textSecondary)
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                        .animation(
                            BreezeMotion.resolved(BreezeMotion.curtainCollapse, reducedMotion: reducedMotion),
                            value: isCollapsed
                        )
                }
            }
            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
            .padding(.vertical, 9)
            .background(palette.background.opacity(palette.isDark ? 0.94 : 0.96))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func groupSongsContainer(group: NewSongPeriodGroup, startOrder: Int) -> some View {
        let horizontalPad = max(6, adaptiveLayout.horizontalContentPadding - 8)
        if adaptiveLayout.useTwoColumnSongOrCardGrid {
            let cols = [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10)
            ]
            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(Array(group.songs.enumerated()), id: \.element.id) { idx, song in
                    DiscoverSongRow(
                        song: song,
                        orderIndex: startOrder + idx,
                        isPlaying: DiscoverFormatters.isSameSong(currentSong, song),
                        accentColor: violetAccent,
                        onTap: {
                            onPlaySongs(song, viewModel.currentNewSongs, sourceKey)
                        },
                        onMore: {
                            onSongMoreClick(song)
                        }
                    )
                }
            }
            .padding(.horizontal, horizontalPad)
            .padding(.bottom, 10)
            .clipped()
        } else {
            LazyVStack(spacing: 4) {
                ForEach(Array(group.songs.enumerated()), id: \.element.id) { idx, song in
                    DiscoverSongRow(
                        song: song,
                        orderIndex: startOrder + idx,
                        isPlaying: DiscoverFormatters.isSameSong(currentSong, song),
                        accentColor: violetAccent,
                        onTap: {
                            onPlaySongs(song, viewModel.currentNewSongs, sourceKey)
                        },
                        onMore: {
                            onSongMoreClick(song)
                        }
                    )
                }
            }
            .padding(.horizontal, horizontalPad)
            .padding(.bottom, 10)
            .clipped()
        }
    }

    // MARK: - Placeholders & Helpers

    private var loadingPlaceholder: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(violetAccent)
            Text("正在速递最新\(languageDisplayTitle(viewModel.selectedNewSongLanguage))发行...")
                .font(.system(size: 13))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "music.quarternote.3")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(palette.textTertiary)
            Text("暂未拉取到\(languageDisplayTitle(viewModel.selectedNewSongLanguage))新歌")
                .font(.system(size: 13.5))
                .foregroundStyle(palette.textSecondary)
            Button {
                BreezeHaptics.lightImpact()
                Task {
                    await viewModel.selectNewSongLanguage(
                        viewModel.selectedNewSongLanguage,
                        forceRefresh: true
                    )
                }
            } label: {
                Text("重新加载")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8.5)
                    .background(violetAccent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 72)
    }

    private func languageDisplayTitle(_ language: NewSongLanguage) -> String {
        switch language {
        case .chinese: return "华语"
        case .western: return "欧美"
        case .jpkr: return "日韩"
        case .cantonese: return "粤语"
        }
    }
}
