import AVFoundation
import AVKit
import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Foundation
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Disambiguated Module Style Aliases

/// 明确绑定至 `BreezeDesignSystem.CoverStyle`，避免与 `BreezeCore.CoverStyle` 产生双模块查表歧义。
public typealias PlayerCoverStyle = BreezeDesignSystem.CoverStyle

/// 明确绑定至 `BreezeDesignSystem.PlayerBackgroundStyle`，直接对接 `BreezeAmbientBackgroundView`。
public typealias PlayerStageBackgroundStyle = BreezeDesignSystem.PlayerBackgroundStyle

public extension BreezeDesignSystem.CoverStyle {
    init(coreStyle: BreezeCore.CoverStyle) {
        switch coreStyle {
        case .vinyl: self = .vinyl
        case .square: self = .square
        case .immersive: self = .immersive
        }
    }

    var coreStyle: BreezeCore.CoverStyle {
        switch self {
        case .vinyl: return .vinyl
        case .square: return .square
        case .immersive: return .immersive
        }
    }
}

public extension BreezeDesignSystem.PlayerBackgroundStyle {
    init(coreStyle: BreezeCore.PlayerBackgroundStyle) {
        switch coreStyle {
        case .coverBlur: self = .coverBlur
        case .fluidAurora: self = .fluidAurora
        case .rhythmHalo: self = .rhythmHalo
        case .starlightNebula: self = .nightStardust
        }
    }

    var coreStyle: BreezeCore.PlayerBackgroundStyle {
        switch self {
        case .coverBlur: return .coverBlur
        case .fluidAurora: return .fluidAurora
        case .rhythmHalo: return .rhythmHalo
        case .nightStardust: return .starlightNebula
        }
    }
}

// MARK: - Download Options & External Lyric Sync Snapshot

/// 单曲下载内嵌选项（仅当用户在「权限与隐私中心」手动开启下载开关后可见）。
public struct PlayerDownloadOptions: Hashable, Sendable {
    public var embedHdCover: Bool
    public var embedLyrics: Bool
    public var saveStandaloneLrcFile: Bool
    public var defaultDownloadQuality: AudioQuality
    public var downloadDirectoryHint: String
    public var lyricDirectoryHint: String

    public init(
        embedHdCover: Bool = true,
        embedLyrics: Bool = true,
        saveStandaloneLrcFile: Bool = false,
        defaultDownloadQuality: AudioQuality = .lossless,
        downloadDirectoryHint: String = "文件 / 微风音乐 / Downloads",
        lyricDirectoryHint: String = "文件 / 微风音乐 / Lyrics"
    ) {
        self.embedHdCover = embedHdCover
        self.embedLyrics = embedLyrics
        self.saveStandaloneLrcFile = saveStandaloneLrcFile
        self.defaultDownloadQuality = defaultDownloadQuality
        self.downloadDirectoryHint = downloadDirectoryHint
        self.lyricDirectoryHint = lyricDirectoryHint
    }
}

/// 画中画悬浮歌词、锁屏/蓝牙 AVRCP 歌词与蓝牙延迟校准状态。
public struct PlayerLyricSyncExtras: Hashable, Sendable {
    public var pipFloatingLyricEnabled: Bool
    public var pipPermissionAllowed: Bool
    public var lockScreenAndAvrcpLyricEnabled: Bool
    public var isBluetoothOutputConnected: Bool
    public var isCarBluetoothCompensationActive: Bool

    public init(
        pipFloatingLyricEnabled: Bool = false,
        pipPermissionAllowed: Bool = true,
        lockScreenAndAvrcpLyricEnabled: Bool = true,
        isBluetoothOutputConnected: Bool = false,
        isCarBluetoothCompensationActive: Bool = false
    ) {
        self.pipFloatingLyricEnabled = pipFloatingLyricEnabled
        self.pipPermissionAllowed = pipPermissionAllowed
        self.lockScreenAndAvrcpLyricEnabled = lockScreenAndAvrcpLyricEnabled
        self.isBluetoothOutputConnected = isBluetoothOutputConnected
        self.isCarBluetoothCompensationActive = isCarBluetoothCompensationActive
    }
}

/// 官方在线音效库、热门耳机与品牌适配目录的只读 UI 状态快照。
public struct OfficialEffectCatalogState: Hashable, Sendable {
    public var communityItems: [OfficialSoundEffectItem]
    public var communityTotal: Int
    public var communitySort: Int
    public var communityPage: Int
    public var communityLoading: Bool
    public var commonEarphoneEffect: OfficialSoundEffectItem?
    public var hotEarphoneEffects: [OfficialSoundEffectItem]
    public var earphoneBrands: [OfficialEarphoneBrand]
    public var selectedEarphoneBrandId: Int?
    public var brandModels: [OfficialSoundEffectItem]
    public var earphoneLoading: Bool
    public var brandModelsLoading: Bool
    public var applyingEffectId: String?
    public var errorMessage: String?

    public init(
        communityItems: [OfficialSoundEffectItem] = [],
        communityTotal: Int = 0,
        communitySort: Int = 3,
        communityPage: Int = 0,
        communityLoading: Bool = false,
        commonEarphoneEffect: OfficialSoundEffectItem? = nil,
        hotEarphoneEffects: [OfficialSoundEffectItem] = [],
        earphoneBrands: [OfficialEarphoneBrand] = [],
        selectedEarphoneBrandId: Int? = nil,
        brandModels: [OfficialSoundEffectItem] = [],
        earphoneLoading: Bool = false,
        brandModelsLoading: Bool = false,
        applyingEffectId: String? = nil,
        errorMessage: String? = nil
    ) {
        self.communityItems = communityItems
        self.communityTotal = max(0, communityTotal)
        self.communitySort = communitySort
        self.communityPage = max(0, communityPage)
        self.communityLoading = communityLoading
        self.commonEarphoneEffect = commonEarphoneEffect
        self.hotEarphoneEffects = hotEarphoneEffects
        self.earphoneBrands = earphoneBrands
        self.selectedEarphoneBrandId = selectedEarphoneBrandId
        self.brandModels = brandModels
        self.earphoneLoading = earphoneLoading
        self.brandModelsLoading = brandModelsLoading
        self.applyingEffectId = applyingEffectId
        self.errorMessage = errorMessage
    }

    public var hasMoreCommunity: Bool {
        communityItems.count < communityTotal
    }
}

// MARK: - PlayerStageState (Immutable Value Snapshot)

/// 旗舰播放舞台的完整只读状态快照，供 `MiniPlayerBar`、`NowPlayingSheet`、歌词页及声学工作台统一消费。
public struct PlayerStageState: Hashable, Sendable {
    // 核心曲目与队列
    public var currentSong: Song?
    public var queue: [Song]
    public var currentIndex: Int
    public var recentQueues: [SavedPlayQueue]
    public var activeQueueId: String

    // 播放状态与进度
    public var isPlaying: Bool
    public var isBuffering: Bool
    public var positionMs: Int64
    public var durationMs: Int64
    public var bufferedPositionMs: Int64
    public var playMode: PlayMode

