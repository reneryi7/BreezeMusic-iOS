import BreezeCore
import Foundation

/// Resolved audio stream info supplied by an injected music-source resolver (decoupled from `BreezeKugouKit`).
public struct ResolvedDownloadStream: Sendable {
    public var url: String
    public var actualQuality: AudioQuality
    public var resolvedHash: String
    public var fileSizeBytes: Int64
    public var enrichedSong: Song
    public var headers: [String: String]

    public init(
        url: String,
        actualQuality: AudioQuality,
        resolvedHash: String = "",
        fileSizeBytes: Int64 = 0,
        enrichedSong: Song,
        headers: [String: String] = [:]
    ) {
        self.url = url
        self.actualQuality = actualQuality
        self.resolvedHash = resolvedHash
        self.fileSizeBytes = fileSizeBytes
        self.enrichedSong = enrichedSong
        self.headers = headers
    }
}

/// Dependency callbacks injected into `MusicDownloadService`.
public struct MusicDownloadDependencies: Sendable {
    public var isPermissionEnabled: @Sendable (AppPermissionType) -> Bool
    public var resolveStream: @Sendable (Song, AudioQuality) async throws -> ResolvedDownloadStream
    public var fetchLyricForExport: (@Sendable (Song, _ includeTranslation: Bool) async -> String)?
    public var fetchAlbumCoverUrl: (@Sendable (String) async -> String?)?

    public init(
        isPermissionEnabled: @escaping @Sendable (AppPermissionType) -> Bool = { $0.defaultEnabled },
        resolveStream: @escaping @Sendable (Song, AudioQuality) async throws -> ResolvedDownloadStream,
        fetchLyricForExport: (@Sendable (Song, _ includeTranslation: Bool) async -> String)? = nil,
        fetchAlbumCoverUrl: (@Sendable (String) async -> String?)? = nil
    ) {
        self.isPermissionEnabled = isPermissionEnabled
        self.resolveStream = resolveStream
        self.fetchLyricForExport = fetchLyricForExport
        self.fetchAlbumCoverUrl = fetchAlbumCoverUrl
    }
}

public struct MusicDownloadSnapshot: Sendable {
    public var config: MusicDownloadConfig
    public var tasks: [DownloadTaskItem]
    public var badge: DownloadShortcutBadgeState

    public init(
        config: MusicDownloadConfig = MusicDownloadConfig(),
        tasks: [DownloadTaskItem] = [],
        badge: DownloadShortcutBadgeState = DownloadShortcutBadgeState()
    ) {
        self.config = config
        self.tasks = tasks
        self.badge = badge
    }
}

public enum MusicDownloadEnqueueResult: Sendable {
    case enqueued(taskId: String)
    case duplicateActive(taskId: String)
    case permissionDenied(reason: String)
}

