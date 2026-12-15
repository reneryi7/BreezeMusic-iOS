import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import Observation
import SwiftUI

// MARK: - Library Home Segment

public enum LibraryPlaylistSegment: String, CaseIterable, Identifiable, Sendable {
    case created = "CREATED"
    case favorites = "FAVORITES"
    case pureLocal = "PURE_LOCAL"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .created: return "自建歌单"
        case .favorites: return "收藏歌单"
        case .pureLocal: return "纯本地歌单"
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
    public private(set) var recentHistoryCount: Int = 0
    public private(set) var followedArtistsCount: Int = 0
    public private(set) var purchasedCount: Int = 0
    public private(set) var localSummary: LocalLibrarySummary = LocalLibrarySummary()
    public private(set) var cloudDiskTotalCount: Int = 0
    public private(set) var downloadBadge: DownloadShortcutBadgeState = DownloadShortcutBadgeState()

    public private(set) var isLoading: Bool = false
    public private(set) var isSyncingGrade: Bool = false
    public private(set) var toastMessage: String?

    public var selectedSegment: LibraryPlaylistSegment = .created
    public var isGridView: Bool = false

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

    public var allManageablePlaylists: [Playlist] {
        var result: [Playlist] = []
        if let liked = likedPlaylist { result.append(liked) }
        result.append(contentsOf: createdCloudPlaylists)
        result.append(contentsOf: pureLocalPlaylists)
        return result
    }

    public func startObserving() {
        guard accountObserverTask == nil else { return }
        accountObserverTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.kugouClient.sessionManager.observeAccountState()
            for await state in stream {
                if Task.isCancelled { break }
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
        async let boughtSongsTask = try? client.playlistsAndAssets.fetchUserPurchasedSongs(page: 1, pageSize: 20)
        async let boughtAlbumsTask = try? client.playlistsAndAssets.fetchUserPurchasedAlbums(page: 1, pageSize: 20)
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
            followedArtistsCount = follows.count
        }
        let bSongs = (await boughtSongsTask)?.count ?? 0
        let bAlbums = (await boughtAlbumsTask)?.count ?? 0
        purchasedCount = bSongs + bAlbums
        if let cloud = await cloudTask {
            cloudDiskTotalCount = cloud.totalCount
        }
    }

    public func syncGradeNow() async {
        guard isLoggedIn, !isSyncingGrade else { return }
        isSyncingGrade = true
        defer { isSyncingGrade = false }
        do {
            let info = try await kugouClient.accountAndVip.fetchUserGradeInfo()
            gradeInfo = info
            toastMessage = "已同步双通道听歌等级 Lv.\(info.level)"
        } catch {
            toastMessage = error.localizedDescription
        }
    }

