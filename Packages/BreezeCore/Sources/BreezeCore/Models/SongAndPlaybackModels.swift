import Foundation

// MARK: - Audio Quality

/// Audio quality tier aligned with Kugou concept protocol and local lossless playback.
public enum AudioQuality: String, Codable, Hashable, CaseIterable, Comparable, Sendable {
    case standard = "STANDARD"
    case high = "HIGH"
    case lossless = "LOSSLESS"
    case hiRes = "HI_RES"
    case viperAtmos = "VIPER_ATMOS"

    /// Protocol query value used by Kugou playback and download endpoints.
    public var apiValue: String {
        switch self {
        case .standard: return "128"
        case .high: return "320"
        case .lossless: return "flac"
        case .hiRes: return "high"
        case .viperAtmos: return "viper_atmos"
        }
    }

    /// Full Chinese display label.
    public var label: String {
        switch self {
        case .standard: return "标准 128K"
        case .high: return "高品 320K"
        case .lossless: return "无损 SQ"
        case .hiRes: return "Hi-Res"
        case .viperAtmos: return "蝰蛇全景声"
        }
    }

    /// Compact badge displayed on song rows, player controls, and widgets.
    public var shortBadge: String {
        switch self {
        case .standard: return "128K"
        case .high: return "320K"
        case .lossless: return "SQ"
        case .hiRes: return "Hi-Res"
        case .viperAtmos: return "全景声"
        }
    }

    /// Nominal reference bitrate in kbps.
    public var nominalBitrateKbps: Int {
        switch self {
        case .standard: return 128
        case .high: return 320
        case .lossless: return 960
        case .hiRes: return 2400
        case .viperAtmos: return 3200
        }
    }

    /// Ordinal rank for quality comparison and sorting.
    public var rank: Int {
        switch self {
        case .standard: return 0
        case .high: return 1
        case .lossless: return 2
        case .hiRes: return 3
        case .viperAtmos: return 4
        }
    }

    public static func < (lhs: AudioQuality, rhs: AudioQuality) -> Bool {
        lhs.rank < rhs.rank
    }

    /// Resolves an `AudioQuality` from either a raw enum name or protocol API value.
    public static func fromApiValue(_ raw: String?) -> AudioQuality {
        guard let raw else { return .high }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "128", "standard":
            return .standard
        case "320", "high_mp3", "hq", "high320":
            return .high
        case "flac", "sq", "lossless":
            return .lossless
        case "high", "hi_res", "hires", "hi-res":
            return .hiRes
        case "viper_atmos", "viperatmos", "atmos":
            return .viperAtmos
        default:
            return AudioQuality(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()) ?? .high
        }
    }
}

// MARK: - Audio Extension Stripping

private let knownAudioExtensions3: Set<String> = [
    "mp3", "wav", "m4a", "aac", "ogg", "ape", "dsf", "dff", "wma"
]

private let knownAudioExtensions4: Set<String> = [
    "flac", "alac", "opus"
]

