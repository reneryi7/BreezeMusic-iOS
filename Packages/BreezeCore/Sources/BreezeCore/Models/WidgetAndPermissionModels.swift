import Foundation

// MARK: - Widget Models (Shared via App Groups between App and BreezeWidgets)

public enum BreezeWidgetStyle: String, Codable, Hashable, CaseIterable, Sendable {
    case liquidEditorial = "LIQUID_EDITORIAL"
    case watercolorGallery = "WATERCOLOR_GALLERY"

    public var label: String {
        switch self {
        case .liquidEditorial: return "液态杂志"
        case .watercolorGallery: return "轻盈水彩画廊"
        }
    }

    public var shortLabel: String {
        switch self {
        case .liquidEditorial: return "液态杂志"
        case .watercolorGallery: return "水彩画廊"
        }
    }

    public var subtitle: String {
        switch self {
        case .liquidEditorial:
            return "全出血海报 · 流体柔雾玻璃 · 4×4 纯音乐自动居中大封面"
        case .watercolorGallery:
            return "宣纸水彩云团 · 倾角明信片叠卡 · 4×4 诗意大字引号歌词"
        }
    }

    public static func fromPersistedName(_ raw: String?) -> BreezeWidgetStyle {
        let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        switch clean {
        case "WATERCOLOR_GALLERY", "WATERCOLOR_STACK":
            return .watercolorGallery
        case "LIQUID_EDITORIAL", "AURORA_COVER", "VINYL_SLEEVE":
            return .liquidEditorial
        default:
            return .liquidEditorial
        }
    }
}

public enum BreezeWidgetThemeMode: String, Codable, Hashable, CaseIterable, Sendable {
    case followApp = "FOLLOW_APP"
    case followSystem = "FOLLOW_SYSTEM"
    case darkAbyss = "DARK_ABYSS"
    case lightWatercolor = "LIGHT_WATERCOLOR"

    public var label: String {
        switch self {
        case .followApp: return "跟随应用"
        case .followSystem: return "跟随系统"
        case .darkAbyss: return "幽邃微蓝"
        case .lightWatercolor: return "清透浅雾"
        }
    }

    public var subtitle: String {
        switch self {
        case .followApp: return "随微风主题在幽邃微蓝与水彩浸润间自动切换"
        case .followSystem: return "自动随手机系统深浅色切换，无缝融入系统桌面卡片"
        case .darkAbyss: return "深海暗夜基底，透出克制微蓝光感"
        case .lightWatercolor: return "洁净宣纸/冰雾悬浮卡配柔和水彩微晕"
        }
    }

    public static func fromPersistedName(_ raw: String?) -> BreezeWidgetThemeMode {
        let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        return BreezeWidgetThemeMode(rawValue: clean) ?? .followApp
    }
}

public enum BreezeWidgetSizeFamily: String, Codable, Hashable, CaseIterable, Sendable {
    case small2x2 = "SMALL_2X2"
    case medium4x2 = "MEDIUM_4X2"
    case large4x4 = "LARGE_4X4"
    case lockScreenRectangular = "LOCK_RECTANGULAR"
    case lockScreenCircular = "LOCK_CIRCULAR"

    public var label: String {
        switch self {
        case .small2x2: return "海报方卡"
        case .medium4x2: return "杂志宽卡"
        case .large4x4: return "全景歌词台"
        case .lockScreenRectangular: return "锁屏矩形卡"
        case .lockScreenCircular: return "锁屏识曲圆标"
        }
    }

    public var gridSpec: String {
        switch self {
        case .small2x2: return "2×2"
        case .medium4x2: return "4×2"
        case .large4x4: return "4×4"
        case .lockScreenRectangular: return "锁屏宽条"
        case .lockScreenCircular: return "锁屏圆标"
        }
    }
}

public struct BreezeWidgetConfig: Codable, Hashable, Sendable {
    public static let minBackgroundAlpha: Float = 0.35
    public static let maxBackgroundAlpha: Float = 1.0

    public var style: BreezeWidgetStyle
    public var themeMode: BreezeWidgetThemeMode
    public var dynamicCoverColor: Bool
    public var backgroundAlpha: Float
    public var showLyric: Bool
    public var showQualityBadge: Bool
    public var showProgressBar: Bool

