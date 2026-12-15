import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import BreezeRecommendation
import SwiftUI

// MARK: - DiscoverHomeView (Main Discover Hub)

/// 「发现」首页全矩阵（自动适配 iPhone 单列与 iPad `dualPaneHome` 左栏）：
/// - 顶部全时段自然问候 + 优雅搜索胶囊栏 + 原创「微风声纹音符」听歌识曲按钮 + 按需设置入口；
/// - 快捷四大金刚卡片入口（「每日推荐（日历徽标）」「随心听电台（70席）」「灵感歌单」「巅峰榜单（65席）」）+「新歌速递」；
/// - 旗舰「猜你喜欢」内联舞台卡 (`PersonalFmStageCardView`)：内联三模式切换、默认开启自动续杯、可解释推荐理由胶囊、黑胶唱片舞台、不喜欢即时撤回、换一批零意外起播；
/// - 灵感歌单（精选 / 场景）纯封面横滑画廊、新歌速递三行横向流、巅峰榜精选画廊与场景电台横滑区（均采用 `.scrollTargetBehavior(.viewAligned)`）。
public struct DiscoverHomeView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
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
    @State private var quickRadioSheetChannel: FmChannel?
    @State private var quickRadioSongs: [Song] = []
    @State private var quickRadioLoading = false
    @State private var quickRadioAppending = false
    @State private var loadingRankPlayId: Int?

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
        adaptiveLayout.isLargeScreenDevice && adaptiveLayout.navigationMode != .dualPaneHome && adaptiveLayout.windowSize.width >= 680
    }

    private var isCurrentSongInPersonalFm: Bool {
        guard let active = viewModel.activePersonalFmCard?.song else { return false }
        return DiscoverFormatters.isSameSong(currentSong, active)
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            BreezeStageBackground {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        discoverTopHeaderSection

                        if viewModel.isInitialLoading && viewModel.dailyRecommendSongs.isEmpty {
                            ProgressView()
                                .progressViewStyle(.linear)
                                .tint(palette.brandPrimary)
                        }

                        quickMatrixSection

                        if isWideStandaloneDiscover {
                            HStack(alignment: .top, spacing: 16) {
                                dailyRecommendHeroBanner
                                    .frame(maxWidth: .infinity)
                                personalFmStageCard
                                    .frame(maxWidth: .infinity)
                            }
                        } else {
                            dailyRecommendHeroBanner
                            personalFmStageCard
                        }

                        inspirationPreviewGallerySection

                        newSongExpressPreviewSection

                        if !viewModel.ranks.isEmpty {
                            topRanksPreviewSection
                        }

                        if !viewModel.fmChannels.isEmpty {
                            radioPreviewGallerySection
                        }
                    }
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                    .padding(.top, 10)
                    .padding(.bottom, adaptiveLayout.navigationMode == .dualPaneHome ? 110 : 148)
                    .frame(maxWidth: adaptiveLayout.navigationMode == .dualPaneHome ? .infinity : 920)
                    .frame(maxWidth: .infinity)
                }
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
            .padding(.bottom, adaptiveLayout.navigationMode == .dualPaneHome ? 24 : 92)
            .animation(BreezeMotion.resolved(BreezeMotion.floatingPopupEnter, reducedMotion: reduceMotion), value: viewModel.dislikeUndoToken?.id)
            .animation(BreezeMotion.resolved(BreezeMotion.floatingPopupEnter, reducedMotion: reduceMotion), value: viewModel.toastMessage)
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

    // MARK: - 1. Top Header (Greeting + Search Bar + Audio Match Button + Optional Settings)

    private var discoverTopHeaderSection: some View {
        let greeting = DiscoverFormatters.timeGreeting(palette: palette)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("发现")
                        .breezeFont(.headlineLarge)
                        .foregroundStyle(palette.textPrimary)

                    HStack(spacing: 6) {
                        Circle()
                            .fill(greeting.accent)
                            .frame(width: 6.5, height: 6.5)
                        Text(greeting.message)
                            .breezeFont(.labelSmall)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                BreezeAudioMatchEntryButton(
                    containerSize: 40,
                    iconSize: 21,
                    action: onRecognizeClick
                )

                if showSettingsButton {
                    Button {
                        BreezeHaptics.lightImpact()
                        onSettingsClick()
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 40, height: 40)
                            .background(palette.cardSurface, in: Circle())
                            .overlay(
                                Circle()
                                    .strokeBorder(palette.divider, lineWidth: 0.7)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("设置")
                    .accessibilityIdentifier("breeze.discover.settings")
                }
            }

            // 顶部优雅搜索胶囊栏
            Button {
                BreezeHaptics.selection()
                onSearchClick()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.brandPrimary)
                    Text("搜索歌曲、歌手、专辑、歌单或一句歌词...")
                        .breezeFont(.bodyMedium)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Text("搜歌")
                        .font(.caption.bold())
                        .foregroundStyle(palette.brandPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(palette.brandPrimary.opacity(palette.isDark ? 0.16 : 0.10), in: Capsule())
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(palette.cardSurface, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(palette.brandPrimary.opacity(palette.isDark ? 0.18 : 0.12), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索音乐")
            .accessibilityIdentifier("breeze.discover.search")
        }
    }

    // MARK: - 2. Quick Four-King Matrix + New Song Express Shortcut

    private var quickMatrixSection: some View {
        let today = DiscoverFormatters.todayMonthDayPair()
        let radioCount = max(viewModel.fmChannels.count, KugouRadioCatalog.stations.count)
        let rankCount = max(viewModel.ranks.count, 65)

        return VStack(spacing: 10) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                spacing: 10
            ) {
                quickKingTile(
                    title: "每日推荐",
                    badgeText: "\(today.month)/\(today.day)",
                    accent: palette.coralAccent,
                    iconView: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [palette.coralAccent, palette.roseAccent],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 38, height: 38)
                            VStack(spacing: -2) {
                                Text("\(today.month)月")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.88))
                                Text(today.day)
                                    .font(.system(size: 16, weight: .black).monospacedDigit())
                                    .foregroundStyle(.white)
                            }
                        }
                    },
                    action: onOpenDailyRecommend
                )

                quickKingTile(
                    title: "随心听电台",
                    badgeText: "\(radioCount)席",
                    accent: palette.cyanAccent,
                    iconView: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [palette.cyanAccent, palette.brandPrimary],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 38, height: 38)
                            Image(systemName: "radio.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    },
                    action: { onOpenRadioSquare(nil) }
                )

                quickKingTile(
                    title: "灵感歌单",
                    badgeText: "精选·场景",
                    accent: palette.mintAccent,
                    iconView: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [palette.mintAccent, palette.cyanAccent],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 38, height: 38)
                            Image(systemName: "square.stack.3d.up.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    },
                    action: { onOpenInspirationPlaylists(.featured, "") }
                )

                quickKingTile(
                    title: "巅峰榜单",
                    badgeText: "\(rankCount)席",
                    accent: palette.amberAccent,
                    iconView: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [palette.amberAccent, palette.vipGold],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 38, height: 38)
                            Image(systemName: "chart.bar.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    },
                    action: { onOpenRankSquare(nil) }
                )
            }

            // 新歌速递快捷轻量条（与四大金刚无缝联动）
            Button {
                BreezeHaptics.selection()
                onOpenNewSongExpress()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.violetAccent)
                        .frame(width: 28, height: 28)
                        .background(palette.violetAccent.opacity(palette.isDark ? 0.20 : 0.12), in: Circle())

                    Text("新歌速递")
                        .breezeFont(.titleSmall)
                        .foregroundStyle(palette.textPrimary)

                    Text("华语 · 欧美 · 日语 · 韩语 · \(DiscoverFormatters.recentSevenDayRangeText())")
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.textTertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func quickKingTile<IconContent: View>(
        title: String,
        badgeText: String,
        accent: Color,
        @ViewBuilder iconView: () -> IconContent,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            VStack(spacing: 7) {
                iconView()
                    .shadow(color: accent.opacity(palette.isDark ? 0.26 : 0.20), radius: 8, x: 0, y: 4)

                Text(title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text(badgeText)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 3. Daily Recommend Hero Banner

    private var dailyRecommendHeroBanner: some View {
        let dateText = DiscoverFormatters.todaySlashLabel()
        let bgColors: [Color] = palette.isDark
            ? [Color(rgbHex: 0x281A28), Color(rgbHex: 0x1B1C30), Color(rgbHex: 0x141C2E)]
            : [Color(rgbHex: 0xFFEAE4), Color(rgbHex: 0xFFF4F0), Color(rgbHex: 0xF3F8FF)]

        return Button {
            BreezeHaptics.selection()
            onOpenDailyRecommend()
        } label: {
            HStack(spacing: 12) {
                DiscoverStaggeredThreeCovers(
                    songs: Array(viewModel.dailyRecommendSongs.prefix(3)),
                    primarySize: 82,
                    secondarySize: 70,
                    tertiarySize: 60
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(dateText)
                        .font(.system(size: 12.5, weight: .black).monospacedDigit())
                        .foregroundStyle(palette.coralAccent)
                        .tracking(0.8)

                    Text("每日推荐")
                        .breezeFont(.headlineSmall)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    Text(
                        viewModel.dailyRecommendSongs.isEmpty
                            ? "懂你的今日专属旋律"
                            : "今日精选 \(viewModel.dailyRecommendSongs.count) 首 · 每日 0:00 焕新"
                    )
                    .breezeFont(.labelSmall)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    BreezeHaptics.mediumImpact()
                    if let first = viewModel.dailyRecommendSongs.first {
                        onPlaySongs(first, viewModel.dailyRecommendSongs, "daily_recommend")
                    } else {
                        viewModel.showToast("每日推荐正在加载中")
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
                .accessibilityLabel("播放每日推荐")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                LinearGradient(colors: bgColors, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 26, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 4. Personal FM Flagship Inline Stage Card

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
                        viewModel.showToast("已按「\(viewModel.fmMode.label)」模式焕新 \(loaded.count) 首推荐")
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
            }
        )
    }

    // MARK: - 5. Inspiration Playlists Pure-Cover Gallery (Playlists / Scenes)

    private var inspirationPreviewGallerySection: some View {
        let activeTab = viewModel.homePreviewCurationTab
        let accent = activeTab == .playlists ? palette.cyanAccent : palette.coralAccent

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text("灵感歌单")
                    .breezeFont(.titleLarge)
                    .foregroundStyle(palette.textPrimary)

                HStack(spacing: 4) {
                    ForEach(DiscoverCurationTab.allCases, id: \.self) { tab in
                        let selected = tab == activeTab
                        let tabAccent = tab == .playlists ? palette.cyanAccent : palette.coralAccent
                        Button {
                            BreezeHaptics.selection()
                            withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reduceMotion)) {
                                viewModel.homePreviewCurationTab = tab
                            }
                        } label: {
                            Text(tab.label)
                                .font(.system(size: 12, weight: selected ? .bold : .medium))
                                .foregroundStyle(selected ? tabAccent : palette.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    selected ? tabAccent.opacity(palette.isDark ? 0.18 : 0.12) : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                Button {
                    BreezeHaptics.lightImpact()
                    Task { await viewModel.triggerHomeCurationPreviewRefresh(batchSize: 8) }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("换一批灵感歌单")

                Button {
                    BreezeHaptics.selection()
                    onOpenInspirationPlaylists(InspirationCurationTab(discoverTab: activeTab), "")
                } label: {
                    HStack(spacing: 2) {
                        Text("更多")
                            .font(.system(size: 12.5, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
            }

            if activeTab == .playlists {
                let previewItems = viewModel.previewSpecialPlaylists(batchSize: 8)
                if previewItems.isEmpty && viewModel.curationPlaylistsLoading {
                    ProgressView()
                        .tint(accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                } else if previewItems.isEmpty {
                    Text("轻点右上角「更多」探索海量精选歌单")
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 14) {
                            ForEach(previewItems) { item in
                                pureCoverPlaylistGalleryCard(item: item)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                }
            } else {
                let previewScenes = viewModel.previewSceneCategories(batchSize: 8)
                if previewScenes.isEmpty {
                    Text("轻点右上角「更多」探索全天候场景氛围")
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 14) {
                            ForEach(previewScenes) { scene in
                                pureCoverSceneGalleryCard(scene: scene)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                }
            }
        }
    }

    private func pureCoverPlaylistGalleryCard(item: PlaylistItem) -> some View {
        let cardWidth: CGFloat = adaptiveLayout.isLargeScreenDevice ? 156 : 138
        return Button {
            BreezeHaptics.selection()
            onOpenPlaylist(item.id)
        } label: {
            ZStack(alignment: .bottomLeading) {
                DiscoverArtworkView(
                    urlString: item.coverUrl,
                    size: cardWidth,
                    cornerRadius: 20,
                    fallbackIcon: "music.note.list",
                    fallbackTint: palette.cyanAccent
                )

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color.black.opacity(0.18), location: 0.45),
                        .init(color: Color.black.opacity(0.78), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    if item.playCount > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "headphones")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(DiscoverFormatters.formatPlayCount(item.playCount))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                        }
                        .foregroundStyle(.white.opacity(0.86))
                    }
                    Text(item.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .padding(10)
            }
            .frame(width: cardWidth, height: cardWidth)
        }
        .buttonStyle(.plain)
    }

    private func pureCoverSceneGalleryCard(scene: SceneCategoryItem) -> some View {
        let cardWidth: CGFloat = adaptiveLayout.isLargeScreenDevice ? 168 : 150
        let cardHeight: CGFloat = adaptiveLayout.isLargeScreenDevice ? 132 : 118
        return Button {
            BreezeHaptics.selection()
            onOpenInspirationPlaylists(.scenes, scene.id)
        } label: {
            ZStack(alignment: .bottomLeading) {
                DiscoverArtworkView(
                    urlString: scene.coverUrl,
                    width: cardWidth,
                    height: cardHeight,
                    cornerRadius: 20,
                    fallbackIcon: "sparkles",
                    fallbackTint: palette.coralAccent
                )

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color.black.opacity(0.22), location: 0.45),
                        .init(color: Color.black.opacity(0.80), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(scene.name)
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !scene.subtitle.isEmpty {
                        Text(scene.subtitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                    }
                }
                .padding(11)
            }
            .frame(width: cardWidth, height: cardHeight)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 6. New Song Express Preview Gallery

    private var newSongExpressPreviewSection: some View {
        let violet = palette.isDark ? Color(rgbHex: 0x9688FF) : palette.violetAccent
        let previewSongs = Array(viewModel.currentNewSongs.prefix(18))
        let columns: [[Song]] = stride(from: 0, to: previewSongs.count, by: 3).map {
            Array(previewSongs[$0 ..< min($0 + 3, previewSongs.count)])
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("新歌速递")
                        .breezeFont(.titleLarge)
                        .foregroundStyle(palette.textPrimary)
                    Text("/ \(DiscoverFormatters.recentSevenDayRangeText())")
                        .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(violet)
                }

                Spacer()

                if !viewModel.currentNewSongs.isEmpty {
                    Button {
                        BreezeHaptics.mediumImpact()
                        if let first = viewModel.currentNewSongs.first {
                            onPlaySongs(first, viewModel.currentNewSongs, "new_songs:\(viewModel.selectedNewSongLanguage.rawValue)")
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("全播")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(violet)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(violet.opacity(palette.isDark ? 0.16 : 0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    BreezeHaptics.selection()
                    onOpenNewSongExpress()
                } label: {
                    HStack(spacing: 2) {
                        Text("全部")
                            .font(.system(size: 12.5, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
            }

            // 4 精准语种切换
            HStack(spacing: 18) {
                ForEach(NewSongLanguage.allCases, id: \.self) { lang in
                    let isSelected = viewModel.selectedNewSongLanguage == lang
                    Button {
                        BreezeHaptics.selection()
                        Task { await viewModel.selectNewSongLanguage(lang, forceRefresh: false) }
                    } label: {
                        VStack(spacing: 5) {
                            Text(lang.label)
                                .font(.system(size: 13.5, weight: isSelected ? .heavy : .medium))
                                .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                            Capsule()
                                .fill(isSelected ? violet : Color.clear)
                                .frame(width: 18, height: 3)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            if viewModel.newSongsLoading && columns.isEmpty {
                ProgressView()
                    .tint(violet)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
            } else if columns.isEmpty {
                Text("正在同步近期发行新歌...")
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { _, group in
                            VStack(spacing: 6) {
                                ForEach(group) { song in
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
                                }
                            }
                            .frame(width: 286)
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
        HStack(spacing: 11) {
            ZStack(alignment: .bottomLeading) {
                DiscoverArtworkView(
                    urlString: song.coverUrl,
                    size: 52,
                    cornerRadius: 12,
                    fallbackIcon: "music.note",
                    fallbackTint: accent
                )

                if isPlaying {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(0.38))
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
                        .background(Color.black.opacity(0.62), in: UnevenRoundedRectangle(topTrailingRadius: 6))
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isPlaying ? accent : palette.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    DiscoverQualityBadge(song: song)
                    Text(song.artist.isEmpty ? "未知歌手" : song.artist)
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
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isPlaying ? accent : palette.textTertiary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多操作")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            isPlaying ? accent.opacity(0.11) : Color.clear,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            BreezeHaptics.lightImpact()
            onTap()
        }
    }

    // MARK: - 7. Official Top Ranks Preview Gallery

    private var topRanksPreviewSection: some View {
        let filteredRanks: [RankItem] = viewModel.selectedHomeRankCategory == "全部"
            ? viewModel.ranks
            : viewModel.ranks.filter { ($0.category.isEmpty ? "特色分类" : $0.category) == viewModel.selectedHomeRankCategory }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("巅峰排行榜")
                    .breezeFont(.titleLarge)
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Button {
                    BreezeHaptics.selection()
                    onOpenRankSquare(nil)
                } label: {
                    HStack(spacing: 3) {
                        Text("全部 \(viewModel.ranks.count) 席")
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
            }

            if viewModel.rankCategories.count > 2 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(viewModel.rankCategories, id: \.self) { category in
                            let selected = viewModel.selectedHomeRankCategory == category
                            let catAccent = DiscoverFormatters.rankCategoryAccentColor(category, palette: palette)
                            Button {
                                BreezeHaptics.selection()
                                withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reduceMotion)) {
                                    viewModel.selectedHomeRankCategory = category
                                }
                            } label: {
                                VStack(spacing: 5) {
                                    Text(category)
                                        .font(.system(size: 13, weight: selected ? .heavy : .medium))
                                        .foregroundStyle(selected ? palette.textPrimary : palette.textSecondary)
                                    Capsule()
                                        .fill(selected ? catAccent : Color.clear)
                                        .frame(width: 18, height: 3)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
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
                                        viewModel.showToast("榜单歌曲加载失败")
                                    }
                                }
                            }
                        )
                        .frame(width: 266)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    // MARK: - 8. Curated Scene Radio Preview Gallery

    private var radioPreviewGallerySection: some View {
        let previewStations = Array(viewModel.fmChannels.prefix(16))

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("精选场景电台")
                    .breezeFont(.titleLarge)
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Button {
                    BreezeHaptics.selection()
                    onOpenRadioSquare(nil)
                } label: {
                    HStack(spacing: 3) {
                        Text("电台广场 · \(viewModel.fmChannels.count)席")
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(previewStations) { channel in
                        radioPreviewCard(channel)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    private func radioPreviewCard(_ channel: FmChannel) -> some View {
        let coverSize: CGFloat = adaptiveLayout.isLargeScreenDevice ? 156 : 140
        let accent = DiscoverFormatters.radioCategoryAccentColor(channel.category, palette: palette)
        let isStationLoading = viewModel.loadingRadioStationId == channel.id

        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                DiscoverArtworkView(
                    urlString: channel.coverUrl,
                    size: coverSize,
                    cornerRadius: 20,
                    fallbackIcon: "radio.fill",
                    fallbackTint: accent
                )

                LinearGradient(
                    colors: [Color.black.opacity(0.28), .clear, Color.black.opacity(0.55)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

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
                                    viewModel.showToast("电台暂未拉取到曲目")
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
                        }
                        .buttonStyle(.plain)
                        .padding(10)
                        .accessibilityLabel("播放 \(channel.name)")
                    }
                }
            }
            .frame(width: coverSize, height: coverSize)
            .onTapGesture {
                BreezeHaptics.selection()
                openQuickRadioSheet(channel)
            }

            Text(channel.name)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)

            Text(channel.desc.isEmpty ? "随心漫游精选旋律" : channel.desc)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
        }
        .frame(width: coverSize)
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
                Text("撤销")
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

// MARK: - PersonalFmStageCardView (Flagship Guess-You-Like Inline Stage Card)

/// 「猜你喜欢」旗舰内联舞台卡：
/// - 顶部内联三模式弹性胶囊（平衡 / 熟悉 / 尝鲜）+ 默认开启的「自动续杯」开关 + 无框焕新按钮（零意外起播）；
/// - 中段黑胶封套画境舞台（方形封套 + 半露旋转黑胶）+ 无边框可解释推荐理由胶囊（如「常听歌手」「偏爱粤语」）；
/// - 底部极简操控键（喜欢 / 不喜欢 / 播放暂停 / 下一首）与原地零抖动负反馈条（不听这首歌 / 少推歌手）。
public struct PersonalFmStageCardView: View {
    @Environment(\.breezeThemePalette) private var palette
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

    @Namespace private var modeSegmentNamespace
    @State private var showDislikeChoices = false
    @State private var showReasonDetail = false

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
        onDislikeArtist: @escaping () -> Void = {}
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
    }

    private var modeStyle: (accent: Color, onAccent: Color, gradient: [Color]) {
        let isDark = palette.isDark
        switch mode {
        case .familiar:
            let accent = isDark ? Color(rgbHex: 0xF5B041) : Color(rgbHex: 0xC97A00)
            let onAccent = isDark ? Color(rgbHex: 0x261704) : .white
            let grad = isDark
                ? [Color(rgbHex: 0x2B1F12), Color(rgbHex: 0x211B24), Color(rgbHex: 0x141826)]
                : [Color(rgbHex: 0xFFF2DE), Color(rgbHex: 0xFFF7EC), Color(rgbHex: 0xF7F2FF)]
            return (accent, onAccent, grad)
        case .discovery:
            let accent = isDark ? Color(rgbHex: 0x9B7BFF) : Color(rgbHex: 0x6848E8)
            let onAccent = isDark ? Color(rgbHex: 0x120A2A) : .white
            let grad = isDark
                ? [Color(rgbHex: 0x1E1838), Color(rgbHex: 0x161E38), Color(rgbHex: 0x141828)]
                : [Color(rgbHex: 0xEFE9FF), Color(rgbHex: 0xEAF2FF), Color(rgbHex: 0xF4F8FF)]
            return (accent, onAccent, grad)
        case .balanced:
            let accent = isDark ? Color(rgbHex: 0x26DEBF) : palette.mintAccent
            let onAccent = isDark ? Color(rgbHex: 0x06201D) : .white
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

    public var body: some View {
        let style = modeStyle
        let activeSong = activeCard?.song
        let isLiked = activeCard?.isCollected ?? activeSong?.isFavorite ?? false

        ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 14) {
                // 1. 顶栏：标题 + 自动续杯微开关 + 换一批按钮
                HStack(spacing: 8) {
                    Button {
                        BreezeHaptics.selection()
                        onOpenQueueSheet()
                    } label: {
                        HStack(spacing: 6) {
                            Text("猜你喜欢")
                                .font(.system(size: 17.5, weight: .heavy))
                                .foregroundStyle(palette.textPrimary)

                            if isPlaying {
                                Circle()
                                    .fill(style.accent)
                                    .frame(width: 6.5, height: 6.5)
                            }

                            if totalCount > 0 {
                                Text("\(totalCount)首")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(palette.textSecondary)
                            }

                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(palette.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    // 默认开启的「自动续杯」微开关胶囊
                    PersonalFmAutoRefillTogglePill(
                        enabled: autoRefillEnabled,
                        accent: style.accent,
                        onToggle: {
                            BreezeHaptics.selection()
                            onToggleAutoRefill()
                        }
                    )

                    // 换一批按钮（严格仅刷新候选列表，绝不自动起播）
                    Button {
                        BreezeHaptics.lightImpact()
                        onRefreshBatch()
                    } label: {
                        ZStack {
                            if isRefreshing {
                                ProgressView()
                                    .tint(style.accent)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundStyle(style.accent)
                            }
                        }
                        .frame(width: 34, height: 34)
                        .background(style.accent.opacity(palette.isDark ? 0.16 : 0.11), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefreshing)
                    .accessibilityLabel("换一批猜你喜欢")
                }

                // 2. 内联三模式弹性胶囊滑块（平衡 / 熟悉 / 尝鲜）
                HStack(spacing: 4) {
                    ForEach(RecommendationMode.allCases, id: \.self) { option in
                        let selected = option == mode
                        let optionAccent = accentColor(for: option)
                        Button {
                            guard !selected else { return }
                            BreezeHaptics.selection()
                            onSelectMode(option)
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(optionAccent.opacity(selected ? 1.0 : 0.55))
                                    .frame(width: 5.5, height: 5.5)
                                Text(option.label)
                                    .font(.system(size: 12.5, weight: selected ? .heavy : .semibold))
                                    .foregroundStyle(selected ? optionAccent : palette.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(optionAccent.opacity(palette.isDark ? 0.22 : 0.15))
                                        .matchedGeometryEffect(id: "fmInlineModePill", in: modeSegmentNamespace)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(
                    palette.textPrimary.opacity(palette.isDark ? 0.08 : 0.055),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .animation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reduceMotion), value: mode)

                // 3. 主舞台：左黑胶封套舞台 + 右歌曲信息、无边框推荐理由胶囊与贴底播控
                HStack(alignment: .center, spacing: 14) {
                    DiscoverFmSleeveVinylStage(
                        coverUrl: activeSong?.coverUrl ?? "",
                        accent: style.accent,
                        isPlaying: isPlaying && sceneIsActive && !reduceMotion
                    )
                    .onTapGesture {
                        BreezeHaptics.selection()
                        onOpenQueueSheet()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        // 无边框可解释推荐理由胶囊（如「常听歌手」「偏爱粤语」）
                        if let reason = activeCard?.reason, !reason.isEmpty {
                            Button {
                                BreezeHaptics.selection()
                                withAnimation(.easeOut(duration: 0.18)) {
                                    showReasonDetail.toggle()
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "sparkle")
                                        .font(.system(size: 9.5, weight: .bold))
                                    Text(reason.label)
                                        .font(.system(size: 11, weight: .bold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(style.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(style.accent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Text(activeSong?.title ?? (isRefreshing ? "正在调频专属曲库..." : "轻触开启私人漫游"))
                            .font(.system(size: 16, weight: .heavy))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        Text(
                            showReasonDetail && !(activeCard?.reason.detail.isEmpty ?? true)
                                ? (activeCard?.reason.detail ?? "")
                                : (activeSong?.artist.isEmpty == false ? activeSong!.artist : mode.shortDesc)
                        )
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)

                        // 右下极简操控键（喜欢 / 不喜欢 / 播放暂停 / 下一首）
                        HStack(spacing: 8) {
                            Button {
                                onToggleLike()
                            } label: {
                                Image(systemName: isLiked ? "heart.fill" : "heart")
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundStyle(isLiked ? palette.roseAccent : palette.textSecondary)
                                    .frame(width: 34, height: 34)
                                    .background(
                                        (isLiked ? palette.roseAccent : palette.textPrimary)
                                            .opacity(palette.isDark ? 0.12 : 0.07),
                                        in: Circle()
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(activeSong == nil)
                            .accessibilityLabel(isLiked ? "取消喜欢" : "喜欢这首歌")

                            Button {
                                BreezeHaptics.selection()
                                withAnimation(BreezeMotion.resolved(BreezeMotion.floatingPopupEnter, reducedMotion: reduceMotion)) {
                                    showDislikeChoices = true
                                }
                            } label: {
                                Image(systemName: "heart.slash")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(palette.textSecondary)
                                    .frame(width: 34, height: 34)
                                    .background(
                                        palette.textPrimary.opacity(palette.isDark ? 0.10 : 0.06),
                                        in: Circle()
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(activeSong == nil)
                            .accessibilityLabel("不喜欢当前推荐")

                            Spacer(minLength: 4)

                            Button {
                                BreezeHaptics.mediumImpact()
                                onTogglePlayPause()
                            } label: {
                                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundStyle(style.onAccent)
                                    .frame(width: 40, height: 40)
                                    .background(style.accent, in: Circle())
                                    .shadow(color: style.accent.opacity(0.38), radius: 8, x: 0, y: 4)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isPlaying ? "暂停猜你喜欢" : "播放猜你喜欢")

                            Button {
                                BreezeHaptics.lightImpact()
                                onSkipNext()
                            } label: {
                                Image(systemName: "forward.end.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(style.accent)
                                    .frame(width: 34, height: 34)
                                    .background(style.accent.opacity(palette.isDark ? 0.16 : 0.11), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("下一首")
                        }
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
            .background(
                LinearGradient(colors: style.gradient, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 26, style: .continuous)
            )

            // 原地零高度抖动负反馈选择条（不听这首歌 / 少推歌手）
            if showDislikeChoices && activeSong != nil {
                HStack(spacing: 8) {
                    Button {
                        BreezeHaptics.warning()
                        showDislikeChoices = false
                        onDislikeSong()
                    } label: {
                        Label("不听这首歌", systemImage: "heart.slash.fill")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(palette.coralAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(palette.coralAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if !primaryArtistName.isEmpty {
                        Button {
                            BreezeHaptics.warning()
                            showDislikeChoices = false
                            onDislikeArtist()
                        } label: {
                            Label("少推：\(primaryArtistName)", systemImage: "person.slash.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(palette.textPrimary.opacity(palette.isDark ? 0.12 : 0.08), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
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
            showReasonDetail = false
        }
    }

    private func accentColor(for targetMode: RecommendationMode) -> Color {
        switch targetMode {
        case .balanced: return palette.isDark ? Color(rgbHex: 0x26DEBF) : palette.mintAccent
        case .familiar: return palette.isDark ? Color(rgbHex: 0xF5B041) : Color(rgbHex: 0xC97A00)
        case .discovery: return palette.isDark ? Color(rgbHex: 0x9B7BFF) : Color(rgbHex: 0x6848E8)
        }
    }
}

/// 「自动续杯」无边框微开关胶囊。
internal struct PersonalFmAutoRefillTogglePill: View {
    @Environment(\.breezeThemePalette) private var palette
    var enabled: Bool
    var accent: Color
    var onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 5) {
                Image(systemName: "infinity")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(enabled ? accent : palette.textSecondary)
                Text("自动续杯")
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
        .accessibilityLabel("自动续杯")
        .accessibilityValue(enabled ? "已开启" : "已关闭")
    }
}

/// 方形封套 + 右侧半露旋转黑胶舞台（Canvas 纯矢量压纹沟槽 + TimelineView 低功耗旋转）。
internal struct DiscoverFmSleeveVinylStage: View {
    var coverUrl: String
    var accent: Color
    var isPlaying: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            // 后景：向右半露黑胶唱片
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { timeline in
                let angle = isPlaying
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
                        for idx in 0 ... 8 {
                            let grooveR = r * (0.44 + CGFloat(idx) * 0.056)
                            let groove = Path(ellipseIn: CGRect(x: center.x - grooveR, y: center.y - grooveR, width: grooveR * 2, height: grooveR * 2))
                            context.stroke(
                                groove,
                                with: .color(Color.white.opacity(idx % 2 == 0 ? 0.065 : 0.03)),
                                lineWidth: 0.7
                            )
                        }
                    }

                    DiscoverArtworkView(
                        urlString: coverUrl,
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
            .offset(x: 40)

            // 前景：圆角方形唱片封套
            DiscoverArtworkView(
                urlString: coverUrl,
                size: 84,
                cornerRadius: 15,
                fallbackIcon: "radio.fill",
                fallbackTint: accent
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
        }
        .frame(width: 118, height: 86, alignment: .leading)
    }
}

// MARK: - Personal FM Queue Drawer Sheet

private struct PersonalFmQueueDrawerSheet: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @Bindable var viewModel: DiscoverViewModel
    var currentSong: Song?
    var onPlaySong: (Song, [Song]) -> Void
    var onSongMoreClick: (Song) -> Void
    var onOpenPreference: () -> Void

    var body: some View {
        let accent: Color = {
            switch viewModel.fmMode {
            case .balanced: return palette.isDark ? Color(rgbHex: 0x26DEBF) : palette.mintAccent
            case .familiar: return palette.isDark ? Color(rgbHex: 0xF5B041) : Color(rgbHex: 0xC97A00)
            case .discovery: return palette.isDark ? Color(rgbHex: 0x9B7BFF) : Color(rgbHex: 0x6848E8)
            }
        }()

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
                                Text("猜你喜欢")
                                    .breezeFont(.titleLarge)
                                    .foregroundStyle(palette.textPrimary)
                                Text("\(viewModel.personalFmCards.count) 首")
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
                            Label("偏好", systemImage: "slider.horizontal.3")
                                .font(.caption.bold())
                                .foregroundStyle(accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(accent.opacity(palette.isDark ? 0.16 : 0.11), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    // 三模式内联切换
                    HStack(spacing: 6) {
                        ForEach(RecommendationMode.allCases, id: \.self) { option in
                            let selected = option == viewModel.fmMode
                            Button {
                                guard !selected else { return }
                                BreezeHaptics.selection()
                                Task { _ = await viewModel.switchPersonalFmMode(option) }
                            } label: {
                                Text(option.label)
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

                    Text(viewModel.fmMode.shortDesc)
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.textSecondary)

                    HStack(spacing: 10) {
                        Button {
                            BreezeHaptics.mediumImpact()
                            if let first = viewModel.personalFmSongs.first {
                                onPlaySong(first, viewModel.personalFmSongs)
                            }
                        } label: {
                            Label("全部播放", systemImage: "play.fill")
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
                            Label("换一批", systemImage: "arrow.triangle.2.circlepath")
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
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Quick Radio Preview Sheet

private struct QuickRadioPreviewSheet: View {
    @Environment(\.breezeThemePalette) private var palette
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
                    Button("电台广场") {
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
                        Label("播放全部", systemImage: "play.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(songs.isEmpty || isLoading)

                    Button(action: onRefreshBatch) {
                        Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.bold())
                            .foregroundStyle(accent)
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .background(accent.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoading)

                    Button(action: onAppendBatch) {
                        Label(isAppending ? "加载中" : "+20首", systemImage: "plus")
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
                            ForEach(Array(songs.enumerated()), id: \.offset) { idx, song in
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
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Internal Shared Discover UI Components

internal struct DiscoverArtworkView: View {
    @Environment(\.breezeThemePalette) private var palette
    var urlString: String
    var width: CGFloat
    var height: CGFloat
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
        self.width = size
        self.height = size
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
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
        self.fallbackIcon = fallbackIcon
        self.fallbackTint = fallbackTint
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let targetPx = max(Int(max(width, height) * 2), 150)
        let cdnSize = targetPx <= 180 ? 150 : (targetPx <= 320 ? 240 : 400)
        let resolvedURL = DiscoverFormatters.normalizedArtworkURL(urlString, size: cdnSize)

        ZStack {
            LinearGradient(
                colors: [fallbackTint.opacity(0.85), palette.brandPrimaryDark],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: fallbackIcon)
                .font(.system(size: min(width, height) * 0.34, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))

            if let resolvedURL {
                AsyncImage(url: resolvedURL) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                    }
                }
            }
        }
        .frame(width: width, height: height)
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
                badge("Hi-Res", color: palette.vipGold)
            } else if song.isLossless {
                badge("SQ", color: palette.brandPrimary)
            }
            if song.isVip {
                badge("VIP", color: palette.vipGold)
            }
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(color)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1.5)
            .background(color.opacity(palette.isDark ? 0.16 : 0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

internal struct DiscoverSongRow: View {
    @Environment(\.breezeThemePalette) private var palette
    var song: Song
    var orderIndex: Int? = nil
    var isPlaying: Bool = false
    var accentColor: Color? = nil
    var reasonBadge: String? = nil
    var trend: RankSongTrend? = nil
    var onTap: () -> Void
    var onMore: () -> Void

    var body: some View {
        let accent = accentColor ?? palette.brandPrimary
        HStack(spacing: 11) {
            if let orderIndex {
                VStack(spacing: 2) {
                    Text("\(orderIndex)")
                        .font(.system(size: 13.5, weight: orderIndex <= 3 ? .black : .bold).monospacedDigit())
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
                        .font(.system(size: 14.5, weight: isPlaying ? .heavy : .semibold))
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
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isPlaying ? accent : palette.textTertiary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多操作")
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
    var rank: RankItem
    var isLoadingPlay: Bool = false
    var onTapCard: () -> Void
    var onTapPlay: () -> Void

    var body: some View {
        let accent = DiscoverFormatters.rankAccentColor(for: rank, palette: palette)
        let bgColors: [Color] = palette.isDark
            ? [accent.opacity(0.18), palette.cardSurface, palette.cardSurface]
            : [accent.opacity(0.11), palette.cardSurface, palette.cardSurface]

        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 11) {
                DiscoverArtworkView(
                    urlString: rank.coverUrl,
                    size: 52,
                    cornerRadius: 14,
                    fallbackIcon: "chart.bar.fill",
                    fallbackTint: accent
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(rank.rankName)
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text("\(rank.category.isEmpty ? "热榜" : rank.category) · \(rank.updateFrequency)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                        .lineLimit(1)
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
                .accessibilityLabel("播放 \(rank.rankName)")
            }

            if !rank.topSongsPreview.isEmpty {
                Divider().overlay(palette.divider)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(rank.topSongsPreview.prefix(3).enumerated()), id: \.offset) { idx, line in
                        HStack(spacing: 7) {
                            Text("\(idx + 1)")
                                .font(.system(size: 12, weight: .black).monospacedDigit())
                                .foregroundStyle(idx == 0 ? palette.vipGold : accent)
                                .frame(width: 14, alignment: .leading)
                            Text(stripLeadingNumberPrefix(line))
                                .font(.system(size: 12))
                                .foregroundStyle(palette.textPrimary.opacity(0.88))
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(
            LinearGradient(colors: bgColors, startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .contentShape(Rectangle())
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
