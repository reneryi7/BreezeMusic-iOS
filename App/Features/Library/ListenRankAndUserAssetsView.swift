import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import Observation
import SwiftUI

// MARK: - Listen Rank Enums & ViewModel

public enum ListenRankSourceTab: String, CaseIterable, Identifiable, Sendable {
    case local = "LOCAL"
    case cloud = "CLOUD"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .local: return "微风本机排行"
        case .cloud: return "云端听歌排行"
        }
    }
}

public enum ListenRankPeriodScope: String, CaseIterable, Identifiable, Sendable {
    case week = "WEEK"
    case month = "MONTH"
    case all = "ALL"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .week: return "周榜"
        case .month: return "近一月"
        case .all: return "总榜"
        }
    }

    public var localDays: Int? {
        switch self {
        case .week: return 7
        case .month: return 30
        case .all: return nil
        }
    }

    /// Official Kugou `/v1/get_user_listen_rank` type parameter (`0 = week`, `1 = all`).
    public var cloudApiType: Int {
        self == .week ? 0 : 1
    }
}

public enum ListenRankDimension: String, CaseIterable, Identifiable, Sendable {
    case songs = "SONGS"
    case artists = "ARTISTS"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .songs: return "常听歌曲"
        case .artists: return "常听歌手"
        }
    }
}

@Observable
@MainActor
public final class ListenRankViewModel {
    @ObservationIgnored public let kugouClient: KugouClient
    @ObservationIgnored public let localStatsStore: BreezeLocalListenStatsStore

    public var sourceTab: ListenRankSourceTab = .local
    public var scope: ListenRankPeriodScope = .week
    public var dimension: ListenRankDimension = .songs
    public var isAscending: Bool = false

    public private(set) var isLoggedIn: Bool = false
    public private(set) var cloudWeekItems: [ListenRankItem] = []
    public private(set) var cloudAllItems: [ListenRankItem] = []
    public private(set) var isLoadingCloud: Bool = false
    public private(set) var cloudError: String?

    public init(
        kugouClient: KugouClient,
        localStatsStore: BreezeLocalListenStatsStore? = nil
    ) {
        self.kugouClient = kugouClient
        self.localStatsStore = localStatsStore ?? .shared
    }

    public var activeLocalResult: (items: [ListenRankItem], totalPlayedMs: Int64) {
        localStatsStore.rankedSongs(withinDays: scope.localDays)
    }

    public var displayedSongs: [ListenRankItem] {
        let base: [ListenRankItem]
        switch sourceTab {
        case .local:
            base = activeLocalResult.items
        case .cloud:
            base = (scope == .week) ? cloudWeekItems : cloudAllItems
        }
        return isAscending ? Array(base.reversed()) : base
    }

    public var displayedArtists: [ArtistListenRankItem] {
        let base = localStatsStore.rankedArtists(from: displayedSongs)
        return isAscending ? Array(base.reversed()) : base
    }

    public var maxSongPlayCount: Int {
        max(1, displayedSongs.map(\.playCount).max() ?? 1)
    }

    public var maxArtistPlayCount: Int {
        max(1, displayedArtists.map(\.totalPlayCount).max() ?? 1)
    }

    public func refreshCloudIfNeeded(force: Bool = false) async {
        let acc = await kugouClient.sessionManager.currentAccountState()
        isLoggedIn = (acc.auth == .ready && acc.currentId != nil)
        guard isLoggedIn else { return }

        let targetType = scope.cloudApiType
        let existing = (targetType == 0) ? cloudWeekItems : cloudAllItems
        if !force && !existing.isEmpty { return }

        isLoadingCloud = true
        cloudError = nil
        do {
            let fetched = try await kugouClient.playlistsAndAssets.fetchCloudListenRank(type: targetType)
            if targetType == 0 {
                cloudWeekItems = fetched
            } else {
                cloudAllItems = fetched
            }
        } catch {
            cloudError = error.localizedDescription
        }
        isLoadingCloud = false
    }

    public func clearLocalStats() {
        localStatsStore.clearAll()
    }
}

// MARK: - ListenRankView