    public init(
        style: BreezeWidgetStyle = .liquidEditorial,
        themeMode: BreezeWidgetThemeMode = .followApp,
        dynamicCoverColor: Bool = true,
        backgroundAlpha: Float = 0.94,
        showLyric: Bool = true,
        showQualityBadge: Bool = true,
        showProgressBar: Bool = false
    ) {
        self.style = style
        self.themeMode = themeMode
        self.dynamicCoverColor = dynamicCoverColor
        self.backgroundAlpha = min(max(backgroundAlpha, Self.minBackgroundAlpha), Self.maxBackgroundAlpha)
        self.showLyric = showLyric
        self.showQualityBadge = showQualityBadge
        self.showProgressBar = showProgressBar
    }

    public var sanitizedBackgroundAlpha: Float {
        min(max(backgroundAlpha, Self.minBackgroundAlpha), Self.maxBackgroundAlpha)
    }
}

public struct BreezeWidgetPreset: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var tagline: String
    public var config: BreezeWidgetConfig

    public init(id: String, label: String, tagline: String, config: BreezeWidgetConfig) {
        self.id = id
        self.label = label
        self.tagline = tagline
        self.config = config
    }

    /// The 5 curated Breeze Widget Studio presets aligned with Android v1.6.1.
    public static let allPresets: [BreezeWidgetPreset] = [
        BreezeWidgetPreset(
            id: "frost_editorial",
            label: "冰雾杂志",
            tagline: "跟随系统 · 动态取色",
            config: BreezeWidgetConfig(
                style: .liquidEditorial,
                themeMode: .followSystem,
                dynamicCoverColor: true,
                backgroundAlpha: 0.94,
                showLyric: true,
                showQualityBadge: true
            )
        ),
        BreezeWidgetPreset(
            id: "midnight_poster",
            label: "暗夜海报",
            tagline: "深邃丝绒 · 高对比",
            config: BreezeWidgetConfig(
                style: .liquidEditorial,
                themeMode: .darkAbyss,
                dynamicCoverColor: true,
                backgroundAlpha: 0.96,
                showLyric: true,
                showQualityBadge: true
            )
        ),
        BreezeWidgetPreset(
            id: "paper_gallery",
            label: "宣纸水彩",
            tagline: "浅色桌搭 · 明信片",
            config: BreezeWidgetConfig(
                style: .watercolorGallery,
                themeMode: .lightWatercolor,
                dynamicCoverColor: true,
                backgroundAlpha: 0.96,
                showLyric: true,
                showQualityBadge: true
            )
        ),
        BreezeWidgetPreset(
            id: "mist_translucent",
            label: "清透浮雾",
            tagline: "轻盈透壁纸 · 极简",
            config: BreezeWidgetConfig(
                style: .liquidEditorial,
                themeMode: .followApp,
                dynamicCoverColor: true,
                backgroundAlpha: 0.72,
                showLyric: true,
                showQualityBadge: false
            )
        ),
        BreezeWidgetPreset(
            id: "sunset_postcard",
            label: "晚霞诗笺",
            tagline: "暖调水彩 · 暗夜墨韵",
            config: BreezeWidgetConfig(
                style: .watercolorGallery,
                themeMode: .darkAbyss,
                dynamicCoverColor: false,
                backgroundAlpha: 0.92,
                showLyric: true,
                showQualityBadge: false
            )
        )
    ]
}

/// Lightweight playback snapshot persisted to the shared App Groups container for WidgetKit & Live Activities.
public struct WidgetPlaybackSnapshot: Codable, Hashable, Sendable {
    public static let defaultIdleTitle = "微风音乐"
    public static let defaultIdleSubtitle = "耳畔微风起 · 轻点开启无损听歌"
    public static let defaultIdleLyric = "轻触封面进入全屏沉浸播放"

    public var songId: String
    public var title: String
    public var artist: String
    public var album: String
    public var coverUrl: String
    public var cachedCoverRelativePath: String
    public var nextCoverUrl1: String
    public var nextCoverUrl2: String
    public var qualityBadge: String
    public var isPlaying: Bool
    public var isFavorite: Bool
    public var playMode: PlayMode
    public var prevLyric: String
    public var currentLyric: String
    public var nextLyric: String
    public var lyricTranslation: String
    public var positionMs: Int64
    public var durationMs: Int64
    public var isLocalSong: Bool
    public var localUri: String
    public var coverPrimaryHex: UInt32?
    public var coverSecondaryHex: UInt32?
    public var updatedAtMs: Int64