    // 音质、倍速与独立半音变调
    public var currentQualityLabel: String
    public var preferredQuality: AudioQuality
    public var playbackSpeed: Float
    public var pitchSemitones: Float
    public var linkPitchToSpeed: Bool

    // 曲目互动、评论与详情
    public var isFavorite: Bool
    public var commentCount: Int
    public var songDetail: SongDetailInfo?

    // 副歌速刷、KTV 伴奏与睡眠定时
    public var climaxModeEnabled: Bool
    public var climaxUnlockedForCurrentSong: Bool
    public var accompanyModeEnabled: Bool
    public var sleepTimer: SleepTimerState

    // 歌词数据与偏好
    public var lyricData: LyricData
    public var currentLyricIndex: Int
    public var lyricPreferences: LyricDisplayPreferences
    public var lyricSyncExtras: PlayerLyricSyncExtras

    // 视觉舞台样式（横竖屏完全独立持久化）
    public var coverStyle: PlayerCoverStyle
    public var backgroundStyle: PlayerStageBackgroundStyle
    public var landscapeCoverStyle: PlayerCoverStyle
    public var landscapeBackgroundStyle: PlayerStageBackgroundStyle
    public var landscapeImmersiveBackgroundStyle: PlayerStageBackgroundStyle?
    public var dynamicCoverAccentEnabled: Bool

    // 声学引擎、心流白噪音与番茄钟专注舱
    public var audioEffectConfig: AudioEffectConfig
    public var ambientMixerState: AmbientMixerState
    public var focusPodState: FocusPodState

    // 手机端车载座舱声学状态（不替换旗舰播放页，仅驱动顶栏胶囊与座舱声学中心浮层）
    public var isCarModeActive: Bool
    public var carCabinAcousticMode: CarCabinAcousticMode
    public var carState: CarInterconnectState

    // 合规权限开关（下载功能默认关闭且隐藏）
    public var isMusicDownloadEnabled: Bool
    public var isPhotoLibraryAddAllowed: Bool
    public var downloadOptions: PlayerDownloadOptions

    // 当前外部输出路由提示（如蓝牙耳机 / AirPlay / USB DAC）
    public var outputRouteLabel: String

    // USB DAC 源码直连状态 & 酷狗官方在线音效库目录
    public var usbDirectState: UsbDirectAudioState
    public var officialEffectCatalog: OfficialEffectCatalogState

    public init(
        currentSong: Song? = nil,
        queue: [Song] = [],
        currentIndex: Int = 0,
        recentQueues: [SavedPlayQueue] = [],
        activeQueueId: String = "",
        isPlaying: Bool = false,
        isBuffering: Bool = false,
        positionMs: Int64 = 0,
        durationMs: Int64 = 0,
        bufferedPositionMs: Int64 = 0,
        playMode: PlayMode = .repeatAll,
        currentQualityLabel: String = "SQ",
        preferredQuality: AudioQuality = .lossless,
        playbackSpeed: Float = 1.0,
        pitchSemitones: Float = 0.0,
        linkPitchToSpeed: Bool = false,
        isFavorite: Bool = false,
        commentCount: Int = 0,
        songDetail: SongDetailInfo? = nil,
        climaxModeEnabled: Bool = false,
        climaxUnlockedForCurrentSong: Bool = false,
        accompanyModeEnabled: Bool = false,
        sleepTimer: SleepTimerState = SleepTimerState(),
        lyricData: LyricData = .empty,
        currentLyricIndex: Int = -1,
        lyricPreferences: LyricDisplayPreferences = LyricDisplayPreferences(),
        lyricSyncExtras: PlayerLyricSyncExtras = PlayerLyricSyncExtras(),
        coverStyle: PlayerCoverStyle = .vinyl,
        backgroundStyle: PlayerStageBackgroundStyle = .fluidAurora,
        landscapeCoverStyle: PlayerCoverStyle = .vinyl,
        landscapeBackgroundStyle: PlayerStageBackgroundStyle = .fluidAurora,
        landscapeImmersiveBackgroundStyle: PlayerStageBackgroundStyle? = nil,
        dynamicCoverAccentEnabled: Bool = true,
        audioEffectConfig: AudioEffectConfig = AudioEffectConfig(),
        ambientMixerState: AmbientMixerState = AmbientMixerState(),
        focusPodState: FocusPodState = FocusPodState(),
        isCarModeActive: Bool = false,
        carCabinAcousticMode: CarCabinAcousticMode = .driverSweetSpot,
        carState: CarInterconnectState = CarInterconnectState(),
        isMusicDownloadEnabled: Bool = false,
        isPhotoLibraryAddAllowed: Bool = true,
        downloadOptions: PlayerDownloadOptions = PlayerDownloadOptions(),
        outputRouteLabel: String = "立体声扬声器",
        usbDirectState: UsbDirectAudioState = UsbDirectAudioState(),
        officialEffectCatalog: OfficialEffectCatalogState = OfficialEffectCatalogState()
    ) {
        self.currentSong = currentSong
        self.queue = queue
        self.currentIndex = currentIndex
        self.recentQueues = recentQueues
        self.activeQueueId = activeQueueId
        self.isPlaying = isPlaying
        self.isBuffering = isBuffering
        self.positionMs = max(0, positionMs)
        self.durationMs = max(0, durationMs)
        self.bufferedPositionMs = max(0, bufferedPositionMs)
        self.playMode = playMode
        self.currentQualityLabel = currentQualityLabel
        self.preferredQuality = preferredQuality
        self.playbackSpeed = playbackSpeed
        self.pitchSemitones = pitchSemitones
        self.linkPitchToSpeed = linkPitchToSpeed
        self.isFavorite = isFavorite
        self.commentCount = max(0, commentCount)
        self.songDetail = songDetail
        self.climaxModeEnabled = climaxModeEnabled
        self.climaxUnlockedForCurrentSong = climaxUnlockedForCurrentSong
        self.accompanyModeEnabled = accompanyModeEnabled
        self.sleepTimer = sleepTimer
        self.lyricData = lyricData
        self.currentLyricIndex = currentLyricIndex
        self.lyricPreferences = lyricPreferences
        self.lyricSyncExtras = lyricSyncExtras
        self.coverStyle = coverStyle
        self.backgroundStyle = backgroundStyle
        self.landscapeCoverStyle = (landscapeCoverStyle == .square) ? .square : .vinyl
        self.landscapeBackgroundStyle = landscapeBackgroundStyle
        self.landscapeImmersiveBackgroundStyle = landscapeImmersiveBackgroundStyle
        self.dynamicCoverAccentEnabled = dynamicCoverAccentEnabled
        self.audioEffectConfig = audioEffectConfig
        self.ambientMixerState = ambientMixerState
        self.focusPodState = focusPodState
        self.isCarModeActive = isCarModeActive
        self.carCabinAcousticMode = carCabinAcousticMode
        self.carState = carState
        self.isMusicDownloadEnabled = isMusicDownloadEnabled
        self.isPhotoLibraryAddAllowed = isPhotoLibraryAddAllowed
        self.downloadOptions = downloadOptions
        self.outputRouteLabel = outputRouteLabel
        self.usbDirectState = usbDirectState
        self.officialEffectCatalog = officialEffectCatalog
    }

