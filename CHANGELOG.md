# Changelog

All notable changes to **BreezeMusic-iOS** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### 新增 (Added)
- **自动化 UI 冒烟与多端截屏验收流水线（`BreezeMusicUITests`）**：在 `project.yml` 新增 `BreezeMusicUITests` Target 与专用 Scheme，新增仅在 `-BreezeUITestMode` 启动参数下生效的离线演示曲目/逐字歌词种子与深浅主题切换钩子，并在 GitHub Actions 中自动驱动 iPhone（幽邃微蓝深色 + 水彩浸润浅色）与 iPad 横屏双栏模拟器完成冷启动、发现/我的/搜索/设置/全屏播放/逐字歌词/车载模式核心链路校验，通过 `xcresulttool export attachments` 自动导出全分辨率 PNG 截图与离线 `index.html` 预览画廊 Artifact。

### 修复 (Fixed)
- **全端 UI 布局纠偏与视觉瘦身（基于 14 屏实拍截图验收）**：
  - 修复浅色「水彩浸润」模式下 `BreezeFrostedSurface` 将 Metal `.colorEffect` 盖在系统 `Material` 外层导致底部导航栏与 MiniPlayer 变暗发灰的问题，恢复高透亮纯白毛玻璃质感；
  - 修复设置页在 iOS 26 下大标题与 `.searchable` 搜索框文字重叠问题（改为 `.inline` 标题），移除与系统左上角返回重复的「完成/关闭」按钮与底部冗余悬浮 MiniPlayer，缩短全部设置副标题消除 `...` 截断并去除多余分组尾注；
  - 修复 `NowPlayingSheet` 被外层 `.clipShape` / `.clipped` 裁切在安全区内导致 iPhone 顶部极光断层与 iPad 横屏底边漏出底层首页按钮的问题；
  - 修复 `PlaybackStore.handleEngineEvent` 在音频引擎空闲状态下将已恢复/预览曲目的 `positionMs` 归零覆盖导致进度显示 `00:00` 及全屏歌词整屏过度虚化的 Bug，并柔和化歌词景深模糊参数；
  - 修复车载驾驶模式顶部胶囊总宽超屏导致右侧时间戳 `03:48` 被裁切及顶部 Toast 盖住退出按钮的问题，并将竖屏 4 颗重复声学按钮收纳回顶栏座舱胶囊弹窗；
  - 精简发现页与我的页冗余元素：移除与金刚区重复的「每日推荐」大横幅、「新歌速递」重复细条、副标题问候语、搜索框多余「搜歌」标签、未登录状态重复的金色 VIP 推广横幅及歌单空态重复新建按钮，并增大底部留白防止底栏遮挡内容。