    public init(
        songId: String = "",
        title: String = WidgetPlaybackSnapshot.defaultIdleTitle,
        artist: String = WidgetPlaybackSnapshot.defaultIdleSubtitle,
        album: String = "",
        coverUrl: String = "",
        cachedCoverRelativePath: String = "",
        nextCoverUrl1: String = "",
        nextCoverUrl2: String = "",
        qualityBadge: String = "",
        isPlaying: Bool = false,
        isFavorite: Bool = false,
        playMode: PlayMode = .repeatAll,
        prevLyric: String = "",
        currentLyric: String = "",
        nextLyric: String = "",
        lyricTranslation: String = "",
        positionMs: Int64 = 0,
        durationMs: Int64 = 0,
        isLocalSong: Bool = false,
        localUri: String = "",
        coverPrimaryHex: UInt32? = nil,
        coverSecondaryHex: UInt32? = nil,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.songId = songId
        self.title = title
        self.artist = artist
        self.album = album
        self.coverUrl = coverUrl
        self.cachedCoverRelativePath = cachedCoverRelativePath
        self.nextCoverUrl1 = nextCoverUrl1
        self.nextCoverUrl2 = nextCoverUrl2
        self.qualityBadge = qualityBadge
        self.isPlaying = isPlaying
        self.isFavorite = isFavorite
        self.playMode = playMode
        self.prevLyric = prevLyric
        self.currentLyric = currentLyric
        self.nextLyric = nextLyric
        self.lyricTranslation = lyricTranslation
        self.positionMs = max(0, positionMs)
        self.durationMs = max(0, durationMs)
        self.isLocalSong = isLocalSong
        self.localUri = localUri
        self.coverPrimaryHex = coverPrimaryHex
        self.coverSecondaryHex = coverSecondaryHex
        self.updatedAtMs = updatedAtMs
    }

    public var hasActiveSong: Bool {
        !songId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || (!title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title != Self.defaultIdleTitle)
    }

    public var progressFraction: Float {
        guard durationMs > 0 else { return 0 }
        return min(max(Float(positionMs) / Float(durationMs), 0), 1)
    }

    public static func resolveSongQualityBadge(_ song: Song) -> String {
        if song.isLocalSong {
            return song.localQualityBadgeLabel
        }
        if song.isHiRes || song.actualPlayQuality?.shortBadge == "Hi-Res" {
            return "Hi-Res"
        }
        if song.isLossless || song.actualPlayQuality?.shortBadge == "SQ" {
            return "SQ"
        }
        if song.quality == "320" || song.actualPlayQuality?.shortBadge == "320K" {
            return "HQ"
        }
        return ""
    }

    public static func fromSong(
        _ song: Song?,
        nextSong1: Song? = nil,
        nextSong2: Song? = nil,
        isPlaying: Bool = false,
        isFavorite: Bool = false,
        playMode: PlayMode = .repeatAll,
        prevLyric: String = "",
        currentLyric: String = "",
        nextLyric: String = "",
        lyricTranslation: String = "",
        positionMs: Int64 = 0,
        durationMs: Int64? = nil,
        cachedCoverRelativePath: String = "",
        coverPrimaryHex: UInt32? = nil,
        coverSecondaryHex: UInt32? = nil
    ) -> WidgetPlaybackSnapshot {
        guard let song else {
            return WidgetPlaybackSnapshot(isPlaying: false, playMode: playMode)
        }
        let cleanTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        return WidgetPlaybackSnapshot(
            songId: song.id,
            title: cleanTitle.isEmpty ? defaultIdleTitle : cleanTitle,
            artist: cleanArtist.isEmpty ? "未知歌手" : cleanArtist,
            album: song.album,
            coverUrl: song.coverUrl,
            cachedCoverRelativePath: cachedCoverRelativePath,
            nextCoverUrl1: nextSong1?.coverUrl ?? "",
            nextCoverUrl2: nextSong2?.coverUrl ?? "",
            qualityBadge: resolveSongQualityBadge(song),
            isPlaying: isPlaying,
            isFavorite: isFavorite,
            playMode: playMode,
            prevLyric: prevLyric,
            currentLyric: currentLyric,
            nextLyric: nextLyric,
            lyricTranslation: lyricTranslation,
            positionMs: max(0, positionMs),
            durationMs: max(0, durationMs ?? song.durationMs),
            isLocalSong: song.isLocalSong,
            localUri: song.localUri,
            coverPrimaryHex: coverPrimaryHex,
            coverSecondaryHex: coverSecondaryHex
        )
    }
}

