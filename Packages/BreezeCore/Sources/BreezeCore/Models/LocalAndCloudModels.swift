import Foundation

// MARK: - Local Music Models

public enum LocalCloudDefaultTab: String, Codable, Hashable, CaseIterable, Sendable {
    case local = "local"
    case cloud = "cloud"

    public var key: String { rawValue }

    public var label: String {
        switch self {
        case .local: return "本地音乐"
        case .cloud: return "音乐云盘"
        }
    }

    public static func fromKey(_ raw: String?) -> LocalCloudDefaultTab {
        raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "cloud" ? .cloud : .local
    }
}

public enum LocalAudioQualityTier: String, Codable, Hashable, CaseIterable, Sendable {
    case hiRes = "HI_RES"
    case lossless = "LOSSLESS"
    case lossy = "LOSSY"

    public var label: String {
        switch self {
        case .hiRes: return "Hi-Res"
        case .lossless: return "无损"
        case .lossy: return "有损"
        }
    }
}

public enum LocalPrimaryTab: String, Codable, Hashable, CaseIterable, Sendable {
    case allSongs = "all"
    case folders = "folders"
    case artists = "artists"
    case albums = "albums"

    public var key: String { rawValue }

    public var label: String {
        switch self {
        case .allSongs: return "全部歌曲"
        case .folders: return "文件夹"
        case .artists: return "歌手"
        case .albums: return "专辑"
        }
    }
}

public enum LocalQualityFilter: String, Codable, Hashable, CaseIterable, Sendable {
    case all = "all"
    case hiRes = "hi_res"
    case flacWav = "flac_wav"
    case mp3Aac = "mp3_aac"

    public var key: String { rawValue }

    public var label: String {
        switch self {
        case .all: return "全部格式"
        case .hiRes: return "Hi-Res"
        case .flacWav: return "FLAC/WAV"
        case .mp3Aac: return "MP3/AAC"
        }
    }

    public var shortHint: String {
        switch self {
        case .all: return "展示全部本地曲目"
        case .hiRes: return "≥24bit 或 >48kHz 高解析无损"
        case .flacWav: return "全部 FLAC 与 WAV 无损（含 Hi-Res 级）"
        case .mp3Aac: return "MP3、AAC 及 M4A(AAC) 有损格式"
        }
    }
}

public enum LocalSortOption: String, Codable, Hashable, CaseIterable, Sendable {
    case defaultOrder = "default"
    case title = "title"
    case artist = "artist"
    case fileSize = "file_size"
    case duration = "duration"

    public var key: String { rawValue }

    public var label: String {
        switch self {
        case .defaultOrder: return "默认"
        case .title: return "歌名"
        case .artist: return "歌手"
        case .fileSize: return "体积"
        case .duration: return "时长"
        }
    }

    public var shortHint: String {
        switch self {
        case .defaultOrder: return "按导入与文件夹扫描顺序"
        case .title: return "按歌曲名称自然顺序 A-Z"
        case .artist: return "按歌手名称自然顺序 A-Z"
        case .fileSize: return "按文件体积从大到小"
        case .duration: return "按曲目时长从长到短"
        }
    }
}

/// Authorized local music directory supporting both Files.app shared Documents and iOS Security-Scoped Bookmarks.
public struct LocalMusicFolder: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var treeUri: String
    public var securityScopedBookmarkBase64: String
    public var isSharedDocumentsRoot: Bool
    public var displayName: String
    public var relativePathLabel: String
    public var addedAtMs: Int64
    public var lastScanAtMs: Int64
    public var trackCount: Int
    public var hiResCount: Int
    public var losslessCount: Int
    public var totalBytes: Int64

    public init(
        id: String,
        treeUri: String,
        securityScopedBookmarkBase64: String = "",
        isSharedDocumentsRoot: Bool = false,
        displayName: String,
        relativePathLabel: String = "",
        addedAtMs: Int64 = 0,
        lastScanAtMs: Int64 = 0,
        trackCount: Int = 0,
        hiResCount: Int = 0,
        losslessCount: Int = 0,
        totalBytes: Int64 = 0
    ) {
        self.id = id
        self.treeUri = treeUri
        self.securityScopedBookmarkBase64 = securityScopedBookmarkBase64
        self.isSharedDocumentsRoot = isSharedDocumentsRoot
        self.displayName = displayName
        self.relativePathLabel = relativePathLabel
        self.addedAtMs = addedAtMs
        self.lastScanAtMs = lastScanAtMs
        self.trackCount = trackCount
        self.hiResCount = hiResCount
        self.losslessCount = losslessCount
        self.totalBytes = totalBytes
    }

    public var bookmarkData: Data? {
        guard !securityScopedBookmarkBase64.isEmpty else { return nil }
        return Data(base64Encoded: securityScopedBookmarkBase64)
    }

    public func sanitized() -> LocalMusicFolder {
        LocalMusicFolder(
            id: id,
            treeUri: treeUri,
            securityScopedBookmarkBase64: securityScopedBookmarkBase64,
            isSharedDocumentsRoot: isSharedDocumentsRoot,
            displayName: displayName,
            relativePathLabel: relativePathLabel,
            addedAtMs: max(0, addedAtMs),
            lastScanAtMs: max(0, lastScanAtMs),
            trackCount: max(0, trackCount),
            hiResCount: max(0, hiResCount),
            losslessCount: max(0, losslessCount),
            totalBytes: max(0, totalBytes)
        )
    }
}

public struct LocalLyricFolder: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var treeUri: String
    public var securityScopedBookmarkBase64: String
    public var displayName: String
    public var relativePathLabel: String
    public var lyricFileCount: Int
    public var addedAtMs: Int64

    public init(
        id: String,
        treeUri: String,
        securityScopedBookmarkBase64: String = "",
        displayName: String,
        relativePathLabel: String = "",
        lyricFileCount: Int = 0,
        addedAtMs: Int64 = 0
    ) {
        self.id = id
        self.treeUri = treeUri
        self.securityScopedBookmarkBase64 = securityScopedBookmarkBase64
        self.displayName = displayName
        self.relativePathLabel = relativePathLabel
        self.lyricFileCount = lyricFileCount
        self.addedAtMs = addedAtMs
    }

    public var bookmarkData: Data? {
        guard !securityScopedBookmarkBase64.isEmpty else { return nil }
        return Data(base64Encoded: securityScopedBookmarkBase64)
    }

    public func sanitized() -> LocalLyricFolder {
        LocalLyricFolder(
            id: id,
            treeUri: treeUri,
            securityScopedBookmarkBase64: securityScopedBookmarkBase64,
            displayName: displayName,
            relativePathLabel: relativePathLabel,
            lyricFileCount: max(0, lyricFileCount),
            addedAtMs: max(0, addedAtMs)
        )
    }
}

