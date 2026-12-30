import BreezeCore
import CryptoKit
import Foundation
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Snapshot of the local music library state emitted to UI observers.
public struct LocalMusicLibrarySnapshot: Sendable {
    public var folders: [LocalMusicFolder]
    public var lyricFolders: [LocalLyricFolder]
    public var tracks: [LocalAudioTrack]
    public var summary: LocalLibrarySummary
    public var scanProgress: LocalScanProgress

    public init(
        folders: [LocalMusicFolder] = [],
        lyricFolders: [LocalLyricFolder] = [],
        tracks: [LocalAudioTrack] = [],
        summary: LocalLibrarySummary = LocalLibrarySummary(),
        scanProgress: LocalScanProgress = LocalScanProgress()
    ) {
        self.folders = folders
        self.lyricFolders = lyricFolders
        self.tracks = tracks
        self.summary = summary
        self.scanProgress = scanProgress
    }
}

/// Resolution result for the first 4 local tiers of the 5-tier lyric pipeline.
public enum LocalLyricTierSource: String, Sendable {
    case manualBinding = "MANUAL_BINDING"
    case sidecarFile = "SIDECAR_FILE"
    case externalLyricDirectory = "EXTERNAL_LYRIC_DIRECTORY"
    case embeddedTag = "EMBEDDED_TAG"
}

public struct LocalLyricResolution: Sendable {
    public var source: LocalLyricTierSource
    public var lyric: LyricData
    public var resolvedUri: String

    public init(source: LocalLyricTierSource, lyric: LyricData, resolvedUri: String = "") {
        self.source = source
        self.lyric = lyric
        self.resolvedUri = resolvedUri
    }
}

