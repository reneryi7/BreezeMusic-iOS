import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import Observation
import SwiftUI

// MARK: - PlaylistDetailViewModel

@Observable
@MainActor
public final class PlaylistDetailViewModel {
    @ObservationIgnored public let kugouClient: KugouClient
    @ObservationIgnored public let localPlaylistStore: BreezeLocalPlaylistStore
    @ObservationIgnored public let downloadService: MusicDownloadService?

    public private(set) var playlist: Playlist
    public private(set) var cloudSongs: [Song] = []
    public private(set) var mergedSongs: [Song] = []
    public private(set) var isLoading: Bool = false
    public private(set) var isSavingOrder: Bool = false
    public private(set) var isUpdatingCover: Bool = false
    public private(set) var errorMessage: String?
    public private(set) var toastMessage: String?
    public private(set) var availableTargetPlaylists: [Playlist] = []

    public var sortMode: PlaylistSortMode = .defaultOrder
    public var searchQuery: String = ""
    public var isSelectionMode: Bool = false
    public var selectedKeys: Set<String> = []
    public var isReordering: Bool = false
    public var workingReorderSongs: [Song] = []

    @ObservationIgnored private var activeUserId: String = ""
    public var isLoggedIn: Bool { !activeUserId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public init(
        playlist: Playlist,
        kugouClient: KugouClient,
        localPlaylistStore: BreezeLocalPlaylistStore? = nil,
        downloadService: MusicDownloadService? = nil
    ) {
        self.playlist = playlist
        self.kugouClient = kugouClient
        self.localPlaylistStore = localPlaylistStore ?? .shared
        self.downloadService = downloadService
    }

    public var isEditablePlaylist: Bool {
        playlist.isPureLocalPlaylist || playlist.isCreatedByMe || playlist.isLiked
    }

    public var canEditMetadataAndCover: Bool {
        playlist.isPureLocalPlaylist || (playlist.isCreatedByMe && !playlist.isLiked)
    }

    public var effectiveCoverUrl: String {
        if let overrideUrl = localPlaylistStore.resolveOverrideCoverURL(for: playlist, userId: activeUserId) {
            return overrideUrl
        }
        if !playlist.coverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return playlist.coverUrl
        }
        return mergedSongs.first(where: { !$0.coverUrl.isEmpty })?.coverUrl ?? ""
    }

    public var hasCustomCoverApplied: Bool {
        playlist.isCustomCoverApplied
            || localPlaylistStore.resolveOverrideCoverURL(for: playlist, userId: activeUserId) != nil
    }

