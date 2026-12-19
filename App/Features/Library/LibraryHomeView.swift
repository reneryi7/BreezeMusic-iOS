import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import CoreGraphics
import Foundation
import Observation
import SwiftUI

// MARK: - Library Home Segment (4 Open Asset Tabs Aligned with Android LibraryScreen)

public enum LibraryPlaylistSegment: String, CaseIterable, Identifiable, Sendable {
    case created = "CREATED"
    case favorites = "FAVORITES"
    case followedArtists = "FOLLOWED_ARTISTS"
    case purchased = "PURCHASED"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .created: return "自建"
        case .favorites: return "收藏"
        case .followedArtists: return "关注"
        case .purchased: return "已购"
        }
    }

    public func localizedLabel(isEnglish: Bool) -> String {
        guard isEnglish else { return label }
        switch self {
        case .created: return "Created"
        case .favorites: return "Saved"
        case .followedArtists: return "Artists"
        case .purchased: return "Purchased"
        }
    }
}

// MARK: - LibraryHomeViewModel

@Observable
@MainActor
public final class LibraryHomeViewModel {
    @ObservationIgnored public let kugouClient: KugouClient
    @ObservationIgnored public let localMusicService: LocalMusicLibraryService
    @ObservationIgnored public let downloadService: MusicDownloadService?
    @ObservationIgnored public let localPlaylistStore: BreezeLocalPlaylistStore
    @ObservationIgnored public let localStatsStore: BreezeLocalListenStatsStore

    public private(set) var accountState: AccountState = AccountState()
    public private(set) var vipStatus: VipStatus = VipStatus()
    public private(set) var gradeInfo: ListeningGradeInfo?
    public private(set) var cloudPlaylists: [Playlist] = []
    public private(set) var followedArtists: [FollowedArtist] = []
    public private(set) var purchasedSongs: [PurchasedSongItem] = []
    public private(set) var purchasedAlbums: [PurchasedAlbumItem] = []
    public private(set) var recentHistoryCount: Int = 0
    public private(set) var followedArtistsCount: Int = 0
    public private(set) var purchasedCount: Int = 0
    public private(set) var localSummary: LocalLibrarySummary = LocalLibrarySummary()
    public private(set) var cloudDiskTotalCount: Int = 0
    public private(set) var downloadBadge: DownloadShortcutBadgeState = DownloadShortcutBadgeState()

    public private(set) var isLoading: Bool = false
    public private(set) var isSyncingGrade: Bool = false
    public private(set) var isLoadingFollowedArtists: Bool = false
    public private(set) var isLoadingPurchasedAssets: Bool = false
    public private(set) var isUITestPreviewSeeded: Bool = false
    public private(set) var toastMessage: String?

    public var selectedSegment: LibraryPlaylistSegment = .created
    public var isGridView: Bool = false

    private var previewListenPlayCount: Int = 0

    @ObservationIgnored nonisolated(unsafe) private var accountObserverTask: Task<Void, Never>?

    public init(
        kugouClient: KugouClient,
        localMusicService: LocalMusicLibraryService,
        downloadService: MusicDownloadService? = nil,
        localPlaylistStore: BreezeLocalPlaylistStore? = nil,
        localStatsStore: BreezeLocalListenStatsStore? = nil
    ) {
        self.kugouClient = kugouClient
        self.localMusicService = localMusicService
        self.downloadService = downloadService
        self.localPlaylistStore = localPlaylistStore ?? .shared
        self.localStatsStore = localStatsStore ?? .shared
    }

    deinit {
        accountObserverTask?.cancel()
    }

    public var isLoggedIn: Bool {
        accountState.auth == .ready && accountState.currentId != nil
    }

    public var likedPlaylist: Playlist? {
        cloudPlaylists.first(where: \.isLiked).map(applyingCoverOverride)
    }

    public var createdCloudPlaylists: [Playlist] {
        cloudPlaylists
            .filter { $0.isCreatedByMe && !$0.isLiked && !$0.isDefaultCollect }
            .map(applyingCoverOverride)
    }

    public var favoritedCloudPlaylists: [Playlist] {
        cloudPlaylists
            .filter { $0.isFavorite && !$0.isDefaultCollect }
            .map(applyingCoverOverride)
    }

    public var pureLocalPlaylists: [Playlist] {
        localPlaylistStore.pureLocalPlaylists
    }

    /// Seamlessly merges user-created cloud playlists with zero-cloud-sync pure-local playlists
    /// inside the "自建 / Created" asset tab.
    public var allCreatedPlaylists: [Playlist] {
        createdCloudPlaylists + pureLocalPlaylists
    }

    public var allManageablePlaylists: [Playlist] {
        var result: [Playlist] = []
        if let liked = likedPlaylist { result.append(liked) }
        result.append(contentsOf: createdCloudPlaylists)
        result.append(contentsOf: pureLocalPlaylists)
        return result
    }

    public var displayListenPlayCount: Int {
        max(localStatsStore.totalPlayCount, previewListenPlayCount)
    }

