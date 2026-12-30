import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import Observation
import SwiftUI

// MARK: - Artist Detail ViewModel

public enum ArtistDetailTab: String, CaseIterable, Identifiable, Sendable {
    case songs = "SONGS"
    case albums = "ALBUMS"
    case profile = "PROFILE"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .songs: return "热门歌曲"
        case .albums: return "全部专辑"
        case .profile: return "歌手简介"
        }
    }
}

public enum ArtistSongSortOrder: String, CaseIterable, Identifiable, Sendable {
    case hot = "hot"
    case latest = "new"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .hot: return "最热"
        case .latest: return "最新"
        }
    }
}

@Observable
@MainActor
public final class ArtistDetailViewModel {
    private static let maxSongPages = 200
    private static let maxAlbumPages = 100

    @ObservationIgnored public let artistId: String
    @ObservationIgnored public let kugouClient: KugouClient

    public private(set) var artist: ArtistDetail?
    public private(set) var songs: [Song] = []
    public private(set) var albums: [AlbumItem] = []

    public var selectedTab: ArtistDetailTab = .songs
    public var sortOrder: ArtistSongSortOrder = .hot
    public var songSearchQuery: String = ""

    public private(set) var isLoading: Bool = false
    public private(set) var isReloadingSongs: Bool = false
    public private(set) var isLoadingMoreSongs: Bool = false
    public private(set) var isLoadingMoreAlbums: Bool = false
    public private(set) var hasMoreSongs: Bool = true
    public private(set) var hasMoreAlbums: Bool = true
    public private(set) var isTogglingFollow: Bool = false
    public private(set) var isFollowed: Bool = false
    public private(set) var errorMessage: String?
    public private(set) var toastMessage: String?

    @ObservationIgnored private var songPage: Int = 1
    @ObservationIgnored private var albumPage: Int = 1
    @ObservationIgnored private var loadGeneration: Int = 0

    public init(
        artistId: String,
        fallbackName: String = "",
        kugouClient: KugouClient
    ) {
        self.artistId = artistId
        self.kugouClient = kugouClient
        if !fallbackName.isEmpty {
            self.artist = ArtistDetail(id: artistId, name: fallbackName)
        }
    }

    public var filteredSongs: [Song] {
        let q = songSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return songs }
        return songs.filter { song in
            song.title.localizedCaseInsensitiveContains(q)
                || song.album.localizedCaseInsensitiveContains(q)
                || song.artist.localizedCaseInsensitiveContains(q)
        }
    }

    public func loadInitial() async {
        loadGeneration += 1
        let gen = loadGeneration
        isLoading = true
        errorMessage = nil
        songPage = 1
        albumPage = 1

        let client = kugouClient
        let id = artistId
        let currentSort = sortOrder.rawValue

        async let detailTask = try? client.searchAndCatalog.fetchArtistDetail(artistId: id)
        async let songsTask = try? client.searchAndCatalog.fetchArtistSongs(artistId: id, sort: currentSort, page: 1, pageSize: 100)
        async let albumsTask = try? client.searchAndCatalog.fetchArtistAlbums(artistId: id, page: 1, pageSize: 50)
        async let followedListTask = try? client.playlistsAndAssets.fetchFollowedArtists(page: 1, pageSize: 100)

        let detail = await detailTask
        let firstSongs = await songsTask ?? []
        let firstAlbums = await albumsTask ?? []
        let followedList = await followedListTask ?? []
        guard gen == loadGeneration else { return }

        let fallbackName = firstSongs.first?.artist.split(separator: "、").first.map(String.init)
            ?? artist?.name
            ?? "歌手"
        let fallbackAvatar = firstSongs.first?.coverUrl ?? firstAlbums.first?.coverUrl ?? ""

        if var d = detail {
            if d.name.isEmpty { d.name = fallbackName }
            if d.avatarUrl.isEmpty { d.avatarUrl = fallbackAvatar }
            if d.coverUrl.isEmpty { d.coverUrl = d.avatarUrl }
            d.songCount = max(d.songCount, firstSongs.count)
            d.albumCount = max(d.albumCount, firstAlbums.count)
            artist = d
            isFollowed = d.isFollowed || followedList.contains(where: { $0.id == id })
        } else {
            artist = ArtistDetail(
                id: id,
                name: fallbackName,
                avatarUrl: fallbackAvatar,
                coverUrl: fallbackAvatar,
                songCount: firstSongs.count,
                albumCount: firstAlbums.count,
                isFollowed: followedList.contains(where: { $0.id == id })
            )
            isFollowed = followedList.contains(where: { $0.id == id })
        }

        songs = firstSongs
        albums = firstAlbums
        hasMoreSongs = Self.computeHasMore(
            fetched: firstSongs.count,
            totalLoaded: firstSongs.count,
            reportedTotal: artist?.songCount ?? 0,
            fullBatchThreshold: 50,
            minBatchWhenUnknown: 15
        )
        hasMoreAlbums = Self.computeHasMore(
            fetched: firstAlbums.count,
            totalLoaded: firstAlbums.count,
            reportedTotal: artist?.albumCount ?? 0,
            fullBatchThreshold: 25,
            minBatchWhenUnknown: 10
        )
        if detail == nil && firstSongs.isEmpty && firstAlbums.isEmpty {
            errorMessage = "未能获取到该歌手的曲库信息"
        }
        isLoading = false
    }

    public func switchSortOrder(_ next: ArtistSongSortOrder) async {
        guard next != sortOrder || songs.isEmpty else { return }
        sortOrder = next
        isReloadingSongs = true
        songPage = 1
        loadGeneration += 1
        let gen = loadGeneration
        defer { if gen == loadGeneration { isReloadingSongs = false } }

        let fetched = (try? await kugouClient.searchAndCatalog.fetchArtistSongs(
            artistId: artistId,
            sort: next.rawValue,
            page: 1,
            pageSize: 100
        )) ?? []
        guard gen == loadGeneration else { return }

        songs = fetched
        hasMoreSongs = Self.computeHasMore(
            fetched: fetched.count,
            totalLoaded: fetched.count,
            reportedTotal: artist?.songCount ?? 0,
            fullBatchThreshold: 50,
            minBatchWhenUnknown: 15
        )
    }

    public func loadMoreSongsIfNeeded(currentIndex: Int) async {
        let total = filteredSongs.count
        guard songSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              currentIndex >= max(0, total - 8),
              hasMoreSongs, !isLoading, !isReloadingSongs, !isLoadingMoreSongs,
              songPage < Self.maxSongPages else {
            return
        }
        isLoadingMoreSongs = true
        let nextPage = songPage + 1
        let gen = loadGeneration
        defer { if gen == loadGeneration { isLoadingMoreSongs = false } }

        let fetched = (try? await kugouClient.searchAndCatalog.fetchArtistSongs(
            artistId: artistId,
            sort: sortOrder.rawValue,
            page: nextPage,
            pageSize: 100
        )) ?? []
        guard gen == loadGeneration else { return }

        var existingKeys = Set(songs.map { ($0.hash.isEmpty ? $0.id : $0.hash).lowercased() })
        let uniqueNew = fetched.filter { existingKeys.insert(($0.hash.isEmpty ? $0.id : $0.hash).lowercased()).inserted }
        if uniqueNew.isEmpty {
            hasMoreSongs = false
        } else {
            songs.append(contentsOf: uniqueNew)
            songPage = nextPage
            hasMoreSongs = nextPage < Self.maxSongPages && Self.computeHasMore(
                fetched: fetched.count,
                totalLoaded: songs.count,
                reportedTotal: artist?.songCount ?? 0,
                fullBatchThreshold: 50,
                minBatchWhenUnknown: 15
            )
        }
    }

    public func loadMoreAlbumsIfNeeded(currentIndex: Int) async {
        guard currentIndex >= max(0, albums.count - 6),
              hasMoreAlbums, !isLoading, !isLoadingMoreAlbums,
              albumPage < Self.maxAlbumPages else {
            return
        }
        isLoadingMoreAlbums = true
        let nextPage = albumPage + 1
        let gen = loadGeneration
        defer { if gen == loadGeneration { isLoadingMoreAlbums = false } }

        let fetched = (try? await kugouClient.searchAndCatalog.fetchArtistAlbums(
            artistId: artistId,
            page: nextPage,
            pageSize: 50
        )) ?? []
        guard gen == loadGeneration else { return }

        var existingIds = Set(albums.map(\.id))
        let uniqueNew = fetched.filter { existingIds.insert($0.id).inserted }
        if uniqueNew.isEmpty {
            hasMoreAlbums = false
        } else {
            albums.append(contentsOf: uniqueNew)
            albumPage = nextPage
            hasMoreAlbums = nextPage < Self.maxAlbumPages && Self.computeHasMore(
                fetched: fetched.count,
                totalLoaded: albums.count,
                reportedTotal: artist?.albumCount ?? 0,
                fullBatchThreshold: 25,
                minBatchWhenUnknown: 10
            )
        }
    }

    public func toggleFollow() async {
        guard !isTogglingFollow else { return }
        isTogglingFollow = true
        let targetState = !isFollowed
        isFollowed = targetState
        defer { isTogglingFollow = false }

        do {
            let ok = try await kugouClient.searchAndCatalog.setArtistFollow(artistId: artistId, follow: targetState)
            if ok {
                BreezeHaptics.success()
                toastMessage = targetState ? "已关注 \(artist?.name ?? "歌手")" : "已取消关注"
            } else {
                isFollowed = !targetState
                toastMessage = "操作失败，请先登录酷狗账号"
            }
        } catch {
            isFollowed = !targetState
            toastMessage = error.localizedDescription
        }
    }

    public func clearToast() {
        toastMessage = nil
    }

    private static func computeHasMore(
        fetched: Int,
        totalLoaded: Int,
        reportedTotal: Int,
        fullBatchThreshold: Int,
        minBatchWhenUnknown: Int
    ) -> Bool {
        guard fetched > 0 else { return false }
        if fetched >= fullBatchThreshold { return true }
        if reportedTotal > 0 { return totalLoaded < reportedTotal }
        return fetched >= minBatchWhenUnknown
    }
}

