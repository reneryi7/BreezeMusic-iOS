import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Local Drill-Down & File Importer Routing

public enum LocalLibraryDrillDown: Hashable, Sendable {
    case folder(id: String, name: String)
    case artist(normalizedKey: String, name: String)
    case album(normalizedKey: String, name: String)

    public var displayTitle: String {
        switch self {
        case .folder(_, let name), .artist(_, let name), .album(_, let name):
            return name
        }
    }
}

public enum LocalCloudFileImportKind: Sendable {
    case externalMusicFolder
    case externalLyricFolder
    case singleAudioFiles
    case manualLyricForTrack(trackId: String)
    case cloudUploadAudioFiles

    public var allowedContentTypes: [UTType] {
        switch self {
        case .externalMusicFolder, .externalLyricFolder:
            return [.folder]
        case .singleAudioFiles, .cloudUploadAudioFiles:
            var types: [UTType] = [.audio, .mp3, .wav, .mpeg4Audio, .aiff]
            if let flac = UTType(filenameExtension: "flac") { types.append(flac) }
            if let ogg = UTType(filenameExtension: "ogg") { types.append(ogg) }
            if let ape = UTType(filenameExtension: "ape") { types.append(ape) }
            if let dsf = UTType(filenameExtension: "dsf") { types.append(dsf) }
            types.append(.data)
            return types
        case .manualLyricForTrack:
            var types: [UTType] = [.plainText, .text]
            if let lrc = UTType(filenameExtension: "lrc") { types.append(lrc) }
            if let krc = UTType(filenameExtension: "krc") { types.append(krc) }
            types.append(.data)
            return types
        }
    }

    public var allowsMultipleSelection: Bool {
        switch self {
        case .singleAudioFiles, .cloudUploadAudioFiles:
            return true
        case .externalMusicFolder, .externalLyricFolder, .manualLyricForTrack:
            return false
        }
    }
}

// MARK: - LocalAndCloudMusicViewModel

@Observable
@MainActor
public final class LocalAndCloudMusicViewModel {
    private static let defaultTabStorageKey = "breeze_local_cloud_default_tab_v1"

    @ObservationIgnored public let kugouClient: KugouClient
    @ObservationIgnored public let localMusicService: LocalMusicLibraryService
    @ObservationIgnored public let downloadService: MusicDownloadService?
    @ObservationIgnored public let localPlaylistStore: BreezeLocalPlaylistStore

    // Top-level Dual Tab
    public var defaultTab: LocalCloudDefaultTab {
        didSet {
            UserDefaults.standard.set(defaultTab.key, forKey: Self.defaultTabStorageKey)
        }
    }
    public var activeTab: LocalCloudDefaultTab
    public var searchQuery: String = ""

    // Local Library State
    public private(set) var localSnapshot: LocalMusicLibrarySnapshot = LocalMusicLibrarySnapshot()
    public var localPrimaryTab: LocalPrimaryTab = .allSongs
    public var localQualityFilter: LocalQualityFilter = .all
    public var localSortOption: LocalSortOption = .defaultOrder
    public var localDrillDown: LocalLibraryDrillDown?
    public var isLocalSelectionMode: Bool = false
    public var selectedLocalTrackIds: Set<String> = []

    // Cloud Disk State
    public private(set) var isLoggedIn: Bool = false
    public private(set) var cloudSummary: CloudDiskSummary = CloudDiskSummary()
    public private(set) var isCloudLoading: Bool = false
    public private(set) var isCloudDeleting: Bool = false
    public private(set) var cloudErrorMessage: String?
    public var cloudSortOption: CloudDiskSortOption = .latest
    public var isCloudSelectionMode: Bool = false
    public var selectedCloudKvIds: Set<Int64> = []

    // Cloud Upload Queue (6-Step Streaming Chunked / Instant Upload)
    public private(set) var uploadTasks: [CloudUploadTaskItem] = []
    @ObservationIgnored private var uploadJobs: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var uploadSourceURLs: [String: URL] = [:]
    @ObservationIgnored private var uploadLocalTracks: [String: LocalAudioTrack] = [:]
    @ObservationIgnored private var uploadStagedTempURLs: [String: URL] = [:]
    @ObservationIgnored private var cloudCoverFillTask: Task<Void, Never>?

    // Playlists target for mounting local/cloud tracks
    public private(set) var availablePlaylists: [Playlist] = []
    public private(set) var toastMessage: String?

    public init(
        kugouClient: KugouClient,
        localMusicService: LocalMusicLibraryService,
        downloadService: MusicDownloadService? = nil,
        localPlaylistStore: BreezeLocalPlaylistStore? = nil,
        initialTabOverride: LocalCloudDefaultTab? = nil
    ) {
        self.kugouClient = kugouClient
        self.localMusicService = localMusicService
        self.downloadService = downloadService
        self.localPlaylistStore = localPlaylistStore ?? .shared
        let persisted = LocalCloudDefaultTab.fromKey(UserDefaults.standard.string(forKey: Self.defaultTabStorageKey))
        self.defaultTab = persisted
        self.activeTab = initialTabOverride ?? persisted
    }

    // MARK: - Derived Filtered Data

    public var displayedLocalTracks: [LocalAudioTrack] {
        let basePool: [LocalAudioTrack]
        switch localDrillDown {
        case .folder(let fid, _):
            basePool = localSnapshot.tracks.filter { $0.folderId == fid }
        case .artist(let key, _):
            basePool = localSnapshot.tracks.filter { t in
                let list = t.artists.isEmpty ? LocalMusicQueryEngine.splitArtistNames(t.artist) : t.artists
                return list.contains { LocalMusicQueryEngine.normalizeArtistKey($0) == key }
            }
        case .album(let key, _):
            basePool = localSnapshot.tracks.filter { LocalMusicQueryEngine.normalizeAlbumKey($0.album) == key }
        case nil:
            basePool = localSnapshot.tracks
        }
        return LocalMusicQueryEngine.filterAndSortTracks(
            basePool,
            folderId: nil,
            qualityFilter: localQualityFilter,
            sortOption: localSortOption,
            searchQuery: searchQuery
        )
    }

    public var localArtistGroups: [LocalArtistGroup] {
        LocalMusicQueryEngine.groupByArtists(
            localSnapshot.tracks,
            qualityFilter: localQualityFilter,
            sortOption: localSortOption,
            searchQuery: searchQuery
        )
    }

    public var localAlbumGroups: [LocalAlbumGroup] {
        LocalMusicQueryEngine.groupByAlbums(
            localSnapshot.tracks,
            qualityFilter: localQualityFilter,
            sortOption: localSortOption,
            searchQuery: searchQuery
        )
    }

    public var displayedCloudItems: [CloudSongItem] {
        CloudDiskQueryEngine.filterAndSort(cloudSummary.songs, searchQuery: searchQuery, sortOption: cloudSortOption)
    }

    public var selectedLocalSongs: [Song] {
        displayedLocalTracks.filter { selectedLocalTrackIds.contains($0.id) }.map { $0.toSong() }
    }

    public var selectedCloudItems: [CloudSongItem] {
        displayedCloudItems.filter { selectedCloudKvIds.contains($0.kvId) }
    }

    // MARK: - Lifecycle Hydration

    public func hydrate() async {
        await localMusicService.setCallbacks(
            onSnapshotChanged: { [weak self] snap in
                Task { @MainActor in self?.localSnapshot = snap }
            },
            onScanProgressChanged: { [weak self] prog in
                Task { @MainActor in self?.localSnapshot.scanProgress = prog }
            }
        )
        localSnapshot = await localMusicService.currentSnapshot()
        let acc = await kugouClient.sessionManager.currentAccountState()
        isLoggedIn = (acc.auth == .ready && acc.currentId != nil)
        await refreshAvailablePlaylists()
        if isLoggedIn && cloudSummary.songs.isEmpty {
            await loadCloudDisk(force: false)
        }
    }

    public func refreshAvailablePlaylists() async {
        var list = localPlaylistStore.pureLocalPlaylists
        if isLoggedIn, let cloud = try? await kugouClient.playlistsAndAssets.fetchUserPlaylists() {
            list = cloud + list
        }
        availablePlaylists = list
    }

    // MARK: - Local Library Actions (100% Offline Capable)

    public func scanSharedDocuments() async {
        _ = await localMusicService.scanSharedDocumentsFolder()
        localSnapshot = await localMusicService.currentSnapshot()
        toastMessage = "已扫描「文件 / 微风音乐」共享目录（共 \(localSnapshot.summary.totalCount) 首）"
    }

    public func rescanAllLocalFolders() async {
        await localMusicService.rescanAllFolders()
        localSnapshot = await localMusicService.currentSnapshot()
        toastMessage = "已完成全部本地目录增量扫描（\(localSnapshot.summary.totalCount) 首）"
    }