    /// 含手动偏移与蓝牙自动延迟补偿后的有效歌词偏移毫秒数。
    public var effectiveLyricOffsetMs: Int64 {
        lyricPreferences.effectiveOffsetMs(isBluetoothConnected: lyricSyncExtras.isBluetoothOutputConnected)
    }

    /// 实际生效的蓝牙延迟补偿毫秒数（仅在蓝牙已连接且启用补偿时非 0）。
    public var activeBluetoothLyricOffsetMs: Int64 {
        guard lyricPreferences.bluetoothOffsetEnabled && lyricSyncExtras.isBluetoothOutputConnected else {
            return 0
        }
        return min(
            max(lyricPreferences.bluetoothOffsetMs, LyricDisplayPreferences.bluetoothOffsetMinMs),
            LyricDisplayPreferences.bluetoothOffsetMaxMs
        )
    }

    /// 便捷构建当曲详情（当上层暂未拉取完整详情时自动从 `Song` 字段补齐）。
    public func resolvedSongDetail(for song: Song) -> SongDetailInfo {
        if let songDetail, songDetail.song.id == song.id {
            return songDetail
        }
        let qualityText: String
        if song.isLocalSong {
            qualityText = song.localQualityBadgeLabel
        } else if let actual = song.actualPlayQuality {
            qualityText = actual.label
        } else {
            qualityText = song.highestQuality.label
        }
        let sampleText: String
        if song.sampleRateHz > 0 && song.bitDepth > 0 {
            sampleText = String(format: "%.1f kHz / %d bit", Double(song.sampleRateHz) / 1000.0, song.bitDepth)
        } else if song.isHiRes {
            sampleText = "96.0 kHz / 24 bit"
        } else if song.isLossless {
            sampleText = "44.1 kHz / 16 bit"
        } else {
            sampleText = "44.1 kHz / 16 bit"
        }
        let bitrateVal = song.bitrateKbps > 0 ? song.bitrateKbps : (song.actualPlayQuality ?? song.highestQuality).nominalBitrateKbps
        let sizeText: String
        if song.fileSizeByte > 0 {
            sizeText = PlayerFormatting.formatBytes(song.fileSizeByte)
        } else if song.fileSizeFlac > 0 && (song.isLossless || song.isHiRes) {
            sizeText = PlayerFormatting.formatBytes(song.fileSizeFlac)
        } else if song.fileSize320 > 0 {
            sizeText = PlayerFormatting.formatBytes(song.fileSize320)
        } else if song.fileSize128 > 0 {
            sizeText = PlayerFormatting.formatBytes(song.fileSize128)
        } else {
            sizeText = "在线流式缓冲"
        }
        return SongDetailInfo(
            song: song,
            albumName: PlayerFormatting.sanitizeAlbumName(song.album).isEmpty ? "单曲发行" : song.album,
            singerName: song.artist.isEmpty ? "未知歌手" : song.artist,
            publishTime: song.publishDate.isEmpty ? "—" : song.publishDate,
            company: song.isLocalSong ? "本地离线曲库" : "酷狗概念版曲库",
            audioQuality: qualityText,
            sampleRate: sampleText,
            bitRate: "\(bitrateVal) kbps",
            fileSize: sizeText,
            fileHash: song.hash.isEmpty ? song.id : song.hash
        )
    }
}

// MARK: - PlayerStageActions (@MainActor Callback Contract)

/// 旗舰播放舞台全部交互动作闭包契约，由主 App `PlaybackStore` 注入，彻底解耦零循环依赖。
@MainActor
public struct PlayerStageActions {
    // 1. 播控与队列
    public var onTogglePlayPause: @MainActor () -> Void
    public var onPrevious: @MainActor () -> Void
    public var onNext: @MainActor () -> Void
    public var onSeekToMs: @MainActor (Int64) -> Void
    public var onSeekToLyricLine: @MainActor (Int) -> Void
    public var onCyclePlayMode: @MainActor () -> Void
    public var onPlayQueueSong: @MainActor (Song) -> Void
    public var onRemoveFromQueue: @MainActor (Song) -> Void
    public var onClearQueue: @MainActor () -> Void
    public var onMoveQueueItem: @MainActor (_ fromIndex: Int, _ toIndex: Int) -> Void
    public var onSwitchRecentQueue: @MainActor (String) -> Void
    public var onDeleteRecentQueue: @MainActor (String) -> Void

    // 2. 音质、倍速变调、睡眠定时、高潮速刷与 KTV 伴奏
    public var onSelectQuality: @MainActor (AudioQuality) -> Void
    public var onSetPlaybackSpeed: @MainActor (Float) -> Void
    public var onSetPitchSemitones: @MainActor (Float) -> Void
    public var onSetLinkPitchToSpeed: @MainActor (Bool) -> Void
    public var onResetSpeedAndPitch: @MainActor () -> Void
    public var onSetSleepTimer: @MainActor (_ minutes: Int, _ stopAfterCurrentSong: Bool) -> Void
    public var onSetSleepStopAfterCurrentSong: @MainActor (Bool) -> Void
    public var onCancelSleepTimer: @MainActor () -> Void
    public var onToggleClimaxMode: @MainActor () -> Void
    public var onUnlockFullTrack: @MainActor () -> Void
    public var onToggleAccompanyMode: @MainActor () -> Void

    // 3. 歌曲互动与页面导航
    public var onToggleFavorite: @MainActor () -> Void
    public var onAddToPlaylist: @MainActor (Song) -> Void
    public var onOpenComments: @MainActor (Song) -> Void
    public var onOpenArtist: @MainActor (Song, String?) -> Void
    public var onOpenAlbum: @MainActor (Song) -> Void
    public var onShareSong: @MainActor (Song) -> Void
    public var onOpenCarDrivingMode: @MainActor () -> Void
    public var onSetManualCarModeActive: @MainActor (Bool) -> Void
    public var onSelectCarCabinMode: @MainActor (CarCabinAcousticMode) -> Void
    public var onSetCarBluetoothLyricEnabled: @MainActor (Bool) -> Void
    public var onSetCarLyricOffsetMs: @MainActor (Int64) -> Void
    public var onSetCarSmartNavDuckingEnabled: @MainActor (Bool) -> Void
    public var onDisconnectCarSessionTemporarily: @MainActor () -> Void
    public var onOpenCarSettings: @MainActor () -> Void

    // 4. 封面样式、背景样式与智能取色（支持横竖屏独立持久化）
    public var onSelectCoverStyle: @MainActor (PlayerCoverStyle) -> Void
    public var onSelectBackgroundStyle: @MainActor (PlayerStageBackgroundStyle) -> Void
    public var onSelectLandscapeCoverStyle: @MainActor (PlayerCoverStyle) -> Void
    public var onSelectLandscapeBackgroundStyle: @MainActor (PlayerStageBackgroundStyle) -> Void
    public var onSelectLandscapeImmersiveBackgroundStyle: @MainActor (PlayerStageBackgroundStyle?) -> Void
    public var onSetDynamicCoverAccentEnabled: @MainActor (Bool) -> Void

