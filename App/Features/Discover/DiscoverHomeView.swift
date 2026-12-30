import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import BreezeRecommendation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Anchor Preference Key for Borderless Personal FM Mode Popover

private struct PersonalFmModeAnchorPreferenceKey: PreferenceKey {
    static let defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

private let discoverRootCoordinateSpaceName = "breezeDiscoverRootSpace"

// MARK: - DiscoverHomeView (Main Discover Hub — 1:1 Android Parity)

/// 「发现」首页全矩阵（1:1 复刻安卓版视觉、信息架构、精简猜你喜欢与 4 语种新歌速递）：
/// 1. 顶部自然问候标题栏 + 无边框听歌识曲纯圆钮 + 紧凑搜索胶囊；
/// 2. 每日推荐暖珊瑚渐变大横幅（宽屏独立页与「猜你喜欢」并排呈现）；
/// 3. 黄金精简「猜你喜欢」黑胶封套画境卡 + 样式 C 极简模式微胶囊 (`BreezeAnchoredPopup`) + 无圆底流体刷新 + 贴底 3 键操控；
/// 4. 开放式「新歌速递」（`BreezeSlidingCategoryTabs` 4 语种：华语 / 欧美 / 日韩 / 粤语 + 三行横向歌曲流 + `BreezeMicroQualityBadge`）；
/// 5. 开放式「巅峰排行榜」（`BreezeSlidingCategoryTabs` 多彩下划线分类 + 横向微渐变榜单卡）；
/// 6. 画廊式「精选场景电台」（无外框大封面 + FM 频率 + 主题色播放圆钮）；
/// 7. 页面最底部「灵感歌单」（`BreezeSlidingCategoryTabs` 精选 / 场景 + 无框刷新与更多 + 纯封面画廊）。
public struct DiscoverHomeView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeBottomContentInset) private var bottomContentInset
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @Bindable public var viewModel: DiscoverViewModel
    public var currentSong: Song?
    public var isPlaying: Bool
    public var showSettingsButton: Bool

    public var onSearchClick: () -> Void
    public var onRecognizeClick: () -> Void
    public var onSettingsClick: () -> Void
    public var onOpenDailyRecommend: () -> Void
    public var onOpenNewSongExpress: () -> Void
    public var onOpenRadioSquare: (_ channelId: String?) -> Void
    public var onOpenRankSquare: (_ rankId: Int?) -> Void
    public var onOpenInspirationPlaylists: (_ tab: InspirationCurationTab, _ sceneId: String) -> Void
    public var onOpenPlaylist: (_ playlistId: String) -> Void
    public var onOpenRecommendationPreference: () -> Void

    public var onPlaySongs: (_ song: Song, _ queue: [Song], _ sourceKey: String) -> Void
    public var onPlayPersonalFm: (_ song: Song, _ queue: [Song]) -> Void
    public var onTogglePlayPause: () -> Void
    public var onSongMoreClick: (_ song: Song) -> Void
    public var onToggleFavoriteSong: ((_ song: Song) -> Void)?

    @State private var showPersonalFmQueueSheet = false
    @State private var showFmModeMenu = false
    @State private var fmModeAnchorRect: CGRect = .zero
    @State private var quickRadioSheetChannel: FmChannel?
    @State private var quickRadioSongs: [Song] = []
    @State private var quickRadioLoading = false
    @State private var quickRadioAppending = false
    @State private var loadingRankPlayId: Int?
    @State private var newSongsRefreshSpin = 0
    @State private var curationRefreshSpin = 0

    public init(
        viewModel: DiscoverViewModel,
        currentSong: Song? = nil,
        isPlaying: Bool = false,
        showSettingsButton: Bool = true,
        onSearchClick: @escaping () -> Void = {},
        onRecognizeClick: @escaping () -> Void = {},
        onSettingsClick: @escaping () -> Void = {},
        onOpenDailyRecommend: @escaping () -> Void = {},
        onOpenNewSongExpress: @escaping () -> Void = {},
        onOpenRadioSquare: @escaping (_ channelId: String?) -> Void = { _ in },
        onOpenRankSquare: @escaping (_ rankId: Int?) -> Void = { _ in },
        onOpenInspirationPlaylists: @escaping (_ tab: InspirationCurationTab, _ sceneId: String) -> Void = { _, _ in },
        onOpenPlaylist: @escaping (_ playlistId: String) -> Void = { _ in },
        onOpenRecommendationPreference: @escaping () -> Void = {},
        onPlaySongs: @escaping (_ song: Song, _ queue: [Song], _ sourceKey: String) -> Void = { _, _, _ in },
        onPlayPersonalFm: @escaping (_ song: Song, _ queue: [Song]) -> Void = { _, _ in },
        onTogglePlayPause: @escaping () -> Void = {},
        onSongMoreClick: @escaping (_ song: Song) -> Void = { _ in },
        onToggleFavoriteSong: ((_ song: Song) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.currentSong = currentSong
        self.isPlaying = isPlaying
        self.showSettingsButton = showSettingsButton
        self.onSearchClick = onSearchClick
        self.onRecognizeClick = onRecognizeClick
        self.onSettingsClick = onSettingsClick
        self.onOpenDailyRecommend = onOpenDailyRecommend
        self.onOpenNewSongExpress = onOpenNewSongExpress
        self.onOpenRadioSquare = onOpenRadioSquare
        self.onOpenRankSquare = onOpenRankSquare
        self.onOpenInspirationPlaylists = onOpenInspirationPlaylists
        self.onOpenPlaylist = onOpenPlaylist
        self.onOpenRecommendationPreference = onOpenRecommendationPreference
        self.onPlaySongs = onPlaySongs
        self.onPlayPersonalFm = onPlayPersonalFm
        self.onTogglePlayPause = onTogglePlayPause
        self.onSongMoreClick = onSongMoreClick
        self.onToggleFavoriteSong = onToggleFavoriteSong
    }

    private var isWideStandaloneDiscover: Bool {
        adaptiveLayout.useWideStandaloneDiscover
    }

    private var isCurrentSongInPersonalFm: Bool {
        guard let active = viewModel.activePersonalFmCard?.song else { return false }
        return DiscoverFormatters.isSameSong(currentSong, active)
    }

    private var fallbackCoverPool: [String] {
        var result: [String] = []
        var seen = Set<String>()
        let sources: [String] =
            viewModel.dailyRecommendSongs.map(\.coverUrl)
            + viewModel.currentNewSongs.map(\.coverUrl)
            + viewModel.personalFmCards.map(\.song.coverUrl)
            + viewModel.ranks.map(\.coverUrl)
        for url in sources where !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if seen.insert(url).inserted {
                result.append(url)
            }
        }
        return result
    }

    private var fmModePopupEdgeInsets: EdgeInsets {
        guard fmModeAnchorRect != .zero else {
            return EdgeInsets(top: 260, leading: 16, bottom: 16, trailing: 56)
        }
        let topOffset = max(64, fmModeAnchorRect.maxY + 6)
        let leadingOffset = max(16, fmModeAnchorRect.maxX - 236)
        return EdgeInsets(top: topOffset, leading: leadingOffset, bottom: 16, trailing: 0)
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            BreezeStageBackground {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        // 1. 顶部自然问候标题栏 + 听歌识曲圆钮 + 紧凑搜索胶囊
                        discoverTopHeaderSection

                        if viewModel.isInitialLoading && viewModel.dailyRecommendSongs.isEmpty {
                            ProgressView()
                                .progressViewStyle(.linear)
                                .tint(palette.brandPrimary)
                        }

                        // 2 & 3. 每日推荐大横幅 + 精简猜你喜欢（宽屏独立发现页采用并排布局）
                        if isWideStandaloneDiscover {
                            HStack(alignment: .center, spacing: 16) {
                                dailyRecommendHeroBanner
                                    .frame(maxWidth: .infinity)
                                personalFmStageCard
                                    .frame(maxWidth: .infinity)
                            }
                        } else {
                            dailyRecommendHeroBanner
                            personalFmStageCard
                        }

                        // 4. 新歌速递（4 语种开放式滑条 + 横向三行歌曲流）
                        newSongExpressPreviewSection

                        // 5. 巅峰排行榜（开放式分类下划线 Tab + 横向微渐变榜单卡）
                        if !viewModel.ranks.isEmpty {
                            topRanksPreviewSection
                        }

                        // 6. 精选场景电台（画廊无外框大封面卡）
                        if !viewModel.fmChannels.isEmpty {
                            radioPreviewGallerySection
                        }

                        // 7. 灵感歌单（移至页面最下方，严格对齐安卓顺序）
                        inspirationPreviewGallerySection
                    }
                    .padding(
                        .leading,
                        adaptiveLayout.horizontalContentPadding
                            + ((adaptiveLayout.isLargeScreenDevice && adaptiveLayout.navigationMode != .dualPaneHome)
                                ? (isEnglish ? 78 : 66)
                                : 0)
                    )
                    .padding(.trailing, adaptiveLayout.horizontalContentPadding)
                    .padding(.top, 10)
                    .padding(.bottom, bottomContentInset + 12)
                    .frame(maxWidth: adaptiveLayout.navigationMode == .dualPaneHome ? .infinity : 920)
                    .frame(maxWidth: .infinity)
                }
                .breezeSoftTopScrollEdge()
                .breezeSoftBottomScrollEdge()
                .refreshable {
                    await viewModel.refreshAll(forceNetwork: true)
                }
            }

            // 底部浮动轻提示与「不喜欢」4.5 秒防误触撤销条
            VStack(spacing: 10) {
                if let undoToken = viewModel.dislikeUndoToken {
                    dislikeUndoBanner(token: undoToken)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let toast = viewModel.toastMessage {
                    discoverToastPill(toast)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, max(24, bottomContentInset - 4))
            .animation(BreezeMotion.resolved(BreezeMotion.floatingPopupEnter, reducedMotion: reduceMotion), value: viewModel.dislikeUndoToken?.id)
            .animation(BreezeMotion.resolved(BreezeMotion.floatingPopupEnter, reducedMotion: reduceMotion), value: viewModel.toastMessage)
        }
        .coordinateSpace(name: discoverRootCoordinateSpaceName)
        .onPreferenceChange(PersonalFmModeAnchorPreferenceKey.self) { rect in
            guard rect != .zero else { return }
            let changed = abs(rect.minX - fmModeAnchorRect.minX) > 1.0
                || abs(rect.minY - fmModeAnchorRect.minY) > 1.0
                || abs(rect.width - fmModeAnchorRect.width) > 1.0
                || abs(rect.height - fmModeAnchorRect.height) > 1.0
            if changed {
                fmModeAnchorRect = rect
            }
        }
        .breezeAnchoredPopupOverlay(
            isPresented: $showFmModeMenu,
            width: 236,
            cornerRadius: 18,
            anchor: .topTrailing,
            alignment: fmModeAnchorRect != .zero ? .topLeading : .topTrailing,
            edgeInsets: fmModePopupEdgeInsets
        ) { dismiss in
            PersonalFmModePopupMenuList(
                selectedMode: viewModel.fmMode,
                isDark: palette.isDark,
                isEnglish: isEnglish,
                palette: palette,
                onSelect: { targetMode in
                    dismiss()
                    guard targetMode != viewModel.fmMode else { return }
                    BreezeHaptics.selection()
                    Task {
                        // 仅刷新候选列表与模式，绝不意外自动起播
                        _ = await viewModel.switchPersonalFmMode(targetMode)
                    }
                }
            )
        }
        .onAppear {
            viewModel.bootstrapIfNeeded()
        }
        .onChange(of: currentSong?.id) { _, _ in
            viewModel.syncCurrentPlayingSong(currentSong)
        }
        .sheet(isPresented: $showPersonalFmQueueSheet) {
            PersonalFmQueueDrawerSheet(
                viewModel: viewModel,
                currentSong: currentSong,
                onPlaySong: { song, queue in
                    showPersonalFmQueueSheet = false
                    onPlayPersonalFm(song, queue)
                },
                onSongMoreClick: { song in
                    showPersonalFmQueueSheet = false
                    onSongMoreClick(song)
                },
                onOpenPreference: {
                    showPersonalFmQueueSheet = false
                    onOpenRecommendationPreference()
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $quickRadioSheetChannel) { channel in
            QuickRadioPreviewSheet(
                channel: channel,
                songs: quickRadioSongs,
                isLoading: quickRadioLoading,
                isAppending: quickRadioAppending,
                currentSong: currentSong,
                onPlaySong: { song, list in
                    quickRadioSheetChannel = nil
                    onPlaySongs(song, list, "radio:\(channel.id)")
                },
                onRefreshBatch: {
                    Task {
                        quickRadioLoading = true
                        let loaded = await viewModel.loadRadioStationSongs(
                            channelId: channel.id,
                            size: 20,
                            forceNextBatch: true,
                            append: false
                        )
                        if !loaded.isEmpty { quickRadioSongs = loaded }
                        quickRadioLoading = false
                    }
                },
                onAppendBatch: {
                    guard !quickRadioAppending else { return }
                    Task {
                        quickRadioAppending = true
                        let merged = await viewModel.loadRadioStationSongs(
                            channelId: channel.id,
                            size: 20,
                            forceNextBatch: true,
                            append: true
                        )
                        if !merged.isEmpty { quickRadioSongs = merged }
                        quickRadioAppending = false
                    }
                },
                onOpenFullRadio: {
                    let targetId = channel.id
                    quickRadioSheetChannel = nil
                    onOpenRadioSquare(targetId)
                },
                onSongMoreClick: onSongMoreClick
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - 1. Top Header (1:1 Android DiscoverTopHeader)

    private var discoverTopHeaderSection: some View {
        let greeting = DiscoverFormatters.timeGreeting(palette: palette)

        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(breezeText("发现", "Discover", isEnglish: isEnglish))
                    .font(.system(size: 26, weight: .heavy))
                    .tracking(0.5)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                if !isEnglish {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(greeting.accent)
                            .frame(width: 6, height: 6)
                        Text(greeting.message)
                            .font(.system(size: 12, weight: .medium))
                            .tracking(0.2)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                BreezeAudioMatchEntryButton(
                    containerSize: 36,
                    iconSize: 20,
                    action: onRecognizeClick
                )

                Button {
                    BreezeHaptics.selection()
                    onSearchClick()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(palette.brandPrimary)
                        Text(breezeText("搜索", "Search", isEnglish: isEnglish))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: true)
                    }
                    .padding(.horizontal, 13)
                    .frame(height: 36)
                    .background(palette.cardSurface, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(breezeText("搜索音乐", "Search", isEnglish: isEnglish))
                .accessibilityIdentifier("breeze.discover.search")
            }
        }
        .padding(.top, 6)
    }

    // MARK: - 2. Daily Recommend Hero Banner (1:1 Android DailyRecommendBanner)

    private var dailyRecommendHeroBanner: some View {
        let dateText = DiscoverFormatters.todaySlashLabel()
        let bgColors: [Color] = palette.isDark
            ? [Color(rgbHex: 0x281A28), Color(rgbHex: 0x1B1C30), Color(rgbHex: 0x141C2E)]
            : [Color(rgbHex: 0xFFEAE4), Color(rgbHex: 0xFFF4F0), Color(rgbHex: 0xF3F8FF)]
        let titleColor = palette.isDark ? Color.white : Color(rgbHex: 0x141C2B)
        let subColor = palette.isDark ? Color.white.opacity(0.72) : Color(rgbHex: 0x52637A)
        let bannerShape = RoundedRectangle(cornerRadius: 28, style: .continuous)

        return HStack(spacing: 10) {
            DiscoverStaggeredThreeCovers(
                songs: Array(viewModel.dailyRecommendSongs.prefix(3)),
                primarySize: 88,
                secondarySize: 76,
                tertiarySize: 64
            )

            VStack(alignment: .center, spacing: 3) {
                Text(dateText)
                    .font(.system(size: 13, weight: .heavy).monospacedDigit())
                    .tracking(1.2)
                    .foregroundStyle(palette.coralAccent)
                    .lineLimit(1)

                Text(breezeText("每日推荐", "Daily Picks", isEnglish: isEnglish))
                    .font(.system(size: isEnglish ? 18.5 : 20, weight: .heavy))
                    .tracking(0.5)
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)

                if !isEnglish {
                    Text(
                        viewModel.dailyRecommendSongs.isEmpty
                            ? "懂你的今日专属旋律"
                            : "今日精选 \(viewModel.dailyRecommendSongs.count) 首"
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(subColor)
                    .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)

            Button {
                BreezeHaptics.mediumImpact()
                if let first = viewModel.dailyRecommendSongs.first {
                    onPlaySongs(first, viewModel.dailyRecommendSongs, "daily_recommend")
                } else {
                    viewModel.showToast(breezeText("每日推荐正在加载中", "Loading daily picks...", isEnglish: isEnglish))
                }
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(palette.coralAccent, in: Circle())
                    .shadow(color: palette.coralAccent.opacity(0.36), radius: 10, x: 0, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(breezeText("播放每日推荐", "Play Daily Picks", isEnglish: isEnglish))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 146)
        .background(
            LinearGradient(colors: bgColors, startPoint: .topLeading, endPoint: .bottomTrailing),
            in: bannerShape
        )
        .shadow(
            color: palette.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.07),
            radius: 14,
            x: 0,
            y: 5
        )
        .contentShape(bannerShape)
        .onTapGesture {
            BreezeHaptics.selection()
            onOpenDailyRecommend()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(breezeText("每日推荐", "Daily Picks", isEnglish: isEnglish))
        .accessibilityIdentifier("breeze.discover.dailyBanner")
    }

    // MARK: - 3. Personal FM Compact Stage Card (1:1 Android PersonalFmPlayerCard)

    private var personalFmStageCard: some View {
        PersonalFmStageCardView(
            activeCard: viewModel.activePersonalFmCard,
            mode: viewModel.fmMode,
            autoRefillEnabled: viewModel.autoRefillEnabled,
            isPlaying: isCurrentSongInPersonalFm && isPlaying,
            isRefreshing: viewModel.personalFmRefreshing,
            totalCount: viewModel.personalFmCards.count,
            sceneIsActive: scenePhase == .active,
            onOpenQueueSheet: {
                showFmModeMenu = false
                showPersonalFmQueueSheet = true
            },
            onSelectMode: { nextMode in
                Task {
                    // 仅刷新候选列表与模式，绝不意外自动起播
                    _ = await viewModel.switchPersonalFmMode(nextMode)
                }
            },
            onToggleAutoRefill: {
                Task {
                    await viewModel.setAutoRefillEnabled(!viewModel.autoRefillEnabled)
                }
            },
            onRefreshBatch: {
                Task {
                    // 严格对齐 Android v1.6.0：刷新「猜你喜欢」仅刷新候选列表，绝不意外自动起播
                    let loaded = await viewModel.refreshPersonalFm(force: true)
                    if !loaded.isEmpty {
                        viewModel.showToast(
                            breezeText(
                                "已按「\(viewModel.fmMode.label)」模式焕新 \(loaded.count) 首推荐",
                                "Refreshed \(loaded.count) tracks",
                                isEnglish: isEnglish
                            )
                        )
                    }
                }
            },
            onTogglePlayPause: {
                if isCurrentSongInPersonalFm {
                    onTogglePlayPause()
                } else if let active = viewModel.activePersonalFmCard?.song {
                    onPlayPersonalFm(active, viewModel.personalFmSongs)
                } else {
                    Task {
                        let loaded = await viewModel.refreshPersonalFm(force: true)
                        if let first = loaded.first {
                            onPlayPersonalFm(first.song, loaded.map(\.song))
                        }
                    }
                }
            },
            onSkipNext: {
                Task {
                    if let target = await viewModel.skipToNextPersonalFm() {
                        onPlayPersonalFm(target.song, target.queue)
                    }
                }
            },
            onToggleLike: {
                guard let song = viewModel.activePersonalFmCard?.song else { return }
                BreezeHaptics.favoritePop()
                if let onToggleFavoriteSong {
                    onToggleFavoriteSong(song)
                } else {
                    Task {
                        _ = await viewModel.toggleLikePersonalFmSong(song)
                    }
                }
            },
            onDislikeSong: {
                guard let song = viewModel.activePersonalFmCard?.song else { return }
                let wasPlaying = isCurrentSongInPersonalFm
                let res = viewModel.dislikePersonalFmSong(song, isArtistDislike: false, wasPlayingFm: wasPlaying)
                if wasPlaying, let nextSong = res.nextSong {
                    onPlayPersonalFm(nextSong, res.remaining)
                }
            },
            onDislikeArtist: {
                guard let song = viewModel.activePersonalFmCard?.song else { return }
                let wasPlaying = isCurrentSongInPersonalFm
                let res = viewModel.dislikePersonalFmSong(song, isArtistDislike: true, wasPlayingFm: wasPlaying)
                if wasPlaying, let nextSong = res.nextSong {
                    onPlayPersonalFm(nextSong, res.remaining)
                }
            },
            isModeMenuExpanded: showFmModeMenu,
            onToggleModeMenu: {
                BreezeHaptics.selection()
                showFmModeMenu.toggle()
            }
        )
    }

    // MARK: - 4. New Song Express Preview Section (4 Languages + BreezeSlidingCategoryTabs)

    private var newSongExpressPreviewSection: some View {
        let violet = palette.isDark ? Color(rgbHex: 0x9688FF) : palette.violetAccent
        let previewSongs = Array(viewModel.currentNewSongs.prefix(18))
        let columns: [[Song]] = stride(from: 0, to: previewSongs.count, by: 3).map {
            Array(previewSongs[$0 ..< min($0 + 3, previewSongs.count)])
        }
        let langTabs: [BreezeSlidingCategoryTabItem<NewSongLanguage>] = NewSongLanguage.allCases.map { lang in
            BreezeSlidingCategoryTabItem(
                key: lang,
                label: lang.localizedLabel(isEnglish: isEnglish),
                accentColor: violet
            )
        }

        return VStack(alignment: .leading, spacing: 0) {
            // 1. 开放式标题栏（无胶囊包裹）
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(breezeText("新歌速递", "New Releases", isEnglish: isEnglish))
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    if !isEnglish {
                        Text("/ \(DiscoverFormatters.recentSevenDayRangeText())")
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundStyle(violet)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    Button {
                        BreezeHaptics.lightImpact()
                        newSongsRefreshSpin += 1
                        Task {
                            await viewModel.selectNewSongLanguage(
                                viewModel.selectedNewSongLanguage,
                                forceRefresh: true
                            )
                        }
                    } label: {
                        BreezeFluidRefreshIcon(
                            tint: palette.textSecondary,
                            isRefreshing: viewModel.newSongsLoading,
                            spinTrigger: newSongsRefreshSpin,
                            size: 16
                        )
                        .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.newSongsLoading)
                    .accessibilityLabel(breezeText("刷新新歌速递", "Refresh New Releases", isEnglish: isEnglish))

                    Button {
                        BreezeHaptics.selection()
                        onOpenNewSongExpress()
                    } label: {
                        HStack(spacing: 2) {
                            Text(breezeText("查看全部", "See All", isEnglish: isEnglish))
                                .font(.system(size: 12.5, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(palette.textSecondary)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("breeze.discover.newSongs.more")
                }
            }
            .padding(.bottom, 6)

            // 2. 4 语种开放式滑条（华语 / 欧美 / 日韩 / 粤语）+ 右侧无框轻盈「全播」
            BreezeSlidingCategoryTabs(
                tabs: langTabs,
                selectedKey: viewModel.selectedNewSongLanguage,
                itemSpacing: isEnglish ? 16 : 22,
                fontSize: 13.5,
                indicatorWidth: 18,
                scrollable: true,
                onSelectTab: { lang in
                    BreezeHaptics.selection()
                    Task { await viewModel.selectNewSongLanguage(lang, forceRefresh: false) }
                },
                trailingContent: {
                    if !viewModel.currentNewSongs.isEmpty {
                        Button {
                            BreezeHaptics.mediumImpact()
                            if let first = viewModel.currentNewSongs.first {
                                onPlaySongs(
                                    first,
                                    viewModel.currentNewSongs,
                                    "new_songs:\(viewModel.selectedNewSongLanguage.rawValue)"
                                )
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text(breezeText("全播", "Play All", isEnglish: isEnglish))
                                    .font(.system(size: 12.5, weight: .bold))
                            }
                            .foregroundStyle(violet)
                            .padding(.horizontal, 4)
                            .padding(.bottom, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            )

            Rectangle()
                .fill(palette.textPrimary.opacity(0.06))
                .frame(height: 0.5)
                .padding(.bottom, 14)

            // 3. 开放式 3 行横向滚动歌曲流
            if viewModel.newSongsLoading && columns.isEmpty {
                ProgressView()
                    .tint(violet)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else if columns.isEmpty {
                Text(breezeText("正在同步近期发行新歌...", "Loading new releases...", isEnglish: isEnglish))
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else {
                let keyedColumns: [(key: String, group: [Song])] = columns.enumerated().map { idx, group in
                    (key: group.first?.id ?? "new_song_col_\(idx)", group: group)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 20) {
                        ForEach(keyedColumns, id: \.key) { col in
                            let group = col.group
                            VStack(spacing: 4) {
                                ForEach(Array(group.enumerated()), id: \.element.id) { rowIdx, song in
                                    let isPlayingTrack = DiscoverFormatters.isSameSong(currentSong, song)
                                    newSongPreviewRow(
                                        song: song,
                                        isPlaying: isPlayingTrack,
                                        accent: violet,
                                        onTap: {
                                            onPlaySongs(
                                                song,
                                                viewModel.currentNewSongs,
                                                "new_songs:\(viewModel.selectedNewSongLanguage.rawValue)"
                                            )
                                        },
                                        onMore: { onSongMoreClick(song) }
                                    )

                                    if rowIdx < group.count - 1 {
                                        Rectangle()
                                            .fill(palette.textPrimary.opacity(0.05))
                                            .frame(height: 0.5)
                                            .padding(.leading, 66)
                                    }
                                }
                            }
                            .frame(width: 290)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    private func newSongPreviewRow(
        song: Song,
        isPlaying: Bool,
        accent: Color,
        onTap: @escaping () -> Void,
        onMore: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomLeading) {
                DiscoverArtworkView(
                    urlString: song.coverUrl,
                    size: 52,
                    cornerRadius: 13,
                    fallbackIcon: "music.note",
                    fallbackTint: accent
                )

                if isPlaying {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.black.opacity(0.36))
                        .frame(width: 52, height: 52)
                        .overlay(
                            Image(systemName: "waveform")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                        )
                } else if song.publishDate.count >= 10 {
                    Text(String(song.publishDate.dropFirst(5)))
                        .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(
                            Color.black.opacity(0.62),
                            in: UnevenRoundedRectangle(topTrailingRadius: 7)
                        )
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(isPlaying ? accent : palette.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    DiscoverQualityBadge(song: song)
                    Text(song.artist.isEmpty ? breezeText("未知歌手", "Unknown Artist", isEnglish: isEnglish) : song.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                BreezeHaptics.selection()
                onMore()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(isPlaying ? accent : palette.textSecondary.opacity(0.65))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(breezeText("更多操作", "More actions", isEnglish: isEnglish))
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .background(
            isPlaying ? accent.opacity(0.10) : Color.clear,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            BreezeHaptics.lightImpact()
            onTap()
        }
        .contextMenu {
            Button(breezeText("立即播放", "Play Now", isEnglish: isEnglish), systemImage: "play.fill") {
                BreezeHaptics.lightImpact()
                onTap()
            }
            if let onToggleFavoriteSong {
                Button(
                    breezeText(song.isFavorite ? "取消喜欢" : "收藏喜欢", song.isFavorite ? "Remove Favorite" : "Favorite", isEnglish: isEnglish),
                    systemImage: song.isFavorite ? "heart.slash" : "heart"
                ) {
                    BreezeHaptics.favoritePop()
                    onToggleFavoriteSong(song)
                }
            }
            Button(breezeText("更多操作", "More Actions", isEnglish: isEnglish), systemImage: "ellipsis.circle") {
                BreezeHaptics.selection()
                onMore()
            }
        }
    }

    // MARK: - 5. Official Top Ranks Preview Section (BreezeSlidingCategoryTabs)

    private var topRanksPreviewSection: some View {
        let filteredRanks: [RankItem] = viewModel.selectedHomeRankCategory == "全部"
            ? viewModel.ranks
            : viewModel.ranks.filter { ($0.category.isEmpty ? "特色热榜" : $0.category) == viewModel.selectedHomeRankCategory }
        let rankTabs: [BreezeSlidingCategoryTabItem<String>] = viewModel.rankCategories.map { cat in
            BreezeSlidingCategoryTabItem(
                key: cat,
                label: localizedRankCategory(cat),
                accentColor: DiscoverFormatters.rankCategoryAccentColor(cat, palette: palette)
            )
        }

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(breezeText("巅峰排行榜", "Charts", isEnglish: isEnglish))
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)

                Spacer()

                Button {
                    BreezeHaptics.selection()
                    onOpenRankSquare(nil)
                } label: {
                    ZStack {
                        Circle()
                            .fill(palette.cardSurface)
                            .frame(width: 36, height: 36)
                            .shadow(
                                color: palette.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.055),
                                radius: 8,
                                x: 0,
                                y: 2
                            )

                        HStack(alignment: .bottom, spacing: 2.8) {
                            Capsule(style: .continuous)
                                .fill(palette.coralAccent)
                                .frame(width: 3.4, height: 9.5)
                            Capsule(style: .continuous)
                                .fill(palette.brandPrimary)
                                .frame(width: 3.4, height: 15.5)
                            Capsule(style: .continuous)
                                .fill(palette.mintAccent)
                                .frame(width: 3.4, height: 12.0)
                        }
                    }
                    .frame(width: 38, height: 38)
                    .contentShape(Circle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                .accessibilityLabel(
                    breezeText(
                        "全部 \(viewModel.ranks.count) 席巅峰排行榜",
                        "All \(viewModel.ranks.count) Charts",
                        isEnglish: isEnglish
                    )
                )
                .accessibilityIdentifier("breeze.discover.ranks.more")
            }
            .padding(.bottom, 10)

            if viewModel.rankCategories.count > 2 {
                BreezeSlidingCategoryTabs(
                    tabs: rankTabs,
                    selectedKey: viewModel.selectedHomeRankCategory,
                    itemSpacing: 20,
                    fontSize: 13.5,
                    indicatorWidth: 18,
                    scrollable: true,
                    onSelectTab: { category in
                        BreezeHaptics.selection()
                        withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reduceMotion)) {
                            viewModel.selectedHomeRankCategory = category
                        }
                    }
                )
                .padding(.bottom, 2)

                Rectangle()
                    .fill(palette.textPrimary.opacity(0.06))
                    .frame(height: 0.5)
                    .padding(.bottom, 15)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 16) {
                    ForEach(Array(filteredRanks.prefix(16))) { rank in
                        DiscoverRankCardView(
                            rank: rank,
                            isLoadingPlay: loadingRankPlayId == rank.rankId,
                            onTapCard: {
                                onOpenRankSquare(rank.rankId)
                            },
                            onTapPlay: {
                                Task {
                                    loadingRankPlayId = rank.rankId
                                    let songs = await viewModel.loadRankSongsForPlayback(
                                        rankId: rank.rankId,
                                        apiRankType: rank.apiRankType
                                    )
                                    loadingRankPlayId = nil
                                    if let first = songs.first {
                                        onPlaySongs(first, songs, "rank:\(rank.rankId)")
                                    } else {
                                        viewModel.showToast(breezeText("榜单歌曲加载失败", "Failed to load chart tracks", isEnglish: isEnglish))
                                    }
                                }
                            }
                        )
                        .frame(width: 268)
                        .contextMenu {
                            Button(breezeText("播放榜单", "Play Chart", isEnglish: isEnglish), systemImage: "play.fill") {
                                Task {
                                    loadingRankPlayId = rank.rankId
                                    let songs = await viewModel.loadRankSongsForPlayback(
                                        rankId: rank.rankId,
                                        apiRankType: rank.apiRankType
                                    )
                                    loadingRankPlayId = nil
                                    if let first = songs.first {
                                        onPlaySongs(first, songs, "rank:\(rank.rankId)")
                                    } else {
                                        viewModel.showToast(breezeText("榜单歌曲加载失败", "Failed to load chart tracks", isEnglish: isEnglish))
                                    }
                                }
                            }
                            Button(breezeText("查看榜单详情", "Open Chart", isEnglish: isEnglish), systemImage: "list.number") {
                                onOpenRankSquare(rank.rankId)
                            }
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    private func localizedRankCategory(_ category: String) -> String {
        guard isEnglish else { return category }
        switch category {
        case "全部": return "All"
        case "官方热榜": return "Official"
        case "曲风流派", "曲风语种": return "Genres"
        case "特色分类", "特色热榜": return "Featured"
        case "全球权威": return "Global"
        case "城市热歌", "地区语种": return "Regional"
        default: return category
        }
    }

    // MARK: - 6. Curated Scene Radio Preview Gallery (Borderless Gallery Cards)

    private var radioPreviewGallerySection: some View {
        let previewStations = Array(viewModel.fmChannels.prefix(16))
        let pool = fallbackCoverPool

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text(breezeText("精选场景电台", "Radio", isEnglish: isEnglish))
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)

                Spacer()

                Button {
                    BreezeHaptics.selection()
                    onOpenRadioSquare(nil)
                } label: {
                    HStack(spacing: 2) {
                        Text(breezeText("电台广场", "More", isEnglish: isEnglish))
                            .font(.system(size: 12.5, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(palette.textSecondary)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("breeze.discover.radio.more")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 16) {
                    ForEach(Array(previewStations.enumerated()), id: \.element.id) { idx, channel in
                        let fallbackCover = pool.isEmpty ? "" : pool[(idx + 2) % pool.count]
                        radioPreviewCard(channel, fallbackCover: fallbackCover)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    private func radioPreviewCard(_ channel: FmChannel, fallbackCover: String) -> some View {
        let coverSize: CGFloat = adaptiveLayout.isLargeScreenDevice ? 164 : 148
        let cornerRadius: CGFloat = adaptiveLayout.isLargeScreenDevice ? 24 : 22
        let accent = DiscoverFormatters.radioCategoryAccentColor(channel.category, palette: palette)
        let isStationLoading = viewModel.loadingRadioStationId == channel.id
        let effectiveCover = (!channel.coverUrl.isEmpty && !channel.coverUrl.contains("20210519"))
            ? channel.coverUrl
            : fallbackCover

        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                DiscoverArtworkView(
                    urlString: effectiveCover,
                    size: coverSize,
                    cornerRadius: cornerRadius,
                    fallbackIcon: "radio.fill",
                    fallbackTint: accent
                )

                LinearGradient(
                    colors: [Color.black.opacity(0.28), .clear, Color.black.opacity(0.52)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .allowsHitTesting(false)

                VStack {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(accent)
                            .frame(width: 6, height: 6)
                        Text(DiscoverFormatters.fmFrequencyLabel(for: channel.id))
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                        Spacer()
                    }
                    .padding(10)

                    Spacer()

                    HStack {
                        Spacer()
                        Button {
                            BreezeHaptics.mediumImpact()
                            Task {
                                let songs = await viewModel.fetchAndPlayRadioStation(channel)
                                if let first = songs.first {
                                    onPlaySongs(first, songs, "radio:\(channel.id)")
                                } else {
                                    viewModel.showToast(breezeText("电台暂未拉取到曲目", "No tracks loaded for this station", isEnglish: isEnglish))
                                }
                            }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 34, height: 34)
                                    .shadow(color: accent.opacity(0.40), radius: 6, x: 0, y: 3)
                                if isStationLoading {
                                    ProgressView()
                                        .tint(.white)
                                        .scaleEffect(0.75)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 42, height: 42)
                        }
                        .buttonStyle(.plain)
                        .padding(6)
                        .accessibilityLabel(breezeText("播放 \(channel.name)", "Play \(channel.name)", isEnglish: isEnglish))
                    }
                }
            }
            .frame(width: coverSize, height: coverSize)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onTapGesture {
                BreezeHaptics.selection()
                openQuickRadioSheet(channel)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                if !isEnglish || !channel.desc.isEmpty {
                    Text(channel.desc.isEmpty ? "随心漫游精选旋律" : channel.desc)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(width: coverSize)
        .contextMenu {
            Button(breezeText("播放电台", "Play Station", isEnglish: isEnglish), systemImage: "play.fill") {
                BreezeHaptics.mediumImpact()
                Task {
                    let songs = await viewModel.fetchAndPlayRadioStation(channel)
                    if let first = songs.first {
                        onPlaySongs(first, songs, "radio:\(channel.id)")
                    } else {
                        viewModel.showToast(breezeText("电台暂未拉取到曲目", "No tracks loaded for this station", isEnglish: isEnglish))
                    }
                }
            }
            Button(breezeText("预览曲目", "Preview Tracks", isEnglish: isEnglish), systemImage: "music.note.list") {
                openQuickRadioSheet(channel)
            }
            Button(breezeText("前往电台广场", "Open Radio Square", isEnglish: isEnglish), systemImage: "radio") {
                onOpenRadioSquare(channel.id)
            }
        }
    }

    private func openQuickRadioSheet(_ channel: FmChannel) {
        quickRadioSheetChannel = channel
        let cached = viewModel.cachedRadioSongs(channelId: channel.id)
        if !cached.isEmpty {
            quickRadioSongs = cached
            quickRadioLoading = false
        } else {
            quickRadioSongs = []
            quickRadioLoading = true
        }
        Task {
            let loaded = await viewModel.loadRadioStationSongs(
                channelId: channel.id,
                size: 20,
                forceNextBatch: false,
                append: false
            )
            if quickRadioSheetChannel?.id == channel.id {
                if !loaded.isEmpty { quickRadioSongs = loaded }
                quickRadioLoading = false
            }
        }
    }

    // MARK: - 7. Inspiration Playlists Gallery (Bottom of Discover — 1:1 Android Order)

    private var inspirationPreviewGallerySection: some View {
        let activeTab = viewModel.homePreviewCurationTab
        let playlistAccent = palette.cyanAccent
        let sceneAccent = palette.isDark ? palette.coralAccent : Color(rgbHex: 0xD94B3D)
        let activeAccent = activeTab == .playlists ? playlistAccent : sceneAccent
        let isLoading = activeTab == .playlists ? viewModel.curationPlaylistsLoading : viewModel.curationScenesLoading
        let previewBatchSize = adaptiveLayout.isLargeScreenDevice ? 8 : 6

        let curationTabs: [BreezeSlidingCategoryTabItem<DiscoverCurationTab>] = [
            BreezeSlidingCategoryTabItem(
                key: .playlists,
                label: breezeText("精选", "Featured", isEnglish: isEnglish),
                accentColor: playlistAccent
            ),
            BreezeSlidingCategoryTabItem(
                key: .scenes,
                label: breezeText("场景", "Moods", isEnglish: isEnglish),
                accentColor: sceneAccent
            )
        ]

        return VStack(alignment: .leading, spacing: 0) {
            // L0：开放式模块标题 + 右侧无框刷新与「更多 >」
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(breezeText("灵感歌单", "Curated", isEnglish: isEnglish))
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(palette.textPrimary)

                    if !isEnglish {
                        Text("/ \(activeTab.subtitle)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(activeAccent)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    Button {
                        BreezeHaptics.lightImpact()
                        curationRefreshSpin += 1
                        Task { await viewModel.triggerHomeCurationPreviewRefresh(batchSize: previewBatchSize) }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(palette.cardSurface)
                                .frame(width: 34, height: 34)
                                .shadow(
                                    color: palette.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.05),
                                    radius: 7,
                                    x: 0,
                                    y: 2
                                )
                            BreezeFluidRefreshIcon(
                                tint: activeAccent,
                                isRefreshing: isLoading,
                                spinTrigger: curationRefreshSpin,
                                size: 15.5
                            )
                        }
                        .frame(width: 36, height: 36)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                    .disabled(isLoading)
                    .accessibilityLabel(breezeText("换一批灵感歌单", "Refresh Curated", isEnglish: isEnglish))

                    Button {
                        BreezeHaptics.selection()
                        onOpenInspirationPlaylists(InspirationCurationTab(discoverTab: activeTab), "")
                    } label: {
                        ZStack {
                            Circle()
                                .fill(palette.cardSurface)
                                .frame(width: 34, height: 34)
                                .shadow(
                                    color: palette.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.05),
                                    radius: 7,
                                    x: 0,
                                    y: 2
                                )
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(palette.textPrimary)
                        }
                        .frame(width: 36, height: 36)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                    .accessibilityLabel(breezeText("更多灵感歌单", "More Curated Playlists", isEnglish: isEnglish))
                    .accessibilityIdentifier("breeze.discover.inspiration.more")
                }
            }
            .padding(.bottom, 6)

            // L1：开放式下划线切换（精选 / 场景）
            BreezeSlidingCategoryTabs(
                tabs: curationTabs,
                selectedKey: activeTab,
                itemSpacing: 24,
                fontSize: 14,
                indicatorWidth: 20,
                scrollable: false,
                onSelectTab: { tab in
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reduceMotion)) {
                        viewModel.homePreviewCurationTab = tab
                    }
                }
            )
            .padding(.bottom, 2)

            Rectangle()
                .fill(palette.textPrimary.opacity(0.06))
                .frame(height: 0.5)
                .padding(.bottom, 14)

            // L2：纯封面画廊（精选 3×2 / 平板 4×2 纯封面网格，场景自适应满格纯封面网格）
            if activeTab == .playlists {
                let previewItems = viewModel.previewSpecialPlaylists(batchSize: previewBatchSize)
                if previewItems.isEmpty && viewModel.curationPlaylistsLoading {
                    ProgressView()
                        .tint(activeAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                } else if previewItems.isEmpty {
                    Text(breezeText("轻点右上角「更多」探索海量精选歌单", "Tap More to explore curated playlists", isEnglish: isEnglish))
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    let columnCount = adaptiveLayout.isLargeScreenDevice ? 4 : 3
                    let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: columnCount)
                    LazyVGrid(columns: gridColumns, spacing: 10) {
                        ForEach(previewItems) { item in
                            pureCoverPlaylistGalleryCard(item: item)
                        }
                    }
                }
            } else {
                let previewScenes = viewModel.previewSceneCategories(batchSize: previewBatchSize)
                if previewScenes.isEmpty && viewModel.curationScenesLoading {
                    ProgressView()
                        .tint(activeAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                } else if previewScenes.isEmpty {
                    Text(breezeText("轻点右上角「更多」探索全天候场景氛围", "Tap More to explore moods & scenes", isEnglish: isEnglish))
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    let sceneColumnsCount = adaptiveLayout.isLargeScreenDevice
                        ? min(4, max(2, previewScenes.count))
                        : (previewScenes.count <= 4 ? 2 : 3)
                    let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: sceneColumnsCount)
                    LazyVGrid(columns: gridColumns, spacing: 10) {
                        ForEach(previewScenes) { scene in
                            pureCoverSceneGalleryCard(
                                scene: scene,
                                aspectRatio: sceneColumnsCount == 2 ? 1.32 : 1.0
                            )
                        }
                    }
                }
            }
        }
    }

    private func pureCoverPlaylistGalleryCard(item: PlaylistItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            BreezeHaptics.selection()
            onOpenPlaylist(item.id)
        } label: {
            ZStack(alignment: .bottomLeading) {
                DiscoverArtworkView(
                    urlString: item.coverUrl,
                    cornerRadius: 16,
                    fallbackIcon: "music.note.list",
                    fallbackTint: palette.cyanAccent
                )

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color.black.opacity(0.16), location: 0.42),
                        .init(color: Color.black.opacity(0.78), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(shape)
                .allowsHitTesting(false)

                Text(item.name)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(shape)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(breezeText("打开歌单", "Open Playlist", isEnglish: isEnglish), systemImage: "music.note.list") {
                BreezeHaptics.selection()
                onOpenPlaylist(item.id)
            }
            Button(breezeText("更多精选歌单", "Browse Featured", isEnglish: isEnglish), systemImage: "sparkles") {
                BreezeHaptics.selection()
                onOpenInspirationPlaylists(.featured, "")
            }
        }
    }

    private func pureCoverSceneGalleryCard(scene: SceneCategoryItem, aspectRatio: CGFloat = 1.0) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            BreezeHaptics.selection()
            onOpenInspirationPlaylists(.scenes, scene.id)
        } label: {
            ZStack(alignment: .bottomLeading) {
                DiscoverArtworkView(
                    urlString: scene.coverUrl,
                    cornerRadius: 16,
                    fallbackIcon: "sparkles",
                    fallbackTint: palette.coralAccent
                )

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color.black.opacity(0.20), location: 0.42),
                        .init(color: Color.black.opacity(0.80), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(shape)
                .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(scene.name)
                        .font(.system(size: 13.5, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !scene.subtitle.isEmpty {
                        Text(scene.subtitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .aspectRatio(aspectRatio, contentMode: .fit)
            .clipShape(shape)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(breezeText("探索场景氛围", "Explore Mood", isEnglish: isEnglish), systemImage: "sparkles") {
                BreezeHaptics.selection()
                onOpenInspirationPlaylists(.scenes, scene.id)
            }
        }
    }

    // MARK: - Dislike Undo & Toast Banners

    private func dislikeUndoBanner(token: DiscoverFmDislikeUndoToken) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.thumbsdown.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(palette.coralAccent)

            Text(token.feedbackMessage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                BreezeHaptics.success()
                Task {
                    let restored = await viewModel.undoPersonalFmDislike(token)
                    if token.wasPlayingFm {
                        onPlayPersonalFm(restored.restoredSong, restored.restoredQueue)
                    }
                }
            } label: {
                Text(breezeText("撤销", "Undo", isEnglish: isEnglish))
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(palette.cyanAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(rgbHex: 0x1A2436), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color.black.opacity(0.32), radius: 14, x: 0, y: 6)
        .frame(maxWidth: 460)
    }

    private func discoverToastPill(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color(rgbHex: 0x1A2436).opacity(0.95), in: Capsule())
            .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 4)
    }
}

// MARK: - Shared Personal FM Mode Helpers & Anchored Popover Menu

private func personalFmModeAccentColor(_ mode: RecommendationMode, isDark: Bool, palette: BreezeColorPalette) -> Color {
    switch mode {
    case .balanced:
        return isDark ? Color(rgbHex: 0x26DEBF) : palette.mintAccent
    case .familiar:
        return isDark ? Color(rgbHex: 0xF5B041) : Color(rgbHex: 0xC97A00)
    case .discovery:
        return isDark ? Color(rgbHex: 0x9B7BFF) : Color(rgbHex: 0x6848E8)
    }
}

private func personalFmModeLocalizedLabel(_ mode: RecommendationMode, isEnglish: Bool) -> String {
    guard isEnglish else { return mode.label }
    switch mode {
    case .balanced: return "Balanced"
    case .familiar: return "Familiar"
    case .discovery: return "Fresh"
    }
}

private func personalFmModePopupSubtitle(_ mode: RecommendationMode) -> String {
    switch mode {
    case .balanced: return "更多新歌推荐，少量收藏点缀"
    case .familiar: return "贴近常听歌手与风格，穿插少量收藏"
    case .discovery: return "探索不常听的语种与曲风"
    }
}

private struct PersonalFmModePopupMenuList: View {
    var selectedMode: RecommendationMode
    var isDark: Bool
    var isEnglish: Bool
    var palette: BreezeColorPalette
    var onSelect: (RecommendationMode) -> Void

    var body: some View {
        VStack(spacing: 4) {
            ForEach(RecommendationMode.allCases, id: \.self) { option in
                let optionAccent = personalFmModeAccentColor(option, isDark: isDark, palette: palette)
                BreezePopupMenuItemRow(
                    title: personalFmModeLocalizedLabel(option, isEnglish: isEnglish),
                    subtitle: isEnglish ? nil : personalFmModePopupSubtitle(option),
                    dotColor: optionAccent,
                    accentColor: optionAccent,
                    isSelected: option == selectedMode,
                    action: {
                        onSelect(option)
                    }
                )
            }
        }
    }
}

// MARK: - PersonalFmStageCardView (1:1 Android Compact 162dp Vinyl Stage Card)

/// 「猜你喜欢」黄金精简黑胶封套画境卡片（1:1 复刻 Android `PersonalFmPlayerCard`）：
/// - 顶栏：左侧纯净「猜你喜欢」标题 + 播态 6pt 模式色点；右侧样式 C 极简模式微胶囊下拉菜单 + 无圆底 `BreezeFluidRefreshIcon`；
/// - 主舞台：左侧 `120 × 82pt` 方形封套 + 半露旋转黑胶，右侧纯净单行歌名/歌手 + 底部齐平极简 3 键（心碎不喜欢 / 40pt 模式主色播停钮 / 下一首）；
/// - 原地零高度抖动负反馈条（不听这首歌 / 少推歌手）。
public struct PersonalFmStageCardView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public var activeCard: RecommendedSongCard?
    public var mode: RecommendationMode
    public var autoRefillEnabled: Bool
    public var isPlaying: Bool
    public var isRefreshing: Bool
    public var totalCount: Int
    public var sceneIsActive: Bool

    public var onOpenQueueSheet: () -> Void
    public var onSelectMode: (RecommendationMode) -> Void
    public var onToggleAutoRefill: () -> Void
    public var onRefreshBatch: () -> Void
    public var onTogglePlayPause: () -> Void
    public var onSkipNext: () -> Void
    public var onToggleLike: () -> Void
    public var onDislikeSong: () -> Void
    public var onDislikeArtist: () -> Void

    public var isModeMenuExpanded: Bool
    public var onToggleModeMenu: (() -> Void)?

    @State private var showDislikeChoices = false
    @State private var refreshSpinTrigger = 0
    @State private var localShowModeMenu = false

    public init(
        activeCard: RecommendedSongCard?,
        mode: RecommendationMode,
        autoRefillEnabled: Bool = true,
        isPlaying: Bool = false,
        isRefreshing: Bool = false,
        totalCount: Int = 0,
        sceneIsActive: Bool = true,
        onOpenQueueSheet: @escaping () -> Void = {},
        onSelectMode: @escaping (RecommendationMode) -> Void = { _ in },
        onToggleAutoRefill: @escaping () -> Void = {},
        onRefreshBatch: @escaping () -> Void = {},
        onTogglePlayPause: @escaping () -> Void = {},
        onSkipNext: @escaping () -> Void = {},
        onToggleLike: @escaping () -> Void = {},
        onDislikeSong: @escaping () -> Void = {},
        onDislikeArtist: @escaping () -> Void = {},
        isModeMenuExpanded: Bool = false,
        onToggleModeMenu: (() -> Void)? = nil
    ) {
        self.activeCard = activeCard
        self.mode = mode
        self.autoRefillEnabled = autoRefillEnabled
        self.isPlaying = isPlaying
        self.isRefreshing = isRefreshing
        self.totalCount = totalCount
        self.sceneIsActive = sceneIsActive
        self.onOpenQueueSheet = onOpenQueueSheet
        self.onSelectMode = onSelectMode
        self.onToggleAutoRefill = onToggleAutoRefill
        self.onRefreshBatch = onRefreshBatch
        self.onTogglePlayPause = onTogglePlayPause
        self.onSkipNext = onSkipNext
        self.onToggleLike = onToggleLike
        self.onDislikeSong = onDislikeSong
        self.onDislikeArtist = onDislikeArtist
        self.isModeMenuExpanded = isModeMenuExpanded
        self.onToggleModeMenu = onToggleModeMenu
    }

    private var effectiveModeMenuExpanded: Bool {
        onToggleModeMenu != nil ? isModeMenuExpanded : localShowModeMenu
    }

    private var modeStyle: (accent: Color, onAccent: Color, gradient: [Color]) {
        let isDark = palette.isDark
        let accent = personalFmModeAccentColor(mode, isDark: isDark, palette: palette)
        switch mode {
        case .familiar:
            let onAccent = isDark ? Color(rgbHex: 0x261704) : Color.white
            let grad = isDark
                ? [Color(rgbHex: 0x2B1F12), Color(rgbHex: 0x211B24), Color(rgbHex: 0x141826)]
                : [Color(rgbHex: 0xFFF2DE), Color(rgbHex: 0xFFF7EC), Color(rgbHex: 0xF7F2FF)]
            return (accent, onAccent, grad)
        case .discovery:
            let onAccent = isDark ? Color(rgbHex: 0x120A2A) : Color.white
            let grad = isDark
                ? [Color(rgbHex: 0x1E1838), Color(rgbHex: 0x161E38), Color(rgbHex: 0x141828)]
                : [Color(rgbHex: 0xEFE9FF), Color(rgbHex: 0xEAF2FF), Color(rgbHex: 0xF4F8FF)]
            return (accent, onAccent, grad)
        case .balanced:
            let onAccent = isDark ? Color(rgbHex: 0x06201D) : Color.white
            let grad = isDark
                ? [Color(rgbHex: 0x102A2C), Color(rgbHex: 0x122234), Color(rgbHex: 0x141B2B)]
                : [Color(rgbHex: 0xE0FBF4), Color(rgbHex: 0xECF6FF), Color(rgbHex: 0xF5F4FF)]
            return (accent, onAccent, grad)
        }
    }

    private var primaryArtistName: String {
        guard let raw = activeCard?.song.artist else { return "" }
        return PersonalTasteProfileRepository.splitNormalizedArtists(raw).first ?? raw
    }

    private var displayTitle: String {
        if let title = activeCard?.song.title, !title.isEmpty {
            return title
        }
        return isRefreshing
            ? breezeText("正在调频专属曲库...", "Tuning...", isEnglish: isEnglish)
            : breezeText("轻触开启私人漫游", "Tap to start FM", isEnglish: isEnglish)
    }

    private var artistOrFallback: String {
        if let artist = activeCard?.song.artist, !artist.isEmpty {
            return artist
        }
        return isEnglish ? "" : "按长期听感实时调校"
    }

    public var body: some View {
        Group {
            if onToggleModeMenu == nil {
                cardContent
                    .breezeAnchoredPopupOverlay(
                        isPresented: $localShowModeMenu,
                        width: 236,
                        cornerRadius: 18,
                        anchor: .topTrailing,
                        alignment: .topTrailing,
                        edgeInsets: EdgeInsets(top: 52, leading: 12, bottom: 12, trailing: 52)
                    ) { dismiss in
                        PersonalFmModePopupMenuList(
                            selectedMode: mode,
                            isDark: palette.isDark,
                            isEnglish: isEnglish,
                            palette: palette,
                            onSelect: { targetMode in
                                dismiss()
                                guard targetMode != mode else { return }
                                BreezeHaptics.selection()
                                onSelectMode(targetMode)
                            }
                        )
                    }
            } else {
                cardContent
            }
        }
    }

    private var cardContent: some View {
        let style = modeStyle
        let activeSong = activeCard?.song
        let cardShape = RoundedRectangle(cornerRadius: 26, style: .continuous)

        return ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 14) {
                // 1. 顶栏：左侧纯净标题 + 播态色点；右侧样式 C 极简模式微胶囊 + 无圆底流体刷新图标
                HStack(alignment: .center, spacing: 8) {
                    HStack(spacing: 7) {
                        Text(breezeText("猜你喜欢", "Personal FM", isEnglish: isEnglish))
                            .font(.system(size: 17.5, weight: .heavy))
                            .tracking(0.3)
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        if isPlaying {
                            Circle()
                                .fill(style.accent)
                                .frame(width: 6, height: 6)
                        }
                    }

                    Spacer(minLength: 6)

                    HStack(spacing: 4) {
                        Button {
                            if let onToggleModeMenu {
                                onToggleModeMenu()
                            } else {
                                BreezeHaptics.selection()
                                localShowModeMenu.toggle()
                            }
                        } label: {
                            HStack(spacing: 4.5) {
                                Circle()
                                    .fill(style.accent)
                                    .frame(width: 6, height: 6)

                                Text(personalFmModeLocalizedLabel(mode, isEnglish: isEnglish))
                                    .font(.system(size: 11.8, weight: .bold))
                                    .foregroundStyle(style.accent)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: true)

                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(style.accent)
                                    .rotationEffect(.degrees(effectiveModeMenuExpanded ? 180 : 0))
                                    .animation(
                                        BreezeMotion.resolved(.easeInOut(duration: 0.2), reducedMotion: reduceMotion),
                                        value: effectiveModeMenuExpanded
                                    )
                            }
                            .padding(.leading, 10)
                            .padding(.trailing, 8)
                            .padding(.vertical, 5.5)
                            .background(
                                style.accent.opacity(palette.isDark ? 0.16 : 0.11),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .background {
                            if effectiveModeMenuExpanded {
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: PersonalFmModeAnchorPreferenceKey.self,
                                        value: geo.frame(in: .named(discoverRootCoordinateSpaceName))
                                    )
                                }
                            }
                        }
                        .accessibilityLabel(breezeText("选择推荐模式", "Select recommendation mode", isEnglish: isEnglish))

                        Button {
                            BreezeHaptics.lightImpact()
                            refreshSpinTrigger += 1
                            onRefreshBatch()
                        } label: {
                            BreezeFluidRefreshIcon(
                                tint: style.accent,
                                isRefreshing: isRefreshing,
                                spinTrigger: refreshSpinTrigger,
                                size: 16.5
                            )
                            .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                        .disabled(isRefreshing)
                        .accessibilityLabel(breezeText("换一批猜你喜欢", "Refresh Personal FM", isEnglish: isEnglish))
                    }
                }

                // 2. 主舞台：左 120×82pt 封套半露黑胶（480ms 物理换碟仪式）+ 右纯净双行曲目信息与贴底 3 键操控
                HStack(alignment: .center, spacing: 16) {
                    DiscoverFmSleeveVinylStage(
                        songKey: activeSong?.id ?? "",
                        coverUrl: activeSong?.coverUrl ?? "",
                        accent: style.accent,
                        isPlaying: isPlaying && sceneIsActive && !reduceMotion
                    )

                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(displayTitle)
                                .font(.system(size: 16, weight: .heavy))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)

                            if !artistOrFallback.isEmpty {
                                Text(artistOrFallback)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 8)

                        // 右下极简 3 键操控区（心碎不喜欢 / 40pt 模式主题色实心播停钮 / 下一首）
                        HStack(alignment: .center) {
                            Button {
                                BreezeHaptics.selection()
                                withAnimation(BreezeMotion.resolved(BreezeMotion.floatingPopupEnter, reducedMotion: reduceMotion)) {
                                    showDislikeChoices = true
                                }
                            } label: {
                                Image(systemName: "heart.slash")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.textSecondary)
                                    .frame(width: 34, height: 34)
                                    .background(
                                        palette.textPrimary.opacity(palette.isDark ? 0.09 : 0.055),
                                        in: Circle()
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(activeSong == nil)
                            .accessibilityLabel(breezeText("不喜欢当前推荐", "Dislike track", isEnglish: isEnglish))

                            Spacer(minLength: 8)

                            HStack(spacing: 8) {
                                Button {
                                    BreezeHaptics.mediumImpact()
                                    onTogglePlayPause()
                                } label: {
                                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 18, weight: .bold))
                                        .foregroundStyle(style.onAccent)
                                        .frame(width: 40, height: 40)
                                        .background(style.accent, in: Circle())
                                        .shadow(color: style.accent.opacity(0.36), radius: 8, x: 0, y: 4)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(
                                    isPlaying
                                        ? breezeText("暂停猜你喜欢", "Pause Personal FM", isEnglish: isEnglish)
                                        : breezeText("播放猜你喜欢", "Play Personal FM", isEnglish: isEnglish)
                                )

                                Button {
                                    BreezeHaptics.lightImpact()
                                    onSkipNext()
                                } label: {
                                    Image(systemName: "forward.end.fill")
                                        .font(.system(size: 15.5, weight: .bold))
                                        .foregroundStyle(style.accent)
                                        .frame(width: 34, height: 34)
                                        .background(
                                            style.accent.opacity(palette.isDark ? 0.14 : 0.10),
                                            in: Circle()
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(breezeText("下一首", "Next track", isEnglish: isEnglish))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .background(
                LinearGradient(colors: style.gradient, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: cardShape
            )
            .shadow(
                color: palette.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.07),
                radius: 14,
                x: 0,
                y: 5
            )
            .contentShape(cardShape)
            .onTapGesture {
                BreezeHaptics.selection()
                onOpenQueueSheet()
            }

            // 原地零高度抖动负反馈选择条（不听这首歌 / 少推歌手）
            if showDislikeChoices && activeSong != nil {
                HStack(spacing: 8) {
                    Button {
                        BreezeHaptics.warning()
                        showDislikeChoices = false
                        onDislikeSong()
                    } label: {
                        Label(
                            breezeText("不听这首歌", "Skip Track", isEnglish: isEnglish),
                            systemImage: "heart.slash.fill"
                        )
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(palette.coralAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            palette.coralAccent.opacity(0.15),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)

                    if !primaryArtistName.isEmpty {
                        Button {
                            BreezeHaptics.warning()
                            showDislikeChoices = false
                            onDislikeArtist()
                        } label: {
                            Label(
                                breezeText("少推：\(primaryArtistName)", "Less: \(primaryArtistName)", isEnglish: isEnglish),
                                systemImage: "person.slash.fill"
                            )
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                palette.textPrimary.opacity(palette.isDark ? 0.12 : 0.08),
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            showDislikeChoices = false
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 32, height: 32)
                            .background(palette.textPrimary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
                .background(palette.sheetSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Color.black.opacity(0.24), radius: 12, x: 0, y: 4)
                .padding(10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: activeSong?.id) { _, _ in
            showDislikeChoices = false
        }
    }
}

/// 「自动续杯」无边框微开关胶囊。
internal struct PersonalFmAutoRefillTogglePill: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    var enabled: Bool
    var accent: Color
    var onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 5) {
                Image(systemName: "infinity")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(enabled ? accent : palette.textSecondary)
                Text(breezeText("自动续杯", "Autoplay", isEnglish: isEnglish))
                    .font(.system(size: 11, weight: enabled ? .bold : .medium))
                    .foregroundStyle(enabled ? accent : palette.textSecondary)
                ZStack(alignment: enabled ? .trailing : .leading) {
                    Capsule()
                        .fill(enabled ? accent : palette.textPrimary.opacity(0.22))
                        .frame(width: 24, height: 14)
                    Circle()
                        .fill(.white)
                        .frame(width: 10, height: 10)
                        .padding(2)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .padding(.vertical, 5)
            .background(
                enabled
                    ? accent.opacity(palette.isDark ? 0.16 : 0.11)
                    : palette.textPrimary.opacity(palette.isDark ? 0.08 : 0.055),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(breezeText("自动续杯", "Autoplay", isEnglish: isEnglish))
        .accessibilityValue(enabled ? breezeText("已开启", "On", isEnglish: isEnglish) : breezeText("已关闭", "Off", isEnglish: isEnglish))
    }
}

/// 方形封套 + 右侧半露旋转黑胶舞台（1:1 复刻 Android `PersonalFmStageCard.kt`：总尺寸 120 × 82pt，
/// 切歌触发 480ms 物理换碟仪式：0–180ms 黑胶缩回封套 → 180ms 封套滑移换图 → 180–480ms 黑胶弹簧滑出就位）。
internal struct DiscoverFmSleeveVinylStage: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    var songKey: String = ""
    var coverUrl: String
    var accent: Color
    var isPlaying: Bool

    @State private var displayedSongKey: String = ""
    @State private var displayedCoverUrl: String = ""
    @State private var isSwappingDisc: Bool = false

    private var activeCover: String {
        displayedCoverUrl.isEmpty ? coverUrl : displayedCoverUrl
    }

    private var vinylSlideOffsetX: CGFloat {
        isSwappingDisc ? 16 : 42
    }

    private var vinylSlideScale: CGFloat {
        isSwappingDisc ? 0.92 : 1.0
    }

    private var vinylSlideOpacity: Double {
        isSwappingDisc ? 0.38 : 1.0
    }

    var body: some View {
        ZStack(alignment: .leading) {
            // 后景：向右半露 45% 的黑胶唱片圆盘（切歌时缩回封套再滑出）
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !(isPlaying && !isSwappingDisc))) { timeline in
                let angle = (isPlaying && !isSwappingDisc)
                    ? (timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 9.5) / 9.5) * 360.0
                    : 0.0
                ZStack {
                    Canvas { context, size in
                        let r = min(size.width, size.height) * 0.5
                        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                        let fullCircle = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                        context.fill(
                            fullCircle,
                            with: .radialGradient(
                                Gradient(colors: [Color(rgbHex: 0x24262E), Color(rgbHex: 0x101116), Color(rgbHex: 0x07080B)]),
                                center: center,
                                startRadius: 0,
                                endRadius: r
                            )
                        )
                        for idx in 0 ... 10 {
                            let grooveR = r * (0.42 + CGFloat(idx) * 0.052)
                            let groove = Path(ellipseIn: CGRect(x: center.x - grooveR, y: center.y - grooveR, width: grooveR * 2, height: grooveR * 2))
                            context.stroke(
                                groove,
                                with: .color(Color.white.opacity(idx % 2 == 0 ? 0.065 : 0.03)),
                                lineWidth: 0.7
                            )
                        }
                        context.fill(
                            Path(ellipseIn: CGRect(x: center.x - r * 0.96, y: center.y - r * 0.96, width: r * 1.92, height: r * 1.92)),
                            with: .conicGradient(
                                Gradient(stops: [
                                    .init(color: .clear, location: 0.00),
                                    .init(color: Color.white.opacity(0.14), location: 0.09),
                                    .init(color: .clear, location: 0.22),
                                    .init(color: Color.white.opacity(0.08), location: 0.48),
                                    .init(color: .clear, location: 0.64),
                                    .init(color: Color.white.opacity(0.12), location: 0.92),
                                    .init(color: .clear, location: 1.00)
                                ]),
                                center: center
                            )
                        )
                    }

                    DiscoverArtworkView(
                        urlString: activeCover,
                        size: 28,
                        cornerRadius: 14,
                        fallbackIcon: "music.note",
                        fallbackTint: accent
                    )

                    Circle()
                        .fill(Color(rgbHex: 0xE5E7EB))
                        .frame(width: 7, height: 7)
                }
                .frame(width: 76, height: 76)
                .rotationEffect(.degrees(angle))
            }
            .scaleEffect(vinylSlideScale)
            .opacity(vinylSlideOpacity)
            .offset(x: vinylSlideOffsetX)
            .animation(
                reducedMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.34, bounce: 0.12),
                value: isSwappingDisc
            )

            // 前景：82pt 圆角方形唱片封套（切歌滑移切换 + 145° 斜向光泽）
            DiscoverArtworkView(
                urlString: activeCover,
                size: 82,
                cornerRadius: 15,
                fallbackIcon: "radio.fill",
                fallbackTint: accent
            )
            .id("\(displayedSongKey)|\(activeCover)")
            .transition(
                reducedMotion
                    ? .opacity
                    : .asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .scale(scale: 0.92)).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .scale(scale: 0.94)).combined(with: .opacity)
                    )
            )
            .overlay(
                LinearGradient(
                    colors: [Color.white.opacity(0.20), .clear, .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .allowsHitTesting(false)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 8, x: 0, y: 4)
            .animation(
                reducedMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.32, bounce: 0.12),
                value: displayedSongKey
            )
        }
        .frame(width: 120, height: 82, alignment: .leading)
        .onAppear {
            displayedSongKey = songKey
            displayedCoverUrl = coverUrl
        }
        .task(id: "\(songKey)|\(coverUrl)") {
            if displayedCoverUrl.isEmpty && !coverUrl.isEmpty {
                displayedSongKey = songKey
                displayedCoverUrl = coverUrl
                return
            }
            guard songKey != displayedSongKey || coverUrl != displayedCoverUrl else { return }
            if reducedMotion {
                displayedSongKey = songKey
                displayedCoverUrl = coverUrl
                isSwappingDisc = false
                return
            }
            // 480ms physical disc swap ceremony: 180ms retract + cover swap + 300ms slide out
            isSwappingDisc = true
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            displayedSongKey = songKey
            displayedCoverUrl = coverUrl
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            isSwappingDisc = false
        }
    }
}

// MARK: - Personal FM Queue Drawer Sheet

private struct PersonalFmQueueDrawerSheet: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.dismiss) private var dismiss

    @Bindable var viewModel: DiscoverViewModel
    var currentSong: Song?
    var onPlaySong: (Song, [Song]) -> Void
    var onSongMoreClick: (Song) -> Void
    var onOpenPreference: () -> Void

    var body: some View {
        let accent = personalFmModeAccentColor(viewModel.fmMode, isDark: palette.isDark, palette: palette)

        NavigationStack {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        DiscoverArtworkView(
                            urlString: viewModel.activePersonalFmCard?.song.coverUrl ?? "",
                            size: 46,
                            cornerRadius: 12,
                            fallbackIcon: "waveform",
                            fallbackTint: accent
                        )

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(breezeText("猜你喜欢", "Personal FM", isEnglish: isEnglish))
                                    .breezeFont(.titleLarge)
                                    .foregroundStyle(palette.textPrimary)
                                Text(
                                    breezeText(
                                        "\(viewModel.personalFmCards.count) 首",
                                        "\(viewModel.personalFmCards.count) tracks",
                                        isEnglish: isEnglish
                                    )
                                )
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(palette.textSecondary)
                            }
                            PersonalFmAutoRefillTogglePill(
                                enabled: viewModel.autoRefillEnabled,
                                accent: accent,
                                onToggle: {
                                    Task { await viewModel.setAutoRefillEnabled(!viewModel.autoRefillEnabled) }
                                }
                            )
                        }

                        Spacer()

                        Button {
                            BreezeHaptics.selection()
                            onOpenPreference()
                        } label: {
                            Label(breezeText("偏好", "Taste", isEnglish: isEnglish), systemImage: "slider.horizontal.3")
                                .font(.caption.bold())
                                .foregroundStyle(accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(accent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    // 抽屉内三模式切换
                    HStack(spacing: 6) {
                        ForEach(RecommendationMode.allCases, id: \.self) { option in
                            let selected = option == viewModel.fmMode
                            Button {
                                guard !selected else { return }
                                BreezeHaptics.selection()
                                Task { _ = await viewModel.switchPersonalFmMode(option) }
                            } label: {
                                Text(personalFmModeLocalizedLabel(option, isEnglish: isEnglish))
                                    .font(.system(size: 12.5, weight: selected ? .heavy : .semibold))
                                    .foregroundStyle(selected ? accent : palette.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(
                                        selected ? accent.opacity(palette.isDark ? 0.22 : 0.14) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(palette.textPrimary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if !isEnglish {
                        Text(viewModel.fmMode.shortDesc)
                            .breezeFont(.labelSmall)
                            .foregroundStyle(palette.textSecondary)
                    }

                    HStack(spacing: 10) {
                        Button {
                            BreezeHaptics.mediumImpact()
                            if let first = viewModel.personalFmSongs.first {
                                onPlaySong(first, viewModel.personalFmSongs)
                            }
                        } label: {
                            Label(breezeText("全部播放", "Play All", isEnglish: isEnglish), systemImage: "play.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background(accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.personalFmSongs.isEmpty)

                        Button {
                            BreezeHaptics.lightImpact()
                            Task { _ = await viewModel.refreshPersonalFm(force: true) }
                        } label: {
                            Label(breezeText("换一批", "Refresh", isEnglish: isEnglish), systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.bold())
                                .foregroundStyle(accent)
                                .padding(.horizontal, 16)
                                .frame(height: 40)
                                .background(accent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.personalFmRefreshing)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if viewModel.personalFmRefreshing {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(accent)
                        .padding(.horizontal, 16)
                }

                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(viewModel.personalFmCards.enumerated()), id: \.element.id) { index, card in
                            DiscoverSongRow(
                                song: card.song,
                                orderIndex: index + 1,
                                isPlaying: DiscoverFormatters.isSameSong(currentSong, card.song),
                                accentColor: accent,
                                reasonBadge: card.reason.isEmpty ? nil : card.reason.label,
                                onTap: {
                                    viewModel.setPersonalFmIndex(index)
                                    onPlaySong(card.song, viewModel.personalFmSongs)
                                },
                                onMore: { onSongMoreClick(card.song) }
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
                }
            }
            .background(palette.sheetSurface.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(breezeText("完成", "Done", isEnglish: isEnglish)) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Quick Radio Preview Sheet

private struct QuickRadioPreviewSheet: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.dismiss) private var dismiss

    var channel: FmChannel
    var songs: [Song]
    var isLoading: Bool
    var isAppending: Bool
    var currentSong: Song?
    var onPlaySong: (Song, [Song]) -> Void
    var onRefreshBatch: () -> Void
    var onAppendBatch: () -> Void
    var onOpenFullRadio: () -> Void
    var onSongMoreClick: (Song) -> Void

    var body: some View {
        let accent = DiscoverFormatters.radioCategoryAccentColor(channel.category, palette: palette)

        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    DiscoverArtworkView(
                        urlString: channel.coverUrl.isEmpty ? (songs.first?.coverUrl ?? "") : channel.coverUrl,
                        size: 58,
                        cornerRadius: 16,
                        fallbackIcon: "radio.fill",
                        fallbackTint: accent
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text("FM · \(channel.category)")
                            .font(.caption2.bold())
                            .foregroundStyle(accent)
                        Text(channel.name)
                            .breezeFont(.titleLarge)
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(channel.desc)
                            .breezeFont(.labelSmall)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(breezeText("电台广场", "Radio Hub", isEnglish: isEnglish)) {
                        onOpenFullRadio()
                    }
                    .font(.caption.bold())
                    .foregroundStyle(accent)
                }
                .padding(.horizontal, 16)

                HStack(spacing: 8) {
                    Button {
                        if let first = songs.first {
                            onPlaySong(first, songs)
                        }
                    } label: {
                        Label(breezeText("播放全部", "Play All", isEnglish: isEnglish), systemImage: "play.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(songs.isEmpty || isLoading)

                    Button(action: onRefreshBatch) {
                        Label(breezeText("换一批", "Refresh", isEnglish: isEnglish), systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.bold())
                            .foregroundStyle(accent)
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .background(accent.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoading)

                    Button(action: onAppendBatch) {
                        Label(
                            isAppending
                                ? breezeText("加载中", "Loading", isEnglish: isEnglish)
                                : breezeText("+20首", "+20", isEnglish: isEnglish),
                            systemImage: "plus"
                        )
                        .font(.caption.bold())
                        .foregroundStyle(palette.brandPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(palette.brandPrimary.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoading || isAppending)
                }
                .padding(.horizontal, 16)

                if isLoading && songs.isEmpty {
                    ProgressView()
                        .tint(accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                                DiscoverSongRow(
                                    song: song,
                                    orderIndex: idx + 1,
                                    isPlaying: DiscoverFormatters.isSameSong(currentSong, song),
                                    accentColor: accent,
                                    onTap: { onPlaySong(song, songs) },
                                    onMore: { onSongMoreClick(song) }
                                )
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 24)
                    }
                }
            }
            .padding(.top, 10)
            .background(palette.sheetSurface.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(breezeText("关闭", "Close", isEnglish: isEnglish)) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Local Artwork Synchronous Cache (0ms First-Frame Local file:// Rendering)

#if canImport(UIKit)
private final class DiscoverLocalArtworkCache: @unchecked Sendable {
    static let shared = DiscoverLocalArtworkCache()

    private let cache: NSCache<NSString, UIImage>

    private init() {
        let store = NSCache<NSString, UIImage>()
        store.countLimit = 96
        self.cache = store
    }

    func image(forPath path: String) -> UIImage? {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let loaded = UIImage(contentsOfFile: path) else { return nil }
        cache.setObject(loaded, forKey: key)
        return loaded
    }
}
#endif

// MARK: - Internal Shared Discover UI Components

internal struct DiscoverArtworkView: View {
    @Environment(\.breezeThemePalette) private var palette
    var urlString: String
    var fixedWidth: CGFloat?
    var fixedHeight: CGFloat?
    var cornerRadius: CGFloat
    var fallbackIcon: String
    var fallbackTint: Color

    init(
        urlString: String,
        size: CGFloat,
        cornerRadius: CGFloat = 14,
        fallbackIcon: String = "music.note",
        fallbackTint: Color = Color(rgbHex: 0x2B8CFF)
    ) {
        self.urlString = urlString
        self.fixedWidth = size
        self.fixedHeight = size
        self.cornerRadius = cornerRadius
        self.fallbackIcon = fallbackIcon
        self.fallbackTint = fallbackTint
    }

    init(
        urlString: String,
        width: CGFloat,
        height: CGFloat,
        cornerRadius: CGFloat = 14,
        fallbackIcon: String = "music.note",
        fallbackTint: Color = Color(rgbHex: 0x2B8CFF)
    ) {
        self.urlString = urlString
        self.fixedWidth = width
        self.fixedHeight = height
        self.cornerRadius = cornerRadius
        self.fallbackIcon = fallbackIcon
        self.fallbackTint = fallbackTint
    }

    init(
        urlString: String,
        cornerRadius: CGFloat = 16,
        fallbackIcon: String = "music.note",
        fallbackTint: Color = Color(rgbHex: 0x2B8CFF)
    ) {
        self.urlString = urlString
        self.fixedWidth = nil
        self.fixedHeight = nil
        self.cornerRadius = cornerRadius
        self.fallbackIcon = fallbackIcon
        self.fallbackTint = fallbackTint
    }

    private static func resolveLocalFilePath(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("file://"), let url = URL(string: trimmed), url.isFileURL {
            return url.path
        }
        if trimmed.hasPrefix("/") {
            return trimmed
        }
        return nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let refDim = max(fixedWidth ?? 140, fixedHeight ?? 140)
        let targetPx = max(Int(refDim * 2), 150)
        let cdnSize = targetPx <= 180 ? 150 : (targetPx <= 320 ? 240 : 400)
        let localPath = Self.resolveLocalFilePath(urlString)
        let resolvedURL = localPath == nil ? DiscoverFormatters.normalizedArtworkURL(urlString, size: cdnSize) : nil
        let iconDimension = min(fixedWidth ?? 96, fixedHeight ?? 96) * 0.34
        #if canImport(UIKit)
        let localImage: UIImage? = localPath.flatMap { DiscoverLocalArtworkCache.shared.image(forPath: $0) }
        #endif

        return ZStack {
            LinearGradient(
                colors: [fallbackTint.opacity(0.85), palette.brandPrimaryDark],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: fallbackIcon)
                .font(.system(size: iconDimension, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))

            #if canImport(UIKit)
            if let localImage {
                Color.clear
                    .overlay {
                        Image(uiImage: localImage)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
            } else if let resolvedURL {
                Color.clear
                    .overlay {
                        AsyncImage(url: resolvedURL) { phase in
                            if case .success(let image) = phase {
                                image
                                    .resizable()
                                    .scaledToFill()
                            }
                        }
                    }
                    .clipped()
            }
            #else
            if let resolvedURL {
                Color.clear
                    .overlay {
                        AsyncImage(url: resolvedURL) { phase in
                            if case .success(let image) = phase {
                                image
                                    .resizable()
                                    .scaledToFill()
                            }
                        }
                    }
                    .clipped()
            }
            #endif
        }
        .frame(width: fixedWidth, height: fixedHeight)
        .clipShape(shape)
    }
}

internal struct DiscoverStaggeredThreeCovers: View {
    @Environment(\.breezeThemePalette) private var palette
    var songs: [Song]
    var primarySize: CGFloat = 92
    var secondarySize: CGFloat = 80
    var tertiarySize: CGFloat = 68

    var body: some View {
        let cover1 = songs.first?.coverUrl ?? ""
        let cover2 = songs.count > 1 && !songs[1].coverUrl.isEmpty ? songs[1].coverUrl : cover1
        let cover3 = songs.count > 2 && !songs[2].coverUrl.isEmpty ? songs[2].coverUrl : cover2

        ZStack(alignment: .leading) {
            DiscoverArtworkView(
                urlString: cover3,
                size: tertiarySize,
                cornerRadius: 14,
                fallbackIcon: "sparkles",
                fallbackTint: Color(rgbHex: 0x3A5A8C)
            )
            .rotationEffect(.degrees(13))
            .opacity(0.74)
            .offset(x: primarySize * 0.42, y: 4)

            DiscoverArtworkView(
                urlString: cover2,
                size: secondarySize,
                cornerRadius: 16,
                fallbackIcon: "music.note",
                fallbackTint: Color(rgbHex: 0x284B7E)
            )
            .rotationEffect(.degrees(6))
            .opacity(0.88)
            .offset(x: primarySize * 0.22, y: 2)

            DiscoverArtworkView(
                urlString: cover1,
                size: primarySize,
                cornerRadius: 20,
                fallbackIcon: "sparkles",
                fallbackTint: palette.coralAccent
            )
            .rotationEffect(.degrees(-3))
            .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)
        }
        .frame(width: primarySize + 36, height: primarySize + 10, alignment: .leading)
    }
}

internal struct DiscoverQualityBadge: View {
    @Environment(\.breezeThemePalette) private var palette
    var song: Song

    var body: some View {
        HStack(spacing: 3) {
            if song.isHiRes {
                BreezeMicroQualityBadge(
                    text: "Hi-Res",
                    color: palette.vipGold,
                    isDark: palette.isDark
                )
            } else if song.isLossless {
                BreezeMicroQualityBadge(
                    text: "SQ",
                    color: palette.brandPrimary,
                    isDark: palette.isDark
                )
            }
            if song.isVip {
                BreezeMicroQualityBadge(
                    text: "VIP",
                    color: palette.vipGold,
                    isDark: palette.isDark
                )
            }
        }
    }
}

internal struct DiscoverSongRow: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @ScaledMetric(relativeTo: .body) private var titleFontSize: CGFloat = 14.5
    @ScaledMetric(relativeTo: .caption) private var subtitleFontSize: CGFloat = 12
    var song: Song
    var orderIndex: Int? = nil
    var isPlaying: Bool = false
    var accentColor: Color? = nil
    var reasonBadge: String? = nil
    var trend: RankSongTrend? = nil
    var onTap: () -> Void
    var onMore: () -> Void
    var onToggleFavorite: (() -> Void)? = nil

    var body: some View {
        let accent = accentColor ?? palette.brandPrimary
        HStack(spacing: 11) {
            if let orderIndex {
                VStack(spacing: 2) {
                    Text(orderIndex < 100 ? String(format: "%02d", orderIndex) : "\(orderIndex)")
                        .font(.system(size: 13, weight: orderIndex <= 3 ? .black : .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(
                            isPlaying ? accent : (orderIndex <= 3 ? accent : palette.textTertiary)
                        )
                    if let trend, trend.isNew || trend.delta != 0 {
                        trendIndicator(trend)
                    }
                }
                .frame(width: 28)
            }

            ZStack {
                DiscoverArtworkView(
                    urlString: song.coverUrl,
                    size: 48,
                    cornerRadius: 11,
                    fallbackIcon: "music.note",
                    fallbackTint: accent
                )
                if isPlaying {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.black.opacity(0.36))
                        .frame(width: 48, height: 48)
                        .overlay(
                            Image(systemName: "waveform")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                        )
                }
            }

            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 6) {
                    Text(song.title)
                        .font(.system(size: min(titleFontSize, 20), weight: isPlaying ? .heavy : .semibold))
                        .foregroundStyle(isPlaying ? accent : palette.textPrimary)
                        .lineLimit(1)

                    if let reasonBadge, !reasonBadge.isEmpty {
                        Text(reasonBadge)
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 4) {
                    DiscoverQualityBadge(song: song)
                    Text(subtitleText)
                        .font(.system(size: min(subtitleFontSize, 16)))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                BreezeHaptics.selection()
                onMore()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isPlaying ? accent : palette.textTertiary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(breezeText("更多操作", "More actions", isEnglish: isEnglish))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            isPlaying ? accent.opacity(palette.isDark ? 0.14 : 0.09) : Color.clear,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            BreezeHaptics.lightImpact()
            onTap()
        }
        .contextMenu {
            Button(breezeText("立即播放", "Play Now", isEnglish: isEnglish), systemImage: "play.fill") {
                BreezeHaptics.lightImpact()
                onTap()
            }
            if let onToggleFavorite {
                Button(
                    breezeText(song.isFavorite ? "取消喜欢" : "收藏喜欢", song.isFavorite ? "Remove Favorite" : "Favorite", isEnglish: isEnglish),
                    systemImage: song.isFavorite ? "heart.slash" : "heart"
                ) {
                    BreezeHaptics.favoritePop()
                    onToggleFavorite()
                }
            }
            Button(breezeText("更多操作", "More Actions", isEnglish: isEnglish), systemImage: "ellipsis.circle") {
                BreezeHaptics.selection()
                onMore()
            }
        }
    }

    private var subtitleText: String {
        let artist = song.artist.isEmpty ? "未知歌手" : song.artist
        if song.album.isEmpty { return artist }
        return "\(artist) · \(song.album)"
    }

    @ViewBuilder
    private func trendIndicator(_ trend: RankSongTrend) -> some View {
        if trend.isNew {
            Text("NEW")
                .font(.system(size: 8, weight: .black))
                .foregroundStyle(palette.amberAccent)
        } else if trend.delta > 0 {
            Text("↑\(trend.delta)")
                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                .foregroundStyle(palette.coralAccent)
        } else if trend.delta < 0 {
            Text("↓\(-trend.delta)")
                .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(palette.textTertiary)
        }
    }
}

internal struct DiscoverRankCardView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    var rank: RankItem
    var isLoadingPlay: Bool = false
    var onTapCard: () -> Void
    var onTapPlay: () -> Void

    var body: some View {
        let accent = DiscoverFormatters.rankAccentColor(for: rank, palette: palette)
        let bgColors: [Color] = palette.isDark
            ? [accent.opacity(0.16), palette.cardSurface, palette.cardSurface]
            : [accent.opacity(0.10), palette.cardSurface, palette.cardSurface]
        let cardShape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                DiscoverArtworkView(
                    urlString: rank.coverUrl,
                    size: 54,
                    cornerRadius: 16,
                    fallbackIcon: "chart.bar.fill",
                    fallbackTint: accent
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(rank.rankName)
                        .font(.system(size: 15.5, weight: .heavy))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    if !isEnglish {
                        Text("\(rank.category.isEmpty ? "热榜" : rank.category) · \(rank.updateFrequency.isEmpty ? "每日更新" : rank.updateFrequency)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    BreezeHaptics.mediumImpact()
                    onTapPlay()
                } label: {
                    ZStack {
                        Circle()
                            .fill(accent.opacity(palette.isDark ? 0.22 : 0.14))
                            .frame(width: 34, height: 34)
                        if isLoadingPlay {
                            ProgressView()
                                .tint(accent)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(accent)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(breezeText("播放 \(rank.rankName)", "Play \(rank.rankName)", isEnglish: isEnglish))
            }

            if !rank.topSongsPreview.isEmpty {
                Rectangle()
                    .fill(palette.textPrimary.opacity(0.07))
                    .frame(height: 0.5)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(rank.topSongsPreview.prefix(3).enumerated()), id: \.offset) { idx, line in
                        HStack(spacing: 6) {
                            Text("\(idx + 1)")
                                .font(.system(size: 12, weight: .black).monospacedDigit())
                                .foregroundStyle(idx == 0 ? palette.vipGold : accent)
                                .frame(width: 16, alignment: .leading)
                            Text(stripLeadingNumberPrefix(line))
                                .font(.system(size: 12))
                                .foregroundStyle(palette.textPrimary.opacity(0.88))
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(
            LinearGradient(colors: bgColors, startPoint: .topLeading, endPoint: .bottomTrailing),
            in: cardShape
        )
        .contentShape(cardShape)
        .onTapGesture {
            BreezeHaptics.selection()
            onTapCard()
        }
    }

    private func stripLeadingNumberPrefix(_ raw: String) -> String {
        guard let dot = raw.firstIndex(of: ".") else { return raw }
        let prefix = raw[..<dot]
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return raw }
        return raw[raw.index(after: dot)...].trimmingCharacters(in: .whitespaces)
    }
}
