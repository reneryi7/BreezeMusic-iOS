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
    public var scope: ListenRankPeriodScope = .all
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
            BreezeSlidingCategoryTabItem(key: tab, label: tab.label, accentColor: palette.vipGold)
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
                    .accessibilityLabel("返回")

                    Text("听歌排行")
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
                    .accessibilityLabel(viewModel.isAscending ? "切换为降序" : "切换为升序")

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
                        .accessibilityLabel("清空本机听歌统计")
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

                ScrollView {
                    LazyVStack(spacing: 14) {
                        // Period scope + Dimension borderless pills
                        HStack(spacing: 8) {
                            let availableScopes: [ListenRankPeriodScope] = viewModel.sourceTab == .local
                                ? [.week, .month, .all]
                                : [.week, .all]
                            ForEach(availableScopes) { sc in
                                let selected = (viewModel.sourceTab == .cloud && viewModel.scope == .month)
                                    ? (sc == .all)
                                    : (viewModel.scope == sc)
                                BreezeBorderlessChoicePill(
                                    label: sc.label,
                                    isSelected: selected,
                                    accentColor: palette.vipGold
                                ) {
                                    viewModel.scope = sc
                                    if viewModel.sourceTab == .cloud {
                                        Task { await viewModel.refreshCloudIfNeeded(force: false) }
                                    }
                                }
                            }

                            Spacer()

                            HStack(spacing: 6) {
                                ForEach(ListenRankDimension.allCases) { dim in
                                    BreezeBorderlessChoicePill(
                                        label: dim.label,
                                        isSelected: viewModel.dimension == dim,
                                        accentColor: palette.brandPrimary
                                    ) {
                                        viewModel.dimension = dim
                                    }
                                }
                            }
                        }

                        summaryHeroCard

                        if viewModel.sourceTab == .cloud && !viewModel.isLoggedIn {
                            cloudLoginPromptCard
                        } else if viewModel.sourceTab == .cloud && viewModel.isLoadingCloud && viewModel.displayedSongs.isEmpty {
                            ProgressView("正在同步云端听歌排行…")
                                .padding(.vertical, 44)
                        } else if viewModel.sourceTab == .cloud, let err = viewModel.cloudError, viewModel.displayedSongs.isEmpty {
                            VStack(spacing: 10) {
                                Text(err).breezeFont(.bodyMedium).foregroundStyle(palette.textSecondary)
                                Button("重试") { Task { await viewModel.refreshCloudIfNeeded(force: true) } }
                                    .buttonStyle(.borderedProminent)
                            }
                            .padding(.vertical, 40)
                        } else if viewModel.dimension == .songs {
                            songRankList
                        } else {
                            artistRankList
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
                .simultaneousGesture(
                    DragGesture(minimumDistance: 36)
                        .onEnded { value in
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > 54, abs(dx) > abs(dy) * 1.45 else { return }
                            let next: ListenRankSourceTab = dx < 0 ? .cloud : .local
                            guard next != viewModel.sourceTab else { return }
                            BreezeHaptics.selection()
                            withAnimation(BreezeMotion.categoryContent) {
                                viewModel.sourceTab = next
                            }
                        }
                )
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: viewModel.sourceTab) { _, next in
            if next == .cloud {
                if viewModel.scope == .month { viewModel.scope = .all }
                Task { await viewModel.refreshCloudIfNeeded(force: false) }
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

    private var summaryHeroCard: some View {
        let songs = viewModel.displayedSongs
        let totalPlays = songs.reduce(0) { $0 + $1.playCount }
        let totalMs = viewModel.sourceTab == .local ? viewModel.activeLocalResult.totalPlayedMs : 0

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
    private var songRankList: some View {
        let items = viewModel.displayedSongs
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
            let maxCount = Double(viewModel.maxSongPlayCount)
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                let ratio = min(max(Double(item.playCount) / maxCount, 0.06), 1.0)
                VStack(spacing: 4) {
                    BreezeSongItemRow(
                        song: item.song,
                        indexNumber: item.rank,
                        isCurrentPlaying: BreezeLibraryFormatters.isSameSong(item.song, currentPlayingSong),
                        isPlaying: isPlaying,
                        trailingCaption: "\(item.playCount) 次",
                        onTap: { onPlaySongs(queue, idx) },
                        onMoreTap: onMoreSong.map { cb in { cb(item.song) } }
                    )
                    .contextMenu {
                        Button("立即播放", systemImage: "play.fill") {
                            onPlaySongs(queue, idx)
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

    @ViewBuilder
    private var artistRankList: some View {
        let artists = viewModel.displayedArtists
        if artists.isEmpty {
            Text("暂无歌手排行记录")
                .breezeFont(.bodyMedium)
                .foregroundStyle(palette.textSecondary)
                .padding(.vertical, 44)
        } else {
            let maxCount = Double(viewModel.maxArtistPlayCount)
            ForEach(artists) { item in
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
                    .accessibilityLabel("返回")

                    Text(viewModel.selectedTab.label)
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
                            ProgressView("正在同步云端个人资产…")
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

    // MARK: - 1. Recent Plays

    @ViewBuilder
    private var recentPlaysSection: some View {
        if viewModel.recentSongs.isEmpty {
            emptyStateCard(icon: "clock", text: "暂无最近播放记录")
        } else {
            HStack {
                Text("共 \(viewModel.recentSongs.count) 首近期播放")
                    .breezeFont(.labelLarge)
                    .foregroundStyle(palette.textSecondary)
                Spacer()
                Button {
                    onPlaySongs(viewModel.recentSongs, 0)
                } label: {
                    Label("播放全部", systemImage: "play.fill")
                        .breezeFont(.labelMedium)
                        .foregroundStyle(palette.brandPrimary)
                }
                .buttonStyle(.plain)
            }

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