/// iOS 3-channel local music library service:
/// 1. Files.app shared `Documents/` auto incremental scan (zero authorization required);
/// 2. External folders authorized via iOS Security-Scoped Bookmarks (iCloud Drive / On My iPhone / USB-C SSD);
/// 3. Single-file import / "Open in BreezeMusic" into `Documents/Imported/`.
///
/// Also maintains an isolated persistent cover cache (immune to stream cache clearing) and
/// implements tiers 1–4 of the 5-tier local lyric priority pipeline.
public actor LocalMusicLibraryService {
    public static let sharedDocumentsFolderId = "ios_shared_documents"
    public static let importedSingleFilesFolderId = "ios_imported_files"
    public static let indexRelativePath = "local_music_index_v1.json"
    public static let coverSubdirectoryName = "local_music_covers"
    public static let maxCoverDimensionPx: Int = 640
    public static let maxLyricFileBytes: Int = 512 * 1024

    private struct PersistedIndexPayload: Codable {
        var version: Int = 1
        var folders: [LocalMusicFolder] = []
        var lyricFolders: [LocalLyricFolder] = []
        var tracks: [LocalAudioTrack] = []
        var externalLyricIndex: [String: String] = [:]
        var nextAddedOrder: Int64 = 1
    }

    private let store: AtomicFileStore
    private let sharedDocumentsURL: URL
    private let coverDirectoryURL: URL

    private var folders: [LocalMusicFolder] = []
    private var lyricFolders: [LocalLyricFolder] = []
    private var tracks: [LocalAudioTrack] = []
    private var tracksById: [String: LocalAudioTrack] = [:]
    private var externalLyricIndex: [String: String] = [:]
    private var nextAddedOrder: Int64 = 1
    private var scanProgress = LocalScanProgress()

    private var krcLyricDecoder: (@Sendable (Data) -> LyricData?)?
    private var onSnapshotChanged: (@Sendable (LocalMusicLibrarySnapshot) -> Void)?
    private var onScanProgressChanged: (@Sendable (LocalScanProgress) -> Void)?

    public init(
        store: AtomicFileStore = AtomicFileStore(container: .applicationSupport(subdirectory: "BreezeMusic")),
        sharedDocumentsURL: URL? = nil,
        krcLyricDecoder: (@Sendable (Data) -> LyricData?)? = nil
    ) {
        self.store = store
        self.sharedDocumentsURL = sharedDocumentsURL
            ?? AtomicFileStore.resolveDirectoryURL(for: .documents(subdirectory: ""))
        self.coverDirectoryURL = store.baseDirectory
            .appendingPathComponent(Self.coverSubdirectoryName, isDirectory: true)
        self.krcLyricDecoder = krcLyricDecoder
        if let loaded = Self.loadPersistedIndex(
            from: store,
            currentDocumentsURL: self.sharedDocumentsURL,
            currentCoverDirectoryURL: self.coverDirectoryURL
        ) {
            self.folders = loaded.folders
            self.lyricFolders = loaded.lyricFolders
            self.tracks = loaded.tracks
            self.tracksById = loaded.tracksById
            self.externalLyricIndex = loaded.externalLyricIndex
            self.nextAddedOrder = loaded.nextAddedOrder
        }
    }

    // MARK: - Configuration & Observers

    public func setCallbacks(
        onSnapshotChanged: (@Sendable (LocalMusicLibrarySnapshot) -> Void)? = nil,
        onScanProgressChanged: (@Sendable (LocalScanProgress) -> Void)? = nil
    ) {
        self.onSnapshotChanged = onSnapshotChanged
        self.onScanProgressChanged = onScanProgressChanged
    }

    public func setKrcLyricDecoder(_ decoder: (@Sendable (Data) -> LyricData?)?) {
        self.krcLyricDecoder = decoder
    }

    public func currentSnapshot() -> LocalMusicLibrarySnapshot {
        LocalMusicLibrarySnapshot(
            folders: folders,
            lyricFolders: lyricFolders,
            tracks: tracks,
            summary: LocalMusicQueryEngine.summarize(
                tracks: tracks,
                folders: folders,
                lyricFolders: lyricFolders
            ),
            scanProgress: scanProgress
        )
    }

    public func track(byId id: String) -> LocalAudioTrack? {
        tracksById[id]
    }

    // MARK: - Channel 1: Files.app Shared Documents Auto Scan

    /// Registers (if absent) and incrementally scans the Files.app shared `Documents/` root.
    @discardableResult
    public func scanSharedDocumentsFolder() async -> LocalMusicFolder {
        try? FileManager.default.createDirectory(at: sharedDocumentsURL, withIntermediateDirectories: true)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let folder: LocalMusicFolder
        if let existing = folders.first(where: { $0.id == Self.sharedDocumentsFolderId }) {
            folder = existing
        } else {
            folder = LocalMusicFolder(
                id: Self.sharedDocumentsFolderId,
                treeUri: sharedDocumentsURL.absoluteString,
                securityScopedBookmarkBase64: "",
                isSharedDocumentsRoot: true,
                displayName: "「文件」共享音乐目录",
                relativePathLabel: "我的 iPhone / 微风音乐",
                addedAtMs: nowMs
            )
            folders.insert(folder, at: 0)
        }
        return await scanSingleFolder(folder: folder, resolvedURL: sharedDocumentsURL)
    }

    // MARK: - Channel 2: External Folders (Security-Scoped Bookmarks)

    /// Authorizes an external music folder picked via `UIDocumentPickerViewController`, persists
    /// its Security-Scoped Bookmark, and immediately runs an incremental scan.
    @discardableResult
    public func addExternalMusicFolder(folderURL: URL) async throws -> LocalMusicFolder {
        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { folderURL.stopAccessingSecurityScopedResource() }
        }

        let bookmarkBase64 = try createBookmarkBase64(for: folderURL)
        let canonical = folderURL.standardizedFileURL.absoluteString
        let folderId = "ext_" + shortSha1Hex(canonical)
        let displayName = folderURL.lastPathComponent.isEmpty ? "外部音乐目录" : folderURL.lastPathComponent
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        let existing = folders.first(where: { $0.id == folderId })
        let folder = LocalMusicFolder(
            id: folderId,
            treeUri: canonical,
            securityScopedBookmarkBase64: bookmarkBase64,
            isSharedDocumentsRoot: false,
            displayName: displayName,
            relativePathLabel: folderURL.path,
            addedAtMs: existing?.addedAtMs ?? nowMs
        )
        folders.removeAll { $0.id == folderId }
        folders.append(folder)
        return await scanSingleFolder(folder: folder, resolvedURL: folderURL)
    }

    /// Authorizes an external standalone lyric folder (`.lrc` / `.krc`) and rebuilds the match index.
    @discardableResult
    public func addExternalLyricFolder(folderURL: URL) async throws -> LocalLyricFolder {
        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { folderURL.stopAccessingSecurityScopedResource() }
        }

        let bookmarkBase64 = try createBookmarkBase64(for: folderURL)
        let canonical = folderURL.standardizedFileURL.absoluteString
        let folderId = "lrc_" + shortSha1Hex(canonical)
        let displayName = folderURL.lastPathComponent.isEmpty ? "独立歌词目录" : folderURL.lastPathComponent
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        let lf = LocalLyricFolder(
            id: folderId,
            treeUri: canonical,
            securityScopedBookmarkBase64: bookmarkBase64,
            displayName: displayName,
            relativePathLabel: folderURL.path,
            lyricFileCount: 0,
            addedAtMs: nowMs
        )
        lyricFolders.removeAll { $0.id == folderId }
        lyricFolders.append(lf)
        await rebuildExternalLyricIndex()
        recomputeAndPersist()
        return lyricFolders.first(where: { $0.id == folderId }) ?? lf
    }

    /// Rescans all registered music folders (shared Documents + all external Bookmarks) and lyric folders.
    public func rescanAllFolders() async {
        _ = await scanSharedDocumentsFolder()
        let externalFolders = folders.filter { !$0.isSharedDocumentsRoot }
        for folder in externalFolders {
            guard !Task.isCancelled else { break }
            if let (url, refreshedBookmark) = resolveAuthorizedURL(
                treeUri: folder.treeUri,
                bookmarkBase64: folder.securityScopedBookmarkBase64
            ) {
                var updatedFolder = folder
                if let refreshedBookmark {
                    updatedFolder.securityScopedBookmarkBase64 = refreshedBookmark
                }
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                }
                _ = await scanSingleFolder(folder: updatedFolder, resolvedURL: url)
            }
        }
        await rebuildExternalLyricIndex()
        recomputeAndPersist()
    }

    public func removeMusicFolder(folderId: String) {
        folders.removeAll { $0.id == folderId }
        tracks.removeAll { $0.folderId == folderId }
        gcOrphanCovers()
        recomputeAndPersist()
    }

    public func removeLyricFolder(folderId: String) async {
        lyricFolders.removeAll { $0.id == folderId }
        await rebuildExternalLyricIndex()
        recomputeAndPersist()
    }

    // MARK: - Channel 3: Single-File Import ("Open in BreezeMusic" / Document Picker)

    /// Imports a single audio file (optionally copying external security-scoped files into `Documents/Imported/`).
    @discardableResult
    public func importSingleAudioFile(
        sourceURL: URL,
        copyIntoDocumentsIfExternal: Bool = true
    ) async throws -> LocalAudioTrack {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let fileName = sourceURL.lastPathComponent
        guard LocalAudioMetadataParser.isSupportedAudioFileName(fileName) else {
            throw NSError(
                domain: "BreezeLocalMusic",
                code: 415,
                userInfo: [NSLocalizedDescriptionKey: "不支持的本地音频格式：\(fileName)"]
            )
        }

        let targetURL: URL
        let isInsideSharedDocs = sourceURL.standardizedFileURL.path.hasPrefix(sharedDocumentsURL.standardizedFileURL.path)
        if copyIntoDocumentsIfExternal && !isInsideSharedDocs {
            let importDir = sharedDocumentsURL.appendingPathComponent("Imported", isDirectory: true)
            try FileManager.default.createDirectory(at: importDir, withIntermediateDirectories: true)
            let safeName = SecurityGuards.sanitizeFilename(fileName)
            let candidate = importDir.appendingPathComponent(safeName)
            if FileManager.default.fileExists(atPath: candidate.path) {
                try? FileManager.default.removeItem(at: candidate)
            }
            try FileManager.default.copyItem(at: sourceURL, to: candidate)
            targetURL = candidate
        } else {
            targetURL = sourceURL.standardizedFileURL
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: targetURL.path)
        let sizeBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let modMs = Int64(((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1000)
        let uriStr = targetURL.absoluteString
        let trackId = stableTrackId(for: targetURL, fallbackUri: uriStr)

        let parsed = await LocalAudioMetadataParser.parse(
            url: targetURL,
            fileName: targetURL.lastPathComponent,
            fileSizeBytes: sizeBytes
        )
        let coverPath = parsed.coverBytes.flatMap { saveScaledCover($0) } ?? ""
        let existing = tracksById[trackId]
        let order = existing?.addedOrder ?? consumeNextOrder()

        let folderId = isInsideSharedDocs || copyIntoDocumentsIfExternal
            ? Self.sharedDocumentsFolderId
            : Self.importedSingleFilesFolderId
        let folderName = (folderId == Self.sharedDocumentsFolderId) ? "「文件」共享音乐目录" : "单曲导入"

        let track = LocalAudioTrack(
            id: trackId,
            uri: uriStr,
            fileName: targetURL.lastPathComponent,
            folderId: folderId,
            folderName: folderName,
            title: parsed.title,
            artist: parsed.artist,
            artists: parsed.artists,
            album: parsed.album,
            year: parsed.year,
            format: parsed.format,
            qualityTier: parsed.qualityTier,
            sampleRateHz: parsed.sampleRateHz,
            bitDepth: parsed.bitDepth,
            bitrateKbps: parsed.bitrateKbps,
            durationMs: parsed.durationMs,
            fileSizeBytes: sizeBytes,
            lastModifiedMs: modMs,
            addedOrder: order,
            coverFilePath: coverPath,
            embeddedLyric: parsed.embeddedLyric,
            sidecarLyricUri: findSiblingSidecarLyric(forAudioURL: targetURL),
            manualLyricUri: existing?.manualLyricUri ?? "",
            replayGainDb: parsed.replayGainDb
        )

        tracks.removeAll { $0.id == trackId }
        tracks.append(track)
        tracks.sort { $0.addedOrder < $1.addedOrder }
        recomputeAndPersist()
        return track
    }

    // MARK: - Single-Track Manual Lyric Binding & 5-Tier Local Lyric Pipeline (Tiers 1–4)

    public func bindManualLyric(trackId: String, lyricURL: URL?) {
        let uriStr = lyricURL?.standardizedFileURL.absoluteString ?? ""
        if let idx = tracks.firstIndex(where: { $0.id == trackId }) {
            tracks[idx].manualLyricUri = uriStr
            recomputeAndPersist()
        }
    }

    /// Resolves local lyrics across Tiers 1–4 before falling back to online (Tier 5):
    /// 1. `manualLyricUri` (per-track manual binding)
    /// 2. `sidecarLyricUri` (same directory, same basename; `.krc` > `.lrc`)
    /// 3. `externalLyricIndex` (standalone lyric folders matched via normalized keys)
    /// 4. `embeddedLyric` (FLAC/MP3/M4A/APE tag)
    public func resolveLocalLyric(for track: LocalAudioTrack) -> LocalLyricResolution? {
        // Tier 1: Manual binding
        let manual = track.manualLyricUri.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty, let parsed = loadLyricFromUriString(manual, associatedFolderId: track.folderId) {
            return LocalLyricResolution(source: .manualBinding, lyric: parsed, resolvedUri: manual)
        }

        // Tier 2: Sidecar file in same directory
        let sidecar = track.sidecarLyricUri.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sidecar.isEmpty, let parsed = loadLyricFromUriString(sidecar, associatedFolderId: track.folderId) {
            return LocalLyricResolution(source: .sidecarFile, lyric: parsed, resolvedUri: sidecar)
        }

        // Tier 3: External standalone lyric directories
        let candidateKeys = buildExternalLyricMatchKeys(for: track)
        for key in candidateKeys {
            if let uriStr = externalLyricIndex[key],
               let parsed = loadLyricFromExternalLyricFolders(uriString: uriStr) {
                return LocalLyricResolution(source: .externalLyricDirectory, lyric: parsed, resolvedUri: uriStr)
            }
        }

        // Tier 4: Embedded tag lyric
        let embedded = track.embeddedLyric.trimmingCharacters(in: .whitespacesAndNewlines)
        if !embedded.isEmpty {
            let parsed = Self.parseLrcText(embedded)
            if !parsed.isEmpty {
                return LocalLyricResolution(source: .embeddedTag, lyric: parsed, resolvedUri: "")
            }
        }

        // Tier 5 (online match) handled by upper coordinator layer
        return nil
    }

    /// Opens an authorized URL for playback of a local track (handling Security-Scoped folder scopes transparently).
    public func resolvePlayableURL(for track: LocalAudioTrack) -> (url: URL, scopedFolderURL: URL?)? {
        guard let fileURL = URL(string: track.uri), fileURL.isFileURL else {
            let pathURL = URL(fileURLWithPath: track.uri)
            return FileManager.default.fileExists(atPath: pathURL.path) ? (pathURL, nil) : nil
        }
        if let folder = folders.first(where: { $0.id == track.folderId }),
           !folder.isSharedDocumentsRoot,
           let (folderURL, _) = resolveAuthorizedURL(
               treeUri: folder.treeUri,
               bookmarkBase64: folder.securityScopedBookmarkBase64
           ) {
            return (fileURL, folderURL)
        }
        return (fileURL, nil)
    }

    // MARK: - LRC Parser & Match Key Normalization (Unit-Testable)

    /// Normalizes filenames / titles / artist pairs into canonical lookup keys matching Android `normalizeMatchKey`.
    public static func normalizeMatchKey(_ raw: String) -> String {
        let stripped = stripKnownAudioFileExtension(raw)
            .replacingOccurrences(of: ".lrc", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: ".krc", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: ".txt", with: "", options: .caseInsensitive)
        var out = ""
        out.reserveCapacity(stripped.count)
        for scalar in stripped.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar.value >= 0x4E00 {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    /// Parses standard and multi-timestamp LRC text (including bilingual lines sharing identical timestamps).
    public static func parseLrcText(_ rawText: String) -> LyricData {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")

        struct TimestampedEntry {
            let timeMs: Int64
            let text: String
        }

        var entries: [TimestampedEntry] = []
        var plainFallbackLines: [String] = []

        for rawLine in rawLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let (timestamps, bodyText) = extractLrcTimestamps(from: trimmed)
            if !timestamps.isEmpty {
                let cleanBody = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanBody.isEmpty else { continue }
                for ts in timestamps {
                    entries.append(TimestampedEntry(timeMs: ts, text: cleanBody))
                }
            } else if !isLrcMetadataTag(trimmed) {
                plainFallbackLines.append(trimmed)
            }
        }

        if entries.isEmpty {
            // Unsynced plain text lyric fallback
            guard !plainFallbackLines.isEmpty else { return .empty }
            let lines = plainFallbackLines.enumerated().map { idx, text in
                LyricLine(startTimeMs: Int64(idx) * 3_000, durationMs: 3_000, text: text)
            }
            return LyricData(lines: lines, rawText: rawText, isKrc: false)
        }

        entries.sort { $0.timeMs < $1.timeMs }

        // Merge consecutive entries sharing the exact same timestamp (<= 20ms) as original + bilingual translation
        var mergedLines: [LyricLine] = []
        for entry in entries {
            if let lastIdx = mergedLines.indices.last,
               abs(mergedLines[lastIdx].startTimeMs - entry.timeMs) <= 20,
               mergedLines[lastIdx].translation == nil,
               mergedLines[lastIdx].text != entry.text {
                mergedLines[lastIdx].translation = entry.text
            } else {
                mergedLines.append(LyricLine(startTimeMs: entry.timeMs, durationMs: 0, text: entry.text))
            }
        }

        // Compute line durations from next line start
        for idx in mergedLines.indices {
            if idx + 1 < mergedLines.count {
                mergedLines[idx].durationMs = max(500, mergedLines[idx + 1].startTimeMs - mergedLines[idx].startTimeMs)
            } else {
                mergedLines[idx].durationMs = 5_000
            }
        }

        return LyricData(lines: mergedLines, rawText: rawText, isKrc: false)
    }

    // MARK: - Internal Folder BFS Scan & Incremental Merge

    private struct ScannedFileEntry {
        let url: URL
        let fileName: String
        let parentPath: String
        let sizeBytes: Int64
        let lastModifiedMs: Int64
    }

    private func scanSingleFolder(folder: LocalMusicFolder, resolvedURL: URL) async -> LocalMusicFolder {
        updateScanProgress(LocalScanProgress(
            isScanning: true,
            currentFolderName: folder.displayName,
            scannedFiles: 0,
            importedTracks: 0,
            message: "正在扫描「\(folder.displayName)」…"
        ))

        defer {
            updateScanProgress(LocalScanProgress(isScanning: false))
        }

        var audioEntries: [ScannedFileEntry] = []
        var sidecarLyrics: [String: String] = [:] // "parentPath|baseLower" -> fileURI
        var seenUris = Set<String>()

        let resourceKeys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .nameKey]
        let fm = FileManager.default
        guard fm.fileExists(atPath: resolvedURL.path) else {
            return folder
        }

        var scannedCount = 0
        if let enumerator = fm.enumerator(
            at: resolvedURL,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) {
            while let nextObj = enumerator.nextObject() {
                guard !Task.isCancelled else { break }
                guard let fileURL = nextObj as? URL else { continue }
                let values = try? fileURL.resourceValues(forKeys: Set(resourceKeys))
                if values?.isDirectory == true { continue }

                let name = values?.name ?? fileURL.lastPathComponent
                guard !name.isEmpty, !name.hasPrefix(".") else { continue }
                scannedCount += 1

                let parentPath = fileURL.deletingLastPathComponent().standardizedFileURL.path
                let uriStr = fileURL.standardizedFileURL.absoluteString

                if LocalAudioMetadataParser.isSupportedAudioFileName(name) {
                    if seenUris.insert(uriStr).inserted {
                        let sizeBytes = Int64(values?.fileSize ?? 0)
                        let modMs = Int64(((values?.contentModificationDate)?.timeIntervalSince1970 ?? 0) * 1000)
                        audioEntries.append(ScannedFileEntry(
                            url: fileURL.standardizedFileURL,
                            fileName: name,
                            parentPath: parentPath,
                            sizeBytes: sizeBytes,
                            lastModifiedMs: modMs
                        ))
                    }
                } else if LocalAudioMetadataParser.isSupportedLyricFileName(name) {
                    let baseLower = (name as NSString).deletingPathExtension.lowercased()
                    let sidecarKey = "\(parentPath)|\(baseLower)"
                    if sidecarLyrics[sidecarKey] == nil || name.lowercased().hasSuffix(".krc") {
                        sidecarLyrics[sidecarKey] = uriStr
                    }
                }

                if scannedCount % 25 == 0 {
                    updateScanProgress(LocalScanProgress(
                        isScanning: true,
                        currentFolderName: folder.displayName,
                        scannedFiles: scannedCount,
                        importedTracks: 0,
                        message: "正在检索「\(folder.displayName)」(\(scannedCount) 个文件)…"
                    ))
                }
            }
        }

        // Incremental comparison against existing tracks in this folder
        let existingByUri: [String: LocalAudioTrack] = Dictionary(
            uniqueKeysWithValues: tracks.filter { $0.folderId == folder.id }.map { ($0.uri, $0) }
        )
        let totalDocs = audioEntries.count
        var folderTracks: [LocalAudioTrack] = []
        folderTracks.reserveCapacity(totalDocs)

        for (idx, doc) in audioEntries.enumerated() {
            guard !Task.isCancelled else { break }
            let uriStr = doc.url.absoluteString
            let baseLower = (doc.fileName as NSString).deletingPathExtension.lowercased()
            let sidecarUri = sidecarLyrics["\(doc.parentPath)|\(baseLower)"] ?? ""
            let existing = existingByUri[uriStr]
            let assignedOrder = existing?.addedOrder ?? consumeNextOrder()

            if let existing,
               existing.fileSizeBytes == doc.sizeBytes,
               existing.lastModifiedMs == doc.lastModifiedMs,
               (existing.coverFilePath.isEmpty || fm.fileExists(atPath: existing.coverFilePath)) {
                var reused = existing
                reused.folderName = folder.displayName
                reused.sidecarLyricUri = sidecarUri
                folderTracks.append(reused)
            } else {
                let trackId = existing?.id ?? stableTrackId(for: doc.url, fallbackUri: uriStr)
                let parsed = await LocalAudioMetadataParser.parse(
                    url: doc.url,
                    fileName: doc.fileName,
                    fileSizeBytes: doc.sizeBytes
                )
                let coverPath = parsed.coverBytes.flatMap { saveScaledCover($0) } ?? ""
                let track = LocalAudioTrack(
                    id: trackId,
                    uri: uriStr,
                    fileName: doc.fileName,
                    folderId: folder.id,
                    folderName: folder.displayName,
                    title: parsed.title,
                    artist: parsed.artist,
                    artists: parsed.artists,
                    album: parsed.album,
                    year: parsed.year,
                    format: parsed.format,
                    qualityTier: parsed.qualityTier,
                    sampleRateHz: parsed.sampleRateHz,
                    bitDepth: parsed.bitDepth,
                    bitrateKbps: parsed.bitrateKbps,
                    durationMs: parsed.durationMs,
                    fileSizeBytes: doc.sizeBytes,
                    lastModifiedMs: doc.lastModifiedMs,
                    addedOrder: assignedOrder,
                    coverFilePath: coverPath,
                    embeddedLyric: parsed.embeddedLyric,
                    sidecarLyricUri: sidecarUri,
                    manualLyricUri: existing?.manualLyricUri ?? "",
                    replayGainDb: parsed.replayGainDb
                )
                folderTracks.append(track)
            }

            let done = idx + 1
            if done % 5 == 0 || done == totalDocs {
                updateScanProgress(LocalScanProgress(
                    isScanning: true,
                    currentFolderName: folder.displayName,
                    scannedFiles: totalDocs,
                    importedTracks: done,
                    message: "正在解析音质与标签 (\(done)/\(totalDocs))…"
                ))
            }
        }

        let updatedFolder = LocalMusicFolder(
            id: folder.id,
            treeUri: folder.treeUri,
            securityScopedBookmarkBase64: folder.securityScopedBookmarkBase64,
            isSharedDocumentsRoot: folder.isSharedDocumentsRoot,
            displayName: folder.displayName,
            relativePathLabel: folder.relativePathLabel,
            addedAtMs: folder.addedAtMs,
            lastScanAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            trackCount: folderTracks.count,
            hiResCount: folderTracks.filter(\.isHiRes).count,
            losslessCount: folderTracks.filter { !$0.isHiRes && $0.isLossless }.count,
            totalBytes: folderTracks.reduce(0) { $0 + max(0, $1.fileSizeBytes) }
        )

        tracks.removeAll { $0.folderId == folder.id }
        tracks.append(contentsOf: folderTracks)
        tracks.sort { $0.addedOrder < $1.addedOrder }

        if let fIdx = folders.firstIndex(where: { $0.id == folder.id }) {
            folders[fIdx] = updatedFolder
        } else {
            folders.append(updatedFolder)
        }

        gcOrphanCovers()
        recomputeAndPersist()
        return updatedFolder
    }

    private func rebuildExternalLyricIndex() async {
        var merged: [String: String] = [:]
        var updatedFolders: [LocalLyricFolder] = []
        let fm = FileManager.default

        for lf in lyricFolders {
            guard !Task.isCancelled else { break }
            var count = 0
            var nextLf = lf
            if let (url, refreshedBookmark) = resolveAuthorizedURL(
                treeUri: lf.treeUri,
                bookmarkBase64: lf.securityScopedBookmarkBase64
            ) {
                if let refreshedBookmark {
                    nextLf.securityScopedBookmarkBase64 = refreshedBookmark
                }
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                }
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isDirectoryKey, .nameKey],
                    options: [.skipsHiddenFiles]
                ) {
                    while let nextObj = enumerator.nextObject() {
                        guard !Task.isCancelled else { break }
                        guard let fileURL = nextObj as? URL else { continue }
                        let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .nameKey])
                        if values?.isDirectory == true { continue }
                        let name = values?.name ?? fileURL.lastPathComponent
                        guard LocalAudioMetadataParser.isSupportedLyricFileName(name) else { continue }
                        count += 1
                        let uriStr = fileURL.standardizedFileURL.absoluteString
                        let key = Self.normalizeMatchKey(name)
                        if !key.isEmpty && (merged[key] == nil || name.lowercased().hasSuffix(".krc")) {
                            merged[key] = uriStr
                        }
                        let base = (name as NSString).deletingPathExtension
                        if let dashRange = base.range(of: " - ") {
                            let titleOnly = Self.normalizeMatchKey(String(base[dashRange.upperBound...]))
                            if !titleOnly.isEmpty && merged[titleOnly] == nil {
                                merged[titleOnly] = uriStr
                            }
                        }
                    }
                }
            }
            nextLf.lyricFileCount = count
            updatedFolders.append(nextLf)
        }
        lyricFolders = updatedFolders
        externalLyricIndex = merged
    }

    // MARK: - Cover Cache (Isolated in Application Support, Content-Deduplicated, Max 640px JPEG)

    private func saveScaledCover(_ rawBytes: Data) -> String? {
        guard SecurityGuards.isSafeImagePayload(rawBytes, maxBytes: LocalAudioMetadataParser.maxCoverBytes) else {
            return nil
        }
        try? store.ensureDirectoryExists(at: coverDirectoryURL)

        let dedupName = computeCoverContentKey(rawBytes)
        let outURL = coverDirectoryURL.appendingPathComponent("\(dedupName).jpg")
        let fm = FileManager.default
        if fm.fileExists(atPath: outURL.path),
           let size = (try? fm.attributesOfItem(atPath: outURL.path)[.size] as? NSNumber)?.int64Value,
           size > 128 {
            return outURL.path
        }

        let jpegData = downscaleCoverToJPEG(rawBytes, maxDimensionPx: Self.maxCoverDimensionPx) ?? rawBytes
        do {
            try jpegData.write(to: outURL, options: .atomic)
            var mutableURL = outURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutableURL.setResourceValues(values)
            return outURL.path
        } catch {
            return nil
        }
    }

    private func downscaleCoverToJPEG(_ rawBytes: Data, maxDimensionPx: Int) -> Data? {
        #if canImport(ImageIO)
        guard let source = CGImageSourceCreateWithData(rawBytes as CFData, nil) else { return nil }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimensionPx
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        let mutableData = NSMutableData()
        #if canImport(UniformTypeIdentifiers)
        let jpegType = UTType.jpeg.identifier as CFString
        #else
        let jpegType = "public.jpeg" as CFString
        #endif
        guard let dest = CGImageDestinationCreateWithData(mutableData, jpegType, 1, nil) else {
            return nil
        }
        let destOpts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.86]
        CGImageDestinationAddImage(dest, cgImage, destOpts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
        #else
        return rawBytes
        #endif
    }

    private func computeCoverContentKey(_ data: Data) -> String {
        let len = data.count
        var sample = Data()
        if len <= 1024 {
            sample = data
        } else {
            sample.append(data.prefix(256))
            let midStart = max(0, len / 2 - 128)
            sample.append(data[midStart ..< min(len, midStart + 256)])
            sample.append(data.suffix(256))
        }
        let digest = SHA256.hash(data: sample)
        let hex = digest.prefix(6).map { String(format: "%02x", $0) }.joined()
        return "cov_\(len)_\(hex)"
    }

    private func gcOrphanCovers() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: coverDirectoryURL, includingPropertiesForKeys: nil) else {
            return
        }
        let referenced = Set(tracks.compactMap { $0.coverFilePath.isEmpty ? nil : $0.coverFilePath })
        for fileURL in files where !referenced.contains(fileURL.path) {
            try? fm.removeItem(at: fileURL)
        }
    }

    // MARK: - Security-Scoped Bookmarks & File Access Helpers

    private func createBookmarkBase64(for url: URL) throws -> String {
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkCreationOptions = []
        #endif
        let data = try url.bookmarkData(
            options: options,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        return data.base64EncodedString()
    }

    private func resolveAuthorizedURL(
        treeUri: String,
        bookmarkBase64: String
    ) -> (url: URL, refreshedBookmarkBase64: String?)? {
        if let bookmarkData = Data(base64Encoded: bookmarkBase64), !bookmarkData.isEmpty {
            var isStale = false
            #if os(macOS)
            let resolveOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
            #else
            let resolveOptions: URL.BookmarkResolutionOptions = []
            #endif
            if let resolved = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: resolveOptions,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                let refreshed: String? = isStale ? (try? createBookmarkBase64(for: resolved)) : nil
                return (resolved, refreshed)
            }
        }
        if let url = URL(string: treeUri), url.isFileURL {
            return (url, nil)
        }
        let pathURL = URL(fileURLWithPath: treeUri)
        return FileManager.default.fileExists(atPath: pathURL.path) ? (pathURL, nil) : nil
    }

    // MARK: - Lyric Loading Helpers

    private func buildExternalLyricMatchKeys(for track: LocalAudioTrack) -> [String] {
        var keys: [String] = []
        let candidates = [
            track.fileName,
            "\(track.artist) - \(track.title)",
            "\(track.title) - \(track.artist)",
            track.title
        ]
        var seen = Set<String>()
        for raw in candidates {
            let k = Self.normalizeMatchKey(raw)
            if !k.isEmpty && seen.insert(k).inserted {
                keys.append(k)
            }
        }
        return keys
    }

    private func loadLyricFromUriString(_ uriString: String, associatedFolderId: String) -> LyricData? {
        let folderScopeURL: URL?
        if let folder = folders.first(where: { $0.id == associatedFolderId }),
           !folder.isSharedDocumentsRoot,
           let (resolved, _) = resolveAuthorizedURL(
               treeUri: folder.treeUri,
               bookmarkBase64: folder.securityScopedBookmarkBase64
           ) {
            folderScopeURL = resolved
        } else {
            folderScopeURL = nil
        }

        let accessed = folderScopeURL?.startAccessingSecurityScopedResource() ?? false
        defer {
            if accessed { folderScopeURL?.stopAccessingSecurityScopedResource() }
        }
        return readAndParseLyricFile(uriString: uriString)
    }

    private func loadLyricFromExternalLyricFolders(uriString: String) -> LyricData? {
        var scopedURLs: [URL] = []
        for lf in lyricFolders {
            if let (url, _) = resolveAuthorizedURL(treeUri: lf.treeUri, bookmarkBase64: lf.securityScopedBookmarkBase64) {
                if url.startAccessingSecurityScopedResource() {
                    scopedURLs.append(url)
                }
            }
        }
        defer {
            for u in scopedURLs { u.stopAccessingSecurityScopedResource() }
        }
        return readAndParseLyricFile(uriString: uriString)
    }

    private func readAndParseLyricFile(uriString: String) -> LyricData? {
        let fileURL: URL
        if let parsed = URL(string: uriString), parsed.isFileURL {
            fileURL = parsed
        } else {
            fileURL = URL(fileURLWithPath: uriString)
        }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Self.maxLyricFileBytes), !data.isEmpty else {
            return nil
        }

        let isKrcFile = fileURL.pathExtension.lowercased() == "krc"
            || (data.count >= 4 && data[0] == 0x6B && data[1] == 0x72 && data[2] == 0x63 && data[3] == 0x31)
        if isKrcFile, let decoded = krcLyricDecoder?(data), !decoded.isEmpty {
            return decoded
        }

        guard let text = LocalAudioMetadataParser.decodeSmartText([UInt8](data)) else { return nil }
        let parsed = Self.parseLrcText(text)
        return parsed.isEmpty ? nil : parsed
    }

    private func findSiblingSidecarLyric(forAudioURL audioURL: URL) -> String {
        let dir = audioURL.deletingLastPathComponent()
        let stem = audioURL.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        for ext in ["krc", "lrc", "txt"] {
            let candidate = dir.appendingPathComponent("\(stem).\(ext)")
            if fm.fileExists(atPath: candidate.path) {
                return candidate.standardizedFileURL.absoluteString
            }
        }
        return ""
    }

    private static func extractLrcTimestamps(from line: String) -> (timestamps: [Int64], text: String) {
        var timestamps: [Int64] = []
        var idx = line.startIndex
        while idx < line.endIndex && line[idx] == "[" {
            guard let closeIdx = line[idx...].firstIndex(of: "]") else { break }
            let inside = String(line[line.index(after: idx) ..< closeIdx])
            if let ms = parseLrcTimestampMs(inside) {
                timestamps.append(ms)
                idx = line.index(after: closeIdx)
            } else {
                break
            }
        }
        return (timestamps, String(line[idx...]))
    }

    private static func parseLrcTimestampMs(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let colonParts = trimmed.split(separator: ":", maxSplits: 1)
        guard colonParts.count == 2, let mins = Int64(colonParts[0]), mins >= 0 else { return nil }
        let secPart = String(colonParts[1])
        let dotParts = secPart.split(whereSeparator: { $0 == "." || $0 == ":" })
        guard let secs = Int64(dotParts[0]), secs >= 0 else { return nil }
        var millis: Int64 = 0
        if dotParts.count >= 2 {
            let frac = String(dotParts[1].prefix(3))
            if let val = Int64(frac) {
                switch frac.count {
                case 1: millis = val * 100
                case 2: millis = val * 10
                default: millis = val
                }
            }
        }
        return mins * 60_000 + secs * 1_000 + millis
    }

    private static func isLrcMetadataTag(_ line: String) -> Bool {
        guard line.hasPrefix("["), line.hasSuffix("]") else { return false }
        let lower = line.lowercased()
        let tags = ["[ti:", "[ar:", "[al:", "[by:", "[offset:", "[id:", "[hash:", "[sign:", "[qq:", "[total:"]
        return tags.contains { lower.hasPrefix($0) }
    }

    // MARK: - Persistence & Helpers

    private func consumeNextOrder() -> Int64 {
        let current = nextAddedOrder
        nextAddedOrder += 1
        return current
    }

    private struct LoadedIndexState {
        let folders: [LocalMusicFolder]
        let lyricFolders: [LocalLyricFolder]
        let tracks: [LocalAudioTrack]
        let tracksById: [String: LocalAudioTrack]
        let externalLyricIndex: [String: String]
        let nextAddedOrder: Int64
    }

    private static func remapSandboxFileUriIfNeeded(_ rawUri: String, currentDocumentsURL: URL) -> String {
        let trimmed = rawUri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let parsed = URL(string: trimmed), parsed.isFileURL else {
            return trimmed
        }
        if FileManager.default.fileExists(atPath: parsed.path) {
            return parsed.standardizedFileURL.absoluteString
        }
        let normalizedPath = parsed.path.replacingOccurrences(of: "\\", with: "/")
        if let range = normalizedPath.range(of: "/Documents/") {
            let relativeSubpath = String(normalizedPath[range.upperBound...])
            if !relativeSubpath.isEmpty {
                let candidate = currentDocumentsURL.appendingPathComponent(relativeSubpath).standardizedFileURL
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate.absoluteString
                }
            }
        }
        return trimmed
    }

    private static func remapSandboxCoverPathIfNeeded(_ rawPath: String, currentCoverDirectoryURL: URL) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if FileManager.default.fileExists(atPath: trimmed) {
            return trimmed
        }
        let fileName = URL(fileURLWithPath: trimmed).lastPathComponent
        guard !fileName.isEmpty else { return trimmed }
        let candidate = currentCoverDirectoryURL.appendingPathComponent(fileName).standardizedFileURL
        if FileManager.default.fileExists(atPath: candidate.path) {
            return candidate.path
        }
        return trimmed
    }

    private func stableTrackId(for fileURL: URL, fallbackUri: String) -> String {
        let stdFile = fileURL.standardizedFileURL.path
        let stdDocs = sharedDocumentsURL.standardizedFileURL.path
        let docsPrefix = stdDocs.hasSuffix("/") ? stdDocs : stdDocs + "/"
        if stdFile.hasPrefix(docsPrefix) {
            let rel = String(stdFile.dropFirst(docsPrefix.count))
            let legacyId = shortSha1Hex(fallbackUri)
            if tracksById[legacyId] != nil {
                return legacyId
            }
            return shortSha1Hex("breeze-docs://\(rel)")
        }
        return shortSha1Hex(fallbackUri)
    }

    private static func loadPersistedIndex(
        from store: AtomicFileStore,
        currentDocumentsURL: URL,
        currentCoverDirectoryURL: URL
    ) -> LoadedIndexState? {
        guard let payload = store.readCodable(
            PersistedIndexPayload.self,
            fromRelativePath: Self.indexRelativePath
        ) else {
            return nil
        }
        let migratedFolders = payload.folders.map { raw -> LocalMusicFolder in
            var f = raw.sanitized()
            if f.isSharedDocumentsRoot || f.id == Self.sharedDocumentsFolderId {
                f.treeUri = currentDocumentsURL.standardizedFileURL.absoluteString
            }
            return f
        }
        let safeTracks = payload.tracks.map { raw -> LocalAudioTrack in
            var t = raw.sanitized()
            t.uri = remapSandboxFileUriIfNeeded(t.uri, currentDocumentsURL: currentDocumentsURL)
            t.sidecarLyricUri = remapSandboxFileUriIfNeeded(t.sidecarLyricUri, currentDocumentsURL: currentDocumentsURL)
            t.manualLyricUri = remapSandboxFileUriIfNeeded(t.manualLyricUri, currentDocumentsURL: currentDocumentsURL)
            t.coverFilePath = remapSandboxCoverPathIfNeeded(t.coverFilePath, currentCoverDirectoryURL: currentCoverDirectoryURL)
            if t.artists.isEmpty {
                t.artists = LocalMusicQueryEngine.splitArtistNames(t.artist)
            }
            return t
        }
        let maxOrder = safeTracks.map(\.addedOrder).max() ?? 0
        var uniqueById: [String: LocalAudioTrack] = [:]
        for t in safeTracks {
            uniqueById[t.id] = t
        }
        return LoadedIndexState(
            folders: migratedFolders,
            lyricFolders: payload.lyricFolders.map { $0.sanitized() },
            tracks: safeTracks,
            tracksById: uniqueById,
            externalLyricIndex: payload.externalLyricIndex,
            nextAddedOrder: max(payload.nextAddedOrder, maxOrder + 1)
        )
    }

    private func recomputeAndPersist() {
        tracksById = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let byFolder = Dictionary(grouping: tracks, by: \.folderId)
        folders = folders.map { folder in
            var copy = folder
            let list = byFolder[folder.id] ?? []
            copy.trackCount = list.count
            copy.hiResCount = list.filter(\.isHiRes).count
            copy.losslessCount = list.filter { !$0.isHiRes && $0.isLossless }.count
            copy.totalBytes = list.reduce(0) { $0 + max(0, $1.fileSizeBytes) }
            return copy
        }

        let payload = PersistedIndexPayload(
            version: 1,
            folders: folders,
            lyricFolders: lyricFolders,
            tracks: tracks,
            externalLyricIndex: externalLyricIndex,
            nextAddedOrder: nextAddedOrder
        )
        try? store.writeCodable(payload, toRelativePath: Self.indexRelativePath)
        onSnapshotChanged?(currentSnapshot())
    }

    private func updateScanProgress(_ progress: LocalScanProgress) {
        scanProgress = progress
        onScanProgressChanged?(progress)
    }

    private func shortSha1Hex(_ input: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        return digest.prefix(10).map { String(format: "%02x", $0) }.joined()
    }
}