- **设置页嵌套导航栏消失修复（由自动化 UI 测试发现）**：移除 `SettingsRootView` 在外层 `NavigationStack` 内重复嵌套的第二层 `NavigationStack`（iPhone）与 `NavigationSplitView`（iPad），改为扁平化单层栈 + `.navigationDestination(item:)` 及 iPad 原生双栏布局，并将 `SettingsDownloadView`/`SettingsAboutAndFeedbackView` 中的子页跳转改为直接目标 `NavigationLink` 避免与 `[BreezeRoute]` 路径类型冲突；在 `BreezeRootShellView` 所有 `.navigationDestination(for: BreezeRoute.self)` 统一按 `route.hidesSystemNavigationBar` 恢复系统导航栏可见性，解决 iOS 17–26 推入设置页后导航栏、搜索框与完成/关闭按钮丢失的问题。
- **编译阻塞、严格并发与 CI 打包修复**：修复 `BreezeBuildInfo.resolvedAppGroupIdentifier` 在 iOS Simulator 下将 `.xctest` 测试包误判为合法 App Group 导致 `BreezeCoreTests` 失败的问题，并新增对 AltStore/SideStore 官方 `ALTAppGroups` 数组与正反向扩展重签后缀的完整支持；修复 `LocalAndCloudMusicView` 中误写类型 `LocalParsedAudioMetadata`（应为 `ParsedLocalAudioMetadata`）及对自由函数误用 `self.stripKnownAudioFileExtension` 两处编译错误；修复 `BreezeAppContainer` 中 `@Sendable` 闭包同步访问 `@MainActor` `AppPermissionCenter.isEnabled` 的 Swift 5.10 隔离编译错误；将 `BreezeWidgetsBundle` 重构为 iOS 17 / iOS 18+ 安全分流 Launcher 避免混入 `ControlWidget` 引发小组件构建或展示异常；清理 `AppIntent` / `PreferenceKey` / `PipFloatingLyricEngine` / `VipBackgroundScheduler` / `VerificationWebSheet` 的严格并发警告与跨队列隔离问题；去除 `AppIcon-1024.png` 四角透明 Alpha 通道以符合 iOS 不透明图标规范；加固 GitHub Actions 的 `generic/platform=iOS` 构建、`codesign --remove-signature` + `ldid -Hsha256` 伪签及 `arm64`/验证沙箱资产校验。
- **核心交互与未接线能力补齐**：修复 `BreezeVerificationHostModifier` SwiftUI 值捕获导致登录/VIP 弹窗双 Sheet 冲突补丁失效及风控默认 `type` 回退错误；修复后台冷启动 `AudioPlaybackIntent` 丢播控命令、私人 FM 点红心双重推荐计分与状态反相、取消收藏 fallback 恢复红心 UI 遗漏、取消云盘上传后无法重试、播放页与根壳 `isIdleTimerDisabled` 互相覆写、设置页缓存双倍计入图片体积与歌词缓存恒为 0、AVRCP 歌词开关未持久化、`autoResumeOnLaunch` 未接线、本地文件权限门控未接入、车载/搜索页封面 HTTPS 与本地文件适配、听歌识曲双重启动麦克风、未登录新建云端歌单及歌词字号滑块越界问题。
- **XcodeGen 与 GitHub Actions 构建修复**：将 `project.yml` 中主程序与两个扩展的 `info:` / `entitlements:` 生成器块改为 `INFOPLIST_FILE` 与 `CODE_SIGN_ENTITLEMENTS` 静态引用，解决 `xcodegen generate` 覆盖清空 `NSExtension`、`NSAppTransportSecurity` 及 App Group Entitlements 导致模拟器安装报错 `IXErrorDomain Code: 2 (extensionDictionary must be set)` 的问题；为 `BreezeMusicTests` 补齐 `GENERATE_INFOPLIST_FILE: YES` 与宿主优先 `@executable_path/Frameworks` `LD_RUNPATH_SEARCH_PATHS`，消除测试动态框架重复加载；移除仓库静态 `altstore-source.json` 中的空 `sha256` 字段，避免 SideStore/AltStore 订阅源哈希校验失败。
- **侧载兼容性与安全存储加固**：增强 `BreezeBuildInfo.resolvedAppGroupIdentifier` 对 AltStore/SideStore 重签后缀的动态探测；修复无 App Group 免费证书侧载时 `UserDefaults(suiteName:)` 返回无容器实例导致主题外观设置重启丢失的问题；修复 `AtomicFileStore.readCodable` 在瞬态 I/O 或首次解锁前误隔离完好文件的问题；修复 7 天续签更换沙盒容器 UUID 后本地曲库与封面路径失效的问题；为 `BreezeShaderLibrary` 增加跨 `.appex` 安全资源包探测，并为 `CoverPaletteExtractor` 补齐 SSRF 与图像头尺寸防护。
- **酷狗协议栈与推荐缓存修复**：为 `KugouSigner` 1024-bit RSA (`rsaEncryptRaw` / `rsaEncryptPKCS1`) 增加多块分片加密，解决长 Token 账号云盘上传、续期与歌单同步超长报错；修复 `KugouJSON` 双精度浮点转 `Int64` 在 `2^63` 边界的运行时溢出崩溃；统一 `KugouPlaybackResolver` 与 `StreamDiskCache` 的 `kg_v2_*_full/trial` 缓存键；修复 `CBreezeZlib` 截断流误判、`KugouClient` 循环引用、场景歌单游标重复拉取与 `SongTagMetadataCache` 落盘反转 LRU 顺序的问题。
- **C++17 DSP 与高解析音频引擎修复**：将 `BreezeDspEngine` 与 `BreezeAmbientEngine` 的 `reset()` 改为无锁原子标志由实时音频线程消费，彻底消除跨线程数据竞争；为 `BreezeAudioPlayerEngine` 增加按需延迟实例化（消除模拟器单元测试 23.6s CoreAudio HAL 阻塞）、`AVAudioEngineConfigurationChange` 蓝牙/打断自动重连恢复、DSD/超高采样率安全折算与 30s 高潮模式终点停播静音；将 `StereoSchroederReverb` 梳状延迟线扩容至 `16384` 样本。
- **主应用交互与系统集成修复**：解决根视图与登录/VIP 弹窗双重 `.breezeVerificationHost` 导致滑块验证码刚弹出即被误取消的问题；修复 `PlaybackStore.toggleFavorite` 乐观删除顺序导致取消「我喜欢」无法同步云端的问题及发现页私人 FM 红心同步；避免 `scenePhase == .inactive` 提前锁死单曲完播统计结算；修复评论页后台重绘重置与楼中楼多弹窗冲突；优化画中画悬浮歌词在未开启小窗时的 0 FPS 停表节电与单槽丢帧合并；加固 `VipBackgroundScheduler` 防二次注册崩溃与权限中心联动；将云盘外部大文件暂存移至后台线程并自动清理临时缓存。