    // 5. 歌词显示偏好与画中画 / AVRCP 歌词
    public var onUpdateLyricPreferences: @MainActor (LyricDisplayPreferences) -> Void
    public var onTogglePipFloatingLyric: @MainActor () -> Void
    public var onSetLockScreenAndAvrcpLyricEnabled: @MainActor (Bool) -> Void

    // 6. 音效、参量均衡器、官方在线音效库、USB 直连、白噪音与番茄钟专注舱
    public var onUpdateAudioEffectConfig: @MainActor (AudioEffectConfig) -> Void
    public var onLoadOfficialCommunityEffects: @MainActor (_ sort: Int, _ loadMore: Bool) -> Void
    public var onLoadOfficialEarphoneCatalog: @MainActor (_ forceRefresh: Bool) -> Void
    public var onSelectOfficialEarphoneBrand: @MainActor (OfficialEarphoneBrand) -> Void
    public var onApplyOfficialSoundEffect: @MainActor (OfficialSoundEffectItem) -> Void
    public var onToggleFavoriteOfficialEffect: @MainActor (OfficialSoundEffectItem) -> Void
    public var onSetUsbDirectEnabled: @MainActor (Bool) -> Void
    public var onRefreshUsbDirectDevices: @MainActor () -> Void
    public var onUpdateAmbientMixerState: @MainActor (AmbientMixerState) -> Void
    public var onApplyAmbientQuickScene: @MainActor (String) -> Void
    public var onSelectFocusPreset: @MainActor (FocusPreset) -> Void
    public var onSetFocusAutoMixAmbient: @MainActor (Bool) -> Void
    public var onSetFocusAutoPlaySceneMusic: @MainActor (Bool) -> Void
    public var onStartFocusPod: @MainActor () -> Void
    public var onStopFocusPod: @MainActor () -> Void

    // 7. 下载触发（仅权限开启时可见）与轻量提示
    public var onDownloadSong: @MainActor (Song, AudioQuality, PlayerDownloadOptions) -> Void
    public var onUpdateDownloadOptions: @MainActor (PlayerDownloadOptions) -> Void
    public var onToast: @MainActor (String) -> Void

    // 8. 高频零重组只读采样闭包（60/120Hz 进度与 3 频段律动能量）
    public var livePositionMsProvider: @MainActor () -> Int64
    public var rhythmEnergyProvider: @MainActor () -> BreezeRhythmEnergySnapshot