    public func startObserving() {
        guard accountObserverTask == nil else { return }
        accountObserverTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.kugouClient.sessionManager.observeAccountState()
            for await state in stream {
                if Task.isCancelled { break }
                if self.isUITestPreviewSeeded { continue }
                let previousId = self.accountState.currentId
                let previousAuth = self.accountState.auth
                self.accountState = state
                if previousId != state.currentId || previousAuth != state.auth {
                    await self.refreshAll()
                }
            }
        }
    }

    public func refreshAll() async {
        if isUITestPreviewSeeded {
            if let downloadService {
                downloadBadge = await downloadService.currentSnapshot().badge
            }
            return
        }

        isLoading = true
        defer { isLoading = false }

        let localSnap = await localMusicService.currentSnapshot()
        localSummary = localSnap.summary
        if let downloadService {
            downloadBadge = await downloadService.currentSnapshot().badge
        }

        let currentAcc = await kugouClient.sessionManager.currentAccountState()
        accountState = currentAcc

        guard currentAcc.auth == .ready else {
            cloudPlaylists = []
            followedArtists = []
            purchasedSongs = []
            purchasedAlbums = []
            vipStatus = VipStatus()
            gradeInfo = nil
            cloudDiskTotalCount = 0
            followedArtistsCount = 0
            purchasedCount = 0
            recentHistoryCount = 0
            return
        }

        let client = kugouClient
        async let playlistsTask = try? client.playlistsAndAssets.fetchUserPlaylists()
        async let vipTask = try? client.accountAndVip.fetchVipStatus()
        async let gradeTask = try? client.accountAndVip.fetchUserGradeInfo()
        async let historyTask = try? client.playlistsAndAssets.fetchLatestListenSongs(pageSize: 50)
        async let followsTask = try? client.playlistsAndAssets.fetchFollowedArtists(page: 1, pageSize: 50)
        async let boughtSongsTask = try? client.playlistsAndAssets.fetchUserPurchasedSongs(page: 1, pageSize: 50)
        async let boughtAlbumsTask = try? client.playlistsAndAssets.fetchUserPurchasedAlbums(page: 1, pageSize: 30)
        async let cloudTask = try? client.cloudDisk.fetchUserCloudDisk(page: 1, pageSize: 20, enrichMetadata: false)

        if let fetchedPlaylists = await playlistsTask {
            cloudPlaylists = fetchedPlaylists
        }
        if let fetchedVip = await vipTask {
            vipStatus = fetchedVip
        }
        if let fetchedGrade = await gradeTask {
            gradeInfo = fetchedGrade
        }
        if let history = await historyTask {
            recentHistoryCount = history.count
        }
        if let follows = await followsTask {
            followedArtists = follows
            followedArtistsCount = follows.count
        }
        if let bSongs = await boughtSongsTask {
            purchasedSongs = bSongs
        }
        if let bAlbums = await boughtAlbumsTask {
            purchasedAlbums = bAlbums
        }
        purchasedCount = purchasedSongs.count + purchasedAlbums.count
        if let cloud = await cloudTask {
            cloudDiskTotalCount = cloud.totalCount
        }
    }

    public func refreshFollowedArtists() async {
        guard !isUITestPreviewSeeded else { return }
        guard isLoggedIn, !isLoadingFollowedArtists else { return }
        isLoadingFollowedArtists = true
        defer { isLoadingFollowedArtists = false }

        if let follows = try? await kugouClient.playlistsAndAssets.fetchFollowedArtists(page: 1, pageSize: 50) {
            followedArtists = follows
            followedArtistsCount = follows.count
        }
    }

    public func refreshPurchasedAssets() async {
        guard !isUITestPreviewSeeded else { return }
        guard isLoggedIn, !isLoadingPurchasedAssets else { return }
        isLoadingPurchasedAssets = true
        defer { isLoadingPurchasedAssets = false }

        let client = kugouClient
        async let boughtSongsTask = try? client.playlistsAndAssets.fetchUserPurchasedSongs(page: 1, pageSize: 50)
        async let boughtAlbumsTask = try? client.playlistsAndAssets.fetchUserPurchasedAlbums(page: 1, pageSize: 30)

        if let bSongs = await boughtSongsTask {
            purchasedSongs = bSongs
        }
        if let bAlbums = await boughtAlbumsTask {
            purchasedAlbums = bAlbums
        }
        purchasedCount = purchasedSongs.count + purchasedAlbums.count
    }

    /// Injects deterministic offline preview data under `-BreezeUITestMode` so automated visual
    /// verification captures complete 2×2 tiles, VIP banner, Focus Pod, 4 open asset tabs, and
    /// borderless playlist rows without requiring a third-party account login.
    public func seedUITestPreviewData(coverURLs: [String]) {
        isUITestPreviewSeeded = true

        let cover: (Int) -> String = { idx in
            guard !coverURLs.isEmpty else { return "" }
            return coverURLs[idx % coverURLs.count]
        }

        cloudPlaylists = [
            Playlist(
                id: "like",
                title: "我喜欢的音乐",
                coverUrl: cover(0),
                trackCount: 128,
                description: "云端同步的心动旋律",
                isCreatedByMe: true,
                isFavorite: false,
                isLiked: true
            ),
            Playlist(
                id: "demo_created_1",
                title: "深夜无损心流 · Hi-Res",
                coverUrl: cover(0),
                trackCount: 42,
                description: "深夜独处与编码时的无损氛围精选",
                isCreatedByMe: true
            ),
            Playlist(
                id: "demo_created_2",
                title: "微风海岸线 · City Pop",
                coverUrl: cover(1),
                trackCount: 36,
                description: "微风拂面的复古都会与日落旋律",
                isCreatedByMe: true
            ),
            Playlist(
                id: "demo_created_3",
                title: "雨夜爵士与胶片感",
                coverUrl: cover(2),
                trackCount: 28,
                description: "温润的爵士钢琴与独立人声",
                isCreatedByMe: true
            ),
            Playlist(
                id: "demo_created_4",
                title: "清晨唤醒 · 原声民谣",
                coverUrl: cover(3),
                trackCount: 24,
                description: "轻快清透的木吉他与晨间暖阳",
                isCreatedByMe: true
            ),
            Playlist(
                id: "demo_fav_1",
                title: "2026 年度华语金曲精选",
                coverUrl: cover(1),
                trackCount: 50,
                creatorName: "微风编辑部",
                isCreatedByMe: false,
                isFavorite: true
            ),
            Playlist(
                id: "demo_fav_2",
                title: "母带试音 · 空间声场参考",
                coverUrl: cover(2),
                trackCount: 19,
                creatorName: "声学实验室",
                isCreatedByMe: false,
                isFavorite: true
            )
        ]

        followedArtists = [
            FollowedArtist(
                id: "demo_artist_1",
                name: "陈奕迅",
                avatarUrl: cover(0),
                songCount: 320,
                fansCount: 2_850_000
            ),
            FollowedArtist(
                id: "demo_artist_2",
                name: "林俊杰",
                avatarUrl: cover(1),
                songCount: 268,
                fansCount: 3_120_000
            ),
            FollowedArtist(
                id: "demo_artist_3",
                name: "落日飞车",
                avatarUrl: cover(2),
                songCount: 74,
                fansCount: 680_000
            )
        ]
        followedArtistsCount = followedArtists.count

        purchasedAlbums = [
            PurchasedAlbumItem(
                albumId: "demo_album_1",
                albumName: "微风原声集 · 母带典藏版",
                singerName: "Breeze Ensemble",
                coverUrl: cover(3),
                songCount: 12
            )
        ]
        purchasedSongs = [
            PurchasedSongItem(
                songId: "demo_bought_song_1",
                songName: "晴海微风 (Hi-Res)",
                singerName: "微风乐团",
                song: Song(
                    id: "demo_bought_song_1",
                    hash: "demo_bought_hash_1",
                    title: "晴海微风 (Hi-Res)",
                    artist: "微风乐团",
                    album: "微风原声集",
                    coverUrl: cover(0),
                    durationMs: 248_000,
                    isLossless: true,
                    quality: "high",
                    isHiRes: true
                )
            )
        ]
        purchasedCount = purchasedAlbums.count + purchasedSongs.count

        recentHistoryCount = 38
        localSummary = LocalLibrarySummary(
            totalCount: 24,
            hiResCount: 8,
            losslessCount: 12,
            lossyCount: 4,
            totalBytes: 860_000_000,
            folderCount: 2,
            lyricFolderCount: 1
        )
        cloudDiskTotalCount = 16
        previewListenPlayCount = 264
        gradeInfo = ListeningGradeInfo(
            level: 7,
            score: 18_455,
            totalListenMinutes: 18_455,
            todayListenMinutes: 46,
            totalListenSeconds: 18_455 * 60
        )
        selectedSegment = .created
        isGridView = false
    }

    public func syncGradeNow(isEnglish: Bool = false) async {
        guard !isSyncingGrade else { return }
        guard isLoggedIn else {
            toastMessage = breezeText("请先登录酷狗账号同步听歌等级", "Sign in to sync listening grade", isEnglish: isEnglish)
            return
        }
        isSyncingGrade = true
        defer { isSyncingGrade = false }
        do {
            let info = try await kugouClient.accountAndVip.fetchUserGradeInfo()
            gradeInfo = info
            toastMessage = breezeText(
                "已同步双通道听歌等级 Lv.\(info.level)",
                "Synced listening level Lv.\(info.level)",
                isEnglish: isEnglish
            )
        } catch {
            toastMessage = error.localizedDescription
        }
    }

    public func createPlaylist(title: String, description: String, scope: PlaylistCreationScope) async -> Bool {
        switch scope {
        case .pureLocal:
            _ = localPlaylistStore.createPureLocalPlaylist(title: title, description: description)
            selectedSegment = .created
            toastMessage = "已创建纯本地零同步歌单「\(title)」"
            return true
        case .cloud:
            guard isLoggedIn else {
                toastMessage = "请先登录酷狗账号或改选纯本地歌单"
                return false
            }
            do {
                let listId = try await kugouClient.playlistsAndAssets.createPlaylist(name: title, isPrivate: false)
                if listId > 0 && !description.isEmpty {
                    _ = try? await kugouClient.playlistsAndAssets.renamePlaylist(
                        listId: listId,
                        newName: title,
                        description: description
                    )
                }
                if let latest = try? await kugouClient.playlistsAndAssets.fetchUserPlaylists() {
                    cloudPlaylists = latest
                }
                selectedSegment = .created
                toastMessage = "已创建云端歌单「\(title)」"
                return true
            } catch {
                toastMessage = error.localizedDescription
                return false
            }
        }
    }

    public func editPlaylist(_ playlist: Playlist, title: String, description: String) async -> Bool {
        if playlist.isPureLocalPlaylist {
            localPlaylistStore.updatePureLocalPlaylist(id: playlist.id, title: title, description: description)
            toastMessage = "已更新本地歌单信息"
            return true
        }
        let lid = playlist.resolveEffectiveListId()
        guard lid > 0 else { return false }
        do {
            let ok = try await kugouClient.playlistsAndAssets.renamePlaylist(
                listId: lid,
                newName: title,
                description: description
            )
            if ok, let latest = try? await kugouClient.playlistsAndAssets.fetchUserPlaylists() {
                cloudPlaylists = latest
            }
            toastMessage = ok ? "已保存歌单修改" : "保存失败"
            return ok
        } catch {
            toastMessage = error.localizedDescription
            return false
        }
    }

    public func deletePlaylist(_ playlist: Playlist) async {
        if playlist.isPureLocalPlaylist {
            localPlaylistStore.deletePureLocalPlaylist(id: playlist.id)
            toastMessage = "已删除纯本地歌单「\(playlist.title)」"
            return
        }
        let lid = playlist.resolveEffectiveListId()
        guard lid > 0 else { return }
        do {
            let ok = try await kugouClient.playlistsAndAssets.deletePlaylist(listId: lid)
            if ok {
                cloudPlaylists.removeAll { $0.isSamePlaylist(as: playlist) }
                toastMessage = "已删除歌单「\(playlist.title)」"
            }
        } catch {
            toastMessage = error.localizedDescription
        }
    }

    public func markDownloadQueueViewed() {
        guard let downloadService else { return }
        Task {
            await downloadService.markSessionCompletionSeen()
            downloadBadge = await downloadService.currentSnapshot().badge
        }
    }

    public func clearToast() {
        toastMessage = nil
    }

    private func applyingCoverOverride(_ playlist: Playlist) -> Playlist {
        var copy = playlist
        let uid = accountState.currentId ?? ""
        if let overrideUrl = localPlaylistStore.resolveOverrideCoverURL(for: playlist, userId: uid) {
            copy.coverUrl = overrideUrl
            copy.hasCustomCover = true
        }
        let attachedCount = localPlaylistStore.attachedLocalTracks(for: playlist).count
        if !playlist.isPureLocalPlaylist && attachedCount > 0 {
            copy.trackCount += attachedCount
        }
        return copy
    }
}

// MARK: - Anchor Preference Key for Borderless Asset Popup Menu

private struct LibraryAssetMenuAnchorPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

// MARK: - LibraryHomeView (1:1 Android LibraryScreen Visual Parity)