// MARK: - ArtistDetailView

public struct ArtistDetailView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: ArtistDetailViewModel
    public let currentPlayingSong: Song?
    public let isPlaying: Bool
    public let isMusicDownloadEnabled: Bool
    public let onPlaySongs: ([Song], Int) -> Void
    public let onPlayNext: ([Song]) -> Void
    public let onOpenAlbum: (String) -> Void
    public let onOpenComments: (ResourceCommentTarget) -> Void
    public let onAddToPlaylist: (([Song]) -> Void)?
    public let onShareSong: ((Song) -> Void)?
    public let onDownloadSong: ((Song) -> Void)?

    @State private var actionSheetSong: Song?

    private static let artistTopAnchorId = "artist_detail_top_anchor"

    public init(
        viewModel: ArtistDetailViewModel,
        currentPlayingSong: Song? = nil,
        isPlaying: Bool = false,
        isMusicDownloadEnabled: Bool = false,
        onPlaySongs: @escaping ([Song], Int) -> Void,
        onPlayNext: @escaping ([Song]) -> Void = { _ in },
        onOpenAlbum: @escaping (String) -> Void = { _ in },
        onOpenComments: @escaping (ResourceCommentTarget) -> Void = { _ in },
        onAddToPlaylist: (([Song]) -> Void)? = nil,
        onShareSong: ((Song) -> Void)? = nil,
        onDownloadSong: ((Song) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.currentPlayingSong = currentPlayingSong
        self.isPlaying = isPlaying
        self.isMusicDownloadEnabled = isMusicDownloadEnabled
        self.onPlaySongs = onPlaySongs
        self.onPlayNext = onPlayNext
        self.onOpenAlbum = onOpenAlbum
        self.onOpenComments = onOpenComments
        self.onAddToPlaylist = onAddToPlaylist
        self.onShareSong = onShareSong
        self.onDownloadSong = onDownloadSong
    }

    public var body: some View {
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

                    Text(viewModel.artist?.name ?? breezeText("歌手详情", "Artist", isEnglish: isEnglish))
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    Spacer()
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)
                .padding(.bottom, 6)

                if adaptiveLayout.useTwoPaneDetailLayout {
                    HStack(alignment: .top, spacing: 20) {
                        ScrollView {
                            artistHeroCard(centered: true)
                                .padding(.bottom, 100)
                        }
                        .frame(width: 320)

                        VStack(spacing: 10) {
                            tabPicker
                            artistTabContent
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                    .padding(.top, 4)
                } else {
                    ScrollViewReader { proxy in
                        ZStack(alignment: .bottomTrailing) {
                            ScrollView {
                                LazyVStack(spacing: 12) {
                                    Color.clear
                                        .frame(height: 1)
                                        .id(Self.artistTopAnchorId)
                                    artistHeroCard(centered: false)
                                    tabPicker
                                    artistTabContentInline
                                }
                                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                                .padding(.top, 4)
                                .padding(.bottom, 120)
                            }
                            .refreshable {
                                await viewModel.loadInitial()
                            }
                            .simultaneousGesture(artistTabSwipeGesture)

                            BreezeFloatingScrollToTopButton(
                                isVisible: viewModel.filteredSongs.count > 10,
                                accentColor: palette.brandPrimary
                            ) {
                                BreezeHaptics.selection()
                                withAnimation(BreezeMotion.categoryContent) {
                                    proxy.scrollTo(Self.artistTopAnchorId, anchor: .top)
                                }
                            }
                            .padding(.trailing, 18)
                            .padding(.bottom, 98)
                        }
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: viewModel.artistId) {
            if viewModel.songs.isEmpty && viewModel.albums.isEmpty {
                await viewModel.loadInitial()
            }
        }
        .sheet(item: $actionSheetSong) { song in
            SongActionSheet(
                song: song,
                isFavorite: song.isFavorite,
                isMusicDownloadEnabled: isMusicDownloadEnabled,
                onPlayNow: {
                    let list = viewModel.filteredSongs
                    let idx = list.firstIndex(where: { BreezeLibraryFormatters.isSameSong($0, song) }) ?? 0
                    onPlaySongs(list, idx)
                },
                onPlayNext: { onPlayNext([song]) },
                onAddToPlaylist: { onAddToPlaylist?([song]) },
                onOpenAlbum: song.albumId.isEmpty ? nil : { onOpenAlbum(song.albumId) },
                onOpenComments: {
                    onOpenComments(ResourceCommentTarget(
                        type: .song,
                        resourceId: song.mixSongId.isEmpty ? song.hash : song.mixSongId,
                        title: song.title,
                        subtitle: song.artist,
                        coverUrl: song.coverUrl,
                        mixSongId: song.mixSongId,
                        songHash: song.hash
                    ))
                },
                onShareSong: onShareSong.map { cb in { cb(song) } },
                onDownloadSong: isMusicDownloadEnabled ? onDownloadSong.map { cb in { cb(song) } } : nil
            )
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

    private func artistHeroCard(centered: Bool) -> some View {
        let info = viewModel.artist
        let cover = (info?.coverUrl.isEmpty == false ? info?.coverUrl : info?.avatarUrl) ?? ""

        return VStack(alignment: centered ? .center : .leading, spacing: 14) {
            if centered {
                BreezeLibraryArtworkView(
                    urlString: cover,
                    size: 164,
                    cornerRadius: 82,
                    fallbackSymbol: "person.fill",
                    targetPixelSize: 480
                )
                artistTitleMeta(info: info, centered: true)
            } else {
                HStack(spacing: 14) {
                    BreezeLibraryArtworkView(
                        urlString: cover,
                        size: 92,
                        cornerRadius: 46,
                        fallbackSymbol: "person.fill",
                        targetPixelSize: 320
                    )
                    VStack(alignment: .leading, spacing: 5) {
                        artistTitleMeta(info: info, centered: false)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            HStack(spacing: 10) {
                Button {
                    guard !viewModel.filteredSongs.isEmpty else { return }
                    BreezeHaptics.mediumImpact()
                    onPlaySongs(viewModel.filteredSongs, 0)
                } label: {
                    Label("播放热门", systemImage: "play.fill")
                        .breezeFont(.labelLarge)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.brandPrimary, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.filteredSongs.isEmpty)

                Button {
                    Task { await viewModel.toggleFollow() }
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.isTogglingFollow {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: viewModel.isFollowed ? "checkmark" : "plus")
                                .font(.system(size: 13, weight: .bold))
                        }
                        Text(viewModel.isFollowed ? "已关注" : "关注歌手")
                            .breezeFont(.labelLarge)
                    }
                    .foregroundStyle(viewModel.isFollowed ? palette.textPrimary : palette.brandPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        viewModel.isFollowed ? palette.elevatedCardSurface : palette.brandPrimary.opacity(0.15),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isTogglingFollow)
            }
        }
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    @ViewBuilder
    private func artistTitleMeta(info: ArtistDetail?, centered: Bool) -> some View {
        Text(info?.name ?? "歌手")
            .breezeFont(.headlineMedium)
            .foregroundStyle(palette.textPrimary)
            .multilineTextAlignment(centered ? .center : .leading)

        HStack(spacing: 10) {
            if let fans = info?.fansCount, fans > 0 {
                Label("\(BreezeLibraryFormatters.formatCount(fans)) 粉丝", systemImage: "person.2.fill")
            }
            if let sc = info?.songCount, sc > 0 {
                Text("\(sc) 单曲")
            }
            if let ac = info?.albumCount, ac > 0 {
                Text("\(ac) 专辑")
            }
        }
        .breezeFont(.labelSmall)
        .foregroundStyle(palette.textSecondary)
    }

    private var tabPicker: some View {
        let tabs: [BreezeSlidingCategoryTabItem<ArtistDetailTab>] = ArtistDetailTab.allCases.map { tab in
            BreezeSlidingCategoryTabItem(key: tab, label: tab.label, accentColor: palette.brandPrimary)
        }
        return BreezeSlidingCategoryTabs(
            tabs: tabs,
            selectedKey: viewModel.selectedTab,
            onSelectTab: { tab in
                withAnimation(BreezeMotion.categoryContent) {
                    viewModel.selectedTab = tab
                }
            }
        )
    }

    private var artistTabSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 36)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > 54, abs(dx) > abs(dy) * 1.45 else { return }
                let tabs = ArtistDetailTab.allCases
                guard let idx = tabs.firstIndex(of: viewModel.selectedTab) else { return }
                let nextIdx = dx < 0 ? min(idx + 1, tabs.count - 1) : max(idx - 1, 0)
                guard nextIdx != idx else { return }
                BreezeHaptics.selection()
                withAnimation(BreezeMotion.categoryContent) {
                    viewModel.selectedTab = tabs[nextIdx]
                }
            }
    }

    private var artistTabContent: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                artistTabContentInline
            }
            .padding(.bottom, 110)
        }
    }

    @ViewBuilder
    private var artistTabContentInline: some View {
        switch viewModel.selectedTab {
        case .songs:
            artistSongsSection
        case .albums:
            artistAlbumsSection
        case .profile:
            artistIntroSection
        }
    }

    @ViewBuilder
    private var artistSongsSection: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.textTertiary)
                TextField("页内搜索歌曲或专辑", text: $viewModel.songSearchQuery)
                    .breezeFont(.bodySmall)
                if !viewModel.songSearchQuery.isEmpty {
                    Button { viewModel.songSearchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Menu {
                ForEach(ArtistSongSortOrder.allCases) { order in
                    Button {
                        BreezeHaptics.selection()
                        Task { await viewModel.switchSortOrder(order) }
                    } label: {
                        if viewModel.sortOrder == order {
                            Label(order.label, systemImage: "checkmark")
                        } else {
                            Text(order.label)
                        }
                    }
                }
            } label: {
                Label(viewModel.sortOrder.label, systemImage: "arrow.up.arrow.down")
                    .breezeFont(.labelMedium)
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(palette.elevatedCardSurface, in: Capsule())
            }
        }

        if (viewModel.isLoading || viewModel.isReloadingSongs) && viewModel.filteredSongs.isEmpty {
            ProgressView("正在加载歌手歌曲…")
                .padding(.vertical, 40)
        } else if viewModel.filteredSongs.isEmpty {
            Text(viewModel.songSearchQuery.isEmpty ? "暂无可展示歌曲" : "未找到匹配曲目")
                .breezeFont(.bodyMedium)
                .foregroundStyle(palette.textSecondary)
                .padding(.vertical, 40)
        } else {
            let list = viewModel.filteredSongs
            ForEach(Array(list.enumerated()), id: \.element.id) { idx, song in
                BreezeSongItemRow(
                    song: song,
                    indexNumber: idx + 1,
                    isCurrentPlaying: BreezeLibraryFormatters.isSameSong(song, currentPlayingSong),
                    isPlaying: isPlaying,
                    onTap: { onPlaySongs(list, idx) },
                    onMoreTap: { actionSheetSong = song }
                )
                .contextMenu {
                    Button("立即播放", systemImage: "play.fill") {
                        onPlaySongs(list, idx)
                    }
                    Button("下一首播放", systemImage: "text.insert") {
                        onPlayNext([song])
                    }
                    if let onAddToPlaylist {
                        Button("添加到歌单", systemImage: "text.badge.plus") {
                            onAddToPlaylist([song])
                        }
                    }
                    if !song.albumId.isEmpty {
                        Button("查看专辑", systemImage: "opticaldisc") {
                            onOpenAlbum(song.albumId)
                        }
                    }
                    if let onShareSong {
                        Button("分享", systemImage: "square.and.arrow.up") {
                            onShareSong(song)
                        }
                    }
                }
                .onAppear {
                    Task { await viewModel.loadMoreSongsIfNeeded(currentIndex: idx) }
                }
            }
            if viewModel.isLoadingMoreSongs {
                ProgressView("加载更多歌曲…")
                    .padding(.vertical, 14)
            } else if !viewModel.hasMoreSongs && list.count >= 20 {
                Text("已展示全部 \(list.count) 首歌曲")
                    .breezeFont(.labelSmall)
                    .foregroundStyle(palette.textTertiary)
                    .padding(.vertical, 12)
            }
        }
    }

    @ViewBuilder
    private var artistAlbumsSection: some View {
        if viewModel.isLoading && viewModel.albums.isEmpty {
            ProgressView("正在加载全部专辑…")
                .padding(.vertical, 40)
        } else if viewModel.albums.isEmpty {
            Text("暂无专辑记录")
                .breezeFont(.bodyMedium)
                .foregroundStyle(palette.textSecondary)
                .padding(.vertical, 40)
        } else {
            let colCount = adaptiveLayout.useTwoColumnSongOrCardGrid ? 3 : 2
            let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: colCount)
            LazyVGrid(columns: cols, spacing: 12) {
                ForEach(Array(viewModel.albums.enumerated()), id: \.element.id) { idx, album in
                    Button {
                        BreezeHaptics.selection()
                        onOpenAlbum(album.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            GeometryReader { geo in
                                BreezeLibraryArtworkView(
                                    urlString: album.coverUrl,
                                    size: geo.size.width,
                                    cornerRadius: 15,
                                    fallbackSymbol: "opticaldisc",
                                    targetPixelSize: 320
                                )
                            }
                            .aspectRatio(1, contentMode: .fit)

                            Text(album.name)
                                .breezeFont(.titleSmall)
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)

                            Text(album.publishDate.isEmpty ? "\(album.songCount) 首" : "\(album.publishDate) · \(album.songCount) 首")
                                .breezeFont(.labelSmall)
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                        }
                        .padding(10)
                        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        Task { await viewModel.loadMoreAlbumsIfNeeded(currentIndex: idx) }
                    }
                }
            }
            if viewModel.isLoadingMoreAlbums {
                ProgressView("加载更多专辑…")
                    .padding(.vertical, 14)
            }
        }
    }

    private var artistIntroSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("歌手简介")
                .breezeFont(.titleLarge)
                .foregroundStyle(palette.textPrimary)
            let intro = viewModel.artist?.intro.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Text(intro.isEmpty ? "暂无官方歌手百科介绍。" : intro)
                .breezeFont(.bodyMedium)
                .foregroundStyle(palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

// MARK: - Album Detail ViewModel & View

public enum AlbumTrackSortMode: String, CaseIterable, Identifiable, Sendable {
    case trackOrder = "TRACK_ORDER"
    case titleAZ = "TITLE_AZ"
    case durationDesc = "DURATION_DESC"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .trackOrder: return "专辑原序"
        case .titleAZ: return "歌名 A-Z"
        case .durationDesc: return "时长降序"
        }
    }
}