// MARK: - iOS Transparent Privacy & Capability Permission Center (8 Items)

/// The 8 transparent iOS privacy and capability controls displayed in Privacy & Permission Center.
/// Music download & lyric save (`musicDownloadAndLyricSave`) is disabled and hidden by default for compliance.
public enum AppPermissionType: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case networkAccess = "perm_network_access"
    case microphoneRecognition = "perm_microphone_recognition"
    case photoLibraryAdd = "perm_photo_library_add"
    case localFilesAndBookmarks = "perm_local_files_and_bookmarks"
    case pipFloatingLyric = "perm_pip_floating_lyric"
    case backgroundPlaybackAndVip = "perm_background_playback_and_vip"
    case clipboardSmartDetect = "perm_clipboard_smart_detect"
    case musicDownloadAndLyricSave = "perm_music_download_and_lyric_save"

    public var id: String { rawValue }
    public var key: String { rawValue }

    public var defaultEnabled: Bool {
        self != .musicDownloadAndLyricSave
    }

    public var title: String {
        switch self {
        case .networkAccess:
            return "网络访问与蜂窝省流"
        case .microphoneRecognition:
            return "麦克风拾音（听歌识曲）"
        case .photoLibraryAdd:
            return "相册保存（仅添加权限）"
        case .localFilesAndBookmarks:
            return "本地文件与外部目录书签"
        case .pipFloatingLyric:
            return "画中画悬浮歌词"
        case .backgroundPlaybackAndVip:
            return "后台播放与 VIP 续期保活"
        case .clipboardSmartDetect:
            return "剪贴板智能口令探测"
        case .musicDownloadAndLyricSave:
            return "音乐下载与歌词保存"
        }
    }

    public var badge: String {
        switch self {
        case .networkAccess: return "核心通信"
        case .microphoneRecognition: return "听歌识曲"
        case .photoLibraryAdd: return "仅添加写入"
        case .localFilesAndBookmarks: return "本地曲库"
        case .pipFloatingLyric: return "画中画歌词"
        case .backgroundPlaybackAndVip: return "后台守护"
        case .clipboardSmartDetect: return "零弹窗探测"
        case .musicDownloadAndLyricSave: return "默认隐藏 · 手动开启"
        }
    }

    public var iosFrameworkCapability: String {
        switch self {
        case .networkAccess:
            return "URLSession · NWPathMonitor"
        case .microphoneRecognition:
            return "NSMicrophoneUsageDescription · AVAudioSession(.measurement)"
        case .photoLibraryAdd:
            return "NSPhotoLibraryAddUsageDescription · PHPhotoLibrary"
        case .localFilesAndBookmarks:
            return "Files 共享目录 · Security-Scoped Bookmarks"
        case .pipFloatingLyric:
            return "AVPictureInPictureController · AVSampleBufferDisplayLayer"
        case .backgroundPlaybackAndVip:
            return "UIBackgroundModes(audio/fetch) · BGAppRefreshTask · AppIntents"
        case .clipboardSmartDetect:
            return "UIPasteboard.detectPatterns · UIPasteControl"
        case .musicDownloadAndLyricSave:
            return "Documents/Downloads 音频与 .lrc 保存（开启后显示下载入口）"
        }
    }

    public var purposeDescription: String {
        switch self {
        case .networkAccess:
            return "用于直接连接酷狗概念版服务加载在线曲目、逐字双语歌词、高清封面与评论，并实时感知 Wi-Fi 与蜂窝状态以执行省流策略。"
        case .microphoneRecognition:
            return "仅在您主动进入「听歌识曲」并点击开始识别时，临时采集 3–12 秒环境音频片段用于匹配正在播放的歌曲。"
        case .photoLibraryAdd:
            return "用于将 2K 歌词海报、1000P 高清专辑封面、歌手头像及登录二维码保存至系统相册。"
        case .localFilesAndBookmarks:
            return "用于扫描系统「文件」App 微风音乐目录及您通过目录选择器授权的本地/外接存储文件夹，离线识别无损音频与歌词。"
        case .pipFloatingLyric:
            return "用于在切回桌面或浏览其他 App 时，通过 iOS 原生画中画窗口悬浮呈现 60fps 逐字流光双语歌词。"
        case .backgroundPlaybackAndVip:
            return "用于保持锁屏与后台音频持续解码不断流，并在系统允许的后台刷新时机静默执行每日 VIP 续期。"
        case .clipboardSmartDetect:
            return "应用回到前台时采用 iOS 零弹窗模式探测剪贴板是否包含音乐链接，仅在您点击原生粘贴按钮后读取并解析分享口令。"
        case .musicDownloadAndLyricSave:
            return "打开此开关后，设置页将显示「下载」管理入口，歌曲更多菜单与播放页也会开放单曲多音质下载、内嵌高清封面/歌词及保存独立 .lrc 歌词文件能力。"
        }
    }

    public var privacyCommitment: String {
        switch self {
        case .networkAccess:
            return "应用直连官方音乐服务，不经过任何第三方中转服务器，绝不收集或上传您的个人隐私。"
        case .microphoneRecognition:
            return "采集的 8kHz PCM 片段仅驻留内存（上限 192KB）用于当次识曲，绝不落盘；结束或离页立即释放麦克风。"
        case .photoLibraryAdd:
            return "仅申请最小「仅添加」写入权限，绝不申请读取或扫描您系统相册中的任何私人照片。"
        case .localFilesAndBookmarks:
            return "全部元数据解析与本地歌单管理均在设备端离线完成，严禁将本地音频文件或目录清单上传云端。"
        case .pipFloatingLyric:
            return "仅在您主动开启画中画歌词时渲染歌词画布，绝不录屏或读取其他应用界面内容。"
        case .backgroundPlaybackAndVip:
            return "后台运行严格限定于音频播放与每日 VIP 签到，绝不执行无关后台追踪或广告唤醒。"
        case .clipboardSmartDetect:
            return "绝不在前台静默直接读取剪贴板明文，零系统弹窗打扰，亦不留存或上传非音乐链接内容。"
        case .musicDownloadAndLyricSave:
            return "出于合规与精简原则，下载入口默认隐藏关闭；仅在您主动开启该开关后才展示并开放下载功能。"
        }
    }

    public var disabledImpactDescription: String {
        switch self {
        case .networkAccess:
            return "关闭后进入纯离线模式：仅可收听本地曲库与已缓存歌曲，暂停在线搜索、发现与评论加载。"
        case .microphoneRecognition:
            return "关闭后听歌识曲无法调用麦克风拾音（历史识曲记录仍可正常浏览）。"
        case .photoLibraryAdd:
            return "关闭后无法将歌词海报、高清封面或登录二维码写入系统相册（仍可通过系统分享发送）。"
        case .localFilesAndBookmarks:
            return "关闭后将暂停扫描与导入新的本地音乐或歌词目录（已扫描曲目仍可正常播放）。"
        case .pipFloatingLyric:
            return "关闭后将立即停止并禁止启动画中画悬浮歌词窗口。"
        case .backgroundPlaybackAndVip:
            return "关闭后将停用每日自动领 VIP 与后台续期任务。"
        case .clipboardSmartDetect:
            return "关闭后回到应用时不再探测剪贴板中的酷狗音乐链接（仍可通过系统「分享 → 微风音乐」导入）。"
        case .musicDownloadAndLyricSave:
            return "关闭后，设置页的「下载」入口及歌曲菜单、播放页中的下载按钮均自动隐藏停用。"
        }
    }
}