/// 「我的」主页（自动适配 iPhone 单列与 iPad `dualPaneHome` 右栏）。
public struct LibraryHomeView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeBottomContentInset) private var bottomContentInset
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    @Bindable public var viewModel: LibraryHomeViewModel
    public let isMusicDownloadEnabled: Bool
    public let focusPodState: FocusPodState
    public let onOpenLogin: () -> Void
    public let onOpenAccountManagement: () -> Void
    public let onOpenVipCenter: () -> Void
    public let onOpenLocalAndCloud: () -> Void
    public let onOpenListenRank: () -> Void
    public let onOpenRecentPlays: () -> Void
    public let onOpenUserAssetsHub: () -> Void
    public let onOpenPlaylist: (Playlist) -> Void
    public let onOpenSearch: (() -> Void)?
    public let onOpenSettings: (() -> Void)?
    public let onOpenDownloadQueue: (() -> Void)?
    public let onOpenFocusPod: (() -> Void)?
    public let onOpenArtist: ((_ artistId: String, _ artistName: String) -> Void)?
    public let onOpenAlbum: ((_ albumId: String, _ albumName: String) -> Void)?
    public let onPlaySongs: ((_ song: Song, _ queue: [Song]) -> Void)?

    @State private var showCreateSheet = false
    @State private var editingPlaylist: Playlist?
    @State private var deletingPlaylist: Playlist?
    @State private var showAssetToolsMenu = false
    @State private var assetMenuAnchorBottomY: CGFloat = 0
    @State private var gradeSyncSpinTrigger: Int = 0
    @State private var assetRefreshSpinTrigger: Int = 0
    @State private var emptyFollowSyncSpinTrigger: Int = 0

    public init(
        viewModel: LibraryHomeViewModel,
        isMusicDownloadEnabled: Bool = false,
        focusPodState: FocusPodState = FocusPodState(),
        onOpenLogin: @escaping () -> Void,
        onOpenAccountManagement: @escaping () -> Void,
        onOpenVipCenter: @escaping () -> Void,
        onOpenLocalAndCloud: @escaping () -> Void,
        onOpenListenRank: @escaping () -> Void,
        onOpenRecentPlays: @escaping () -> Void,
        onOpenUserAssetsHub: @escaping () -> Void,
        onOpenPlaylist: @escaping (Playlist) -> Void,
        onOpenSearch: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onOpenDownloadQueue: (() -> Void)? = nil,
        onOpenFocusPod: (() -> Void)? = nil,
        onOpenArtist: ((_ artistId: String, _ artistName: String) -> Void)? = nil,
        onOpenAlbum: ((_ albumId: String, _ albumName: String) -> Void)? = nil,
        onPlaySongs: ((_ song: Song, _ queue: [Song]) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.isMusicDownloadEnabled = isMusicDownloadEnabled
        self.focusPodState = focusPodState
        self.onOpenLogin = onOpenLogin
        self.onOpenAccountManagement = onOpenAccountManagement
        self.onOpenVipCenter = onOpenVipCenter
        self.onOpenLocalAndCloud = onOpenLocalAndCloud
        self.onOpenListenRank = onOpenListenRank
        self.onOpenRecentPlays = onOpenRecentPlays
        self.onOpenUserAssetsHub = onOpenUserAssetsHub
        self.onOpenPlaylist = onOpenPlaylist
        self.onOpenSearch = onOpenSearch
        self.onOpenSettings = onOpenSettings
        self.onOpenDownloadQueue = onOpenDownloadQueue
        self.onOpenFocusPod = onOpenFocusPod
        self.onOpenArtist = onOpenArtist
        self.onOpenAlbum = onOpenAlbum
        self.onPlaySongs = onPlaySongs
    }

    /// Delegating overload accepting `focusPodState` after `onOpenDownloadQueue` (compatible with
    /// `BreezeRootShellView`'s argument order). `focusPodState` has no default value here so calls
    /// omitting it always resolve unambiguously to the primary `init`.
    public init(
        viewModel: LibraryHomeViewModel,
        isMusicDownloadEnabled: Bool = false,
        onOpenLogin: @escaping () -> Void,
        onOpenAccountManagement: @escaping () -> Void,
        onOpenVipCenter: @escaping () -> Void,
        onOpenLocalAndCloud: @escaping () -> Void,
        onOpenListenRank: @escaping () -> Void,
        onOpenRecentPlays: @escaping () -> Void,
        onOpenUserAssetsHub: @escaping () -> Void,
        onOpenPlaylist: @escaping (Playlist) -> Void,
        onOpenSearch: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onOpenDownloadQueue: (() -> Void)? = nil,
        focusPodState: FocusPodState,
        onOpenFocusPod: (() -> Void)? = nil,
        onOpenArtist: ((_ artistId: String, _ artistName: String) -> Void)? = nil,
        onOpenAlbum: ((_ albumId: String, _ albumName: String) -> Void)? = nil,
        onPlaySongs: ((_ song: Song, _ queue: [Song]) -> Void)? = nil
    ) {
        self.init(
            viewModel: viewModel,
            isMusicDownloadEnabled: isMusicDownloadEnabled,
            focusPodState: focusPodState,
            onOpenLogin: onOpenLogin,
            onOpenAccountManagement: onOpenAccountManagement,
            onOpenVipCenter: onOpenVipCenter,
            onOpenLocalAndCloud: onOpenLocalAndCloud,
            onOpenListenRank: onOpenListenRank,
            onOpenRecentPlays: onOpenRecentPlays,
            onOpenUserAssetsHub: onOpenUserAssetsHub,
            onOpenPlaylist: onOpenPlaylist,
            onOpenSearch: onOpenSearch,
            onOpenSettings: onOpenSettings,
            onOpenDownloadQueue: onOpenDownloadQueue,
            onOpenFocusPod: onOpenFocusPod,
            onOpenArtist: onOpenArtist,
            onOpenAlbum: onOpenAlbum,
            onPlaySongs: onPlaySongs
        )
    }

    private var showDownloadQueueBadge: Bool {
        isMusicDownloadEnabled
            && onOpenDownloadQueue != nil
            && (viewModel.downloadBadge.activeCount > 0 || viewModel.downloadBadge.hasUnseenSessionCompletion)
    }

    private var isDualPaneRightColumn: Bool {
        adaptiveLayout.navigationMode == .dualPaneHome
    }

    private var horizontalContentPadding: CGFloat {
        isDualPaneRightColumn ? 16 : adaptiveLayout.horizontalContentPadding
    }

    private var resolvedAssetPopupTopInset: CGFloat {
        let maxTop = max(140, adaptiveLayout.windowSize.height - 220)
        guard assetMenuAnchorBottomY > 0 else { return min(360, maxTop) }
        return min(max(assetMenuAnchorBottomY + 4, 68), maxTop)
    }

    public var body: some View {
        BreezeStageBackground {
            ScrollView {
                VStack(spacing: 14) {
                    topHeaderBar
                    accountAndGradeCard
                    vipStatusBannerCard
                    VStack(spacing: 10) {
                        quickShortcutsGrid
                        focusPodBannerCard
                    }
                    VStack(spacing: 6) {
                        playlistSectionHeader
                        playlistCollectionBody
                    }
                }
                .padding(
                    .leading,
                    horizontalContentPadding
                        + ((adaptiveLayout.isLargeScreenDevice && !isDualPaneRightColumn)
                            ? (isEnglish ? 78 : 66)
                            : 0)
                )
                .padding(.trailing, horizontalContentPadding)
                .padding(.top, 6)
                .padding(.bottom, bottomContentInset + 12)
                .frame(maxWidth: isDualPaneRightColumn ? .infinity : (adaptiveLayout.singleColumnMaxWidth ?? .infinity))
                .frame(maxWidth: .infinity)
            }
            .breezeSoftBottomScrollEdge()
            .refreshable {
                await viewModel.refreshAll()
            }
        }
        .coordinateSpace(name: "breeze.library.stage")
        .onPreferenceChange(LibraryAssetMenuAnchorPreferenceKey.self) { bottomY in
            if bottomY > 0 && abs(bottomY - assetMenuAnchorBottomY) > 1.0 {
                assetMenuAnchorBottomY = bottomY
            }
        }
        .breezeAnchoredPopupOverlay(
            isPresented: $showAssetToolsMenu,
            width: isEnglish ? 228 : 206,
            cornerRadius: 18,
            anchor: .topTrailing,
            alignment: .topTrailing,
            edgeInsets: EdgeInsets(
                top: resolvedAssetPopupTopInset,
                leading: 16,
                bottom: 16,
                trailing: horizontalContentPadding
            )
        ) { dismissPopup in
            VStack(spacing: 2) {
                BreezePopupMenuItemRow(
                    title: viewModel.isGridView
                        ? breezeText("切换为列表视图", "List View", isEnglish: isEnglish)
                        : breezeText("切换为网格视图", "Grid View", isEnglish: isEnglish),
                    systemImage: viewModel.isGridView ? "list.bullet" : "square.grid.2x2"
                ) {
                    dismissPopup()
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
                        viewModel.isGridView.toggle()
                    }
                }

                if viewModel.selectedSegment == .created {
                    BreezePopupMenuItemRow(
                        title: breezeText("已购与关注 / 黑名单中心", "Assets & Blacklist Hub", isEnglish: isEnglish),
                        systemImage: "star.square.on.square"
                    ) {
                        dismissPopup()
                        BreezeHaptics.selection()
                        onOpenUserAssetsHub()
                    }
                }
            }
        }
        .task {
            viewModel.startObserving()
            await viewModel.refreshAll()
        }
        .sheet(isPresented: $showCreateSheet) {
            CreateOrEditPlaylistSheet(
                canCreateCloudPlaylist: viewModel.isLoggedIn,
                defaultScope: viewModel.isLoggedIn ? .cloud : .pureLocal
            ) { title, desc, scope in
                await viewModel.createPlaylist(title: title, description: desc, scope: scope)
            }
        }
        .sheet(item: $editingPlaylist) { pl in
            CreateOrEditPlaylistSheet(
                editingPlaylist: pl,
                canCreateCloudPlaylist: !pl.isPureLocalPlaylist
            ) { title, desc, _ in
                await viewModel.editPlaylist(pl, title: title, description: desc)
            }
        }
        .confirmationDialog(
            breezeText("确认删除歌单？", "Delete Playlist?", isEnglish: isEnglish),
            isPresented: Binding(
                get: { deletingPlaylist != nil },
                set: { if !$0 { deletingPlaylist = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = deletingPlaylist {
                Button(
                    breezeText("删除「\(target.title)」", "Delete \"\(target.title)\"", isEnglish: isEnglish),
                    role: .destructive
                ) {
                    let pl = target
                    deletingPlaylist = nil
                    Task { await viewModel.deletePlaylist(pl) }
                }
            }
            Button(breezeText("取消", "Cancel", isEnglish: isEnglish), role: .cancel) {
                deletingPlaylist = nil
            }
        } message: {
            Text(
                deletingPlaylist?.isPureLocalPlaylist == true
                    ? breezeText(
                        "仅删除本机歌单列表，不会删除设备上的音频文件。",
                        "Removes the local playlist only; audio files on device remain intact.",
                        isEnglish: isEnglish
                    )
                    : breezeText(
                        "删除后将同步移除云端歌单，不可撤销。",
                        "This permanently removes the cloud playlist and cannot be undone.",
                        isEnglish: isEnglish
                    )
            )
        }
        .overlay(alignment: .top) {
            if let message = viewModel.toastMessage {
                Text(message)
                    .breezeFont(.labelLarge)
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .breezeFrostedCapsule()
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(2.2))
                        withAnimation(BreezeMotion.emphasizedAccelerate) {
                            viewModel.clearToast()
                        }
                    }
            }
        }
    }

    // MARK: - ① Top Header Bar (Borderless Pure Icon Actions)

    private var topHeaderBar: some View {
        HStack(spacing: 4) {
            Text(breezeText("我的", "Library", isEnglish: isEnglish))
                .font(.system(size: 26, weight: .heavy))
                .foregroundStyle(palette.textPrimary)

            Spacer(minLength: 8)

            if showDownloadQueueBadge, let onOpenDownloadQueue {
                Button {
                    BreezeHaptics.selection()
                    viewModel.markDownloadQueueViewed()
                    onOpenDownloadQueue()
                } label: {
                    HStack(spacing: 5) {
                        Image(
                            systemName: viewModel.downloadBadge.activeCount > 0
                                ? "arrow.down.circle.fill"
                                : "checkmark.circle.fill"
                        )
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(
                            viewModel.downloadBadge.activeCount > 0
                                ? palette.brandPrimary
                                : palette.mintAccent
                        )
                        Text(
                            viewModel.downloadBadge.activeCount > 0
                                ? breezeText(
                                    "下载中 \(viewModel.downloadBadge.activeCount)",
                                    "DL \(viewModel.downloadBadge.activeCount)",
                                    isEnglish: isEnglish
                                )
                                : breezeText(
                                    "已下载 \(max(1, viewModel.downloadBadge.completedInSessionCount))",
                                    "Saved \(max(1, viewModel.downloadBadge.completedInSessionCount))",
                                    isEnglish: isEnglish
                                )
                        )
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(palette.textPrimary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(palette.elevatedCardSurface, in: Capsule())
                }
                .buttonStyle(.plain)
                .transition(.scale(scale: 0.86).combined(with: .opacity))
            }

            if let onOpenSearch {
                Button {
                    BreezeHaptics.lightImpact()
                    onOpenSearch()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(breezeText("搜索", "Search", isEnglish: isEnglish))
                .accessibilityIdentifier("breeze.library.search")
            }

            if let onOpenSettings {
                Button {
                    BreezeHaptics.lightImpact()
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 21, weight: .regular))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(breezeText("设置", "Settings", isEnglish: isEnglish))
                .accessibilityIdentifier("breeze.library.settings")
            }
        }
        .frame(minHeight: 46)
        .animation(BreezeMotion.spatialSheetEnter, value: showDownloadQueueBadge)
    }

    // MARK: - ② Unified Digital Identity & Listening Grade Card (1:1 UnifiedProfileAndGradeCard)

    private var accountAndGradeCard: some View {
        let profile = viewModel.isLoggedIn ? viewModel.accountState.profile : nil
        let mintAccent = palette.isDark ? Color(rgbHex: 0x26DEBF) : palette.mintAccent
        let cardGradient = LinearGradient(
            colors: palette.isDark
                ? [Color(rgbHex: 0x16243A), Color(rgbHex: 0x131B2B)]
                : [Color(rgbHex: 0xFFFFFF), Color(rgbHex: 0xF3F8FF)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let accountAction: () -> Void = {
            BreezeHaptics.selection()
            if viewModel.isLoggedIn {
                onOpenAccountManagement()
            } else {
                onOpenLogin()
            }
        }

        return VStack(spacing: 14) {
            // Upper section: 62pt Avatar + Nickname & VIP Micro Badge + Blue Text Action Link
            HStack(spacing: 14) {
                Button(action: accountAction) {
                    HStack(spacing: 14) {
                        Group {
                            if let avatarUrl = profile?.avatarUrl,
                               !avatarUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                BreezeLibraryArtworkView(
                                    urlString: avatarUrl,
                                    size: 62,
                                    cornerRadius: 31,
                                    fallbackSymbol: "person.fill",
                                    targetPixelSize: 180
                                )
                            } else {
                                ZStack {
                                    Circle()
                                        .fill(palette.elevatedCardSurface)
                                        .frame(width: 62, height: 62)
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 28, weight: .semibold))
                                        .foregroundStyle(palette.textSecondary)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(
                                    profile?.nickname
                                        ?? breezeText("登录酷狗账号", "Sign In", isEnglish: isEnglish)
                                )
                                .font(.system(size: 18, weight: .heavy))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)

                                if viewModel.isLoggedIn && viewModel.vipStatus.isVip {
                                    BreezeMicroQualityBadge(
                                        text: "VIP",
                                        color: palette.isDark ? Color(rgbHex: 0xFFD54F) : Color(rgbHex: 0xB87900),
                                        isDark: palette.isDark
                                    )
                                }
                            }

                            Text(
                                viewModel.isLoggedIn
                                    ? breezeText("云端曲库与听歌等级已同步", "Cloud library & level synced", isEnglish: isEnglish)
                                    : breezeText("登录同步云端歌单与听歌时长", "Sign in to sync playlists", isEnglish: isEnglish)
                            )
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: accountAction) {
                    HStack(spacing: 2) {
                        Text(
                            viewModel.isLoggedIn
                                ? breezeText("账号管理", "Account", isEnglish: isEnglish)
                                : breezeText("立即登录", "Sign In", isEnglish: isEnglish)
                        )
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(palette.brandPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: true)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(palette.brandPrimary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            // Hairline Divider
            Rectangle()
                .fill(palette.textPrimary.opacity(0.07))
                .frame(height: 0.5)

            // Lower section: Clean single-line Lv.X + cumulative listen time + borderless blue Sync
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    Image(systemName: "headphones")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(mintAccent)

                    Spacer().frame(width: 5)

                    Text("Lv.\(viewModel.gradeInfo?.level ?? 0)")
                        .font(.system(size: 13.5, weight: .black).monospacedDigit())
                        .foregroundStyle(mintAccent)
                        .fixedSize(horizontal: true, vertical: true)

                    Spacer().frame(width: 8)

                    Text(gradeListenTimeLabel)
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    BreezeHaptics.lightImpact()
                    gradeSyncSpinTrigger += 1
                    Task { await viewModel.syncGradeNow(isEnglish: isEnglish) }
                } label: {
                    HStack(spacing: 4) {
                        BreezeFluidRefreshIcon(
                            tint: palette.brandPrimary,
                            isRefreshing: viewModel.isSyncingGrade,
                            spinTrigger: gradeSyncSpinTrigger,
                            size: 13.5
                        )
                        Text(
                            viewModel.isSyncingGrade
                                ? breezeText("同步中", "Syncing", isEnglish: isEnglish)
                                : breezeText("同步云端", "Sync", isEnglish: isEnglish)
                        )
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.brandPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: true)
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSyncingGrade)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(cardGradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(
            color: palette.isDark ? .clear : Color(rgbHex: 0x0F1D33).opacity(0.06),
            radius: 14,
            x: 0,
            y: 5
        )
    }

    private var gradeListenTimeLabel: String {
        let totalMins = max(Int64(0), viewModel.gradeInfo?.effectiveListenMinutes ?? 0)
        if isEnglish {
            if totalMins < 60 {
                return "·  \(totalMins)m"
            }
            return "·  \(totalMins / 60)h \(totalMins % 60)m"
        }
        let timeText = viewModel.gradeInfo?.displayListenTimeText ?? "0 分钟"
        return "·  累计听歌 \(timeText)"
    }

    // MARK: - ③ Concept VIP Rights Center Banner (Always Visible — 1:1 VipBannerCard.kt)

    private var vipStatusBannerCard: some View {
        let bgGradient = LinearGradient(
            colors: palette.isDark
                ? [Color(rgbHex: 0x282016), Color(rgbHex: 0x1D1922), Color(rgbHex: 0x151924)]
                : [Color(rgbHex: 0xFFF3D6), Color(rgbHex: 0xFFF8E8), Color(rgbHex: 0xF3F6FF)],
            startPoint: .leading,
            endPoint: .trailing
        )
        let titleColor = palette.isDark ? Color.white : Color(rgbHex: 0x2B1F0A)
        let subColor = palette.isDark ? Color(rgbHex: 0xFFD54F).opacity(0.82) : Color(rgbHex: 0x946200)
        let isVipActive = viewModel.isLoggedIn && viewModel.vipStatus.isVip
        let statusColor: Color = isVipActive
            ? (palette.isDark ? Color(rgbHex: 0x81C784) : Color(rgbHex: 0x2E7D32))
            : (palette.isDark ? Color(rgbHex: 0xFFD54F) : Color(rgbHex: 0xB87900))
        let statusLabel: String = {
            if !viewModel.isLoggedIn {
                return breezeText("去登录", "Sign In", isEnglish: isEnglish)
            }
            if isVipActive {
                return breezeText("今日已领", "Active", isEnglish: isEnglish)
            }
            return breezeText("免费领取", "Claim", isEnglish: isEnglish)
        }()

        return Button {
            BreezeHaptics.selection()
            onOpenVipCenter()
        } label: {
            HStack(spacing: 12) {
                LibraryVipCrownEmblem(size: 42, isDark: palette.isDark)

                VStack(alignment: .leading, spacing: 2) {
                    Text(breezeText("VIP 权益中心", "VIP Center", isEnglish: isEnglish))
                        .font(.system(size: 15, weight: .black))
                        .foregroundStyle(titleColor)
                        .lineLimit(1)

                    Text(vipBannerSubtitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(subColor)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 3) {
                    Text(statusLabel)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(statusColor)
                        .fixedSize(horizontal: true, vertical: true)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(titleColor.opacity(0.45))
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)
            .background(bgGradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var vipBannerSubtitle: String {
        if !viewModel.isLoggedIn {
            return breezeText("每日签到 · 畅享无损", "Daily free claim · Lossless", isEnglish: isEnglish)
        }
        if let active = viewModel.vipStatus.benefits.first(where: \.active) {
            return isEnglish ? "Daily VIP active · Lossless ready" : active.displayText()
        }
        return breezeText("每日签到 · 畅享无损", "Daily free claim · Lossless", isEnglish: isEnglish)
    }

    // MARK: - ④ 2×2 Core Quick Shortcuts Grid (1:1 Android LibraryScreen Order & Pastels)

    private var quickShortcutsGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        let liked = viewModel.likedPlaylist ?? Playlist(
            id: "like",
            title: breezeText("我喜欢的音乐", "Liked Songs", isEnglish: isEnglish),
            trackCount: 0,
            isCreatedByMe: true,
            isLiked: true
        )
        let likedCount = liked.trackCount

        let localCloudSub: String = {
            let local = viewModel.localSummary.totalCount
            let cloud = viewModel.cloudDiskTotalCount
            if isEnglish {
                if local > 0 && cloud > 0 { return "\(local) local · \(cloud) cloud" }
                if local > 0 { return "\(local) local" }
                if cloud > 0 { return "\(cloud) cloud" }
                return "Local & Cloud"
            }
            if local > 0 && cloud > 0 { return "本地 \(local) 首 · 云盘 \(cloud) 首" }
            if local > 0 { return "本地 \(local) 首 · 离线畅听" }
            if cloud > 0 { return "云盘 \(cloud) 首 · 本地导入" }
            return "本地导入 · 音乐云盘"
        }()

        let listenPlays = viewModel.displayListenPlayCount
        let listenRankSub: String = isEnglish
            ? (listenPlays > 0 ? "\(listenPlays) plays" : "Listening stats")
            : (listenPlays > 0 ? "累计播放 \(listenPlays) 次" : "微风本机听歌统计")

        return LazyVGrid(columns: columns, spacing: 10) {
            // 1. 我喜欢 / Liked
            shortcutTile(
                title: breezeText("我喜欢", "Liked", isEnglish: isEnglish),
                subtitle: isEnglish ? "\(likedCount) tracks" : "\(likedCount) 首歌曲",
                glyph: .favorite,
                tint: palette.coralAccent,
                gradient: palette.isDark
                    ? [Color(rgbHex: 0x2B1822), Color(rgbHex: 0x191724)]
                    : [Color(rgbHex: 0xFFE8EE), Color(rgbHex: 0xFFF4F7)],
                action: { onOpenPlaylist(liked) }
            )

            // 2. 最近播放 / Recent
            shortcutTile(
                title: breezeText("最近播放", "Recent", isEnglish: isEnglish),
                subtitle: isEnglish
                    ? "\(viewModel.recentHistoryCount) played"
                    : "\(viewModel.recentHistoryCount) 首记录",
                glyph: .history,
                tint: palette.brandPrimary,
                gradient: palette.isDark
                    ? [Color(rgbHex: 0x132638), Color(rgbHex: 0x151926)]
                    : [Color(rgbHex: 0xE3F2FF), Color(rgbHex: 0xF1F8FF)],
                action: onOpenRecentPlays
            )

            // 3. 本地/云盘 / Cloud
            shortcutTile(
                title: breezeText("本地/云盘", "Cloud", isEnglish: isEnglish),
                subtitle: localCloudSub,
                glyph: .cloudDisk,
                tint: palette.cyanAccent,
                gradient: palette.isDark
                    ? [Color(rgbHex: 0x11292C), Color(rgbHex: 0x141B29)]
                    : [Color(rgbHex: 0xE0F7F4), Color(rgbHex: 0xF0FBFA)],
                action: onOpenLocalAndCloud
            )

            // 4. 听歌排行 / Charts
            shortcutTile(
                title: breezeText("听歌排行", "Charts", isEnglish: isEnglish),
                subtitle: listenRankSub,
                glyph: .listenRank,
                tint: palette.vipGold,
                gradient: palette.isDark
                    ? [Color(rgbHex: 0x292114), Color(rgbHex: 0x171A27)]
                    : [Color(rgbHex: 0xFFF3DF), Color(rgbHex: 0xFFFAF0)],
                action: onOpenListenRank
            )
        }
    }

    private func shortcutTile(
        title: String,
        subtitle: String,
        glyph: LibraryShortcutBadgeGlyph,
        tint: Color,
        gradient: [Color],
        action: @escaping () -> Void
    ) -> some View {
        let titleColor = palette.isDark ? Color.white : Color(rgbHex: 0x101C2E)
        let subColor = palette.isDark ? Color.white.opacity(0.65) : Color(rgbHex: 0x4F6482)

        return Button {
            BreezeHaptics.selection()
            action()
        } label: {
            HStack(spacing: 11) {
                LibraryShortcutBadgeView(
                    glyph: glyph,
                    accentColor: tint,
                    size: 40,
                    isDark: palette.isDark
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(titleColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)

                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11, weight: .regular).monospacedDigit())
                            .foregroundStyle(subColor)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .background(
                LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - ⑤ Full-Width Focus Pod Entry Card (概念胶囊 · Focus Pod)

    private var focusPodBannerCard: some View {
        let podActive = focusPodState.isRunning || !focusPodState.activeTracks.isEmpty
        let podAccent = palette.isDark ? Color(rgbHex: 0x9688FF) : palette.violetAccent
        let podGradient = LinearGradient(
            colors: palette.isDark
                ? [Color(rgbHex: 0x1A1E36), Color(rgbHex: 0x121829)]
                : [Color(rgbHex: 0xEEEBFF), Color(rgbHex: 0xEAF4FF)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let subtitleText: String = {
            if !focusPodState.activeTracks.isEmpty {
                return breezeText(
                    "正在混音 \(focusPodState.activeTracks.count) 路环境音",
                    "\(focusPodState.activeTracks.count) ambient active",
                    isEnglish: isEnglish
                )
            }
            return breezeText("专注定时与环境伴音舱", "Focus timer & ambient soundscape", isEnglish: isEnglish)
        }()

        return Button {
            BreezeHaptics.selection()
            onOpenFocusPod?()
        } label: {
            HStack(spacing: 12) {
                LibraryShortcutBadgeView(
                    glyph: .focusPod,
                    accentColor: podAccent,
                    size: 40,
                    isDark: palette.isDark
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(breezeText("概念胶囊 · Focus Pod", "Focus Pod", isEnglish: isEnglish))
                            .font(.system(size: 14, weight: .heavy))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        if focusPodState.isRunning {
                            Text(
                                isEnglish
                                    ? focusPodState.formattedRemaining
                                    : "专注 \(focusPodState.formattedRemaining)"
                            )
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle(podAccent)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: true)
                        }
                    }

                    Text(subtitleText)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 2) {
                    Text(
                        podActive
                            ? breezeText("控制台", "Open", isEnglish: isEnglish)
                            : breezeText("开启心流", "Start", isEnglish: isEnglish)
                    )
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(podAccent)
                    .fixedSize(horizontal: true, vertical: true)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(podAccent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(podGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("breeze.library.focusPod")
    }

    // MARK: - ⑥ Open 4-Item Asset Navigation Tabs & Borderless Controls

    private var playlistSectionHeader: some View {
        let assetTabs: [BreezeSlidingCategoryTabItem<LibraryPlaylistSegment>] = [
            BreezeSlidingCategoryTabItem(
                key: .created,
                label: LibraryPlaylistSegment.created.localizedLabel(isEnglish: isEnglish),
                badgeText: "\(viewModel.allCreatedPlaylists.count)",
                accentColor: palette.brandPrimary
            ),
            BreezeSlidingCategoryTabItem(
                key: .favorites,
                label: LibraryPlaylistSegment.favorites.localizedLabel(isEnglish: isEnglish),
                badgeText: "\(viewModel.favoritedCloudPlaylists.count)",
                accentColor: palette.coralAccent
            ),
            BreezeSlidingCategoryTabItem(
                key: .followedArtists,
                label: LibraryPlaylistSegment.followedArtists.localizedLabel(isEnglish: isEnglish),
                badgeText: "\(viewModel.followedArtists.count)",
                accentColor: palette.mintAccent
            ),
            BreezeSlidingCategoryTabItem(
                key: .purchased,
                label: LibraryPlaylistSegment.purchased.localizedLabel(isEnglish: isEnglish),
                badgeText: "\(viewModel.purchasedSongs.count + viewModel.purchasedAlbums.count)",
                accentColor: palette.vipGold
            )
        ]

        return VStack(spacing: 0) {
            BreezeSlidingCategoryTabs(
                tabs: assetTabs,
                selectedKey: viewModel.selectedSegment,
                itemSpacing: isEnglish ? 12 : 18,
                fontSize: isEnglish ? 13.5 : 15,
                indicatorWidth: 20,
                scrollable: true,
                onSelectTab: { segment in
                    selectAssetSegment(segment)
                },
                trailingContent: {
                    let actionBtnWidth: CGFloat = isEnglish ? 34 : 40
                    HStack(spacing: 0) {
                        if viewModel.selectedSegment == .created {
                            Button {
                                BreezeHaptics.lightImpact()
                                showCreateSheet = true
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: isEnglish ? 18 : 19, weight: .semibold))
                                    .foregroundStyle(palette.brandPrimary)
                                    .frame(width: actionBtnWidth, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(breezeText("新建歌单", "New Playlist", isEnglish: isEnglish))
                        }

                        if viewModel.selectedSegment == .created || viewModel.selectedSegment == .favorites {
                            Button {
                                BreezeHaptics.lightImpact()
                                showAssetToolsMenu.toggle()
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: isEnglish ? 16 : 17, weight: .semibold))
                                    .rotationEffect(.degrees(90))
                                    .foregroundStyle(palette.textSecondary)
                                    .frame(width: actionBtnWidth, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(breezeText("歌单管理选项", "Playlist Options", isEnglish: isEnglish))
                            .background {
                                if showAssetToolsMenu {
                                    GeometryReader { proxy in
                                        Color.clear.preference(
                                            key: LibraryAssetMenuAnchorPreferenceKey.self,
                                            value: proxy.frame(in: .named("breeze.library.stage")).maxY
                                        )
                                    }
                                }
                            }
                        } else {
                            Button {
                                BreezeHaptics.lightImpact()
                                assetRefreshSpinTrigger += 1
                                Task {
                                    if viewModel.selectedSegment == .followedArtists {
                                        await viewModel.refreshFollowedArtists()
                                    } else {
                                        await viewModel.refreshPurchasedAssets()
                                    }
                                }
                            } label: {
                                BreezeFluidRefreshIcon(
                                    tint: palette.textSecondary,
                                    isRefreshing: viewModel.selectedSegment == .followedArtists
                                        ? viewModel.isLoadingFollowedArtists
                                        : viewModel.isLoadingPurchasedAssets,
                                    spinTrigger: assetRefreshSpinTrigger,
                                    size: 17
                                )
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(breezeText("刷新", "Refresh", isEnglish: isEnglish))
                        }
                    }
                }
            )

            Rectangle()
                .fill(palette.textPrimary.opacity(0.08))
                .frame(height: 0.5)
        }
    }

    private func selectAssetSegment(_ segment: LibraryPlaylistSegment) {
        if showAssetToolsMenu {
            showAssetToolsMenu = false
        }
        withAnimation(BreezeMotion.resolved(BreezeMotion.categoryContent, reducedMotion: reducedMotion)) {
            viewModel.selectedSegment = segment
        }
        if segment == .followedArtists,
           viewModel.isLoggedIn,
           viewModel.followedArtists.isEmpty,
           !viewModel.isLoadingFollowedArtists {
            Task { await viewModel.refreshFollowedArtists() }
        } else if segment == .purchased,
                  viewModel.isLoggedIn,
                  viewModel.purchasedSongs.isEmpty,
                  viewModel.purchasedAlbums.isEmpty,
                  !viewModel.isLoadingPurchasedAssets {
            Task { await viewModel.refreshPurchasedAssets() }
        }
    }

    // MARK: - Open Borderless Asset Content Stream

    @ViewBuilder
    private var playlistCollectionBody: some View {
        switch viewModel.selectedSegment {
        case .created, .favorites:
            playlistsCollectionSection
        case .followedArtists:
            followedArtistsSection
        case .purchased:
            purchasedAssetsSection
        }
    }

    @ViewBuilder
    private var playlistsCollectionSection: some View {
        let items = viewModel.selectedSegment == .created
            ? viewModel.allCreatedPlaylists
            : viewModel.favoritedCloudPlaylists

        if items.isEmpty {
            VStack(spacing: 12) {
                Text(
                    viewModel.selectedSegment == .created
                        ? breezeText("暂未创建自定义歌单", "No playlists yet", isEnglish: isEnglish)
                        : breezeText("暂无收藏的歌单", "No saved playlists", isEnglish: isEnglish)
                )
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)

                if viewModel.selectedSegment == .created {
                    Button {
                        BreezeHaptics.selection()
                        showCreateSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 13.5, weight: .bold))
                            Text(breezeText("新建歌单", "New Playlist", isEnglish: isEnglish))
                                .font(.system(size: 13.5, weight: .bold))
                        }
                        .foregroundStyle(palette.brandPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        } else if viewModel.isGridView {
            let colCount = adaptiveLayout.useTwoColumnSongOrCardGrid && !isDualPaneRightColumn ? 3 : 2
            let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: colCount)
            LazyVGrid(columns: cols, spacing: 12) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, pl in
                    let canManage = pl.isCreatedByMe || pl.isPureLocalPlaylist
                    BreezePlaylistGridCard(
                        playlist: pl,
                        onTap: { onOpenPlaylist(pl) },
                        onEdit: canManage ? { editingPlaylist = pl } : nil,
                        onDelete: canManage ? { deletingPlaylist = pl } : nil
                    )
                }
            }
            .padding(.top, 4)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, pl in
                    let canManage = pl.isCreatedByMe || pl.isPureLocalPlaylist
                    BreezePlaylistListRow(
                        playlist: pl,
                        onTap: { onOpenPlaylist(pl) },
                        onEdit: canManage ? { editingPlaylist = pl } : nil,
                        onDelete: canManage ? { deletingPlaylist = pl } : nil
                    )
                    .accessibilityIdentifier("breeze.library.playlist.\(pl.id)")

                    if idx < items.count - 1 {
                        Rectangle()
                            .fill(palette.textPrimary.opacity(0.06))
                            .frame(height: 0.5)
                            .padding(.leading, 74)
                            .padding(.trailing, 4)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var followedArtistsSection: some View {
        if viewModel.followedArtists.isEmpty {
            VStack(spacing: 12) {
                if viewModel.isLoggedIn && viewModel.isLoadingFollowedArtists {
                    ProgressView()
                        .tint(palette.mintAccent)
                    Text(breezeText("正在同步关注的歌手...", "Syncing followed artists...", isEnglish: isEnglish))
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                } else {
                    Text(
                        viewModel.isLoggedIn
                            ? breezeText("暂未获取到已关注的歌手", "No followed artists yet", isEnglish: isEnglish)
                            : breezeText("请先登录同步关注的歌手", "Sign in to sync artists", isEnglish: isEnglish)
                    )
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)

                    if viewModel.isLoggedIn {
                        Button {
                            BreezeHaptics.lightImpact()
                            emptyFollowSyncSpinTrigger += 1
                            Task { await viewModel.refreshFollowedArtists() }
                        } label: {
                            HStack(spacing: 6) {
                                BreezeFluidRefreshIcon(
                                    tint: palette.mintAccent,
                                    isRefreshing: viewModel.isLoadingFollowedArtists,
                                    spinTrigger: emptyFollowSyncSpinTrigger,
                                    size: 14.5
                                )
                                Text(breezeText("重新同步", "Sync", isEnglish: isEnglish))
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(palette.mintAccent)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            BreezeHaptics.selection()
                            onOpenLogin()
                        } label: {
                            Text(breezeText("立即登录", "Sign In", isEnglish: isEnglish))
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(palette.brandPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(viewModel.followedArtists.enumerated()), id: \.offset) { idx, artist in
                    Button {
                        BreezeHaptics.selection()
                        if !artist.id.isEmpty {
                            onOpenArtist?(artist.id, artist.name)
                        }
                    } label: {
                        HStack(spacing: 14) {
                            if !artist.avatarUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                BreezeLibraryArtworkView(
                                    urlString: artist.avatarUrl,
                                    size: 54,
                                    cornerRadius: 27,
                                    fallbackSymbol: "person.fill",
                                    targetPixelSize: 160
                                )
                            } else {
                                ZStack {
                                    Circle()
                                        .fill(palette.mintAccent.opacity(0.16))
                                        .frame(width: 54, height: 54)
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(palette.mintAccent)
                                }
                            }

                            VStack(alignment: .leading, spacing: 3.5) {
                                Text(artist.name)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)

                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(palette.mintAccent)
                                        .frame(width: 5, height: 5)
                                    Text(artistSubtitle(artist))
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(palette.textSecondary.opacity(0.45))
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < viewModel.followedArtists.count - 1 {
                        Rectangle()
                            .fill(palette.textPrimary.opacity(0.06))
                            .frame(height: 0.5)
                            .padding(.leading, 72)
                            .padding(.trailing, 4)
                    }
                }
            }
        }
    }

    private func artistSubtitle(_ artist: FollowedArtist) -> String {
        var parts: [String] = []
        if artist.songCount > 0 {
            parts.append(
                isEnglish ? "\(artist.songCount) tracks" : "单曲 \(artist.songCount) 首"
            )
        }
        if artist.fansCount > 0 {
            let formatted = BreezeLibraryFormatters.formatCount(artist.fansCount)
            parts.append(
                isEnglish ? "\(formatted) fans" : "粉丝 \(formatted)"
            )
        }
        if parts.isEmpty {
            return breezeText("已关注歌手", "Followed Artist", isEnglish: isEnglish)
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var purchasedAssetsSection: some View {
        if viewModel.purchasedAlbums.isEmpty && viewModel.purchasedSongs.isEmpty {
            VStack(spacing: 12) {
                if viewModel.isLoggedIn && viewModel.isLoadingPurchasedAssets {
                    ProgressView()
                        .tint(palette.vipGold)
                    Text(breezeText("正在同步已购音乐资产...", "Syncing purchased items...", isEnglish: isEnglish))
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                } else {
                    Text(
                        viewModel.isLoggedIn
                            ? breezeText("暂无已购数字专辑或单曲", "No purchased items yet", isEnglish: isEnglish)
                            : breezeText("请先登录同步已购音乐资产", "Sign in to view purchases", isEnglish: isEnglish)
                    )
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)

                    if !viewModel.isLoggedIn {
                        Button {
                            BreezeHaptics.selection()
                            onOpenLogin()
                        } label: {
                            Text(breezeText("立即登录", "Sign In", isEnglish: isEnglish))
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(palette.brandPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        } else {
            let allPurchasedSongs = viewModel.purchasedSongs.compactMap(\.song)
            let goldTextColor = palette.isDark ? palette.vipGold : Color(rgbHex: 0xB87900)

            LazyVStack(spacing: 0) {
                if !viewModel.purchasedAlbums.isEmpty {
                    HStack(spacing: 6) {
                        Capsule()
                            .fill(palette.vipGold)
                            .frame(width: 3, height: 13)
                        Text(
                            breezeText(
                                "数字专辑 · \(viewModel.purchasedAlbums.count)",
                                "Digital Albums · \(viewModel.purchasedAlbums.count)",
                                isEnglish: isEnglish
                            )
                        )
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.textSecondary)
                        Spacer()
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                    .padding(.leading, 4)

                    ForEach(Array(viewModel.purchasedAlbums.enumerated()), id: \.offset) { idx, album in
                        Button {
                            BreezeHaptics.selection()
                            if !album.albumId.isEmpty {
                                onOpenAlbum?(album.albumId, album.albumName)
                            }
                        } label: {
                            HStack(spacing: 14) {
                                BreezeLibraryArtworkView(
                                    urlString: album.coverUrl,
                                    size: 56,
                                    cornerRadius: 14,
                                    fallbackSymbol: "opticaldisc",
                                    targetPixelSize: 180
                                )

                                VStack(alignment: .leading, spacing: 3.5) {
                                    Text(album.albumName)
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)

                                    let countSuffix: String = {
                                        guard album.songCount > 0 else { return "" }
                                        return isEnglish
                                            ? " · \(album.songCount) tracks"
                                            : " · \(album.songCount) 首"
                                    }()
                                    Text("\(album.singerName)\(countSuffix)")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(goldTextColor)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(palette.textSecondary.opacity(0.45))
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < viewModel.purchasedAlbums.count - 1 {
                            Rectangle()
                                .fill(palette.textPrimary.opacity(0.06))
                                .frame(height: 0.5)
                                .padding(.leading, 74)
                                .padding(.trailing, 4)
                        }
                    }
                }

                if !viewModel.purchasedSongs.isEmpty {
                    HStack(spacing: 6) {
                        Capsule()
                            .fill(palette.brandPrimary)
                            .frame(width: 3, height: 13)
                        Text(
                            breezeText(
                                "已购单曲 · \(viewModel.purchasedSongs.count)",
                                "Purchased Tracks · \(viewModel.purchasedSongs.count)",
                                isEnglish: isEnglish
                            )
                        )
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.textSecondary)
                        Spacer()
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 4)
                    .padding(.leading, 4)

                    ForEach(Array(viewModel.purchasedSongs.enumerated()), id: \.offset) { idx, item in
                        let songObj = item.song
                        Button {
                            BreezeHaptics.selection()
                            if let songObj {
                                onPlaySongs?(songObj, allPurchasedSongs.isEmpty ? [songObj] : allPurchasedSongs)
                            }
                        } label: {
                            HStack(spacing: 14) {
                                if let cover = songObj?.coverUrl,
                                   !cover.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    BreezeLibraryArtworkView(
                                        urlString: cover,
                                        size: 50,
                                        cornerRadius: 12,
                                        fallbackSymbol: "music.note",
                                        targetPixelSize: 160
                                    )
                                } else {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(palette.brandPrimary.opacity(0.14))
                                            .frame(width: 50, height: 50)
                                        Image(systemName: "music.note")
                                            .font(.system(size: 19, weight: .semibold))
                                            .foregroundStyle(palette.brandPrimary)
                                    }
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.songName)
                                        .font(.system(size: 14.5, weight: .bold))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)

                                    HStack(spacing: 4) {
                                        if songObj?.isHiRes == true {
                                            BreezeMicroQualityBadge(
                                                text: "Hi-Res",
                                                color: palette.vipGold,
                                                isDark: palette.isDark
                                            )
                                        } else if songObj?.isLossless == true {
                                            BreezeMicroQualityBadge(
                                                text: "SQ",
                                                color: palette.brandPrimary,
                                                isDark: palette.isDark
                                            )
                                        } else if songObj?.quality == "320" {
                                            BreezeMicroQualityBadge(
                                                text: "HQ",
                                                color: palette.brandPrimary.opacity(0.85),
                                                isDark: palette.isDark
                                            )
                                        }

                                        Text(item.singerName)
                                            .font(.system(size: 12, weight: .regular))
                                            .foregroundStyle(palette.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < viewModel.purchasedSongs.count - 1 {
                            Rectangle()
                                .fill(palette.textPrimary.opacity(0.06))
                                .frame(height: 0.5)
                                .padding(.leading, 68)
                                .padding(.trailing, 4)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 1:1 Android Refined Vector Emblems (Zero Border, Soft Gradient Glow)

private enum LibraryShortcutBadgeGlyph: Hashable, Sendable {
    case favorite
    case history
    case cloudDisk
    case listenRank
    case focusPod
}

/// Borderless dual-tone soft-glow vector shortcut badge aligned 1:1 with Android `RefinedShortcutBadge`.
private struct LibraryShortcutBadgeView: View {
    let glyph: LibraryShortcutBadgeGlyph
    let accentColor: Color
    let size: CGFloat
    let isDark: Bool

    var body: some View {
        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            guard w > 2, h > 2 else { return }

            let bgRect = CGRect(origin: .zero, size: canvasSize)
            let bgPath = Path(roundedRect: bgRect, cornerRadius: 14)
            context.fill(bgPath, with: .color(accentColor.opacity(isDark ? 0.14 : 0.11)))
            context.fill(
                bgPath,
                with: .linearGradient(
                    Gradient(colors: [
                        accentColor.opacity(isDark ? 0.22 : 0.16),
                        accentColor.opacity(isDark ? 0.06 : 0.04)
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: w, y: h)
                )
            )

            switch glyph {
            case .favorite:
                var heart = Path()
                heart.move(to: CGPoint(x: w * 0.50, y: h * 0.77))
                heart.addCurve(
                    to: CGPoint(x: w * 0.35, y: h * 0.25),
                    control1: CGPoint(x: w * 0.18, y: h * 0.57),
                    control2: CGPoint(x: w * 0.17, y: h * 0.28)
                )
                heart.addCurve(
                    to: CGPoint(x: w * 0.50, y: h * 0.345),
                    control1: CGPoint(x: w * 0.435, y: h * 0.235),
                    control2: CGPoint(x: w * 0.485, y: h * 0.295)
                )
                heart.addCurve(
                    to: CGPoint(x: w * 0.65, y: h * 0.25),
                    control1: CGPoint(x: w * 0.515, y: h * 0.295),
                    control2: CGPoint(x: w * 0.565, y: h * 0.235)
                )
                heart.addCurve(
                    to: CGPoint(x: w * 0.50, y: h * 0.77),
                    control1: CGPoint(x: w * 0.83, y: h * 0.28),
                    control2: CGPoint(x: w * 0.82, y: h * 0.57)
                )
                heart.closeSubpath()

                let topColor = isDark ? Color(rgbHex: 0xFF85A8) : Color(rgbHex: 0xFF6B93)
                let botColor = isDark ? Color(rgbHex: 0xE83A6F) : accentColor
                context.fill(
                    heart,
                    with: .linearGradient(
                        Gradient(colors: [topColor, botColor]),
                        startPoint: CGPoint(x: w * 0.28, y: h * 0.24),
                        endPoint: CGPoint(x: w * 0.72, y: h * 0.78)
                    )
                )

                var gloss = Path()
                gloss.move(to: CGPoint(x: w * 0.305, y: h * 0.41))
                gloss.addCurve(
                    to: CGPoint(x: w * 0.39, y: h * 0.315),
                    control1: CGPoint(x: w * 0.295, y: h * 0.34),
                    control2: CGPoint(x: w * 0.34, y: h * 0.305)
                )
                context.stroke(
                    gloss,
                    with: .color(Color.white.opacity(0.42)),
                    style: StrokeStyle(lineWidth: 1.9, lineCap: .round)
                )

            case .history:
                let center = CGPoint(x: w * 0.50, y: h * 0.50)
                let r = w * 0.285
                let dialRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                let lightBlue = isDark ? Color(rgbHex: 0x72BAFF) : Color(rgbHex: 0x4BA2FF)
                let deepBlue = isDark ? Color(rgbHex: 0x2E7CE8) : accentColor
                context.fill(
                    Path(ellipseIn: dialRect),
                    with: .linearGradient(
                        Gradient(colors: [lightBlue, deepBlue]),
                        startPoint: CGPoint(x: center.x - r, y: center.y - r),
                        endPoint: CGPoint(x: center.x + r, y: center.y + r)
                    )
                )
                let innerR = r * 0.74
                let innerRect = CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2)
                context.stroke(
                    Path(ellipseIn: innerRect),
                    with: .color(Color.white.opacity(0.14)),
                    style: StrokeStyle(lineWidth: 0.9)
                )

                var hands = Path()
                hands.move(to: CGPoint(x: center.x, y: center.y - r * 0.48))
                hands.addLine(to: center)
                hands.addLine(to: CGPoint(x: center.x + r * 0.40, y: center.y + r * 0.22))
                let handColor = isDark ? Color(rgbHex: 0x0A192D) : Color.white
                context.stroke(
                    hands,
                    with: .color(handColor),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                )
                let pinR: CGFloat = 1.8
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - pinR, y: center.y - pinR, width: pinR * 2, height: pinR * 2)),
                    with: .color(handColor)
                )

            case .cloudDisk:
                var cloud = Path()
                cloud.move(to: CGPoint(x: w * 0.30, y: h * 0.71))
                cloud.addCurve(
                    to: CGPoint(x: w * 0.275, y: h * 0.465),
                    control1: CGPoint(x: w * 0.16, y: h * 0.71),
                    control2: CGPoint(x: w * 0.14, y: h * 0.50)
                )
                cloud.addCurve(
                    to: CGPoint(x: w * 0.625, y: h * 0.385),
                    control1: CGPoint(x: w * 0.30, y: h * 0.285),
                    control2: CGPoint(x: w * 0.535, y: h * 0.24)
                )
                cloud.addCurve(
                    to: CGPoint(x: w * 0.805, y: h * 0.565),
                    control1: CGPoint(x: w * 0.72, y: h * 0.365),
                    control2: CGPoint(x: w * 0.82, y: h * 0.45)
                )
                cloud.addCurve(
                    to: CGPoint(x: w * 0.695, y: h * 0.71),
                    control1: CGPoint(x: w * 0.84, y: h * 0.635),
                    control2: CGPoint(x: w * 0.785, y: h * 0.71)
                )
                cloud.closeSubpath()

                let topMint = isDark ? Color(rgbHex: 0x5CEFD8) : Color(rgbHex: 0x2CDAB9)
                let botTeal = isDark ? Color(rgbHex: 0x15B59B) : accentColor
                context.fill(
                    cloud,
                    with: .linearGradient(
                        Gradient(colors: [topMint, botTeal]),
                        startPoint: CGPoint(x: w * 0.22, y: h * 0.28),
                        endPoint: CGPoint(x: w * 0.78, y: h * 0.74)
                    )
                )

                let noteTint = isDark ? Color(rgbHex: 0x062520) : Color.white
                let headR = w * 0.055
                let headCenter = CGPoint(x: w * 0.475, y: h * 0.605)
                context.fill(
                    Path(ellipseIn: CGRect(x: headCenter.x - headR, y: headCenter.y - headR, width: headR * 2, height: headR * 2)),
                    with: .color(noteTint)
                )
                let stemX = w * 0.525
                var stemAndFlag = Path()
                stemAndFlag.move(to: CGPoint(x: stemX, y: h * 0.605))
                stemAndFlag.addLine(to: CGPoint(x: stemX, y: h * 0.435))
                stemAndFlag.addQuadCurve(
                    to: CGPoint(x: w * 0.605, y: h * 0.515),
                    control: CGPoint(x: w * 0.61, y: h * 0.455)
                )
                context.stroke(
                    stemAndFlag,
                    with: .color(noteTint),
                    style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                )

            case .listenRank:
                let sideGold = isDark ? Color(rgbHex: 0xFFCC5C) : accentColor
                let goldTop = isDark ? Color(rgbHex: 0xFFDF7A) : Color(rgbHex: 0xFFBE3D)
                let goldDeep = isDark ? Color(rgbHex: 0xE0961A) : accentColor
                let barW = w * 0.165
                let radius = barW * 0.45
                let bottom = h * 0.75

                let leftTop = h * 0.46
                context.fill(
                    Path(roundedRect: CGRect(x: w * 0.21, y: leftTop, width: barW, height: bottom - leftTop), cornerRadius: radius),
                    with: .color(sideGold.opacity(isDark ? 0.58 : 0.52))
                )

                let midTop = h * 0.28
                context.fill(
                    Path(roundedRect: CGRect(x: w * 0.418, y: midTop, width: barW, height: bottom - midTop), cornerRadius: radius),
                    with: .linearGradient(
                        Gradient(colors: [goldTop, goldDeep]),
                        startPoint: CGPoint(x: w * 0.50, y: midTop),
                        endPoint: CGPoint(x: w * 0.50, y: bottom)
                    )
                )

                let rightTop = h * 0.55
                context.fill(
                    Path(roundedRect: CGRect(x: w * 0.625, y: rightTop, width: barW, height: bottom - rightTop), cornerRadius: radius),
                    with: .color(sideGold.opacity(isDark ? 0.38 : 0.36))
                )

            case .focusPod:
                let sidePetalTint = isDark
                    ? Color(rgbHex: 0xAFA0FF).opacity(0.50)
                    : accentColor.opacity(0.42)

                var leftPetal = Path()
                leftPetal.move(to: CGPoint(x: w * 0.49, y: h * 0.735))
                leftPetal.addCurve(
                    to: CGPoint(x: w * 0.205, y: h * 0.425),
                    control1: CGPoint(x: w * 0.29, y: h * 0.735),
                    control2: CGPoint(x: w * 0.175, y: h * 0.575)
                )
                leftPetal.addCurve(
                    to: CGPoint(x: w * 0.49, y: h * 0.735),
                    control1: CGPoint(x: w * 0.275, y: h * 0.425),
                    control2: CGPoint(x: w * 0.395, y: h * 0.50)
                )
                leftPetal.closeSubpath()
                context.fill(leftPetal, with: .color(sidePetalTint))

                var rightPetal = Path()
                rightPetal.move(to: CGPoint(x: w * 0.51, y: h * 0.735))
                rightPetal.addCurve(
                    to: CGPoint(x: w * 0.795, y: h * 0.425),
                    control1: CGPoint(x: w * 0.71, y: h * 0.735),
                    control2: CGPoint(x: w * 0.825, y: h * 0.575)
                )
                rightPetal.addCurve(
                    to: CGPoint(x: w * 0.51, y: h * 0.735),
                    control1: CGPoint(x: w * 0.725, y: h * 0.425),
                    control2: CGPoint(x: w * 0.605, y: h * 0.50)
                )
                rightPetal.closeSubpath()
                context.fill(rightPetal, with: .color(sidePetalTint))

                var centerPetal = Path()
                centerPetal.move(to: CGPoint(x: w * 0.50, y: h * 0.225))
                centerPetal.addCurve(
                    to: CGPoint(x: w * 0.50, y: h * 0.755),
                    control1: CGPoint(x: w * 0.315, y: h * 0.365),
                    control2: CGPoint(x: w * 0.30, y: h * 0.615)
                )
                centerPetal.addCurve(
                    to: CGPoint(x: w * 0.50, y: h * 0.225),
                    control1: CGPoint(x: w * 0.70, y: h * 0.615),
                    control2: CGPoint(x: w * 0.685, y: h * 0.365)
                )
                centerPetal.closeSubpath()

                let lightViolet = isDark ? Color(rgbHex: 0xC3B8FF) : Color(rgbHex: 0xA08EFF)
                let deepViolet = isDark ? Color(rgbHex: 0x725CF8) : accentColor
                context.fill(
                    centerPetal,
                    with: .linearGradient(
                        Gradient(colors: [lightViolet, deepViolet]),
                        startPoint: CGPoint(x: w * 0.30, y: h * 0.24),
                        endPoint: CGPoint(x: w * 0.70, y: h * 0.76)
                    )
                )

                var gloss = Path()
                gloss.move(to: CGPoint(x: w * 0.395, y: h * 0.47))
                gloss.addCurve(
                    to: CGPoint(x: w * 0.468, y: h * 0.29),
                    control1: CGPoint(x: w * 0.39, y: h * 0.39),
                    control2: CGPoint(x: w * 0.425, y: h * 0.325)
                )
                context.stroke(
                    gloss,
                    with: .color(Color.white.opacity(0.38)),
                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
                )

                let coreCenter = CGPoint(x: w * 0.50, y: h * 0.56)
                let coreTint = isDark ? Color(rgbHex: 0x151232) : Color.white
                let ringR = w * 0.12
                context.stroke(
                    Path(ellipseIn: CGRect(x: coreCenter.x - ringR, y: coreCenter.y - ringR, width: ringR * 2, height: ringR * 2)),
                    with: .color(coreTint.opacity(isDark ? 0.30 : 0.34)),
                    style: StrokeStyle(lineWidth: 0.9)
                )
                let dotR = w * 0.062
                context.fill(
                    Path(ellipseIn: CGRect(x: coreCenter.x - dotR, y: coreCenter.y - dotR, width: dotR * 2, height: dotR * 2)),
                    with: .color(coreTint)
                )
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Borderless faceted golden crown emblem aligned 1:1 with Android `RefinedVipCrownEmblem`.
private struct LibraryVipCrownEmblem: View {
    let size: CGFloat
    let isDark: Bool

    var body: some View {
        let goldBright = isDark ? Color(rgbHex: 0xFFE79A) : Color(rgbHex: 0xFFC13B)
        let goldMid = isDark ? Color(rgbHex: 0xF3B73F) : Color(rgbHex: 0xE49408)
        let goldDeep = isDark ? Color(rgbHex: 0xCA8312) : Color(rgbHex: 0xB86B00)
        let bgTint = isDark ? Color(rgbHex: 0x2E2312) : Color(rgbHex: 0xFFF3D4)

        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            guard w > 2, h > 2 else { return }

            let bgPath = Path(roundedRect: CGRect(origin: .zero, size: canvasSize), cornerRadius: 14)
            context.fill(bgPath, with: .color(bgTint))
            context.fill(
                bgPath,
                with: .linearGradient(
                    Gradient(colors: [
                        goldBright.opacity(isDark ? 0.20 : 0.28),
                        goldDeep.opacity(isDark ? 0.04 : 0.06)
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: w, y: h)
                )
            )

            var crown = Path()
            crown.move(to: CGPoint(x: w * 0.23, y: h * 0.68))
            crown.addLine(to: CGPoint(x: w * 0.185, y: h * 0.38))
            crown.addLine(to: CGPoint(x: w * 0.365, y: h * 0.495))
            crown.addLine(to: CGPoint(x: w * 0.50, y: h * 0.275))
            crown.addLine(to: CGPoint(x: w * 0.635, y: h * 0.495))
            crown.addLine(to: CGPoint(x: w * 0.815, y: h * 0.38))
            crown.addLine(to: CGPoint(x: w * 0.77, y: h * 0.68))
            crown.closeSubpath()

            context.fill(
                crown,
                with: .linearGradient(
                    Gradient(colors: [goldBright, goldMid, goldDeep]),
                    startPoint: CGPoint(x: w * 0.22, y: h * 0.26),
                    endPoint: CGPoint(x: w * 0.78, y: h * 0.74)
                )
            )

            var highlightFacet = Path()
            highlightFacet.move(to: CGPoint(x: w * 0.50, y: h * 0.275))
            highlightFacet.addLine(to: CGPoint(x: w * 0.365, y: h * 0.495))
            highlightFacet.addLine(to: CGPoint(x: w * 0.23, y: h * 0.68))
            highlightFacet.addLine(to: CGPoint(x: w * 0.50, y: h * 0.68))
            highlightFacet.closeSubpath()
            context.fill(highlightFacet, with: .color(Color.white.opacity(isDark ? 0.16 : 0.22)))

            let baseRect = CGRect(x: w * 0.24, y: h * 0.725, width: w * 0.52, height: h * 0.068)
            context.fill(
                Path(roundedRect: baseRect, cornerRadius: h * 0.034),
                with: .linearGradient(
                    Gradient(colors: [goldDeep, goldBright, goldDeep]),
                    startPoint: CGPoint(x: baseRect.minX, y: baseRect.midY),
                    endPoint: CGPoint(x: baseRect.maxX, y: baseRect.midY)
                )
            )

            let topPearlR = w * 0.044
            context.fill(
                Path(ellipseIn: CGRect(x: w * 0.50 - topPearlR, y: h * 0.225 - topPearlR, width: topPearlR * 2, height: topPearlR * 2)),
                with: .color(goldBright)
            )
            let sidePearlR = w * 0.036
            context.fill(
                Path(ellipseIn: CGRect(x: w * 0.18 - sidePearlR, y: h * 0.335 - sidePearlR, width: sidePearlR * 2, height: sidePearlR * 2)),
                with: .color(goldBright)
            )
            context.fill(
                Path(ellipseIn: CGRect(x: w * 0.82 - sidePearlR, y: h * 0.335 - sidePearlR, width: sidePearlR * 2, height: sidePearlR * 2)),
                with: .color(goldBright)
            )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