@Observable
@MainActor
public final class AlbumDetailViewModel {
    private static let savedAlbumsDefaultsKey = "breeze_favorite_album_ids_v1"

    @ObservationIgnored public let albumId: String
    @ObservationIgnored public let kugouClient: KugouClient

    public private(set) var album: AlbumDetail?
    public private(set) var songs: [Song] = []
    public private(set) var isLoading: Bool = false
    public private(set) var errorMessage: String?
    public private(set) var isCollected: Bool = false
    public private(set) var commentCount: Int = 0
    public private(set) var toastMessage: String?

    public var searchQuery: String = ""
    public var sortMode: AlbumTrackSortMode = .trackOrder
    public var isIntroExpanded: Bool = false
    public var isSelectionMode: Bool = false
    public var selectedKeys: Set<String> = []

    public init(albumId: String, kugouClient: KugouClient) {
        self.albumId = albumId
        self.kugouClient = kugouClient
        let saved = Set(UserDefaults.standard.stringArray(forKey: Self.savedAlbumsDefaultsKey) ?? [])
        self.isCollected = saved.contains(albumId)
    }

    public var effectiveCoverUrl: String {
        if let c = album?.coverUrl, !c.isEmpty { return c }
        return songs.first(where: { !$0.coverUrl.isEmpty })?.coverUrl ?? ""
    }