public struct LocalAudioTrack: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var uri: String
    public var fileName: String
    public var folderId: String
    public var folderName: String
    public var title: String
    public var artist: String
    public var artists: [String]
    public var album: String
    public var year: String
    public var format: String
    public var qualityTier: LocalAudioQualityTier
    public var sampleRateHz: Int
    public var bitDepth: Int
    public var bitrateKbps: Int
    public var durationMs: Int64
    public var fileSizeBytes: Int64
    public var lastModifiedMs: Int64
    public var addedOrder: Int64
    public var coverFilePath: String
    public var embeddedLyric: String
    public var sidecarLyricUri: String
    public var manualLyricUri: String
    public var replayGainDb: Double?

    public init(
        id: String,
        uri: String,
        fileName: String,
        folderId: String,
        folderName: String,
        title: String,
        artist: String,
        artists: [String] = [],
        album: String = "",
        year: String = "",
        format: String = "MP3",
        qualityTier: LocalAudioQualityTier = .lossy,
        sampleRateHz: Int = 0,
        bitDepth: Int = 0,
        bitrateKbps: Int = 0,
        durationMs: Int64 = 0,
        fileSizeBytes: Int64 = 0,
        lastModifiedMs: Int64 = 0,
        addedOrder: Int64 = 0,
        coverFilePath: String = "",
        embeddedLyric: String = "",
        sidecarLyricUri: String = "",
        manualLyricUri: String = "",
        replayGainDb: Double? = nil
    ) {
        self.id = id
        self.uri = uri
        self.fileName = fileName
        self.folderId = folderId
        self.folderName = folderName
        self.title = title
        self.artist = artist
        self.artists = artists
        self.album = album
        self.year = year
        self.format = format
        self.qualityTier = qualityTier
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
        self.bitrateKbps = bitrateKbps
        self.durationMs = durationMs
        self.fileSizeBytes = fileSizeBytes
        self.lastModifiedMs = lastModifiedMs
        self.addedOrder = addedOrder
        self.coverFilePath = coverFilePath
        self.embeddedLyric = embeddedLyric
        self.sidecarLyricUri = sidecarLyricUri
        self.manualLyricUri = manualLyricUri
        self.replayGainDb = replayGainDb
    }

    public var isHiRes: Bool { qualityTier == .hiRes }
    public var isLossless: Bool { qualityTier == .hiRes || qualityTier == .lossless }

    public var effectiveLyricUri: String {
        let manual = manualLyricUri.trimmingCharacters(in: .whitespacesAndNewlines)
        return manual.isEmpty ? sidecarLyricUri : manual
    }

    public var hasLocalLyric: Bool {
        !manualLyricUri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !sidecarLyricUri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !embeddedLyric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var coverModelUrl: String {
        let path = coverFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return "" }
        if path.hasPrefix("file://") || path.hasPrefix("http://") || path.hasPrefix("https://") {
            return path
        }
        return "file://\(path)"
    }

    public var technicalSpecLabel: String {
        var parts: [String] = []
        if sampleRateHz > 0 { parts.append(LocalMusicQueryEngine.formatSampleRate(sampleRateHz)) }
        if bitDepth > 0 { parts.append("\(bitDepth)bit") }
        if parts.isEmpty && bitrateKbps > 0 { parts.append("\(bitrateKbps)kbps") }
        return parts.joined(separator: " / ")
    }

    public var playerQualityCapsuleLabel: String {
        let fmt = format.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let effectiveFmt = fmt.isEmpty ? "LOCAL" : fmt
        let sr = sampleRateHz > 0 ? LocalMusicQueryEngine.formatSampleRateShort(sampleRateHz) : ""
        switch qualityTier {
        case .hiRes:
            if !sr.isEmpty && bitDepth > 0 { return "Hi-Res \(sr)/\(bitDepth)bit" }
            if !sr.isEmpty { return "Hi-Res \(sr)" }
            if bitDepth > 0 { return "Hi-Res \(bitDepth)bit" }
            return "Hi-Res \(effectiveFmt)"
        case .lossless:
            if bitrateKbps > 0 { return "\(effectiveFmt) \(bitrateKbps)k" }
            if !sr.isEmpty && bitDepth > 0 { return "\(effectiveFmt) \(sr)/\(bitDepth)bit" }
            return "\(effectiveFmt) 无损"
        case .lossy:
            return bitrateKbps > 0 ? "\(effectiveFmt) \(bitrateKbps)k" : effectiveFmt
        }
    }

    public func toSong() -> Song {
        let nativeQuality: AudioQuality
        switch qualityTier {
        case .hiRes: nativeQuality = .hiRes
        case .lossless: nativeQuality = .lossless
        case .lossy: nativeQuality = bitrateKbps >= 256 ? .high : .standard
        }
        let cleanId = id.hasPrefix("local_") ? id : "local_\(id)"
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? stripKnownAudioFileExtension(fileName)
            : title
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知歌手" : artist
        return Song(
            id: cleanId,
            hash: cleanId,
            title: cleanTitle,
            artist: cleanArtist,
            album: album,
            coverUrl: coverModelUrl,
            durationMs: durationMs,
            isVip: false,
            isFreePrivilege: true,
            isLossless: isLossless,
            playUrl: uri,
            quality: nativeQuality.apiValue,
            isHiRes: isHiRes,
            availableQualities: [nativeQuality],
            actualPlayQuality: nativeQuality,
            bitrateKbps: bitrateKbps,
            fileSizeByte: fileSizeBytes,
            replayGainDb: replayGainDb,
            publishDate: year,
            addTimeSec: lastModifiedMs / 1000,
            localUri: uri,
            localTrackId: id,
            localFolderId: folderId,
            localFolderName: folderName,
            localFormat: format.uppercased(),
            sampleRateHz: sampleRateHz,
            bitDepth: bitDepth,
            localLyricUri: effectiveLyricUri
        )
    }

    public func sanitized() -> LocalAudioTrack {
        let cleanReplayGain: Double? = replayGainDb.flatMap { val in
            val.isFinite ? min(max(val, -24.0), 18.0) : nil
        }
        return LocalAudioTrack(
            id: id,
            uri: uri,
            fileName: fileName,
            folderId: folderId,
            folderName: folderName,
            title: title,
            artist: artist,
            artists: artists,
            album: album,
            year: year,
            format: format.isEmpty ? "MP3" : format,
            qualityTier: qualityTier,
            sampleRateHz: max(0, sampleRateHz),
            bitDepth: max(0, bitDepth),
            bitrateKbps: max(0, bitrateKbps),
            durationMs: max(0, durationMs),
            fileSizeBytes: max(0, fileSizeBytes),
            lastModifiedMs: max(0, lastModifiedMs),
            addedOrder: max(0, addedOrder),
            coverFilePath: coverFilePath,
            embeddedLyric: embeddedLyric,
            sidecarLyricUri: sidecarLyricUri,
            manualLyricUri: manualLyricUri,
            replayGainDb: cleanReplayGain
        )
    }
}

public struct LocalLibrarySummary: Codable, Hashable, Sendable {
    public var totalCount: Int
    public var hiResCount: Int
    public var losslessCount: Int
    public var lossyCount: Int
    public var totalBytes: Int64
    public var folderCount: Int
    public var lyricFolderCount: Int

    public init(
        totalCount: Int = 0,
        hiResCount: Int = 0,
        losslessCount: Int = 0,
        lossyCount: Int = 0,
        totalBytes: Int64 = 0,
        folderCount: Int = 0,
        lyricFolderCount: Int = 0
    ) {
        self.totalCount = totalCount
        self.hiResCount = hiResCount
        self.losslessCount = losslessCount
        self.lossyCount = lossyCount
        self.totalBytes = totalBytes
        self.folderCount = folderCount
        self.lyricFolderCount = lyricFolderCount
    }
}

public struct LocalScanProgress: Codable, Hashable, Sendable {
    public var isScanning: Bool
    public var currentFolderName: String
    public var scannedFiles: Int
    public var importedTracks: Int
    public var message: String

    public init(
        isScanning: Bool = false,
        currentFolderName: String = "",
        scannedFiles: Int = 0,
        importedTracks: Int = 0,
        message: String = ""
    ) {
        self.isScanning = isScanning
        self.currentFolderName = currentFolderName
        self.scannedFiles = scannedFiles
        self.importedTracks = importedTracks
        self.message = message
    }
}

public struct LocalArtistGroup: Codable, Hashable, Identifiable, Sendable {
    public var name: String
    public var normalizedKey: String
    public var tracks: [LocalAudioTrack]
    public var coverModelUrl: String
    public var hiResCount: Int
    public var losslessCount: Int

    public var id: String { normalizedKey }

    public init(
        name: String,
        normalizedKey: String,
        tracks: [LocalAudioTrack],
        coverModelUrl: String,
        hiResCount: Int,
        losslessCount: Int
    ) {
        self.name = name
        self.normalizedKey = normalizedKey
        self.tracks = tracks
        self.coverModelUrl = coverModelUrl
        self.hiResCount = hiResCount
        self.losslessCount = losslessCount
    }
}

public struct LocalAlbumGroup: Codable, Hashable, Identifiable, Sendable {
    public var name: String
    public var artistSummary: String
    public var normalizedKey: String
    public var tracks: [LocalAudioTrack]
    public var coverModelUrl: String
    public var hiResCount: Int
    public var losslessCount: Int

    public var id: String { normalizedKey }

    public init(
        name: String,
        artistSummary: String,
        normalizedKey: String,
        tracks: [LocalAudioTrack],
        coverModelUrl: String,
        hiResCount: Int,
        losslessCount: Int
    ) {
        self.name = name
        self.artistSummary = artistSummary
        self.normalizedKey = normalizedKey
        self.tracks = tracks
        self.coverModelUrl = coverModelUrl
        self.hiResCount = hiResCount
        self.losslessCount = losslessCount
    }
}