    public init(
        onTogglePlayPause: @escaping @MainActor () -> Void = {},
        onPrevious: @escaping @MainActor () -> Void = {},
        onNext: @escaping @MainActor () -> Void = {},
        onSeekToMs: @escaping @MainActor (Int64) -> Void = { _ in },
        onSeekToLyricLine: @escaping @MainActor (Int) -> Void = { _ in },
        onCyclePlayMode: @escaping @MainActor () -> Void = {},
        onPlayQueueSong: @escaping @MainActor (Song) -> Void = { _ in },
        onRemoveFromQueue: @escaping @MainActor (Song) -> Void = { _ in },
        onClearQueue: @escaping @MainActor () -> Void = {},
        onMoveQueueItem: @escaping @MainActor (Int, Int) -> Void = { _, _ in },
        onSwitchRecentQueue: @escaping @MainActor (String) -> Void = { _ in },
        onDeleteRecentQueue: @escaping @MainActor (String) -> Void = { _ in },
        onSelectQuality: @escaping @MainActor (AudioQuality) -> Void = { _ in },
        onSetPlaybackSpeed: @escaping @MainActor (Float) -> Void = { _ in },
        onSetPitchSemitones: @escaping @MainActor (Float) -> Void = { _ in },
        onSetLinkPitchToSpeed: @escaping @MainActor (Bool) -> Void = { _ in },
        onResetSpeedAndPitch: @escaping @MainActor () -> Void = {},
        onSetSleepTimer: @escaping @MainActor (Int, Bool) -> Void = { _, _ in },
        onSetSleepStopAfterCurrentSong: @escaping @MainActor (Bool) -> Void = { _ in },
        onCancelSleepTimer: @escaping @MainActor () -> Void = {},
        onToggleClimaxMode: @escaping @MainActor () -> Void = {},
        onUnlockFullTrack: @escaping @MainActor () -> Void = {},
        onToggleAccompanyMode: @escaping @MainActor () -> Void = {},
        onToggleFavorite: @escaping @MainActor () -> Void = {},
        onAddToPlaylist: @escaping @MainActor (Song) -> Void = { _ in },
        onOpenComments: @escaping @MainActor (Song) -> Void = { _ in },
        onOpenArtist: @escaping @MainActor (Song, String?) -> Void = { _, _ in },
        onOpenAlbum: @escaping @MainActor (Song) -> Void = { _ in },
        onShareSong: @escaping @MainActor (Song) -> Void = { _ in },
        onOpenCarDrivingMode: @escaping @MainActor () -> Void = {},
        onSetManualCarModeActive: @escaping @MainActor (Bool) -> Void = { _ in },
        onSelectCarCabinMode: @escaping @MainActor (CarCabinAcousticMode) -> Void = { _ in },
        onSetCarBluetoothLyricEnabled: @escaping @MainActor (Bool) -> Void = { _ in },
        onSetCarLyricOffsetMs: @escaping @MainActor (Int64) -> Void = { _ in },
        onSetCarSmartNavDuckingEnabled: @escaping @MainActor (Bool) -> Void = { _ in },
        onDisconnectCarSessionTemporarily: @escaping @MainActor () -> Void = {},
        onOpenCarSettings: @escaping @MainActor () -> Void = {},
        onSelectCoverStyle: @escaping @MainActor (PlayerCoverStyle) -> Void = { _ in },
        onSelectBackgroundStyle: @escaping @MainActor (PlayerStageBackgroundStyle) -> Void = { _ in },
        onSelectLandscapeCoverStyle: @escaping @MainActor (PlayerCoverStyle) -> Void = { _ in },
        onSelectLandscapeBackgroundStyle: @escaping @MainActor (PlayerStageBackgroundStyle) -> Void = { _ in },
        onSelectLandscapeImmersiveBackgroundStyle: @escaping @MainActor (PlayerStageBackgroundStyle?) -> Void = { _ in },
        onSetDynamicCoverAccentEnabled: @escaping @MainActor (Bool) -> Void = { _ in },
        onUpdateLyricPreferences: @escaping @MainActor (LyricDisplayPreferences) -> Void = { _ in },
        onTogglePipFloatingLyric: @escaping @MainActor () -> Void = {},
        onSetLockScreenAndAvrcpLyricEnabled: @escaping @MainActor (Bool) -> Void = { _ in },
        onUpdateAudioEffectConfig: @escaping @MainActor (AudioEffectConfig) -> Void = { _ in },
        onLoadOfficialCommunityEffects: @escaping @MainActor (Int, Bool) -> Void = { _, _ in },
        onLoadOfficialEarphoneCatalog: @escaping @MainActor (Bool) -> Void = { _ in },
        onSelectOfficialEarphoneBrand: @escaping @MainActor (OfficialEarphoneBrand) -> Void = { _ in },
        onApplyOfficialSoundEffect: @escaping @MainActor (OfficialSoundEffectItem) -> Void = { _ in },
        onToggleFavoriteOfficialEffect: @escaping @MainActor (OfficialSoundEffectItem) -> Void = { _ in },
        onSetUsbDirectEnabled: @escaping @MainActor (Bool) -> Void = { _ in },
        onRefreshUsbDirectDevices: @escaping @MainActor () -> Void = {},
        onUpdateAmbientMixerState: @escaping @MainActor (AmbientMixerState) -> Void = { _ in },
        onApplyAmbientQuickScene: @escaping @MainActor (String) -> Void = { _ in },
        onSelectFocusPreset: @escaping @MainActor (FocusPreset) -> Void = { _ in },
        onSetFocusAutoMixAmbient: @escaping @MainActor (Bool) -> Void = { _ in },
        onSetFocusAutoPlaySceneMusic: @escaping @MainActor (Bool) -> Void = { _ in },
        onStartFocusPod: @escaping @MainActor () -> Void = {},
        onStopFocusPod: @escaping @MainActor () -> Void = {},
        onDownloadSong: @escaping @MainActor (Song, AudioQuality, PlayerDownloadOptions) -> Void = { _, _, _ in },
        onUpdateDownloadOptions: @escaping @MainActor (PlayerDownloadOptions) -> Void = { _ in },
        onToast: @escaping @MainActor (String) -> Void = { _ in },
        livePositionMsProvider: @escaping @MainActor () -> Int64 = { 0 },
        rhythmEnergyProvider: @escaping @MainActor () -> BreezeRhythmEnergySnapshot = { .idle }
    ) {
        self.onTogglePlayPause = onTogglePlayPause
        self.onPrevious = onPrevious
        self.onNext = onNext
        self.onSeekToMs = onSeekToMs
        self.onSeekToLyricLine = onSeekToLyricLine
        self.onCyclePlayMode = onCyclePlayMode
        self.onPlayQueueSong = onPlayQueueSong
        self.onRemoveFromQueue = onRemoveFromQueue
        self.onClearQueue = onClearQueue
        self.onMoveQueueItem = onMoveQueueItem
        self.onSwitchRecentQueue = onSwitchRecentQueue
        self.onDeleteRecentQueue = onDeleteRecentQueue
        self.onSelectQuality = onSelectQuality
        self.onSetPlaybackSpeed = onSetPlaybackSpeed
        self.onSetPitchSemitones = onSetPitchSemitones
        self.onSetLinkPitchToSpeed = onSetLinkPitchToSpeed
        self.onResetSpeedAndPitch = onResetSpeedAndPitch
        self.onSetSleepTimer = onSetSleepTimer
        self.onSetSleepStopAfterCurrentSong = onSetSleepStopAfterCurrentSong
        self.onCancelSleepTimer = onCancelSleepTimer
        self.onToggleClimaxMode = onToggleClimaxMode
        self.onUnlockFullTrack = onUnlockFullTrack
        self.onToggleAccompanyMode = onToggleAccompanyMode
        self.onToggleFavorite = onToggleFavorite
        self.onAddToPlaylist = onAddToPlaylist
        self.onOpenComments = onOpenComments
        self.onOpenArtist = onOpenArtist
        self.onOpenAlbum = onOpenAlbum
        self.onShareSong = onShareSong
        self.onOpenCarDrivingMode = onOpenCarDrivingMode
        self.onSetManualCarModeActive = onSetManualCarModeActive
        self.onSelectCarCabinMode = onSelectCarCabinMode
        self.onSetCarBluetoothLyricEnabled = onSetCarBluetoothLyricEnabled
        self.onSetCarLyricOffsetMs = onSetCarLyricOffsetMs
        self.onSetCarSmartNavDuckingEnabled = onSetCarSmartNavDuckingEnabled
        self.onDisconnectCarSessionTemporarily = onDisconnectCarSessionTemporarily
        self.onOpenCarSettings = onOpenCarSettings
        self.onSelectCoverStyle = onSelectCoverStyle
        self.onSelectBackgroundStyle = onSelectBackgroundStyle
        self.onSelectLandscapeCoverStyle = onSelectLandscapeCoverStyle
        self.onSelectLandscapeBackgroundStyle = onSelectLandscapeBackgroundStyle
        self.onSelectLandscapeImmersiveBackgroundStyle = onSelectLandscapeImmersiveBackgroundStyle
        self.onSetDynamicCoverAccentEnabled = onSetDynamicCoverAccentEnabled
        self.onUpdateLyricPreferences = onUpdateLyricPreferences
        self.onTogglePipFloatingLyric = onTogglePipFloatingLyric
        self.onSetLockScreenAndAvrcpLyricEnabled = onSetLockScreenAndAvrcpLyricEnabled
        self.onUpdateAudioEffectConfig = onUpdateAudioEffectConfig
        self.onLoadOfficialCommunityEffects = onLoadOfficialCommunityEffects
        self.onLoadOfficialEarphoneCatalog = onLoadOfficialEarphoneCatalog
        self.onSelectOfficialEarphoneBrand = onSelectOfficialEarphoneBrand
        self.onApplyOfficialSoundEffect = onApplyOfficialSoundEffect
        self.onToggleFavoriteOfficialEffect = onToggleFavoriteOfficialEffect
        self.onSetUsbDirectEnabled = onSetUsbDirectEnabled
        self.onRefreshUsbDirectDevices = onRefreshUsbDirectDevices
        self.onUpdateAmbientMixerState = onUpdateAmbientMixerState
        self.onApplyAmbientQuickScene = onApplyAmbientQuickScene
        self.onSelectFocusPreset = onSelectFocusPreset
        self.onSetFocusAutoMixAmbient = onSetFocusAutoMixAmbient
        self.onSetFocusAutoPlaySceneMusic = onSetFocusAutoPlaySceneMusic
        self.onStartFocusPod = onStartFocusPod
        self.onStopFocusPod = onStopFocusPod
        self.onDownloadSong = onDownloadSong
        self.onUpdateDownloadOptions = onUpdateDownloadOptions
        self.onToast = onToast
        self.livePositionMsProvider = livePositionMsProvider
        self.rhythmEnergyProvider = rhythmEnergyProvider
    }
}

// MARK: - PlayerStageViewModelProtocol & PlayerStageBindings

/// 供主 App `PlaybackStore` 直接遵循的协议，零耦合注入播放舞台。
@MainActor
public protocol PlayerStageViewModelProtocol: AnyObject {
    var playerStageState: PlayerStageState { get }
    var playerStageActions: PlayerStageActions { get }
}

/// 统一绑定载体：支持直接构造 (`PlayerStageBindings(state:actions:)`) 或从 `PlayerStageViewModelProtocol` 转换。
@MainActor
public struct PlayerStageBindings {
    public var state: PlayerStageState
    public var actions: PlayerStageActions

    public init(state: PlayerStageState, actions: PlayerStageActions? = nil) {
        self.state = state
        self.actions = actions ?? PlayerStageActions()
    }

    public init(viewModel: any PlayerStageViewModelProtocol) {
        self.state = viewModel.playerStageState
        self.actions = viewModel.playerStageActions
    }
}