/// Compliance-gated music download queue & metadata embedding service.
///
/// Key invariants:
/// - **Disabled & hidden by default**: strictly gated by `AppPermissionType.musicDownloadAndLyricSave`
///   and `AppPermissionType.networkAccess`; revoking either permission immediately cancels active tasks;
/// - **SSRF & size safety**: uses `SafeMediaRedirectDelegate` hop-by-hop validation, enforces
///   `SecurityGuards.maxAudioStreamBytes` (600 MB), and validates 1000P cover images with Fail-Closed checks;
/// - **Concurrent prefetch + atomic embedding**: fetches 1000P cover & bilingual lyrics concurrently with the
///   audio stream, embeds tags/cover/lyrics via `AudioMetadataEmbedder`, and atomically exports into
///   `Documents/Downloads/` or a user-authorized Security-Scoped Bookmark folder (+ optional standalone `.lrc`).
public actor MusicDownloadService {
    public static let configRelativePath = "download_config_v1.json"
    public static let tasksRelativePath = "download_tasks_v1.json"
    public static let maxRetainedHistoryTasks = 120
    public static let maxConcurrentDownloads = 2
    public static let existingFileMinBytes: Int64 = 128 * 1024

    private let store: AtomicFileStore
    private let documentsRootURL: URL
    private let stagingDirectoryURL: URL
    private let allowLoopbackForTest: Bool
    private let urlSession: URLSession
    private let redirectDelegate: SafeMediaRedirectDelegate

    private var dependencies: MusicDownloadDependencies
    private var config: MusicDownloadConfig
    private var tasks: [DownloadTaskItem] = []
    private var activeJobs: [String: Task<Void, Never>] = [:]
    private var activeSlotCount: Int = 0
    private var slotWaiters: [CheckedContinuation<Void, Never>] = []
    private var pathLockWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var lockedPaths: Set<String> = []

    private var sessionCompletedCount: Int = 0
    private var sessionFailedCount: Int = 0
    private var hasUnseenSessionCompletion: Bool = false
    private var onSnapshotChanged: (@Sendable (MusicDownloadSnapshot) -> Void)?

    public init(
        dependencies: MusicDownloadDependencies,
        store: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic")),
        documentsRootURL: URL? = nil,
        stagingDirectoryURL: URL? = nil,
        allowLoopbackForTest: Bool = false
    ) {
        self.dependencies = dependencies
        self.store = store
        self.documentsRootURL = documentsRootURL
            ?? AtomicFileStore.resolveDirectoryURL(for: .documents(subdirectory: ""))
        self.stagingDirectoryURL = stagingDirectoryURL
            ?? AtomicFileStore.resolveDirectoryURL(for: .caches(subdirectory: "music_downloads_staging"))
        self.allowLoopbackForTest = allowLoopbackForTest

        let delegate = SafeMediaRedirectDelegate(maxRedirects: 5, allowLoopbackForTest: allowLoopbackForTest)
        self.redirectDelegate = delegate
        let sessionCfg = URLSessionConfiguration.default
        sessionCfg.timeoutIntervalForRequest = 30
        sessionCfg.timeoutIntervalForResource = 600
        self.urlSession = URLSession(configuration: sessionCfg, delegate: delegate, delegateQueue: nil)

        self.config = store.readCodable(MusicDownloadConfig.self, fromRelativePath: Self.configRelativePath)
            ?? MusicDownloadConfig()
        let loadedTasks = store.readCodable([DownloadTaskItem].self, fromRelativePath: Self.tasksRelativePath) ?? []
        self.tasks = loadedTasks.map { raw in
            var item = raw.sanitized()
            if Self.isActiveStatus(item.status) {
                item.status = .failed
                item.errorMessage = "应用重启导致上次下载中断，可点击重试"
            }
            return item
        }
    }

    // MARK: - Observers & State Access

    public func setOnSnapshotChanged(_ handler: (@Sendable (MusicDownloadSnapshot) -> Void)?) {
        self.onSnapshotChanged = handler
    }

    public func updateDependencies(_ dependencies: MusicDownloadDependencies) {
        self.dependencies = dependencies
    }

    public func currentSnapshot() -> MusicDownloadSnapshot {
        MusicDownloadSnapshot(config: config, tasks: tasks, badge: computeBadgeState())
    }

    public func markSessionCompletionSeen() {
        hasUnseenSessionCompletion = false
        emitSnapshot()
    }

    // MARK: - Configuration & Custom Directory Bookmark

    public func updateConfig(_ transform: @Sendable (inout MusicDownloadConfig) -> Void) {
        transform(&config)
        try? store.writeCodable(config, toRelativePath: Self.configRelativePath)
        emitSnapshot()
    }

    /// Saves a Security-Scoped Bookmark for a user-selected custom export directory.
    public func setCustomDownloadDirectory(url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        #if os(macOS)
        let opts: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let opts: URL.BookmarkCreationOptions = []
        #endif
        let data = try url.bookmarkData(options: opts, includingResourceValuesForKeys: nil, relativeTo: nil)
        config.customDirectoryBookmarkBase64 = data.base64EncodedString()
        config.downloadDirectoryPath = url.path
        try? store.writeCodable(config, toRelativePath: Self.configRelativePath)
        emitSnapshot()
    }

    public func resetDownloadDirectoryToDefault() {
        config.customDirectoryBookmarkBase64 = ""
        config.downloadDirectoryPath = MusicDownloadConfig.defaultAudioDownloadRelativePath
        config.lyricDirectoryPath = MusicDownloadConfig.defaultLyricDownloadRelativePath
        try? store.writeCodable(config, toRelativePath: Self.configRelativePath)
        emitSnapshot()
    }

    // MARK: - Permission Enforcement

    public func permissionDeniedReason() -> String? {
        if !dependencies.isPermissionEnabled(.musicDownloadAndLyricSave) {
            return "「音乐下载与歌词保存」功能当前已关闭，如需使用请前往「权限与隐私中心」手动开启"
        }
        if !dependencies.isPermissionEnabled(.networkAccess) {
            return "网络访问权限已关闭，请先关闭离线纯本地模式"
        }
        return nil
    }

    /// Immediately cancels all active download tasks when download or network permission is revoked.
    public func onPermissionRevoked(_ permission: AppPermissionType) {
        guard permission == .musicDownloadAndLyricSave || permission == .networkAccess else { return }
        cancelAllActiveDownloads(reason: permissionDeniedReason() ?? "权限已关闭，下载任务已中止")
    }

    // MARK: - Enqueue & Lifecycle Control

    /// Enqueues a single song download (enforces compliance gate & active task deduplication).
    @discardableResult
    public func enqueueDownload(song: Song, quality: AudioQuality? = nil) -> MusicDownloadEnqueueResult {
        if let denied = permissionDeniedReason() {
            return .permissionDenied(reason: denied)
        }
        let targetQuality = quality ?? config.defaultDownloadQuality
        let dedupKey = Self.songDedupKey(song: song, quality: targetQuality)
        if let activeExisting = tasks.first(where: {
            Self.isActiveStatus($0.status) && Self.songDedupKey(song: $0.song, quality: $0.requestedQuality) == dedupKey
        }) {
            return .duplicateActive(taskId: activeExisting.taskId)
        }

        let taskId = "dl_\(Int64(Date().timeIntervalSince1970 * 1000))_\(UUID().uuidString.prefix(8))"
        let newTask = DownloadTaskItem(
            taskId: taskId,
            song: song,
            requestedQuality: targetQuality,
            actualQuality: targetQuality,
            status: .queued,
            progress: 0
        )
        tasks.insert(newTask, at: 0)
        trimTaskHistoryLocked()
        persistTasks()
        emitSnapshot()

        let job = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.runDownloadTask(taskId: taskId, initialTask: newTask)
        }
        activeJobs[taskId] = job
        return .enqueued(taskId: taskId)
    }

    /// Enqueues a batch of songs in order, skipping duplicates.
    public func enqueueBatch(songs: [Song], quality: AudioQuality? = nil) -> [MusicDownloadEnqueueResult] {
        songs.map { enqueueDownload(song: $0, quality: quality) }
    }

    public func retryTask(taskId: String) -> MusicDownloadEnqueueResult? {
        guard let existing = tasks.first(where: { $0.taskId == taskId }),
              !Self.isActiveStatus(existing.status) else {
            return nil
        }
        tasks.removeAll { $0.taskId == taskId }
        return enqueueDownload(song: existing.song, quality: existing.requestedQuality)
    }

    public func cancelTask(taskId: String, reason: String = "下载任务已取消") {
        activeJobs.removeValue(forKey: taskId)?.cancel()
        updateTask(taskId: taskId) { item in
            if Self.isActiveStatus(item.status) {
                item.status = .failed
                item.errorMessage = reason
            }
        }
        persistTasks()
    }

    public func cancelAllActiveDownloads(reason: String = "下载任务已中止") {
        let jobs = activeJobs
        activeJobs.removeAll()
        for (_, job) in jobs { job.cancel() }
        for idx in tasks.indices where Self.isActiveStatus(tasks[idx].status) {
            tasks[idx].status = .failed
            tasks[idx].errorMessage = reason
        }
        persistTasks()
        emitSnapshot()
    }

    public func clearCompletedHistory() {
        tasks.removeAll { !Self.isActiveStatus($0.status) }
        sessionCompletedCount = 0
        sessionFailedCount = 0
        hasUnseenSessionCompletion = false
        persistTasks()
        emitSnapshot()
    }

    // MARK: - Pure Helpers (Unit-Testable)

    public static func buildSafeBaseFileName(artist: String, title: String) -> String {
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw: String
        if !cleanArtist.isEmpty && !cleanTitle.isEmpty {
            raw = "\(cleanArtist) - \(cleanTitle)"
        } else if !cleanTitle.isEmpty {
            raw = cleanTitle
        } else {
            raw = "BreezeMusic_Track"
        }
        return SecurityGuards.sanitizeFilename(raw, fallback: "BreezeMusic_Track")
    }

    public static func deduceAudioFileExtension(
        url: String,
        actualQuality: AudioQuality,
        preferredExt: String = ""
    ) -> String {
        let cleanPref = preferredExt.trimmingCharacters(in: CharacterSet(charactersIn: ". \t")).lowercased()
        if !cleanPref.isEmpty && ["flac", "mp3", "m4a", "ogg", "wav", "ape", "aac"].contains(cleanPref) {
            return ".\(cleanPref)"
        }
        if let parsed = URL(string: url) {
            let ext = parsed.pathExtension.lowercased()
            if ["flac", "mp3", "m4a", "ogg", "wav", "ape", "aac"].contains(ext) {
                return ".\(ext)"
            }
        }
        switch actualQuality {
        case .hiRes, .lossless, .viperAtmos:
            return ".flac"
        case .high, .standard:
            return ".mp3"
        }
    }

    public static func buildHighDefCoverUrlCandidates(_ rawUrl: String) -> [String] {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var candidates: [String] = []
        let sizeRegex = try? NSRegularExpression(pattern: "/(100|150|200|240|400|480|720|1000)/")
        let hasSizeToken = trimmed.contains("{size}")
        let hasNumericSize = sizeRegex?.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil

        for target in ["1000", "480", "400"] {
            if hasSizeToken {
                candidates.append(trimmed.replacingOccurrences(of: "{size}", with: target))
            } else if hasNumericSize, let regex = sizeRegex {
                let replaced = regex.stringByReplacingMatches(
                    in: trimmed,
                    range: NSRange(trimmed.startIndex..., in: trimmed),
                    withTemplate: "/\(target)/"
                )
                candidates.append(replaced)
            }
        }
        if !hasSizeToken {
            candidates.append(trimmed)
        }
        var deduped: [String] = []
        var seen = Set<String>()
        for c in candidates where seen.insert(c).inserted {
            deduped.append(c)
        }
        return deduped
    }

    // MARK: - Core Download Execution Pipeline

    private func runDownloadTask(taskId: String, initialTask: DownloadTaskItem) async {
        defer { activeJobs.removeValue(forKey: taskId) }

        if let denied = permissionDeniedReason() {
            finishTaskFailed(taskId: taskId, message: denied)
            return
        }

        await acquireDownloadSlot()
        defer { releaseDownloadSlot() }

        guard !Task.isCancelled else {
            finishTaskFailed(taskId: taskId, message: "下载任务已取消")
            return
        }
        if let denied = permissionDeniedReason() {
            finishTaskFailed(taskId: taskId, message: denied)
            return
        }

        let cfg = config
        updateTask(taskId: taskId) { item in
            item.status = .resolving
            item.progress = 0.05
        }

        // 0. Early short-circuit when skipExistingFiles is enabled and expected target file already exists (> 128 KB)
        let (audioDirURL, audioDirScopeURL) = resolveExportDirectory(isAudio: true, cfg: cfg)
        let (lyricDirURL, lyricDirScopeURL) = resolveExportDirectory(isAudio: false, cfg: cfg)
        let audioDirAccessed = audioDirScopeURL?.startAccessingSecurityScopedResource() ?? false
        let lyricDirAccessed = lyricDirScopeURL?.startAccessingSecurityScopedResource() ?? false
        defer {
            if audioDirAccessed { audioDirScopeURL?.stopAccessingSecurityScopedResource() }
            if lyricDirAccessed { lyricDirScopeURL?.stopAccessingSecurityScopedResource() }
        }

        if cfg.skipExistingFiles,
           !initialTask.song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !initialTask.song.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expectedQuality = initialTask.song.isCloudSong
                ? (initialTask.song.actualPlayQuality ?? initialTask.song.highestQuality)
                : initialTask.requestedQuality
            let expectedExt = Self.deduceAudioFileExtension(
                url: "",
                actualQuality: expectedQuality,
                preferredExt: initialTask.song.cloudExtName
            )
            let baseName = Self.buildSafeBaseFileName(artist: initialTask.song.artist, title: initialTask.song.title)
            let candidateFile = audioDirURL.appendingPathComponent("\(baseName)\(expectedExt)")
            if Self.fileSizeAt(candidateFile) > Self.existingFileMinBytes {
                var savedLrcPath = ""
                if cfg.saveStandaloneLrcFile {
                    savedLrcPath = await ensureStandaloneLrcIfNeeded(
                        song: initialTask.song,
                        baseName: baseName,
                        lyricDirURL: lyricDirURL,
                        includeTranslation: cfg.includeTranslationInLyric
                    )
                }
                updateTask(taskId: taskId) { item in
                    item.actualQuality = expectedQuality
                    item.status = .skippedExisting
                    item.progress = 1.0
                    item.fileName = candidateFile.lastPathComponent
                    item.savedAudioPath = candidateFile.path
                    item.savedLrcPath = savedLrcPath
                    item.embeddedCover = cfg.embedHdCover
                    item.embeddedLyric = cfg.embedLyrics
                    item.embeddedMetadata = true
                }
                persistTasks()
                return
            }
        }

        do {
            // 1. Resolve playback stream & enriched metadata
            let reqQuality = initialTask.song.isCloudSong
                ? (initialTask.song.actualPlayQuality ?? initialTask.song.highestQuality)
                : initialTask.requestedQuality
            let resolved = try await dependencies.resolveStream(initialTask.song, reqQuality)
            guard !resolved.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw NSError(domain: "BreezeDownload", code: -1, userInfo: [NSLocalizedDescriptionKey: "未能获取到有效的音频下载链接"])
            }
            guard SecurityGuards.isSafeExternalMediaUrl(resolved.url, allowLoopbackForTest: allowLoopbackForTest) else {
                throw NSError(domain: "BreezeDownload", code: 403, userInfo: [NSLocalizedDescriptionKey: "拒绝下载非公网或不安全的音频流地址"])
            }

            let fullSong = resolved.enrichedSong
            let actualQuality = resolved.actualQuality
            let initialExt = Self.deduceAudioFileExtension(
                url: resolved.url,
                actualQuality: actualQuality,
                preferredExt: fullSong.cloudExtName
            )
            let safeBaseName = Self.buildSafeBaseFileName(artist: fullSong.artist, title: fullSong.title)
            let initialFileName = "\(safeBaseName)\(initialExt)"

            // Post-resolve duplicate check
            let resolvedTargetFile = audioDirURL.appendingPathComponent(initialFileName)
            if cfg.skipExistingFiles && Self.fileSizeAt(resolvedTargetFile) > Self.existingFileMinBytes {
                var savedLrcPath = ""
                if cfg.saveStandaloneLrcFile {
                    savedLrcPath = await ensureStandaloneLrcIfNeeded(
                        song: fullSong,
                        baseName: safeBaseName,
                        lyricDirURL: lyricDirURL,
                        includeTranslation: cfg.includeTranslationInLyric
                    )
                }
                updateTask(taskId: taskId) { item in
                    item.song = fullSong
                    item.actualQuality = actualQuality
                    item.status = .skippedExisting
                    item.progress = 1.0
                    item.fileName = initialFileName
                    item.savedAudioPath = resolvedTargetFile.path
                    item.savedLrcPath = savedLrcPath
                    item.embeddedCover = cfg.embedHdCover
                    item.embeddedLyric = cfg.embedLyrics
                    item.embeddedMetadata = true
                }
                persistTasks()
                return
            }

            // 2. Download audio stream to staging while prefetching 1000P cover & lyrics concurrently
            updateTask(taskId: taskId) { item in
                item.song = fullSong
                item.actualQuality = actualQuality
                item.status = .downloading
                item.fileName = initialFileName
                item.progress = 0.10
            }

            try FileManager.default.createDirectory(at: stagingDirectoryURL, withIntermediateDirectories: true)
            let safeToken = SecurityGuards.sanitizeStagingToken(taskId)
            let stagingFileURL = stagingDirectoryURL.appendingPathComponent("\(safeToken)_\(initialFileName)")
            defer { try? FileManager.default.removeItem(at: stagingFileURL) }

            let needLyric = cfg.embedLyrics || cfg.saveStandaloneLrcFile
            async let prefetchedCover: Data? = cfg.embedHdCover ? fetchHighDefCoverBytes(song: fullSong) : nil
            async let prefetchedLyric: String = needLyric
                ? (await dependencies.fetchLyricForExport?(fullSong, cfg.includeTranslationInLyric) ?? "")
                : ""

            try await downloadAudioStreamToFile(
                urlString: resolved.url,
                headers: resolved.headers,
                destFileURL: stagingFileURL,
                expectedSize: resolved.fileSizeBytes,
                taskId: taskId
            )

            let hdCoverBytes = await prefetchedCover
            let lrcText = await prefetchedLyric

            try Task.checkCancellation()
            if let denied = permissionDeniedReason() {
                throw NSError(domain: "BreezeDownload", code: 403, userInfo: [NSLocalizedDescriptionKey: denied])
            }

            // 3. Detect true container magic & embed cover/tags/lyrics atomically
            let detectedFormat = AudioMetadataEmbedder.detectFormat(fileURL: stagingFileURL, fallbackExtension: initialExt)
            let finalExt = detectedFormat.preferredFileExtension.isEmpty ? initialExt : detectedFormat.preferredFileExtension
            let finalFileName = "\(safeBaseName)\(finalExt)"

            updateTask(taskId: taskId) { item in
                item.status = .embedding
                item.fileName = finalFileName
                item.progress = 0.85
            }

            let tagMeta = AudioTagMetadata(
                title: fullSong.title,
                artist: fullSong.artist,
                album: fullSong.album,
                publishDate: fullSong.publishDate,
                songHash: resolved.resolvedHash.isEmpty ? fullSong.hash : resolved.resolvedHash,
                qualityLabel: actualQuality.label,
                coverBytes: hdCoverBytes,
                coverMimeType: AudioMetadataEmbedder.detectImageMimeType(hdCoverBytes),
                lrcText: cfg.embedLyrics ? lrcText : ""
            )
            let embedSuccess = AudioMetadataEmbedder.embedMetadata(into: stagingFileURL, metadata: tagMeta)

            // 4. Final compliance gate + per-target-path serialization lock before atomic export
            let finalAudioURL = audioDirURL.appendingPathComponent(finalFileName)
            let savedAudioPath = try await withTargetPathLock(finalAudioURL.standardizedFileURL.path) {
                if let denied = self.permissionDeniedReason() {
                    throw NSError(domain: "BreezeDownload", code: 403, userInfo: [NSLocalizedDescriptionKey: denied])
                }
                return try Self.exportFileAtomically(sourceURL: stagingFileURL, destinationURL: finalAudioURL)
            }

            // 5. Optional standalone `.lrc` export
            var savedLrcPath = ""
            if cfg.saveStandaloneLrcFile && !lrcText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let lrcURL = lyricDirURL.appendingPathComponent("\(safeBaseName).lrc")
                savedLrcPath = (try? await withTargetPathLock(lrcURL.standardizedFileURL.path) {
                    try Self.writeTextAtomically(lrcText, to: lrcURL)
                }) ?? ""
            }

            sessionCompletedCount += 1
            updateTask(taskId: taskId) { item in
                item.song = fullSong
                item.actualQuality = actualQuality
                item.status = .completed
                item.progress = 1.0
                item.fileName = finalFileName
                item.savedAudioPath = savedAudioPath
                item.savedLrcPath = savedLrcPath
                item.embeddedCover = (hdCoverBytes?.isEmpty == false) && embedSuccess
                item.embeddedLyric = cfg.embedLyrics && !lrcText.isEmpty && embedSuccess
                item.embeddedMetadata = embedSuccess
            }
            persistTasks()
        } catch is CancellationError {
            finishTaskFailed(taskId: taskId, message: "下载任务已取消")
        } catch {
            finishTaskFailed(taskId: taskId, message: error.localizedDescription)
        }
    }

    // MARK: - Streaming SSRF-Safe HTTP Download

    private func downloadAudioStreamToFile(
        urlString: String,
        headers: [String: String],
        destFileURL: URL,
        expectedSize: Int64,
        taskId: String
    ) async throws {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "BreezeDownload", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效的音频下载地址"])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }

        let (asyncBytes, response) = try await urlSession.bytes(for: request)
        guard let httpResp = response as? HTTPURLResponse,
              (200 ... 299).contains(httpResp.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(domain: "BreezeDownload", code: code, userInfo: [NSLocalizedDescriptionKey: "音频下载响应异常 (HTTP \(code))"])
        }

        let contentLength = httpResp.expectedContentLength
        if contentLength > SecurityGuards.maxAudioStreamBytes {
            throw NSError(domain: "BreezeDownload", code: 413, userInfo: [NSLocalizedDescriptionKey: "音频响应大小超出安全上限，已阻断写入"])
        }
        let total = contentLength > 0 ? contentLength : expectedSize

        let fm = FileManager.default
        try fm.createDirectory(at: destFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: destFileURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: destFileURL)
        defer { try? outHandle.close() }

        var downloaded: Int64 = 0
        var lastEmitBytes: Int64 = 0
        var chunkBuffer = Data()
        chunkBuffer.reserveCapacity(32 * 1024)

        for try await byte in asyncBytes {
            try Task.checkCancellation()
            chunkBuffer.append(byte)
            if chunkBuffer.count >= 32 * 1024 {
                downloaded += Int64(chunkBuffer.count)
                if downloaded > SecurityGuards.maxAudioStreamBytes {
                    throw NSError(domain: "BreezeDownload", code: 413, userInfo: [NSLocalizedDescriptionKey: "音频流超出最大允许体积上限，已中止下载"])
                }
                try outHandle.write(contentsOf: chunkBuffer)
                chunkBuffer.removeAll(keepingCapacity: true)

                if downloaded - lastEmitBytes >= 128 * 1024 {
                    lastEmitBytes = downloaded
                    let frac: Float = total > 0 ? min(max(Float(downloaded) / Float(total), 0), 1) : 0.5
                    updateTask(taskId: taskId) { item in
                        item.downloadedBytes = downloaded
                        item.totalBytes = total
                        item.progress = min(max(0.10 + frac * 0.72, 0.10), 0.82)
                    }
                }
            }
        }
        if !chunkBuffer.isEmpty {
            downloaded += Int64(chunkBuffer.count)
            if downloaded > SecurityGuards.maxAudioStreamBytes {
                throw NSError(domain: "BreezeDownload", code: 413, userInfo: [NSLocalizedDescriptionKey: "音频流超出最大允许体积上限，已中止下载"])
            }
            try outHandle.write(contentsOf: chunkBuffer)
        }
        try outHandle.synchronize()
        updateTask(taskId: taskId) { item in
            item.downloadedBytes = downloaded
            item.totalBytes = max(total, downloaded)
            item.progress = 0.82
        }
    }

    private func fetchHighDefCoverBytes(song: Song) async -> Data? {
        var baseCoverUrl = song.coverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if baseCoverUrl.isEmpty && !song.albumId.isEmpty && song.albumId != "0" {
            baseCoverUrl = await dependencies.fetchAlbumCoverUrl?(song.albumId) ?? ""
        }
        let candidates = Self.buildHighDefCoverUrlCandidates(baseCoverUrl)
        for urlString in candidates {
            guard !Task.isCancelled else { return nil }
            guard SecurityGuards.isSafeExternalMediaUrl(urlString, allowLoopbackForTest: allowLoopbackForTest),
                  let url = URL(string: urlString) else {
                continue
            }
            var req = URLRequest(url: url)
            req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
            if let (data, resp) = try? await urlSession.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200 ... 299).contains(http.statusCode),
               data.count > 512,
               SecurityGuards.isSafeImagePayload(data, maxBytes: SecurityGuards.maxCoverImageBytes) {
                return data
            }
        }
        return nil
    }

    private func ensureStandaloneLrcIfNeeded(
        song: Song,
        baseName: String,
        lyricDirURL: URL,
        includeTranslation: Bool
    ) async -> String {
        let lrcURL = lyricDirURL.appendingPathComponent("\(baseName).lrc")
        if Self.fileSizeAt(lrcURL) > 0 {
            return lrcURL.path
        }
        guard let text = await dependencies.fetchLyricForExport?(song, includeTranslation),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ""
        }
        return (try? await withTargetPathLock(lrcURL.standardizedFileURL.path) {
            try Self.writeTextAtomically(text, to: lrcURL)
        }) ?? ""
    }

    // MARK: - Directory Resolution & Atomic Export

    private func resolveExportDirectory(isAudio: Bool, cfg: MusicDownloadConfig) -> (directoryURL: URL, scopedURL: URL?) {
        if !cfg.customDirectoryBookmarkBase64.isEmpty,
           let bookmarkData = Data(base64Encoded: cfg.customDirectoryBookmarkBase64) {
            var isStale = false
            #if os(macOS)
            let resolveOpts: URL.BookmarkResolutionOptions = [.withSecurityScope]
            #else
            let resolveOpts: URL.BookmarkResolutionOptions = []
            #endif
            if let customRoot = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: resolveOpts,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                let targetDir = isAudio ? customRoot : customRoot.appendingPathComponent("Lyrics", isDirectory: true)
                return (targetDir, customRoot)
            }
        }
        let defaultDir = isAudio
            ? documentsRootURL.appendingPathComponent("Downloads", isDirectory: true)
            : documentsRootURL.appendingPathComponent("Downloads/Lyrics", isDirectory: true)
        return (defaultDir, nil)
    }

    private static func exportFileAtomically(sourceURL: URL, destinationURL: URL) throws -> String {
        let fm = FileManager.default
        let dir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tempDest = dir.appendingPathComponent(".\(destinationURL.lastPathComponent).\(UUID().uuidString.prefix(8)).part")
        defer { try? fm.removeItem(at: tempDest) }

        try fm.copyItem(at: sourceURL, to: tempDest)
        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempDest, backupItemName: nil, options: [])
        } else {
            try fm.moveItem(at: tempDest, to: destinationURL)
        }
        return destinationURL.path
    }

    private static func writeTextAtomically(_ text: String, to destinationURL: URL) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data(text.utf8)
        try data.write(to: destinationURL, options: .atomic)
        return destinationURL.path
    }

    private static func fileSizeAt(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: - Concurrency Primitives (Actor-Safe Bounded Semaphore & Per-Path Lock)

    private func acquireDownloadSlot() async {
        if activeSlotCount < Self.maxConcurrentDownloads {
            activeSlotCount += 1
            return
        }
        await withCheckedContinuation { continuation in
            slotWaiters.append(continuation)
        }
    }

    private func releaseDownloadSlot() {
        if !slotWaiters.isEmpty {
            let next = slotWaiters.removeFirst()
            next.resume()
        } else {
            activeSlotCount = max(0, activeSlotCount - 1)
        }
    }

    private func withTargetPathLock<T: Sendable>(_ normalizedPath: String, operation: () async throws -> T) async rethrows -> T {
        if lockedPaths.contains(normalizedPath) {
            await withCheckedContinuation { continuation in
                pathLockWaiters[normalizedPath, default: []].append(continuation)
            }
        } else {
            lockedPaths.insert(normalizedPath)
        }
        defer {
            if var waiters = pathLockWaiters[normalizedPath], !waiters.isEmpty {
                let next = waiters.removeFirst()
                if waiters.isEmpty {
                    pathLockWaiters.removeValue(forKey: normalizedPath)
                } else {
                    pathLockWaiters[normalizedPath] = waiters
                }
                next.resume()
            } else {
                lockedPaths.remove(normalizedPath)
            }
        }
        return try await operation()
    }

    // MARK: - Task & Badge Bookkeeping

    private func updateTask(taskId: String, transform: (inout DownloadTaskItem) -> Void) {
        guard let idx = tasks.firstIndex(where: { $0.taskId == taskId }) else { return }
        let wasActive = Self.isActiveStatus(tasks[idx].status)
        transform(&tasks[idx])
        let nowActive = Self.isActiveStatus(tasks[idx].status)
        if wasActive && !nowActive {
            let anyRemainingActive = tasks.contains { Self.isActiveStatus($0.status) }
            if !anyRemainingActive && (sessionCompletedCount > 0 || sessionFailedCount > 0) {
                hasUnseenSessionCompletion = true
            }
        }
        emitSnapshot()
    }

    private func finishTaskFailed(taskId: String, message: String) {
        sessionFailedCount += 1
        updateTask(taskId: taskId) { item in
            item.status = .failed
            item.errorMessage = message
        }
        persistTasks()
    }

    private func computeBadgeState() -> DownloadShortcutBadgeState {
        let active = tasks.filter { Self.isActiveStatus($0.status) }
        let overallProgress: Float
        if active.isEmpty {
            overallProgress = 0
        } else {
            overallProgress = active.reduce(0) { $0 + $1.progress } / Float(active.count)
        }
        return DownloadShortcutBadgeState(
            activeCount: active.count,
            overallProgress: min(max(overallProgress, 0), 1),
            completedInSessionCount: sessionCompletedCount,
            failedInSessionCount: sessionFailedCount,
            hasUnseenSessionCompletion: hasUnseenSessionCompletion
        )
    }

    private func trimTaskHistoryLocked() {
        if tasks.count > Self.maxRetainedHistoryTasks {
            tasks = Array(tasks.prefix(Self.maxRetainedHistoryTasks))
        }
    }

    private func persistTasks() {
        try? store.writeCodable(tasks, toRelativePath: Self.tasksRelativePath)
    }

    private func emitSnapshot() {
        onSnapshotChanged?(currentSnapshot())
    }

    private static func isActiveStatus(_ status: DownloadTaskStatus) -> Bool {
        switch status {
        case .queued, .resolving, .downloading, .embedding:
            return true
        case .completed, .skippedExisting, .failed:
            return false
        }
    }

    private static func songDedupKey(song: Song, quality: AudioQuality) -> String {
        let base = !song.hash.isEmpty ? song.hash.lowercased() : "\(song.artist.lowercased())|\(song.title.lowercased())"
        return "\(base)|\(quality.rawValue)"
    }
}