    public func handleFileImportResult(_ result: Result<[URL], Error>, kind: LocalCloudFileImportKind) async {
        switch result {
        case .failure(let error):
            toastMessage = "文件选择取消或失败：\(error.localizedDescription)"
        case .success(let urls):
            guard !urls.isEmpty else { return }
            switch kind {
            case .externalMusicFolder:
                do {
                    let folder = try await localMusicService.addExternalMusicFolder(folderURL: urls[0])
                    localSnapshot = await localMusicService.currentSnapshot()
                    toastMessage = "已授权并扫描「\(folder.displayName)」（\(folder.trackCount) 首）"
                } catch {
                    toastMessage = "导入外部音乐目录失败：\(error.localizedDescription)"
                }

            case .externalLyricFolder:
                do {
                    let lf = try await localMusicService.addExternalLyricFolder(folderURL: urls[0])
                    localSnapshot = await localMusicService.currentSnapshot()
                    toastMessage = "已绑定歌词目录「\(lf.displayName)」（\(lf.lyricFileCount) 个歌词文件）"
                } catch {
                    toastMessage = "绑定外部歌词目录失败：\(error.localizedDescription)"
                }

            case .singleAudioFiles:
                var imported = 0
                for url in urls {
                    if (try? await localMusicService.importSingleAudioFile(sourceURL: url, copyIntoDocumentsIfExternal: true)) != nil {
                        imported += 1
                    }
                }
                localSnapshot = await localMusicService.currentSnapshot()
                toastMessage = imported > 0 ? "成功导入 \(imported) 首本地音频" : "未检测到支持的音频格式"

            case .manualLyricForTrack(let trackId):
                let url = urls[0]
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                // Copy selected lyric into Application Support/Lyrics so it remains readable across restarts
                let copiedURL = copyLyricToManagedSandbox(sourceURL: url, trackId: trackId) ?? url
                await localMusicService.bindManualLyric(trackId: trackId, lyricURL: copiedURL)
                localSnapshot = await localMusicService.currentSnapshot()
                toastMessage = "已为该曲目绑定本地歌词：\(url.lastPathComponent)"

            case .cloudUploadAudioFiles:
                enqueueCloudUpload(fromFileURLs: urls)
            }
        }
    }

    public func removeLocalMusicFolder(_ folderId: String) async {
        await localMusicService.removeMusicFolder(folderId: folderId)
        localSnapshot = await localMusicService.currentSnapshot()
        toastMessage = "已移除该本地音乐目录"
    }

    public func removeLocalLyricFolder(_ folderId: String) async {
        await localMusicService.removeLyricFolder(folderId: folderId)
        localSnapshot = await localMusicService.currentSnapshot()
        toastMessage = "已移除外部歌词目录"
    }

    public func mountSongsToPlaylist(_ songs: [Song], target: Playlist) async {
        guard !songs.isEmpty else { return }
        if target.isPureLocalPlaylist {
            let added = localPlaylistStore.attachTracks(songs, to: target)
            toastMessage = "已加入纯本地歌单「\(target.title)」（新增 \(added) 首）"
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
            toastMessage = "已将 \(localAdded) 首本地曲目挂载至「\(target.title)」（零上传）"
        } else if cloudAdded > 0 {
            toastMessage = "已将 \(cloudAdded) 首云盘曲目加入「\(target.title)」"
        } else {
            toastMessage = "未能添加所选曲目"
        }
    }

    // MARK: - Personal Cloud Disk Actions

    public func loadCloudDisk(force: Bool = false) async {
        let acc = await kugouClient.sessionManager.currentAccountState()
        isLoggedIn = (acc.auth == .ready && acc.currentId != nil)
        guard isLoggedIn else { return }
        if isCloudLoading && !force { return }

        isCloudLoading = true
        cloudErrorMessage = nil
        do {
            let full = try await kugouClient.cloudDisk.fetchAllUserCloudDisk(
                pageSize: 100,
                enrichMetadata: true,
                onPageLoaded: { [weak self] partial in
                    let viewModel = self
                    await MainActor.run {
                        viewModel?.cloudSummary = partial
                    }
                }
            )
            cloudSummary = full
            scheduleCloudCoverBackfill(for: full.songs)
        } catch {
            if cloudSummary.songs.isEmpty {
                cloudErrorMessage = error.localizedDescription
            } else {
                toastMessage = "云盘刷新提示：\(error.localizedDescription)"
            }
        }
        isCloudLoading = false
    }

    private func scheduleCloudCoverBackfill(for items: [CloudSongItem]) {
        cloudCoverFillTask?.cancel()
        let missingCount = items.filter { $0.coverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        guard missingCount > 0 else { return }
        let repo = kugouClient.cloudDisk
        cloudCoverFillTask = Task { [weak self] in
            await repo.fillMissingCloudDiskCovers(items: items, maxBatchCount: 40) { patches in
                guard !patches.isEmpty else { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    var updated = self.cloudSummary.songs
                    var changed = false
                    for idx in updated.indices {
                        let key = updated[idx].hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        guard let patch = patches[key] else { continue }
                        if !patch.coverUrl.isEmpty && updated[idx].coverUrl != patch.coverUrl {
                            updated[idx].coverUrl = patch.coverUrl
                            changed = true
                        }
                        if updated[idx].album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           !patch.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            updated[idx].album = patch.album
                            changed = true
                        }
                    }
                    if changed {
                        self.cloudSummary.songs = updated
                    }
                }
            }
        }
    }

    /// Dual-source upload path A: Upload selected tracks directly from Local Music Library.
    public func enqueueCloudUpload(fromLocalTracks tracks: [LocalAudioTrack]) {
        guard isLoggedIn else {
            toastMessage = "请先登录酷狗账号后再上传至音乐云盘"
            return
        }
        guard !tracks.isEmpty else { return }
        var enqueued = 0
        for track in tracks {
            let url: URL
            if track.uri.hasPrefix("/") {
                url = URL(fileURLWithPath: track.uri)
            } else {
                url = URL(string: track.uri) ?? URL(fileURLWithPath: track.uri)
            }
            let taskId = "cu_\(Int64(Date().timeIntervalSince1970 * 1000))_\(UUID().uuidString.prefix(6))"
            let item = CloudUploadTaskItem(
                taskId: taskId,
                sourceUri: track.uri,
                fileName: track.fileName,
                title: track.title,
                artist: track.artist,
                extName: track.format.lowercased(),
                fileSizeBytes: track.fileSizeBytes,
                durationMs: track.durationMs,
                bitrateKbps: track.bitrateKbps,
                stage: .queued,
                localCoverFilePath: track.coverFilePath
            )
            uploadTasks.insert(item, at: 0)
            uploadSourceURLs[taskId] = url
            uploadLocalTracks[taskId] = track
            startUploadJob(taskId: taskId, item: item, fileURL: url, localTrack: track)
            enqueued += 1
        }
        if enqueued > 0 {
            activeTab = .cloud
            toastMessage = "已将 \(enqueued) 首本地歌曲加入云盘上传队列"
        }
    }

    /// Dual-source upload path B: Upload audio files chosen via iOS Files App (`fileImporter`) without blocking `@MainActor`.
    public func enqueueCloudUpload(fromFileURLs urls: [URL]) {
        guard isLoggedIn else {
            toastMessage = "请先登录酷狗账号后再上传至音乐云盘"
            return
        }
        guard !urls.isEmpty else { return }
        activeTab = .cloud
        toastMessage = "正在后台准备 \(urls.count) 个上传文件…"

        Task { [weak self] in
            guard let self else { return }
            let stagedItems = await Task.detached(priority: .userInitiated) { () -> [(URL, String, ParsedLocalAudioMetadata, Int64, String, String)] in
                var results: [(URL, String, ParsedLocalAudioMetadata, Int64, String, String)] = []
                for rawURL in urls {
                    let accessed = rawURL.startAccessingSecurityScopedResource()
                    defer { if accessed { rawURL.stopAccessingSecurityScopedResource() } }
                    guard let stagedURL = Self.stageExternalAudioForUploadStatic(sourceURL: rawURL) else { continue }
                    let meta = LocalAudioMetadataParser.parseSync(url: stagedURL)
                    let size = (try? FileManager.default.attributesOfItem(atPath: stagedURL.path)[.size] as? NSNumber)?.int64Value ?? 0
                    let taskId = "cu_\(Int64(Date().timeIntervalSince1970 * 1000))_\(UUID().uuidString.prefix(6))"
                    var coverPath = ""
                    if let coverBytes = meta.coverBytes, !coverBytes.isEmpty {
                        coverPath = CloudUploadedCoverStore.saveCoverBytes(coverBytes, forKeys: [taskId])
                    }
                    results.append((stagedURL, rawURL.lastPathComponent, meta, size, taskId, coverPath))
                }
                return results
            }.value

            var enqueued = 0
            for (stagedURL, originalName, meta, size, taskId, coverPath) in stagedItems {
                let item = CloudUploadTaskItem(
                    taskId: taskId,
                    sourceUri: stagedURL.absoluteString,
                    fileName: originalName,
                    title: meta.title.isEmpty ? stripKnownAudioFileExtension(originalName) : meta.title,
                    artist: meta.artist,
                    extName: meta.format.lowercased(),
                    fileSizeBytes: size,
                    durationMs: meta.durationMs,
                    bitrateKbps: meta.bitrateKbps,
                    stage: .queued,
                    localCoverFilePath: coverPath
                )
                self.uploadTasks.insert(item, at: 0)
                self.uploadSourceURLs[taskId] = stagedURL
                self.uploadStagedTempURLs[taskId] = stagedURL
                self.startUploadJob(taskId: taskId, item: item, fileURL: stagedURL, localTrack: nil)
                enqueued += 1
            }
            self.toastMessage = enqueued > 0
                ? "已添加 \(enqueued) 个文件至云盘上传队列"
                : "未能读取所选音频文件"
        }
    }