public struct SystemPermissionGrantStatus: Codable, Hashable, Sendable {
    public var statusLabel: String
    public var isSystemGranted: Bool
    public var actionButtonLabel: String?

    public init(statusLabel: String, isSystemGranted: Bool, actionButtonLabel: String? = nil) {
        self.statusLabel = statusLabel
        self.isSystemGranted = isSystemGranted
        self.actionButtonLabel = actionButtonLabel
    }
}

public struct AppPermissionState: Codable, Hashable, Sendable {
    public var networkAccessEnabled: Bool
    public var microphoneRecognitionEnabled: Bool
    public var photoLibraryAddEnabled: Bool
    public var localFilesAndBookmarksEnabled: Bool
    public var pipFloatingLyricEnabled: Bool
    public var backgroundPlaybackAndVipEnabled: Bool
    public var clipboardSmartDetectEnabled: Bool
    /// Disabled and hidden by default for compliance; must be explicitly enabled by the user.
    public var musicDownloadAndLyricSaveEnabled: Bool

    public init(
        networkAccessEnabled: Bool = true,
        microphoneRecognitionEnabled: Bool = true,
        photoLibraryAddEnabled: Bool = true,
        localFilesAndBookmarksEnabled: Bool = true,
        pipFloatingLyricEnabled: Bool = true,
        backgroundPlaybackAndVipEnabled: Bool = true,
        clipboardSmartDetectEnabled: Bool = true,
        musicDownloadAndLyricSaveEnabled: Bool = false
    ) {
        self.networkAccessEnabled = networkAccessEnabled
        self.microphoneRecognitionEnabled = microphoneRecognitionEnabled
        self.photoLibraryAddEnabled = photoLibraryAddEnabled
        self.localFilesAndBookmarksEnabled = localFilesAndBookmarksEnabled
        self.pipFloatingLyricEnabled = pipFloatingLyricEnabled
        self.backgroundPlaybackAndVipEnabled = backgroundPlaybackAndVipEnabled
        self.clipboardSmartDetectEnabled = clipboardSmartDetectEnabled
        self.musicDownloadAndLyricSaveEnabled = musicDownloadAndLyricSaveEnabled
    }