/// 听歌排行页：支持分段切换「微风本机排行」（未登录离线可用）与「云端听歌排行」，周榜/总榜及播放次数可视化条。
public struct ListenRankView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: ListenRankViewModel
    public let currentPlayingSong: Song?
    public let isPlaying: Bool
    public let onPlaySongs: ([Song], Int) -> Void
    public let onOpenArtist: (String, String) -> Void
    public let onOpenLogin: () -> Void
    public let onMoreSong: ((Song) -> Void)?

    @State private var showClearLocalConfirm = false
    @State private var activePeriodPagerId: ListenRankPeriodScope?
    @State private var periodPagerProgress: CGFloat? = nil

    private var availableScopes: [ListenRankPeriodScope] {
        viewModel.sourceTab == .local ? [.week, .month, .all] : [.week, .all]
    }

    public init(
        viewModel: ListenRankViewModel,
        currentPlayingSong: Song? = nil,
        isPlaying: Bool = false,
        onPlaySongs: @escaping ([Song], Int) -> Void,
        onOpenArtist: @escaping (String, String) -> Void = { _, _ in },
        onOpenLogin: @escaping () -> Void = {},
        onMoreSong: ((Song) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.currentPlayingSong = currentPlayingSong
        self.isPlaying = isPlaying
        self.onPlaySongs = onPlaySongs
        self.onOpenArtist = onOpenArtist
        self.onOpenLogin = onOpenLogin
        self.onMoreSong = onMoreSong
    }

    public var body: some View {
        let sourceTabs: [BreezeSlidingCategoryTabItem<ListenRankSourceTab>] = ListenRankSourceTab.allCases.map { tab in
            let title = tab == .local
                ? breezeText("微风本机排行", "On-Device Stats", isEnglish: isEnglish)
                : breezeText("云端听歌排行", "Cloud History", isEnglish: isEnglish)
            return BreezeSlidingCategoryTabItem(key: tab, label: title, accentColor: palette.vipGold)
        }

        BreezeStageBackground {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button {
                        BreezeHaptics.lightImpact()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 44, height: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                    .accessibilityLabel(breezeText("返回", "Back", isEnglish: isEnglish))

                    Text(breezeText("听歌排行", "Listening Charts", isEnglish: isEnglish))
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)

                    Spacer()

                    Button {
                        BreezeHaptics.selection()
                        viewModel.isAscending.toggle()
                    } label: {
                        Image(systemName: viewModel.isAscending ? "arrow.up" : "arrow.down")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                    .accessibilityLabel(viewModel.isAscending ? breezeText("切换为降序", "Sort Descending", isEnglish: isEnglish) : breezeText("切换为升序", "Sort Ascending", isEnglish: isEnglish))

                    if viewModel.sourceTab == .local {
                        Button {
                            BreezeHaptics.warning()
                            showClearLocalConfirm = true
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundStyle(palette.coralAccent)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                        .accessibilityLabel(breezeText("清空本机听歌统计", "Clear On-Device Stats", isEnglish: isEnglish))
                    }
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)
                .padding(.bottom, 4)

                BreezeSlidingCategoryTabs(
                    tabs: sourceTabs,
                    selectedKey: viewModel.sourceTab,
                    onSelectTab: { tab in
                        withAnimation(BreezeMotion.categoryContent) {
                            viewModel.sourceTab = tab
                        }
                    }
                )
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

                // Interactive Period Tabs synced 1:1 with horizontal Period Pager + Dimension pills
                HStack(spacing: 8) {
                    let periodTabs: [BreezeSlidingCategoryTabItem<ListenRankPeriodScope>] = availableScopes.map { sc in
                        BreezeSlidingCategoryTabItem(key: sc, label: sc.label, accentColor: palette.vipGold)
                    }
                    let effectiveScope: ListenRankPeriodScope = (viewModel.sourceTab == .cloud && viewModel.scope == .month)
                        ? .all
                        : viewModel.scope

                    BreezeSlidingCategoryTabs(
                        tabs: periodTabs,
                        selectedKey: effectiveScope,
                        scrollProgress: periodPagerProgress,
                        itemSpacing: 16,
                        fontSize: 13.5,
                        indicatorWidth: 16,
                        scrollable: false
                    ) { sc in
                        withAnimation(BreezeMotion.categoryContent) {
                            viewModel.scope = sc
                            activePeriodPagerId = sc
                        }
                        if viewModel.sourceTab == .cloud {
                            Task { await viewModel.refreshCloudIfNeeded(force: false) }
                        }
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 6) {
                        ForEach(ListenRankDimension.allCases) { dim in
                            BreezeBorderlessChoicePill(
                                label: dim.label,
                                isSelected: viewModel.dimension == dim,
                                accentColor: palette.brandPrimary
                            ) {
                                withAnimation(BreezeMotion.categoryContent) {
                                    viewModel.dimension = dim
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)
                .padding(.bottom, 4)

                // 1:1 Interactive Horizontal Period Pager (week / month / all)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 0) {
                        ForEach(Array(availableScopes.enumerated()), id: \.element.id) { pageIdx, pageScope in
                            listenRankPeriodPage(for: pageScope)
                                .containerRelativeFrame(.horizontal)
                                .background {
                                    if pageIdx == 0 {
                                        GeometryReader { geo in
                                            let minX = geo.frame(in: .scrollView(axis: .horizontal)).minX
                                            let pageW = max(geo.size.width, 1)
                                            let progress = BreezeSlidingCategoryTabsMath.clampedProgress(
                                                -minX / pageW,
                                                tabCount: availableScopes.count
                                            )
                                            Color.clear
                                                .onChange(of: progress) { _, next in
                                                    periodPagerProgress = next
                                                }
                                        }
                                    }
                                }
                                .id(pageScope)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $activePeriodPagerId)
                .onChange(of: activePeriodPagerId) { _, next in
                    guard let next, next != viewModel.scope else { return }
                    BreezeHaptics.selection()
                    viewModel.scope = next
                    if viewModel.sourceTab == .cloud {
                        Task { await viewModel.refreshCloudIfNeeded(force: false) }
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            activePeriodPagerId = (viewModel.sourceTab == .cloud && viewModel.scope == .month) ? .all : viewModel.scope
        }
        .onChange(of: viewModel.sourceTab) { _, next in
            periodPagerProgress = nil
            if next == .cloud {
                if viewModel.scope == .month { viewModel.scope = .all }
                activePeriodPagerId = viewModel.scope
                Task { await viewModel.refreshCloudIfNeeded(force: false) }
            } else {
                activePeriodPagerId = viewModel.scope
            }
        }
        .task {
            await viewModel.refreshCloudIfNeeded(force: false)
        }
        .confirmationDialog("确认清空所有微风本机听歌排行记录？", isPresented: $showClearLocalConfirm, titleVisibility: .visible) {
            Button("确认清空", role: .destructive) {
                viewModel.clearLocalStats()
                BreezeHaptics.warning()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func songsForScope(_ scope: ListenRankPeriodScope) -> (items: [ListenRankItem], totalPlayedMs: Int64) {
        let base: [ListenRankItem]
        let totalMs: Int64
        switch viewModel.sourceTab {
        case .local:
            let res = viewModel.localStatsStore.rankedSongs(withinDays: scope.localDays)
            base = res.items
            totalMs = res.totalPlayedMs
        case .cloud:
            base = (scope == .week) ? viewModel.cloudWeekItems : viewModel.cloudAllItems
            totalMs = 0
        }
        return (viewModel.isAscending ? Array(base.reversed()) : base, totalMs)
    }

    private func listenRankPeriodPage(for pageScope: ListenRankPeriodScope) -> some View {
        let pageData = songsForScope(pageScope)
        let pageSongs = pageData.items
        let pageArtists: [ArtistListenRankItem] = {
            let base = viewModel.localStatsStore.rankedArtists(from: pageSongs)
            return viewModel.isAscending ? Array(base.reversed()) : base
        }()

        return ScrollView {
            LazyVStack(spacing: 14) {
                summaryHeroCard(songs: pageSongs, totalMs: pageData.totalPlayedMs)

                if viewModel.sourceTab == .cloud && !viewModel.isLoggedIn {
                    cloudLoginPromptCard
                } else if viewModel.sourceTab == .cloud && viewModel.isLoadingCloud && pageSongs.isEmpty {
                    ProgressView("正在同步云端听歌排行…")
                        .padding(.vertical, 44)
                } else if viewModel.sourceTab == .cloud, let err = viewModel.cloudError, pageSongs.isEmpty {
                    VStack(spacing: 10) {
                        Text(err).breezeFont(.bodyMedium).foregroundStyle(palette.textSecondary)
                        Button("重试") { Task { await viewModel.refreshCloudIfNeeded(force: true) } }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 40)
                } else if viewModel.dimension == .songs {
                    songRankListView(items: pageSongs)
                } else {
                    artistRankListView(artists: pageArtists)
                }
            }
            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
            .padding(.top, 8)
            .padding(.bottom, 120)
        }
        .refreshable {
            if viewModel.sourceTab == .cloud {
                await viewModel.refreshCloudIfNeeded(force: true)
            }
        }
    }

    private func summaryHeroCard(songs: [ListenRankItem], totalMs: Int64) -> some View {
        let totalPlays = songs.reduce(0) { $0 + $1.playCount }

        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(viewModel.sourceTab == .local ? "微风本机听歌画报" : "酷狗云端听歌排行")
                    .breezeFont(.titleLarge)
                    .foregroundStyle(palette.textPrimary)
                Text(viewModel.sourceTab == .local
                     ? "共 \(songs.count) 首 · 累计 \(totalPlays) 次 · 时长 \(BreezeLibraryFormatters.formatListenDuration(totalMs: totalMs))"
                     : "共 \(songs.count) 首上榜曲目 · 累计记录 \(totalPlays) 次")
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer()
            Button {
                let queue = songs.map(\.song)
                guard !queue.isEmpty else { return }
                BreezeHaptics.mediumImpact()
                onPlaySongs(queue, 0)
            } label: {
                Label("播放榜单", systemImage: "play.fill")
                    .breezeFont(.labelLarge)
                    .foregroundStyle(palette.isDark ? Color(rgbHex: 0x1A1304) : .white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(palette.vipGold, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(songs.isEmpty)
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: palette.isDark
                    ? [Color(rgbHex: 0x292114), Color(rgbHex: 0x161D2C)]
                    : [Color(rgbHex: 0xFFF4DF), Color(rgbHex: 0xF7FAFF)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }

    @ViewBuilder
    private func songRankListView(items: [ListenRankItem]) -> some View {
        if items.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
                Text(viewModel.sourceTab == .local
                     ? "暂无本机听歌排行记录，去播放几首喜欢的歌曲吧"
                     : "当前周期暂无云端听歌排行数据")
                    .breezeFont(.bodyMedium)
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        } else {
            let queue = items.map(\.song)
            let maxCount = Double(max(1, items.map(\.playCount).max() ?? 1))
            let showPodium = !viewModel.isAscending && items.count >= 3

            if showPodium {
                songTopThreePodium(topThree: Array(items.prefix(3)), fullQueue: queue)
            }

            let listItems = showPodium ? Array(items.dropFirst(3)) : items
            let indexOffset = showPodium ? 3 : 0
            ForEach(Array(listItems.enumerated()), id: \.element.id) { localIdx, item in
                let globalIdx = localIdx + indexOffset
                let ratio = min(max(Double(item.playCount) / maxCount, 0.06), 1.0)
                VStack(spacing: 4) {
                    BreezeSongItemRow(
                        song: item.song,
                        indexNumber: item.rank,
                        isCurrentPlaying: BreezeLibraryFormatters.isSameSong(item.song, currentPlayingSong),
                        isPlaying: isPlaying,
                        trailingCaption: "\(item.playCount) 次",
                        onTap: { onPlaySongs(queue, globalIdx) },
                        onMoreTap: onMoreSong.map { cb in { cb(item.song) } }
                    )
                    .contextMenu {
                        Button("立即播放", systemImage: "play.fill") {
                            onPlaySongs(queue, globalIdx)
                        }
                        if let onMoreSong {
                            Button("更多操作", systemImage: "ellipsis.circle") {
                                onMoreSong(item.song)
                            }
                        }
                    }

                    // Play count visual bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(palette.vipGold.opacity(0.12))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [palette.vipGold, palette.amberAccent],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(8, geo.size.width * ratio))
                        }
                    }
                    .frame(height: 4)
                    .padding(.leading, 48)
                    .padding(.trailing, 14)
                    .padding(.bottom, 6)
                }
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    /// Top 3 Song Podium Stage (No.2 Silver Left · No.1 Gold Elevated Center · No.3 Bronze Right)
    private func songTopThreePodium(topThree: [ListenRankItem], fullQueue: [Song]) -> some View {
        let silver = palette.isDark ? Color(rgbHex: 0xC8D4E6) : Color(rgbHex: 0x7B8CA3)
        let bronze = palette.isDark ? Color(rgbHex: 0xE09E6D) : Color(rgbHex: 0xB86B35)
        return HStack(alignment: .bottom, spacing: 10) {
            podiumSongColumn(rankNo: 2, item: topThree[1], medalColor: silver, coverSize: 64, topOffset: 14) {
                onPlaySongs(fullQueue, 1)
            }
            .frame(maxWidth: .infinity)

            podiumSongColumn(rankNo: 1, item: topThree[0], medalColor: palette.vipGold, coverSize: 80, topOffset: 0) {
                onPlaySongs(fullQueue, 0)
            }
            .frame(maxWidth: .infinity)
            .layoutPriority(1)

            podiumSongColumn(rankNo: 3, item: topThree[2], medalColor: bronze, coverSize: 64, topOffset: 18) {
                onPlaySongs(fullQueue, 2)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func podiumSongColumn(
        rankNo: Int,
        item: ListenRankItem,
        medalColor: Color,
        coverSize: CGFloat,
        topOffset: CGFloat,
        onTap: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            onTap()
        } label: {
            VStack(spacing: 7) {
                HStack(spacing: 3) {
                    if rankNo == 1 {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 11, weight: .black))
                    }
                    Text("NO.\(rankNo)")
                        .font(.system(size: rankNo == 1 ? 12 : 11, weight: .black, design: .rounded))
                        .tracking(0.8)
                }
                .foregroundStyle(medalColor)

                BreezeLibraryArtworkView(
                    urlString: item.song.coverUrl,
                    size: coverSize,
                    cornerRadius: 18,
                    fallbackSymbol: "music.note",
                    targetPixelSize: 220
                )
                .shadow(color: medalColor.opacity(rankNo == 1 ? 0.34 : 0.16), radius: rankNo == 1 ? 10 : 5, x: 0, y: 4)

                VStack(spacing: 2) {
                    Text(item.song.title)
                        .font(.system(size: rankNo == 1 ? 13.5 : 12.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(item.song.artist)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }

                Text("\(item.playCount) 次")
                    .font(.system(size: 11, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(medalColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(medalColor.opacity(palette.isDark ? 0.22 : 0.16), in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 13)
            .background(
                LinearGradient(
                    colors: [
                        medalColor.opacity(palette.isDark ? 0.16 : 0.14),
                        medalColor.opacity(palette.isDark ? 0.04 : 0.03)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .padding(.top, topOffset)
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
    }

    @ViewBuilder
    private func artistRankListView(artists: [ArtistListenRankItem]) -> some View {
        if artists.isEmpty {
            Text("暂无歌手排行记录")
                .breezeFont(.bodyMedium)
                .foregroundStyle(palette.textSecondary)
                .padding(.vertical, 44)
        } else {
            let maxCount = Double(max(1, artists.map(\.totalPlayCount).max() ?? 1))
            let showPodium = !viewModel.isAscending && artists.count >= 3

            if showPodium {
                artistTopThreePodium(topThree: Array(artists.prefix(3)))
            }

            let listArtists = showPodium ? Array(artists.dropFirst(3)) : artists
            ForEach(listArtists) { item in
                let ratio = min(max(Double(item.totalPlayCount) / maxCount, 0.08), 1.0)
                Button {
                    if !item.artistId.isEmpty {
                        onOpenArtist(item.artistId, item.artistName)
                    } else if !item.songs.isEmpty {
                        onPlaySongs(item.songs, 0)
                    }
                } label: {
                    VStack(spacing: 8) {
                        HStack(spacing: 12) {
                            Text("\(item.rank)")
                                .breezeFont(.titleMedium)
                                .foregroundStyle(item.rank <= 3 ? palette.vipGold : palette.textTertiary)
                                .frame(width: 26)
                            BreezeLibraryArtworkView(
                                urlString: item.avatarUrl,
                                size: 46,
                                cornerRadius: 23,
                                fallbackSymbol: "person.fill",
                                targetPixelSize: 150
                            )
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.artistName)
                                    .breezeFont(.titleMedium)
                                    .foregroundStyle(palette.textPrimary)
                                Text("\(item.trackCount) 首常听 · 代表作《\(item.topSongTitle)》")
                                    .breezeFont(.bodySmall)
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text("\(item.totalPlayCount) 次")
                                .breezeFont(.labelLarge)
                                .foregroundStyle(palette.vipGold)
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(palette.vipGold.opacity(0.12))
                                Capsule().fill(palette.vipGold).frame(width: max(8, geo.size.width * ratio))
                            }
                        }
                        .frame(height: 4)
                    }
                    .padding(12)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func artistTopThreePodium(topThree: [ArtistListenRankItem]) -> some View {
        let silver = palette.isDark ? Color(rgbHex: 0xC8D4E6) : Color(rgbHex: 0x7B8CA3)
        let bronze = palette.isDark ? Color(rgbHex: 0xE09E6D) : Color(rgbHex: 0xB86B35)
        return HStack(alignment: .bottom, spacing: 10) {
            podiumArtistColumn(rankNo: 2, item: topThree[1], medalColor: silver, avatarSize: 62, topOffset: 14)
                .frame(maxWidth: .infinity)
            podiumArtistColumn(rankNo: 1, item: topThree[0], medalColor: palette.vipGold, avatarSize: 78, topOffset: 0)
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
            podiumArtistColumn(rankNo: 3, item: topThree[2], medalColor: bronze, avatarSize: 62, topOffset: 18)
                .frame(maxWidth: .infinity)
        }
    }

    private func podiumArtistColumn(
        rankNo: Int,
        item: ArtistListenRankItem,
        medalColor: Color,
        avatarSize: CGFloat,
        topOffset: CGFloat
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            if !item.artistId.isEmpty {
                onOpenArtist(item.artistId, item.artistName)
            } else if !item.songs.isEmpty {
                onPlaySongs(item.songs, 0)
            }
        } label: {
            VStack(spacing: 7) {
                HStack(spacing: 3) {
                    if rankNo == 1 {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 11, weight: .black))
                    }
                    Text("NO.\(rankNo)")
                        .font(.system(size: rankNo == 1 ? 12 : 11, weight: .black, design: .rounded))
                        .tracking(0.8)
                }
                .foregroundStyle(medalColor)

                BreezeLibraryArtworkView(
                    urlString: item.avatarUrl,
                    size: avatarSize,
                    cornerRadius: avatarSize * 0.5,
                    fallbackSymbol: "person.fill",
                    targetPixelSize: 220
                )
                .shadow(color: medalColor.opacity(rankNo == 1 ? 0.34 : 0.16), radius: rankNo == 1 ? 10 : 5, x: 0, y: 4)

                Text(item.artistName)
                    .font(.system(size: rankNo == 1 ? 13.5 : 12.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Text("\(item.totalPlayCount) 次")
                    .font(.system(size: 11, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(medalColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(medalColor.opacity(palette.isDark ? 0.22 : 0.16), in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 13)
            .background(
                LinearGradient(
                    colors: [
                        medalColor.opacity(palette.isDark ? 0.16 : 0.14),
                        medalColor.opacity(palette.isDark ? 0.04 : 0.03)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .padding(.top, topOffset)
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
    }

    private var cloudLoginPromptCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(palette.brandPrimary)
            Text("登录酷狗账号后可查看云端周榜与总榜")
                .breezeFont(.titleMedium)
                .foregroundStyle(palette.textPrimary)
            Button("去登录") { onOpenLogin() }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

// MARK: - User Assets Hub (Recent Plays, Purchased Songs/Albums, Followed Artists, Cloud Blacklist)

public enum UserAssetsHubTab: String, CaseIterable, Identifiable, Sendable {
    case recentPlays = "RECENT"
    case purchased = "PURCHASED"
    case followedArtists = "FOLLOWED"
    case blacklist = "BLACKLIST"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .recentPlays: return "最近播放"
        case .purchased: return "已购资产"
        case .followedArtists: return "关注歌手"
        case .blacklist: return "黑名单"
        }
    }
}

@Observable
@MainActor
public final class UserAssetsHubViewModel {
    @ObservationIgnored public let kugouClient: KugouClient
    @ObservationIgnored public let localStatsStore: BreezeLocalListenStatsStore

    public var selectedTab: UserAssetsHubTab
    public var blacklistCategory: String = "song" // "song" | "singer"

    public private(set) var isLoggedIn: Bool = false
    public private(set) var recentSongs: [Song] = []
    public private(set) var purchasedSongs: [PurchasedSongItem] = []
    public private(set) var purchasedAlbums: [PurchasedAlbumItem] = []
    public private(set) var followedArtists: [FollowedArtist] = []
    public private(set) var songBlacklist: [BlacklistEntry] = []
    public private(set) var singerBlacklist: [BlacklistEntry] = []
    public private(set) var isLoading: Bool = false
    public private(set) var toastMessage: String?

    public init(
        kugouClient: KugouClient,
        localStatsStore: BreezeLocalListenStatsStore? = nil,
        initialTab: UserAssetsHubTab = .recentPlays
    ) {
        self.kugouClient = kugouClient
        self.localStatsStore = localStatsStore ?? .shared
        self.selectedTab = initialTab
    }

    public var activeBlacklistEntries: [BlacklistEntry] {
        blacklistCategory == "singer" ? singerBlacklist : songBlacklist
    }

    public func loadAll() async {
        isLoading = true
        defer { isLoading = false }

        let acc = await kugouClient.sessionManager.currentAccountState()
        isLoggedIn = (acc.auth == .ready && acc.currentId != nil)

        // Fallback recent plays from local stats when guest
        let localRecent = localStatsStore.events.prefix(50).map(\.song)

        guard isLoggedIn else {
            recentSongs = Array(localRecent)
            purchasedSongs = []
            purchasedAlbums = []
            followedArtists = []
            songBlacklist = []
            singerBlacklist = []
            return
        }

        let client = kugouClient
        async let recentTask = try? client.playlistsAndAssets.fetchLatestListenSongs(pageSize: 80)
        async let pSongsTask = try? client.playlistsAndAssets.fetchUserPurchasedSongs(page: 1, pageSize: 100)
        async let pAlbumsTask = try? client.playlistsAndAssets.fetchUserPurchasedAlbums(page: 1, pageSize: 50)
        async let followsTask = try? client.playlistsAndAssets.fetchFollowedArtists(page: 1, pageSize: 100)
        async let blSongsTask = try? client.playlistsAndAssets.fetchContentBlacklist(label: "song", page: 1, pageSize: 200)
        async let blSingersTask = try? client.playlistsAndAssets.fetchContentBlacklist(label: "singer", page: 1, pageSize: 200)

        let cloudRecent = await recentTask ?? []
        recentSongs = cloudRecent.isEmpty ? Array(localRecent) : cloudRecent
        purchasedSongs = await pSongsTask ?? []
        purchasedAlbums = await pAlbumsTask ?? []
        followedArtists = await followsTask ?? []
        songBlacklist = await blSongsTask ?? []
        singerBlacklist = await blSingersTask ?? []
    }

    public func unfollowArtist(_ artist: FollowedArtist) async {
        do {
            let ok = try await kugouClient.searchAndCatalog.setArtistFollow(artistId: artist.id, follow: false)
            if ok {
                followedArtists.removeAll { $0.id == artist.id }
                BreezeHaptics.success()
                toastMessage = "已取消关注 \(artist.name)"
            }
        } catch {
            toastMessage = error.localizedDescription
        }
    }

    public func removeBlacklistEntry(_ entry: BlacklistEntry) async {
        do {
            let ok = try await kugouClient.playlistsAndAssets.editContentBlacklist(
                label: entry.label,
                key: entry.key,
                name: entry.name,
                mixSongId: entry.mixSongId,
                isDelete: true
            )
            if ok {
                if entry.label == "singer" {
                    singerBlacklist.removeAll { $0.key == entry.key }
                } else {
                    songBlacklist.removeAll { $0.key == entry.key }
                }
                BreezeHaptics.success()
                toastMessage = "已将「\(entry.name)」移出云端黑名单"
            } else {
                toastMessage = "移出黑名单失败，请重试"
            }
        } catch {
            toastMessage = error.localizedDescription
        }
    }

    public func clearToast() {
        toastMessage = nil
    }
}

// MARK: - UserAssetsHubView

/// 个人资产中心：最近播放历史、已购单曲与数字专辑、关注歌手与云端黑名单一键移出。
public struct UserAssetsHubView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: UserAssetsHubViewModel
    public let currentPlayingSong: Song?
    public let isPlaying: Bool
    public let onPlaySongs: ([Song], Int) -> Void
    public let onOpenArtist: (String, String) -> Void
    public let onOpenAlbum: (String) -> Void
    public let onOpenLogin: () -> Void
    public let onMoreSong: ((Song) -> Void)?

    public init(
        viewModel: UserAssetsHubViewModel,
        currentPlayingSong: Song? = nil,
        isPlaying: Bool = false,
        onPlaySongs: @escaping ([Song], Int) -> Void,
        onOpenArtist: @escaping (String, String) -> Void = { _, _ in },
        onOpenAlbum: @escaping (String) -> Void = { _ in },
        onOpenLogin: @escaping () -> Void = {},
        onMoreSong: ((Song) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.currentPlayingSong = currentPlayingSong
        self.isPlaying = isPlaying
        self.onPlaySongs = onPlaySongs
        self.onOpenArtist = onOpenArtist
        self.onOpenAlbum = onOpenAlbum
        self.onOpenLogin = onOpenLogin
        self.onMoreSong = onMoreSong
    }

    public var body: some View {
        let assetTabs: [BreezeSlidingCategoryTabItem<UserAssetsHubTab>] = UserAssetsHubTab.allCases.map { tab in
            BreezeSlidingCategoryTabItem(key: tab, label: tab.label, accentColor: palette.brandPrimary)
        }

        BreezeStageBackground {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button {
                        BreezeHaptics.lightImpact()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 44, height: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                    .accessibilityLabel(breezeText("返回", "Back", isEnglish: isEnglish))

                    Text(breezeText(viewModel.selectedTab.label, viewModel.selectedTab == .recentPlays ? "Recent Plays" : viewModel.selectedTab.label, isEnglish: isEnglish))
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)

                    Spacer()
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)
                .padding(.bottom, 4)

                BreezeSlidingCategoryTabs(
                    tabs: assetTabs,
                    selectedKey: viewModel.selectedTab,
                    scrollable: true,
                    onSelectTab: { tab in
                        withAnimation(BreezeMotion.categoryContent) {
                            viewModel.selectedTab = tab
                        }
                    }
                )
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)

                ScrollView {
                    LazyVStack(spacing: 14) {
                        if viewModel.isLoading && isCurrentTabEmpty {
                            ProgressView(breezeText("正在同步云端个人资产…", "Syncing cloud assets…", isEnglish: isEnglish))
                                .padding(.vertical, 48)
                        } else if !viewModel.isLoggedIn && viewModel.selectedTab != .recentPlays {
                            loginRequiredCard
                        } else {
                            switch viewModel.selectedTab {
                            case .recentPlays:
                                recentPlaysSection
                            case .purchased:
                                purchasedAssetsSection
                            case .followedArtists:
                                followedArtistsSection
                            case .blacklist:
                                cloudBlacklistSection
                            }
                        }
                    }
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 120)
                }
                .refreshable {
                    await viewModel.loadAll()
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 36)
                        .onEnded { value in
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > 54, abs(dx) > abs(dy) * 1.45 else { return }
                            let tabs = UserAssetsHubTab.allCases
                            guard let idx = tabs.firstIndex(of: viewModel.selectedTab) else { return }
                            let nextIdx = dx < 0 ? min(idx + 1, tabs.count - 1) : max(idx - 1, 0)
                            guard nextIdx != idx else { return }
                            BreezeHaptics.selection()
                            withAnimation(BreezeMotion.categoryContent) {
                                viewModel.selectedTab = tabs[nextIdx]
                            }
                        }
                )
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await viewModel.loadAll()
        }
        .overlay(alignment: .top) {
            if let msg = viewModel.toastMessage {
                Text(msg)
                    .breezeFont(.labelLarge)
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .breezeFrostedCapsule()
                    .padding(.top, 10)
                    .task(id: msg) {
                        try? await Task.sleep(for: .seconds(2.0))
                        viewModel.clearToast()
                    }
            }
        }
    }

    private var isCurrentTabEmpty: Bool {
        switch viewModel.selectedTab {
        case .recentPlays: return viewModel.recentSongs.isEmpty
        case .purchased: return viewModel.purchasedSongs.isEmpty && viewModel.purchasedAlbums.isEmpty
        case .followedArtists: return viewModel.followedArtists.isEmpty
        case .blacklist: return viewModel.activeBlacklistEntries.isEmpty
        }
    }

    private var loginRequiredCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.badge.key.fill")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(palette.brandPrimary)
            Text("请先登录酷狗账号查看\(viewModel.selectedTab.label)")
                .breezeFont(.titleMedium)
                .foregroundStyle(palette.textPrimary)
            Button("立即登录") { onOpenLogin() }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - 1. Recent Plays (Horizontal Symmetric Echo Stack Stage — 1:1 Android Special Editorial Stage)

    @ViewBuilder
    private var recentPlaysSection: some View {
        if viewModel.recentSongs.isEmpty {
            emptyStateCard(icon: "clock", text: "暂无最近播放记录")
        } else {
            let primaryCover = viewModel.recentSongs.first(where: { !$0.coverUrl.isEmpty })?.coverUrl ?? ""
            let peekCovers = BreezeDetailStageMath.collectDistinctPeekCoverURLs(
                candidateURLs: viewModel.recentSongs.map(\.coverUrl),
                primaryCoverURL: primaryCover,
                maxCount: 2
            )
            let mintSRGB = SRGBColor(rgbHex: 0x10B981)
            let skySRGB = SRGBColor(rgbHex: 0x0EA5E9)

            VStack(spacing: 16) {
                BreezeSpecialEditorialStageArtwork(
                    kind: .recentHorizontalEcho,
                    primaryCoverURL: primaryCover,
                    peekCoverURLs: peekCovers,
                    hasCustomCover: false,
                    accentColor: mintSRGB.swiftUIColor,
                    secondaryAccentColor: skySRGB.swiftUIColor,
                    dominantGlowColor: mintSRGB.swiftUIColor,
                    coverSize: 168,
                    scrollOffsetPt: 0
                ) { url, size, corner in
                    BreezeLibraryArtworkView(
                        urlString: url,
                        size: size,
                        cornerRadius: corner,
                        fallbackSymbol: "clock.fill",
                        targetPixelSize: 400
                    )
                }
                .padding(.top, 4)

                HStack(spacing: 12) {
                    BreezeDetailWidePrimaryPlayButton(
                        label: "播放全部（\(viewModel.recentSongs.count)）",
                        accentSRGB: mintSRGB,
                        secondaryAccentSRGB: skySRGB,
                        isEnabled: !viewModel.recentSongs.isEmpty,
                        height: 46
                    ) {
                        onPlaySongs(viewModel.recentSongs, 0)
                    }

                    BreezeDetailShuffleIconButton(
                        tint: mintSRGB.swiftUIColor,
                        size: 46,
                        isEnabled: !viewModel.recentSongs.isEmpty
                    ) {
                        let shuffled = viewModel.recentSongs.shuffled()
                        onPlaySongs(shuffled, 0)
                    }
                }
                .frame(maxWidth: 316)

                Rectangle()
                    .fill(palette.divider.opacity(0.45))
                    .frame(height: 0.5)
            }
            .frame(maxWidth: .infinity)

            ForEach(Array(viewModel.recentSongs.enumerated()), id: \.element.id) { idx, song in
                BreezeSongItemRow(
                    song: song,
                    indexNumber: idx + 1,
                    isCurrentPlaying: BreezeLibraryFormatters.isSameSong(song, currentPlayingSong),
                    isPlaying: isPlaying,
                    onTap: { onPlaySongs(viewModel.recentSongs, idx) },
                    onMoreTap: onMoreSong.map { cb in { cb(song) } }
                )
                .contextMenu {
                    Button("立即播放", systemImage: "play.fill") {
                        onPlaySongs(viewModel.recentSongs, idx)
                    }
                    if let onMoreSong {
                        Button("更多操作", systemImage: "ellipsis.circle") {
                            onMoreSong(song)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 2. Purchased Songs & Digital Albums

    @ViewBuilder
    private var purchasedAssetsSection: some View {
        if viewModel.purchasedSongs.isEmpty && viewModel.purchasedAlbums.isEmpty {
            emptyStateCard(icon: "bag", text: "暂无已购单曲或数字专辑")
        } else {
            if !viewModel.purchasedAlbums.isEmpty {
                HStack {
                    Text("已购数字专辑 (\(viewModel.purchasedAlbums.count))")
                        .breezeFont(.titleMedium)
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                }
                let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                LazyVGrid(columns: cols, spacing: 12) {
                    ForEach(viewModel.purchasedAlbums) { alb in
                        Button {
                            onOpenAlbum(alb.albumId)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                GeometryReader { geo in
                                    BreezeLibraryArtworkView(
                                        urlString: alb.coverUrl,
                                        size: geo.size.width,
                                        cornerRadius: 14,
                                        fallbackSymbol: "opticaldisc",
                                        targetPixelSize: 300
                                    )
                                }
                                .aspectRatio(1, contentMode: .fit)
                                Text(alb.albumName).breezeFont(.titleSmall).foregroundStyle(palette.textPrimary).lineLimit(1)
                                Text(alb.singerName).breezeFont(.labelSmall).foregroundStyle(palette.textSecondary).lineLimit(1)
                            }
                            .padding(10)
                            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !viewModel.purchasedSongs.isEmpty {
                HStack {
                    Text("已购单曲 (\(viewModel.purchasedSongs.count))")
                        .breezeFont(.titleMedium)
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                }
                .padding(.top, 4)

                let songs = viewModel.purchasedSongs.compactMap(\.song)
                ForEach(Array(viewModel.purchasedSongs.enumerated()), id: \.element.id) { idx, item in
                    if let song = item.song {
                        BreezeSongItemRow(
                            song: song,
                            indexNumber: idx + 1,
                            isCurrentPlaying: BreezeLibraryFormatters.isSameSong(song, currentPlayingSong),
                            isPlaying: isPlaying,
                            trailingCaption: item.buyTime.isEmpty ? nil : String(item.buyTime.prefix(10)),
                            onTap: {
                                let playIdx = songs.firstIndex(where: { BreezeLibraryFormatters.isSameSong($0, song) }) ?? 0
                                onPlaySongs(songs, playIdx)
                            },
                            onMoreTap: onMoreSong.map { cb in { cb(song) } }
                        )
                        .contextMenu {
                            Button("立即播放", systemImage: "play.fill") {
                                let playIdx = songs.firstIndex(where: { BreezeLibraryFormatters.isSameSong($0, song) }) ?? 0
                                onPlaySongs(songs, playIdx)
                            }
                            if let onMoreSong {
                                Button("更多操作", systemImage: "ellipsis.circle") {
                                    onMoreSong(song)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 3. Followed Artists

    @ViewBuilder
    private var followedArtistsSection: some View {
        if viewModel.followedArtists.isEmpty {
            emptyStateCard(icon: "person.2", text: "还没有关注的歌手")
        } else {
            ForEach(viewModel.followedArtists) { artist in
                HStack(spacing: 12) {
                    Button {
                        onOpenArtist(artist.id, artist.name)
                    } label: {
                        HStack(spacing: 12) {
                            BreezeLibraryArtworkView(
                                urlString: artist.avatarUrl,
                                size: 50,
                                cornerRadius: 25,
                                fallbackSymbol: "person.fill",
                                targetPixelSize: 160
                            )
                            VStack(alignment: .leading, spacing: 3) {
                                Text(artist.name)
                                    .breezeFont(.titleMedium)
                                    .foregroundStyle(palette.textPrimary)
                                Text(artist.fansCount > 0 ? "\(BreezeLibraryFormatters.formatCount(artist.fansCount)) 粉丝" : "已关注歌手")
                                    .breezeFont(.bodySmall)
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button("取关") {
                        Task { await viewModel.unfollowArtist(artist) }
                    }
                    .breezeFont(.labelMedium)
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(palette.elevatedCardSurface, in: Capsule())
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    // MARK: - 4. Cloud Blacklist Management

    @ViewBuilder
    private var cloudBlacklistSection: some View {
        HStack(spacing: 10) {
            blacklistCategoryChip(key: "song", title: "拉黑单曲 (\(viewModel.songBlacklist.count))")
            blacklistCategoryChip(key: "singer", title: "拉黑歌手 (\(viewModel.singerBlacklist.count))")
            Spacer()
        }

        let entries = viewModel.activeBlacklistEntries
        if entries.isEmpty {
            emptyStateCard(
                icon: "hand.raised.slash",
                text: viewModel.blacklistCategory == "singer" ? "云端歌手黑名单为空" : "云端歌曲黑名单为空"
            )
        } else {
            ForEach(entries) { entry in
                HStack(spacing: 12) {
                    Image(systemName: entry.label == "singer" ? "person.slash.fill" : "speaker.slash.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(palette.coralAccent)
                        .frame(width: 40, height: 40)
                        .background(palette.coralAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.name)
                            .breezeFont(.titleSmall)
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(entry.addedAtSec > 0 ? "拉黑时间：\(KugouSongParser.formatEpochSeconds(entry.addedAtSec))" : "不会在推荐与随心听中出现")
                            .breezeFont(.labelSmall)
                            .foregroundStyle(palette.textSecondary)
                    }
                    Spacer()

                    Button {
                        BreezeHaptics.selection()
                        Task { await viewModel.removeBlacklistEntry(entry) }
                    } label: {
                        Text("移出")
                            .breezeFont(.labelMedium)
                            .foregroundStyle(palette.brandPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(palette.brandPrimary.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private func blacklistCategoryChip(key: String, title: String) -> some View {
        let active = viewModel.blacklistCategory == key
        return Button {
            BreezeHaptics.selection()
            viewModel.blacklistCategory = key
        } label: {
            Text(title)
                .breezeFont(.labelMedium)
                .foregroundStyle(active ? .white : palette.textSecondary)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(active ? palette.coralAccent : palette.elevatedCardSurface, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func emptyStateCard(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(palette.textTertiary)
            Text(text)
                .breezeFont(.bodyMedium)
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