    private func startUploadJob(
        taskId: String,
        item: CloudUploadTaskItem,
        fileURL: URL,
        localTrack: LocalAudioTrack?
    ) {
        let client = kugouClient
        let localService = localMusicService
        let onUploadProgress: KugouCloudDiskRepository.UploadProgressCallback = { [weak self] stage, progress, uploadedBytes, uploadedParts, totalParts in
            let viewModel = self
            Task { @MainActor in
                viewModel?.updateUploadTask(taskId: taskId) { t in
                    t.stage = stage
                    t.progress = progress
                    t.uploadedBytes = uploadedBytes
                    t.uploadedParts = uploadedParts
                    t.totalParts = totalParts
                }
            }
        }
        let job = Task { [weak self] in
            var scopedFolderURL: URL?
            var effectiveFileURL = fileURL
            if let localTrack, let resolved = await localService.resolvePlayableURL(for: localTrack) {
                effectiveFileURL = resolved.url
                scopedFolderURL = resolved.scopedFolderURL
            }
            let accessed = scopedFolderURL?.startAccessingSecurityScopedResource() ?? false
            defer {
                if accessed { scopedFolderURL?.stopAccessingSecurityScopedResource() }
            }

            do {
                let result = try await client.cloudDisk.uploadUserCloudTrack(
                    fileURL: effectiveFileURL,
                    fileName: item.fileName,
                    extName: item.extName,
                    title: item.title,
                    artist: item.artist,
                    durationMs: item.durationMs,
                    bitrateKbps: item.bitrateKbps,
                    autoMatch: true,
                    onProgress: onUploadProgress
                )
                let coverKeys = [result.hash, result.localMd5, result.hashStd].filter { !$0.isEmpty }
                if !coverKeys.isEmpty {
                    let existingCover = localTrack?.coverFilePath.isEmpty == false
                        ? localTrack!.coverFilePath
                        : item.localCoverFilePath
                    let audioFileForCover = effectiveFileURL
                    let savedCover = await Task.detached(priority: .utility) { () -> String in
                        if !existingCover.isEmpty {
                            let copied = CloudUploadedCoverStore.copyCoverFile(at: existingCover, forKeys: coverKeys)
                            if !copied.isEmpty { return copied }
                        }
                        let meta = LocalAudioMetadataParser.parseSync(url: audioFileForCover)
                        if let bytes = meta.coverBytes, !bytes.isEmpty {
                            return CloudUploadedCoverStore.saveCoverBytes(bytes, forKeys: coverKeys)
                        }
                        return ""
                    }.value
                    if !savedCover.isEmpty {
                        self?.updateUploadTask(taskId: taskId) { t in
                            t.localCoverFilePath = savedCover
                        }
                    }
                }
                self?.updateUploadTask(taskId: taskId) { t in
                    t.stage = result.instantUpload ? .instantCompleted : .completed
                    t.progress = 1.0
                    t.isInstantUpload = result.instantUpload
                    t.matchedOfficialTrack = result.matchedOfficial
                    t.errorMessage = nil
                }
                self?.uploadJobs.removeValue(forKey: taskId)
                self?.cleanupStagedTempUploadFile(forTaskId: taskId)
                await self?.loadCloudDisk(force: true)
            } catch is CancellationError {
                self?.updateUploadTask(taskId: taskId) { t in
                    t.stage = .cancelled
                    t.errorMessage = "已取消"
                }
                self?.uploadJobs.removeValue(forKey: taskId)
            } catch {
                self?.updateUploadTask(taskId: taskId) { t in
                    t.stage = .failed
                    t.errorMessage = error.localizedDescription
                }
                self?.uploadJobs.removeValue(forKey: taskId)
            }
        }
        uploadJobs[taskId] = job
    }

    public func cancelUploadTask(_ taskId: String) {
        uploadJobs.removeValue(forKey: taskId)?.cancel()
        updateUploadTask(taskId: taskId) { t in
            if t.stage.isActive {
                t.stage = .cancelled
                t.errorMessage = "已取消"
            }
        }
    }

    public func cancelAllUploads() {
        let jobs = uploadJobs
        uploadJobs.removeAll()
        for (_, job) in jobs { job.cancel() }
        for idx in uploadTasks.indices where uploadTasks[idx].stage.isActive {
            uploadTasks[idx].stage = .cancelled
            uploadTasks[idx].errorMessage = "已取消"
        }
    }

    public func retryUploadTask(_ taskId: String) {
        guard let task = uploadTasks.first(where: { $0.taskId == taskId }),
              let url = uploadSourceURLs[taskId] else { return }
        updateUploadTask(taskId: taskId) { t in
            t.stage = .queued
            t.progress = 0
            t.errorMessage = nil
        }
        startUploadJob(taskId: taskId, item: task, fileURL: url, localTrack: uploadLocalTracks[taskId])
    }

    public func clearFinishedUploads() {
        let finishedIds = uploadTasks.filter { !$0.stage.isActive }.map(\.taskId)
        for id in finishedIds {
            cleanupStagedTempUploadFile(forTaskId: id)
            uploadSourceURLs.removeValue(forKey: id)
            uploadLocalTracks.removeValue(forKey: id)
        }
        uploadTasks.removeAll { !$0.stage.isActive }
    }

    /// 30-item chunked cloud deletion aligned with `KugouCloudDiskRepository.deleteUserCloudSongsBatchDetailed`.
    public func deleteSelectedCloudSongs(_ items: [CloudSongItem]) async {
        guard !items.isEmpty, !isCloudDeleting else { return }
        isCloudDeleting = true
        defer { isCloudDeleting = false }

        do {
            let res = try await kugouClient.cloudDisk.deleteUserCloudSongsBatchDetailed(
                items: items,
                batchSize: KugouCloudDiskRepository.deleteMaxBatchSize
            )
            if !res.deletedKvIds.isEmpty {
                cloudSummary.songs.removeAll { res.deletedKvIds.contains($0.kvId) }
                cloudSummary.totalCount = max(0, cloudSummary.songs.count)
                selectedCloudKvIds.subtract(res.deletedKvIds)
                if selectedCloudKvIds.isEmpty { isCloudSelectionMode = false }
            }
            if res.allSucceeded {
                BreezeHaptics.success()
                toastMessage = "已从云盘删除 \(res.deletedKvIds.count) 首歌曲"
            } else {
                toastMessage = res.errorMessage ?? "已删除 \(res.deletedKvIds.count) 首，失败 \(res.failedKvIds.count) 首"
            }
        } catch {
            toastMessage = error.localizedDescription
        }
    }

    public func downloadCloudSongs(_ items: [CloudSongItem]) async {
        guard let downloadService else {
            toastMessage = "当前环境未配置下载服务"
            return
        }
        let songs = items.map { $0.toSong() }
        let results = await downloadService.enqueueBatch(songs: songs)
        if case .permissionDenied(let reason) = results.first {
            toastMessage = reason
            return
        }
        let okCount = results.filter {
            if case .enqueued = $0 { return true }
            return false
        }.count
        toastMessage = okCount > 0 ? "已加入下载队列（\(okCount) 首云盘原文件）" : "所选云盘歌曲已在下载队列中"
    }

    public func clearToast() {
        toastMessage = nil
    }

    private func updateUploadTask(taskId: String, mutate: (inout CloudUploadTaskItem) -> Void) {
        guard let idx = uploadTasks.firstIndex(where: { $0.taskId == taskId }) else { return }
        mutate(&uploadTasks[idx])
    }