    public var filteredSongs: [Song] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: [Song]
        if q.isEmpty {
            base = songs
        } else {
            base = songs.filter {
                $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q)
            }
        }
        switch sortMode {
        case .trackOrder:
            return base
        case .titleAZ:
            return base.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .durationDesc:
            return base.sorted { $0.durationMs > $1.durationMs }
        }
    }

    public var selectedSongs: [Song] {
        filteredSongs.filter { selectedKeys.contains(BreezeLibraryFormatters.selectionKey(for: $0)) }
    }

    public func toggleSelection(for song: Song) {
        let key = BreezeLibraryFormatters.selectionKey(for: song)
        if selectedKeys.contains(key) {
            selectedKeys.remove(key)
        } else {
            selectedKeys.insert(key)
        }
    }

    public func toggleSelectAll() {
        let allKeys = Set(filteredSongs.map { BreezeLibraryFormatters.selectionKey(for: $0) })
        if selectedKeys == allKeys {
            selectedKeys.removeAll()
        } else {
            selectedKeys = allKeys
        }
    }

    public func exitSelectionMode() {
        isSelectionMode = false
        selectedKeys.removeAll()
    }

    public func loadAlbum() async {
        isLoading = true
        errorMessage = nil
        let client = kugouClient
        let id = albumId

        async let detailTask = try? client.searchAndCatalog.fetchAlbumDetail(albumId: id)
        async let songsTask = try? client.searchAndCatalog.fetchAlbumSongsAll(albumId: id)
        async let commentsTask = try? client.comments.fetchResourceComments(
            targetType: .album,
            resourceId: id,
            sort: .hot,
            page: 1,
            pageSize: 1,
            prefetchFloorPreviews: false
        )

        let detail = await detailTask
        let fetchedSongs = await songsTask ?? []
        if let commentRes = await commentsTask {
            commentCount = max(0, commentRes.total)
        }

        let firstSong = fetchedSongs.first
        if var d = detail {
            if d.coverUrl.isEmpty { d.coverUrl = firstSong?.coverUrl ?? "" }
            if d.artist.isEmpty { d.artist = firstSong?.artist ?? "未知歌手" }
            if !fetchedSongs.isEmpty { d.songCount = fetchedSongs.count }
            d.songs = fetchedSongs
            album = d
        } else if let firstSong {
            album = AlbumDetail(
                id: id,
                name: firstSong.album.isEmpty ? "精选专辑" : firstSong.album,
                artist: firstSong.artist,
                artistId: firstSong.artistId,
                coverUrl: firstSong.coverUrl,
                songCount: fetchedSongs.count,
                publishDate: firstSong.publishDate,
                songs: fetchedSongs
            )
        }

        songs = fetchedSongs.map { raw in
            var copy = raw
            if copy.album.isEmpty, let name = album?.name { copy.album = name }
            if copy.albumId.isEmpty { copy.albumId = id }
            if copy.coverUrl.isEmpty { copy.coverUrl = effectiveCoverUrl }
            return copy
        }

        if album == nil && songs.isEmpty {
            errorMessage = "未能加载该专辑详情"
        }
        isLoading = false
    }

    public func toggleCollectAlbum() {
        var saved = Set(UserDefaults.standard.stringArray(forKey: Self.savedAlbumsDefaultsKey) ?? [])
        if isCollected {
            saved.remove(albumId)
            isCollected = false
            toastMessage = "已取消收藏专辑"
        } else {
            saved.insert(albumId)
            isCollected = true
            BreezeHaptics.favoritePop()
            toastMessage = "已收藏专辑《\(album?.name ?? "")》"
        }
        UserDefaults.standard.set(Array(saved), forKey: Self.savedAlbumsDefaultsKey)
    }

    public func clearToast() {
        toastMessage = nil
    }
}