public enum LocalMusicQueryEngine: Sendable {
    private static let protectedBandNames: [String] = [
        "AC/DC", "Simon & Garfunkel", "Brooks & Dunn", "Earth, Wind & Fire",
        "Florence + The Machine", "Hall & Oates", "Daryl Hall & John Oates",
        "Above & Beyond", "Crosby, Stills & Nash", "Crosby, Stills, Nash & Young",
        "Tom Petty & The Heartbreakers", "Bob Marley & The Wailers", "Mumford & Sons",
        "Tegan and Sara", "Belle and Sebastian", "Of Monsters and Men",
        "Guns N' Roses", "Echo & The Bunnymen", "Kool & The Gang",
        "Ike & Tina Turner", "Nick Cave & The Bad Seeds", "Huey Lewis & The News",
        "Tears for Fears", "B.B. King", "S.H.E", "F.I.R.", "TFBOYS", "YOASOBI",
        "m-flo", "B'z", "A/B", "P!nk", "ATB", "R&B"
    ].sorted { $0.count > $1.count }

    private static let chinaLocale = Locale(identifier: "zh_CN")

    public static func normalizeArtistKey(_ name: String) -> String {
        collapseWhitespaceLower(name)
    }

    public static func normalizeAlbumKey(_ name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "未知专辑" : collapseWhitespaceLower(clean)
    }

    /// Splits collaborative artist credits while protecting well-known bands containing `/` or `&`.
    public static func splitArtistNames(_ rawArtist: String) -> [String] {
        let trimmed = rawArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ["未知歌手"] }