    public var displayedSongs: [Song] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [Song]
        if query.isEmpty {
            filtered = mergedSongs
        } else {
            filtered = mergedSongs.filter { song in
                song.title.localizedCaseInsensitiveContains(query)
                    || song.artist.localizedCaseInsensitiveContains(query)
                    || song.album.localizedCaseInsensitiveContains(query)
            }
        }
        return BreezeLibraryFormatters.sortPlaylistSongs(filtered, mode: sortMode)
    }

    public var selectedSongs: [Song] {
        displayedSongs.filter { selectedKeys.contains(BreezeLibraryFormatters.selectionKey(for: $0)) }
    }

    public var localAttachedCount: Int {
        mergedSongs.filter(\.isLocalSong).count
    }

    public func loadPlaylist() async {
        isLoading = true
        errorMessage = nil
        activeUserId = await kugouClient.sessionManager.currentAccountState().currentId ?? ""

        if ProcessInfo.processInfo.arguments.contains("-BreezeUITestMode"), !playlist.isPureLocalPlaylist {
            let covers = BreezeUITestSeedSupport.ensureGeneratedDemoCoverURLs()
            let pickCover: (Int) -> String = { idx in
                covers.isEmpty ? "" : covers[idx % covers.count]
            }
            cloudSongs = [
                Song(id: "uitest_pl_song_1", hash: "UITESTPL0001", title: "微风序曲 · Breeze Overture", artist: "微风概念测试乐团", album: "深夜无损心流", coverUrl: pickCover(0), durationMs: 245_000, isLossless: true, isHiRes: true),
                Song(id: "uitest_pl_song_2", hash: "UITESTPL0002", title: "海岸线回响", artist: "周深", album: "深蓝纪", coverUrl: pickCover(1), durationMs: 231_000, isLossless: true, isHiRes: true),
                Song(id: "uitest_pl_song_3", hash: "UITESTPL0003", title: "富士山下", artist: "陈奕迅", album: "What's Going On...?", coverUrl: pickCover(2), durationMs: 259_000, isLossless: true, isHiRes: true),
                Song(id: "uitest_pl_song_4", hash: "UITESTPL0004", title: "落日微风", artist: "林俊杰", album: "微风序曲", coverUrl: pickCover(3), durationMs: 242_000, isLossless: true, isHiRes: true),
                Song(id: "uitest_pl_song_5", hash: "UITESTPL0005", title: "夜曲", artist: "周杰伦", album: "十一月的萧邦", coverUrl: pickCover(4), durationMs: 226_000, isLossless: true),
                Song(id: "uitest_pl_song_6", hash: "UITESTPL0006", title: "晴空来信", artist: "毛不易", album: "平淡日子里的光", coverUrl: pickCover(5), durationMs: 256_000, isLossless: true),
                Song(id: "uitest_pl_song_7", hash: "UITESTPL0007", title: "盛夏未眠", artist: "郭顶", album: "飞行器的执行周期", coverUrl: pickCover(6), durationMs: 263_000, isLossless: true, isHiRes: true),
                Song(id: "uitest_pl_song_8", hash: "UITESTPL0008", title: "维港夜雨", artist: "陈奕迅", album: "海风集", coverUrl: pickCover(7), durationMs: 251_000, isLossless: true, isHiRes: true)
            ]
            rebuildMergedSongs()
            playlist.trackCount = max(playlist.trackCount, mergedSongs.count)
            isLoading = false
            return
        }

        if playlist.isPureLocalPlaylist {
            if let record = localPlaylistStore.localPlaylistRecord(id: playlist.id) {
                playlist = record.toPlaylist()
                cloudSongs = []
                mergedSongs = record.songs.map { $0.sanitized() }
            } else {
                mergedSongs = []
            }
            await refreshTargetPlaylists()
            isLoading = false
            return
        }

        // Hydrate metadata if missing
        if playlist.description.isEmpty || playlist.coverUrl.isEmpty {
            if let info = try? await kugouClient.playlistsAndAssets.fetchPlaylistInfo(playlistId: playlist.id) {
                if playlist.title.isEmpty { playlist.title = info.title }
                if playlist.description.isEmpty { playlist.description = info.description }
                if playlist.coverUrl.isEmpty { playlist.coverUrl = info.coverUrl }
                if playlist.creatorName.isEmpty { playlist.creatorName = info.creatorName }
            }
        }

        do {
            let result = try await kugouClient.playlistsAndAssets.fetchPlaylistSongsDetailed(
                playlist: playlist,
                onProgress: { [weak self] partialSongs in
                    let viewModel = self
                    await MainActor.run {
                        guard let viewModel else { return }
                        viewModel.cloudSongs = partialSongs
                        viewModel.rebuildMergedSongs()
                    }
                }
            )
            cloudSongs = result.songs
            rebuildMergedSongs()
            playlist.trackCount = max(result.reportedTotal, mergedSongs.count)
            await refreshTargetPlaylists()
        } catch {
            if cloudSongs.isEmpty {
                errorMessage = error.localizedDescription
            }
            rebuildMergedSongs()
        }
        isLoading = false
    }

    public func refreshTargetPlaylists() async {
        var list = localPlaylistStore.pureLocalPlaylists
        if let cloud = try? await kugouClient.playlistsAndAssets.fetchUserPlaylists() {
            list = cloud + list
        }
        availableTargetPlaylists = list
    }

    public func rebuildMergedSongs() {
        mergedSongs = localPlaylistStore.mergeSongs(cloudSongs: cloudSongs, for: playlist)
    }

    // MARK: - Selection Helpers

    public func toggleSelection(for song: Song) {
        let key = BreezeLibraryFormatters.selectionKey(for: song)
        if selectedKeys.contains(key) {
            selectedKeys.remove(key)
        } else {
            selectedKeys.insert(key)
        }
    }

    public func toggleSelectAll() {
        let allKeys = Set(displayedSongs.map { BreezeLibraryFormatters.selectionKey(for: $0) })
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

    // MARK: - Batch Add / Remove

    public func addSongs(_ songs: [Song], to target: Playlist) async {
        guard !songs.isEmpty else { return }
        if target.isPureLocalPlaylist {
            let added = localPlaylistStore.attachTracks(songs, to: target)
            toastMessage = "已添加 \(added) 首曲目至纯本地歌单「\(target.title)」"
            return
        }

        let localPart = songs.filter(\.isLocalSong)
        let cloudPart = songs.filter { !$0.isLocalSong }
        var localAdded = 0
        var cloudAdded = 0

        if !localPart.isEmpty {
            localAdded = localPlaylistStore.attachTracks(localPart, to: target)
        }
        if !cloudPart.isEmpty {
            let lid = target.resolveEffectiveListId()
            if lid > 0 {
                cloudAdded = (try? await kugouClient.playlistsAndAssets.addSongsToPlaylist(listId: lid, songs: cloudPart)) ?? 0
            }
        }
        if localAdded > 0 && cloudAdded > 0 {
            toastMessage = "已云端添加 \(cloudAdded) 首，并本机零上传挂载 \(localAdded) 首"
        } else if localAdded > 0 {
            toastMessage = "已在本机挂载 \(localAdded) 首本地曲目（零上传）"
        } else if cloudAdded > 0 {
            toastMessage = "已添加 \(cloudAdded) 首到「\(target.title)」"
        } else {
            toastMessage = "添加失败，请确认登录状态或歌单权限"
        }
    }

    public func removeSongs(_ songs: [Song]) async {
        guard !songs.isEmpty, isEditablePlaylist else { return }
        if playlist.isPureLocalPlaylist {
            localPlaylistStore.removeTracks(songs, from: playlist)
            rebuildMergedSongs()
            playlist.trackCount = mergedSongs.count
            exitSelectionMode()
            toastMessage = "已移出 \(songs.count) 首曲目"
            return
        }

        let localTargets = songs.filter(\.isLocalSong)
        let cloudTargets = songs.filter { !$0.isLocalSong }

        if !localTargets.isEmpty {
            localPlaylistStore.removeTracks(localTargets, from: playlist)
        }
        if !cloudTargets.isEmpty {
            let lid = playlist.resolveEffectiveListId()
            let fileIds = cloudTargets.map(\.fileId).filter { $0 > 0 }
            if lid > 0 && !fileIds.isEmpty {
                let ok = (try? await kugouClient.playlistsAndAssets.removeSongsFromPlaylist(listId: lid, fileIds: fileIds)) ?? false
                if ok {
                    let removedSet = Set(fileIds)
                    cloudSongs.removeAll { removedSet.contains($0.fileId) }
                }
            } else {
                cloudSongs.removeAll { s in cloudTargets.contains { BreezeLibraryFormatters.isSameSong(s, $0) } }
            }
        }
        rebuildMergedSongs()
        playlist.trackCount = mergedSongs.count
        exitSelectionMode()
        toastMessage = "已移出 \(songs.count) 首歌曲"
    }

    // MARK: - Edit-Mode Drag Reorder & Cloud Sync (`syncPlaylistTrackOrderOnCloud`)

    public func enterReorderMode() {
        guard mergedSongs.count >= 2 else {
            toastMessage = "至少需要 2 首歌曲才能拖拽排序"
            return
        }
        exitSelectionMode()
        searchQuery = ""
        sortMode = .defaultOrder
        workingReorderSongs = mergedSongs
        isReordering = true
    }

    public func cancelReorderMode() {
        guard !isSavingOrder else { return }
        isReordering = false
        workingReorderSongs = []
    }

    public func moveReorderItems(from source: IndexSet, to destination: Int) {
        workingReorderSongs.move(fromOffsets: source, toOffset: destination)
        BreezeHaptics.selection()
    }

    public func commitReorderChanges() async {
        guard isReordering, !isSavingOrder else { return }
        isSavingOrder = true
        defer { isSavingOrder = false }

        let updated = workingReorderSongs
        if playlist.isPureLocalPlaylist {
            localPlaylistStore.saveTrackOrder(updated, for: playlist)
            mergedSongs = updated
            isReordering = false
            toastMessage = "已保存本地歌单顺序"
            return
        }

        // Persist merged order locally for zero-upload local tracks
        localPlaylistStore.saveTrackOrder(updated, for: playlist)

        // Sync cloud track order via encrypted /v4/sort_songs
        let lid = playlist.resolveEffectiveListId()
        let orderedCloudFileIds = updated.filter { !$0.isLocalSong }.map(\.fileId).filter { $0 > 0 }
        var syncedCloud = false
        if lid > 0 && orderedCloudFileIds.count >= 2 {
            syncedCloud = (try? await kugouClient.playlistsAndAssets.syncPlaylistTrackOrderOnCloud(
                listId: lid,
                orderedFileIds: orderedCloudFileIds
            )) ?? false
        }

        cloudSongs = updated.filter { !$0.isLocalSong }
        mergedSongs = updated
        isReordering = false
        toastMessage = syncedCloud ? "排序已同步至酷狗云端" : "已更新当前歌单排序"
    }

    // MARK: - Edit Info & 1:1 Custom Cover Upload / Restore Default Cover

    public func updatePlaylistInfo(title: String, description: String) async -> Bool {
        if playlist.isPureLocalPlaylist {
            localPlaylistStore.updatePureLocalPlaylist(id: playlist.id, title: title, description: description)
            playlist.title = title
            playlist.description = description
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
            if ok {
                playlist.title = title
                playlist.description = description
                toastMessage = "已保存歌单信息"
            }
            return ok
        } catch {
            toastMessage = error.localizedDescription
            return false
        }
    }

    public func applyCroppedCustomCover(jpegData: Data) async {
        guard !isUpdatingCover else { return }
        isUpdatingCover = true
        defer { isUpdatingCover = false }

        do {
            let localCoverUrl = try localPlaylistStore.saveOverrideCover(
                jpegData: jpegData,
                for: playlist,
                userId: activeUserId
            )
            playlist.coverUrl = localCoverUrl
            playlist.hasCustomCover = true

            if !playlist.isPureLocalPlaylist {
                let lid = playlist.resolveEffectiveListId()
                if lid > 0 {
                    let remoteUrl = try await kugouClient.playlistsAndAssets.uploadPlaylistCustomCover(
                        listId: lid,
                        jpegData: jpegData
                    )
                    playlist.coverUrl = remoteUrl
                    toastMessage = "1:1 自定义封面已上传并同步云端"
                    return
                }
            }
            toastMessage = "1:1 自定义封面已应用"
        } catch {
            toastMessage = "自定义封面已应用至本机（云端同步提示：\(error.localizedDescription)）"
        }
    }

    public func restoreDefaultCover() async {
        guard !isUpdatingCover else { return }
        isUpdatingCover = true
        defer { isUpdatingCover = false }

        localPlaylistStore.clearOverrideCover(for: playlist, userId: activeUserId)
        let defaultCover = mergedSongs.first(where: { !$0.isLocalSong && !$0.coverUrl.isEmpty })?.coverUrl
            ?? mergedSongs.first(where: { !$0.coverUrl.isEmpty })?.coverUrl
            ?? ""
        playlist.coverUrl = defaultCover
        playlist.hasCustomCover = false

        if !playlist.isPureLocalPlaylist {
            let lid = playlist.resolveEffectiveListId()
            if lid > 0 && !defaultCover.isEmpty && !defaultCover.hasPrefix("file://") {
                _ = try? await kugouClient.playlistsAndAssets.syncPlaylistDefaultCoverOnCloud(
                    listId: lid,
                    coverUrl: defaultCover
                )
            }
        }
        toastMessage = "已恢复默认歌单封面"
    }

    public func enqueueDownload(songs: [Song]) async {
        guard let downloadService else {
            toastMessage = "当前环境未配置下载服务"
            return
        }
        let onlineSongs = songs.filter { !$0.isLocalSong }
        guard !onlineSongs.isEmpty else {
            toastMessage = "本地曲目已在设备中，无需下载"
            return
        }
        let results = await downloadService.enqueueBatch(songs: onlineSongs)
        if case .permissionDenied(let reason) = results.first {
            toastMessage = reason
            return
        }
        let enqueuedCount = results.filter {
            if case .enqueued = $0 { return true }
            return false
        }.count
        toastMessage = enqueuedCount > 0 ? "已加入下载队列（\(enqueuedCount) 首）" : "所选歌曲已在下载队列中"
    }

    public func clearToast() {
        toastMessage = nil
    }
}

