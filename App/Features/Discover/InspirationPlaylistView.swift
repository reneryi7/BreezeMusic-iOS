import BreezeCore
import BreezeDesignSystem
import SwiftUI

/// 独立「灵感歌单」分栏页（精选 / 场景 / 音效三大分栏 · 全出血场景抽屉 · 分组子标签浮层 · 0ms 场景本地重排 · 无限游标分页）。
public struct InspirationPlaylistView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeBottomContentInset) private var bottomContentInset
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: DiscoverViewModel
    public var initialTab: InspirationCurationTab
    public var initialSceneId: String
    public var currentSong: Song?
    public var onBack: (() -> Void)?
    public var onOpenPlaylist: (String) -> Void
    public var onPlaySongs: (Song, [Song], String) -> Void
    public var onSongMoreClick: (Song) -> Void

    @State private var hasAppliedInitialRoute: Bool = false
    @State private var refreshSpinCount: Int = 0
    @State private var showPlaylistTagDrawer: Bool = false
    @State private var showSceneCategoryDrawer: Bool = false
    @State private var showSceneSubTagDrawer: Bool = false
    @State private var showFeaturedSortPopup: Bool = false
    @State private var showSceneSortPopup: Bool = false
    @State private var showSoundEffectsInsideFeatured: Bool = false
    @State private var activeThemeForSheet: ThemePlaylistItem?
    @State private var activeThemeSongs: [Song] = []
    @State private var activeThemeLoading: Bool = false

    private static let topAnchorId = "inspiration_curation_top_anchor"

    public init(
        viewModel: DiscoverViewModel,
        initialTab: InspirationCurationTab = .featured,
        initialSceneId: String = "",
        currentSong: Song? = nil,
        onBack: (() -> Void)? = nil,
        onOpenPlaylist: @escaping (String) -> Void,
        onPlaySongs: @escaping (Song, [Song], String) -> Void,
        onSongMoreClick: @escaping (Song) -> Void = { _ in }
    ) {
        self.viewModel = viewModel
        self.initialTab = initialTab
        self.initialSceneId = initialSceneId
        self.currentSong = currentSong
        self.onBack = onBack
        self.onOpenPlaylist = onOpenPlaylist
        self.onPlaySongs = onPlaySongs
        self.onSongMoreClick = onSongMoreClick
    }

    // MARK: - Computed Context & Layout Metrics

    private var activeTabAccent: Color {
        tabAccentColor(for: viewModel.inspirationTab)
    }

    private func tabAccentColor(for tab: InspirationCurationTab) -> Color {
        switch tab {
        case .featured: return palette.brandPrimary
        case .scenes: return palette.mintAccent
        case .soundEffects: return palette.violetAccent
        }
    }

    private var activePlaylistTagName: String {
        viewModel.playlistTags.first(where: { $0.id == viewModel.selectedPlaylistTagId })?.name ?? ""
    }

    /// 顶栏动态上下文副标题联动（如 `/ 粤语`、`/ 运动 · 跑步`、`/ 官方蝰蛇音效`）。
    private var dynamicTopSubtitle: String {
        switch viewModel.inspirationTab {
        case .featured:
            if viewModel.featuredSubMode == .theme {
                return "主题策划"
            }
            if viewModel.selectedPlaylistTagId == 0 {
                return InspirationCurationTab.featured.subtitle
            }
            if viewModel.selectedPlaylistTagId == 11292 {
                return "Hi-Res"
            }
            return activePlaylistTagName.isEmpty ? InspirationCurationTab.featured.subtitle : activePlaylistTagName
        case .scenes:
            if let scene = viewModel.activeSceneCategory, let subTag = viewModel.activeSceneSubTag {
                let shortName = scene.name.hasSuffix("专区")
                    ? String(scene.name.dropLast(2))
                    : scene.name
                let cleanScene = shortName.isEmpty ? scene.name : shortName
                return "\(cleanScene) · \(subTag.name)"
            }
            if let scene = viewModel.activeSceneCategory {
                return scene.name
            }
            return InspirationCurationTab.scenes.subtitle
        case .soundEffects:
            return InspirationCurationTab.soundEffects.subtitle
        }
    }

    private var playlistGridColumnCount: Int {
        let width = adaptiveLayout.windowSize.width
        if width >= 920 { return 5 }
        if adaptiveLayout.isLargeScreenDevice || width >= 600 { return 4 }
        return 3
    }

    private var playlistGridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: playlistGridColumnCount)
    }

    private var isActiveTabLoading: Bool {
        switch viewModel.inspirationTab {
        case .featured: return viewModel.curationPlaylistsLoading
        case .scenes: return viewModel.curationScenesLoading
        case .soundEffects: return viewModel.effectPlaylistsLoading
        }
    }

    /// 用于监听分类/子标签/排序变化，自动滚回顶部。
    private var scrollResetToken: String {
        "\(viewModel.inspirationTab.rawValue)|\(viewModel.featuredSubMode.rawValue)|\(viewModel.selectedPlaylistTagId)|\(viewModel.selectedPlaylistSort.rawValue)|\(viewModel.selectedSceneId)|\(viewModel.selectedSceneSubTagId)|\(viewModel.selectedSceneSort.rawValue)"
    }

    // MARK: - Body

    public var body: some View {
        BreezeStageBackground {
            VStack(spacing: 0) {
                topNavigationBar
                topTabSwitcherBar

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            Color.clear
                                .frame(height: 1)
                                .id(Self.topAnchorId)

                            switch viewModel.inspirationTab {
                            case .featured:
                                featuredTabContent
                            case .scenes:
                                scenesTabContent
                            case .soundEffects:
                                featuredTabContent
                            }
                        }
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
                                let nextTab: InspirationCurationTab = dx < 0 ? .scenes : .featured
                                guard nextTab != primarySelectedTab else { return }
                                BreezeHaptics.selection()
                                withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                                    showSoundEffectsInsideFeatured = false
                                    viewModel.inspirationTab = nextTab
                                }
                                Task { await ensureTabDataLoaded(nextTab) }
                            }
                    )
                    .refreshable {
                        await forceRefreshActiveTab()
                    }
                    .onChange(of: scrollResetToken) { _, _ in
                        withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                            proxy.scrollTo(Self.topAnchorId, anchor: .top)
                        }
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .breezeAnchoredPopupOverlay(
            isPresented: $showFeaturedSortPopup,
            width: 170,
            anchor: .topTrailing,
            edgeInsets: EdgeInsets(top: 158, leading: 16, bottom: 16, trailing: 16)
        ) { dismissPopup in
            VStack(spacing: 2) {
                ForEach(InspirationPlaylistSort.allCases) { sortOption in
                    BreezePopupMenuItemRow(
                        title: sortOption.label,
                        dotColor: palette.brandPrimary,
                        accentColor: palette.brandPrimary,
                        isSelected: viewModel.selectedPlaylistSort == sortOption
                    ) {
                        BreezeHaptics.selection()
                        dismissPopup()
                        Task { await viewModel.selectPlaylistSort(sortOption) }
                    }
                }
            }
        }
        .breezeAnchoredPopupOverlay(
            isPresented: $showSceneSortPopup,
            width: 170,
            anchor: .topTrailing,
            edgeInsets: EdgeInsets(top: 230, leading: 16, bottom: 16, trailing: 16)
        ) { dismissPopup in
            VStack(spacing: 2) {
                ForEach(InspirationSceneSort.allCases) { sortOption in
                    BreezePopupMenuItemRow(
                        title: sortOption.label,
                        dotColor: palette.mintAccent,
                        accentColor: palette.mintAccent,
                        isSelected: viewModel.selectedSceneSort == sortOption
                    ) {
                        BreezeHaptics.selection()
                        dismissPopup()
                        withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)) {
                            viewModel.selectSceneSort(sortOption)
                        }
                    }
                }
            }
        }
        .task {
            await bootstrapInspirationState()
        }
        .sheet(isPresented: $showPlaylistTagDrawer) {
            playlistTagPickerSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSceneCategoryDrawer) {
            sceneCategoryFullBleedSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSceneSubTagDrawer) {
            sceneSubTagGroupedFilterSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $activeThemeForSheet) { theme in
            themeSongsSheet(theme: theme)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Top Navigation & 2-Tab Switcher (1:1 Android: 精选 / 场景)

    private var primarySelectedTab: InspirationCurationTab {
        viewModel.inspirationTab == .scenes ? .scenes : .featured
    }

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
            .accessibilityIdentifier("breeze.inspiration.back")

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("灵感歌单")
                    .font(.system(size: 19, weight: .heavy, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Text("/ \(showSoundEffectsInsideFeatured && primarySelectedTab == .featured ? "高品音效" : dynamicTopSubtitle)")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(activeTabAccent)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                BreezeHaptics.lightImpact()
                refreshSpinCount += 1
                Task { await forceRefreshActiveTab() }
            } label: {
                BreezeFluidRefreshIcon(
                    tint: activeTabAccent,
                    isRefreshing: isActiveTabLoading,
                    spinTrigger: refreshSpinCount,
                    size: 19
                )
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
            .disabled(isActiveTabLoading)
            .accessibilityLabel("刷新灵感歌单")
        }
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var topTabSwitcherBar: some View {
        let tabs: [BreezeSlidingCategoryTabItem<InspirationCurationTab>] = [
            BreezeSlidingCategoryTabItem(key: .featured, label: "精选", accentColor: palette.brandPrimary),
            BreezeSlidingCategoryTabItem(key: .scenes, label: "场景", accentColor: palette.mintAccent)
        ]

        return BreezeSlidingCategoryTabs(
            tabs: tabs,
            selectedKey: primarySelectedTab,
            onSelectTab: { tab in
                withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                    showSoundEffectsInsideFeatured = false
                    viewModel.inspirationTab = tab
                }
                Task { await ensureTabDataLoaded(tab) }
            }
        )
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
    }

    // MARK: - 1. Featured Tab (精选分栏，内置 主题策划 / 高品音效 收纳入口)

    @ViewBuilder
    private var featuredTabContent: some View {
        featuredChannelBar
            .padding(.top, 2)

        if showSoundEffectsInsideFeatured {
            soundEffectsTabContent
        } else {
            featuredContextAndSortRow
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

            if viewModel.featuredSubMode == .theme {
                featuredThemeGridSection
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
            } else {
                featuredSpecialGridSection
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
            }
        }
    }

    private var featuredChannelBar: some View {
        let quickTags = DiscoverFormatters.selectBalancedQuickPlaylistTags(
            viewModel.playlistTags,
            limit: 8
        )
        let activeTagNotInQuick: PlaylistTagItem? = {
            guard viewModel.featuredSubMode == .special,
                  viewModel.selectedPlaylistTagId != 0,
                  viewModel.selectedPlaylistTagId != 11292,
                  !quickTags.contains(where: { $0.id == viewModel.selectedPlaylistTagId }) else {
                return nil
            }
            return viewModel.playlistTags.first(where: { $0.id == viewModel.selectedPlaylistTagId })
        }()

        return HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    channelChip(
                        title: "推荐",
                        isSelected: !showSoundEffectsInsideFeatured && viewModel.featuredSubMode == .special && viewModel.selectedPlaylistTagId == 0,
                        accent: palette.brandPrimary
                    ) {
                        showSoundEffectsInsideFeatured = false
                        Task { await viewModel.selectPlaylistTag(0, recordRecent: false) }
                    }

                    channelChip(
                        title: "主题策划",
                        isSelected: !showSoundEffectsInsideFeatured && viewModel.featuredSubMode == .theme,
                        accent: palette.amberAccent
                    ) {
                        showSoundEffectsInsideFeatured = false
                        Task { await viewModel.selectFeaturedSubMode(.theme) }
                    }

                    channelChip(
                        title: "高品音效",
                        isSelected: showSoundEffectsInsideFeatured,
                        accent: palette.violetAccent
                    ) {
                        showSoundEffectsInsideFeatured = true
                        Task { await ensureTabDataLoaded(.soundEffects) }
                    }

                    channelChip(
                        title: "Hi-Res",
                        isSelected: !showSoundEffectsInsideFeatured && viewModel.featuredSubMode == .special && viewModel.selectedPlaylistTagId == 11292,
                        accent: palette.vipGold
                    ) {
                        showSoundEffectsInsideFeatured = false
                        Task { await viewModel.selectPlaylistTag(11292, recordRecent: false) }
                    }

                    if let activeExtra = activeTagNotInQuick {
                        channelChip(
                            title: activeExtra.name,
                            isSelected: !showSoundEffectsInsideFeatured,
                            accent: palette.brandPrimary
                        ) {
                            showSoundEffectsInsideFeatured = false
                            Task { await viewModel.selectPlaylistTag(activeExtra.id, recordRecent: false) }
                        }
                    }

                    ForEach(quickTags) { tag in
                        channelChip(
                            title: tag.name,
                            isSelected: !showSoundEffectsInsideFeatured && viewModel.featuredSubMode == .special && viewModel.selectedPlaylistTagId == tag.id,
                            accent: palette.brandPrimary
                        ) {
                            showSoundEffectsInsideFeatured = false
                            Task { await viewModel.selectPlaylistTag(tag.id) }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.leading, adaptiveLayout.horizontalContentPadding)
                .padding(.trailing, 4)
            }
            .scrollTargetBehavior(.viewAligned)

            Button {
                BreezeHaptics.selection()
                showPlaylistTagDrawer = true
                Task { _ = await viewModel.loadPlaylistTags(forceRefresh: false) }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 12, weight: .bold))
                    Text("分类")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(palette.brandPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(palette.brandPrimary.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.trailing, adaptiveLayout.horizontalContentPadding)
            .accessibilityLabel("全部分类标签")
        }
    }

    private var featuredContextAndSortRow: some View {
        HStack(spacing: 8) {
            if viewModel.featuredSubMode == .theme {
                Text("官方主题策划 · 按当前时段精选 \(viewModel.orderedThemePlaylists.count) 组")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            } else {
                let countText: String = {
                    if viewModel.curationPlaylistsLoading && viewModel.specialPlaylists.isEmpty {
                        return "正在为你甄选歌单..."
                    }
                    if viewModel.specialPlaylists.isEmpty {
                        return "精选官方歌单"
                    }
                    if viewModel.specialTotalCount > viewModel.specialPlaylists.count {
                        return "已加载 \(viewModel.specialPlaylists.count) / \(viewModel.specialTotalCount) 张"
                    }
                    return viewModel.specialHasMore
                        ? "已加载 \(viewModel.specialPlaylists.count)+ 张歌单"
                        : "共 \(viewModel.specialPlaylists.count) 张歌单"
                }()
                Text(countText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            if viewModel.featuredSubMode == .special {
                Button {
                    BreezeHaptics.selection()
                    showFeaturedSortPopup.toggle()
                } label: {
                    sortMenuPillLabel(
                        title: viewModel.selectedPlaylistSort.label,
                        accent: palette.brandPrimary
                    )
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                .accessibilityLabel("歌单排序方式")
            }
        }
    }

    @ViewBuilder
    private var featuredSpecialGridSection: some View {
        if viewModel.curationPlaylistsLoading && viewModel.specialPlaylists.isEmpty {
            curationLoadingPlaceholder(accent: palette.brandPrimary, message: "正在加载精选歌单...")
        } else if viewModel.curationPlaylistsFailed && viewModel.specialPlaylists.isEmpty {
            curationErrorPlaceholder(
                accent: palette.brandPrimary,
                message: "歌单加载遇到波动，请点击重试"
            ) {
                Task {
                    _ = await viewModel.loadTopSpecialPlaylistsPage(
                        categoryId: viewModel.selectedPlaylistTagId,
                        sort: viewModel.selectedPlaylistSort,
                        loadMore: false,
                        forceRefresh: true
                    )
                }
            }
        } else if viewModel.specialPlaylists.isEmpty {
            curationEmptyPlaceholder(message: "当前分类暂无歌单")
        } else {
            LazyVGrid(columns: playlistGridColumns, spacing: 16) {
                ForEach(Array(viewModel.specialPlaylists.enumerated()), id: \.element.id) { idx, item in
                    InspirationPlaylistGridCard(
                        item: item,
                        accent: palette.brandPrimary
                    ) {
                        onOpenPlaylist(item.id)
                    }
                    .onAppear {
                        let threshold = max(0, viewModel.specialPlaylists.count - 6)
                        if idx >= threshold && viewModel.specialHasMore && !viewModel.curationPlaylistsLoadingMore {
                            Task {
                                _ = await viewModel.loadTopSpecialPlaylistsPage(
                                    categoryId: viewModel.selectedPlaylistTagId,
                                    sort: viewModel.selectedPlaylistSort,
                                    loadMore: true
                                )
                            }
                        }
                    }
                }
            }

            paginationFooterView(
                isLoadingMore: viewModel.curationPlaylistsLoadingMore,
                hasMore: viewModel.specialHasMore,
                loadMoreFailed: viewModel.curationPlaylistsLoadMoreFailed,
                totalLoaded: viewModel.specialPlaylists.count,
                accent: palette.brandPrimary
            ) {
                Task {
                    _ = await viewModel.loadTopSpecialPlaylistsPage(
                        categoryId: viewModel.selectedPlaylistTagId,
                        sort: viewModel.selectedPlaylistSort,
                        loadMore: true
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var featuredThemeGridSection: some View {
        let themes = viewModel.orderedThemePlaylists
        if viewModel.curationPlaylistsLoading && themes.isEmpty {
            curationLoadingPlaceholder(accent: palette.amberAccent, message: "正在加载官方主题策划...")
        } else if themes.isEmpty {
            curationEmptyPlaceholder(message: "暂无主题策划歌单")
        } else {
            let columns: [GridItem] = adaptiveLayout.useTwoColumnSongOrCardGrid
                ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                : [GridItem(.flexible())]
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(themes) { theme in
                    Button {
                        BreezeHaptics.selection()
                        openThemeSongsSheet(theme)
                    } label: {
                        HStack(spacing: 13) {
                            DiscoverArtworkView(
                                urlString: theme.coverUrl,
                                size: 68,
                                cornerRadius: 16,
                                fallbackIcon: "sparkles",
                                fallbackTint: palette.amberAccent
                            )

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(theme.title)
                                        .font(.system(size: 15, weight: .heavy))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)
                                    if !theme.tag.isEmpty {
                                        Text(theme.tag)
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(palette.amberAccent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(palette.amberAccent.opacity(0.14), in: Capsule())
                                    }
                                }
                                if !theme.subtitle.isEmpty {
                                    Text(theme.subtitle)
                                        .font(.system(size: 12))
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(2)
                                }
                                if theme.playCount > 0 {
                                    Text("\(DiscoverFormatters.formatPlayCount(theme.playCount)) 次收听")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(palette.textTertiary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(palette.textTertiary)
                        }
                        .padding(12)
                        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 2. Scenes Tab (场景分栏 · 全出血抽屉 + 分组子标签 + 0ms 本地重排 + 多分组分页)

    @ViewBuilder
    private var scenesTabContent: some View {
        sceneCategoryHorizontalStrip

        if !viewModel.sceneSubTags.isEmpty {
            sceneSubTagStrip
        }

        sceneContextAndZeroMsSortRow
            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

        sceneGridSection
            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
    }

    private var sceneCategoryHorizontalStrip: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(viewModel.sceneCategories) { scene in
                        let isSelected = scene.id == viewModel.selectedSceneId
                        Button {
                            BreezeHaptics.selection()
                            Task { await viewModel.selectSceneCategory(scene.id) }
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                DiscoverArtworkView(
                                    urlString: scene.coverUrl,
                                    width: 116,
                                    height: 68,
                                    cornerRadius: 16,
                                    fallbackIcon: "sun.haze.fill",
                                    fallbackTint: palette.mintAccent
                                )
                                LinearGradient(
                                    colors: [Color.clear, Color.black.opacity(isSelected ? 0.72 : 0.56)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(scene.name)
                                        .font(.system(size: 12.5, weight: .heavy))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    if !scene.subtitle.isEmpty {
                                        Text(scene.subtitle)
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.82))
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.bottom, 7)

                                if isSelected {
                                    VStack {
                                        HStack {
                                            Spacer()
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 14, weight: .bold))
                                                .foregroundStyle(palette.mintAccent)
                                                .padding(6)
                                        }
                                        Spacer()
                                    }
                                }
                            }
                            .frame(width: 116, height: 68)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .scrollTargetLayout()
                .padding(.leading, adaptiveLayout.horizontalContentPadding)
                .padding(.trailing, 4)
            }
            .scrollTargetBehavior(.viewAligned)

            Button {
                BreezeHaptics.selection()
                showSceneCategoryDrawer = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 14, weight: .bold))
                    Text("专区")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(palette.mintAccent)
                .frame(width: 52, height: 68)
                .background(
                    palette.mintAccent.opacity(palette.isDark ? 0.16 : 0.11),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .padding(.trailing, adaptiveLayout.horizontalContentPadding)
            .accessibilityLabel("全部场景专区")
        }
    }

    private var sceneSubTagStrip: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 7) {
                    channelChip(
                        title: "全部",
                        isSelected: viewModel.selectedSceneSubTagId == 0,
                        accent: palette.mintAccent
                    ) {
                        Task { await viewModel.selectSceneSubTag(0) }
                    }

                    ForEach(viewModel.sceneSubTags) { subTag in
                        channelChip(
                            title: subTag.chipLabel.isEmpty ? subTag.name : subTag.chipLabel,
                            isSelected: viewModel.selectedSceneSubTagId == subTag.tagId,
                            accent: palette.mintAccent
                        ) {
                            Task { await viewModel.selectSceneSubTag(subTag.tagId) }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.leading, adaptiveLayout.horizontalContentPadding)
                .padding(.trailing, 4)
            }
            .scrollTargetBehavior(.viewAligned)

            if viewModel.sceneSubTags.count > 4 {
                Button {
                    BreezeHaptics.selection()
                    showSceneSubTagDrawer = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 12, weight: .bold))
                        Text("筛选")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(palette.mintAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(palette.mintAccent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.trailing, adaptiveLayout.horizontalContentPadding)
                .accessibilityLabel("分组子标签筛选")
            }
        }
    }

    private var sceneContextAndZeroMsSortRow: some View {
        let sorted = viewModel.sortedScenePlaylists
        let contextLine = formatSceneContextLine(
            activeScene: viewModel.activeSceneCategory,
            activeSubTag: viewModel.activeSceneSubTag,
            playlistCount: sorted.count,
            hasMore: viewModel.sceneHasMore,
            isLoading: viewModel.curationScenesLoading
        )

        return HStack(spacing: 8) {
            Text(contextLine)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)

            Spacer()

            // 0ms 本地瞬时重排：共享 (sceneId, tagId) 缓存池，零网络往返
            Button {
                BreezeHaptics.selection()
                showSceneSortPopup.toggle()
            } label: {
                sortMenuPillLabel(
                    title: viewModel.selectedSceneSort.label,
                    accent: palette.mintAccent
                )
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
            .accessibilityLabel("场景歌单即时排序")
        }
    }

    @ViewBuilder
    private var sceneGridSection: some View {
        let playlists = viewModel.sortedScenePlaylists
        if viewModel.curationScenesLoading && playlists.isEmpty {
            curationLoadingPlaceholder(accent: palette.mintAccent, message: "正在加载此刻氛围歌单...")
        } else if viewModel.curationScenesFailed && playlists.isEmpty {
            curationErrorPlaceholder(
                accent: palette.mintAccent,
                message: "场景歌单加载失败，请点击重试"
            ) {
                Task {
                    _ = await viewModel.loadScenePlaylistsPage(
                        sceneId: viewModel.selectedSceneId,
                        sceneTitle: viewModel.activeSceneCategory?.name ?? "",
                        tagId: viewModel.selectedSceneSubTagId,
                        loadMore: false,
                        forceRefresh: true
                    )
                }
            }
        } else if playlists.isEmpty {
            curationEmptyPlaceholder(message: "该场景子标签下暂无歌单")
        } else {
            LazyVGrid(columns: playlistGridColumns, spacing: 16) {
                ForEach(Array(playlists.enumerated()), id: \.element.id) { idx, item in
                    InspirationPlaylistGridCard(
                        item: item,
                        accent: palette.mintAccent
                    ) {
                        onOpenPlaylist(item.id)
                    }
                    .onAppear {
                        let threshold = max(0, playlists.count - 6)
                        if idx >= threshold && viewModel.sceneHasMore && !viewModel.curationScenesLoadingMore {
                            Task {
                                _ = await viewModel.loadScenePlaylistsPage(
                                    sceneId: viewModel.selectedSceneId,
                                    sceneTitle: viewModel.activeSceneCategory?.name ?? "",
                                    tagId: viewModel.selectedSceneSubTagId,
                                    loadMore: true
                                )
                            }
                        }
                    }
                }
            }

            paginationFooterView(
                isLoadingMore: viewModel.curationScenesLoadingMore,
                hasMore: viewModel.sceneHasMore,
                loadMoreFailed: viewModel.curationScenesLoadMoreFailed,
                totalLoaded: playlists.count,
                accent: palette.mintAccent
            ) {
                Task {
                    _ = await viewModel.loadScenePlaylistsPage(
                        sceneId: viewModel.selectedSceneId,
                        sceneTitle: viewModel.activeSceneCategory?.name ?? "",
                        tagId: viewModel.selectedSceneSubTagId,
                        loadMore: true
                    )
                }
            }
        }
    }

    // MARK: - 3. Sound Effects Tab (音效分栏 · 官方蝰蛇音效歌单无限分页)

    @ViewBuilder
    private var soundEffectsTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [palette.violetAccent, palette.brandPrimary],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 46, height: 46)
                    Image(systemName: "waveform.and.magnifyingglass")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("官方蝰蛇高品音效专区")
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(palette.textPrimary)
                    Text(
                        viewModel.effectPlaylists.isEmpty
                            ? "3D 丽音 · 超重低音 · 纯净人声与母带空间听感"
                            : "已收录 \(viewModel.effectPlaylists.count)\(viewModel.effectHasMore ? "+" : "") 张精选音效歌单"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                }
                Spacer()
            }
            .padding(14)
            .background(
                LinearGradient(
                    colors: [
                        palette.violetAccent.opacity(palette.isDark ? 0.18 : 0.11),
                        palette.cardSurface
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )

            if viewModel.effectPlaylistsLoading && viewModel.effectPlaylists.isEmpty {
                curationLoadingPlaceholder(accent: palette.violetAccent, message: "正在加载官方蝰蛇音效歌单...")
            } else if viewModel.effectPlaylistsFailed && viewModel.effectPlaylists.isEmpty {
                curationErrorPlaceholder(
                    accent: palette.violetAccent,
                    message: "音效歌单加载失败，请点击重试"
                ) {
                    Task { _ = await viewModel.loadSoundEffectPlaylistsPage(loadMore: false, forceRefresh: true) }
                }
            } else if viewModel.effectPlaylists.isEmpty {
                curationEmptyPlaceholder(message: "暂无可用音效歌单")
            } else {
                LazyVGrid(columns: playlistGridColumns, spacing: 16) {
                    ForEach(Array(viewModel.effectPlaylists.enumerated()), id: \.element.id) { idx, item in
                        InspirationPlaylistGridCard(
                            item: item,
                            accent: palette.violetAccent
                        ) {
                            onOpenPlaylist(item.id)
                        }
                        .onAppear {
                            let threshold = max(0, viewModel.effectPlaylists.count - 6)
                            if idx >= threshold && viewModel.effectHasMore && !viewModel.effectPlaylistsLoadingMore {
                                Task {
                                    _ = await viewModel.loadSoundEffectPlaylistsPage(loadMore: true)
                                }
                            }
                        }
                    }
                }

                paginationFooterView(
                    isLoadingMore: viewModel.effectPlaylistsLoadingMore,
                    hasMore: viewModel.effectHasMore,
                    loadMoreFailed: false,
                    totalLoaded: viewModel.effectPlaylists.count,
                    accent: palette.violetAccent
                ) {
                    Task { _ = await viewModel.loadSoundEffectPlaylistsPage(loadMore: true) }
                }
            }
        }
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
    }

    // MARK: - Sheets & Drawers

    /// 精选分类全量抽屉（含最近使用 + 分大类流式网格）。
    private var playlistTagPickerSheet: some View {
        let grouped = groupPlaylistTagsByCategory(viewModel.playlistTags)
        let recentItems = viewModel.recentPlaylistTagIds.compactMap { id in
            viewModel.playlistTags.first(where: { $0.id == id })
        }
        let chipColumns = [GridItem(.adaptive(minimum: 82), spacing: 8)]

        return NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    if !recentItems.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("最近浏览")
                                .font(.system(size: 13.5, weight: .heavy))
                                .foregroundStyle(palette.textSecondary)
                            LazyVGrid(columns: chipColumns, spacing: 8) {
                                ForEach(recentItems) { tag in
                                    drawerTagButton(
                                        title: tag.name,
                                        isSelected: viewModel.featuredSubMode == .special && viewModel.selectedPlaylistTagId == tag.id,
                                        accent: palette.brandPrimary
                                    ) {
                                        showPlaylistTagDrawer = false
                                        Task { await viewModel.selectPlaylistTag(tag.id) }
                                    }
                                }
                            }
                        }
                    }

                    ForEach(grouped, id: \.category) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.category)
                                .font(.system(size: 13.5, weight: .heavy))
                                .foregroundStyle(palette.textSecondary)
                            LazyVGrid(columns: chipColumns, spacing: 8) {
                                ForEach(section.tags) { tag in
                                    drawerTagButton(
                                        title: tag.name,
                                        isSelected: viewModel.featuredSubMode == .special && viewModel.selectedPlaylistTagId == tag.id,
                                        accent: palette.brandPrimary
                                    ) {
                                        showPlaylistTagDrawer = false
                                        Task { await viewModel.selectPlaylistTag(tag.id) }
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
            .navigationTitle("歌单分类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showPlaylistTagDrawer = false }
                }
            }
        }
    }

    /// 全出血场景分类选择抽屉。
    private var sceneCategoryFullBleedSheet: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: adaptiveLayout.isLargeScreenDevice ? 4 : 3)
        return NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(viewModel.sceneCategories) { scene in
                        let isSelected = scene.id == viewModel.selectedSceneId
                        Button {
                            BreezeHaptics.selection()
                            showSceneCategoryDrawer = false
                            Task { await viewModel.selectSceneCategory(scene.id) }
                        } label: {
                            GeometryReader { geo in
                                ZStack(alignment: .bottomLeading) {
                                    DiscoverArtworkView(
                                        urlString: scene.coverUrl,
                                        width: geo.size.width,
                                        height: geo.size.height,
                                        cornerRadius: 16,
                                        fallbackIcon: "sun.haze.fill",
                                        fallbackTint: palette.mintAccent
                                    )

                                    LinearGradient(
                                        colors: [Color.clear, Color.black.opacity(0.76)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(scene.name)
                                            .font(.system(size: 13, weight: .heavy))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        if !scene.subtitle.isEmpty {
                                            Text(scene.subtitle)
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(.white.opacity(0.84))
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(9)

                                    if isSelected {
                                        VStack {
                                            HStack {
                                                Spacer()
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 16, weight: .bold))
                                                    .foregroundStyle(palette.mintAccent)
                                                    .padding(8)
                                            }
                                            Spacer()
                                        }
                                    }
                                }
                            }
                            .aspectRatio(1.18, contentMode: .fit)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .background(palette.sheetSurface.ignoresSafeArea())
            .navigationTitle("全部场景专区（\(viewModel.sceneCategories.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showSceneCategoryDrawer = false }
                }
            }
        }
    }

    /// 场景分组子标签筛选浮层。
    private var sceneSubTagGroupedFilterSheet: some View {
        let grouped = groupSceneSubTags(viewModel.sceneSubTags)
        let chipColumns = [GridItem(.adaptive(minimum: 90), spacing: 8)]

        return NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    drawerTagButton(
                        title: "全部「\(viewModel.activeSceneCategory?.name ?? "当前场景")」歌单",
                        isSelected: viewModel.selectedSceneSubTagId == 0,
                        accent: palette.mintAccent
                    ) {
                        showSceneSubTagDrawer = false
                        Task { await viewModel.selectSceneSubTag(0) }
                    }

                    ForEach(grouped, id: \.groupName) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.groupName)
                                .font(.system(size: 13.5, weight: .heavy))
                                .foregroundStyle(palette.textSecondary)

                            LazyVGrid(columns: chipColumns, spacing: 8) {
                                ForEach(section.tags) { subTag in
                                    drawerTagButton(
                                        title: subTag.name,
                                        isSelected: viewModel.selectedSceneSubTagId == subTag.tagId,
                                        accent: palette.mintAccent
                                    ) {
                                        showSceneSubTagDrawer = false
                                        Task { await viewModel.selectSceneSubTag(subTag.tagId) }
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
            .navigationTitle("子标签筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showSceneSubTagDrawer = false }
                }
            }
        }
    }

    /// 主题策划曲目列表抽屉。
    private func themeSongsSheet(theme: ThemePlaylistItem) -> some View {
        let sourceKey = "theme:\(theme.id)"
        return NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    DiscoverArtworkView(
                        urlString: theme.coverUrl,
                        size: 64,
                        cornerRadius: 16,
                        fallbackIcon: "sparkles",
                        fallbackTint: palette.amberAccent
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text(theme.title)
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(theme.subtitle.isEmpty ? "官方主题精选曲库" : theme.subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    Button {
                        if let first = activeThemeSongs.first {
                            BreezeHaptics.mediumImpact()
                            onPlaySongs(first, activeThemeSongs, sourceKey)
                        }
                    } label: {
                        Label("播全部", systemImage: "play.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(palette.amberAccent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(activeThemeSongs.isEmpty)
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)

                if activeThemeLoading && activeThemeSongs.isEmpty {
                    Spacer()
                    ProgressView("正在加载主题曲目...")
                        .tint(palette.amberAccent)
                    Spacer()
                } else if activeThemeSongs.isEmpty {
                    Spacer()
                    Text("该主题暂未拉取到曲目")
                        .font(.system(size: 13.5))
                        .foregroundStyle(palette.textSecondary)
                    Spacer()
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(activeThemeSongs.enumerated()), id: \.element.id) { idx, song in
                                DiscoverSongRow(
                                    song: song,
                                    orderIndex: idx + 1,
                                    isPlaying: DiscoverFormatters.isSameSong(currentSong, song),
                                    accentColor: palette.amberAccent,
                                    onTap: {
                                        onPlaySongs(song, activeThemeSongs, sourceKey)
                                    },
                                    onMore: {
                                        onSongMoreClick(song)
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 24)
                    }
                }
            }
            .background(palette.sheetSurface.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { activeThemeForSheet = nil }
                }
            }
        }
    }

    // MARK: - Reusable Micro-Components

    private func channelChip(
        title: String,
        isSelected: Bool,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .heavy : .semibold))
                .foregroundStyle(isSelected ? .white : palette.textSecondary)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(
                    isSelected ? accent : palette.elevatedCardSurface,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func drawerTagButton(
        title: String,
        isSelected: Bool,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .heavy : .semibold))
                .foregroundStyle(isSelected ? .white : palette.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .background(
                    isSelected ? accent : palette.elevatedCardSurface,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    private func sortMenuPillLabel(title: String, accent: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 11, weight: .bold))
            Text(title)
                .font(.system(size: 12, weight: .bold))
            Image(systemName: "chevron.down")
                .font(.system(size: 9.5, weight: .bold))
        }
        .foregroundStyle(accent)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(accent.opacity(palette.isDark ? 0.16 : 0.10), in: Capsule())
    }

    private func curationLoadingPlaceholder(accent: Color, message: String) -> some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(accent)
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 76)
    }

    private func curationErrorPlaceholder(
        accent: Color,
        message: String,
        onRetry: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(palette.textTertiary)
            Text(message)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(palette.textSecondary)
            Button {
                BreezeHaptics.lightImpact()
                onRetry()
            } label: {
                Text("重新加载")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8.5)
                    .background(accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 68)
    }

    private func curationEmptyPlaceholder(message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note.list")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(palette.textTertiary)
            Text(message)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 68)
    }

    @ViewBuilder
    private func paginationFooterView(
        isLoadingMore: Bool,
        hasMore: Bool,
        loadMoreFailed: Bool,
        totalLoaded: Int,
        accent: Color,
        onLoadMore: @escaping () -> Void
    ) -> some View {
        HStack {
            Spacer()
            if isLoadingMore {
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(accent)
                        .scaleEffect(0.8)
                    Text("正在加载更多歌单...")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                }
            } else if loadMoreFailed {
                Button {
                    BreezeHaptics.selection()
                    onLoadMore()
                } label: {
                    Text("加载更多失败，点击重试")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            } else if hasMore {
                Button {
                    onLoadMore()
                } label: {
                    Text("加载更多")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
                .onAppear {
                    onLoadMore()
                }
            } else if totalLoaded > 0 {
                Text("— 已全部呈现（共 \(totalLoaded) 张歌单）—")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textTertiary)
            }
            Spacer()
        }
        .padding(.vertical, 16)
    }

    // MARK: - Data Orchestration Helpers

    private func bootstrapInspirationState() async {
        viewModel.bootstrapIfNeeded()
        if !hasAppliedInitialRoute {
            hasAppliedInitialRoute = true
            if initialTab == .soundEffects {
                viewModel.inspirationTab = .featured
                showSoundEffectsInsideFeatured = true
            } else {
                viewModel.inspirationTab = initialTab
                showSoundEffectsInsideFeatured = false
            }
            if !initialSceneId.isEmpty {
                viewModel.selectedSceneId = initialSceneId
            }
        }
        await ensureTabDataLoaded(showSoundEffectsInsideFeatured ? .soundEffects : viewModel.inspirationTab)
    }

    private func ensureTabDataLoaded(_ tab: InspirationCurationTab) async {
        switch tab {
        case .featured:
            async let tagsTask: [PlaylistTagItem] = viewModel.loadPlaylistTags(forceRefresh: false)
            if viewModel.featuredSubMode == .theme {
                _ = await viewModel.loadThemePlaylists(forceRefresh: false)
            } else {
                _ = await viewModel.loadTopSpecialPlaylistsPage(
                    categoryId: viewModel.selectedPlaylistTagId,
                    sort: viewModel.selectedPlaylistSort,
                    loadMore: false,
                    forceRefresh: false
                )
            }
            _ = await tagsTask
        case .scenes:
            let categories = await viewModel.loadSceneCategories(forceRefresh: false)
            let targetId: String
            if !viewModel.selectedSceneId.isEmpty && categories.contains(where: { $0.id == viewModel.selectedSceneId }) {
                targetId = viewModel.selectedSceneId
            } else {
                targetId = categories.first?.id ?? viewModel.selectedSceneId
            }
            if !targetId.isEmpty {
                await viewModel.selectSceneCategory(targetId)
            }
        case .soundEffects:
            _ = await viewModel.loadSoundEffectPlaylistsPage(loadMore: false, forceRefresh: false)
        }
    }

    private func forceRefreshActiveTab() async {
        switch viewModel.inspirationTab {
        case .featured:
            if viewModel.featuredSubMode == .theme {
                _ = await viewModel.loadThemePlaylists(forceRefresh: true)
            } else {
                _ = await viewModel.loadTopSpecialPlaylistsPage(
                    categoryId: viewModel.selectedPlaylistTagId,
                    sort: viewModel.selectedPlaylistSort,
                    loadMore: false,
                    forceRefresh: true
                )
            }
        case .scenes:
            _ = await viewModel.loadSceneCategories(forceRefresh: true)
            if !viewModel.selectedSceneId.isEmpty {
                _ = await viewModel.loadScenePlaylistsPage(
                    sceneId: viewModel.selectedSceneId,
                    sceneTitle: viewModel.activeSceneCategory?.name ?? "",
                    tagId: viewModel.selectedSceneSubTagId,
                    loadMore: false,
                    forceRefresh: true
                )
            }
        case .soundEffects:
            _ = await viewModel.loadSoundEffectPlaylistsPage(loadMore: false, forceRefresh: true)
        }
    }

    private func openThemeSongsSheet(_ theme: ThemePlaylistItem) {
        activeThemeForSheet = theme
        activeThemeSongs = []
        activeThemeLoading = true
        Task {
            let loaded = await viewModel.loadThemePlaylistSongs(themeId: theme.id, forceRefresh: false)
            if activeThemeForSheet?.id == theme.id {
                activeThemeSongs = loaded
                activeThemeLoading = false
            }
        }
    }

    private func formatSceneContextLine(
        activeScene: SceneCategoryItem?,
        activeSubTag: SceneSubTagItem?,
        playlistCount: Int,
        hasMore: Bool,
        isLoading: Bool
    ) -> String {
        let prefix: String
        if let activeSubTag {
            if !activeSubTag.subtitle.isEmpty {
                prefix = "\(activeSubTag.name) · \(activeSubTag.subtitle)"
            } else if !activeSubTag.groupName.isEmpty {
                prefix = "\(activeSubTag.groupName) / \(activeSubTag.name)"
            } else if let sceneName = activeScene?.name, !sceneName.isEmpty {
                prefix = "\(sceneName) / \(activeSubTag.name)"
            } else {
                prefix = activeSubTag.name
            }
        } else if let sub = activeScene?.subtitle, !sub.isEmpty {
            prefix = sub
        } else if let name = activeScene?.name, !name.isEmpty {
            prefix = name
        } else {
            prefix = "按当前氛围挑选歌单"
        }

        let suffix: String?
        if isLoading && playlistCount == 0 {
            suffix = "正在加载..."
        } else if playlistCount > 0 && hasMore {
            suffix = "已加载 \(playlistCount)+ 张"
        } else if playlistCount > 0 {
            suffix = "共 \(playlistCount) 张歌单"
        } else {
            suffix = nil
        }

        if let suffix {
            return "\(prefix) · \(suffix)"
        }
        return prefix
    }

    private func groupPlaylistTagsByCategory(_ tags: [PlaylistTagItem]) -> [(category: String, tags: [PlaylistTagItem])] {
        var order: [String] = []
        var map: [String: [PlaylistTagItem]] = [:]
        for tag in tags {
            let cat = tag.category.isEmpty ? "更多分类" : tag.category
            if map[cat] == nil { order.append(cat) }
            map[cat, default: []].append(tag)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    private func groupSceneSubTags(_ tags: [SceneSubTagItem]) -> [(groupName: String, tags: [SceneSubTagItem])] {
        var order: [String] = []
        var map: [String: [SceneSubTagItem]] = [:]
        for tag in tags {
            let group = tag.groupName.isEmpty ? "精选氛围" : tag.groupName
            if map[group] == nil { order.append(group) }
            map[group, default: []].append(tag)
        }
        return order.map { ($0, map[$0] ?? []) }
    }
}

// MARK: - Grid Playlist Cover Card

private struct InspirationPlaylistGridCard: View {
    @Environment(\.breezeThemePalette) private var palette
    var item: PlaylistItem
    var accent: Color
    var onTap: () -> Void

    var body: some View {
        Button {
            BreezeHaptics.selection()
            onTap()
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                GeometryReader { geo in
                    let side = geo.size.width
                    ZStack(alignment: .topTrailing) {
                        DiscoverArtworkView(
                            urlString: item.coverUrl,
                            size: side,
                            cornerRadius: 16,
                            fallbackIcon: "music.note.list",
                            fallbackTint: accent
                        )

                        if item.playCount > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "headphones")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text(DiscoverFormatters.formatPlayCount(item.playCount))
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.48), in: Capsule())
                            .padding(6)
                        }
                    }
                }
                .aspectRatio(1, contentMode: .fit)

                Text(item.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 32, alignment: .topLeading)

                if !item.creatorName.isEmpty || item.trackCount > 0 {
                    Text(metaLine)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var metaLine: String {
        if !item.creatorName.isEmpty && item.trackCount > 0 {
            return "\(item.creatorName) · \(item.trackCount)首"
        }
        if item.trackCount > 0 {
            return "\(item.trackCount)首歌曲"
        }
        return item.creatorName
    }
}
