import Foundation

// MARK: - Settings Groups & Categories (iOS 17+ Native 3-Group Taxonomy)

/// 设置中心 3 大分组（彻底去除 Android 碎片化保活/权限项，聚焦原生 iOS/iPadOS 能力）。
public enum SettingsGroup: String, CaseIterable, Identifiable, Hashable, Sendable {
    case appearanceAndPlayback = "appearance_and_playback"
    case audioAndPeripherals = "audio_and_peripherals"
    case libraryPrivacyAndAbout = "library_privacy_and_about"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appearanceAndPlayback: return "外观与显示"
        case .audioAndPeripherals: return "音频与播放"
        case .libraryPrivacyAndAbout: return "存储与系统"
        }
    }

    public func localizedTitle(isEnglish: Bool) -> String {
        guard isEnglish else { return title }
        switch self {
        case .appearanceAndPlayback: return "Appearance & Display"
        case .audioAndPeripherals: return "Audio & Playback"
        case .libraryPrivacyAndAbout: return "Storage & System"
        }
    }

    public var footerNote: String? {
        switch self {
        case .appearanceAndPlayback:
            return "主题、封面样式、歌词与桌面/锁屏小组件实时同步生效。"
        case .audioAndPeripherals:
            return "由 SFBAudioEngine + AVAudioEngine + C++17 64-bit DSP 引擎提供全链路无损处理。"
        case .libraryPrivacyAndAbout:
            return "透明隐私控制与本地原子持久化存储，零第三方追踪。"
        }
    }
}

/// 设置一级分类（对应 iPhone Push 目标及 iPad `NavigationSplitView` 左侧 Master 选中项）。
public enum SettingsCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    // Group 1: 外观与显示 (3 items, 1:1 Android)
    case appearance = "appearance"
    case lyrics = "lyrics"
    case widgets = "widgets"

    // Group 2: 音频与播放 (4 items, 1:1 Android)
    case audioQuality = "audio_quality"
    case playbackControl = "playback_control"
    case recommendation = "recommendation"
    case carInterconnect = "car_interconnect"

    // Group 3: 存储与系统 (4 default items + compliance-gated Download)
    case storage = "storage"
    /// 合规门控项：仅当用户在「权限与隐私中心」手动打开「音乐下载与歌词保存」后才可见。
    case download = "download"
    case permissions = "permissions"
    case vipGuardian = "vip_guardian"
    case about = "about"

    public var id: String { rawValue }

    public var group: SettingsGroup {
        switch self {
        case .appearance, .lyrics, .widgets:
            return .appearanceAndPlayback
        case .audioQuality, .playbackControl, .recommendation, .carInterconnect:
            return .audioAndPeripherals
        case .storage, .download, .permissions, .vipGuardian, .about:
            return .libraryPrivacyAndAbout
        }
    }

    public var title: String {
        switch self {
        case .appearance: return "外观与播放样式"
        case .lyrics: return "歌词显示"
        case .widgets: return "桌面小组件"
        case .audioQuality: return "音质与音效"
        case .playbackControl: return "播放与外设"
        case .recommendation: return "推荐偏好"
        case .carInterconnect: return "车载互联"
        case .storage: return "存储与缓存"
        case .download: return "下载管理"
        case .permissions: return "权限管理"
        case .vipGuardian: return "VIP 每日守护"
        case .about: return "关于与反馈"
        }
    }

    public func localizedTitle(isEnglish: Bool) -> String {
        guard isEnglish else { return title }
        switch self {
        case .appearance: return "Appearance & Player Style"
        case .lyrics: return "Lyrics Display"
        case .widgets: return "Home & Lock Widgets"
        case .audioQuality: return "Audio Quality & DSP"
        case .playbackControl: return "Playback & Peripherals"
        case .recommendation: return "Recommendations"
        case .carInterconnect: return "Car Interconnect"
        case .storage: return "Storage & Cache"
        case .download: return "Downloads"
        case .permissions: return "Privacy & Permissions"
        case .vipGuardian: return "VIP Daily Guardian"
        case .about: return "About & Feedback"
        }
    }

    public var subtitle: String {
        switch self {
        case .appearance: return "语言双语 · 主题色彩 · 唱片样式"
        case .lyrics: return "字号排版 · 逐字流光 · 蓝牙延迟"
        case .widgets: return "多规格预览 · 桌面与锁屏小组件"
        case .audioQuality: return "默认音质 · 64-bit 调音 · 均衡"
        case .playbackControl: return "淡入淡出 · 声音共存 · 耳机控制"
        case .recommendation: return "推荐模式 · 语种曲风 · 屏蔽名单"
        case .carInterconnect: return "车机识别 · 座舱声学 · 中控歌词"
        case .storage: return "缓存清理 · 空间上限 · 本地曲库"
        case .download: return "下载音质 · 保存目录 · 标签写入"
        case .permissions: return "用途透明说明 · 功能独立开关"
        case .vipGuardian: return "后台静默续航 · 每日 VIP 守护"
        case .about: return "检查更新 · 更新日志 · 问题反馈"
        }
    }

    public var symbolName: String {
        switch self {
        case .appearance: return "paintpalette.fill"
        case .lyrics: return "text.quote"
        case .widgets: return "square.grid.2x2.fill"
        case .audioQuality: return "waveform.badge.magnifyingglass"
        case .playbackControl: return "headphones"
        case .recommendation: return "slider.horizontal.3"
        case .carInterconnect: return "car.side.fill"
        case .storage: return "internaldrive.fill"
        case .download: return "arrow.down.circle.fill"
        case .permissions: return "checkmark.shield.fill"
        case .vipGuardian: return "crown.fill"
        case .about: return "info.circle.fill"
        }
    }

    /// 是否受合规门控（关闭下载权限时在设置主页与搜索结果中均完全隐藏）。
    public var requiresDownloadPermission: Bool {
        self == .download
    }

    public static func visibleCategories(
        in group: SettingsGroup,
        musicDownloadEnabled: Bool
    ) -> [SettingsCategory] {
        allCases.filter { category in
            category.group == group && (musicDownloadEnabled || !category.requiresDownloadPermission)
        }
    }

    public static func allVisibleCategories(musicDownloadEnabled: Bool) -> [SettingsCategory] {
        allCases.filter { musicDownloadEnabled || !$0.requiresDownloadPermission }
    }
}