    public func createPlaylist(title: String, description: String, scope: PlaylistCreationScope) async -> Bool {
        switch scope {
        case .pureLocal:
            _ = localPlaylistStore.createPureLocalPlaylist(title: title, description: description)
            selectedSegment = .pureLocal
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

// MARK: - LibraryHomeView

/// 「我的」主页（自动适配 iPhone 单列与 iPad `dualPaneHome` 右栏）。
public struct LibraryHomeView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout

    @Bindable public var viewModel: LibraryHomeViewModel
    public let isMusicDownloadEnabled: Bool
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

    @State private var showCreateSheet = false
    @State private var editingPlaylist: Playlist?
    @State private var deletingPlaylist: Playlist?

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
        onOpenDownloadQueue: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.isMusicDownloadEnabled = isMusicDownloadEnabled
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
    }

    private var showDownloadQueueBadge: Bool {
        isMusicDownloadEnabled
            && onOpenDownloadQueue != nil
            && (viewModel.downloadBadge.activeCount > 0 || viewModel.downloadBadge.hasUnseenSessionCompletion)
    }

    private var isDualPaneRightColumn: Bool {
        adaptiveLayout.navigationMode == .dualPaneHome
    }

    public var body: some View {
        BreezeStageBackground {
            ScrollView {
                VStack(spacing: 16) {
                    topHeaderBar
                    accountAndGradeCard
                    vipStatusBannerCard
                    quickShortcutsGrid
                    likedPlaylistBannerCard
                    playlistSectionHeader
                    playlistCollectionBody
                }
                .padding(.horizontal, isDualPaneRightColumn ? 16 : adaptiveLayout.horizontalContentPadding)
                .padding(.top, 8)
                .padding(.bottom, adaptiveLayout.isLargeScreenDevice ? 116 : 138)
                .frame(maxWidth: isDualPaneRightColumn ? .infinity : (adaptiveLayout.singleColumnMaxWidth ?? .infinity))
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                await viewModel.refreshAll()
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
            "确认删除歌单？",
            isPresented: Binding(
                get: { deletingPlaylist != nil },
                set: { if !$0 { deletingPlaylist = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = deletingPlaylist {
                Button("删除「\(target.title)」", role: .destructive) {
                    let pl = target
                    deletingPlaylist = nil
                    Task { await viewModel.deletePlaylist(pl) }
                }
            }
            Button("取消", role: .cancel) { deletingPlaylist = nil }
        } message: {
            Text(deletingPlaylist?.isPureLocalPlaylist == true
                 ? "仅删除本机歌单列表，不会删除设备上的音频文件。"
                 : "删除后将同步移除云端歌单，不可撤销。")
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

    // MARK: - Top Header Bar

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            Text("我的")
                .breezeFont(.headlineLarge)
                .foregroundStyle(palette.textPrimary)

            Spacer()

            if showDownloadQueueBadge, let onOpenDownloadQueue {
                Button {
                    BreezeHaptics.selection()
                    viewModel.markDownloadQueueViewed()
                    onOpenDownloadQueue()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: viewModel.downloadBadge.activeCount > 0 ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(viewModel.downloadBadge.activeCount > 0 ? palette.brandPrimary : palette.mintAccent)
                        Text(viewModel.downloadBadge.activeCount > 0
                             ? "下载中 \(viewModel.downloadBadge.activeCount)"
                             : "已下载 \(max(1, viewModel.downloadBadge.completedInSessionCount))")
                            .breezeFont(.labelMedium)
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
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 38, height: 38)
                        .background(palette.elevatedCardSurface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索")
                .accessibilityIdentifier("breeze.library.search")
            }

            if let onOpenSettings {
                Button {
                    BreezeHaptics.lightImpact()
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 38, height: 38)
                        .background(palette.elevatedCardSurface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("设置")
                .accessibilityIdentifier("breeze.library.settings")
            }
        }
        .animation(BreezeMotion.spatialSheetEnter, value: showDownloadQueueBadge)
    }

    // MARK: - Unified Account Avatar & Dual-Channel Listening Grade Card

    private var accountAndGradeCard: some View {
        VStack(spacing: 14) {
            if viewModel.isLoggedIn, let profile = viewModel.accountState.profile {
                HStack(spacing: 14) {
                    Button {
                        BreezeHaptics.selection()
                        onOpenAccountManagement()
                    } label: {
                        HStack(spacing: 12) {
                            BreezeLibraryArtworkView(
                                urlString: profile.avatarUrl,
                                size: 58,
                                cornerRadius: 29,
                                fallbackSymbol: "person.fill",
                                targetPixelSize: 180
                            )
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(profile.nickname)
                                        .breezeFont(.titleLarge)
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)
                                    if viewModel.vipStatus.isVip {
                                        BreezeQualityBadge(text: "概念 VIP", color: palette.vipGold)
                                    }
                                    if let grade = viewModel.gradeInfo {
                                        BreezeQualityBadge(text: "Lv.\(grade.level)", color: palette.brandPrimary)
                                    }
                                }
                                Text("酷狗 ID：\(profile.userId) · 点击管理多账号与在线设备")
                                    .breezeFont(.labelSmall)
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.textTertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                // Dual-Channel Listening Grade Progress Bar
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        let grade = viewModel.gradeInfo
                        Label(
                            grade.map { "双通道累计听歌 \($0.displayListenTimeText)" } ?? "双通道听歌等级待校准",
                            systemImage: "headphones"
                        )
                        .breezeFont(.labelMedium)
                        .foregroundStyle(palette.textSecondary)

                        Spacer()

                        Button {
                            BreezeHaptics.lightImpact()
                            Task { await viewModel.syncGradeNow() }
                        } label: {
                            HStack(spacing: 4) {
                                if viewModel.isSyncingGrade {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                Text(viewModel.isSyncingGrade ? "校准中" : "校准")
                                    .breezeFont(.labelSmall)
                            }
                            .foregroundStyle(palette.brandPrimary)
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isSyncingGrade)
                    }

                    let progress = Double(viewModel.gradeInfo?.effectiveProgressFraction ?? 0.08)
                    GeometryReader { barGeo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(palette.brandPrimary.opacity(0.14))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [palette.brandPrimary, palette.cyanAccent],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(12, barGeo.size.width * progress))
                        }
                    }
                    .frame(height: 6)

                    if let grade = viewModel.gradeInfo {
                        HStack {
                            Text("Lv.\(grade.level)")
                                .breezeFont(.labelSmall)
                                .foregroundStyle(palette.brandPrimary)
                            Spacer()
                            Text(grade.nextLevelRemainMinutes > 0
                                 ? "距 Lv.\(min(20, grade.level + 1)) 还需 \(grade.nextLevelRemainMinutes) 分钟"
                                 : "已达满级听歌成就")
                                .breezeFont(.labelSmall)
                                .foregroundStyle(palette.textTertiary)
                        }
                    }
                }
            } else {
                // Guest Login Guide Card
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [palette.brandPrimary.opacity(0.24), palette.cyanAccent.opacity(0.18)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 56, height: 56)
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(palette.brandPrimary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("登录酷狗账号")
                            .breezeFont(.titleLarge)
                            .foregroundStyle(palette.textPrimary)
                        Text("同步云端歌单、音乐云盘与每日免费概念版 VIP；未登录亦可离线畅听本地曲库")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        BreezeHaptics.mediumImpact()
                        onOpenLogin()
                    } label: {
                        Text("去登录")
                            .breezeFont(.labelLarge)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 9)
                            .background(palette.brandPrimary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: - Concept VIP Status Banner

    private var vipStatusBannerCard: some View {
        Button {
            BreezeHaptics.selection()
            onOpenVipCenter()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(palette.vipGold.opacity(palette.isDark ? 0.20 : 0.16))
                        .frame(width: 42, height: 42)
                    Image(systemName: "crown.fill")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(palette.vipGold)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(viewModel.isLoggedIn
                         ? (viewModel.vipStatus.isVip ? "酷狗概念版 VIP 生效中" : "概念版 VIP 权益中心")
                         : "每日免费领概念版 VIP")
                        .breezeFont(.titleMedium)
                        .foregroundStyle(palette.isDark ? Color(rgbHex: 0xFFE5A3) : Color(rgbHex: 0x6A4600))
                    Text(vipBannerSubtitle)
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.isDark ? Color.white.opacity(0.74) : Color(rgbHex: 0x7A5715))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(viewModel.isLoggedIn ? "权益中心" : "了解详情")
                    .breezeFont(.labelMedium)
                    .foregroundStyle(palette.isDark ? Color(rgbHex: 0x1E1505) : .white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(palette.vipGold, in: Capsule())
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .background(
                LinearGradient(
                    colors: palette.isDark
                        ? [Color(rgbHex: 0x2C2317), Color(rgbHex: 0x191E2D)]
                        : [Color(rgbHex: 0xFFF3D4), Color(rgbHex: 0xFFF9EC)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var vipBannerSubtitle: String {
        guard viewModel.isLoggedIn else {
            return "登录后开启每日自动续期与三重保底守护"
        }
        if let active = viewModel.vipStatus.benefits.first(where: \.active) {
            return active.displayText()
        }
        return "点击立即一键领取今日概念版 VIP 并查看本月日历"
    }

    // MARK: - 4 Quick Feature Shortcuts (2×2 Grid)

    private var quickShortcutsGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        let localCloudSub: String = {
            let local = viewModel.localSummary.totalCount
            let cloud = viewModel.cloudDiskTotalCount
            if local > 0 && cloud > 0 { return "本地 \(local) · 云盘 \(cloud)" }
            if local > 0 { return "本地 \(local) 首 · 离线畅听" }
            if cloud > 0 { return "云盘 \(cloud) 首 · 本地导入" }
            return "本地扫描 · 音乐云盘"
        }()

        return LazyVGrid(columns: columns, spacing: 10) {
            shortcutTile(
                title: "本地 / 云盘",
                subtitle: localCloudSub,
                symbol: "internaldrive.fill",
                tint: palette.cyanAccent,
                gradient: palette.isDark
                    ? [Color(rgbHex: 0x11292C), Color(rgbHex: 0x141B29)]
                    : [Color(rgbHex: 0xE0F7F4), Color(rgbHex: 0xF2FBFA)],
                action: onOpenLocalAndCloud
            )

            shortcutTile(
                title: "听歌排行",
                subtitle: viewModel.localStatsStore.totalPlayCount > 0
                    ? "本机累计 \(viewModel.localStatsStore.totalPlayCount) 次"
                    : "本机与云端听歌榜",
                symbol: "chart.bar.fill",
                tint: palette.vipGold,
                gradient: palette.isDark
                    ? [Color(rgbHex: 0x292114), Color(rgbHex: 0x171A27)]
                    : [Color(rgbHex: 0xFFF3DF), Color(rgbHex: 0xFFFBF2)],
                action: onOpenListenRank
            )

            shortcutTile(
                title: "最近播放",
                subtitle: viewModel.recentHistoryCount > 0
                    ? "\(viewModel.recentHistoryCount) 首云端历史"
                    : "回溯近期旋律",
                symbol: "clock.arrow.circlepath",
                tint: palette.brandPrimary,
                gradient: palette.isDark
                    ? [Color(rgbHex: 0x132638), Color(rgbHex: 0x151926)]
                    : [Color(rgbHex: 0xE3F2FF), Color(rgbHex: 0xF2F8FF)],
                action: onOpenRecentPlays
            )

            shortcutTile(
                title: "已购与关注",
                subtitle: "关注 \(viewModel.followedArtistsCount) · 黑名单管理",
                symbol: "star.square.on.square.fill",
                tint: palette.violetAccent,
                gradient: palette.isDark
                    ? [Color(rgbHex: 0x221B36), Color(rgbHex: 0x151926)]
                    : [Color(rgbHex: 0xEFEBFF), Color(rgbHex: 0xF7F5FF)],
                action: onOpenUserAssetsHub
            )
        }
    }

    private func shortcutTile(
        title: String,
        subtitle: String,
        symbol: String,
        tint: Color,
        gradient: [Color],
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tint.opacity(palette.isDark ? 0.20 : 0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .breezeFont(.titleSmall)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(
                LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 19, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Liked Playlist Prominent Entry

    private var likedPlaylistBannerCard: some View {
        let liked = viewModel.likedPlaylist ?? Playlist(
            id: "like",
            title: "我喜欢的音乐",
            trackCount: 0,
            isCreatedByMe: true,
            isLiked: true
        )
        return Button {
            BreezeHaptics.selection()
            onOpenPlaylist(liked)
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [palette.coralAccent, palette.roseAccent],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 54, height: 54)
                    Image(systemName: "heart.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(liked.title)
                        .breezeFont(.titleLarge)
                        .foregroundStyle(palette.textPrimary)
                    Text("\(liked.trackCount) 首心动曲目 · 支持云端同步与本机挂载")
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(14)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Playlist Segments & Controls

    private var playlistSectionHeader: some View {
        HStack(spacing: 8) {
            Picker("歌单分类", selection: $viewModel.selectedSegment) {
                ForEach(LibraryPlaylistSegment.allCases) { seg in
                    Text(seg.label).tag(seg)
                }
            }
            .pickerStyle(.segmented)

            Button {
                BreezeHaptics.lightImpact()
                withAnimation(BreezeMotion.categoryContent) {
                    viewModel.isGridView.toggle()
                }
            } label: {
                Image(systemName: viewModel.isGridView ? "list.bullet" : "square.grid.2x2")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 34, height: 34)
                    .background(palette.elevatedCardSurface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(viewModel.isGridView ? "切换为列表视图" : "切换为网格视图")

            Button {
                BreezeHaptics.lightImpact()
                showCreateSheet = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(palette.brandPrimary, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("新建歌单")
        }
    }

    @ViewBuilder
    private var playlistCollectionBody: some View {
        let items = activeSegmentPlaylists
        if items.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: viewModel.selectedSegment == .pureLocal ? "internaldrive" : "music.note.list")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
                Text(emptySegmentPrompt)
                    .breezeFont(.bodyMedium)
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)
                if viewModel.selectedSegment != .favorites {
                    Button {
                        showCreateSheet = true
                    } label: {
                        Label(
                            viewModel.selectedSegment == .pureLocal ? "新建纯本地零同步歌单" : "新建歌单",
                            systemImage: "plus.circle.fill"
                        )
                        .breezeFont(.labelLarge)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(palette.brandPrimary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 34)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        } else if viewModel.isGridView {
            let colCount = adaptiveLayout.useTwoColumnSongOrCardGrid && !isDualPaneRightColumn ? 3 : 2
            let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: colCount)
            LazyVGrid(columns: cols, spacing: 12) {
                ForEach(items) { pl in
                    let canManage = pl.isCreatedByMe || pl.isPureLocalPlaylist
                    BreezePlaylistGridCard(
                        playlist: pl,
                        onTap: { onOpenPlaylist(pl) },
                        onEdit: canManage ? { editingPlaylist = pl } : nil,
                        onDelete: canManage ? { deletingPlaylist = pl } : nil
                    )
                }
            }
        } else {
            LazyVStack(spacing: 10) {
                ForEach(items) { pl in
                    let canManage = pl.isCreatedByMe || pl.isPureLocalPlaylist
                    BreezePlaylistListRow(
                        playlist: pl,
                        onTap: { onOpenPlaylist(pl) },
                        onEdit: canManage ? { editingPlaylist = pl } : nil,
                        onDelete: canManage ? { deletingPlaylist = pl } : nil
                    )
                }
            }
        }
    }

    private var activeSegmentPlaylists: [Playlist] {
        switch viewModel.selectedSegment {
        case .created: return viewModel.createdCloudPlaylists
        case .favorites: return viewModel.favoritedCloudPlaylists
        case .pureLocal: return viewModel.pureLocalPlaylists
        }
    }

    private var emptySegmentPrompt: String {
        switch viewModel.selectedSegment {
        case .created:
            return viewModel.isLoggedIn ? "还没有自建云端歌单，点击右上角「+」创建专属音乐集" : "登录后可同步自建云端歌单，或切换至「纯本地歌单」离线建单"
        case .favorites:
            return viewModel.isLoggedIn ? "暂无收藏的他人歌单，去「发现」逛逛灵感歌单吧" : "登录酷狗账号后可查看收藏的精选歌单"
        case .pureLocal:
            return "纯本地歌单仅存本机、零云端上传，可自由混排本地 Hi-Res 与在线曲目"
        }
    }
}