        if let exact = protectedBandNames.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return [exact]
        }

        var working = trimmed
        var placeholders: [(token: String, original: String)] = []
        for (idx, band) in protectedBandNames.enumerated() {
            if let range = working.range(of: band, options: .caseInsensitive) {
                let token = "__BREEZE_BAND_\(idx)__"
                working.replaceSubrange(range, with: token)
                placeholders.append((token, band))
            }
        }

        let normalizedFeat = working
            .replacingOccurrences(of: "(feat.", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: "（feat.", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: "[feat.", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: "(ft.", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " featuring ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " feat. ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " feat ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " ft. ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " ft ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " with ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " vs. ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " vs ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " × ", with: "/")
            .replacingOccurrences(of: " x ", with: "/", options: .caseInsensitive)

        let sepSet = CharacterSet(charactersIn: "、；;/&，,＆\\|")
        let edgeTrimSet = CharacterSet(charactersIn: " \t-_·()（）[]【】")
        let rawParts = normalizedFeat.components(separatedBy: sepSet)

        var result: [String] = []
        var seen = Set<String>()
        for part in rawParts {
            var restored = part.trimmingCharacters(in: edgeTrimSet)
            for item in placeholders {
                restored = restored.replacingOccurrences(of: item.token, with: item.original)
            }
            restored = restored.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !restored.isEmpty else { continue }
            let key = normalizeArtistKey(restored)
            if !key.isEmpty && seen.insert(key).inserted {
                result.append(restored)
            }
        }
        return result.isEmpty ? [trimmed] : result
    }

    public static func matchesQualityFilter(_ track: LocalAudioTrack, filter: LocalQualityFilter) -> Bool {
        switch filter {
        case .all:
            return true
        case .hiRes:
            return track.qualityTier == .hiRes
        case .flacWav:
            let fmt = track.format.uppercased()
            return fmt == "FLAC" || fmt == "WAV"
        case .mp3Aac:
            let fmt = track.format.uppercased()
            return fmt == "MP3" || fmt == "AAC" || (fmt == "M4A" && track.qualityTier == .lossy)
        }
    }

    public static func sortTracks(_ tracks: [LocalAudioTrack], by sortOption: LocalSortOption) -> [LocalAudioTrack] {
        guard tracks.count > 1 else { return tracks }
        switch sortOption {
        case .defaultOrder:
            return tracks.sorted { $0.addedOrder < $1.addedOrder }
        case .title:
            return tracks.sorted { lhs, rhs in
                let cmp = lhs.title.compare(rhs.title, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.addedOrder < rhs.addedOrder
            }
        case .artist:
            return tracks.sorted { lhs, rhs in
                let a1 = lhs.artists.first.flatMap { $0.isEmpty ? nil : $0 } ?? lhs.artist
                let a2 = rhs.artists.first.flatMap { $0.isEmpty ? nil : $0 } ?? rhs.artist
                let cmp = a1.compare(a2, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.title.compare(rhs.title, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale) == .orderedAscending
            }
        case .fileSize:
            return tracks.sorted { lhs, rhs in
                if lhs.fileSizeBytes != rhs.fileSizeBytes { return lhs.fileSizeBytes > rhs.fileSizeBytes }
                return lhs.title.compare(rhs.title, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale) == .orderedAscending
            }
        case .duration:
            return tracks.sorted { lhs, rhs in
                if lhs.durationMs != rhs.durationMs { return lhs.durationMs > rhs.durationMs }
                return lhs.title.compare(rhs.title, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale) == .orderedAscending
            }
        }
    }

    public static func countByQualityFilter(_ tracks: [LocalAudioTrack], filter: LocalQualityFilter) -> Int {
        tracks.reduce(0) { $0 + (matchesQualityFilter($1, filter: filter) ? 1 : 0) }
    }

    public static func filterAndSortTracks(
        _ tracks: [LocalAudioTrack],
        folderId: String? = nil,
        qualityFilter: LocalQualityFilter = .all,
        sortOption: LocalSortOption = .defaultOrder,
        searchQuery: String = ""
    ) -> [LocalAudioTrack] {
        let trimmedFolder = folderId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasFolder = !trimmedFolder.isEmpty
        let hasQuality = qualityFilter != .all
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSearch = !q.isEmpty

        let filtered: [LocalAudioTrack]
        if !hasFolder && !hasQuality && !hasSearch {
            filtered = tracks
        } else {
            filtered = tracks.filter { track in
                if hasFolder && track.folderId != trimmedFolder { return false }
                if hasQuality && !matchesQualityFilter(track, filter: qualityFilter) { return false }
                if hasSearch {
                    let matched = track.title.localizedCaseInsensitiveContains(q)
                        || track.artist.localizedCaseInsensitiveContains(q)
                        || track.artists.contains(where: { $0.localizedCaseInsensitiveContains(q) })
                        || track.album.localizedCaseInsensitiveContains(q)
                        || track.fileName.localizedCaseInsensitiveContains(q)
                        || track.folderName.localizedCaseInsensitiveContains(q)
                    if !matched { return false }
                }
                return true
            }
        }
        return sortTracks(filtered, by: sortOption)
    }

    public static func groupByArtists(
        _ tracks: [LocalAudioTrack],
        qualityFilter: LocalQualityFilter = .all,
        sortOption: LocalSortOption = .defaultOrder,
        searchQuery: String = ""
    ) -> [LocalArtistGroup] {
        let filteredTracks = filterAndSortTracks(tracks, qualityFilter: qualityFilter, sortOption: sortOption)
        guard !filteredTracks.isEmpty else { return [] }

        struct Bucket {
            var key: String
            var tracks: [LocalAudioTrack] = []
            var displayFreq: [String: Int] = [:]
            var cover: String = ""
            var hiResCount: Int = 0
            var losslessCount: Int = 0
            var totalBytes: Int64 = 0
            var totalDurationMs: Int64 = 0
        }

        var bucketOrder: [String] = []
        var buckets: [String: Bucket] = [:]

        for track in filteredTracks {
            let resolvedArtists = track.artists.isEmpty ? splitArtistNames(track.artist) : track.artists
            var addedInTrack = Set<String>()
            for artistName in resolvedArtists {
                let key = normalizeArtistKey(artistName)
                guard !key.isEmpty, addedInTrack.insert(key).inserted else { continue }
                if buckets[key] == nil {
                    bucketOrder.append(key)
                    buckets[key] = Bucket(key: key)
                }
                var b = buckets[key]!
                b.tracks.append(track)
                b.displayFreq[artistName, default: 0] += 1
                if b.cover.isEmpty && !track.coverModelUrl.isEmpty {
                    b.cover = track.coverModelUrl
                }
                switch track.qualityTier {
                case .hiRes: b.hiResCount += 1
                case .lossless: b.losslessCount += 1
                case .lossy: break
                }
                b.totalBytes += max(0, track.fileSizeBytes)
                b.totalDurationMs += max(0, track.durationMs)
                buckets[key] = b
            }
        }

        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var entries: [(group: LocalArtistGroup, totalBytes: Int64, totalDurationMs: Int64)] = []
        for key in bucketOrder {
            guard let b = buckets[key], let firstTrack = b.tracks.first else { continue }
            let bestName = b.displayFreq.max(by: { $0.value < $1.value })?.key ?? firstTrack.artist
            if !q.isEmpty
                && !bestName.localizedCaseInsensitiveContains(q)
                && !b.tracks.contains(where: { $0.title.localizedCaseInsensitiveContains(q) }) {
                continue
            }
            let group = LocalArtistGroup(
                name: bestName,
                normalizedKey: b.key,
                tracks: b.tracks,
                coverModelUrl: b.cover,
                hiResCount: b.hiResCount,
                losslessCount: b.losslessCount
            )
            entries.append((group, b.totalBytes, b.totalDurationMs))
        }

        switch sortOption {
        case .artist, .title:
            entries.sort { $0.group.name.compare($1.group.name, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale) == .orderedAscending }
        case .fileSize:
            entries.sort { $0.totalBytes > $1.totalBytes }
        case .duration:
            entries.sort { $0.totalDurationMs > $1.totalDurationMs }
        case .defaultOrder:
            entries.sort { lhs, rhs in
                if lhs.group.tracks.count != rhs.group.tracks.count {
                    return lhs.group.tracks.count > rhs.group.tracks.count
                }
                return lhs.group.name.compare(rhs.group.name, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale) == .orderedAscending
            }
        }
        return entries.map(\.group)
    }

    public static func groupByAlbums(
        _ tracks: [LocalAudioTrack],
        qualityFilter: LocalQualityFilter = .all,
        sortOption: LocalSortOption = .defaultOrder,
        searchQuery: String = ""
    ) -> [LocalAlbumGroup] {
        let filteredTracks = filterAndSortTracks(tracks, qualityFilter: qualityFilter, sortOption: sortOption)
        guard !filteredTracks.isEmpty else { return [] }

        struct Bucket {
            var key: String
            var displayName: String
            var tracks: [LocalAudioTrack] = []
            var distinctArtists: [String] = []
            var artistSeen: Set<String> = []
            var cover: String = ""
            var hiResCount: Int = 0
            var losslessCount: Int = 0
            var totalBytes: Int64 = 0
            var totalDurationMs: Int64 = 0
        }

        var bucketOrder: [String] = []
        var buckets: [String: Bucket] = [:]

        for track in filteredTracks {
            let trimmedAlbum = track.album.trimmingCharacters(in: .whitespacesAndNewlines)
            let albumName = trimmedAlbum.isEmpty ? "未知专辑" : trimmedAlbum
            let key = normalizeAlbumKey(albumName)
            if buckets[key] == nil {
                bucketOrder.append(key)
                buckets[key] = Bucket(key: key, displayName: albumName)
            }
            var b = buckets[key]!
            b.tracks.append(track)
            let resolvedArtists = track.artists.isEmpty ? splitArtistNames(track.artist) : track.artists
            for a in resolvedArtists where b.artistSeen.insert(a).inserted {
                b.distinctArtists.append(a)
            }
            if b.cover.isEmpty && !track.coverModelUrl.isEmpty {
                b.cover = track.coverModelUrl
            }
            switch track.qualityTier {
            case .hiRes: b.hiResCount += 1
            case .lossless: b.losslessCount += 1
            case .lossy: break
            }
            b.totalBytes += max(0, track.fileSizeBytes)
            b.totalDurationMs += max(0, track.durationMs)
            buckets[key] = b
        }

        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var entries: [(group: LocalAlbumGroup, isUnknown: Bool, totalBytes: Int64, totalDurationMs: Int64)] = []
        for key in bucketOrder {
            guard let b = buckets[key] else { continue }
            let summary: String
            switch b.distinctArtists.count {
            case 0: summary = "未知歌手"
            case 1: summary = b.distinctArtists[0]
            case 2: summary = "\(b.distinctArtists[0]) / \(b.distinctArtists[1])"
            default: summary = "\(b.distinctArtists[0]) / \(b.distinctArtists[1]) 等 \(b.distinctArtists.count) 位歌手"
            }
            if !q.isEmpty
                && !b.displayName.localizedCaseInsensitiveContains(q)
                && !summary.localizedCaseInsensitiveContains(q)
                && !b.tracks.contains(where: { $0.title.localizedCaseInsensitiveContains(q) }) {
                continue
            }
            let group = LocalAlbumGroup(
                name: b.displayName,
                artistSummary: summary,
                normalizedKey: b.key,
                tracks: b.tracks,
                coverModelUrl: b.cover,
                hiResCount: b.hiResCount,
                losslessCount: b.losslessCount
            )
            entries.append((group, b.displayName == "未知专辑", b.totalBytes, b.totalDurationMs))
        }

        entries.sort { lhs, rhs in
            if lhs.isUnknown != rhs.isUnknown { return !lhs.isUnknown }
            switch sortOption {
            case .title:
                return lhs.group.name.compare(rhs.group.name, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale) == .orderedAscending
            case .artist:
                return lhs.group.artistSummary.compare(rhs.group.artistSummary, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale) == .orderedAscending
            case .fileSize:
                return lhs.totalBytes > rhs.totalBytes
            case .duration:
                return lhs.totalDurationMs > rhs.totalDurationMs
            case .defaultOrder:
                if lhs.group.tracks.count != rhs.group.tracks.count {
                    return lhs.group.tracks.count > rhs.group.tracks.count
                }
                return lhs.group.name.compare(rhs.group.name, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale) == .orderedAscending
            }
        }
        return entries.map(\.group)
    }

    public static func summarize(
        tracks: [LocalAudioTrack],
        folders: [LocalMusicFolder],
        lyricFolders: [LocalLyricFolder]
    ) -> LocalLibrarySummary {
        var hiRes = 0
        var lossless = 0
        var lossy = 0
        var bytes: Int64 = 0
        for t in tracks {
            bytes += max(0, t.fileSizeBytes)
            switch t.qualityTier {
            case .hiRes: hiRes += 1
            case .lossless: lossless += 1
            case .lossy: lossy += 1
            }
        }
        return LocalLibrarySummary(
            totalCount: tracks.count,
            hiResCount: hiRes,
            losslessCount: lossless,
            lossyCount: lossy,
            totalBytes: bytes,
            folderCount: folders.count,
            lyricFolderCount: lyricFolders.count
        )
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 MB" }
        let kb = 1024.0
        let mb = kb * 1024.0
        let gb = mb * 1024.0
        let value = Double(bytes)
        if value >= gb {
            return String(format: "%.2f GB", value / gb)
        } else if value >= mb {
            return String(format: "%.1f MB", value / mb)
        } else {
            return String(format: "%.0f KB", max(1.0, value / kb))
        }
    }

    public static func formatSampleRate(_ sampleRateHz: Int) -> String {
        guard sampleRateHz > 0 else { return "" }
        if sampleRateHz % 1000 == 0 {
            return "\(sampleRateHz / 1000)kHz"
        }
        return String(format: "%.1fkHz", Double(sampleRateHz) / 1000.0)
    }

    public static func formatSampleRateShort(_ sampleRateHz: Int) -> String {
        guard sampleRateHz > 0 else { return "" }
        if sampleRateHz % 1000 == 0 {
            return "\(sampleRateHz / 1000)k"
        }
        return String(format: "%.1fk", Double(sampleRateHz) / 1000.0)
    }

    private static func collapseWhitespaceLower(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var output = ""
        output.reserveCapacity(trimmed.count)
        var prevWs = false
        for ch in trimmed {
            if ch.isWhitespace {
                if !prevWs {
                    output.append(" ")
                    prevWs = true
                }
            } else {
                output.append(contentsOf: ch.lowercased())
                prevWs = false
            }
        }
        return output
    }
}

// MARK: - Cloud Disk & Extended User Assets Models

public struct CloudSongItem: Codable, Hashable, Identifiable, Sendable {
    public var kvId: Int64
    public var hash: String
    public var name: String
    public var title: String
    public var artist: String
    public var album: String
    public var albumId: String
    public var fileSize: Int64
    public var durationMs: Int64
    public var bitrate: Int
    public var extName: String
    public var albumAudioId: Int64
    public var audioId: Int64
    public var coverUrl: String
    public var addTime: String
    public var addTimestampSec: Int64
    public var resolvedQuality: AudioQuality?

    public var id: String { "cloud_\(kvId)_\(hash.prefix(8).lowercased())" }

    public init(
        kvId: Int64,
        hash: String,
        name: String,
        title: String,
        artist: String,
        album: String = "",
        albumId: String = "",
        fileSize: Int64 = 0,
        durationMs: Int64 = 0,
        bitrate: Int = 0,
        extName: String = "",
        albumAudioId: Int64 = 0,
        audioId: Int64 = 0,
        coverUrl: String = "",
        addTime: String = "",
        addTimestampSec: Int64 = 0,
        resolvedQuality: AudioQuality? = nil
    ) {
        self.kvId = kvId
        self.hash = hash
        self.name = name
        self.title = title
        self.artist = artist
        self.album = album
        self.albumId = albumId
        self.fileSize = fileSize
        self.durationMs = durationMs
        self.bitrate = bitrate
        self.extName = extName
        self.albumAudioId = albumAudioId
        self.audioId = audioId
        self.coverUrl = coverUrl
        self.addTime = addTime
        self.addTimestampSec = addTimestampSec
        self.resolvedQuality = resolvedQuality
    }

    public var effectiveQuality: AudioQuality {
        if let resolvedQuality { return resolvedQuality }
        let extLower = extName.lowercased()
        if (extLower == "flac" || bitrate >= 700) && bitrate >= 1450 {
            return .hiRes
        }
        if extLower == "flac" || extLower == "ape" || extLower == "wav" || bitrate >= 700 {
            return .lossless
        }
        if bitrate >= 256 {
            return .high
        }
        return .standard
    }

    public var qualityBadgeLabel: String {
        switch effectiveQuality {
        case .viperAtmos: return "全景声"
        case .hiRes: return "Hi-Res"
        case .lossless: return "SQ"
        case .high: return "HQ"
        case .standard: return "标准"
        }
    }

    public var formattedSize: String {
        guard fileSize > 0 else { return "" }
        let mb = Double(fileSize) / (1024.0 * 1024.0)
        return mb >= 1.0
            ? String(format: "%.1f MB", mb)
            : String(format: "%.0f KB", Double(fileSize) / 1024.0)
    }

    public var formattedCodecAndBitrate: String {
        let fmt = extName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let validKbps = bitrate >= 32 ? bitrate : 0
        if !fmt.isEmpty && validKbps > 0 { return "\(fmt) \(validKbps)kbps" }
        if !fmt.isEmpty { return fmt }
        if validKbps > 0 { return "\(validKbps)kbps" }
        return ""
    }

    public func toSong() -> Song {
        let eq = effectiveQuality
        let isHiRes = eq == .hiRes || eq == .viperAtmos
        let isFlac = isHiRes || eq == .lossless
        let mixId: String
        if albumAudioId > 0 {
            mixId = String(albumAudioId)
        } else if audioId > 0 {
            mixId = String(audioId)
        } else {
            mixId = ""
        }
        return Song(
            id: id,
            hash: hash,
            hash128: hash,
            hash320: eq >= .high ? hash : "",
            hashFlac: isFlac ? hash : "",
            hashHiRes: isHiRes ? hash : "",
            title: title.isEmpty ? name : title,
            artist: artist.isEmpty ? "云盘曲目" : artist,
            album: album.isEmpty ? "我的音乐云盘" : album,
            albumId: albumId,
            coverUrl: coverUrl,
            durationMs: durationMs,
            isLossless: isFlac,
            albumAudioId: albumAudioId,
            audioId: audioId,
            mixSongId: mixId,
            quality: eq.apiValue,
            isHiRes: isHiRes,
            availableQualities: [eq],
            actualPlayQuality: eq,
            bitrateKbps: bitrate,
            fileSizeByte: fileSize,
            cloudKvId: kvId,
            cloudExtName: extName
        )
    }

    public func sanitized() -> CloudSongItem {
        CloudSongItem(
            kvId: kvId,
            hash: hash,
            name: name,
            title: title,
            artist: artist,
            album: album,
            albumId: albumId,
            fileSize: max(0, fileSize),
            durationMs: max(0, durationMs),
            bitrate: max(0, bitrate),
            extName: extName,
            albumAudioId: max(0, albumAudioId),
            audioId: max(0, audioId),
            coverUrl: coverUrl,
            addTime: addTime,
            addTimestampSec: max(0, addTimestampSec),
            resolvedQuality: resolvedQuality
        )
    }
}

public enum CloudDiskSortOption: String, Codable, Hashable, CaseIterable, Sendable {
    case latest = "latest"
    case fileSize = "file_size"
    case title = "title"
    case artist = "artist"

    public var key: String { rawValue }

    public var label: String {
        switch self {
        case .latest: return "最新上传"
        case .fileSize: return "文件大小"
        case .title: return "歌名"
        case .artist: return "歌手"
        }
    }
}

public enum CloudDiskQueryEngine: Sendable {
    private static let chinaLocale = Locale(identifier: "zh_CN")

    public static func filterAndSort(
        _ items: [CloudSongItem],
        searchQuery: String = "",
        sortOption: CloudDiskSortOption = .latest
    ) -> [CloudSongItem] {
        let kw = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [CloudSongItem]
        if kw.isEmpty {
            filtered = items
        } else {
            filtered = items.filter { item in
                item.title.localizedCaseInsensitiveContains(kw)
                    || item.artist.localizedCaseInsensitiveContains(kw)
                    || item.album.localizedCaseInsensitiveContains(kw)
                    || item.extName.localizedCaseInsensitiveContains(kw)
                    || item.name.localizedCaseInsensitiveContains(kw)
            }
        }
        guard filtered.count > 1, sortOption != .latest else { return filtered }
        switch sortOption {
        case .latest:
            return filtered
        case .fileSize:
            return filtered.sorted { lhs, rhs in
                if lhs.fileSize != rhs.fileSize { return lhs.fileSize > rhs.fileSize }
                return lhs.title.compare(rhs.title, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale) == .orderedAscending
            }
        case .title:
            return filtered.sorted { lhs, rhs in
                let cmp = lhs.title.compare(rhs.title, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.addTimestampSec > rhs.addTimestampSec
            }
        case .artist:
            return filtered.sorted { lhs, rhs in
                let cmp = lhs.artist.compare(rhs.artist, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.title.compare(rhs.title, options: [.caseInsensitive, .diacriticInsensitive], locale: chinaLocale) == .orderedAscending
            }
        }
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        LocalMusicQueryEngine.formatBytes(bytes)
    }
}

public struct CloudTrackMatchInfo: Codable, Hashable, Sendable {
    public var albumAudioId: Int64
    public var audioId: Int64
    public var hashStd: String
    public var authorName: String
    public var audioName: String
    public var albumName: String
    public var coverUrl: String

    public init(
        albumAudioId: Int64 = 0,
        audioId: Int64 = 0,
        hashStd: String = "",
        authorName: String = "",
        audioName: String = "",
        albumName: String = "",
        coverUrl: String = ""
    ) {
        self.albumAudioId = albumAudioId
        self.audioId = audioId
        self.hashStd = hashStd
        self.authorName = authorName
        self.audioName = audioName
        self.albumName = albumName
        self.coverUrl = coverUrl
    }
}

public enum CloudUploadStage: String, Codable, Hashable, CaseIterable, Sendable {
    case queued = "QUEUED"
    case hashing = "HASHING"
    case matching = "MATCHING"
    case authorizing = "AUTHORIZING"
    case uploading = "UPLOADING"
    case committing = "COMMITTING"
    case completed = "COMPLETED"
    case instantCompleted = "INSTANT_COMPLETED"
    case skippedDuplicate = "SKIPPED_DUPLICATE"
    case failed = "FAILED"
    case cancelled = "CANCELLED"

    public var label: String {
        switch self {
        case .queued: return "等待上传"
        case .hashing: return "计算指纹..."
        case .matching: return "匹配曲库..."
        case .authorizing: return "获取云盘授权..."
        case .uploading: return "分片上传中"
        case .committing: return "同步至云盘..."
        case .completed: return "上传完成"
        case .instantCompleted: return "极速秒传成功"
        case .skippedDuplicate: return "云盘已存在"
        case .failed: return "上传失败"
        case .cancelled: return "已取消"
        }
    }

    public var isActive: Bool {
        switch self {
        case .queued, .hashing, .matching, .authorizing, .uploading, .committing: return true
        default: return false
        }
    }

    public var isSuccess: Bool {
        self == .completed || self == .instantCompleted || self == .skippedDuplicate
    }
}

public struct CloudUploadTaskItem: Codable, Hashable, Identifiable, Sendable {
    public var taskId: String
    public var sourceUri: String
    public var fileName: String
    public var title: String
    public var artist: String
    public var extName: String
    public var fileSizeBytes: Int64
    public var durationMs: Int64
    public var bitrateKbps: Int
    public var stage: CloudUploadStage
    public var progress: Float
    public var uploadedBytes: Int64
    public var uploadedParts: Int
    public var totalParts: Int
    public var isInstantUpload: Bool
    public var matchedOfficialTrack: Bool
    public var localCoverFilePath: String
    public var errorMessage: String?
    public var createdAtMs: Int64

    public var id: String { taskId }

    public init(
        taskId: String,
        sourceUri: String,
        fileName: String,
        title: String,
        artist: String,
        extName: String,
        fileSizeBytes: Int64 = 0,
        durationMs: Int64 = 0,
        bitrateKbps: Int = 0,
        stage: CloudUploadStage = .queued,
        progress: Float = 0,
        uploadedBytes: Int64 = 0,
        uploadedParts: Int = 0,
        totalParts: Int = 0,
        isInstantUpload: Bool = false,
        matchedOfficialTrack: Bool = false,
        localCoverFilePath: String = "",
        errorMessage: String? = nil,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.taskId = taskId
        self.sourceUri = sourceUri
        self.fileName = fileName
        self.title = title
        self.artist = artist
        self.extName = extName
        self.fileSizeBytes = fileSizeBytes
        self.durationMs = durationMs
        self.bitrateKbps = bitrateKbps
        self.stage = stage
        self.progress = progress
        self.uploadedBytes = uploadedBytes
        self.uploadedParts = uploadedParts
        self.totalParts = totalParts
        self.isInstantUpload = isInstantUpload
        self.matchedOfficialTrack = matchedOfficialTrack
        self.localCoverFilePath = localCoverFilePath
        self.errorMessage = errorMessage
        self.createdAtMs = createdAtMs
    }
}

public struct CloudUploadResult: Codable, Hashable, Sendable {
    public var hash: String
    public var localMd5: String
    public var hashStd: String
    public var audioId: Int64
    public var albumAudioId: Int64
    public var kvId: Int64
    public var fileSize: Int64
    public var instantUpload: Bool
    public var matchedOfficial: Bool
    public var displayName: String

    public init(
        hash: String,
        localMd5: String,
        hashStd: String,
        audioId: Int64 = 0,
        albumAudioId: Int64 = 0,
        kvId: Int64 = 0,
        fileSize: Int64 = 0,
        instantUpload: Bool = false,
        matchedOfficial: Bool = false,
        displayName: String = ""
    ) {
        self.hash = hash
        self.localMd5 = localMd5
        self.hashStd = hashStd
        self.audioId = audioId
        self.albumAudioId = albumAudioId
        self.kvId = kvId
        self.fileSize = fileSize
        self.instantUpload = instantUpload
        self.matchedOfficial = matchedOfficial
        self.displayName = displayName
    }
}

public struct CloudDeleteBatchResult: Codable, Hashable, Sendable {
    public var deletedKvIds: Set<Int64>
    public var failedKvIds: Set<Int64>
    public var errorMessage: String?

    public init(
        deletedKvIds: Set<Int64> = [],
        failedKvIds: Set<Int64> = [],
        errorMessage: String? = nil
    ) {
        self.deletedKvIds = deletedKvIds
        self.failedKvIds = failedKvIds
        self.errorMessage = errorMessage
    }

    public var allSucceeded: Bool {
        !deletedKvIds.isEmpty && failedKvIds.isEmpty
    }
}

public struct CloudDiskSummary: Codable, Hashable, Sendable {
    public var songs: [CloudSongItem]
    public var totalCount: Int
    public var usedBytes: Int64
    public var maxBytes: Int64
    public var hasMore: Bool

    public init(
        songs: [CloudSongItem] = [],
        totalCount: Int = 0,
        usedBytes: Int64 = 0,
        maxBytes: Int64 = 0,
        hasMore: Bool = false
    ) {
        self.songs = songs
        self.totalCount = totalCount
        self.usedBytes = usedBytes
        self.maxBytes = maxBytes
        self.hasMore = hasMore
    }

    public func sanitized() -> CloudDiskSummary {
        CloudDiskSummary(
            songs: songs.map { $0.sanitized() },
            totalCount: max(0, totalCount),
            usedBytes: max(0, usedBytes),
            maxBytes: max(0, maxBytes),
            hasMore: hasMore
        )
    }
}

public struct BlacklistEntry: Codable, Hashable, Identifiable, Sendable {
    public var key: String
    public var name: String
    public var label: String
    public var mixSongId: String
    public var addedAtSec: Int64

    public var id: String { "\(label)|\(key)" }

    public init(
        key: String,
        name: String,
        label: String,
        mixSongId: String = "",
        addedAtSec: Int64 = 0
    ) {
        self.key = key
        self.name = name
        self.label = label
        self.mixSongId = mixSongId
        self.addedAtSec = addedAtSec
    }

    public func sanitized() -> BlacklistEntry {
        BlacklistEntry(
            key: key,
            name: name,
            label: label,
            mixSongId: mixSongId,
            addedAtSec: max(0, addedAtSec)
        )
    }
}

public struct PurchasedSongItem: Codable, Hashable, Identifiable, Sendable {
    public var songId: String
    public var songName: String
    public var singerName: String
    public var buyTime: String
    public var song: Song?

    public var id: String { songId }

    public init(
        songId: String,
        songName: String,
        singerName: String,
        buyTime: String = "",
        song: Song? = nil
    ) {
        self.songId = songId
        self.songName = songName
        self.singerName = singerName
        self.buyTime = buyTime
        self.song = song
    }

    public func sanitized() -> PurchasedSongItem {
        PurchasedSongItem(
            songId: songId,
            songName: songName,
            singerName: singerName,
            buyTime: buyTime,
            song: song?.sanitized()
        )
    }
}

public struct PurchasedAlbumItem: Codable, Hashable, Identifiable, Sendable {
    public var albumId: String
    public var albumName: String
    public var singerName: String
    public var coverUrl: String
    public var songCount: Int
    public var buyTime: String

    public var id: String { albumId }

    public init(
        albumId: String,
        albumName: String,
        singerName: String,
        coverUrl: String,
        songCount: Int = 0,
        buyTime: String = ""
    ) {
        self.albumId = albumId
        self.albumName = albumName
        self.singerName = singerName
        self.coverUrl = coverUrl
        self.songCount = songCount
        self.buyTime = buyTime
    }

    public func sanitized() -> PurchasedAlbumItem {
        PurchasedAlbumItem(
            albumId: albumId,
            albumName: albumName,
            singerName: singerName,
            coverUrl: coverUrl,
            songCount: max(0, songCount),
            buyTime: buyTime
        )
    }
}

public struct RecognizedSongRecord: Codable, Hashable, Identifiable, Sendable {
    public var song: Song
    public var confidencePercent: Int
    public var recognizedAtMs: Int64

    public var id: String { "\(song.id)_\(recognizedAtMs)" }

    public init(
        song: Song,
        confidencePercent: Int = 0,
        recognizedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.song = song
        self.confidencePercent = min(max(confidencePercent, 0), 100)
        self.recognizedAtMs = recognizedAtMs
    }

    public func sanitized() -> RecognizedSongRecord {
        RecognizedSongRecord(
            song: song.sanitized(),
            confidencePercent: min(max(confidencePercent, 0), 100),
            recognizedAtMs: max(0, recognizedAtMs)
        )
    }
}

// MARK: - Account, Session, Device & VIP Models

public enum LoginChannel: String, Codable, Hashable, CaseIterable, Sendable {
    case qrWeb = "QR_WEB"
    case qq = "QQ"
    case mobile = "MOBILE"
    case legacy = "LEGACY"

    public var defaultPlat: Int {
        switch self {
        case .qrWeb: return 4
        case .qq, .mobile, .legacy: return 1
        }
    }

    public static func fromRaw(_ raw: String?) -> LoginChannel? {
        let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        guard !clean.isEmpty else { return nil }
        return LoginChannel(rawValue: clean)
    }
}

public struct KugouSession: Codable, Hashable, Sendable {
    public var userId: String
    public var token: String
    public var t1: String?
    public var vipToken: String?
    public var loginChannel: String?
    public var loginPlat: Int?

    public init(
        userId: String,
        token: String,
        t1: String? = nil,
        vipToken: String? = nil,
        loginChannel: String? = nil,
        loginPlat: Int? = nil
    ) {
        self.userId = userId
        self.token = token
        self.t1 = t1
        self.vipToken = vipToken
        self.loginChannel = loginChannel
        self.loginPlat = loginPlat
    }

    public func resolvedLoginChannel() -> LoginChannel {
        LoginChannel.fromRaw(loginChannel) ?? .legacy
    }

    public func resolvedLoginPlat() -> Int {
        if let explicit = loginPlat, explicit > 0 {
            return explicit
        }
        return resolvedLoginChannel().defaultPlat
    }

    public func isQrWebSession() -> Bool {
        resolvedLoginChannel() == .qrWeb || resolvedLoginPlat() == 4
    }
}

public struct DeviceIdentity: Codable, Hashable, Sendable {
    public var guid: String
    public var mid: String
    public var dev: String
    public var mac: String
    public var dfid: String
    public var brand: String
    public var manufacturer: String
    public var model: String
    public var deviceCode: String
    public var flavor: String

    public init(
        guid: String,
        mid: String,
        dev: String,
        mac: String = "02:00:00:00:00:00",
        dfid: String = "-",
        brand: String = "Apple",
        manufacturer: String = "Apple",
        model: String = "",
        deviceCode: String = "",
        flavor: String = "iphone"
    ) {
        self.guid = guid
        self.mid = mid
        self.dev = dev
        self.mac = mac
        self.dfid = dfid
        self.brand = brand
        self.manufacturer = manufacturer
        self.model = model
        self.deviceCode = deviceCode
        self.flavor = flavor
    }
}

public struct User: Codable, Hashable, Identifiable, Sendable {
    public var userId: String
    public var nickname: String
    public var avatarUrl: String

    public var id: String { userId }

    public init(userId: String = "-", nickname: String = "未登录", avatarUrl: String = "") {
        self.userId = userId
        self.nickname = nickname
        self.avatarUrl = avatarUrl
    }
}

public struct AccountProfile: Codable, Hashable, Identifiable, Sendable {
    public var userId: String
    public var nickname: String
    public var avatarUrl: String

    public var id: String { userId }

    public init(userId: String, nickname: String = "酷狗用户", avatarUrl: String = "") {
        self.userId = userId
        self.nickname = nickname
        self.avatarUrl = avatarUrl
    }
}

public struct SavedAccount: Codable, Hashable, Identifiable, Sendable {
    public var userId: String
    public var nickname: String
    public var avatarUrl: String
    public var autoClaim: Bool
    public var completedDay: String?
    public var needsLogin: Bool

    public var id: String { userId }

    public init(
        userId: String,
        nickname: String = "酷狗用户",
        avatarUrl: String = "",
        autoClaim: Bool = false,
        completedDay: String? = nil,
        needsLogin: Bool = false
    ) {
        self.userId = userId
        self.nickname = nickname
        self.avatarUrl = avatarUrl
        self.autoClaim = autoClaim
        self.completedDay = completedDay
        self.needsLogin = needsLogin
    }
}

public struct AccountContext: Codable, Hashable, Sendable {
    public var session: KugouSession
    public var generation: Int64

    public init(session: KugouSession, generation: Int64) {
        self.session = session
        self.generation = generation
    }
}

public enum AuthState: String, Codable, Hashable, CaseIterable, Sendable {
    case guest = "GUEST"
    case restoring = "RESTORING"
    case ready = "READY"
    case needsLogin = "NEEDS_LOGIN"
}

public struct AccountState: Codable, Hashable, Sendable {
    public var accounts: [SavedAccount]
    public var currentId: String?
    public var profile: AccountProfile?
    public var auth: AuthState
    public var profileFresh: Bool
    public var message: String?

    public init(
        accounts: [SavedAccount] = [],
        currentId: String? = nil,
        profile: AccountProfile? = nil,
        auth: AuthState = .guest,
        profileFresh: Bool = false,
        message: String? = nil
    ) {
        self.accounts = accounts
        self.currentId = currentId
        self.profile = profile
        self.auth = auth
        self.profileFresh = profileFresh
        self.message = message
    }

    public var current: SavedAccount? {
        accounts.first { $0.userId == currentId }
    }
}

public struct KugouQrCode: Codable, Hashable, Sendable {
    public var key: String
    public var imageUrl: String
    public var expiresAtMs: Int64

    public init(key: String, imageUrl: String, expiresAtMs: Int64) {
        self.key = key
        self.imageUrl = imageUrl
        self.expiresAtMs = expiresAtMs
    }
}

public struct QqQrSession: Codable, Hashable, Sendable, CustomStringConvertible {
    public var imageUrl: String
    public var expiresAtMs: Int64
    public var qrsig: String
    public var ptQrToken: Int
    public var ptLoginSig: String
    public var ptOpenLoginData: String
    public var xloginUrl: String
    public var cookies: [String: String]

    public init(
        imageUrl: String,
        expiresAtMs: Int64,
        qrsig: String,
        ptQrToken: Int,
        ptLoginSig: String,
        ptOpenLoginData: String,
        xloginUrl: String,
        cookies: [String: String]
    ) {
        self.imageUrl = imageUrl
        self.expiresAtMs = expiresAtMs
        self.qrsig = qrsig
        self.ptQrToken = ptQrToken
        self.ptLoginSig = ptLoginSig
        self.ptOpenLoginData = ptOpenLoginData
        self.xloginUrl = xloginUrl
        self.cookies = cookies
    }

    public var description: String {
        "QqQrSession(expiresAtMs=\(expiresAtMs), ptQrToken=\(ptQrToken))"
    }
}

public struct QqOAuthCredential: Codable, Hashable, Sendable, CustomStringConvertible {
    public var openId: String
    public var accessToken: String

    public init(openId: String, accessToken: String) {
        self.openId = openId
        self.accessToken = accessToken
    }

    public var description: String {
        "QqOAuthCredential(openId=\(openId.prefix(4))***)"
    }
}

public enum QqQrPollResult: Codable, Hashable, Sendable {
    case waiting(updatedCookies: [String: String])
    case scanned(updatedCookies: [String: String], message: String)
    case expired(message: String)
    case refused(message: String)
    case authorized(credential: QqOAuthCredential)
    case failed(code: String, message: String)
}

public struct LoginCandidate: Codable, Hashable, Identifiable, Sendable {
    public var userId: String
    public var nickname: String
    public var avatarUrl: String

    public var id: String { userId }

    public init(userId: String, nickname: String, avatarUrl: String) {
        self.userId = userId
        self.nickname = nickname
        self.avatarUrl = avatarUrl
    }
}

public enum LoginResult: Codable, Hashable, Sendable {
    case success(session: KugouSession, profile: AccountProfile)
    case chooseAccount(accounts: [LoginCandidate])
}

public struct VipBenefit: Codable, Hashable, Identifiable, Sendable {
    public var type: String
    public var active: Bool
    public var expiresAtEpochSec: Double?
    public var rawExpiry: String?

    public var id: String { type }

    public init(
        type: String,
        active: Bool,
        expiresAt: Date? = nil,
        rawExpiry: String? = nil
    ) {
        self.type = type
        self.active = active
        self.expiresAtEpochSec = expiresAt?.timeIntervalSince1970
        self.rawExpiry = rawExpiry
    }

    public var expiresAt: Date? {
        expiresAtEpochSec.map { Date(timeIntervalSince1970: $0) }
    }

    public var label: String {
        type == "svip" ? "概念版权益" : "畅听 VIP"
    }

    public func displayText() -> String {
        guard active else { return "\(label)：未开通" }
        guard let date = expiresAt else { return "\(label)：有效 · 到期时间未知" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "\(label)：有效 · \(formatter.string(from: date))"
    }
}

public struct VipStatus: Codable, Hashable, Sendable {
    public var benefits: [VipBenefit]
    public var checked: Bool
    public var vipType: Int

    public init(
        benefits: [VipBenefit] = [],
        checked: Bool = false,
        vipType: Int = 0
    ) {
        self.benefits = benefits
        self.checked = checked
        self.vipType = vipType
    }

    public var isVip: Bool {
        benefits.contains { $0.active }
    }

    public func isActive(type: String) -> Bool {
        benefits.contains { $0.type == type && $0.active }
    }

    /// Parses epoch seconds/milliseconds, ISO-8601, or China local date/datetime strings.
    public static func parseExpiry(_ value: String?) -> Date? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let numeric = Int64(raw) {
            let seconds = numeric > 10_000_000_000 ? Double(numeric) / 1000.0 : Double(numeric)
            return Date(timeIntervalSince1970: seconds)
        }
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = isoFormatter.date(from: raw) { return date }
        isoFormatter.formatOptions = [.withInternetDateTime]
        if let date = isoFormatter.date(from: raw) { return date }

        let cnZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = cnZone

        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let date = df.date(from: raw) { return date }

        df.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        if let date = df.date(from: raw) { return date }

        df.dateFormat = "yyyy-MM-dd"
        if let date = df.date(from: raw) {
            return Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: date)
        }
        return nil
    }
}

public typealias VipSnapshot = VipStatus

public struct VipDayRecord: Codable, Hashable, Identifiable, Sendable {
    public var day: String
    public var received: Bool
    public var type: String

    public var id: String { "\(day)_\(type)" }

    public init(day: String, received: Bool, type: String) {
        self.day = day
        self.received = received
        self.type = type
    }
}

public enum ClaimOutcome: String, Codable, Hashable, CaseIterable, Sendable {
    case success = "SUCCESS"
    case alreadyDone = "ALREADY_DONE"
    case upgradeFailed = "UPGRADE_FAILED"
    case pending = "PENDING"
    case needsVerification = "NEEDS_VERIFICATION"
    case failed = "FAILED"
}

public struct VipClaimResult: Codable, Hashable, Sendable {
    public var outcome: ClaimOutcome
    public var message: String

    public init(outcome: ClaimOutcome, message: String) {
        self.outcome = outcome
        self.message = message
    }
}

public struct LoginDeviceInfo: Codable, Hashable, Identifiable, Sendable {
    public var mid: String
    public var deviceName: String
    public var platform: String
    public var deviceType: String
    public var appId: String
    public var clientVer: String
    public var loginTime: String
    public var loginTimestampSec: Int64
    public var t: String
    public var isCurrentDevice: Bool
    public var canKickOut: Bool
    public var detectedViaStandardChannel: Bool

    public var id: String { "\(mid)_\(appId)_\(loginTimestampSec)" }

    public init(
        mid: String,
        deviceName: String,
        platform: String = "",
        deviceType: String = "mobile",
        appId: String = "",
        clientVer: String = "",
        loginTime: String = "",
        loginTimestampSec: Int64 = 0,
        t: String = "",
        isCurrentDevice: Bool = false,
        canKickOut: Bool = true,
        detectedViaStandardChannel: Bool = false
    ) {
        self.mid = mid
        self.deviceName = deviceName
        self.platform = platform
        self.deviceType = deviceType
        self.appId = appId
        self.clientVer = clientVer
        self.loginTime = loginTime
        self.loginTimestampSec = loginTimestampSec
        self.t = t
        self.isCurrentDevice = isCurrentDevice
        self.canKickOut = canKickOut
        self.detectedViaStandardChannel = detectedViaStandardChannel
    }
}

public typealias LoginDeviceItem = LoginDeviceInfo

public struct VerificationRequest: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var type: Int
    public var txAppId: String
    public var message: String

    public init(id: String, type: Int, txAppId: String, message: String) {
        self.id = id
        self.type = type
        self.txAppId = txAppId
        self.message = message
    }
}

public struct VerificationAnswer: Codable, Hashable, Sendable {
    public var code: String
    public var sid: String
    public var edt: String

    public init(code: String, sid: String, edt: String) {
        self.code = code
        self.sid = sid
        self.edt = edt
    }
}

// MARK: - Music Download Models (Disabled & Hidden by Default)

public enum DownloadTaskStatus: String, Codable, Hashable, CaseIterable, Sendable {
    case queued = "QUEUED"
    case resolving = "RESOLVING"
    case downloading = "DOWNLOADING"
    case embedding = "EMBEDDING"
    case completed = "COMPLETED"
    case skippedExisting = "SKIPPED_EXISTING"
    case failed = "FAILED"

    public var label: String {
        switch self {
        case .queued: return "排队中"
        case .resolving: return "解析音源..."
        case .downloading: return "下载音频..."
        case .embedding: return "内嵌封面与歌词..."
        case .completed: return "已完成"
        case .skippedExisting: return "本地已存在"
        case .failed: return "下载失败"
        }
    }
}

public struct DownloadTaskItem: Codable, Hashable, Identifiable, Sendable {
    public var taskId: String
    public var song: Song
    public var requestedQuality: AudioQuality
    public var actualQuality: AudioQuality
    public var status: DownloadTaskStatus
    public var progress: Float
    public var downloadedBytes: Int64
    public var totalBytes: Int64
    public var fileName: String
    public var savedAudioPath: String
    public var savedLrcPath: String
    public var embeddedCover: Bool
    public var embeddedLyric: Bool
    public var embeddedMetadata: Bool
    public var errorMessage: String?
    public var createdAtMs: Int64

    public var id: String { taskId }

    public init(
        taskId: String,
        song: Song,
        requestedQuality: AudioQuality,
        actualQuality: AudioQuality? = nil,
        status: DownloadTaskStatus = .queued,
        progress: Float = 0,
        downloadedBytes: Int64 = 0,
        totalBytes: Int64 = 0,
        fileName: String = "",
        savedAudioPath: String = "",
        savedLrcPath: String = "",
        embeddedCover: Bool = false,
        embeddedLyric: Bool = false,
        embeddedMetadata: Bool = false,
        errorMessage: String? = nil,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.taskId = taskId
        self.song = song
        self.requestedQuality = requestedQuality
        self.actualQuality = actualQuality ?? requestedQuality
        self.status = status
        self.progress = progress.isFinite ? min(max(progress, 0), 1) : 0
        self.downloadedBytes = max(0, downloadedBytes)
        self.totalBytes = max(0, totalBytes)
        self.fileName = fileName
        self.savedAudioPath = savedAudioPath
        self.savedLrcPath = savedLrcPath
        self.embeddedCover = embeddedCover
        self.embeddedLyric = embeddedLyric
        self.embeddedMetadata = embeddedMetadata
        self.errorMessage = errorMessage
        self.createdAtMs = createdAtMs
    }

    public func sanitized() -> DownloadTaskItem {
        DownloadTaskItem(
            taskId: taskId,
            song: song.sanitized(),
            requestedQuality: requestedQuality,
            actualQuality: actualQuality,
            status: status,
            progress: progress.isFinite ? min(max(progress, 0), 1) : 0,
            downloadedBytes: max(0, downloadedBytes),
            totalBytes: max(0, totalBytes),
            fileName: fileName,
            savedAudioPath: savedAudioPath,
            savedLrcPath: savedLrcPath,
            embeddedCover: embeddedCover,
            embeddedLyric: embeddedLyric,
            embeddedMetadata: embeddedMetadata,
            errorMessage: errorMessage,
            createdAtMs: max(0, createdAtMs)
        )
    }
}

public struct DownloadShortcutBadgeState: Codable, Hashable, Sendable {
    public var activeCount: Int
    public var overallProgress: Float
    public var completedInSessionCount: Int
    public var failedInSessionCount: Int
    public var hasUnseenSessionCompletion: Bool

    public init(
        activeCount: Int = 0,
        overallProgress: Float = 0,
        completedInSessionCount: Int = 0,
        failedInSessionCount: Int = 0,
        hasUnseenSessionCompletion: Bool = false
    ) {
        self.activeCount = activeCount
        self.overallProgress = overallProgress
        self.completedInSessionCount = completedInSessionCount
        self.failedInSessionCount = failedInSessionCount
        self.hasUnseenSessionCompletion = hasUnseenSessionCompletion
    }
}

public struct MusicDownloadConfig: Codable, Hashable, Sendable {
    public static let defaultAudioDownloadRelativePath = "Documents/Downloads"
    public static let defaultLyricDownloadRelativePath = "Documents/Downloads/Lyrics"

    public var downloadDirectoryPath: String
    public var lyricDirectoryPath: String
    public var customDirectoryBookmarkBase64: String
    public var defaultDownloadQuality: AudioQuality
    public var embedHdCover: Bool
    public var embedLyrics: Bool
    public var saveStandaloneLrcFile: Bool
    public var includeTranslationInLyric: Bool
    public var skipExistingFiles: Bool

    public init(
        downloadDirectoryPath: String = MusicDownloadConfig.defaultAudioDownloadRelativePath,
        lyricDirectoryPath: String = MusicDownloadConfig.defaultLyricDownloadRelativePath,
        customDirectoryBookmarkBase64: String = "",
        defaultDownloadQuality: AudioQuality = .hiRes,
        embedHdCover: Bool = true,
        embedLyrics: Bool = true,
        saveStandaloneLrcFile: Bool = false,
        includeTranslationInLyric: Bool = true,
        skipExistingFiles: Bool = true
    ) {
        self.downloadDirectoryPath = downloadDirectoryPath
        self.lyricDirectoryPath = lyricDirectoryPath
        self.customDirectoryBookmarkBase64 = customDirectoryBookmarkBase64
        self.defaultDownloadQuality = defaultDownloadQuality
        self.embedHdCover = embedHdCover
        self.embedLyrics = embedLyrics
        self.saveStandaloneLrcFile = saveStandaloneLrcFile
        self.includeTranslationInLyric = includeTranslationInLyric
        self.skipExistingFiles = skipExistingFiles
    }
}