## [2.0.0] - 2026-12-12

### 新增 (Added)
- **100% 纯原生 iOS / iPadOS 17.0+ 模块化架构重构**：建立根目录 `project.yml`（XcodeGen）与 6 个解耦的本地 Swift Packages：
  - `BreezeCore`：完整领域模型、原子持久化 (`AtomicFileStore`)、硬件 Keychain 安全会话存储 (`KeychainStore`)、防 SSRF 与图片解压炸弹安全守卫 (`SecurityGuards`)、OKLab 色彩数学、App Group 跨进程桥接与 Live Activity 共享属性；
  - `BreezeKugouKit`：纯 Swift 酷狗概念版 (`appid=3116`) 端侧直连协议栈（签名、RSA/AES、多网关容灾、短信/扫码/QQ 隔离 OAuth 登录、在线设备管理、歌单/电台/榜单/评论/云盘/分享解析）、内建 `CBreezeZlib` C 封装实现防解压炸弹的 KRC 逐字歌词解码与纯端侧听歌识曲指纹网关；
  - `BreezeRecommendation`：Swift `Actor` 端云混合个性化推荐引擎（14 天半衰期 Thompson Sampling `BetaBanditArm`、跨语种单跳扩散、4D MMR 多样性间隔与本地口味画像持久化）；
  - `BreezeDspCore`：纯 C++17 无锁零分配 64-bit Pure LTI 母带 DSP 静态内核（10 段参量均衡、36 款音效预设、5 款耳机曲线、4 档座舱声学、Schroeder 混响、真峰值限幅、三频能量遥测）与 4 路程序化心流白噪音合成器；
  - `BreezeAudioEngine`：接入 `SFBAudioEngine 0.15.0+` 与 `AVAudioEngine` 双 Deck 无缝 Crossfade、`AVAudioUnitTimePitch` 倍速升降调、实时安全 ObjC++ `BreezeMasteringAUAudioUnit` 与 `BreezeAmbientSynthHost`、HTTP Range 512MB–10GB 分片 LRU 边听边存、纯 Swift 流式本地元数据解析（含 GB18030 防乱码）、8kHz 零落盘识曲录音引擎与 `AVAudioSession`/`MPNowPlayingInfoCenter`/`MPRemoteCommandCenter` 全链路集成；
  - `BreezeDesignSystem`：幽邃微蓝 / 水彩浸润双主题、24-bin 动态封面取色 (`CoverColorRolesEngine`)、5 款编译至 `Bundle.module` 的 Metal `[[stitchable]]` 着色器、680ms OKLab 双槽溶色与 0 FPS 停帧门控、原生玻璃材质、触觉反馈与 Universal iPhone/iPad 自适应布局。
