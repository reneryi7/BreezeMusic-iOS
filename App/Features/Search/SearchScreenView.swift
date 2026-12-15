import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import SwiftUI

// MARK: - SearchScreenView (Unified Search + Version Folding + Lyric Search + Share Link Direct Import)

/// 综合搜索主页面（iOS 17+ 原生 SwiftUI）：
/// - 顶部圆角搜索输入框 + 原创「微风声纹音符」听歌识曲入口按钮；
/// - 实时探测搜索框内粘贴的酷狗分享链接/口令，一键解析直达单曲播放或歌单导入；
/// - 搜索历史流式胶囊（单条删除 / 一键清空）+ 酷狗热搜榜（Top3 高亮、徽章与理由、iPad 双列）；
/// - 180ms 防抖关键词高亮实时联想；
/// - 6 分栏结果（综合 / 单曲 / 歌单 / 专辑 / 歌手 / 歌词搜歌）：
///   - 单曲支持下架净化 + 官方原唱优先 + O(N) 行内多版本折叠展开 (`SongVersionGroup`)；
///   - 歌词搜歌展示关键词高亮匹配歌词片段卡；
///   - 全垂直分栏接入 `loadNextPageIfNeeded` 后台前瞻零停顿分页；
///   - iPad 宽屏自动启用双栏综合排版与双列网格。
public struct SearchScreenView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Bindable public var viewModel: SearchViewModel
    public var currentPlayingSongId: String?
    public var isPlaying: Bool
    public var showBackButton: Bool
    public var bottomContentInset: CGFloat

    public var onBack: (() -> Void)?
    public var onOpenAudioRecognize: () -> Void
    public var onPlaySong: (_ song: Song, _ contextQueue: [Song]) -> Void
    public var onMoreSongAction: ((_ song: Song) -> Void)?
    public var onOpenPlaylist: (_ playlist: PlaylistItem, _ fallbackSongs: [Song]) -> Void
    public var onOpenAlbum: (_ album: AlbumItem) -> Void
    public var onOpenArtist: (_ artist: ArtistItem) -> Void

    @FocusState private var isSearchFieldFocused: Bool

    public init(
        viewModel: SearchViewModel,
        currentPlayingSongId: String? = nil,
        isPlaying: Bool = false,
        showBackButton: Bool = true,
        bottomContentInset: CGFloat = 112,
        onBack: (() -> Void)? = nil,
        onOpenAudioRecognize: @escaping () -> Void,
        onPlaySong: @escaping (_ song: Song, _ contextQueue: [Song]) -> Void,
        onMoreSongAction: ((_ song: Song) -> Void)? = nil,
        onOpenPlaylist: @escaping (_ playlist: PlaylistItem, _ fallbackSongs: [Song]) -> Void,
        onOpenAlbum: @escaping (_ album: AlbumItem) -> Void,
        onOpenArtist: @escaping (_ artist: ArtistItem) -> Void
    ) {
        self.viewModel = viewModel
        self.currentPlayingSongId = currentPlayingSongId
        self.isPlaying = isPlaying
        self.showBackButton = showBackButton
        self.bottomContentInset = bottomContentInset
        self.onBack = onBack
        self.onOpenAudioRecognize = onOpenAudioRecognize
        self.onPlaySong = onPlaySong
        self.onMoreSongAction = onMoreSongAction
        self.onOpenPlaylist = onOpenPlaylist
        self.onOpenAlbum = onOpenAlbum
        self.onOpenArtist = onOpenArtist
    }

    public var body: some View {
        BreezeStageBackground {
            VStack(spacing: 0) {
                topSearchHeader
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                if shareBannerVisible {
                    shareImportBanner
                        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if viewModel.hasSearched {
                    searchTabBar
                        .padding(.bottom, 6)
                }

                mainContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            viewModel.ensureInitialized()
        }
        .animation(
            BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reduceMotion),
            value: viewModel.shareImportState
        )
    }

    // MARK: - Top Search Bar + Breeze Audio Match Button

    private var topSearchHeader: some View {
        HStack(spacing: 10) {
            if showBackButton, let onBack {
                Button {
                    BreezeHaptics.lightImpact()
                    isSearchFieldFocused = false
                    onBack()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(palette.cardSurface, in: Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(palette.divider, lineWidth: 0.7)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                .accessibilityIdentifier("breeze.search.back")
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isSearchFieldFocused ? palette.brandPrimary : palette.textSecondary)

                TextField(
                    "",
                    text: Binding(
                        get: { viewModel.query },
                        set: { viewModel.onQueryChange($0) }
                    ),
                    prompt: Text("搜索歌曲、歌手、专辑、歌词或粘贴分享链接")
                        .foregroundStyle(palette.textTertiary)
                )
                .font(.system(size: 15))
                .foregroundStyle(palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isSearchFieldFocused)
                .onSubmit {
                    triggerSearch(viewModel.query)
                }

                if !viewModel.query.isEmpty {
                    Button {
                        BreezeHaptics.lightImpact()
                        viewModel.clearQuery()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(palette.textTertiary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索内容")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(
                Capsule(style: .continuous)
                    .fill(palette.cardSurface)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isSearchFieldFocused ? palette.brandPrimary.opacity(0.62) : palette.outlineVariant,
                        lineWidth: isSearchFieldFocused ? 1.2 : 0.8
                    )
            )

            BreezeAudioMatchEntryButton(containerSize: 44, iconSize: 22) {
                isSearchFieldFocused = false
                onOpenAudioRecognize()
            }
        }
    }

    // MARK: - Kugou Share Link Instant Detection Banner

    private var shareBannerVisible: Bool {
        if case .idle = viewModel.shareImportState {
            return false
        }
        return true
    }

    @ViewBuilder
    private var shareImportBanner: some View {
        switch viewModel.shareImportState {
        case .idle:
            EmptyView()

        case .detectedLink(let rawText):
            HStack(spacing: 12) {
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.brandPrimary)
                    .frame(width: 34, height: 34)
                    .background(palette.brandPrimary.opacity(0.14), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("检测到酷狗分享链接")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text("点击立即解析并直达单曲播放或歌单导入")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Button {
                    BreezeHaptics.mediumImpact()
                    isSearchFieldFocused = false
                    viewModel.resolvePastedShareLink(rawText)
                } label: {
                    Text("立即解析")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(palette.brandPrimary, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.elevatedCardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(palette.brandPrimary.opacity(0.28), lineWidth: 0.9)
                    )
            )

        case .resolving:
            HStack(spacing: 10) {
                ProgressView()
                    .tint(palette.brandPrimary)
                Text("正在解析酷狗分享链接...")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.elevatedCardSurface)
            )

        case .resolvedSong(let song):
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(palette.mintAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("已解析单曲：\(song.title)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(song.artist.isEmpty ? "点击立即播放" : song.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    BreezeHaptics.mediumImpact()
                    onPlaySong(song, [song])
                } label: {
                    Label("播放", systemImage: "play.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.brandPrimary, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.elevatedCardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(palette.mintAccent.opacity(0.32), lineWidth: 0.9)
                    )
            )

        case .resolvedPlaylist(_, let playlistItem, let fallbackSongs):
            HStack(spacing: 12) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.mintAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("已解析歌单：\(playlistItem.name)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text("共 \(max(playlistItem.trackCount, fallbackSongs.count)) 首曲目")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                }
                Spacer(minLength: 8)
                Button {
                    BreezeHaptics.mediumImpact()
                    onOpenPlaylist(playlistItem, fallbackSongs)
                } label: {
                    Text("打开歌单")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.brandPrimary, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.elevatedCardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(palette.mintAccent.opacity(0.32), lineWidth: 0.9)
                    )
            )

        case .failed(let message):
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(palette.amberAccent)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(2)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.cardSurface)
            )
        }
    }

    // MARK: - Search Tab Bar (6 Tabs)

    private var searchTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchViewModel.orderedTabs, id: \.self) { tab in
                    let isSelected = viewModel.selectedTab == tab
                    Button {
                        BreezeHaptics.selection()
                        isSearchFieldFocused = false
                        withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reduceMotion)) {
                            viewModel.selectTab(tab)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if tab == .lyric {
                                Image(systemName: "text.quote")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            Text(tab == .lyric ? "歌词搜歌" : tab.label)
                                .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(isSelected ? .white : palette.textSecondary)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? palette.brandPrimary : palette.cardSurface)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.clear : palette.divider,
                                    lineWidth: 0.7
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
            .padding(.vertical, 4)
        }
    }

    // MARK: - Main Content Switcher

    @ViewBuilder
    private var mainContent: some View {
        if !viewModel.hasSearched {
            if !viewModel.suggestions.isEmpty {
                suggestionsListView
            } else {
                landingHistoryAndHotView
            }
        } else {
            searchedResultsView
        }
    }

    // MARK: - Landing: Search History Capsules + Hot Keywords

    private var landingHistoryAndHotView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !viewModel.searchHistory.isEmpty {
                    searchHistorySection
                }
                hotKeywordsSection
            }
            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
            .padding(.top, 8)
            .padding(.bottom, bottomContentInset)
            .frame(maxWidth: adaptiveLayout.singleColumnMaxWidth ?? .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var searchHistorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("搜索历史", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)

                Spacer()

                Button {
                    BreezeHaptics.lightImpact()
                    withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reduceMotion)) {
                        viewModel.clearHistory()
                    }
                } label: {
                    Label("清空", systemImage: "trash")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
            }

            BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(viewModel.searchHistory, id: \.self) { keyword in
                    HStack(spacing: 4) {
                        Button {
                            triggerSearch(keyword)
                        } label: {
                            Text(keyword)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)

                        Button {
                            BreezeHaptics.lightImpact()
                            withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reduceMotion)) {
                                viewModel.removeHistoryItem(keyword)
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(palette.textTertiary)
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除历史 \(keyword)")
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 6)
                    .padding(.vertical, 6)
                    .background(palette.cardSurface, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(palette.divider, lineWidth: 0.7)
                    )
                }
            }
        }
    }

    private var hotKeywordsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.coralAccent)
                    Text("酷狗热搜榜")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }

                Spacer()

                Button {
                    BreezeHaptics.lightImpact()
                    viewModel.loadHotKeywords(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("刷新热搜榜")
            }

            if viewModel.hotKeywords.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(palette.brandPrimary)
                    Text("正在加载热搜风向标...")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(palette.cardSurface)
                )
            } else {
                let columns: [GridItem] = adaptiveLayout.useTwoColumnSongOrCardGrid
                    ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                    : [GridItem(.flexible())]

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(viewModel.hotKeywords.enumerated()), id: \.element.id) { index, item in
                        hotKeywordRow(rank: index + 1, item: item)
                    }
                }
            }
        }
    }

    private func hotKeywordRow(rank: Int, item: SearchHotKeyword) -> some View {
        let isTopThree = rank <= 3
        let rankColor: Color = switch rank {
        case 1: palette.coralAccent
        case 2: palette.amberAccent
        case 3: palette.brandPrimary
        default: palette.textTertiary
        }

        return Button {
            triggerSearch(item.keyword)
        } label: {
            HStack(spacing: 12) {
                Text("\(rank)")
                    .font(.system(size: isTopThree ? 16 : 14, weight: .bold, design: .rounded))
                    .foregroundStyle(rankColor)
                    .frame(width: 24, alignment: .center)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.keyword)
                            .font(.system(size: 15, weight: isTopThree ? .semibold : .medium))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        if !item.badge.isEmpty {
                            Text(item.badge)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(badgeTintColor(for: item.badge), in: Capsule())
                        }
                    }

                    if !item.reason.isEmpty {
                        Text(item.reason)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.left")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(
                                isTopThree ? rankColor.opacity(0.20) : palette.divider,
                                lineWidth: 0.7
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func badgeTintColor(for badge: String) -> Color {
        if badge.contains("爆") || badge.contains("热") {
            return palette.coralAccent
        }
        if badge.contains("新") {
            return palette.mintAccent
        }
        return palette.brandPrimary
    }

    // MARK: - Live Debounced Suggestions List

    private var suggestionsListView: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(viewModel.suggestions) { suggestion in
                    Button {
                        triggerSearch(suggestion.keyword)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(palette.textTertiary)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(highlightedText(suggestion.keyword, query: viewModel.query))
                                    .font(.system(size: 15, weight: .medium))
                                    .lineLimit(1)

                                if !suggestion.subtitle.isEmpty {
                                    Text(suggestion.subtitle)
                                        .font(.system(size: 12))
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 8)

                            if !suggestion.category.isEmpty {
                                Text(suggestion.category)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(palette.textSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(palette.surfaceVariant, in: Capsule())
                            }
                        }
                        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider()
                        .overlay(palette.divider)
                        .padding(.leading, adaptiveLayout.horizontalContentPadding + 28)
                }
            }
            .padding(.bottom, bottomContentInset)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Searched Results Area

    @ViewBuilder
    private var searchedResultsView: some View {
        if viewModel.isLoading && isCurrentTabEmpty {
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(palette.brandPrimary)
                Text("正在检索「\(viewModel.activeSearchKeyword)」...")
                    .font(.system(size: 14))
                    .foregroundStyle(palette.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, isCurrentTabEmpty {
            VStack(spacing: 14) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(palette.textTertiary)
                Text(error)
                    .font(.system(size: 14))
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                Button {
                    BreezeHaptics.lightImpact()
                    viewModel.search(viewModel.activeSearchKeyword, initialTab: viewModel.selectedTab)
                } label: {
                    Text("重新检索")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .background(palette.brandPrimary, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch viewModel.selectedTab {
            case .complex:
                complexResultScrollView
            case .song:
                songResultScrollView
            case .playlist:
                playlistResultScrollView
            case .album:
                albumResultScrollView
            case .artist:
                artistResultScrollView
            case .lyric:
                lyricResultScrollView
            }
        }
    }

    private var isCurrentTabEmpty: Bool {
        switch viewModel.selectedTab {
        case .complex:
            return viewModel.complexSongGroups.isEmpty
                && viewModel.complexResult.artists.isEmpty
                && viewModel.complexResult.primaryArtist == nil
                && viewModel.complexResult.albums.isEmpty
                && viewModel.complexResult.playlists.isEmpty
        case .song:
            return viewModel.songTabGroups.isEmpty
        case .playlist:
            return viewModel.playlistResults.isEmpty
        case .album:
            return viewModel.albumResults.isEmpty
        case .artist:
            return viewModel.artistResults.isEmpty
        case .lyric:
            return viewModel.lyricSongResults.isEmpty
        }
    }

    // MARK: - Tab 0: Complex Intent View (Responsive Two-Pane on iPad Landscape)

    private var complexResultScrollView: some View {
        ScrollView {
            if isCurrentTabEmpty {
                emptySearchStateView(message: "未找到与「\(viewModel.activeSearchKeyword)」相关的音乐内容")
            } else if adaptiveLayout.useTwoPaneDetailLayout {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 18) {
                        complexEntitySections
                    }
                    .frame(maxWidth: 380, alignment: .topLeading)

                    VStack(alignment: .leading, spacing: 12) {
                        complexSongsSection
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)
                .padding(.bottom, bottomContentInset)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    switch viewModel.complexResult.intent {
                    case .artist:
                        complexPrimaryArtistSection
                        complexSongsSection
                        complexAlbumsSection
                        complexPlaylistsSection
                    case .album:
                        complexAlbumsSection
                        complexSongsSection
                        complexPrimaryArtistSection
                        complexPlaylistsSection
                    case .playlist:
                        complexPlaylistsSection
                        complexSongsSection
                        complexPrimaryArtistSection
                        complexAlbumsSection
                    case .song:
                        complexPrimaryArtistSection
                        complexSongsSection
                        complexAlbumsSection
                        complexPlaylistsSection
                    }
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)
                .padding(.bottom, bottomContentInset)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private var complexEntitySections: some View {
        complexPrimaryArtistSection
        complexAlbumsSection
        complexPlaylistsSection
    }

    @ViewBuilder
    private var complexPrimaryArtistSection: some View {
        let heroArtist = viewModel.complexResult.primaryArtist ?? viewModel.complexResult.artists.first
        if let artist = heroArtist {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title: "歌手", actionLabel: "更多歌手") {
                    viewModel.selectTab(.artist)
                }
                artistRowCard(artist)
            }
        }
    }

    @ViewBuilder
    private var complexSongsSection: some View {
        if !viewModel.complexSongGroups.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(
                    title: "单曲",
                    subtitle: "官方原唱优先",
                    actionLabel: "查看全部"
                ) {
                    viewModel.selectTab(.song)
                }

                LazyVStack(spacing: 8) {
                    let previewGroups = Array(viewModel.complexSongGroups.prefix(8))
                    let queue = viewModel.complexResult.songs
                    ForEach(previewGroups) { group in
                        songVersionGroupCard(group: group, contextQueue: queue)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var complexAlbumsSection: some View {
        if !viewModel.complexResult.albums.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title: "专辑", actionLabel: "更多专辑") {
                    viewModel.selectTab(.album)
                }
                LazyVStack(spacing: 8) {
                    ForEach(Array(viewModel.complexResult.albums.prefix(4))) { album in
                        albumRowCard(album)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var complexPlaylistsSection: some View {
        if !viewModel.complexResult.playlists.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title: "歌单", actionLabel: "更多歌单") {
                    viewModel.selectTab(.playlist)
                }
                LazyVStack(spacing: 8) {
                    ForEach(Array(viewModel.complexResult.playlists.prefix(4))) { playlist in
                        playlistRowCard(playlist)
                    }
                }
            }
        }
    }

    // MARK: - Tab 1: Songs (Original-First + Inline Collapsible Versions + Zero-Stutter Lookahead)

    private var songResultScrollView: some View {
        ScrollView {
            if viewModel.songTabGroups.isEmpty {
                emptySearchStateView(message: "没有找到相关可播单曲，换个关键词试试")
            } else {
                let groups = viewModel.songTabGroups
                let queue = viewModel.songResults
                LazyVStack(spacing: 8) {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        songVersionGroupCard(group: group, contextQueue: queue)
                            .onAppear {
                                viewModel.loadNextPageIfNeeded(currentIndex: index, totalCount: groups.count)
                            }
                    }

                    paginationFooterView
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)
                .padding(.bottom, bottomContentInset)
                .frame(maxWidth: adaptiveLayout.singleColumnMaxWidth ?? .infinity)
                .frame(maxWidth: .infinity)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Tab 2: Playlists

    private var playlistResultScrollView: some View {
        ScrollView {
            if viewModel.playlistResults.isEmpty {
                emptySearchStateView(message: "没有找到相关歌单")
            } else {
                let items = viewModel.playlistResults
                let columns: [GridItem] = adaptiveLayout.useTwoColumnSongOrCardGrid
                    ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                    : [GridItem(.flexible())]

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, playlist in
                        playlistRowCard(playlist)
                            .onAppear {
                                viewModel.loadNextPageIfNeeded(currentIndex: index, totalCount: items.count)
                            }
                    }
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)

                paginationFooterView
                    .padding(.bottom, bottomContentInset)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Tab 3: Albums

    private var albumResultScrollView: some View {
        ScrollView {
            if viewModel.albumResults.isEmpty {
                emptySearchStateView(message: "没有找到相关专辑")
            } else {
                let items = viewModel.albumResults
                let columns: [GridItem] = adaptiveLayout.useTwoColumnSongOrCardGrid
                    ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                    : [GridItem(.flexible())]

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, album in
                        albumRowCard(album)
                            .onAppear {
                                viewModel.loadNextPageIfNeeded(currentIndex: index, totalCount: items.count)
                            }
                    }
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)

                paginationFooterView
                    .padding(.bottom, bottomContentInset)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Tab 4: Artists

    private var artistResultScrollView: some View {
        ScrollView {
            if viewModel.artistResults.isEmpty {
                emptySearchStateView(message: "没有找到相关歌手")
            } else {
                let items = viewModel.artistResults
                let columns: [GridItem] = adaptiveLayout.useTwoColumnSongOrCardGrid
                    ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                    : [GridItem(.flexible())]

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, artist in
                        artistRowCard(artist)
                            .onAppear {
                                viewModel.loadNextPageIfNeeded(currentIndex: index, totalCount: items.count)
                            }
                    }
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)

                paginationFooterView
                    .padding(.bottom, bottomContentInset)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Tab 5: Lyric Search Highlighted Snippet Cards

    private var lyricResultScrollView: some View {
        ScrollView {
            if viewModel.lyricSongResults.isEmpty {
                emptySearchStateView(message: "未匹配到包含「\(viewModel.activeSearchKeyword)」的歌词，建议输入连续 4–10 字原句")
            } else {
                let songs = viewModel.lyricSongResults
                LazyVStack(spacing: 10) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                        lyricSnippetSongCard(song: song, contextQueue: songs)
                            .onAppear {
                                viewModel.loadNextPageIfNeeded(currentIndex: index, totalCount: songs.count)
                            }
                    }

                    paginationFooterView
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)
                .padding(.bottom, bottomContentInset)
                .frame(maxWidth: adaptiveLayout.singleColumnMaxWidth ?? .infinity)
                .frame(maxWidth: .infinity)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Song Version Group Card (Collapsible Inline Versions)

    private func songVersionGroupCard(
        group: SongVersionGroup,
        contextQueue: [Song]
    ) -> some View {
        let key = viewModel.songGroupKey(group.primary)
        let isExpanded = viewModel.expandedVersionSongKeys.contains(key)

        return VStack(spacing: 0) {
            songRowContent(
                song: group.primary,
                contextQueue: contextQueue,
                isSubVersion: false,
                versionBadge: group.primary.isOriginal ? "原唱" : nil
            )

            if !group.versions.isEmpty {
                Divider()
                    .overlay(palette.divider)
                    .padding(.horizontal, 14)

                Button {
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reduceMotion)) {
                        viewModel.toggleSongVersionsExpanded(key)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.brandPrimary)

                        Text(isExpanded ? "收起其他 \(group.versions.count) 个版本" : "展开其他 \(group.versions.count) 个版本（Live / 伴奏 / 重制等）")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)

                        Spacer()

                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    VStack(spacing: 0) {
                        ForEach(group.versions) { altSong in
                            Divider()
                                .overlay(palette.divider.opacity(0.6))
                                .padding(.leading, 44)
                            songRowContent(
                                song: altSong,
                                contextQueue: [group.primary] + group.versions,
                                isSubVersion: true,
                                versionBadge: resolveVersionBadge(for: altSong)
                            )
                        }
                    }
                    .background(palette.surfaceLow.opacity(0.55))
                    .transition(.opacity)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.cardSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(palette.divider, lineWidth: 0.7)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func songRowContent(
        song: Song,
        contextQueue: [Song],
        isSubVersion: Bool,
        versionBadge: String?
    ) -> some View {
        let isCurrent = currentPlayingSongId != nil && currentPlayingSongId == song.id

        return HStack(spacing: 12) {
            if isSubVersion {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(palette.brandPrimary.opacity(0.35))
                    .frame(width: 3, height: 28)
                    .padding(.leading, 8)
            } else {
                searchArtwork(urlString: song.coverUrl, size: 48, cornerRadius: 11, symbol: "music.note")
                    .overlay {
                        if isCurrent {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.black.opacity(0.45))
                                .overlay {
                                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                        }
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(highlightedText(song.title, query: viewModel.activeSearchKeyword))
                        .font(.system(size: isSubVersion ? 14 : 15, weight: isCurrent ? .bold : .semibold))
                        .foregroundStyle(isCurrent ? palette.brandPrimary : palette.textPrimary)
                        .lineLimit(1)

                    if let badge = versionBadge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(badge == "原唱" ? palette.brandPrimary : palette.cyanAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (badge == "原唱" ? palette.brandPrimary : palette.cyanAccent).opacity(0.14),
                                in: Capsule()
                            )
                    }
                }

                HStack(spacing: 5) {
                    qualityPill(for: song)

                    if song.isVip {
                        Text("VIP")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.vipGold)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(palette.vipGold.opacity(0.7), lineWidth: 0.7)
                            )
                    }

                    Text(songSubtitle(song))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if song.durationMs > 0 {
                Text(formatDuration(song.durationMs))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.textTertiary)
            }

            if let onMoreSongAction {
                Button {
                    BreezeHaptics.lightImpact()
                    onMoreSongAction(song)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多操作")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isSubVersion ? 9 : 11)
        .contentShape(Rectangle())
        .onTapGesture {
            BreezeHaptics.lightImpact()
            isSearchFieldFocused = false
            onPlaySong(song, contextQueue)
        }
    }

    // MARK: - Lyric Highlight Snippet Card

    private func lyricSnippetSongCard(song: Song, contextQueue: [Song]) -> some View {
        let snippet = song.matchedLyricSnippet.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 0) {
            songRowContent(song: song, contextQueue: contextQueue, isSubVersion: false, versionBadge: nil)

            if !snippet.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(palette.brandPrimary)
                        .frame(width: 3)

                    Text(highlightedText(snippet, query: viewModel.activeSearchKeyword))
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                        .lineSpacing(3)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 12)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.cardSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(palette.divider, lineWidth: 0.7)
                )
        )
    }

    // MARK: - Playlist / Album / Artist Cards

    private func playlistRowCard(_ playlist: PlaylistItem) -> some View {
        Button {
            BreezeHaptics.lightImpact()
            isSearchFieldFocused = false
            onOpenPlaylist(playlist, [])
        } label: {
            HStack(spacing: 12) {
                searchArtwork(urlString: playlist.coverUrl, size: 56, cornerRadius: 12, symbol: "music.note.list")

                VStack(alignment: .leading, spacing: 4) {
                    Text(highlightedText(playlist.name, query: viewModel.activeSearchKeyword))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        if playlist.trackCount > 0 {
                            Text("\(playlist.trackCount) 首")
                        }
                        if !playlist.creatorName.isEmpty {
                            Text("by \(playlist.creatorName)")
                                .lineLimit(1)
                        }
                        if playlist.playCount > 0 {
                            Text("播放 \(formatCount(playlist.playCount))")
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(palette.divider, lineWidth: 0.7)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func albumRowCard(_ album: AlbumItem) -> some View {
        Button {
            BreezeHaptics.lightImpact()
            isSearchFieldFocused = false
            onOpenAlbum(album)
        } label: {
            HStack(spacing: 12) {
                searchArtwork(urlString: album.coverUrl, size: 56, cornerRadius: 12, symbol: "opticaldisc")

                VStack(alignment: .leading, spacing: 4) {
                    Text(highlightedText(album.name, query: viewModel.activeSearchKeyword))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(album.artist.isEmpty ? "未知歌手" : album.artist)
                            .lineLimit(1)
                        if !album.publishDate.isEmpty {
                            Text("·")
                            Text(album.publishDate)
                        }
                        if album.songCount > 0 {
                            Text("·")
                            Text("\(album.songCount) 首")
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(palette.divider, lineWidth: 0.7)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func artistRowCard(_ artist: ArtistItem) -> some View {
        Button {
            BreezeHaptics.lightImpact()
            isSearchFieldFocused = false
            onOpenArtist(artist)
        } label: {
            HStack(spacing: 12) {
                searchArtwork(urlString: artist.avatarUrl, size: 54, cornerRadius: 27, symbol: "person.fill")

                VStack(alignment: .leading, spacing: 4) {
                    Text(highlightedText(artist.name, query: viewModel.activeSearchKeyword))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        if artist.songCount > 0 {
                            Text("单曲 \(artist.songCount)")
                        }
                        if artist.albumCount > 0 {
                            Text("专辑 \(artist.albumCount)")
                        }
                        if artist.songCount == 0 && artist.albumCount == 0 {
                            Text("查看歌手主页与精选作品")
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(palette.divider, lineWidth: 0.7)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Shared UI Helpers

    private func sectionHeader(
        title: String,
        subtitle: String? = nil,
        actionLabel: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(palette.textPrimary)

            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.brandPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(palette.brandPrimary.opacity(0.12), in: Capsule())
            }

            Spacer()

            if let actionLabel, let action {
                Button {
                    BreezeHaptics.selection()
                    action()
                } label: {
                    HStack(spacing: 2) {
                        Text(actionLabel)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var paginationFooterView: some View {
        if viewModel.isLoadingMore {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .tint(palette.brandPrimary)
                Text("正在加载更多结果...")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        } else if !viewModel.hasMore {
            Text("已展示全部检索结果")
                .font(.system(size: 12))
                .foregroundStyle(palette.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
        }
    }

    private func emptySearchStateView(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "music.note.tv")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(palette.textTertiary)
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 84)
    }

    private func searchArtwork(
        urlString: String,
        size: CGFloat,
        cornerRadius: CGFloat,
        symbol: String
    ) -> some View {
        let normalized = urlString
            .replacingOccurrences(of: "{size}", with: "240")
            .replacingOccurrences(of: "http://", with: "https://")
        let resolvedURL = URL(string: normalized)
        return AsyncImage(url: resolvedURL) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                ZStack {
                    palette.surfaceVariant
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.36, weight: .medium))
                        .foregroundStyle(palette.textTertiary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    @ViewBuilder
    private func qualityPill(for song: Song) -> some View {
        let badge = WidgetPlaybackSnapshot.resolveSongQualityBadge(song)
        if !badge.isEmpty {
            let color: Color = (badge == "Hi-Res") ? palette.amberAccent : palette.mintAccent
            Text(badge)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(color)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(color.opacity(0.65), lineWidth: 0.7)
                )
        }
    }

    private func songSubtitle(_ song: Song) -> String {
        let artist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let album = song.album.trimmingCharacters(in: .whitespacesAndNewlines)
        if !artist.isEmpty && !album.isEmpty {
            return "\(artist) · \(album)"
        }
        return !artist.isEmpty ? artist : (album.isEmpty ? "未知歌手" : album)
    }

    private func resolveVersionBadge(for song: Song) -> String {
        if !song.versionTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return song.versionTag
        }
        let lower = song.title.lowercased()
        if lower.contains("live") || lower.contains("现场") { return "Live" }
        if lower.contains("伴奏") || lower.contains("inst") { return "伴奏" }
        if lower.contains("dj") || lower.contains("remix") { return "Remix" }
        if lower.contains("翻唱") || lower.contains("cover") { return "翻唱" }
        if lower.contains("重制") || lower.contains("remaster") { return "重制" }
        if lower.contains("纯音乐") || lower.contains("钢琴") { return "纯音乐" }
        return "其他版本"
    }

    private func highlightedText(_ source: String, query: String) -> AttributedString {
        var attributed = AttributedString(source)
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuery.isEmpty else { return attributed }

        let tokens = cleanQuery
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
        let searchTargets = tokens.isEmpty ? [cleanQuery] : tokens

        for token in searchTargets {
            var searchStart = attributed.startIndex
            while searchStart < attributed.endIndex,
                  let range = attributed[searchStart...].range(of: token, options: .caseInsensitive) {
                attributed[range].foregroundColor = palette.brandPrimary
                attributed[range].font = .system(size: 15, weight: .semibold)
                searchStart = range.upperBound
            }
        }
        return attributed
    }

    private func triggerSearch(_ rawKeyword: String) {
        let clean = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        BreezeHaptics.lightImpact()
        isSearchFieldFocused = false
        viewModel.search(clean)
    }

    private func formatDuration(_ ms: Int64) -> String {
        let totalSec = max(0, Int(ms / 1000))
        let minutes = totalSec / 60
        let seconds = totalSec % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func formatCount(_ count: Int64) -> String {
        if count >= 100_000_000 {
            return String(format: "%.1f亿", Double(count) / 100_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1f万", Double(count) / 10_000.0)
        }
        return "\(count)"
    }
}

// MARK: - Native SwiftUI Flow Chip Layout (Zero GeometryReader Hacks)

/// 原生 SwiftUI `Layout` 流式胶囊排布器，用于搜索历史与风格标签的自然换行。
public struct BreezeFlowChipLayout: Layout {
    public var horizontalSpacing: CGFloat
    public var verticalSpacing: CGFloat

    public init(horizontalSpacing: CGFloat = 8, verticalSpacing: CGFloat = 8) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    public func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var cursorX: CGFloat = 0
        var cursorY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if cursorX > 0 && cursorX + size.width > maxWidth {
                cursorX = 0
                cursorY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            totalWidth = max(totalWidth, cursorX + size.width)
            cursorX += size.width + horizontalSpacing
        }

        let finalHeight = subviews.isEmpty ? 0 : (cursorY + rowHeight)
        return CGSize(
            width: maxWidth.isFinite ? maxWidth : totalWidth,
            height: finalHeight
        )
    }

    public func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var cursorX = bounds.minX
        var cursorY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if cursorX > bounds.minX && cursorX + size.width > bounds.maxX {
                cursorX = bounds.minX
                cursorY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: cursorX, y: cursorY),
                proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
            )
            rowHeight = max(rowHeight, size.height)
            cursorX += size.width + horizontalSpacing
        }
    }
}