    private nonisolated static func stageExternalAudioForUploadStatic(sourceURL: URL) -> URL? {
        let dir = AtomicFileStore.resolveDirectoryURL(for: .caches(subdirectory: "cloud_upload_staging"))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = SecurityGuards.sanitizeFilename(sourceURL.lastPathComponent)
        let target = dir.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(safeName)")
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.copyItem(at: sourceURL, to: target)
            return target
        } catch {
            return nil
        }
    }

    private func cleanupStagedTempUploadFile(forTaskId taskId: String) {
        if let staged = uploadStagedTempURLs.removeValue(forKey: taskId) {
            try? FileManager.default.removeItem(at: staged)
        }
    }

    private func copyLyricToManagedSandbox(sourceURL: URL, trackId: String) -> URL? {
        let dir = AtomicFileStore.resolveDirectoryURL(for: .applicationSupport(subdirectory: "BreezeMusic/ManualLyrics"))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = sourceURL.pathExtension.isEmpty ? "lrc" : sourceURL.pathExtension.lowercased()
        let safeToken = SecurityGuards.sanitizeStagingToken(trackId)
        let dest = dir.appendingPathComponent("\(safeToken).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.copyItem(at: sourceURL, to: dest)
            return dest
        } catch {
            return nil
        }
    }
}

// MARK: - LocalAndCloudMusicView

