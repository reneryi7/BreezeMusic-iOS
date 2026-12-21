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

/// 设置搜索条目（含面包屑路径与中英文同义词列表）。
public struct SettingsSearchEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let category: SettingsCategory
    public let target: SettingsSubPageTarget
    public let keywords: [String]
    public let requiresDownloadPermission: Bool

    public var breadcrumb: String {
        "\(category.group.title) › \(category.title)"
    }

    public init(
        id: String,
        title: String,
        subtitle: String,
        category: SettingsCategory,
        target: SettingsSubPageTarget? = nil,
        keywords: [String],
        requiresDownloadPermission: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.target = target ?? .category(category)
        self.keywords = keywords
        self.requiresDownloadPermission = requiresDownloadPermission
    }
}

/// iOS 设置中心全量中英文同义词实时搜索目录：
/// - 严格遵循下载合规边界：`musicDownloadEnabled == false` 时彻底过滤所有下载管理与最近下载记录条目；
/// - 支持空格分词多条件匹配并按相关性加权排序。
public enum SettingsSearchCatalog {
    public static let allEntries: [SettingsSearchEntry] = [
        // MARK: 1. 外观与播放样式
        SettingsSearchEntry(
            id: "app_language",
            title: "语言 / Language（跟随系统 / 简体中文 / English）",
            subtitle: "实时热切换应用内简体中文与极简英文界面，无需重启",
            category: .appearance,
            keywords: ["语言", "中文", "英文", "双语", "翻译", "language", "english", "chinese", "locale", "i18n"]
        ),
        SettingsSearchEntry(
            id: "theme_mode",
            title: "主题外观（幽邃微蓝 / 水彩浸润 / 跟随系统）",
            subtitle: "切换深色暗夜基底、水彩浅色或跟随 iOS 系统深浅模式",
            category: .appearance,
            keywords: ["主题", "深色", "浅色", "夜间", "暗黑", "幽邃微蓝", "水彩浸润", "跟随系统", "theme", "dark", "light", "appearance"]
        ),
        SettingsSearchEntry(
            id: "cover_style",
            title: "播放页封面样式",
            subtitle: "精密 S 臂黑胶、2.5D 棱镜圆角方封或无界沉浸渐变封面",
            category: .appearance,
            keywords: ["封面", "黑胶", "唱片", "方形", "沉浸", "渐变", "cover", "vinyl", "square", "immersive"]
        ),
        SettingsSearchEntry(
            id: "player_background",
            title: "播放页动态背景（4 款）",
            subtitle: "封面虚化、流体极光、律动光晕、暗夜星尘",
            category: .appearance,
            keywords: ["动态背景", "流体极光", "封面虚化", "律动光晕", "暗夜星尘", "极光", "mesh", "aurora", "background", "metal"]
        ),
        SettingsSearchEntry(
            id: "dynamic_cover_color",
            title: "封面动态取色与播放页屏幕常亮",
            subtitle: "基于 OKLab 色彩算法随封面实时融色，播放页可保持常亮",
            category: .appearance,
            keywords: ["取色", "动态色彩", "屏幕常亮", "常亮", "锁屏", "oklab", "color", "awake", "idle"]
        ),

        // MARK: 2. 歌词与悬浮显示
        SettingsSearchEntry(
            id: "lyric_typography",
            title: "全屏歌词字号、对齐、译文与注音",
            subtitle: "调节字号大小、居左/居中/居右对齐、双语译文与罗马音注音",
            category: .lyrics,
            keywords: ["歌词", "字号", "字体", "译文", "翻译", "注音", "罗马音", "对齐", "lyric", "font", "translation", "phonetic"]
        ),
        SettingsSearchEntry(
            id: "lyric_effects",
            title: "逐字流光卡拉 OK 与阶梯景深模糊",
            subtitle: "控制 KRC 逐字高亮配色、非当前行景深柔焦与逐字扫光",
            category: .lyrics,
            keywords: ["逐字", "卡拉OK", "流光", "景深", "模糊", "配色", "高亮", "krc", "karaoke", "blur", "highlight"]
        ),
        SettingsSearchEntry(
            id: "bluetooth_lyric_offset",
            title: "蓝牙耳机 / 音箱歌词偏移校准",
            subtitle: "补偿蓝牙编码延迟（-5000ms ~ +5000ms），自动随蓝牙连接生效",
            category: .lyrics,
            keywords: ["蓝牙", "延迟", "偏移", "校准", "时间轴", "提前", "滞后", "offset", "bluetooth", "sync"]
        ),
        SettingsSearchEntry(
            id: "pip_floating_lyric",
            title: "PiP 画中画悬浮歌词",
            subtitle: "切出应用后通过 iOS 原生画中画 60fps 悬浮展示逐字双语歌词",
            category: .lyrics,
            keywords: ["画中画", "悬浮歌词", "桌面歌词", "pip", "picture in picture", "floating", "overlay"]
        ),
        SettingsSearchEntry(
            id: "avrcp_lockscreen_lyric",
            title: "锁屏与蓝牙 AVRCP 实时歌词",
            subtitle: "通过系统媒体中心同步当前歌词至锁屏与蓝牙设备显示屏",
            category: .lyrics,
            keywords: ["锁屏歌词", "蓝牙歌词", "avrcp", "nowplaying", "lockscreen", "仪表盘"]
        ),
        SettingsSearchEntry(
            id: "live_activity_lyric",
            title: "实验性灵动岛 Live Activity 歌词",
            subtitle: "默认关闭，开启后在灵动岛与锁屏底部以 3.5 秒节流展示歌词",
            category: .lyrics,
            keywords: ["灵动岛", "实时活动", "live activity", "dynamic island", "节流", "activitykit"]
        ),

        // MARK: 3. 桌面与锁屏小组件
        SettingsSearchEntry(
            id: "widget_studio",
            title: "桌面小组件工坊（5 款预设与实时预览）",
            subtitle: "切换液态杂志 / 水彩画廊双风格，预览 2×2 / 4×2 / 4×4 / 锁屏小组件",
            category: .widgets,
            keywords: ["小组件", "桌面小组件", "锁屏小组件", "液态杂志", "水彩画廊", "预设", "2x2", "4x2", "4x4", "widget", "widgetkit"]
        ),
        SettingsSearchEntry(
            id: "widget_appearance_sync",
            title: "小组件主题、透明度与歌词开关",
            subtitle: "调整卡片透明度、动态取色与歌词展示，立即同步至 App Groups 并刷新",
            category: .widgets,
            keywords: ["小组件透明", "小组件歌词", "小组件配色", "刷新小组件", "app group", "alpha", "widget"]
        ),

        // MARK: 4. 推荐偏好与口味画像
        SettingsSearchEntry(
            id: "recommend_mode",
            title: "推荐模式（平衡 / 熟悉 / 尝鲜）与私人 FM 自动续杯",
            subtitle: "定制发现页与私人 FM 探索策略，支持队列末尾自动续杯",
            category: .recommendation,
            keywords: ["推荐", "私人fm", "猜你喜欢", "平衡", "熟悉", "尝鲜", "续杯", "recommend", "fm", "discovery"]
        ),
        SettingsSearchEntry(
            id: "recommend_weights",
            title: "语种与曲风权重偏好（6 语种 + 4 形态 + 15 曲风）",
            subtitle: "自由加大、减少或屏蔽国语/粤语/欧美/日韩/纯音乐/Live/DJ/AI 歌曲",
            category: .recommendation,
            keywords: ["语种", "曲风", "风格", "国语", "粤语", "日语", "英语", "韩语", "纯音乐", "acg", "国风", "live", "dj", "genre", "language"]
        ),
        SettingsSearchEntry(
            id: "recommend_blacklist_reset",
            title: "推荐黑名单管理与净盘重置口味画像",
            subtitle: "管理不喜欢的歌曲/歌手黑名单，或清空本地行为画像重新学习",
            category: .recommendation,
            keywords: ["黑名单", "屏蔽", "不喜欢", "重置口味", "画像", "净盘", "blacklist", "reset", "taste"]
        ),

        // MARK: 5. 音质与声学调音
        SettingsSearchEntry(
            id: "audio_quality_tier",
            title: "默认在线播放音质与蜂窝移动网络省流",
            subtitle: "选择标准 128K / 高品 320K / 无损 SQ / Hi-Res / 蝰蛇全景声",
            category: .audioQuality,
            keywords: ["音质", "无损", "hires", "hi-res", "flac", "sq", "320k", "128k", "全景声", "蜂窝", "流量", "省流", "quality", "cellular"]
        ),
        SettingsSearchEntry(
            id: "audio_dsp_studio",
            title: "64-bit 声学调音工作台与 36 款母带预设",
            subtitle: "打开 10 段参量均衡器、低音下潜、3D 环绕与录音室混响工作台",
            category: .audioQuality,
            target: .openAudioEffectStudio,
            keywords: ["音效", "均衡器", "eq", "peq", "dsp", "蝰蛇", "哈曼", "混响", "低音", "调音", "equalizer", "viper"]
        ),
        SettingsSearchEntry(
            id: "volume_normalization",
            title: "音量均衡与防削波保护",
            subtitle: "依据 ReplayGain 自动平滑不同曲目响度落差，防止爆音削波",
            category: .audioQuality,
            keywords: ["音量均衡", "响度", "replaygain", "防削波", "夜间", "normalization", "limiter"]
        ),

        // MARK: 6. 播放与外设控制
        SettingsSearchEntry(
            id: "crossfade",
            title: "Crossfade 跨曲无缝淡入淡出",
            subtitle: "切歌或自然连播时平滑过渡淡入淡出（0 – 12 秒）",
            category: .playbackControl,
            keywords: ["淡入淡出", "无缝", "过渡", "crossfade", "gapless", "fade"]
        ),
        SettingsSearchEntry(
            id: "resume_and_climax",
            title: "启动自动续播与高潮速刷",
            subtitle: "冷启动恢复上次播放进度，或速刷歌曲副歌高潮片段",
            category: .playbackControl,
            keywords: ["自动续播", "记忆进度", "高潮", "副歌", "速刷", "resume", "climax", "autoplay"]
        ),
        SettingsSearchEntry(
            id: "audio_focus_mode",
            title: "音频焦点共存模式（标准独占 / 同播混音实验）",
            subtitle: "说明 iOS 标准独占与混音同播下锁屏及耳机线控的行为差异",
            category: .playbackControl,
            keywords: ["音频焦点", "混音", "同播", "独占", "闪避", "导航", "打断", "audio session", "focus", "mix", "duck"]
        ),
        SettingsSearchEntry(
            id: "headphone_unplug",
            title: "耳机拔出自动暂停与外设线控",
            subtitle: "断开有线或蓝牙耳机时立即暂停播放，避免外放尴尬",
            category: .playbackControl,
            keywords: ["耳机", "拔出", "断开", "暂停", "线控", "airpods", "headphone", "route"]
        ),

        // MARK: 7. 车载互联与蓝牙路由
        SettingsSearchEntry(
            id: "car_interconnect",
            title: "车载互联、64-bit 座舱声学与蓝牙车机管理",
            subtitle: "连接车机蓝牙自动切换驾驶模式、座舱声学预设与导航闪避",
            category: .carInterconnect,
            keywords: ["车载", "车机", "驾驶模式", "座舱", "蓝牙车机", "导航闪避", "蓝牙路由", "car", "driving", "cabin", "bluetooth"]
        ),
        SettingsSearchEntry(
            id: "car_driving_preview",
            title: "车载座舱声学预览与中控同步歌词",
            subtitle: "不篡改原生播放舞台，一键试听 64-bit 主驾皇帝位声场与蓝牙歌词延迟校准",
            category: .carInterconnect,
            target: .category(.carInterconnect),
            keywords: ["座舱预览", "车载声场", "皇帝位", "中控歌词", "cabin dsp", "preview"]
        ),

        // MARK: 8. 存储与缓存管理
        SettingsSearchEntry(
            id: "cache_stats_limit",
            title: "音频分片缓存统计与上限调节（512MB – 10GB）",
            subtitle: "查看音频/图片/SWR 元数据/歌词占用，支持运行时热调整上限与分项清理",
            category: .storage,
            keywords: ["缓存", "清理", "存储", "空间", "上限", "512mb", "1gb", "2gb", "5gb", "10gb", "cache", "storage", "clear"]
        ),
        SettingsSearchEntry(
            id: "local_cloud_preferences",
            title: "本地/云盘默认首开页与本地缺词联网补全",
            subtitle: "设置进入曲库时优先展示本地音乐或音乐云盘，以及缺词自动联网匹配",
            category: .storage,
            keywords: ["本地音乐", "云盘", "默认页", "缺词", "联网补全", "local", "cloud", "lyric"]
        ),

        // MARK: 9. 下载管理（严格受合规门控）
        SettingsSearchEntry(
            id: "download_settings",
            title: "下载音质、封面歌词内嵌与导出目录",
            subtitle: "设置默认下载音质、1000P 封面/歌词内嵌、独立 .lrc 及 Files 导出目录",
            category: .download,
            target: .category(.download),
            keywords: ["下载", "下载管理", "下载音质", "导出目录", "内嵌封面", "lrc", "files", "download", "export"],
            requiresDownloadPermission: true
        ),
        SettingsSearchEntry(
            id: "download_history",
            title: "最近下载记录与传输队列",
            subtitle: "查看进行中与已完成下载任务、失败重试与任务清理",
            category: .download,
            target: .downloadHistory,
            keywords: ["下载记录", "最近下载", "下载队列", "任务", "download history", "queue"],
            requiresDownloadPermission: true
        ),

        // MARK: 10. 权限与隐私中心（iOS 8 项透明说明）
        SettingsSearchEntry(
            id: "privacy_permissions",
            title: "权限与隐私中心（iOS 8 项透明控制）",
            subtitle: "查看网络、麦克风、相册仅添加、本地书签、画中画、后台、剪贴板与下载开关",
            category: .permissions,
            keywords: ["权限", "隐私", "麦克风", "相册", "剪贴板", "离线模式", "音乐下载与歌词保存", "下载开关", "privacy", "permission", "microphone", "clipboard"]
        ),

        // MARK: 11. VIP 每日守护
        SettingsSearchEntry(
            id: "vip_guardian",
            title: "VIP 每日守护与快捷指令 00:25 自动化",
            subtitle: "查看今日补签状态、BGAppRefreshTask 调度与 Apple 快捷指令 3 步指南",
            category: .vipGuardian,
            keywords: ["vip", "签到", "领vip", "每日守护", "快捷指令", "自动化", "00:25", "后台刷新", "shortcuts", "guardian"]
        ),

        // MARK: 12. 关于、更新与反馈
        SettingsSearchEntry(
            id: "app_update",
            title: "检查新版本与侧载更新（TrollStore / SideStore / AltStore）",
            subtitle: "直连 GitHub 官方正式版 Release，支持三渠道一键更新与 SHA-256 校验",
            category: .about,
            keywords: ["更新", "检查更新", "版本", "trollstore", "sidestore", "altstore", "ipa", "tipa", "sha256", "update", "release"]
        ),
        SettingsSearchEntry(
            id: "app_changelog",
            title: "历史更新日志 (CHANGELOG)",
            subtitle: "浏览微风音乐 iOS 原生重构里程碑与各版本改进记录",
            category: .about,
            target: .changelog,
            keywords: ["更新日志", "版本历史", "改动", "changelog", "release notes", "history"]
        ),
        SettingsSearchEntry(
            id: "app_feedback",
            title: "问题反馈指南与一键复制本机诊断信息",
            subtitle: "复制 iOS 版本、机型与构建环境信息，前往 GitHub Issues 高效反馈",
            category: .about,
            target: .feedbackGuide,
            keywords: ["反馈", "bug", "issue", "诊断", "日志", "github", "开源", "gpl", "feedback", "support", "about"]
        )
    ]

    /// 根据查询词与当前下载权限门控状态实时过滤并排序设置项。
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
            let subtitleLower = entry.subtitle.lowercased()
            let breadcrumbLower = entry.breadcrumb.lowercased()
            let keywordsLower = entry.keywords.map { $0.lowercased() }

            var totalScore = 0
            var allTokensMatched = true

            for token in tokens {
                var tokenScore = 0
                if titleLower == token {
                    tokenScore = 120
                } else if titleLower.hasPrefix(token) {
                    tokenScore = 95
                } else if titleLower.contains(token) {
                    tokenScore = 75
                } else if keywordsLower.contains(where: { $0 == token }) {
                    tokenScore = 70
                } else if keywordsLower.contains(where: { $0.contains(token) }) {
                    tokenScore = 52
                } else if breadcrumbLower.contains(token) {
                    tokenScore = 36
                } else if subtitleLower.contains(token) {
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