// MARK: - Sub-Page Navigation Targets

/// 设置中心可直达的子页面/动作目标（用于搜索结果点击或深链跳转）。
public enum SettingsSubPageTarget: Hashable, Sendable {
    case category(SettingsCategory)
    case downloadHistory
    case changelog
    case feedbackGuide
    case openAudioEffectStudio
    case openCarDrivingPreview

    public var parentCategory: SettingsCategory {
        switch self {
        case .category(let cat): return cat
        case .downloadHistory: return .download
        case .changelog, .feedbackGuide: return .about
        case .openAudioEffectStudio: return .audioQuality
        case .openCarDrivingPreview: return .carInterconnect
        }
    }
}

// MARK: - Bilingual Synonym Search Catalog

/// 设置搜索条目（含面包屑路径、双语展示文案、目标分段滚动锚点与中英文同义词列表）。
public struct SettingsSearchEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let titleEn: String
    public let subtitle: String
    public let subtitleEn: String
    public let category: SettingsCategory
    public let target: SettingsSubPageTarget
    public let sectionId: String?
    public let keywords: [String]
    public let requiresDownloadPermission: Bool

    public var breadcrumb: String {
        "\(category.group.title) › \(category.title)"
    }

    public func localizedTitle(isEnglish: Bool) -> String {
        isEnglish && !titleEn.isEmpty ? titleEn : title
    }

    public func localizedSubtitle(isEnglish: Bool) -> String {
        isEnglish && !subtitleEn.isEmpty ? subtitleEn : subtitle
    }

    public func localizedBreadcrumb(isEnglish: Bool) -> String {
        "\(category.group.localizedTitle(isEnglish: isEnglish)) › \(category.localizedTitle(isEnglish: isEnglish))"
    }

    public init(
        id: String,
        title: String,
        titleEn: String = "",
        subtitle: String,
        subtitleEn: String = "",
        category: SettingsCategory,
        target: SettingsSubPageTarget? = nil,
        sectionId: String? = nil,
        keywords: [String],
        requiresDownloadPermission: Bool = false
    ) {
        self.id = id
        self.title = title
        self.titleEn = titleEn.isEmpty ? title : titleEn
        self.subtitle = subtitle
        self.subtitleEn = subtitleEn.isEmpty ? subtitle : subtitleEn
        self.category = category
        self.target = target ?? .category(category)
        self.sectionId = sectionId
        self.keywords = keywords
        self.requiresDownloadPermission = requiresDownloadPermission
    }
}