    public func isEnabled(_ type: AppPermissionType) -> Bool {
        switch type {
        case .networkAccess: return networkAccessEnabled
        case .microphoneRecognition: return microphoneRecognitionEnabled
        case .photoLibraryAdd: return photoLibraryAddEnabled
        case .localFilesAndBookmarks: return localFilesAndBookmarksEnabled
        case .pipFloatingLyric: return pipFloatingLyricEnabled
        case .backgroundPlaybackAndVip: return backgroundPlaybackAndVipEnabled
        case .clipboardSmartDetect: return clipboardSmartDetectEnabled
        case .musicDownloadAndLyricSave: return musicDownloadAndLyricSaveEnabled
        }
    }

    public var totalCount: Int {
        AppPermissionType.allCases.count
    }

    public var enabledCount: Int {
        AppPermissionType.allCases.filter { isEnabled($0) }.count
    }

    public var coreDisabledCount: Int {
        AppPermissionType.allCases.filter { $0 != .musicDownloadAndLyricSave && !isEnabled($0) }.count
    }

    public func withPermission(_ type: AppPermissionType, enabled: Bool) -> AppPermissionState {
        var copy = self
        switch type {
        case .networkAccess: copy.networkAccessEnabled = enabled
        case .microphoneRecognition: copy.microphoneRecognitionEnabled = enabled
        case .photoLibraryAdd: copy.photoLibraryAddEnabled = enabled
        case .localFilesAndBookmarks: copy.localFilesAndBookmarksEnabled = enabled
        case .pipFloatingLyric: copy.pipFloatingLyricEnabled = enabled
        case .backgroundPlaybackAndVip: copy.backgroundPlaybackAndVipEnabled = enabled
        case .clipboardSmartDetect: copy.clipboardSmartDetectEnabled = enabled
        case .musicDownloadAndLyricSave: copy.musicDownloadAndLyricSaveEnabled = enabled
        }
        return copy
    }

    /// Restores all standard permissions while strictly preserving the user's download opt-in state.
    public func restoringDefaultCorePermissions() -> AppPermissionState {
        AppPermissionState(musicDownloadAndLyricSaveEnabled: musicDownloadAndLyricSaveEnabled)
    }
}