// MARK: - Shared Formatting & Language Heuristics (100% Android Parity)

public enum PlayerFormatting {
    /// 格式化毫秒为 `MM:SS`（等宽数字友好）。
    public static func formatDuration(_ ms: Int64) -> String {
        let totalSeconds = max(0, ms) / 1000
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02lld:%02lld", minutes, seconds)
    }

    /// 格式化评论计数：`<1000` 显示精确数字；`1k..9.9k` 保留一位小数；`>=1w` 用 `w` 保留一位小数。
    public static func formatCommentCount(_ count: Int) -> String {
        if count <= 0 { return "" }
        if count < 1_000 { return "\(count)" }
        if count < 10_000 { return String(format: "%.1fk", Double(count) / 1000.0) }
        return String(format: "%.1fw", Double(count) / 10000.0)
    }

    /// 格式化字节数为人类可读 MB / KB 字符串。
    public static func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "—" }
        let mb = Double(bytes) / (1024.0 * 1024.0)
        if mb >= 1.0 {
            return String(format: "%.1f MB", mb)
        }
        let kb = Double(bytes) / 1024.0
        return String(format: "%.0f KB", kb)
    }

    /// 判断当前歌曲是否应展示「译」（外语翻译）按钮：纯中文歌与粤语歌自动隐藏。
    public static func shouldShowTranslationButton(song: Song, lyricData: LyricData) -> Bool {
        let lines = lyricData.lines
        guard !lines.isEmpty, !(song.id.isEmpty && song.title.isEmpty) else { return false }
        let hasAnyTrans = lyricData.hasTranslation || lines.contains { !($0.translation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
        guard hasAnyTrans else { return false }

        var cjkCount = 0
        var kanaHangulCount = 0
        var latinCount = 0
        var otherForeignCount = 0

        for line in lines.prefix(35) {
            for scalar in line.text.unicodeScalars {
                let v = scalar.value
                switch v {
                case 0x3040 ... 0x30FF, 0x31F0 ... 0x31FF, 0xAC00 ... 0xD7AF, 0x1100 ... 0x11FF:
                    kanaHangulCount += 1
                case 0x4E00 ... 0x9FFF:
                    cjkCount += 1
                case 0x0041 ... 0x005A, 0x0061 ... 0x007A:
                    latinCount += 1
                case 0x0400 ... 0x04FF, 0x0E00 ... 0x0E7F:
                    otherForeignCount += 1
                default:
                    break
                }
            }
        }
        if kanaHangulCount > 2 || otherForeignCount > 2 { return true }
        if latinCount > cjkCount * 2 && latinCount > 12 { return true }
        return false
    }

    /// 判断当前歌曲是否应展示「音」（音译注音 / 罗马音 / 粤拼）按钮。
    public static func shouldShowPhoneticButton(song: Song, lyricData: LyricData) -> Bool {
        let lines = lyricData.lines
        guard !lines.isEmpty, !(song.id.isEmpty && song.title.isEmpty) else { return false }
        return lyricData.hasPhonetic || lines.contains { !($0.phonetic?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    }

    /// 过滤占位专辑名，返回真实纯净专辑名。
    public static func sanitizeAlbumName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        if lowered == "未知专辑" || lowered == "单曲" || lowered == "单曲发行" || lowered == "0" {
            return ""
        }
        return trimmed
    }

    /// 拆分多位合作歌手名称（支持 `、` `/` `&` `，` `,` `feat.` `ft.`）。
    public static func parseArtistNames(_ rawArtist: String) -> [String] {
        let trimmed = rawArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let pattern = #"\s*(?:、|/|&|，|,|\b(?:[fF]eat|[fF]t)\b\.?)\s*"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return trimmed == "未知歌手" ? [] : [trimmed]
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        let replaced = regex.stringByReplacingMatches(in: trimmed, range: range, withTemplate: "\u{001F}")
        var seen = Set<String>()
        var result: [String] = []
        for piece in replaced.split(separator: "\u{001F}") {
            let name = String(piece).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && name != "未知歌手" && seen.insert(name).inserted {
                result.append(name)
            }
        }
        return result
    }

    /// 升级酷狗封面缩略图 URL 至指定分辨率（如 `150` / `480` / `720` / `1000`）。
    public static func upgradeCoverURL(_ rawUrl: String, sizeToken: String = "480") -> String {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let httpsUrl = trimmed.replacingOccurrences(of: "http://", with: "https://")
        if httpsUrl.contains("{size}") {
            return httpsUrl.replacingOccurrences(of: "{size}", with: sizeToken)
        }
        let pattern = #"/(100|120|150|165|200|240|300|400|480|720)/"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(httpsUrl.startIndex..., in: httpsUrl)
            let updated = regex.stringByReplacingMatches(in: httpsUrl, range: range, withTemplate: "/\(sizeToken)/")
            if updated != httpsUrl {
                return updated
            }
        }
        return httpsUrl
    }

    /// 构建 1000P → 480P → 400P → 原地址的多级安全封面候选队列。
    public static func buildHdArtworkCandidates(_ rawUrl: String) -> [URL] {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let candidates = [
            upgradeCoverURL(trimmed, sizeToken: "1000"),
            upgradeCoverURL(trimmed, sizeToken: "720"),
            upgradeCoverURL(trimmed, sizeToken: "480"),
            upgradeCoverURL(trimmed, sizeToken: "400"),
            trimmed
        ]
        var seen = Set<String>()
        var urls: [URL] = []
        for str in candidates where !str.isEmpty && seen.insert(str).inserted {
            if let url = URL(string: str) {
                urls.append(url)
            }
        }
        return urls
    }

    /// 格式化半音偏置（如 `+2 半音` / `-3 半音` / `原调`）。
    public static func formatSemitones(_ semitones: Float) -> String {
        let rounded = (semitones * 2.0).rounded() / 2.0
        if abs(rounded) < 0.05 { return "原调 (0 st)" }
        if abs(rounded - rounded.rounded()) < 0.05 {
            return String(format: "%+.0f 半音", rounded)
        }
        return String(format: "%+.1f 半音", rounded)
    }
}

// MARK: - Live Audio Output Route Monitor & Native AirPlay 2 Picker

/// 实时监听 `AVAudioSession` 输出端口路由（蓝牙耳机 / AirPlay / USB DAC / 有线耳机 / 扬声器）。
@Observable
@MainActor
public final class PlayerAudioRouteMonitor {
    public private(set) var routeLabel: String = "立体声扬声器"
    public private(set) var routeSymbolName: String = "hifispeaker.fill"
    public private(set) var isExternalBluetoothOrAirPlay: Bool = false

    @ObservationIgnored
    nonisolated(unsafe) private var routeObserver: NSObjectProtocol?

    public init() {
        refresh()
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    deinit {
        if let observer = routeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func refresh() {
        #if os(iOS)
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard let primary = outputs.first else {
            routeLabel = "立体声扬声器"
            routeSymbolName = "hifispeaker.fill"
            isExternalBluetoothOrAirPlay = false
            return
        }
        let portName = primary.portName.trimmingCharacters(in: .whitespacesAndNewlines)
        switch primary.portType {
        case .airPlay:
            routeLabel = portName.isEmpty ? "AirPlay 2" : "AirPlay · \(String(portName.prefix(12)))"
            routeSymbolName = "airplayaudio"
            isExternalBluetoothOrAirPlay = true
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP:
            routeLabel = portName.isEmpty ? "蓝牙音频" : "蓝牙 · \(String(portName.prefix(12)))"
            routeSymbolName = "headphones"
            isExternalBluetoothOrAirPlay = true
        case .usbAudio:
            routeLabel = portName.isEmpty ? "USB DAC · 高解析" : "USB · \(String(portName.prefix(12)))"
            routeSymbolName = "cable.connector"
            isExternalBluetoothOrAirPlay = true
        case .headphones:
            routeLabel = "Hi-Fi 有线耳机"
            routeSymbolName = "headphones"
            isExternalBluetoothOrAirPlay = false
        case .carAudio:
            routeLabel = portName.isEmpty ? "车载音频直连" : "车载 · \(String(portName.prefix(12)))"
            routeSymbolName = "car.fill"
            isExternalBluetoothOrAirPlay = true
        default:
            routeLabel = "立体声扬声器"
            routeSymbolName = "hifispeaker.fill"
            isExternalBluetoothOrAirPlay = false
        }
        #endif
    }

    /// 返回按界面语言本地化后的音频输出路由显示名称。
    public func displayLabel(isEnglish: Bool) -> String {
        guard isEnglish else { return routeLabel }
        switch routeLabel {
        case "立体声扬声器":
            return "Stereo Speaker"
        case "Hi-Fi 有线耳机":
            return "Wired Headphones"
        case "蓝牙音频":
            return "Bluetooth Audio"
        case "USB DAC · 高解析":
            return "USB DAC · Hi-Res"
        case "车载音频直连":
            return "Car Audio"
        default:
            if routeLabel.hasPrefix("蓝牙 · ") {
                return "BT · " + routeLabel.dropFirst(5)
            }
            if routeLabel.hasPrefix("车载 · ") {
                return "Car · " + routeLabel.dropFirst(5)
            }
            return routeLabel
        }
    }
}

/// 原生 iOS AirPlay 2 / 蓝牙路由一键投射按钮（`AVRoutePickerView` 封装 + `AVRoutePickerViewDelegate` 触觉反馈）。
public struct BreezeAirPlayRoutePickerView: UIViewRepresentable {
    public var tintColor: Color
    public var activeTintColor: Color
    public var onWillBeginPresentingRoutes: (@MainActor () -> Void)?
    public var onDidEndPresentingRoutes: (@MainActor () -> Void)?

    public init(
        tintColor: Color = .white,
        activeTintColor: Color = Color(rgbHex: 0x2B8CFF),
        onWillBeginPresentingRoutes: (@MainActor () -> Void)? = nil,
        onDidEndPresentingRoutes: (@MainActor () -> Void)? = nil
    ) {
        self.tintColor = tintColor
        self.activeTintColor = activeTintColor
        self.onWillBeginPresentingRoutes = onWillBeginPresentingRoutes
        self.onDidEndPresentingRoutes = onDidEndPresentingRoutes
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(
            onWillBeginPresentingRoutes: onWillBeginPresentingRoutes,
            onDidEndPresentingRoutes: onDidEndPresentingRoutes
        )
    }

    public func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: .zero)
        picker.prioritizesVideoDevices = false
        picker.tintColor = UIColor(tintColor)
        picker.activeTintColor = UIColor(activeTintColor)
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = UIColor(tintColor)
        uiView.activeTintColor = UIColor(activeTintColor)
        uiView.delegate = context.coordinator
        context.coordinator.onWillBeginPresentingRoutes = onWillBeginPresentingRoutes
        context.coordinator.onDidEndPresentingRoutes = onDidEndPresentingRoutes
    }

    @MainActor
    public final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onWillBeginPresentingRoutes: (@MainActor () -> Void)?
        var onDidEndPresentingRoutes: (@MainActor () -> Void)?

        init(
            onWillBeginPresentingRoutes: (@MainActor () -> Void)?,
            onDidEndPresentingRoutes: (@MainActor () -> Void)?
        ) {
            self.onWillBeginPresentingRoutes = onWillBeginPresentingRoutes
            self.onDidEndPresentingRoutes = onDidEndPresentingRoutes
            super.init()
        }

        public func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            BreezeHaptics.selection()
            onWillBeginPresentingRoutes?()
        }

        public func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            onDidEndPresentingRoutes?()
        }
    }
}