// MARK: - PlaylistDetailView

/// 歌单详情页：支持 iPad 宽屏 `useTwoPaneDetailLayout` 双栏、零云同步本地曲目无损合并、
/// 6 档排序、页内搜索、批量多选悬浮毛玻璃操作坞、拖拽重排云端同步与 1:1 封面裁剪上传。
public struct PlaylistDetailView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.breezeBottomContentInset) private var bottomContentInset
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: PlaylistDetailViewModel
    public let currentPlayingSong: Song?
    public let isPlaying: Bool
    public let isMusicDownloadEnabled: Bool
    public let onPlaySongs: ([Song], Int) -> Void
    public let onPlayNext: ([Song]) -> Void
    public let onOpenArtist: (String, String) -> Void
    public let onOpenAlbum: (String) -> Void
    public let onOpenComments: (ResourceCommentTarget) -> Void
    public let onShareSong: ((Song) -> Void)?
    public let onSharePlaylist: ((Playlist) -> Void)?

    @State private var isDescriptionExpanded = false
    @State private var actionSheetSong: Song?
    @State private var addToPlaylistSongs: [Song]?
    @State private var showCreatePlaylistSheet = false
    @State private var showEditPlaylistSheet = false
    @State private var showCoverCropSheet = false
    @State private var showBatchRemoveConfirm = false
    @State private var isScrolledPastThreshold = false

    private static let topAnchorId = "playlist_detail_top_anchor"
    private static let scrollSpaceName = "playlist_detail_scroll_space"

    private var hasFloatingMiniPlayer: Bool {
        currentPlayingSong != nil
    }

    public init(
        viewModel: PlaylistDetailViewModel,
        currentPlayingSong: Song? = nil,
        isPlaying: Bool = false,
        isMusicDownloadEnabled: Bool = false,
        onPlaySongs: @escaping ([Song], Int) -> Void,
        onPlayNext: @escaping ([Song]) -> Void = { _ in },
        onOpenArtist: @escaping (String, String) -> Void = { _, _ in },
        onOpenAlbum: @escaping (String) -> Void = { _ in },
        onOpenComments: @escaping (ResourceCommentTarget) -> Void = { _ in },
        onShareSong: ((Song) -> Void)? = nil,
        onSharePlaylist: ((Playlist) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.currentPlayingSong = currentPlayingSong
        self.isPlaying = isPlaying
        self.isMusicDownloadEnabled = isMusicDownloadEnabled
        self.onPlaySongs = onPlaySongs
        self.onPlayNext = onPlayNext
        self.onOpenArtist = onOpenArtist
        self.onOpenAlbum = onOpenAlbum
        self.onOpenComments = onOpenComments
        self.onShareSong = onShareSong
        self.onSharePlaylist = onSharePlaylist
    }

    public var body: some View {
        BreezeStageBackground {
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    playlistBorderlessTopBar
                    if adaptiveLayout.useTwoPaneDetailLayout {
                        twoPaneContent
                    } else {
                        singlePaneContent
                    }
                }

                if viewModel.isSelectionMode && !viewModel.isReordering {
                    batchSelectionFloatingDock
                        .padding(.horizontal, 16)
                        .padding(.bottom, hasFloatingMiniPlayer ? 82 : 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: viewModel.playlist.id) {
            await viewModel.loadPlaylist()
        }
        .sheet(item: $actionSheetSong) { song in
            SongActionSheet(
                song: song,
                isFavorite: song.isFavorite,
                isMusicDownloadEnabled: isMusicDownloadEnabled,
                onPlayNow: {
                    let list = viewModel.displayedSongs
                    let idx = list.firstIndex(where: { BreezeLibraryFormatters.isSameSong($0, song) }) ?? 0
                    onPlaySongs(list, idx)
                },
                onPlayNext: { onPlayNext([song]) },
                onAddToPlaylist: { addToPlaylistSongs = [song] },
                onOpenArtist: song.artistId.isEmpty ? nil : { onOpenArtist(song.artistId, song.artist) },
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
                onDownloadSong: isMusicDownloadEnabled ? { Task { await viewModel.enqueueDownload(songs: [song]) } } : nil,
                onRemoveFromPlaylist: viewModel.isEditablePlaylist ? { Task { await viewModel.removeSongs([song]) } } : nil
            )
        }
        .sheet(
            isPresented: Binding(
                get: { addToPlaylistSongs != nil },
                set: { if !$0 { addToPlaylistSongs = nil } }
            )
        ) {
            if let songs = addToPlaylistSongs {
                AddToPlaylistSheet(
                    songs: songs,
                    playlists: viewModel.availableTargetPlaylists,
                    onSelectPlaylist: { target in
                        Task { await viewModel.addSongs(songs, to: target) }
                    },
                    onCreateNewPlaylist: {
                        addToPlaylistSongs = nil
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showCreatePlaylistSheet = true
                        }
                    }
                )
            }
        }
        .sheet(isPresented: $showCreatePlaylistSheet) {
            CreateOrEditPlaylistSheet(canCreateCloudPlaylist: viewModel.isLoggedIn) { title, desc, scope in
                if scope == .pureLocal {
                    _ = viewModel.localPlaylistStore.createPureLocalPlaylist(title: title, description: desc)
                    await viewModel.refreshTargetPlaylists()
                    return true
                }
                let lid = (try? await viewModel.kugouClient.playlistsAndAssets.createPlaylist(name: title, isPrivate: false)) ?? 0
                if lid > 0 {
                    await viewModel.refreshTargetPlaylists()
                    return true
                }
                return false
            }
        }
        .sheet(isPresented: $showEditPlaylistSheet) {
            CreateOrEditPlaylistSheet(
                editingPlaylist: viewModel.playlist,
                canCreateCloudPlaylist: !viewModel.playlist.isPureLocalPlaylist
            ) { title, desc, _ in
                await viewModel.updatePlaylistInfo(title: title, description: desc)
            }
        }
        .fullScreenCover(isPresented: $showCoverCropSheet) {
            CoverSquareCropSheet(title: "自定义 1:1 歌单封面") { jpegData in
                Task { await viewModel.applyCroppedCustomCover(jpegData: jpegData) }
            }
        }
        .confirmationDialog("确认从歌单移出所选 \(viewModel.selectedSongs.count) 首歌曲？", isPresented: $showBatchRemoveConfirm, titleVisibility: .visible) {
            Button("确认移出", role: .destructive) {
                let targets = viewModel.selectedSongs
                Task { await viewModel.removeSongs(targets) }
            }
            Button("取消", role: .cancel) {}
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
                        try? await Task.sleep(for: .seconds(2.2))
                        viewModel.clearToast()
                    }
            }
        }
    }

    // MARK: - iPad Two-Pane vs iPhone Single-Pane

    private var twoPaneContent: some View {
        HStack(alignment: .top, spacing: 20) {
            ScrollView {
                playlistHeroCard(isCompact: false)
                    .padding(.bottom, 100)
            }
            .frame(width: 330)

            VStack(spacing: 10) {
                if !viewModel.isReordering && (!viewModel.mergedSongs.isEmpty || !viewModel.searchQuery.isEmpty) {
                    inPageSearchBar
                }
                trackListContainer
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
        .padding(.top, 8)
    }

    private var singlePaneContent: some View {
        VStack(spacing: 0) {
            if viewModel.isReordering {
                reorderListView
            } else {
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            LazyVStack(spacing: 12) {
                                BreezeScrollTopAnchorReporter(coordinateSpaceName: Self.scrollSpaceName)
                                    .id(Self.topAnchorId)

                                playlistHeroCard(isCompact: true)

                                if !viewModel.mergedSongs.isEmpty || !viewModel.searchQuery.isEmpty {
                                    inPageSearchBar
                                }

                                trackListHeaderStrip

                                trackRowsBody
                            }
                            .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                            .padding(.top, 6)
                            .padding(.bottom, viewModel.isSelectionMode ? (bottomContentInset + 84) : (bottomContentInset + 16))
                        }
                        .breezeSoftBottomScrollEdge()
                        .scrollDismissesKeyboard(.interactively)
                        .breezeTrackScrollThreshold(
                            isScrolled: $isScrolledPastThreshold,
                            threshold: 180,
                            coordinateSpaceName: Self.scrollSpaceName
                        )
                        .refreshable {
                            await viewModel.loadPlaylist()
                        }

                        BreezeFloatingScrollToTopButton(
                            isVisible: isScrolledPastThreshold && viewModel.displayedSongs.count > 6,
                            accentColor: palette.brandPrimary
                        ) {
                            BreezeHaptics.selection()
                            withAnimation(BreezeMotion.categoryContent) {
                                proxy.scrollTo(Self.topAnchorId, anchor: .top)
                            }
                        }
                        .padding(.trailing, 18)
                        .padding(.bottom, viewModel.isSelectionMode ? (hasFloatingMiniPlayer ? 168 : 104) : (hasFloatingMiniPlayer ? 98 : 30))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var trackListContainer: some View {
        if viewModel.isReordering {
            reorderListView
        } else {
            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            BreezeScrollTopAnchorReporter(coordinateSpaceName: Self.scrollSpaceName)
                                .id(Self.topAnchorId)
                            trackListHeaderStrip
                            trackRowsBody
                        }
                        .padding(.bottom, viewModel.isSelectionMode ? (bottomContentInset + 84) : (bottomContentInset + 16))
                    }
                    .breezeSoftBottomScrollEdge()
                    .scrollDismissesKeyboard(.interactively)
                    .breezeTrackScrollThreshold(
                        isScrolled: $isScrolledPastThreshold,
                        threshold: 180,
                        coordinateSpaceName: Self.scrollSpaceName
                    )
                    .refreshable {
                        await viewModel.loadPlaylist()
                    }

                    BreezeFloatingScrollToTopButton(
                        isVisible: isScrolledPastThreshold && viewModel.displayedSongs.count > 6,
                        accentColor: palette.brandPrimary
                    ) {
                        BreezeHaptics.selection()
                        withAnimation(BreezeMotion.categoryContent) {
                            proxy.scrollTo(Self.topAnchorId, anchor: .top)
                        }
                    }
                    .padding(.trailing, 14)
                    .padding(.bottom, viewModel.isSelectionMode ? (hasFloatingMiniPlayer ? 164 : 96) : (hasFloatingMiniPlayer ? 92 : 28))
                }
            }
        }
    }

    // MARK: - Hero Information Header (1:1 Android Open Borderless Compact Hero + iPad Split Card)

    @ViewBuilder
    private func playlistHeroCard(isCompact: Bool) -> some View {
        if isCompact {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 16) {
                    coverView(size: 104, cornerRadius: 20)

                    VStack(alignment: .leading, spacing: 7) {
                        Text(viewModel.playlist.title)
                            .font(.system(size: 20, weight: .heavy, design: .rounded))
                            .foregroundStyle(palette.textPrimary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)

                        playlistCreatorAndBadgeRow(centered: false)

                        playlistPrimaryActionsRow(centered: false)
                            .padding(.top, 3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                let cleanDesc = viewModel.playlist.description.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanDesc.isEmpty {
                    Text(cleanDesc)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(isDescriptionExpanded ? 8 : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isDescriptionExpanded.toggle()
                            }
                        }
                }

                Rectangle()
                    .fill(palette.divider.opacity(0.55))
                    .frame(height: 0.5)
                    .padding(.top, 2)
            }
            .padding(.top, 2)
        } else {
            VStack(alignment: .center, spacing: 14) {
                coverView(size: 180, cornerRadius: 22)

                VStack(alignment: .center, spacing: 6) {
                    Text(viewModel.playlist.title)
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)

                    playlistCreatorAndBadgeRow(centered: true)

                    let cleanDesc = viewModel.playlist.description.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanDesc.isEmpty {
                        Text(cleanDesc)
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(isDescriptionExpanded ? 10 : 3)
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isDescriptionExpanded.toggle()
                                }
                            }
                    }
                }

                playlistPrimaryActionsRow(centered: true)
                    .padding(.top, 2)
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    private func coverView(size: CGFloat, cornerRadius: CGFloat = 20) -> some View {
        BreezeLibraryArtworkView(
            urlString: viewModel.effectiveCoverUrl,
            size: size,
            cornerRadius: cornerRadius,
            fallbackSymbol: viewModel.playlist.isPureLocalPlaylist ? "internaldrive" : "music.note.list",
            targetPixelSize: 400
        )
        .shadow(
            color: palette.isDark ? Color.black.opacity(0.26) : Color(rgbHex: 0x0F1D33, alpha: 0.10),
            radius: 10,
            x: 0,
            y: 4
        )
        .onTapGesture {
            guard viewModel.canEditMetadataAndCover else { return }
            BreezeHaptics.selection()
            showCoverCropSheet = true
        }
    }

    @ViewBuilder
    private func playlistCreatorAndBadgeRow(centered: Bool) -> some View {
        let creator = viewModel.playlist.creatorName.trimmingCharacters(in: .whitespacesAndNewlines)
        if viewModel.playlist.isPureLocalPlaylist || viewModel.localAttachedCount > 0 || !creator.isEmpty {
            HStack(spacing: 6) {
                if viewModel.playlist.isPureLocalPlaylist {
                    BreezeQualityBadge(text: "纯本地 · 零云同步", color: palette.cyanAccent)
                } else if viewModel.localAttachedCount > 0 {
                    BreezeQualityBadge(text: "含 \(viewModel.localAttachedCount) 首本地零上传", color: palette.cyanAccent)
                }
                if !creator.isEmpty {
                    Text(creator)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        }
    }

    private func playlistPrimaryActionsRow(centered: Bool) -> some View {
        HStack(spacing: 12) {
            Button {
                let list = viewModel.displayedSongs
                guard !list.isEmpty else { return }
                BreezeHaptics.mediumImpact()
                onPlaySongs(list, 0)
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(palette.brandPrimary)
                            .frame(width: 34, height: 34)
                            .shadow(color: palette.brandPrimary.opacity(0.32), radius: 6, x: 0, y: 3)
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: 1)
                    }
                    Text("播放全部")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
            .disabled(viewModel.displayedSongs.isEmpty)
            .opacity(viewModel.displayedSongs.isEmpty ? 0.45 : 1.0)

            if viewModel.canEditMetadataAndCover {
                Button {
                    BreezeHaptics.selection()
                    showEditPlaylistSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "pencil")
                            .font(.system(size: 12, weight: .bold))
                        Text("编辑")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(palette.brandPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        palette.brandPrimary.opacity(palette.isDark ? 0.16 : 0.11),
                        in: Capsule()
                    )
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
            } else if !viewModel.playlist.isLiked && !viewModel.displayedSongs.isEmpty {
                Button {
                    BreezeHaptics.selection()
                    addToPlaylistSongs = viewModel.displayedSongs
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 12, weight: .semibold))
                        Text("收藏")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(palette.brandPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        palette.brandPrimary.opacity(palette.isDark ? 0.16 : 0.11),
                        in: Capsule()
                    )
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
            }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }

    // MARK: - Always-Visible Capsule Search & Minimalist Sort Strip (1:1 Android)

    private var inPageSearchBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(palette.textTertiary)
            TextField("搜索歌单内歌曲 / 歌手 / 专辑...", text: $viewModel.searchQuery)
                .font(.system(size: 14))
                .foregroundStyle(palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !viewModel.searchQuery.isEmpty {
                Button {
                    viewModel.searchQuery = ""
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
    }

    private var trackListHeaderStrip: some View {
        HStack(spacing: 10) {
            Text("共 \(viewModel.displayedSongs.count) 首曲目")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.textSecondary)

            Spacer()

            Menu {
                ForEach(PlaylistSortMode.allCases, id: \.self) { mode in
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

                if viewModel.isEditablePlaylist && viewModel.mergedSongs.count >= 2 && !viewModel.isSelectionMode {
                    Divider()
                    Button {
                        BreezeHaptics.selection()
                        viewModel.enterReorderMode()
                    } label: {
                        Label("自定义默认排序（拖拽重排）", systemImage: "line.3.horizontal")
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11, weight: .bold))
                    Text(viewModel.sortMode.label)
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .foregroundStyle(viewModel.sortMode == .defaultOrder ? palette.textPrimary : palette.brandPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(
                    viewModel.sortMode == .defaultOrder
                        ? palette.cardSurface
                        : palette.brandPrimary.opacity(palette.isDark ? 0.16 : 0.11),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .shadow(
                    color: palette.isDark ? .clear : Color(rgbHex: 0x0F1D33, alpha: 0.04),
                    radius: 6,
                    x: 0,
                    y: 2
                )
            }
            .accessibilityLabel("歌单排序方式")
        }
        .padding(.vertical, 2)
    }

    // MARK: - Track Rows & Native Drag Reorder List

    @ViewBuilder
    private var trackRowsBody: some View {
        let list = viewModel.displayedSongs
        if viewModel.isLoading && list.isEmpty {
            ProgressView("正在加载歌单曲目…")
                .padding(.vertical, 44)
        } else if let err = viewModel.errorMessage, list.isEmpty {
            VStack(spacing: 10) {
                Text(err)
                    .breezeFont(.bodyMedium)
                    .foregroundStyle(palette.textSecondary)
                Button("重新加载") {
                    Task { await viewModel.loadPlaylist() }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 44)
        } else if list.isEmpty {
            Text(viewModel.searchQuery.isEmpty ? "歌单内还没有歌曲" : "没有找到匹配「\(viewModel.searchQuery)」的曲目")
                .breezeFont(.bodyMedium)
                .foregroundStyle(palette.textSecondary)
                .padding(.vertical, 44)
        } else {
            ForEach(Array(list.enumerated()), id: \.element.id) { idx, song in
                let selKey = BreezeLibraryFormatters.selectionKey(for: song)
                BreezeSongItemRow(
                    song: song,
                    indexNumber: idx + 1,
                    isCurrentPlaying: BreezeLibraryFormatters.isSameSong(song, currentPlayingSong),
                    isPlaying: isPlaying,
                    isSelectionMode: viewModel.isSelectionMode,
                    isSelected: viewModel.selectedKeys.contains(selKey),
                    showLocalZeroUploadTag: !viewModel.playlist.isPureLocalPlaylist && song.isLocalSong,
                    onTap: {
                        if viewModel.isSelectionMode {
                            viewModel.toggleSelection(for: song)
                        } else {
                            onPlaySongs(list, idx)
                        }
                    },
                    onMoreTap: { actionSheetSong = song }
                )
                .contextMenu {
                    if !viewModel.isSelectionMode {
                        Button("立即播放", systemImage: "play.fill") {
                            onPlaySongs(list, idx)
                        }
                        Button("下一首播放", systemImage: "text.insert") {
                            onPlayNext([song])
                        }
                        Button("添加到歌单", systemImage: "text.badge.plus") {
                            addToPlaylistSongs = [song]
                        }
                        if !song.artistId.isEmpty {
                            Button("查看歌手", systemImage: "person.wave.2") {
                                onOpenArtist(song.artistId, song.artist)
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
                        if viewModel.isEditablePlaylist {
                            Divider()
                            Button("从歌单移出", systemImage: "trash", role: .destructive) {
                                Task { await viewModel.removeSongs([song]) }
                            }
                        }
                    }
                }
            }
        }
    }

    private var reorderListView: some View {
        List {
            Section {
                ForEach(viewModel.workingReorderSongs) { song in
                    HStack(spacing: 12) {
                        BreezeLibraryArtworkView(
                            urlString: song.coverUrl,
                            size: 44,
                            cornerRadius: 10,
                            targetPixelSize: 120
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(song.title)
                                    .breezeFont(.titleMedium)
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                if song.isLocalSong {
                                    BreezeQualityBadge(text: "纯本地 · 零上传", color: palette.cyanAccent)
                                }
                            }
                            Text(song.artist)
                                .breezeFont(.bodySmall)
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .listRowBackground(palette.cardSurface)
                }
                .onMove { source, destination in
                    viewModel.moveReorderItems(from: source, to: destination)
                }
            } header: {
                Text("拖动右侧手柄即可调整顺序，点击右上角「保存」同步至云端")
                    .breezeFont(.labelSmall)
                    .foregroundStyle(palette.textSecondary)
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
    }

    // MARK: - Batch Selection Frosted Floating Dock

    private var batchSelectionFloatingDock: some View {
        let count = viewModel.selectedSongs.count
        return BreezeFrostedSurface(variant: .floatingCapsule, cornerRadius: 24) {
            HStack(spacing: 8) {
                dockButton(icon: "checkmark.circle", label: "全选") {
                    viewModel.toggleSelectAll()
                }
                dockButton(icon: "text.insert", label: "下一首", enabled: count > 0) {
                    onPlayNext(viewModel.selectedSongs)
                    viewModel.exitSelectionMode()
                }
                dockButton(icon: "text.badge.plus", label: "加歌单", enabled: count > 0) {
                    addToPlaylistSongs = viewModel.selectedSongs
                }
                if isMusicDownloadEnabled {
                    dockButton(icon: "arrow.down.circle", label: "下载", enabled: count > 0) {
                        let targets = viewModel.selectedSongs
                        Task { await viewModel.enqueueDownload(songs: targets) }
                        viewModel.exitSelectionMode()
                    }
                }
                if viewModel.isEditablePlaylist {
                    dockButton(icon: "trash", label: "移出", tint: palette.coralAccent, enabled: count > 0) {
                        showBatchRemoveConfirm = true
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private func dockButton(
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

    // MARK: - Borderless Top Bar (1:1 Android Open Header)

    private var playlistBorderlessTopBar: some View {
        HStack(spacing: 10) {
            if viewModel.isReordering {
                Button {
                    BreezeHaptics.lightImpact()
                    viewModel.cancelReorderMode()
                } label: {
                    Text("取消")
                        .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSavingOrder)
            } else {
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
                .accessibilityIdentifier("breeze.playlist.back")
            }

            let showsTopTitle = viewModel.isReordering
                || viewModel.isSelectionMode
                || adaptiveLayout.useTwoPaneDetailLayout
                || isScrolledPastThreshold

            Text(viewModel.isReordering ? "调整歌曲顺序" : (viewModel.isSelectionMode ? "已选 \(viewModel.selectedKeys.count) 首" : viewModel.playlist.title))
                .font(.system(size: 18.5, weight: .heavy, design: .rounded))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .opacity(showsTopTitle ? 1.0 : 0.0)
                .offset(y: showsTopTitle ? 0 : 4)
                .animation(.easeOut(duration: 0.20), value: showsTopTitle)

            Spacer(minLength: 6)

            if viewModel.isReordering {
                if viewModel.isSavingOrder {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        BreezeHaptics.mediumImpact()
                        Task { await viewModel.commitReorderChanges() }
                    } label: {
                        Text("保存")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(palette.brandPrimary, in: Capsule())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                }
            } else {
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
                        Text("完成")
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .background(palette.brandPrimary, in: Capsule())
                    } else {
                        Image(systemName: "checklist")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                .accessibilityLabel(viewModel.isSelectionMode ? "完成多选" : "批量多选")

                if !viewModel.playlist.isPureLocalPlaylist && !viewModel.isSelectionMode {
                    Button {
                        BreezeHaptics.lightImpact()
                        let rid = viewModel.playlist.specialId.isEmpty
                            ? (viewModel.playlist.globalCollectionId.isEmpty ? viewModel.playlist.id : viewModel.playlist.globalCollectionId)
                            : viewModel.playlist.specialId
                        onOpenComments(ResourceCommentTarget(
                            type: .playlist,
                            resourceId: rid,
                            title: viewModel.playlist.title,
                            subtitle: viewModel.playlist.creatorName,
                            coverUrl: viewModel.effectiveCoverUrl
                        ))
                    } label: {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))
                    .accessibilityLabel("歌单评论")
                }

                Menu {
                    if !viewModel.playlist.isPureLocalPlaylist, let onSharePlaylist {
                        Button("分享歌单", systemImage: "square.and.arrow.up") {
                            onSharePlaylist(viewModel.playlist)
                        }
                    }
                    if viewModel.canEditMetadataAndCover {
                        Button("编辑歌单名称与简介", systemImage: "pencil") {
                            showEditPlaylistSheet = true
                        }
                        Button("自定义 1:1 歌单封面", systemImage: "photo.badge.plus") {
                            showCoverCropSheet = true
                        }
                        if viewModel.hasCustomCoverApplied {
                            Button("一键恢复默认封面", systemImage: "arrow.uturn.backward") {
                                Task { await viewModel.restoreDefaultCover() }
                            }
                        }
                    }
                    if viewModel.isEditablePlaylist && viewModel.mergedSongs.count >= 2 && !viewModel.isSelectionMode {
                        Button("拖拽调整歌曲顺序", systemImage: "line.3.horizontal") {
                            viewModel.enterReorderMode()
                        }
                    }
                    if isMusicDownloadEnabled && !viewModel.displayedSongs.isEmpty {
                        Button("批量下载全部在线曲目", systemImage: "arrow.down.circle") {
                            Task { await viewModel.enqueueDownload(songs: viewModel.displayedSongs) }
                        }
                    }
                    Button("刷新歌单", systemImage: "arrow.clockwise") {
                        Task { await viewModel.loadPlaylist() }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("歌单更多操作")
            }
        }
        .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background {
            if isScrolledPastThreshold && !adaptiveLayout.useTwoPaneDetailLayout {
                ZStack(alignment: .bottom) {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                    Rectangle()
                        .fill(palette.surface.opacity(palette.isDark ? 0.56 : 0.68))
                    Rectangle()
                        .fill(palette.divider.opacity(0.45))
                        .frame(height: 0.5)
                }
                .ignoresSafeArea(edges: .top)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.22), value: isScrolledPastThreshold)
    }
}