/// Strips trailing known audio file extensions (e.g. `.mp3`, `.flac`, `.wav`) from track titles
/// without touching legitimate titles containing periods such as `Mr. Brightside` or `3.14`.
public func stripKnownAudioFileExtension(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    guard let dotIndex = trimmed.lastIndex(of: "."), dotIndex > trimmed.startIndex else {
        return trimmed
    }
    let extStart = trimmed.index(after: dotIndex)
    let ext = String(trimmed[extStart...]).lowercased()
    let isKnown: Bool
    switch ext.count {
    case 3:
        isKnown = knownAudioExtensions3.contains(ext)
    case 4:
        isKnown = knownAudioExtensions4.contains(ext)
    default:
        isKnown = false
    }
    guard isKnown else { return trimmed }
    let stripped = String(trimmed[..<dotIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
    return stripped.isEmpty ? trimmed : stripped
}

// MARK: - Song

/// Canonical domain model for online, cloud disk, and local audio tracks.
public struct Song: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var hash: String
    public var hash128: String
    public var mp3Hash128: String
    public var hash320: String
    public var hashFlac: String
    public var hashHiRes: String
    public var accompanyHash: String
    public var fileSize128: Int64
    public var fileSize320: Int64
    public var fileSizeFlac: Int64
    public var title: String
    public var artist: String
    public var artistId: String
    public var album: String
    public var albumId: String
    public var coverUrl: String
    public var durationMs: Int64
    public var isVip: Bool
    public var isFreePrivilege: Bool
    public var isFreePart: Bool
    public var privilege: Int
    public var isLossless: Bool
    public var playUrl: String
    public var albumAudioId: Int64
    public var audioId: Int64
    public var mixSongId: String
    public var quality: String
    public var isHiRes: Bool
    public var isFavorite: Bool
    public var fileId: Int64
    public var availableQualities: [AudioQuality]
    public var actualPlayQuality: AudioQuality?
    public var bitrateKbps: Int
    public var fileSizeByte: Int64
    public var climaxStartMs: Int64
    public var climaxEndMs: Int64
    public var replayGainDb: Double?
    public var publishDate: String
    public var matchedLyricSnippet: String
    public var cloudKvId: Int64
    public var cloudExtName: String
    public var versionTag: String
    public var sourceDeviceLabel: String
    public var playCount: Int
    public var addTimeSec: Int64
    public var cloudSortOrder: Int64
    public var localUri: String
    public var localTrackId: String
    public var localFolderId: String
    public var localFolderName: String
    public var localFormat: String
    public var sampleRateHz: Int
    public var bitDepth: Int
    public var localLyricUri: String
    public var copyrightUnavailable: Bool
    public var isOriginal: Bool
    public var isLegacyCopyright: Bool
    public var heatLevel: Int
    public var ownerCount: Int
    public var language: String

    public init(
        id: String,
        hash: String = "",
        hash128: String = "",
        mp3Hash128: String = "",
        hash320: String = "",
        hashFlac: String = "",
        hashHiRes: String = "",
        accompanyHash: String = "",
        fileSize128: Int64 = 0,
        fileSize320: Int64 = 0,
        fileSizeFlac: Int64 = 0,
        title: String,
        artist: String,
        artistId: String = "",
        album: String = "",
        albumId: String = "",
        coverUrl: String = "",
        durationMs: Int64 = 0,
        isVip: Bool = false,
        isFreePrivilege: Bool = false,
        isFreePart: Bool = false,
        privilege: Int = 0,
        isLossless: Bool = false,
        playUrl: String = "",
        albumAudioId: Int64 = 0,
        audioId: Int64 = 0,
        mixSongId: String = "",
        quality: String = "320",
        isHiRes: Bool = false,
        isFavorite: Bool = false,
        fileId: Int64 = 0,
        availableQualities: [AudioQuality] = [],
        actualPlayQuality: AudioQuality? = nil,
        bitrateKbps: Int = 0,
        fileSizeByte: Int64 = 0,
        climaxStartMs: Int64 = 0,
        climaxEndMs: Int64 = 0,
        replayGainDb: Double? = nil,
        publishDate: String = "",
        matchedLyricSnippet: String = "",
        cloudKvId: Int64 = 0,
        cloudExtName: String = "",
        versionTag: String = "",
        sourceDeviceLabel: String = "",
        playCount: Int = 0,
        addTimeSec: Int64 = 0,
        cloudSortOrder: Int64 = 0,
        localUri: String = "",
        localTrackId: String = "",
        localFolderId: String = "",
        localFolderName: String = "",
        localFormat: String = "",
        sampleRateHz: Int = 0,
        bitDepth: Int = 0,
        localLyricUri: String = "",
        copyrightUnavailable: Bool = false,
        isOriginal: Bool = false,
        isLegacyCopyright: Bool = false,
        heatLevel: Int = 0,
        ownerCount: Int = 0,
        language: String = ""
    ) {
        self.id = id
        self.hash = hash
        self.hash128 = hash128
        self.mp3Hash128 = mp3Hash128
        self.hash320 = hash320
        self.hashFlac = hashFlac
        self.hashHiRes = hashHiRes
        self.accompanyHash = accompanyHash
        self.fileSize128 = fileSize128
        self.fileSize320 = fileSize320
        self.fileSizeFlac = fileSizeFlac
        self.title = title
        self.artist = artist
        self.artistId = artistId
        self.album = album
        self.albumId = albumId
        self.coverUrl = coverUrl
        self.durationMs = durationMs
        self.isVip = isVip
        self.isFreePrivilege = isFreePrivilege
        self.isFreePart = isFreePart
        self.privilege = privilege
        self.isLossless = isLossless
        self.playUrl = playUrl
        self.albumAudioId = albumAudioId
        self.audioId = audioId
        self.mixSongId = mixSongId
        self.quality = quality
        self.isHiRes = isHiRes
        self.isFavorite = isFavorite
        self.fileId = fileId
        self.availableQualities = availableQualities
        self.actualPlayQuality = actualPlayQuality
        self.bitrateKbps = bitrateKbps
        self.fileSizeByte = fileSizeByte
        self.climaxStartMs = climaxStartMs
        self.climaxEndMs = climaxEndMs
        self.replayGainDb = replayGainDb
        self.publishDate = publishDate
        self.matchedLyricSnippet = matchedLyricSnippet
        self.cloudKvId = cloudKvId
        self.cloudExtName = cloudExtName
        self.versionTag = versionTag
        self.sourceDeviceLabel = sourceDeviceLabel
        self.playCount = playCount
        self.addTimeSec = addTimeSec
        self.cloudSortOrder = cloudSortOrder
        self.localUri = localUri
        self.localTrackId = localTrackId
        self.localFolderId = localFolderId
        self.localFolderName = localFolderName
        self.localFormat = localFormat
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
        self.localLyricUri = localLyricUri
        self.copyrightUnavailable = copyrightUnavailable
        self.isOriginal = isOriginal
        self.isLegacyCopyright = isLegacyCopyright
        self.heatLevel = heatLevel
        self.ownerCount = ownerCount
        self.language = language
    }

    public var hasCopyright: Bool {
        !copyrightUnavailable
    }

    public var isCloudSong: Bool {
        cloudKvId > 0 || id.hasPrefix("cloud_")
    }

    public var isLocalSong: Bool {
        !localUri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !localTrackId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || id.hasPrefix("local_")
    }

    public var localQualityBadgeLabel: String {
        if !isLocalSong {
            return highestQuality.shortBadge
        }
        let fmt = localFormat.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if isHiRes { return "Hi-Res" }
        if !fmt.isEmpty { return fmt }
        if isLossless { return "SQ" }
        return highestQuality.shortBadge
    }

    public var hasAccompaniment: Bool {
        !accompanyHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Server-provided climax duration when valid, otherwise effective climax span.
    public var climaxDurationMs: Int64 {
        if climaxStartMs > 0 && climaxEndMs > climaxStartMs {
            return climaxEndMs - climaxStartMs
        }
        return max(0, effectiveClimaxEndMs - effectiveClimaxStartMs)
    }

    /// Effective chorus/climax start position in milliseconds.
    public var effectiveClimaxStartMs: Int64 {
        if climaxStartMs > 0 && climaxEndMs > climaxStartMs + 8_000 {
            return climaxStartMs
        }
        let dur: Int64 = durationMs > 45_000 ? durationMs : 180_000
        let upper = max(25_000, dur - 35_000)
        return min(max(dur * 30 / 100, 25_000), upper)
    }

    /// Effective chorus/climax end position in milliseconds.
    public var effectiveClimaxEndMs: Int64 {
        if climaxStartMs > 0 && climaxEndMs > climaxStartMs + 8_000 {
            return climaxEndMs
        }
        let dur: Int64 = durationMs > 45_000 ? durationMs : 180_000
        let start = effectiveClimaxStartMs
        let maxEnd = max(start + 15_000, dur - 4_000)
        return min(start + 28_000, maxEnd)
    }

    /// Ordered, deduplicated list of playable qualities available for this song.
    public var effectiveQualities: [AudioQuality] {
        if isLocalSong {
            let nativeQ: AudioQuality
            if let actual = actualPlayQuality {
                nativeQ = actual
            } else if isHiRes {
                nativeQ = .hiRes
            } else if isLossless {
                nativeQ = .lossless
            } else if bitrateKbps >= 256 || quality == "320" {
                nativeQ = .high
            } else {
                nativeQ = .standard
            }
            return [nativeQ]
        }
        if !availableQualities.isEmpty {
            return Array(Set(availableQualities)).sorted()
        }
        var result: [AudioQuality] = [.standard]
        if !hash320.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || quality == "320" || isLossless || isHiRes {
            result.append(.high)
        }
        if !hashFlac.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLossless || isHiRes {
            result.append(.lossless)
        }
        if !hashHiRes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isHiRes {
            result.append(.hiRes)
        }
        if let actual = actualPlayQuality, !result.contains(actual) {
            result.append(actual)
        }
        return Array(Set(result)).sorted()
    }

    /// Highest available audio quality tier for this song.
    public var highestQuality: AudioQuality {
        if let best = effectiveQualities.max() {
            return best
        }
        if isHiRes { return .hiRes }
        if isLossless { return .lossless }
        if quality == "320" { return .high }
        return .standard
    }

    /// Resolves the best matching hash for the requested quality with graceful downgrade fallback.
    public func hash(for quality: AudioQuality) -> String {
        func nonBlank(_ candidates: String...) -> String {
            for item in candidates {
                let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            return ""
        }
        switch quality {
        case .viperAtmos, .hiRes:
            return nonBlank(hashHiRes, hashFlac, hash320, hash)
        case .lossless:
            return nonBlank(hashFlac, hash320, hash)
        case .high:
            return nonBlank(hash320, hash)
        case .standard:
            return nonBlank(hash128, mp3Hash128, hash)
        }
    }

    /// All non-empty lowercased track hashes for deduplication across catalogs.
    public var allLowercaseHashes: Set<String> {
        var set = Set<String>()
        for raw in [hash, hash128, mp3Hash128, hash320, hashFlac, hashHiRes] {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !clean.isEmpty {
                set.insert(clean)
            }
        }
        return set
    }

    /// Formatted track duration (`MM:SS`).
    public var durationFormatted: String {
        let totalSeconds = max(0, durationMs) / 1000
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02lld:%02lld", minutes, seconds)
    }

    /// Returns a sanitized copy with audio filename suffixes stripped, `mixSongId` backfilled,
    /// and numeric boundary values clamped.
    public func sanitized() -> Song {
        var copy = self
        let rawMix = mixSongId.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawMix.isEmpty {
            if albumAudioId > 0 {
                copy.mixSongId = String(albumAudioId)
            } else if audioId > 0 {
                copy.mixSongId = String(audioId)
            } else {
                copy.mixSongId = ""
            }
        } else {
            copy.mixSongId = rawMix
        }
        copy.title = stripKnownAudioFileExtension(title)
        copy.quality = quality.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "320" : quality
        copy.durationMs = max(0, durationMs)
        copy.bitrateKbps = max(0, bitrateKbps)
        copy.fileSizeByte = max(0, fileSizeByte)
        copy.fileSize128 = max(0, fileSize128)
        copy.fileSize320 = max(0, fileSize320)
        copy.fileSizeFlac = max(0, fileSizeFlac)
        copy.climaxStartMs = max(0, climaxStartMs)
        copy.climaxEndMs = max(0, climaxEndMs)
        copy.heatLevel = max(0, heatLevel)
        copy.ownerCount = max(0, ownerCount)
        copy.playCount = max(0, playCount)
        copy.sampleRateHz = max(0, sampleRateHz)
        copy.bitDepth = max(0, bitDepth)
        if let gain = replayGainDb, !gain.isFinite {
            copy.replayGainDb = nil
        }
        return copy
    }

    /// Alias mirroring Android `Song.sanitizeFromJson()`.
    public func sanitizeFromJson() -> Song {
        sanitized()
    }
}

// MARK: - Playback Modes & Visual Styles

public enum PlayMode: String, Codable, Hashable, CaseIterable, Sendable {
    case repeatAll = "REPEAT_ALL"
    case repeatOne = "REPEAT_ONE"
    case shuffle = "SHUFFLE"

    public var label: String {
        switch self {
        case .repeatAll: return "列表循环"
        case .repeatOne: return "单曲循环"
        case .shuffle: return "随机播放"
        }
    }

    public func next() -> PlayMode {
        switch self {
        case .repeatAll: return .repeatOne
        case .repeatOne: return .shuffle
        case .shuffle: return .repeatAll
        }
    }
}

public enum CoverStyle: String, Codable, Hashable, CaseIterable, Sendable {
    case vinyl = "VINYL"
    case square = "SQUARE"
    case immersive = "IMMERSIVE"

    public var label: String {
        switch self {
        case .vinyl: return "黑胶封面"
        case .square: return "圆角方形"
        case .immersive: return "沉浸渐变"
        }
    }
}

public enum PlayerBackgroundStyle: String, Codable, Hashable, CaseIterable, Sendable {
    case coverBlur = "COVER_BLUR"
    case fluidAurora = "FLUID_AURORA"
    case rhythmHalo = "RHYTHM_HALO"
    case starlightNebula = "STARLIGHT_NEBULA"

    public var label: String {
        switch self {
        case .coverBlur: return "封面虚化"
        case .fluidAurora: return "流体极光"
        case .rhythmHalo: return "律动光晕"
        case .starlightNebula: return "暗夜星尘"
        }
    }

    public var subtitle: String {
        switch self {
        case .coverBlur: return "柔和色彩弥散"
        case .fluidAurora: return "动态多核流光"
        case .rhythmHalo: return "光环声浪律动"
        case .starlightNebula: return "深邃微光星云"
        }
    }
}

/// Audio session coexistence policy with explicit iOS platform behavior notes.
public enum AudioFocusMode: String, Codable, Hashable, CaseIterable, Sendable {
    case exclusive = "EXCLUSIVE"
    case duck = "DUCK"
    case mix = "MIX"

    public var label: String {
        switch self {
        case .exclusive: return "标准独占（推荐）"
        case .duck: return "压低音量同播（实验）"
        case .mix: return "完全混音同播（实验）"
        }
    }

    public var subtitle: String {
        switch self {
        case .exclusive:
            return "完整享有锁屏卡片、灵动岛与耳机线控；导航语音由系统自动平滑压低"
        case .duck:
            return "与其他应用同播并压低背景音量；受 iOS 限制期间将暂停锁屏与耳机线控"
        case .mix:
            return "与游戏/短视频 100% 原音量同时发声；受 iOS 限制期间将暂停锁屏与耳机线控"
        }
    }

    public var isExperimentalOnIOS: Bool {
        self != .exclusive
    }

    public var iosLimitationNotice: String? {
        switch self {
        case .exclusive:
            return nil
        case .duck, .mix:
            return "开启同播混音实验模式后，iOS 会临时收回锁屏播放卡片、灵动岛播控与耳机线控资格；切回「标准独占」即刻恢复。"
        }
    }
}

// MARK: - Playback Queue, Position & Resolved Source

public struct SavedPlayQueue: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var songs: [Song]
    public var currentIndex: Int
    public var updatedAtMs: Int64
    public var isPersonalFm: Bool
    public var sourceKey: String

    public init(
        id: String,
        title: String,
        songs: [Song],
        currentIndex: Int = 0,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        isPersonalFm: Bool = false,
        sourceKey: String = ""
    ) {
        self.id = id
        self.title = title
        self.songs = songs
        self.currentIndex = currentIndex
        self.updatedAtMs = updatedAtMs
        self.isPersonalFm = isPersonalFm
        self.sourceKey = sourceKey
    }
}

public struct PlaybackPositionSnapshot: Codable, Hashable, Sendable {
    public var positionMs: Int64
    public var durationMs: Int64
    public var bufferedPositionMs: Int64
    public var sampleMonotonicMs: Int64
    public var isPlaying: Bool
    public var playbackSpeed: Float

    public init(
        positionMs: Int64 = 0,
        durationMs: Int64 = 0,
        bufferedPositionMs: Int64 = 0,
        sampleMonotonicMs: Int64 = 0,
        isPlaying: Bool = false,
        playbackSpeed: Float = 1.0
    ) {
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.bufferedPositionMs = bufferedPositionMs
        self.sampleMonotonicMs = sampleMonotonicMs
        self.isPlaying = isPlaying
        self.playbackSpeed = playbackSpeed
    }
}

/// Structured playback state snapshot shared across persistence, audio engine, and UI stores.
public struct PlaybackSnapshot: Codable, Hashable, Sendable {
    public var currentSong: Song?
    public var queue: [Song]
    public var currentIndex: Int
    public var isPlaying: Bool
    public var positionMs: Int64
    public var durationMs: Int64
    public var bufferedPositionMs: Int64
    public var playMode: PlayMode
    public var preferredQuality: AudioQuality
    public var activeQuality: AudioQuality?
    public var playbackSpeed: Float
    public var playbackPitchSemitones: Float
    public var climaxModeEnabled: Bool
    public var accompanyModeEnabled: Bool
    public var audioFocusMode: AudioFocusMode
    public var sleepTimerRemainingSec: Int64
    public var sleepStopAfterCurrentSong: Bool
    public var activeQueueId: String
    public var activeQueueSourceKey: String
    public var isPersonalFmQueue: Bool
    public var updatedAtMs: Int64

    public init(
        currentSong: Song? = nil,
        queue: [Song] = [],
        currentIndex: Int = 0,
        isPlaying: Bool = false,
        positionMs: Int64 = 0,
        durationMs: Int64 = 0,
        bufferedPositionMs: Int64 = 0,
        playMode: PlayMode = .repeatAll,
        preferredQuality: AudioQuality = .high,
        activeQuality: AudioQuality? = nil,
        playbackSpeed: Float = 1.0,
        playbackPitchSemitones: Float = 0.0,
        climaxModeEnabled: Bool = false,
        accompanyModeEnabled: Bool = false,
        audioFocusMode: AudioFocusMode = .exclusive,
        sleepTimerRemainingSec: Int64 = 0,
        sleepStopAfterCurrentSong: Bool = false,
        activeQueueId: String = "",
        activeQueueSourceKey: String = "",
        isPersonalFmQueue: Bool = false,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.currentSong = currentSong
        self.queue = queue
        self.currentIndex = currentIndex
        self.isPlaying = isPlaying
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.bufferedPositionMs = bufferedPositionMs
        self.playMode = playMode
        self.preferredQuality = preferredQuality
        self.activeQuality = activeQuality
        self.playbackSpeed = playbackSpeed
        self.playbackPitchSemitones = playbackPitchSemitones
        self.climaxModeEnabled = climaxModeEnabled
        self.accompanyModeEnabled = accompanyModeEnabled
        self.audioFocusMode = audioFocusMode
        self.sleepTimerRemainingSec = sleepTimerRemainingSec
        self.sleepStopAfterCurrentSong = sleepStopAfterCurrentSong
        self.activeQueueId = activeQueueId
        self.activeQueueSourceKey = activeQueueSourceKey
        self.isPersonalFmQueue = isPersonalFmQueue
        self.updatedAtMs = updatedAtMs
    }
}

/// Resolved audio stream / local file descriptor returned by protocol or local resolvers.
public struct ResolvedPlaybackSource: Codable, Hashable, Sendable {
    public var url: String
    public var actualQuality: AudioQuality
    public var bitrateKbps: Int
    public var fileSizeByte: Int64
    public var climaxStartMs: Int64
    public var climaxEndMs: Int64
    public var isFreePart: Bool
    public var resolvedHash: String
    public var isLocalFile: Bool
    public var cacheKey: String
    public var headers: [String: String]

    public init(
        url: String,
        actualQuality: AudioQuality,
        bitrateKbps: Int = 0,
        fileSizeByte: Int64 = 0,
        climaxStartMs: Int64 = 0,
        climaxEndMs: Int64 = 0,
        isFreePart: Bool = false,
        resolvedHash: String = "",
        isLocalFile: Bool = false,
        cacheKey: String = "",
        headers: [String: String] = [:]
    ) {
        self.url = url
        self.actualQuality = actualQuality
        self.bitrateKbps = bitrateKbps
        self.fileSizeByte = fileSizeByte
        self.climaxStartMs = climaxStartMs
        self.climaxEndMs = climaxEndMs
        self.isFreePart = isFreePart
        self.resolvedHash = resolvedHash
        self.isLocalFile = isLocalFile
        self.cacheKey = cacheKey
        self.headers = headers
    }
}

/// Detailed track technical metadata sheet model.
public struct SongDetailInfo: Codable, Hashable, Sendable {
    public var song: Song
    public var albumName: String
    public var singerName: String
    public var publishTime: String
    public var company: String
    public var audioQuality: String
    public var sampleRate: String
    public var bitRate: String
    public var fileSize: String
    public var fileHash: String

    public init(
        song: Song,
        albumName: String = "",
        singerName: String = "",
        publishTime: String = "",
        company: String = "",
        audioQuality: String = "SQ 无损 (FLAC)",
        sampleRate: String = "44.1 kHz / 16 bit",
        bitRate: String = "920 kbps",
        fileSize: String = "28.5 MB",
        fileHash: String = ""
    ) {
        self.song = song
        self.albumName = albumName
        self.singerName = singerName
        self.publishTime = publishTime
        self.company = company
        self.audioQuality = audioQuality
        self.sampleRate = sampleRate
        self.bitRate = bitRate
        self.fileSize = fileSize
        self.fileHash = fileHash
    }
}