// MARK: - Cached Artwork Loader (Local File + Remote URL + Memory Cache)

@MainActor
internal final class PlayerArtworkImageCache {
    static let shared = PlayerArtworkImageCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 80
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, for key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key as NSString, cost: max(1, cost))
    }
}

/// 高性能跨曲不闪白封面图片视图：支持本地文件路径、远程酷狗分辨率升级与内存缓存无缝交叠。
public struct PlayerArtworkImage: View {
    public let urlString: String
    public let sizeToken: String
    public let accentColor: Color
    public let placeholderSymbolSize: CGFloat

    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""

    public init(
        urlString: String,
        sizeToken: String = "480",
        accentColor: Color = Color(rgbHex: 0x2B8CFF),
        placeholderSymbolSize: CGFloat = 28
    ) {
        self.urlString = urlString
        self.sizeToken = sizeToken
        self.accentColor = accentColor
        self.placeholderSymbolSize = placeholderSymbolSize
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved: String
        if trimmed.hasPrefix("file://") || trimmed.hasPrefix("/") {
            resolved = trimmed
        } else {
            resolved = PlayerFormatting.upgradeCoverURL(trimmed, sizeToken: sizeToken)
        }
        if !resolved.isEmpty {
            if let cached = PlayerArtworkImageCache.shared.image(for: resolved) {
                _loadedImage = State(initialValue: cached)
                _loadedKey = State(initialValue: resolved)
            } else if resolved.hasPrefix("/") {
                if let img = UIImage(contentsOfFile: resolved) {
                    PlayerArtworkImageCache.shared.store(img, for: resolved)
                    _loadedImage = State(initialValue: img)
                    _loadedKey = State(initialValue: resolved)
                }
            } else if resolved.hasPrefix("file://"), let fileURL = URL(string: resolved) {
                if let img = UIImage(contentsOfFile: fileURL.path) {
                    PlayerArtworkImageCache.shared.store(img, for: resolved)
                    _loadedImage = State(initialValue: img)
                    _loadedKey = State(initialValue: resolved)
                }
            }
        }
    }