- **全业务域 SwiftUI 原生界面与交互**：
  - 发现页、每日推荐（7 天历史与快照）、猜你喜欢、独立灵感歌单、70 席电台、65 席巅峰榜、4 语种新歌速递（吸顶时间轴）；
  - 旗舰播放舞台（精密 S 臂黑胶唱机 / 2.5D 棱镜方封 / 全屏沉浸渐变 + 4 款 Metal 动态背景）、统一逐字流光歌词页、2K 歌词海报与 1000P 高清封面导出、10 段 PEQ 声学调音台与专注舱；
  - 综合搜索（原唱优先聚合与版本折叠）、歌词搜歌与 120Hz 声波听歌识曲沉浸舞台；
  - 我的曲库、歌单进阶管理（拖拽排序与 1:1 封面裁剪）、听歌排行、本地与个人云盘双页中心（Files App 共享目录 + Security-Scoped Bookmarks + 零云同步纯本地歌单）、全三层动态配色评论区、多账号与 VIP 中心；
  - 手机端车载驾驶模式全屏大触控界面、蓝牙路由探测与座舱声学自动快照切换、3 组设置中心（含同义词实时搜索与 iOS 8 项透明隐私权限中心）。
- **iOS 生态深度扩展与多端适配**：
  - `BreezeWidgets`：桌面 2×2 / 4×2 / 4×4 液态杂志 & 水彩画廊交互小组件、锁屏小组件、3.5s 节流灵动岛 Live Activity 与 `#available(iOS 18.0, *)` 控制中心 `ControlWidget`；
  - `BreezeShareExtension`：接收系统分享的酷狗歌曲/歌单链接与本地音频文件并安全交接主程序；
  - `CVPixelBufferPool` 60fps 画中画 (`AVPictureInPictureController`) 悬浮歌词、`UIPasteControl` 零弹窗剪贴板探测、Siri/快捷指令/操作按钮 `AppIntents`、每日 VIP 三层守护 (`BGAppRefreshTask` + 快捷指令自动化) 及 iPadOS 双栏自适应与外接键盘快捷键。
- **完整单元测试与纯 macOS 原生 CI 流水线**：
  - 为全部 6 个本地 Swift Package 与主 App (`BreezeMusicTests`) 建立覆盖协议、KRC、C++17 DSP、推荐算法、本地音频解析、安全守卫与跨模块装配的单元测试套件；
  - 重写 `.github/workflows/build-ios-ipa.yml`，在 `macos-26` 自动执行全套 iOS Simulator 测试、Release `arm64` 构建、由内向外 `ldid` 伪签并同源产出 SideStore/AltStore `.ipa`、TrollStore `.tipa`、`SHA256SUMS.txt` 与更新后的 `altstore-source.json`。

### 优化 (Changed)
- **安全传输与风控验证沙箱加固**：移除 `App/Info.plist` 中的全局 `NSAllowsArbitraryLoads`，收紧为酷狗音图 CDN 精准 `NSExceptionDomains` 白名单；迁移并升级 `App/Resources/verification/index.html`，全面适配 iOS 自定义 `WKURLSchemeHandler` (`breeze-verify://appassets`)、`WKScriptMessageHandler` (`VerificationBridge`) 与包含 `'wasm-unsafe-eval'` 的严格 CSP。
- **Swift 5.10 严格并发与跨包稳定性**：全面落实 `nonisolated(unsafe)` 析构资源安全、显式 `Observation` 导入与 `CBreezeZlib` 零模块冲突系统库封装，统一 `altstore-source.json`、工程清单与开源文档至 `reneryi7/BreezeMusic-iOS` v2.0.0。

### 移除 (Removed)
- 彻底清理早期基于 Android v1.3.2 移植的 Kotlin Multiplatform / Compose Multiplatform 与 Gradle 工程目录（`composeApp/`、`iosApp/`、`gradle/`、`*.gradle.kts`、`gradlew*`）及过渡期阶段性文档。

[Unreleased]: https://github.com/reneryi7/BreezeMusic-iOS/compare/v2.0.0...HEAD
[2.0.0]: https://github.com/reneryi7/BreezeMusic-iOS/releases/tag/v2.0.0