/// iOS 设置中心全量中英文同义词实时搜索目录：
/// - 严格遵循下载合规边界：`musicDownloadEnabled == false` 时彻底过滤所有下载管理与最近下载记录条目；
/// - 支持中英文双语结果展示与目标分区 `sectionId` 自动滚动定位；
/// - 支持空格分词多条件匹配并按相关性加权排序。
public enum SettingsSearchCatalog {
    public static let allEntries: [SettingsSearchEntry] = [
        // MARK: 1. 外观与播放样式
        SettingsSearchEntry(
            id: "app_language",
            title: "语言 / Language（跟随系统 / 简体中文 / English）",
            titleEn: "Language (System / Simplified Chinese / English)",
            subtitle: "实时热切换应用内简体中文与极简英文界面，无需重启并同步小组件",
            subtitleEn: "Live-switch Chinese & English UI and sync WidgetKit instantly",
            category: .appearance,
            sectionId: "appearance.language",
            keywords: ["语言", "中文", "英文", "双语", "翻译", "language", "english", "chinese", "locale", "i18n"]
        ),
        SettingsSearchEntry(
            id: "theme_mode",
            title: "主题外观（幽邃微蓝 / 水彩浸润 / 跟随系统）",
            titleEn: "Theme & Palette (Abyssal Blue / Watercolor / System)",
            subtitle: "切换深色暗夜基底、水彩浅色或跟随 iOS 系统深浅模式",
            subtitleEn: "Switch dark abyssal, watercolor light, or follow iOS appearance",
            category: .appearance,
            sectionId: "appearance.theme",
            keywords: ["主题", "深色", "浅色", "夜间", "暗黑", "幽邃微蓝", "水彩浸润", "跟随系统", "theme", "dark", "light", "appearance"]
        ),
        SettingsSearchEntry(
            id: "cover_style",
            title: "播放页封面样式",
            titleEn: "Player Cover Style (Vinyl / Square / Immersive)",
            subtitle: "精密 S 臂黑胶、2.5D 棱镜圆角方封或无界沉浸渐变封面",
            subtitleEn: "S-arm vinyl disc, 2.5D prism square cover, or immersive mist veil",
            category: .appearance,
            sectionId: "appearance.stage",
            keywords: ["封面", "黑胶", "唱片", "方形", "沉浸", "渐变", "cover", "vinyl", "square", "immersive"]
        ),
        SettingsSearchEntry(
            id: "player_background",
            title: "播放页动态背景（4 款 Metal 着色器）",
            titleEn: "Dynamic Player Backgrounds (4 Metal Shaders)",
            subtitle: "封面虚化、流体极光、律动光晕、暗夜星尘",
            subtitleEn: "Cover Blur, Fluid Aurora, Rhythm Halo, and Night Stardust",
            category: .appearance,
            sectionId: "appearance.stage",
            keywords: ["动态背景", "流体极光", "封面虚化", "律动光晕", "暗夜星尘", "极光", "mesh", "aurora", "background", "metal"]
        ),
        SettingsSearchEntry(
            id: "dynamic_cover_color",
            title: "封面动态取色与播放页屏幕常亮",
            titleEn: "Dynamic OKLab Cover Accent & Keep Screen Awake",
            subtitle: "基于 OKLab 3D K-Means++ 随封面实时融色，播放页可保持常亮",
            subtitleEn: "Real-time OKLab 3D K-Means++ cover palette & screen stay-awake",
            category: .appearance,
            sectionId: "appearance.ambient",
            keywords: ["取色", "动态色彩", "屏幕常亮", "常亮", "锁屏", "oklab", "oklch", "color", "awake", "idle"]
        ),

        // MARK: 2. 歌词与悬浮显示
        SettingsSearchEntry(
            id: "lyric_typography",
            title: "全屏歌词字号、对齐、译文与注音",
            titleEn: "Lyric Font Size, Alignment, Translation & Phonetics",
            subtitle: "调节字号大小、居左/居中/居右对齐、双语译文与罗马音注音",
            subtitleEn: "Customize lyric size, alignment, bilingual translation & romaji",
            category: .lyrics,
            sectionId: "lyrics.style",
            keywords: ["歌词", "字号", "字体", "译文", "翻译", "注音", "罗马音", "对齐", "lyric", "font", "translation", "phonetic"]
        ),
        SettingsSearchEntry(
            id: "lyric_translation_scale",
            title: "双语译文字号比例",
            titleEn: "Bilingual Translation Scale",
            subtitle: "独立调节双语译文相对原词的字号缩放比例（65% – 115%）",
            subtitleEn: "Adjust translation font scale relative to main lyrics (65%–115%)",
            category: .lyrics,
            sectionId: "lyrics.style",
            keywords: ["译文字号", "译文比例", "翻译大小", "缩放", "translation scale", "subtitle size", "lyric"]
        ),
        SettingsSearchEntry(
            id: "lyric_effects",
            title: "逐字流光卡拉 OK 与阶梯景深模糊",
            titleEn: "Word-by-Word Karaoke Sweep & Depth-of-Field Blur",
            subtitle: "控制 KRC 逐字高亮配色、非当前行景深柔焦与逐字扫光",
            subtitleEn: "Configure KRC karaoke highlight colors and depth blur",
            category: .lyrics,
            sectionId: "lyrics.style",
            keywords: ["逐字", "卡拉OK", "流光", "景深", "模糊", "配色", "高亮", "krc", "karaoke", "blur", "highlight"]
        ),
        SettingsSearchEntry(
            id: "bluetooth_lyric_offset",
            title: "蓝牙耳机 / 音箱歌词偏移校准",
            titleEn: "Bluetooth Lyric Latency Calibration",
            subtitle: "补偿蓝牙编码延迟（-5000ms ~ +5000ms），自动随蓝牙连接生效",
            subtitleEn: "Offset Bluetooth codec latency (-5000ms to +5000ms) automatically",
            category: .lyrics,
            sectionId: "lyrics.bluetooth",
            keywords: ["蓝牙", "延迟", "偏移", "校准", "时间轴", "提前", "滞后", "offset", "bluetooth", "sync"]
        ),
        SettingsSearchEntry(
            id: "pip_floating_lyric",
            title: "PiP 画中画悬浮歌词",
            titleEn: "PiP Floating Lyrics (30fps)",
            subtitle: "切出应用后通过 iOS 原生画中画 30fps 悬浮展示逐字双语歌词",
            subtitleEn: "Native iOS 30fps Picture-in-Picture word-by-word floating lyrics",
            category: .lyrics,
            sectionId: "lyrics.pip",
            keywords: ["画中画", "悬浮歌词", "桌面歌词", "pip", "picture in picture", "floating", "overlay", "30fps"]
        ),
        SettingsSearchEntry(
            id: "avrcp_lockscreen_lyric",
            title: "锁屏与蓝牙 AVRCP 实时歌词",
            titleEn: "Lock Screen & Bluetooth AVRCP Lyrics",
            subtitle: "通过系统媒体中心同步当前歌词至锁屏与蓝牙设备显示屏",
            subtitleEn: "Sync real-time lyrics to Lock Screen and Bluetooth displays",
            category: .lyrics,
            sectionId: "lyrics.pip",
            keywords: ["锁屏歌词", "蓝牙歌词", "avrcp", "nowplaying", "lockscreen", "仪表盘"]
        ),
        SettingsSearchEntry(
            id: "live_activity_lyric",
            title: "实验性灵动岛 Live Activity 歌词",
            titleEn: "Dynamic Island Live Activity Lyrics (Beta)",
            subtitle: "默认关闭，开启后在灵动岛与锁屏底部以 3.5 秒节流展示歌词",
            subtitleEn: "Opt-in Dynamic Island lyrics with 3.5s battery-safe throttle",
            category: .lyrics,
            sectionId: "lyrics.live_activity",
            keywords: ["灵动岛", "实时活动", "live activity", "dynamic island", "节流", "activitykit"]
        ),

        // MARK: 3. 桌面与锁屏小组件
        SettingsSearchEntry(
            id: "widget_studio",
            title: "桌面小组件工坊（5 款预设与实时预览）",
            titleEn: "Widget Studio (5 Presets & Live Interactive Preview)",
            subtitle: "切换液态杂志 / 水彩画廊双风格，预览 2×2 / 4×2 / 4×4 / 锁屏小组件",
            subtitleEn: "Preview Liquid Editorial & Watercolor Gallery across 5 widget sizes",
            category: .widgets,
            sectionId: "widgets.preview",
            keywords: ["小组件", "桌面小组件", "锁屏小组件", "液态杂志", "水彩画廊", "预设", "2x2", "4x2", "4x4", "widget", "widgetkit"]
        ),
        SettingsSearchEntry(
            id: "widget_appearance_sync",
            title: "小组件主题、透明度与歌词开关",
            titleEn: "Widget Theme, Opacity & Lyric Sync",
            subtitle: "调整卡片透明度、动态取色与歌词展示，立即同步至 App Groups 并刷新",
            subtitleEn: "Adjust widget theme, transparency & lyric toggle synced via App Groups",
            category: .widgets,
            sectionId: "widgets.customize",
            keywords: ["小组件透明", "小组件歌词", "小组件配色", "刷新小组件", "app group", "alpha", "widget"]
        ),

        // MARK: 4. 推荐偏好与口味画像
        SettingsSearchEntry(
            id: "recommend_mode",
            title: "推荐模式（平衡 / 熟悉 / 尝鲜）与私人 FM 自动续杯",
            titleEn: "Recommendation Mode & Personal FM Auto-Refill",
            subtitle: "定制发现页与私人 FM 探索策略，支持队列末尾自动续杯",
            subtitleEn: "Tune Balanced / Familiar / Discovery strategy and FM auto-refill",
            category: .recommendation,
            sectionId: "recommendation.mode",
            keywords: ["推荐", "私人fm", "猜你喜欢", "平衡", "熟悉", "尝鲜", "续杯", "recommend", "fm", "discovery"]
        ),
        SettingsSearchEntry(
            id: "recommend_weights",
            title: "语种与曲风权重偏好（6 语种 + 4 形态 + 15 曲风）",
            titleEn: "Language, Content Type & Genre Weights",
            subtitle: "自由加大、减少或屏蔽国语/粤语/欧美/日韩/纯音乐/Live/DJ/AI 歌曲",
            subtitleEn: "Boost, reduce, or block languages, content formats, and 15 genres",
            category: .recommendation,
            sectionId: "recommendation.languages",
            keywords: ["语种", "曲风", "风格", "国语", "粤语", "日语", "英语", "韩语", "纯音乐", "acg", "国风", "live", "dj", "genre", "language"]
        ),
        SettingsSearchEntry(
            id: "recommend_blacklist_reset",
            title: "推荐黑名单管理与净盘重置口味画像",
            titleEn: "Blocked Songs/Artists & Clean-Slate Taste Reset",
            subtitle: "管理不喜欢的歌曲/歌手黑名单，或清空本地行为画像重新学习",
            subtitleEn: "Manage blocked items or reset your on-device taste profile",
            category: .recommendation,
            sectionId: "recommendation.blacklist",
            keywords: ["黑名单", "屏蔽", "不喜欢", "重置口味", "画像", "净盘", "blacklist", "reset", "taste"]
        ),

        // MARK: 5. 音质与声学调音
        SettingsSearchEntry(
            id: "audio_quality_tier",
            title: "默认在线播放音质与蜂窝移动网络省流",
            titleEn: "Default Streaming Quality & Cellular Data Saver",
            subtitle: "选择标准 128K / 高品 320K / 无损 SQ / Hi-Res / 蝰蛇全景声",
            subtitleEn: "Pick Standard, High, Lossless SQ, Hi-Res, or Viper Atmos & cellular cap",
            category: .audioQuality,
            sectionId: "audio.quality",
            keywords: ["音质", "无损", "hires", "hi-res", "flac", "sq", "320k", "128k", "全景声", "蜂窝", "流量", "省流", "quality", "cellular"]
        ),
        SettingsSearchEntry(
            id: "audio_dsp_studio",
            title: "64-bit 声学调音工作台与 36 款母带预设",
            titleEn: "64-bit Mastering DSP Workbench & 36 Presets",
            subtitle: "打开 10 段参量均衡器、低音下潜、3D 环绕与录音室混响工作台",
            subtitleEn: "Open 10-band parametric EQ, soundfield controls & mastering presets",
            category: .audioQuality,
            target: .openAudioEffectStudio,
            sectionId: "audio.dsp",
            keywords: ["音效", "均衡器", "eq", "peq", "dsp", "蝰蛇", "哈曼", "混响", "低音", "调音", "equalizer", "viper"]
        ),
        SettingsSearchEntry(
            id: "official_effects_convolver",
            title: "513-bin 立体声卷积与酷狗官方音效库",
            titleEn: "513-bin Stereo Convolver & Official Effects Library",
            subtitle: "零分配分段 FFT 卷积引擎，支持官方社区调音、耳机型号库与 .irs/.vpf",
            subtitleEn: "Lock-free partitioned FFT convolver for .irs/.wav/.vpf & headphone profiles",
            category: .audioQuality,
            target: .openAudioEffectStudio,
            sectionId: "audio.dsp",
            keywords: ["卷积", "irs", "vpf", "官方音效", "社区音效", "耳机适配", "fft", "convolver", "impulse", "headphone"]
        ),
        SettingsSearchEntry(
            id: "volume_normalization",
            title: "音量均衡与防削波保护",
            titleEn: "Volume Normalization (ReplayGain) & Anti-Clipping",
            subtitle: "依据 ReplayGain 自动平滑不同曲目响度落差，防止爆音削波",
            subtitleEn: "Match loudness across tracks with ReplayGain & true-peak limiter",
            category: .audioQuality,
            sectionId: "audio.dsp",
            keywords: ["音量均衡", "响度", "replaygain", "防削波", "normalization", "limiter"]
        ),
        SettingsSearchEntry(
            id: "night_loudness_compensation",
            title: "夜间等响度补偿（低音量饱满细节）",
            titleEn: "Night Equal-Loudness Compensation (ISO 226)",
            subtitle: "依据等响度曲线在深夜小音量下自动补偿低频下潜与高频空气感",
            subtitleEn: "Compensates bass and air clarity at low nighttime listening volumes",
            category: .audioQuality,
            sectionId: "audio.dsp",
            keywords: ["夜间", "等响度", "深夜", "低音量", "补偿", "night", "loudness", "equal loudness", "iso"]
        ),
        SettingsSearchEntry(
            id: "car_cabin_takeover",
            title: "车载座舱声学接管提示",
            titleEn: "Car Cabin Acoustics Takeover Status",
            subtitle: "连接车机蓝牙后非破坏性临时接管座舱声场，断开即无损还原",
            subtitleEn: "Non-destructive cabin acoustics override while connected to car Bluetooth",
            category: .audioQuality,
            sectionId: "audio.cabin_notice",
            keywords: ["座舱接管", "车载声学", "接管", "临时接管", "cabin", "takeover", "car dsp"]
        ),

        // MARK: 6. 播放与外设控制
        SettingsSearchEntry(
            id: "sleep_timer",
            title: "睡眠定时停止（倒计时 / 播完当前曲）",
            titleEn: "Sleep Timer (Countdown / Stop After Track)",
            subtitle: "设置 15/30/45/60 分钟定时停止播放，支持播完当前曲平滑停播",
            subtitleEn: "Auto-stop after 15–60 min or finish current track smoothly",
            category: .playbackControl,
            sectionId: "playback.speed_timer",
            keywords: ["定时", "睡眠", "睡眠定时", "倒计时", "定时关闭", "定时停止", "播完停止", "sleep", "timer", "countdown"]
        ),
        SettingsSearchEntry(
            id: "playback_speed_pitch",
            title: "播放倍速与升降调（0.5× – 2.0× / ±12 半音）",
            titleEn: "Playback Speed & Pitch Control (0.5x–2.0x / ±12 st)",
            subtitle: "精准调节播放速率、半音升降调与变速变调联动",
            subtitleEn: "Adjust tempo, semitone pitch shift, and speed-pitch linking",
            category: .playbackControl,
            sectionId: "playback.speed_timer",
            keywords: ["倍速", "变速", "速度", "音调", "升降调", "半音", "变调", "speed", "tempo", "pitch", "semitone"]
        ),
        SettingsSearchEntry(
            id: "crossfade",
            title: "Crossfade 跨曲无缝淡入淡出",
            titleEn: "Equal-Power Crossfade (0–12s)",
            subtitle: "自然连播时启用样本级等功率淡入淡出（0 – 12 秒）与实时波形预览",
            subtitleEn: "Audio-thread equal-power crossfade between tracks with curve preview",
            category: .playbackControl,
            sectionId: "playback.transitions",
            keywords: ["淡入淡出", "无缝", "过渡", "交叉", "crossfade", "gapless", "fade"]
        ),
        SettingsSearchEntry(
            id: "manual_skip_crossfade",
            title: "手动切歌平滑交叉淡变 (1.0s)",
            titleEn: "Manual Skip Crossfade (1.0s)",
            subtitle: "点击下一首 / 上一首时启用独立 1 秒音频线程等功率交叉淡变",
            subtitleEn: "Independent 1.0s equal-power crossfade on manual track skip",
            category: .playbackControl,
            sectionId: "playback.transitions",
            keywords: ["手动切歌", "切歌交叉", "手动交叉", "切歌淡变", "manual skip", "skip crossfade"]
        ),
        SettingsSearchEntry(
            id: "fade_on_play_pause",
            title: "播停平滑淡入与防爆音保护",
            titleEn: "Smooth Play/Pause Anti-Pop Fade",
            subtitle: "起播、恢复播放与 Seek 拖拽时执行音频线程升余弦微淡入，消除爆音",
            subtitleEn: "Audio-thread raised-cosine anti-pop fade on play, resume, and seek",
            category: .playbackControl,
            sectionId: "playback.transitions",
            keywords: ["播停淡变", "防爆音", "起播淡入", "平滑暂停", "anti-pop", "play pause fade"]
        ),
        SettingsSearchEntry(
            id: "resume_and_climax",
            title: "启动自动续播与高潮速刷",
            titleEn: "Auto-Resume on Launch & Chorus Preview",
            subtitle: "冷启动始终恢复上次队列，可开启自动续播或速刷副歌高潮片段",
            subtitleEn: "Always restores queue on launch; optional auto-resume & 30s chorus mode",
            category: .playbackControl,
            sectionId: "playback.transitions",
            keywords: ["自动续播", "记忆进度", "高潮", "副歌", "速刷", "resume", "climax", "autoplay"]
        ),
        SettingsSearchEntry(
            id: "audio_focus_mode",
            title: "音频焦点共存模式（标准独占 / 同播混音实验）",
            titleEn: "Audio Focus & Mixing (AVAudioSession)",
            subtitle: "说明 iOS 标准独占与混音同播下锁屏及耳机线控的行为差异",
            subtitleEn: "Configure Exclusive, Ducking, or Mix with Others session behavior",
            category: .playbackControl,
            sectionId: "playback.audio_focus",
            keywords: ["音频焦点", "混音", "同播", "独占", "闪避", "导航", "打断", "audio session", "focus", "mix", "duck"]
        ),
        SettingsSearchEntry(
            id: "headphone_unplug",
            title: "耳机拔出自动暂停与外设线控",
            titleEn: "Pause on Headphone Disconnect",
            subtitle: "断开有线或蓝牙耳机时立即暂停播放，避免外放尴尬",
            subtitleEn: "Auto-pause immediately when wired or Bluetooth headphones disconnect",
            category: .playbackControl,
            sectionId: "playback.headphones",
            keywords: ["耳机", "拔出", "断开", "暂停", "线控", "airpods", "headphone", "route"]
        ),
        SettingsSearchEntry(
            id: "usb_dac_direct",
            title: "USB DAC 源码直连 / 非破坏性 DSP 旁路",
            titleEn: "USB DAC Direct / Non-Destructive DSP Bypass",
            subtitle: "外接 USB 解码耳放时解锁 >96kHz 最高 384kHz 协商并自动旁路软件 DSP",
            subtitleEn: "Unlocks >96kHz up to 384kHz and bypasses DSP for external USB DACs",
            category: .playbackControl,
            sectionId: "playback.usb_dac",
            keywords: ["usb", "dac", "usb dac", "小尾巴", "解码耳放", "源码", "源码直连", "直通", "384khz", "direct", "bypass"]
        ),

        // MARK: 7. 车载互联与蓝牙路由
        SettingsSearchEntry(
            id: "car_interconnect",
            title: "车载互联、64-bit 座舱声学与蓝牙车机管理",
            titleEn: "Car Interconnect, Cabin Acoustics & Bluetooth",
            subtitle: "连接车机蓝牙自动切换驾驶模式、座舱声学预设与导航闪避",
            subtitleEn: "Auto-detect car Bluetooth, cabin DSP presets, and nav ducking",
            category: .carInterconnect,
            sectionId: "car.overview",
            keywords: ["车载", "车机", "驾驶模式", "座舱", "蓝牙车机", "导航闪避", "蓝牙路由", "car", "driving", "cabin", "bluetooth"]
        ),
        SettingsSearchEntry(
            id: "car_driving_preview",
            title: "车载座舱声学预览与中控同步歌词",
            titleEn: "Cabin Acoustics Preview & Dashboard Lyrics",
            subtitle: "不篡改原生播放舞台，一键试听 64-bit 主驾皇帝位声场与蓝牙歌词延迟校准",
            subtitleEn: "Preview 64-bit driver-seat acoustics and Bluetooth dashboard lyrics",
            category: .carInterconnect,
            target: .category(.carInterconnect),
            sectionId: "car.overview",
            keywords: ["座舱预览", "车载声场", "皇帝位", "中控歌词", "cabin dsp", "preview"]
        ),

        // MARK: 8. 存储与缓存管理
        SettingsSearchEntry(
            id: "cache_stats_limit",
            title: "音频分片缓存统计与上限调节（512MB – 10GB）",
            titleEn: "Audio Cache Breakdown & Size Limit (512MB–10GB)",
            subtitle: "查看音频/图片/SWR 元数据/歌词占用，支持运行时热调整上限与分项清理",
            subtitleEn: "Inspect audio, image, SWR & lyric caches and clear individually",
            category: .storage,
            sectionId: "storage.cache_overview",
            keywords: ["缓存", "清理", "存储", "空间", "上限", "512mb", "1gb", "2gb", "5gb", "10gb", "cache", "storage", "clear"]
        ),
        SettingsSearchEntry(
            id: "local_cloud_preferences",
            title: "本地/云盘默认首开页与本地缺词联网补全",
            titleEn: "Local/Cloud Default Tab & Auto Lyric Fill",
            subtitle: "设置进入曲库时优先展示本地音乐或音乐云盘，以及缺词自动联网匹配",
            subtitleEn: "Choose default Local/Cloud tab and auto-fetch missing local lyrics",
            category: .storage,
            sectionId: "storage.local_cloud",
            keywords: ["本地音乐", "云盘", "默认页", "缺词", "联网补全", "local", "cloud", "lyric"]
        ),

        // MARK: 9. 下载管理（严格受合规门控）
        SettingsSearchEntry(
            id: "download_settings",
            title: "下载音质、封面歌词内嵌与导出目录",
            titleEn: "Download Quality, Tag Embedding & Export Folder",
            subtitle: "设置默认下载音质、1000P 封面/歌词内嵌、独立 .lrc 及 Files 导出目录",
            subtitleEn: "Configure download quality, HD artwork/lyric tags & export folder",
            category: .download,
            target: .category(.download),
            sectionId: "download.quality",
            keywords: ["下载", "下载管理", "下载音质", "导出目录", "内嵌封面", "lrc", "files", "download", "export"],
            requiresDownloadPermission: true
        ),
        SettingsSearchEntry(
            id: "download_history",
            title: "最近下载记录与传输队列",
            titleEn: "Download History & Transfer Queue",
            subtitle: "查看进行中与已完成下载任务、失败重试与任务清理",
            subtitleEn: "Track active/completed downloads, retry failures & clean tasks",
            category: .download,
            target: .downloadHistory,
            sectionId: "download.history",
            keywords: ["下载记录", "最近下载", "下载队列", "任务", "download history", "queue"],
            requiresDownloadPermission: true
        ),

        // MARK: 10. 权限与隐私中心（iOS 8 项透明说明）
        SettingsSearchEntry(
            id: "privacy_permissions",
            title: "权限与隐私中心（iOS 8 项透明控制）",
            titleEn: "Privacy & Permissions Center (8 Controls)",
            subtitle: "查看网络、麦克风、相册仅添加、本地书签、画中画、后台、剪贴板与下载开关",
            subtitleEn: "Manage network, mic, photos, files, PiP, background, clipboard & downloads",
            category: .permissions,
            sectionId: "permissions.core",
            keywords: ["权限", "隐私", "麦克风", "相册", "剪贴板", "离线模式", "音乐下载与歌词保存", "下载开关", "privacy", "permission", "microphone", "clipboard"]
        ),

        // MARK: 11. VIP 每日守护
        SettingsSearchEntry(
            id: "vip_guardian",
            title: "VIP 每日守护与快捷指令 00:25 自动化",
            titleEn: "VIP Daily Guardian & 00:25 Shortcuts Automation",
            subtitle: "查看今日补签状态、BGAppRefreshTask 调度与 Apple 快捷指令 3 步指南",
            subtitleEn: "Daily check-in status, BGAppRefreshTask & 3-step Apple Shortcuts guide",
            category: .vipGuardian,
            sectionId: "vip.status",
            keywords: ["vip", "签到", "领vip", "每日守护", "快捷指令", "自动化", "00:25", "后台刷新", "shortcuts", "guardian"]
        ),

        // MARK: 12. 关于、更新与反馈
        SettingsSearchEntry(
            id: "app_update",
            title: "检查新版本与侧载更新（TrollStore / SideStore / AltStore）",
            titleEn: "Check for Updates (TrollStore / SideStore / AltStore)",
            subtitle: "直连 GitHub 官方正式版 Release，支持三渠道一键更新与 SHA-256 校验",
            subtitleEn: "Official GitHub releases with sideload installers & SHA-256 verification",
            category: .about,
            sectionId: "about.update",
            keywords: ["更新", "检查更新", "版本", "trollstore", "sidestore", "altstore", "ipa", "tipa", "sha256", "update", "release"]
        ),
        SettingsSearchEntry(
            id: "app_changelog",
            title: "历史更新日志 (CHANGELOG)",
            titleEn: "Release Changelog",
            subtitle: "浏览微风音乐 iOS 原生重构里程碑与各版本改进记录",
            subtitleEn: "Browse BreezeMusic-iOS version milestones and release notes",
            category: .about,
            target: .changelog,
            sectionId: "about.more",
            keywords: ["更新日志", "版本历史", "改动", "changelog", "release notes", "history"]
        ),
        SettingsSearchEntry(
            id: "app_feedback",
            title: "问题反馈指南与一键复制本机诊断信息",
            titleEn: "Feedback Guide & Copy Diagnostics",
            subtitle: "复制 iOS 版本、机型与构建环境信息，前往 GitHub Issues 高效反馈",
            subtitleEn: "Copy iOS version & device diagnostics to report issues on GitHub",
            category: .about,
            target: .feedbackGuide,
            sectionId: "about.more",
            keywords: ["反馈", "bug", "issue", "诊断", "日志", "github", "开源", "gpl", "feedback", "support", "about"]
        )
    ]