    private var resolvedURLString: String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("file://") || trimmed.hasPrefix("/") {
            return trimmed
        }
        return PlayerFormatting.upgradeCoverURL(trimmed, sizeToken: sizeToken)
    }

    public var body: some View {
        let targetKey = resolvedURLString
        ZStack {
            LinearGradient(
                colors: [
                    Color(rgbHex: 0x161D2C),
                    accentColor.opacity(0.28),
                    Color(rgbHex: 0x0F1522)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let image = loadedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity.animation(.easeInOut(duration: 0.24)))
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: placeholderSymbolSize, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
        }
        .clipped()
        .task(id: targetKey) {
            guard !targetKey.isEmpty else {
                loadedImage = nil
                loadedKey = ""
                return
            }
            if targetKey == loadedKey, loadedImage != nil {
                return
            }
            if let cached = PlayerArtworkImageCache.shared.image(for: targetKey) {
                loadedImage = cached
                loadedKey = targetKey
                return
            }
            if let fetched = await Self.loadImage(from: targetKey) {
                guard !Task.isCancelled else { return }
                PlayerArtworkImageCache.shared.store(fetched, for: targetKey)
                withAnimation(.easeInOut(duration: 0.22)) {
                    loadedImage = fetched
                    loadedKey = targetKey
                }
            }
        }
    }

    internal static func loadImage(from urlString: String) async -> UIImage? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("/") {
            return await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: trimmed)
            }.value
        }

        guard let url = URL(string: trimmed) else { return nil }
        if url.isFileURL {
            return await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                return UIImage(data: data)
            }.value
        }

        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .returnCacheDataElseLoad
            request.timeoutInterval = 12
            request.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
                return nil
            }
            return await Task.detached(priority: .userInitiated) {
                UIImage(data: data)
            }.value
        } catch {
            return nil
        }
    }
}

// MARK: - Shared Custom Plump Vector Glyphs (Consistent Across MiniBar & Full Stage)

/// 连续平滑变形播放/暂停矢量图元（`morph`: `0` = 圆润播放三角, `1` = 圆润双竖暂停杠）。
public struct PlayerPlayPauseMorphGlyph: View {
    public var isPlaying: Bool
    public var color: Color
    public var size: CGFloat

    public init(isPlaying: Bool, color: Color = .white, size: CGFloat = 18) {
        self.isPlaying = isPlaying
        self.color = color
        self.size = size
    }

    public var body: some View {
        MorphingCanvas(morph: isPlaying ? 1.0 : 0.0, color: color)
            .frame(width: size, height: size)
            .animation(BreezeMotion.expressiveMicro, value: isPlaying)
    }

    private struct MorphingCanvas: View, Animatable {
        var morph: Double
        let color: Color

        var animatableData: Double {
            get { morph }
            set { morph = newValue }
        }

        var body: some View {
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let m = min(max(morph, 0), 1)
                let scaleBounce = 1.0 - 0.07 * sin(m * .pi)

                context.translateBy(x: w * 0.5, y: h * 0.5)
                context.scaleBy(x: scaleBounce, y: scaleBounce)
                context.translateBy(x: -w * 0.5, y: -h * 0.5)

                if m < 0.5 {
                    let t = m * 2.0
                    let playAlpha = 1.0 - t
                    let path = plumpTrianglePath(in: CGRect(x: w * 0.14, y: h * 0.08, width: w * 0.78, height: h * 0.84))
                    context.opacity = playAlpha
                    context.fill(path, with: .color(color))
                }
                if m > 0.15 {
                    let t = min(max((m - 0.15) / 0.85, 0), 1)
                    let barW = w * 0.25
                    let barH = h * (0.56 + 0.24 * t)
                    let topY = (h - barH) * 0.5
                    let spread = w * (0.14 + 0.08 * t)
                    let leftRect = CGRect(x: w * 0.5 - spread - barW * 0.5, y: topY, width: barW, height: barH)
                    let rightRect = CGRect(x: w * 0.5 + spread - barW * 0.5, y: topY, width: barW, height: barH)
                    context.opacity = t
                    context.fill(Path(roundedRect: leftRect, cornerRadius: barW * 0.45), with: .color(color))
                    context.fill(Path(roundedRect: rightRect, cornerRadius: barW * 0.45), with: .color(color))
                }
            }
        }

        private func plumpTrianglePath(in rect: CGRect) -> Path {
            let p1 = CGPoint(x: rect.minX + rect.width * 0.10, y: rect.minY + rect.height * 0.06)
            let p2 = CGPoint(x: rect.maxX - rect.width * 0.04, y: rect.midY)
            let p3 = CGPoint(x: rect.minX + rect.width * 0.10, y: rect.maxY - rect.height * 0.06)
            let radius = min(rect.width, rect.height) * 0.16
            var path = Path()
            path.move(to: CGPoint(x: (p1.x + p3.x) * 0.5, y: (p1.y + p3.y) * 0.5))
            path.addArc(tangent1End: p1, tangent2End: p2, radius: radius)
            path.addArc(tangent1End: p2, tangent2End: p3, radius: radius)
            path.addArc(tangent1End: p3, tangent2End: p1, radius: radius)
            path.closeSubpath()
            return path
        }
    }
}

/// 单行长文本柔和跑马灯视图：超宽时自动慢速循环滚动，未超宽则静止居中/居左对齐且 0 FPS 耗电。
public struct BreezeMarqueeText: View {
    public let text: String
    public let font: Font
    public let color: Color
    public let alignment: Alignment
    public let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var phaseOffset: CGFloat = 0

    private let gapWidth: CGFloat = 44

    public init(
        text: String,
        font: Font,
        color: Color,
        alignment: Alignment = .center,
        isActive: Bool = true
    ) {
        self.text = text
        self.font = font
        self.color = color
        self.alignment = alignment
        self.isActive = isActive
    }

    private var shouldScroll: Bool {
        isActive
            && !reduceMotion
            && !ProcessInfo.processInfo.arguments.contains("-BreezeUITestMode")
            && textWidth > containerWidth + 4
            && containerWidth > 10
    }

    public var body: some View {
        GeometryReader { proxy in
            let availableW = proxy.size.width
            ZStack(alignment: shouldScroll ? .leading : alignment) {
                if shouldScroll {
                    HStack(spacing: gapWidth) {
                        labelText
                        labelText
                    }
                    .offset(x: phaseOffset)
                } else {
                    labelText
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(width: availableW, height: proxy.size.height, alignment: shouldScroll ? .leading : alignment)
            .clipped()
            .background(
                labelText
                    .fixedSize(horizontal: true, vertical: false)
                    .background(
                        GeometryReader { textProxy in
                            Color.clear
                                .onAppear {
                                    textWidth = textProxy.size.width
                                    containerWidth = availableW
                                }
                                .onChange(of: text) { _, _ in
                                    textWidth = textProxy.size.width
                                }
                                .onChange(of: availableW) { _, newW in
                                    containerWidth = newW
                                }
                        }
                    )
                    .hidden()
            )
        }
        .frame(height: 28)
        .task(id: "\(text)_\(shouldScroll)_\(Int(textWidth))") {
            phaseOffset = 0
            guard shouldScroll else { return }
            let travel = textWidth + gapWidth
            let duration = max(4.0, Double(travel) / 28.0)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                guard !Task.isCancelled else { break }
                withAnimation(.linear(duration: duration)) {
                    phaseOffset = -travel
                }
                try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000) + 120_000_000)
                guard !Task.isCancelled else { break }
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    phaseOffset = 0
                }
            }
        }
    }

    private var labelText: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .fixedSize(horizontal: true, vertical: false)
    }
}