/// 无边框「本地 / 云盘」双页切换中心：记住用户默认首开页、支持未登录完全离线本地曲库、
/// Files 共享目录扫描 + Security-Scoped Bookmark 外部目录与歌词目录授权、双源云盘 6 步上传与 4 曲视口队列、30 首分批删除。
public struct LocalAndCloudMusicView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.dismiss) private var dismiss

    @Bindable public var viewModel: LocalAndCloudMusicViewModel
    public let currentPlayingSong: Song?
    public let isPlaying: Bool
    public let isMusicDownloadEnabled: Bool
    public let isLocalFilesPermissionEnabled: () -> Bool
    public let onPlaySongs: ([Song], Int) -> Void
    public let onPlayNext: ([Song]) -> Void
    public let onOpenLogin: () -> Void
    public let onOpenComments: (ResourceCommentTarget) -> Void

    @State private var showSearchBar = false
    @State private var activeImportKind: LocalCloudFileImportKind?
    @State private var isImporterPresented = false
    @State private var actionSheetSong: Song?
    @State private var addToPlaylistSongs: [Song]?
    @State private var showCreatePlaylistSheet = false
    @State private var showLocalUploadPickerSheet = false
    @State private var pendingCloudDeleteItems: [CloudSongItem]?

    public init(
        viewModel: LocalAndCloudMusicViewModel,
        currentPlayingSong: Song? = nil,
        isPlaying: Bool = false,
        isMusicDownloadEnabled: Bool = false,
        isLocalFilesPermissionEnabled: @escaping () -> Bool = { true },
        onPlaySongs: @escaping ([Song], Int) -> Void,
        onPlayNext: @escaping ([Song]) -> Void = { _ in },
        onOpenLogin: @escaping () -> Void = {},
        onOpenComments: @escaping (ResourceCommentTarget) -> Void = { _ in }
    ) {
        self.viewModel = viewModel
        self.currentPlayingSong = currentPlayingSong
        self.isPlaying = isPlaying
        self.isMusicDownloadEnabled = isMusicDownloadEnabled
        self.isLocalFilesPermissionEnabled = isLocalFilesPermissionEnabled
        self.onPlaySongs = onPlaySongs
        self.onPlayNext = onPlayNext
        self.onOpenLogin = onOpenLogin
        self.onOpenComments = onOpenComments
    }

    public var body: some View {
        BreezeStageBackground {
            ZStack(alignment: .bottom) {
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

                        Spacer()

                        borderlessTopSegmentSwitcher

                        Spacer()

                        Button {
                            BreezeHaptics.lightImpact()
                            withAnimation(BreezeMotion.categoryContent) {
                                showSearchBar.toggle()
                                if !showSearchBar { viewModel.searchQuery = "" }
                            }
                        } label: {
                            Image(systemName: showSearchBar ? "xmark" : "magnifyingglass")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                                .frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.90))

                        Menu {
                            Section(breezeText("默认首开页面", "Default Tab", isEnglish: isEnglish)) {
                                ForEach(LocalCloudDefaultTab.allCases, id: \.self) { tab in
                                    Button {
                                        viewModel.defaultTab = tab
                                        BreezeHaptics.selection()
                                    } label: {
                                        HStack {
                                            Text(breezeText("默认进入\(tab.label)", "Default: \(tab == .local ? "Local Music" : "Cloud Disk")", isEnglish: isEnglish))
                                            if viewModel.defaultTab == tab { Image(systemName: "checkmark") }
                                        }
                                    }
                                }
                            }

                            if viewModel.activeTab == .local {
                                Section(breezeText("本地扫描与导入", "Local Scan & Import", isEnglish: isEnglish)) {
                                    Button(breezeText("扫描「文件 / 微风音乐」目录", "Scan Files / BreezeMusic", isEnglish: isEnglish), systemImage: "arrow.clockwise") {
                                        Task { await viewModel.scanSharedDocuments() }
                                    }
                                    Button(breezeText("添加外部音乐目录 (Bookmark)", "Add External Music Folder", isEnglish: isEnglish), systemImage: "folder.badge.plus") {
                                        triggerFileImporter(.externalMusicFolder)
                                    }
                                    Button(breezeText("添加独立 .lrc / .krc 歌词目录", "Add External Lyric Folder", isEnglish: isEnglish), systemImage: "captions.bubble") {
                                        triggerFileImporter(.externalLyricFolder)
                                    }
                                    Button(breezeText("导入单个或多个音频文件", "Import Audio Files", isEnglish: isEnglish), systemImage: "doc.badge.plus") {
                                        triggerFileImporter(.singleAudioFiles)
                                    }
                                    Button(breezeText("重新增量扫描全部目录", "Rescan All Folders", isEnglish: isEnglish), systemImage: "arrow.triangle.2.circlepath") {
                                        Task { await viewModel.rescanAllLocalFolders() }
                                    }
                                }
                            } else {
                                Section(breezeText("云盘管理", "Cloud Disk", isEnglish: isEnglish)) {
                                    Button(breezeText("从本地曲库上传至云盘", "Upload from Local Library", isEnglish: isEnglish), systemImage: "icloud.and.arrow.up") {
                                        showLocalUploadPickerSheet = true
                                    }
                                    Button(breezeText("从系统「文件」App 上传", "Upload from Files App", isEnglish: isEnglish), systemImage: "folder") {
                                        triggerFileImporter(.cloudUploadAudioFiles)
                                    }
                                    Button(breezeText("刷新云盘列表", "Refresh Cloud Disk", isEnglish: isEnglish), systemImage: "arrow.clockwise") {
                                        Task { await viewModel.loadCloudDisk(force: true) }
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 16.5, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                                .frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                        }
                    }
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 6)

                    VStack(spacing: 10) {
                        if showSearchBar {
                            searchFieldRow
                                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                                .padding(.top, 4)
                        }

                        if viewModel.activeTab == .local {
                            localMusicTabBody
                        } else {
                            cloudDiskTabBody
                        }
                    }
                }

                if viewModel.activeTab == .local && viewModel.isLocalSelectionMode {
                    localBatchFloatingDock
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                } else if viewModel.activeTab == .cloud && viewModel.isCloudSelectionMode {
                    cloudBatchFloatingDock
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await viewModel.hydrate()
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: activeImportKind?.allowedContentTypes ?? [.audio],
            allowsMultipleSelection: activeImportKind?.allowsMultipleSelection ?? false
        ) { result in
            guard let kind = activeImportKind else { return }
            activeImportKind = nil
            Task { await viewModel.handleFileImportResult(result, kind: kind) }
        }
        .sheet(item: $actionSheetSong) { song in
            SongActionSheet(
                song: song,
                isFavorite: song.isFavorite,
                isMusicDownloadEnabled: isMusicDownloadEnabled,
                onPlayNow: {
                    if song.isLocalSong {
                        let list = viewModel.displayedLocalTracks.map { $0.toSong() }
                        let idx = list.firstIndex(where: { BreezeLibraryFormatters.isSameSong($0, song) }) ?? 0
                        onPlaySongs(list, idx)
                    } else {
                        let list = viewModel.displayedCloudItems.map { $0.toSong() }
                        let idx = list.firstIndex(where: { BreezeLibraryFormatters.isSameSong($0, song) }) ?? 0
                        onPlaySongs(list, idx)
                    }
                },
                onPlayNext: { onPlayNext([song]) },
                onAddToPlaylist: { addToPlaylistSongs = [song] },
                onOpenComments: song.isLocalSong ? nil : {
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
                onDownloadSong: (isMusicDownloadEnabled && song.isCloudSong) ? {
                    if let cloudItem = viewModel.displayedCloudItems.first(where: { $0.kvId == song.cloudKvId }) {
                        Task { await viewModel.downloadCloudSongs([cloudItem]) }
                    }
                } : nil,
                onBindLocalLyric: song.isLocalSong ? {
                    triggerFileImporter(.manualLyricForTrack(trackId: song.localTrackId))
                } : nil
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
                    playlists: viewModel.availablePlaylists,
                    onSelectPlaylist: { target in
                        Task { await viewModel.mountSongsToPlaylist(songs, target: target) }
                    },
                    onCreateNewPlaylist: { showCreatePlaylistSheet = true }
                )
            }
        }
        .sheet(isPresented: $showCreatePlaylistSheet) {
            CreateOrEditPlaylistSheet(canCreateCloudPlaylist: viewModel.isLoggedIn, defaultScope: .pureLocal) { title, desc, scope in
                if scope == .pureLocal {
                    _ = viewModel.localPlaylistStore.createPureLocalPlaylist(title: title, description: desc)
                    await viewModel.refreshAvailablePlaylists()
                    return true
                }
                let lid = (try? await viewModel.kugouClient.playlistsAndAssets.createPlaylist(name: title, isPrivate: false)) ?? 0
                if lid > 0 {
                    await viewModel.refreshAvailablePlaylists()
                    return true
                }
                return false
            }
        }
        .sheet(isPresented: $showLocalUploadPickerSheet) {
            LocalTracksCloudUploadPickerSheet(
                tracks: viewModel.localSnapshot.tracks,
                onConfirmUpload: { selected in
                    viewModel.enqueueCloudUpload(fromLocalTracks: selected)
                }
            )
        }
        .confirmationDialog(
            "确认从个人音乐云盘永久删除所选 \(pendingCloudDeleteItems?.count ?? 0) 首歌曲？",
            isPresented: Binding(
                get: { pendingCloudDeleteItems != nil },
                set: { if !$0 { pendingCloudDeleteItems = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let items = pendingCloudDeleteItems {
                Button("删除 \(items.count) 首云盘曲目（每 30 首分批提交）", role: .destructive) {
                    let targets = items
                    pendingCloudDeleteItems = nil
                    Task { await viewModel.deleteSelectedCloudSongs(targets) }
                }
            }
            Button("取消", role: .cancel) { pendingCloudDeleteItems = nil }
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
                        try? await Task.sleep(for: .seconds(2.4))
                        viewModel.clearToast()
                    }
            }
        }
    }

    // MARK: - Top Borderless Segmented Switcher

    private var borderlessTopSegmentSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(LocalCloudDefaultTab.allCases, id: \.self) { tab in
                let selected = viewModel.activeTab == tab
                Button {
                    BreezeHaptics.selection()
                    withAnimation(BreezeMotion.coplanarTab) {
                        viewModel.activeTab = tab
                    }
                    if tab == .cloud && viewModel.isLoggedIn && viewModel.cloudSummary.songs.isEmpty {
                        Task { await viewModel.loadCloudDisk(force: false) }
                    }
                } label: {
                    Text(tab.label)
                        .breezeFont(.titleSmall)
                        .foregroundStyle(selected ? .white : palette.textSecondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(selected ? palette.cyanAccent : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(palette.elevatedCardSurface, in: Capsule())
    }

    private var searchFieldRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.textTertiary)
            TextField(viewModel.activeTab == .local ? "搜索本地曲名、歌手、专辑或目录" : "搜索云盘曲目、歌手或格式", text: $viewModel.searchQuery)
                .breezeFont(.bodyMedium)
            if !viewModel.searchQuery.isEmpty {
                Button { viewModel.searchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Tab 1: Local Music Library (100% Offline Ready + 120Hz Drag Range Select)

    private static let localDragSelectSpaceName = "local_music_drag_select_space"
    private static let cloudDragSelectSpaceName = "cloud_disk_drag_select_space"

    private var localMusicTabBody: some View {
        let canDragSelect = viewModel.isLocalSelectionMode
            && (viewModel.localDrillDown != nil || viewModel.localPrimaryTab == .allSongs)
        let orderedLocalKeys = viewModel.displayedLocalTracks.map(\.id)

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    localSummaryAndImportCard

                    if viewModel.localSnapshot.scanProgress.isScanning {
                        HStack(spacing: 10) {
                            ProgressView()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(viewModel.localSnapshot.scanProgress.message.isEmpty ? "正在扫描本地音频…" : viewModel.localSnapshot.scanProgress.message)
                                    .breezeFont(.labelLarge)
                                    .foregroundStyle(palette.textPrimary)
                                Text("已检索 \(viewModel.localSnapshot.scanProgress.scannedFiles) 个文件 · 已入库 \(viewModel.localSnapshot.scanProgress.importedTracks) 首")
                                    .breezeFont(.labelSmall)
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(palette.cyanAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    // Drill-down header or primary 4-dimension tab bar
                    if let drill = viewModel.localDrillDown {
                        HStack(spacing: 10) {
                            Button {
                                withAnimation(BreezeMotion.categoryContent) {
                                    viewModel.localDrillDown = nil
                                }
                            } label: {
                                Label("返回", systemImage: "chevron.left")
                                    .breezeFont(.labelLarge)
                                    .foregroundStyle(palette.brandPrimary)
                            }
                            .buttonStyle(.plain)
                            Text(drill.displayTitle)
                                .breezeFont(.titleMedium)
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                            Spacer()
                        }
                    } else {
                        let localTabs: [BreezeSlidingCategoryTabItem<LocalPrimaryTab>] = LocalPrimaryTab.allCases.map { tab in
                            BreezeSlidingCategoryTabItem(key: tab, label: tab.label, accentColor: palette.cyanAccent)
                        }
                        BreezeSlidingCategoryTabs(
                            tabs: localTabs,
                            selectedKey: viewModel.localPrimaryTab,
                            scrollable: true,
                            onSelectTab: { tab in
                                withAnimation(BreezeMotion.categoryContent) {
                                    viewModel.localPrimaryTab = tab
                                }
                            }
                        )
                    }

                    // Quality filter chips & sort / multi-select tools
                    localFilterAndSortToolbar

                    if canDragSelect && !viewModel.displayedLocalTracks.isEmpty {
                        BreezeDragRangeSelectHintBanner(
                            accentColor: palette.cyanAccent,
                            selectedCount: viewModel.selectedLocalTrackIds.count,
                            totalCount: viewModel.displayedLocalTracks.count
                        )
                    }

                    if viewModel.localDrillDown != nil || viewModel.localPrimaryTab == .allSongs {
                        localTrackListContent
                    } else if viewModel.localPrimaryTab == .folders {
                        localFoldersContent
                    } else if viewModel.localPrimaryTab == .artists {
                        localArtistsContent
                    } else {
                        localAlbumsContent
                    }
                }
                .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                .padding(.top, 6)
                .padding(.bottom, viewModel.isLocalSelectionMode ? 140 : 120)
            }
            .breezeDragRangeSelectHost(
                isSelectionMode: canDragSelect,
                orderedKeys: orderedLocalKeys,
                selectedKeys: viewModel.selectedLocalTrackIds,
                coordinateSpaceName: Self.localDragSelectSpaceName,
                scrollProxy: proxy,
                onSelectionChanged: { next in
                    viewModel.selectedLocalTrackIds = next
                }
            )
            .refreshable {
                await viewModel.rescanAllLocalFolders()
            }
        }
    }

    private var localSummaryAndImportCard: some View {
        let sum = viewModel.localSnapshot.summary
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("本机无损曲库 · 离线可用")
                        .breezeFont(.titleLarge)
                        .foregroundStyle(palette.textPrimary)
                    Text("共 \(sum.totalCount) 首 · Hi-Res \(sum.hiResCount) · 无损 \(sum.losslessCount) · \(LocalMusicQueryEngine.formatBytes(sum.totalBytes))")
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                }
                Spacer()
                if sum.lyricFolderCount > 0 {
                    BreezeQualityBadge(text: "\(sum.lyricFolderCount) 歌词目录", color: palette.cyanAccent)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    compactActionPill(icon: "doc.text.magnifyingglass", title: "扫描微风共享目录", tint: palette.cyanAccent) {
                        Task { await viewModel.scanSharedDocuments() }
                    }
                    compactActionPill(icon: "folder.badge.plus", title: "添加音乐目录", tint: palette.brandPrimary) {
                        triggerFileImporter(.externalMusicFolder)
                    }
                    compactActionPill(icon: "captions.bubble", title: "添加歌词目录", tint: palette.violetAccent) {
                        triggerFileImporter(.externalLyricFolder)
                    }
                    compactActionPill(icon: "plus.circle", title: "导入音频文件", tint: palette.mintAccent) {
                        triggerFileImporter(.singleAudioFiles)
                    }
                }
            }
        }
        .padding(14)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var localFilterAndSortToolbar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(LocalQualityFilter.allCases, id: \.self) { filter in
                        let active = viewModel.localQualityFilter == filter
                        Button {
                            BreezeHaptics.selection()
                            viewModel.localQualityFilter = filter
                        } label: {
                            Text(filter.label)
                                .breezeFont(.labelMedium)
                                .foregroundStyle(active ? .white : palette.textSecondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(active ? palette.cyanAccent : palette.elevatedCardSurface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Menu {
                ForEach(LocalSortOption.allCases, id: \.self) { opt in
                    Button {
                        viewModel.localSortOption = opt
                    } label: {
                        HStack {
                            Text(opt.label)
                            if viewModel.localSortOption == opt { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(palette.elevatedCardSurface, in: Circle())
            }

            if viewModel.localDrillDown != nil || viewModel.localPrimaryTab == .allSongs {
                Button {
                    withAnimation(BreezeMotion.spatialSheetEnter) {
                        viewModel.isLocalSelectionMode.toggle()
                        if !viewModel.isLocalSelectionMode { viewModel.selectedLocalTrackIds.removeAll() }
                    }
                } label: {
                    Image(systemName: "checklist")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(viewModel.isLocalSelectionMode ? .white : palette.textPrimary)
                        .frame(width: 32, height: 32)
                        .background(viewModel.isLocalSelectionMode ? palette.cyanAccent : palette.elevatedCardSurface, in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var localTrackListContent: some View {
        let tracks = viewModel.displayedLocalTracks
        if tracks.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
                Text("暂无本地曲目")
                    .breezeFont(.titleMedium)
                    .foregroundStyle(palette.textPrimary)
                Text("可在系统「文件 → 我的 iPhone → 微风音乐」放入 FLAC/WAV/APE/DSD/MP3，或点击上方添加外部音乐目录与单曲文件")
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 38)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        } else {
            let songs = tracks.map { $0.toSong() }
            ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                let song = songs[idx]
                BreezeSongItemRow(
                    song: song,
                    indexNumber: idx + 1,
                    isCurrentPlaying: BreezeLibraryFormatters.isSameSong(song, currentPlayingSong),
                    isPlaying: isPlaying,
                    isSelectionMode: viewModel.isLocalSelectionMode,
                    isSelected: viewModel.selectedLocalTrackIds.contains(track.id),
                    trailingCaption: track.technicalSpecLabel.isEmpty ? nil : track.technicalSpecLabel,
                    onTap: {
                        if viewModel.isLocalSelectionMode {
                            if viewModel.selectedLocalTrackIds.contains(track.id) {
                                viewModel.selectedLocalTrackIds.remove(track.id)
                            } else {
                                viewModel.selectedLocalTrackIds.insert(track.id)
                            }
                        } else {
                            onPlaySongs(songs, idx)
                        }
                    },
                    onMoreTap: { actionSheetSong = song }
                )
                .breezeDragRangeSelectRow(
                    key: track.id,
                    index: idx,
                    coordinateSpaceName: Self.localDragSelectSpaceName,
                    enabled: viewModel.isLocalSelectionMode
                )
                .contextMenu {
                    if !viewModel.isLocalSelectionMode {
                        Button("立即播放", systemImage: "play.fill") {
                            onPlaySongs(songs, idx)
                        }
                        Button("更多操作", systemImage: "ellipsis.circle") {
                            actionSheetSong = song
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var localFoldersContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("已授权音乐目录 (\(viewModel.localSnapshot.folders.count))")
                .breezeFont(.labelLarge)
                .foregroundStyle(palette.textSecondary)
            ForEach(viewModel.localSnapshot.folders) { folder in
                HStack(spacing: 12) {
                    Image(systemName: folder.isSharedDocumentsRoot ? "iphone" : "folder.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(palette.cyanAccent)
                        .frame(width: 42, height: 42)
                        .background(palette.cyanAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(folder.displayName)
                            .breezeFont(.titleMedium)
                            .foregroundStyle(palette.textPrimary)
                        Text("\(folder.trackCount) 首 · Hi-Res \(folder.hiResCount) · \(LocalMusicQueryEngine.formatBytes(folder.totalBytes))")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                    }
                    Spacer()
                    if !folder.isSharedDocumentsRoot {
                        Button(role: .destructive) {
                            Task { await viewModel.removeLocalMusicFolder(folder.id) }
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(palette.coralAccent)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .onTapGesture {
                    viewModel.localDrillDown = .folder(id: folder.id, name: folder.displayName)
                }
            }

            if !viewModel.localSnapshot.lyricFolders.isEmpty {
                Text("独立歌词目录 (\(viewModel.localSnapshot.lyricFolders.count))")
                    .breezeFont(.labelLarge)
                    .foregroundStyle(palette.textSecondary)
                    .padding(.top, 6)
                ForEach(viewModel.localSnapshot.lyricFolders) { lf in
                    HStack(spacing: 12) {
                        Image(systemName: "captions.bubble.fill")
                            .foregroundStyle(palette.violetAccent)
                            .frame(width: 40, height: 40)
                            .background(palette.violetAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lf.displayName)
                                .breezeFont(.titleSmall)
                                .foregroundStyle(palette.textPrimary)
                            Text("已索引 \(lf.lyricFileCount) 个 .lrc / .krc 歌词文件")
                                .breezeFont(.labelSmall)
                                .foregroundStyle(palette.textSecondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            Task { await viewModel.removeLocalLyricFolder(lf.id) }
                        } label: {
                            Image(systemName: "trash").foregroundStyle(palette.coralAccent)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
        }
    }

    private var localArtistsContent: some View {
        ForEach(viewModel.localArtistGroups) { group in
            Button {
                viewModel.localDrillDown = .artist(normalizedKey: group.normalizedKey, name: group.name)
            } label: {
                HStack(spacing: 12) {
                    BreezeLibraryArtworkView(urlString: group.coverModelUrl, size: 48, cornerRadius: 24, fallbackSymbol: "person.fill", targetPixelSize: 150)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.name).breezeFont(.titleMedium).foregroundStyle(palette.textPrimary)
                        Text("\(group.tracks.count) 首 · Hi-Res \(group.hiResCount) · 无损 \(group.losslessCount)")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(palette.textTertiary)
                }
                .padding(12)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private var localAlbumsContent: some View {
        ForEach(viewModel.localAlbumGroups) { group in
            Button {
                viewModel.localDrillDown = .album(normalizedKey: group.normalizedKey, name: group.name)
            } label: {
                HStack(spacing: 12) {
                    BreezeLibraryArtworkView(urlString: group.coverModelUrl, size: 50, cornerRadius: 12, fallbackSymbol: "opticaldisc", targetPixelSize: 150)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.name).breezeFont(.titleMedium).foregroundStyle(palette.textPrimary).lineLimit(1)
                        Text("\(group.artistSummary) · \(group.tracks.count) 首")
                            .breezeFont(.bodySmall)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(palette.textTertiary)
                }
                .padding(12)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Tab 2: Personal Music Cloud Disk

    @ViewBuilder
    private var cloudDiskTabBody: some View {
        if !viewModel.isLoggedIn {
            VStack(spacing: 14) {
                Image(systemName: "icloud.fill")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(palette.cyanAccent)
                Text("登录酷狗账号即可访问个人音乐云盘")
                    .breezeFont(.titleLarge)
                    .foregroundStyle(palette.textPrimary)
                Text("支持 6 步流式分片/极速秒传上传、多端同步畅听与批量管理")
                    .breezeFont(.bodySmall)
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)
                Button {
                    onOpenLogin()
                } label: {
                    Text("立即登录")
                        .breezeFont(.titleMedium)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 11)
                        .background(palette.brandPrimary, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let orderedCloudKeys = viewModel.displayedCloudItems.map { String($0.kvId) }
            let selectedCloudKeySet = Set(viewModel.selectedCloudKvIds.map { String($0) })

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        cloudCapacityAndUploadCard

                        if !viewModel.uploadTasks.isEmpty {
                            CloudUploadQueueViewportCard(
                                tasks: viewModel.uploadTasks,
                                onRetry: { viewModel.retryUploadTask($0) },
                                onCancel: { viewModel.cancelUploadTask($0) },
                                onCancelAll: { viewModel.cancelAllUploads() },
                                onClearFinished: { viewModel.clearFinishedUploads() }
                            )
                        }

                        cloudToolbarRow

                        if viewModel.isCloudSelectionMode && !viewModel.displayedCloudItems.isEmpty {
                            BreezeDragRangeSelectHintBanner(
                                accentColor: palette.brandPrimary,
                                selectedCount: viewModel.selectedCloudKvIds.count,
                                totalCount: viewModel.displayedCloudItems.count
                            )
                        }

                        cloudTrackRowsBody
                    }
                    .padding(.horizontal, adaptiveLayout.horizontalContentPadding)
                    .padding(.top, 6)
                    .padding(.bottom, viewModel.isCloudSelectionMode ? 140 : 120)
                }
                .breezeDragRangeSelectHost(
                    isSelectionMode: viewModel.isCloudSelectionMode,
                    orderedKeys: orderedCloudKeys,
                    selectedKeys: selectedCloudKeySet,
                    coordinateSpaceName: Self.cloudDragSelectSpaceName,
                    scrollProxy: proxy,
                    isKeySelectable: { (Int64($0) ?? 0) > 0 },
                    onSelectionChanged: { next in
                        viewModel.selectedCloudKvIds = Set(next.compactMap { Int64($0) }.filter { $0 > 0 })
                    }
                )
                .refreshable {
                    await viewModel.loadCloudDisk(force: true)
                }
            }
        }
    }

    private var cloudCapacityAndUploadCard: some View {
        let used = viewModel.cloudSummary.usedBytes
        let total = max(viewModel.cloudSummary.maxBytes, 1)
        let ratio = min(max(Double(used) / Double(total), 0), 1)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("我的个人音乐云盘")
                        .breezeFont(.titleLarge)
                        .foregroundStyle(palette.textPrimary)
                    Text("共 \(viewModel.cloudSummary.totalCount) 首 · 已用 \(CloudDiskQueryEngine.formatBytes(used)) / \(viewModel.cloudSummary.maxBytes > 0 ? CloudDiskQueryEngine.formatBytes(viewModel.cloudSummary.maxBytes) : "动态扩容")")
                        .breezeFont(.bodySmall)
                        .foregroundStyle(palette.textSecondary)
                }
                Spacer()
                if viewModel.isCloudLoading {
                    ProgressView().controlSize(.small)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.cyanAccent.opacity(0.16))
                    Capsule()
                        .fill(LinearGradient(colors: [palette.cyanAccent, palette.brandPrimary], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(10, geo.size.width * ratio))
                }
            }
            .frame(height: 6)

            HStack(spacing: 10) {
                Button {
                    BreezeHaptics.selection()
                    showLocalUploadPickerSheet = true
                } label: {
                    Label("从本地曲库上传", systemImage: "music.note.house.fill")
                        .breezeFont(.labelLarge)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.cyanAccent, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    BreezeHaptics.selection()
                    triggerFileImporter(.cloudUploadAudioFiles)
                } label: {
                    Label("从「文件」上传", systemImage: "folder.fill.badge.plus")
                        .breezeFont(.labelLarge)
                        .foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.elevatedCardSurface, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var cloudToolbarRow: some View {
        HStack(spacing: 10) {
            Button {
                let songs = viewModel.displayedCloudItems.map { $0.toSong() }
                guard !songs.isEmpty else { return }
                BreezeHaptics.mediumImpact()
                onPlaySongs(songs, 0)
            } label: {
                Label("播放全部 (\(viewModel.displayedCloudItems.count))", systemImage: "play.circle.fill")
                    .breezeFont(.titleSmall)
                    .foregroundStyle(palette.brandPrimary)
            }
            .buttonStyle(.plain)

            Spacer()

            Menu {
                ForEach(CloudDiskSortOption.allCases, id: \.self) { opt in
                    Button {
                        viewModel.cloudSortOption = opt
                    } label: {
                        HStack {
                            Text(opt.label)
                            if viewModel.cloudSortOption == opt { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                Label(viewModel.cloudSortOption.label, systemImage: "arrow.up.arrow.down")
                    .breezeFont(.labelMedium)
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.elevatedCardSurface, in: Capsule())
            }

            Button {
                withAnimation(BreezeMotion.spatialSheetEnter) {
                    viewModel.isCloudSelectionMode.toggle()
                    if !viewModel.isCloudSelectionMode { viewModel.selectedCloudKvIds.removeAll() }
                }
            } label: {
                Label(viewModel.isCloudSelectionMode ? "完成" : "多选", systemImage: "checklist")
                    .breezeFont(.labelMedium)
                    .foregroundStyle(viewModel.isCloudSelectionMode ? .white : palette.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(viewModel.isCloudSelectionMode ? palette.brandPrimary : palette.elevatedCardSurface, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var cloudTrackRowsBody: some View {
        let items = viewModel.displayedCloudItems
        if viewModel.isCloudLoading && items.isEmpty {
            ProgressView("正在同步个人音乐云盘…")
                .padding(.vertical, 40)
        } else if let err = viewModel.cloudErrorMessage, items.isEmpty {
            VStack(spacing: 10) {
                Text(err).breezeFont(.bodyMedium).foregroundStyle(palette.textSecondary)
                Button("重新加载") { Task { await viewModel.loadCloudDisk(force: true) } }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 40)
        } else if items.isEmpty {
            Text(viewModel.searchQuery.isEmpty ? "个人音乐云盘还是空的，点击上方上传本地无损音频吧" : "未搜索到匹配云盘曲目")
                .breezeFont(.bodyMedium)
                .foregroundStyle(palette.textSecondary)
                .padding(.vertical, 40)
        } else {
            let songs = items.map { $0.toSong() }
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                let song = songs[idx]
                let caption = [item.formattedCodecAndBitrate, item.formattedSize].filter { !$0.isEmpty }.joined(separator: " · ")
                BreezeSongItemRow(
                    song: song,
                    indexNumber: idx + 1,
                    isCurrentPlaying: BreezeLibraryFormatters.isSameSong(song, currentPlayingSong),
                    isPlaying: isPlaying,
                    isSelectionMode: viewModel.isCloudSelectionMode,
                    isSelected: viewModel.selectedCloudKvIds.contains(item.kvId),
                    trailingCaption: caption.isEmpty ? nil : caption,
                    onTap: {
                        if viewModel.isCloudSelectionMode {
                            if viewModel.selectedCloudKvIds.contains(item.kvId) {
                                viewModel.selectedCloudKvIds.remove(item.kvId)
                            } else if item.kvId > 0 {
                                viewModel.selectedCloudKvIds.insert(item.kvId)
                            }
                        } else {
                            onPlaySongs(songs, idx)
                        }
                    },
                    onMoreTap: { actionSheetSong = song }
                )
                .breezeDragRangeSelectRow(
                    key: String(item.kvId),
                    index: idx,
                    coordinateSpaceName: Self.cloudDragSelectSpaceName,
                    enabled: viewModel.isCloudSelectionMode
                )
                .contextMenu {
                    if !viewModel.isCloudSelectionMode {
                        Button("立即播放", systemImage: "play.fill") {
                            onPlaySongs(songs, idx)
                        }
                        Button("更多操作", systemImage: "ellipsis.circle") {
                            actionSheetSong = song
                        }
                    }
                }
            }
        }
    }

    // MARK: - Bottom Floating Selection Docks

    private var localBatchFloatingDock: some View {
        let count = viewModel.selectedLocalSongs.count
        return BreezeFrostedSurface(variant: .floatingCapsule, cornerRadius: 24) {
            HStack(spacing: 8) {
                dockItem(icon: "checkmark.circle", label: "全选") {
                    let allIds = Set(viewModel.displayedLocalTracks.map(\.id))
                    viewModel.selectedLocalTrackIds = (viewModel.selectedLocalTrackIds == allIds) ? [] : allIds
                }
                dockItem(icon: "text.insert", label: "下一首", enabled: count > 0) {
                    onPlayNext(viewModel.selectedLocalSongs)
                    viewModel.isLocalSelectionMode = false
                    viewModel.selectedLocalTrackIds.removeAll()
                }
                dockItem(icon: "text.badge.plus", label: "挂载歌单", enabled: count > 0) {
                    addToPlaylistSongs = viewModel.selectedLocalSongs
                }
                if viewModel.isLoggedIn {
                    dockItem(icon: "icloud.and.arrow.up", label: "上传云盘", tint: palette.cyanAccent, enabled: count > 0) {
                        let chosen = viewModel.displayedLocalTracks.filter { viewModel.selectedLocalTrackIds.contains($0.id) }
                        viewModel.enqueueCloudUpload(fromLocalTracks: chosen)
                        viewModel.isLocalSelectionMode = false
                        viewModel.selectedLocalTrackIds.removeAll()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private var cloudBatchFloatingDock: some View {
        let selected = viewModel.selectedCloudItems
        let count = selected.count
        return BreezeFrostedSurface(variant: .floatingCapsule, cornerRadius: 24) {
            HStack(spacing: 8) {
                dockItem(icon: "checkmark.circle", label: "全选") {
                    let allIds = Set(viewModel.displayedCloudItems.map(\.kvId).filter { $0 > 0 })
                    viewModel.selectedCloudKvIds = (viewModel.selectedCloudKvIds == allIds) ? [] : allIds
                }
                dockItem(icon: "text.badge.plus", label: "加歌单", enabled: count > 0) {
                    addToPlaylistSongs = selected.map { $0.toSong() }
                }
                if isMusicDownloadEnabled {
                    dockItem(icon: "arrow.down.circle", label: "下载", tint: palette.mintAccent, enabled: count > 0) {
                        Task { await viewModel.downloadCloudSongs(selected) }
                        viewModel.isCloudSelectionMode = false
                        viewModel.selectedCloudKvIds.removeAll()
                    }
                }
                dockItem(icon: "trash", label: "删除 (\(count))", tint: palette.coralAccent, enabled: count > 0 && !viewModel.isCloudDeleting) {
                    pendingCloudDeleteItems = selected
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private func dockItem(icon: String, label: String, tint: Color? = nil, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            BreezeHaptics.selection()
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(label).breezeFont(.labelSmall)
            }
            .foregroundStyle(enabled ? (tint ?? palette.textPrimary) : palette.textTertiary)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func compactActionPill(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            BreezeHaptics.lightImpact()
            action()
        } label: {
            Label(title, systemImage: icon)
                .breezeFont(.labelMedium)
                .foregroundStyle(tint)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(tint.opacity(palette.isDark ? 0.16 : 0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func triggerFileImporter(_ kind: LocalCloudFileImportKind) {
        guard isLocalFilesPermissionEnabled() else {
            BreezeHaptics.warning()
            viewModel.toastMessage = "请先在「设置 → 权限中心」开启本地文件与目录访问权限"
            return
        }
        activeImportKind = kind
        isImporterPresented = true
    }
}

// MARK: - Fixed-Height 4-Track Scrollable Upload Queue Viewport Card

private struct CloudUploadQueueViewportCard: View {
    @Environment(\.breezeThemePalette) private var palette

    let tasks: [CloudUploadTaskItem]
    let onRetry: (String) -> Void
    let onCancel: (String) -> Void
    let onCancelAll: () -> Void
    let onClearFinished: () -> Void

    @State private var isExpanded = true

    private var activeCount: Int { tasks.filter(\.stage.isActive).count }
    private var successCount: Int { tasks.filter(\.stage.isSuccess).count }
    private var failedCount: Int { tasks.filter { $0.stage == .failed }.count }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: activeCount > 0 ? "icloud.and.arrow.up.fill" : (failedCount > 0 && successCount == 0 ? "exclamationmark.icloud.fill" : "checkmark.icloud.fill"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(activeCount > 0 ? palette.cyanAccent : (failedCount > 0 && successCount == 0 ? palette.coralAccent : palette.mintAccent))

                VStack(alignment: .leading, spacing: 2) {
                    Text(activeCount > 0
                         ? "正在上传至云盘 (\(tasks.count - activeCount)/\(tasks.count))"
                         : (failedCount > 0 ? "上传结束 · 成功 \(successCount) / 失败 \(failedCount)" : "云盘上传完成 · 共 \(successCount) 首"))
                        .breezeFont(.titleSmall)
                        .foregroundStyle(palette.textPrimary)
                    Text(tasks.count > 4 ? "固定 4 曲视口 · 上下滑动查看全部 \(tasks.count) 条上传进度" : "支持 6 步流式分片与极速秒传")
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.textSecondary)
                }

                Spacer()

                if activeCount > 0 {
                    Button("全部取消", role: .destructive, action: onCancelAll)
                        .breezeFont(.labelMedium)
                } else {
                    Button("清空", action: onClearFinished)
                        .breezeFont(.labelMedium)
                        .foregroundStyle(palette.cyanAccent)
                }

                Button {
                    withAnimation(BreezeMotion.categoryContent) { isExpanded.toggle() }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                // Strictly bounded 4-track viewport height (~256pt) with internal scrolling when tasks > 4
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(tasks) { task in
                            uploadTaskRow(task)
                        }
                    }
                }
                .frame(height: tasks.count > 4 ? 256 : nil)
            }
        }
        .padding(14)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func uploadTaskRow(_ task: CloudUploadTaskItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                BreezeLibraryArtworkView(
                    urlString: task.localCoverFilePath,
                    size: 40,
                    cornerRadius: 9,
                    fallbackSymbol: "music.note",
                    targetPixelSize: 120
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .breezeFont(.titleSmall)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(statusSubtitle(for: task))
                        .breezeFont(.labelSmall)
                        .foregroundStyle(statusColor(for: task))
                        .lineLimit(1)
                }
                Spacer()
                if task.stage.isActive {
                    Button { onCancel(task.taskId) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                } else if task.stage == .failed || task.stage == .cancelled {
                    Button("重试") { onRetry(task.taskId) }
                        .breezeFont(.labelSmall)
                        .foregroundStyle(palette.brandPrimary)
                        .buttonStyle(.plain)
                }
            }
            if task.stage.isActive {
                ProgressView(value: Double(min(max(task.progress, 0), 1)))
                    .tint(palette.cyanAccent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func statusSubtitle(for task: CloudUploadTaskItem) -> String {
        switch task.stage {
        case .uploading:
            let pct = Int((task.progress * 100).rounded())
            return task.totalParts > 1
                ? "分片上传中 \(pct)% (\(task.uploadedParts)/\(task.totalParts))"
                : "分片上传中 \(pct)%"
        case .failed:
            return task.errorMessage ?? "上传失败"
        case .instantCompleted:
            return task.matchedOfficialTrack ? "极速秒传成功 · 已匹配官方曲库" : "极速秒传成功"
        case .completed:
            return task.matchedOfficialTrack ? "上传完成 · 已匹配官方曲库" : "上传完成"
        default:
            return task.stage.label
        }
    }

    private func statusColor(for task: CloudUploadTaskItem) -> Color {
        if task.stage.isSuccess { return palette.mintAccent }
        if task.stage == .failed { return palette.coralAccent }
        if task.stage == .cancelled { return palette.textTertiary }
        return palette.cyanAccent
    }
}

// MARK: - Local Library Track Picker for Cloud Upload (with 120Hz Drag Range Select)

private struct LocalTracksCloudUploadPickerSheet: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.dismiss) private var dismiss

    let tracks: [LocalAudioTrack]
    let onConfirmUpload: ([LocalAudioTrack]) -> Void

    @State private var selectedIds: Set<String> = []
    @State private var query: String = ""

    private static let uploadPickerDragSelectSpace = "cloud_upload_picker_drag_select_space"

    private var filtered: [LocalAudioTrack] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return tracks }
        return tracks.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        let orderedKeys = filtered.map(\.id)
        NavigationStack {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(palette.textTertiary)
                    TextField("搜索本地曲目", text: $query)
                        .breezeFont(.bodySmall)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(palette.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(palette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.top, 6)

                if !filtered.isEmpty {
                    HStack(spacing: 8) {
                        BreezeDragRangeSelectHintBanner(
                            accentColor: palette.cyanAccent,
                            selectedCount: selectedIds.count,
                            totalCount: filtered.count
                        )

                        Button {
                            BreezeHaptics.selection()
                            let allIds = Set(filtered.map(\.id))
                            selectedIds = (selectedIds == allIds) ? [] : allIds
                        } label: {
                            Text(selectedIds.count == filtered.count ? "清空" : "全选")
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(palette.cyanAccent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7.5)
                                .background(palette.cyanAccent.opacity(palette.isDark ? 0.16 : 0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                }

                if filtered.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "icloud.and.arrow.up")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(palette.textTertiary)
                        Text("本地曲库暂无可上传的曲目，请先扫描本地目录或使用「从文件上传」")
                            .breezeFont(.bodyMedium)
                            .foregroundStyle(palette.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, track in
                                    let checked = selectedIds.contains(track.id)
                                    Button {
                                        BreezeHaptics.selection()
                                        if checked { selectedIds.remove(track.id) } else { selectedIds.insert(track.id) }
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 20, weight: .semibold))
                                                .foregroundStyle(checked ? palette.cyanAccent : palette.textTertiary)
                                                .frame(width: 28, height: 28)

                                            BreezeLibraryArtworkView(
                                                urlString: track.coverFilePath,
                                                size: 40,
                                                cornerRadius: 9,
                                                fallbackSymbol: "music.note",
                                                targetPixelSize: 120
                                            )

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(track.title)
                                                    .breezeFont(.titleSmall)
                                                    .foregroundStyle(palette.textPrimary)
                                                    .lineLimit(1)
                                                Text("\(track.artist) · \(track.format.uppercased()) · \(LocalMusicQueryEngine.formatBytes(track.fileSizeBytes))")
                                                    .breezeFont(.labelSmall)
                                                    .foregroundStyle(palette.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .background(
                                            checked
                                                ? palette.cyanAccent.opacity(palette.isDark ? 0.14 : 0.09)
                                                : palette.cardSurface,
                                            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .breezeDragRangeSelectRow(
                                        key: track.id,
                                        index: idx,
                                        coordinateSpaceName: Self.uploadPickerDragSelectSpace,
                                        enabled: true
                                    )
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 24)
                        }
                        .breezeDragRangeSelectHost(
                            isSelectionMode: true,
                            orderedKeys: orderedKeys,
                            selectedKeys: selectedIds,
                            coordinateSpaceName: Self.uploadPickerDragSelectSpace,
                            scrollProxy: proxy,
                            onSelectionChanged: { next in
                                selectedIds = next
                            }
                        )
                    }
                }
            }
            .background(palette.sheetSurface.ignoresSafeArea())
            .navigationTitle("选择上传曲目 (\(selectedIds.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("上传 (\(selectedIds.count))") {
                        let chosen = tracks.filter { selectedIds.contains($0.id) }
                        dismiss()
                        onConfirmUpload(chosen)
                    }
                    .disabled(selectedIds.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