    /// 根据查询词与当前下载权限门控状态实时过滤并排序设置项（同时支持中文与英文检索）。
    public static func filter(
        rawQuery: String,
        musicDownloadEnabled: Bool
    ) -> [SettingsSearchEntry] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let tokens = trimmed
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return [] }

        let candidates = allEntries.filter { entry in
            musicDownloadEnabled || !entry.requiresDownloadPermission
        }

        var scored: [(entry: SettingsSearchEntry, score: Int)] = []
        scored.reserveCapacity(candidates.count)

        for entry in candidates {
            let titleLower = entry.title.lowercased()
            let titleEnLower = entry.titleEn.lowercased()
            let subtitleLower = entry.subtitle.lowercased()
            let subtitleEnLower = entry.subtitleEn.lowercased()
            let breadcrumbLower = entry.breadcrumb.lowercased()
            let breadcrumbEnLower = entry.localizedBreadcrumb(isEnglish: true).lowercased()
            let keywordsLower = entry.keywords.map { $0.lowercased() }

            var totalScore = 0
            var allTokensMatched = true

            for token in tokens {
                var tokenScore = 0
                if titleLower == token || titleEnLower == token {
                    tokenScore = 120
                } else if titleLower.hasPrefix(token) || titleEnLower.hasPrefix(token) {
                    tokenScore = 95
                } else if titleLower.contains(token) || titleEnLower.contains(token) {
                    tokenScore = 75
                } else if keywordsLower.contains(where: { $0 == token }) {
                    tokenScore = 70
                } else if keywordsLower.contains(where: { $0.contains(token) }) {
                    tokenScore = 52
                } else if breadcrumbLower.contains(token) || breadcrumbEnLower.contains(token) {
                    tokenScore = 36
                } else if subtitleLower.contains(token) || subtitleEnLower.contains(token) {
                    tokenScore = 24
                }

                if tokenScore == 0 {
                    allTokensMatched = false
                    break
                }
                totalScore += tokenScore
            }

            if allTokensMatched {
                scored.append((entry, totalScore))
            }
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.entry.title < rhs.entry.title
            }
            .map(\.entry)
    }
}