public struct AlbumDetailView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: AlbumDetailViewModel
    public let currentPlayingSong: Song?
    public let isPlaying: Bool
    public let isMusicDownloadEnabled: Bool
    public let onPlaySongs: ([Song], Int) -> Void
    public let onPlayNext: ([Song]) -> Void
    public let onOpenArtist: (String, String) -> Void
    public let onOpenComments: (ResourceCommentTarget) -> Void
    public let onAddToPlaylist: (([Song]) -> Void)?
    public let onShareSong: ((Song) -> Void)?
    public let onDownloadSong: ((Song) -> Void)?

    @State private var actionSheetSong: Song?
    @State private var coverPalette = BreezeDetailCoverPaletteModel()
    @State private var scrollOffsetPt: CGFloat = 0
    @State private var showIntroPopup: Bool = false

    private static let scrollSpaceName = "album_detail_scroll_space"
    private static let dragSelectSpaceName = "album_detail_drag_select_space"

    private var stageAccentColor: Color {
        coverPalette.readableAccent(isDark: palette.isDark)
    }

    private var isTopBarScrolled: Bool {
        scrollOffsetPt > 130
    }

    private var showCollapsedPlayPill: Bool {
        !adaptiveLayout.useTwoPaneDetailLayout
            && !viewModel.isSelectionMode
            && scrollOffsetPt > 220
            && !viewModel.filteredSongs.isEmpty
    }

    public init(
        viewModel: AlbumDetailViewModel,
        currentPlayingSong: Song? = nil,
        isPlaying: Bool = false,
        isMusicDownloadEnabled: Bool = false,
        onPlaySongs: @escaping ([Song], Int) -> Void,
        onPlayNext: @escaping ([Song]) -> Void = { _ in },
        onOpenArtist: @escaping (String, String) -> Void = { _, _ in },
        onOpenComments: @escaping (ResourceCommentTarget) -> Void = { _ in },
        onAddToPlaylist: (([Song]) -> Void)? = nil,
        onShareSong: ((Song) -> Void)? = nil,
        onDownloadSong: ((Song) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.currentPlayingSong = currentPlayingSong
        self.isPlaying = isPlaying
        self.isMusicDownloadEnabled = isMusicDownloadEnabled
        self.onPlaySongs = onPlaySongs
        self.onPlayNext = onPlayNext
        self.onOpenArtist = onOpenArtist
        self.onOpenComments = onOpenComments
        self.onAddToPlaylist = onAddToPlaylist
        self.onShareSong = onShareSong
        self.onDownloadSong = onDownloadSong
    }

    public var body: some View {
        let orderedKeys = viewModel.filteredSongs.map { BreezeLibraryFormatters.selectionKey(for: $0) }
        return BreezeStageBackground {
            ZStack(alignment: .top) {
                BreezeDetailAmbientHeaderWash(
                    dominant: coverPalette.dominant,
                    secondary: coverPalette.secondary,
                    tertiary: coverPalette.tertiary,
                    isDark: palette.isDark,
                    maxHeight: 420
                )

                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        BreezeSeamlessTopBar(
                            isScrolled: isTopBarScrolled && !adaptiveLayout.useTwoPaneDetailLayout,
                            matchStageBackdrop: true,
                            showScrolledDivider: true
                        ) {
                            HStack(spacing: 8) {
                                Button {
                                    BreezeHaptics.lightImpact()
                                    dismiss()
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 19, weight: .semibold))
                                        .foregroundStyle(palette.textPrimary)
                                        .frame(width: 40, height: 42, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.88))
                                .accessibilityLabel(breezeText("返回", "Back", isEnglish: isEnglish))

                                BreezeDetailScrollRevealedMarqueeTitle(
                                    title: viewModel.isSelectionMode
                                        ? breezeText("已选 \(viewModel.selectedKeys.count) 首", "\(viewModel.selectedKeys.count) Selected", isEnglish: isEnglish)
                                        : (viewModel.album?.name ?? breezeText("专辑详情", "Album", isEnglish: isEnglish)),
                                    isVisible: viewModel.isSelectionMode || adaptiveLayout.useTwoPaneDetailLayout || isTopBarScrolled,
                                    color: palette.textPrimary,
                                    fontSize: 18
                                )
                                .frame(maxWidth: .infinity, alignment: .leading)

                                BreezeDetailTopBarCollapsedPlayPill(
                                    isVisible: showCollapsedPlayPill,
                                    accentSRGB: coverPalette.dominantSRGB
                                ) {
                                    let list = viewModel.filteredSongs
                                    guard !list.isEmpty else { return }
                                    onPlaySongs(list, 0)
                                }

                                if !viewModel.songs.isEmpty {
                                    Button {
                                        BreezeHaptics.selection()
                                        withAnimation(BreezeMotion.spatialSheetEnter) {
                                            if viewModel.isSelectionMode {
                                                viewModel.exitSelectionMode()
                                            } else {
                                                viewModel.isSelectionMode = true
                                            }
                                        }
                                    } label: {
                                        if viewModel.isSelectionMode {
                                            Text(breezeText("完成", "Done", isEnglish: isEnglish))
                                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 13)
                                                .padding(.vertical, 6)
                                                .background(stageAccentColor, in: Capsule())
                                        } else {
                                            Image(systemName: "checklist")
                                                .font(.system(size: 17, weight: .semibold))
                                                .foregroundStyle(palette.textPrimary)
                                                .frame(width: 34, height: 34)
                                                .contentShape(Rectangle())
                                        }
                                    }
                                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                                    .accessibilityLabel(viewModel.isSelectionMode ? breezeText("完成多选", "Done Selecting", isEnglish: isEnglish) : breezeText("批量多选", "Select Multiple", isEnglish: isEnglish))
                                }
                            }
                            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                            .padding(.top, 8)
                            .padding(.bottom, 6)
                            .animation(.spring(duration: 0.28, bounce: 0.10), value: showCollapsedPlayPill)
                        }

                        if adaptiveLayout.useTwoPaneDetailLayout {
                            HStack(alignment: .top, spacing: 20) {
                                ScrollView {
                                    albumHeroCard(centered: true)
                                        .padding(.bottom, 100)
                                }
                                .frame(width: 336)

                                ScrollViewReader { proxy in
                                    ScrollView {
                                        LazyVStack(spacing: 10) {
                                            albumSearchBar
                                            if viewModel.isSelectionMode && !viewModel.filteredSongs.isEmpty {
                                                BreezeDragRangeSelectHintBanner(
                                                    accentColor: stageAccentColor,
                                                    selectedCount: viewModel.selectedKeys.count,
                                                    totalCount: viewModel.filteredSongs.count
                                                )
                                            }
                                            albumTrackRows
                                        }
                                        .padding(.bottom, viewModel.isSelectionMode ? 176 : 110)
                                    }
                                    .breezeDragRangeSelectHost(
                                        isSelectionMode: viewModel.isSelectionMode,
                                        orderedKeys: orderedKeys,
                                        selectedKeys: viewModel.selectedKeys,
                                        coordinateSpaceName: Self.dragSelectSpaceName,
                                        scrollProxy: proxy,
                                        onSelectionChanged: { next in
                                            viewModel.selectedKeys = next
                                        }
                                    )
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                            .padding(.top, 4)
                        } else {
                            ScrollViewReader { proxy in
                                ScrollView {
                                    LazyVStack(spacing: 12) {
                                        GeometryReader { geo in
                                            let offset = max(0, -geo.frame(in: .named(Self.scrollSpaceName)).minY)
                                            Color.clear.onChange(of: offset) { _, next in
                                                scrollOffsetPt = next
                                            }
                                        }
                                        .frame(height: 1)

                                        albumHeroCard(centered: true)
                                        albumSearchBar
                                        if viewModel.isSelectionMode && !viewModel.filteredSongs.isEmpty {
                                            BreezeDragRangeSelectHintBanner(
                                                accentColor: stageAccentColor,
                                                selectedCount: viewModel.selectedKeys.count,
                                                totalCount: viewModel.filteredSongs.count
                                            )
                                        }
                                        albumTrackRows
                                    }
                                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                                    .padding(.top, 4)
                                    .padding(.bottom, viewModel.isSelectionMode ? 186 : 120)
                                }
                                .coordinateSpace(name: Self.scrollSpaceName)
                                .breezeDragRangeSelectHost(
                                    isSelectionMode: viewModel.isSelectionMode,
                                    orderedKeys: orderedKeys,
                                    selectedKeys: viewModel.selectedKeys,
                                    coordinateSpaceName: Self.dragSelectSpaceName,
                                    scrollProxy: proxy,
                                    onSelectionChanged: { next in
                                        viewModel.selectedKeys = next
                                    }
                                )
                                .refreshable {
                                    await viewModel.loadAlbum()
                                }
                            }
                        }
                    }

                    if viewModel.isSelectionMode {
                        albumSelectionFloatingDock
                            .padding(.horizontal, 16)
                            .padding(.bottom, currentPlayingSong != nil ? 82 : 14)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }

                BreezeDetailIntroAnchoredOverlay(
                    isPresented: $showIntroPopup,
                    title: viewModel.album?.name ?? "专辑简介",
                    subtitle: [viewModel.album?.artist, viewModel.album?.publishDate].compactMap { ($0?.isEmpty == false) ? $0 : nil }.joined(separator: " · "),
                    introText: viewModel.album?.intro ?? "",
                    accentColor: stageAccentColor
                )
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: viewModel.albumId) {
            if viewModel.songs.isEmpty {
                await viewModel.loadAlbum()
            }
        }
        .task(id: viewModel.effectiveCoverUrl) {
            await coverPalette.loadIfNeeded(
                coverURL: viewModel.effectiveCoverUrl,
                fallbackDominant: palette.brandPrimarySRGB,
                fallbackSecondary: palette.amberAccentSRGB,
                fallbackTertiary: palette.violetAccentSRGB
            )
        }
        .sheet(item: $actionSheetSong) { song in
            SongActionSheet(
                song: song,
                isFavorite: song.isFavorite,
                isMusicDownloadEnabled: isMusicDownloadEnabled,
                onPlayNow: {
                    let list = viewModel.filteredSongs
                    let idx = list.firstIndex(where: { BreezeLibraryFormatters.isSameSong($0, song) }) ?? 0
                    onPlaySongs(list, idx)
                },
                onPlayNext: { onPlayNext([song]) },
                onAddToPlaylist: { onAddToPlaylist?([song]) },
                onOpenArtist: song.artistId.isEmpty ? nil : { onOpenArtist(song.artistId, song.artist) },
                onOpenComments: {
                    onOpenComments(ResourceCommentTarget(
                        type: .song,
                        resourceId: song.mixSongId.isEmpty ? song.hash : song.mixSongId,
                        title: song.title,
                        subtitle: song.artist,
                        coverUrl: song.coverUrl,
                        mixSongId: song.mixSongId,
                        songHash: song.hash
                    ))
                },
                onShareSong: onShareSong.map { cb in { cb(song) } },
                onDownloadSong: isMusicDownloadEnabled ? onDownloadSong.map { cb in { cb(song) } } : nil
            )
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

    private func albumHeroCard(centered: Bool) -> some View {
        let info = viewModel.album
        let totalDur = BreezeDetailStageMath.formatTotalDurationLabel(durationsMs: viewModel.songs.map(\.durationMs))

        return VStack(alignment: .center, spacing: 14) {
            // Signature Transparent Acrylic Jewel Case + Iridescent Optical Disc (1:1 Android AlbumJewelCaseArtwork)
            BreezeAlbumJewelCaseArtwork(
                albumId: viewModel.albumId,
                dominantSRGB: coverPalette.dominantSRGB,
                secondarySRGB: coverPalette.secondarySRGB,
                tertiarySRGB: coverPalette.tertiarySRGB,
                caseSize: adaptiveLayout.useTwoPaneDetailLayout ? 148 : 156,
                discSize: adaptiveLayout.useTwoPaneDetailLayout ? 138 : 146,
                peekDistance: adaptiveLayout.useTwoPaneDetailLayout ? 58 : 64,
                scrollOffsetPt: scrollOffsetPt
            ) {
                if let intro = info?.intro, !intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    withAnimation(.spring(duration: 0.28, bounce: 0.12)) {
                        showIntroPopup = true
                    }
                }
            } coverContent: {
                BreezeLibraryArtworkView(
                    urlString: viewModel.effectiveCoverUrl,
                    size: adaptiveLayout.useTwoPaneDetailLayout ? 148 : 156,
                    cornerRadius: 0,
                    fallbackSymbol: "opticaldisc",
                    targetPixelSize: 480
                )
            }
            .padding(.top, 4)

            VStack(spacing: 6) {
                albumMetaBlock(info: info, centered: true, totalDurationLabel: totalDur)

                if let intro = info?.intro, !intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    BreezeDetailIntroTeaserRow(
                        introText: intro,
                        accentColor: stageAccentColor
                    ) {
                        withAnimation(.spring(duration: 0.28, bounce: 0.12)) {
                            showIntroPopup = true
                        }
                    }
                    .padding(.top, 2)
                }
            }

            // Primary Play All + Shuffle + Collect & Comment Badge Flanks
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    BreezeDetailWidePrimaryPlayButton(
                        label: "播放专辑（\(viewModel.songs.count)）",
                        accentSRGB: coverPalette.dominantSRGB,
                        secondaryAccentSRGB: coverPalette.secondarySRGB,
                        isEnabled: !viewModel.filteredSongs.isEmpty,
                        height: 46
                    ) {
                        let list = viewModel.filteredSongs
                        guard !list.isEmpty else { return }
                        onPlaySongs(list, 0)
                    }

                    BreezeDetailShuffleIconButton(
                        tint: stageAccentColor,
                        size: 46,
                        isEnabled: !viewModel.filteredSongs.isEmpty
                    ) {
                        let list = viewModel.filteredSongs.shuffled()
                        guard !list.isEmpty else { return }
                        onPlaySongs(list, 0)
                    }
                }
                .frame(maxWidth: 320)

                HStack(spacing: 12) {
                    BreezeDetailSoftFlankPillButton(
                        icon: viewModel.isCollected ? "heart.fill" : "heart",
                        label: viewModel.isCollected ? "已收藏" : "收藏专辑",
                        tint: viewModel.isCollected ? palette.coralAccent : stageAccentColor,
                        isActive: viewModel.isCollected
                    ) {
                        viewModel.toggleCollectAlbum()
                    }

                    BreezeDetailSoftFlankPillButton(
                        icon: "bubble.left.and.bubble.right.fill",
                        label: "专辑评论",
                        badgeCount: viewModel.commentCount,
                        tint: stageAccentColor
                    ) {
                        onOpenComments(ResourceCommentTarget(
                            type: .album,
                            resourceId: viewModel.albumId,
                            title: info?.name ?? "专辑评论",
                            subtitle: info?.artist ?? "",
                            coverUrl: viewModel.effectiveCoverUrl
                        ))
                    }
                }
            }

            if !adaptiveLayout.useTwoPaneDetailLayout {
                Rectangle()
                    .fill(palette.divider.opacity(0.45))
                    .frame(height: 0.5)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(adaptiveLayout.useTwoPaneDetailLayout ? 18 : 2)
        .background {
            if adaptiveLayout.useTwoPaneDetailLayout {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(palette.cardSurface)
            }
        }
    }

    @ViewBuilder
    private func albumMetaBlock(info: AlbumDetail?, centered: Bool, totalDurationLabel: String = "") -> some View {
        Text(info?.name ?? "精选专辑")
            .font(.system(size: 21, weight: .heavy, design: .rounded))
            .foregroundStyle(palette.textPrimary)
            .multilineTextAlignment(centered ? .center : .leading)
            .lineLimit(2)

        if let artist = info?.artist, !artist.isEmpty {
            Button {
                if let aid = info?.artistId, !aid.isEmpty {
                    onOpenArtist(aid, artist)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(artist)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(stageAccentColor)
                    if let aid = info?.artistId, !aid.isEmpty {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(stageAccentColor.opacity(0.72))
                    }
                }
            }
            .buttonStyle(.plain)
        }

        let publishBits = [
            info?.publishDate.isEmpty == false ? info!.publishDate : nil,
            info?.company.isEmpty == false ? info!.company : nil,
            info?.language.isEmpty == false ? info!.language : nil,
            totalDurationLabel.isEmpty ? nil : totalDurationLabel
        ].compactMap { $0 }
        if !publishBits.isEmpty {
            Text(publishBits.joined(separator: " · "))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(centered ? .center : .leading)
                .lineLimit(2)
        }
    }

    private var albumSearchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.textTertiary)
                TextField("筛选专辑内曲目", text: $viewModel.searchQuery)
                    .breezeFont(.bodySmall)
                if !viewModel.searchQuery.isEmpty {
                    Button { viewModel.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Menu {
                ForEach(AlbumTrackSortMode.allCases) { mode in
                    Button {
                        BreezeHaptics.selection()
                        viewModel.sortMode = mode
                    } label: {
                        if viewModel.sortMode == mode {
                            Label(mode.label, systemImage: "checkmark")
                        } else {
                            Text(mode.label)
                        }
                    }
                }
            } label: {
                Label(viewModel.sortMode.label, systemImage: "arrow.up.arrow.down")
                    .breezeFont(.labelMedium)
                    .foregroundStyle(viewModel.sortMode == .trackOrder ? palette.textPrimary : palette.brandPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(
                        viewModel.sortMode == .trackOrder
                            ? palette.elevatedCardSurface
                            : palette.brandPrimary.opacity(palette.isDark ? 0.16 : 0.11),
                        in: Capsule()
                    )
            }
            .accessibilityLabel("专辑曲目排序")
        }
    }

    private var albumSelectionFloatingDock: some View {
        let count = viewModel.selectedSongs.count
        return BreezeFrostedSurface(variant: .floatingCapsule, cornerRadius: 24) {
            HStack(spacing: 8) {
                albumDockButton(icon: "checkmark.circle", label: "全选") {
                    viewModel.toggleSelectAll()
                }
                albumDockButton(icon: "text.insert", label: "下一首", enabled: count > 0) {
                    onPlayNext(viewModel.selectedSongs)
                    viewModel.exitSelectionMode()
                }
                if let onAddToPlaylist {
                    albumDockButton(icon: "text.badge.plus", label: "加歌单", enabled: count > 0) {
                        onAddToPlaylist(viewModel.selectedSongs)
                        viewModel.exitSelectionMode()
                    }
                }
                if isMusicDownloadEnabled, let onDownloadSong {
                    albumDockButton(icon: "arrow.down.circle", label: "下载", tint: palette.mintAccent, enabled: count > 0) {
                        for s in viewModel.selectedSongs {
                            onDownloadSong(s)
                        }
                        viewModel.exitSelectionMode()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private func albumDockButton(
        icon: String,
        label: String,
        tint: Color? = nil,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                Text(label)
                    .breezeFont(.labelSmall)
            }
            .foregroundStyle(enabled ? (tint ?? palette.textPrimary) : palette.textTertiary)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    @ViewBuilder
    private var albumTrackRows: some View {
        if viewModel.isLoading && viewModel.songs.isEmpty {
            ProgressView("正在分页加载专辑全部曲目…")
                .padding(.vertical, 40)
        } else if let err = viewModel.errorMessage, viewModel.songs.isEmpty {
            VStack(spacing: 10) {
                Text(err)
                    .breezeFont(.bodyMedium)
                    .foregroundStyle(palette.textSecondary)
                Button("重试") { Task { await viewModel.loadAlbum() } }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 40)
        } else {
            let list = viewModel.filteredSongs
            ForEach(Array(list.enumerated()), id: \.element.id) { idx, song in
                let selKey = BreezeLibraryFormatters.selectionKey(for: song)
                BreezeSongItemRow(
                    song: song,
                    indexNumber: idx + 1,
                    isCurrentPlaying: BreezeLibraryFormatters.isSameSong(song, currentPlayingSong),
                    isPlaying: isPlaying,
                    isSelectionMode: viewModel.isSelectionMode,
                    isSelected: viewModel.selectedKeys.contains(selKey),
                    onTap: {
                        if viewModel.isSelectionMode {
                            viewModel.toggleSelection(for: song)
                        } else {
                            onPlaySongs(list, idx)
                        }
                    },
                    onMoreTap: { actionSheetSong = song }
                )
                .breezeDragRangeSelectRow(
                    key: selKey,
                    index: idx,
                    coordinateSpaceName: Self.dragSelectSpaceName,
                    enabled: viewModel.isSelectionMode
                )
                .contextMenu {
                    if !viewModel.isSelectionMode {
                        Button("立即播放", systemImage: "play.fill") {
                            onPlaySongs(list, idx)
                        }
                        Button("下一首播放", systemImage: "text.insert") {
                            onPlayNext([song])
                        }
                        if let onAddToPlaylist {
                            Button("添加到歌单", systemImage: "text.badge.plus") {
                                onAddToPlaylist([song])
                            }
                        }
                        if !song.artistId.isEmpty {
                            Button("查看歌手", systemImage: "person.wave.2") {
                                onOpenArtist(song.artistId, song.artist)
                            }
                        }
                        if let onShareSong {
                            Button("分享", systemImage: "square.and.arrow.up") {
                                onShareSong(song)
                            }
                        }
                    }
                }
            }
        }
    }
}
