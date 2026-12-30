# BreezeMusic-iOS（微风音乐 · 纯原生 iOS / iPadOS 客户端）

> **耳畔微风起，帧享真无损** —— 面向 **iOS / iPadOS 17.0+** 从零重构的 100% 纯原生 **Swift + SwiftUI + SFBAudioEngine + AVAudioEngine + C++17 64-bit DSP + Metal** 高解析音乐客户端（`v2.0.0`）。

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-iOS%2017.0%2B%20%7C%20iPadOS%2017.0%2B-000000.svg)](#)
[![Architecture](https://img.shields.io/badge/Architecture-Pure%20Native%20Swift%20%2B%20C%2B%2B17%20DSP%20%2B%20Metal-1B6EF3.svg)](#)

---

## 核心特性总览

- **高解析全格式音频引擎与零分配 64-bit 母带 DSP**：
  - 基于 **`SFBAudioEngine 0.15.0+` + `AVAudioEngine`** 实现 FLAC / ALAC / WAV / MP3 / AAC / OGG Vorbis / Opus / APE / WavPack / AIFF / DSD (`DSF`/`DFF`) 全格式解码、双 Deck 无缝 Crossfade、独立倍速/升降调与 512MB–10GB HTTP Range 分片 LRU 边听边存。
  - 纯 **C++17** 编写的 64-bit Pure LTI 母带 `AUAudioUnit` (`BreezeMasteringAUAudioUnit`)：支持 10 段参量均衡器 (PEQ)、36 款音效预设、5 款耳机曲线、A/B/C 调音槽、4 档座舱声学、Schroeder 混响、真峰值限幅与三频律动遥测，实时渲染线程严守零堆分配、零互斥锁、零 ObjC/Swift 派发。
  - 4 路程序化心流白噪音（雨夜 / 黑胶 / 篝火 / 潮汐）通过零分配 `AVAudioSourceNode` 直混主总线，并内置番茄钟专注舱。
- **Metal 渲染、120Hz ProMotion 与旗舰播放舞台**：
  - **幽邃微蓝 / 水彩浸润**双主题与 24-bin 动态封面取色，支持 **精密 S 臂黑胶唱机 / 2.5D 棱镜方封 / 全屏沉浸渐变** 3 款播放封面，以及 **封面虚化 / 流体极光 / 律动光晕 / 暗夜星尘** 4 款 GPU Metal 着色器动态背景（680ms OKLab 双槽溶色 + 暂停/离页 0 FPS 停帧门控，iOS 18+ 渐进增强 `MeshGradient`）。
  - 统一逐字流光歌词引擎（双语译文、罗马音、阶梯景深模糊、无缝间奏波点、点击帧级精准定位）及 2K 歌词海报 / 1000P 高清封面导出。
- **发现生态、端云混合推荐与纯端侧听歌识曲**：
  - 完整覆盖发现页、每日推荐（含历史快照）、猜你喜欢、独立灵感歌单、8 分类 70 席电台、65 席巅峰榜、4 语种新歌速递与原唱优先聚合搜索 / 歌词搜歌。
  - 独立 Swift `Actor` 端云混合推荐引擎（14 天半衰期 Thompson Sampling `BetaBanditArm` + 4D MMR 多样性间隔 + 口味画像管理）。
  - 免登录纯端侧 **听歌识曲**（`AVAudioSession` `.measurement` 模式 8kHz PCM 零落盘内存环形缓冲，3.6s 流式早停），支持桌面快捷菜单、锁屏小组件、iOS 18+ 控制中心 `ControlWidget` 与 Action Button / Siri 一键直达。
- **我的曲库、本地/云盘双页中心与评论社区**：
  - 支持 iOS「文件 (Files)」共享目录开箱即用、外部文件夹 Security-Scoped Bookmarks 持久化授权、纯 Swift 流式元数据解析（含 GB18030 防乱码）、零云同步纯本地歌单以及个人音乐云盘 6 步流式分片上传与管理。
  - 全三层动态封面配色评论区（含专辑/歌单资源评论与动图表情预览）、多账号切换、短信/官方扫码/QQ 隔离扫码登录与在线设备管理。
- **iOS / iPadOS 全景原生生态集成**：
  - **WidgetKit 桌面与锁屏交互小组件**（2×2 / 4×2 / 4×4 液态杂志 & 水彩画廊双风格 + 5 款精选预设 + iOS 18+ `ControlWidget`）；
  - **Live Activities 灵动岛与锁屏实时歌词**（3.5s 换句节流防限流）；
  - **`CVPixelBufferPool` 60fps PiP 画中画悬浮歌词**；
  - **`BreezeShareExtension` 系统分享扩展**与基于 `UIPasteControl` 的 iOS 16+ 零弹窗剪贴板口令探测；
  - **Siri / 快捷指令 `AppIntents`** 与每日 VIP 三层守护（前台即时补签 + `BGAppRefreshTask` + 快捷指令定时自动化）；
  - **车载互联与 64-bit 座舱声学中心**：蓝牙音频路由自动四分类识别 + 4 款 64-bit 座舱声场（不替换原生旗舰播放舞台，支持顶栏胶囊与更多面板一键呼出座舱声学浮层）+ 导航智能谱闪避 + AVRCP 车载同步歌词；
  - **iPhone / iPadOS Universal 自适应布局**：iPad 横屏自动激活双栏平铺、Master-Detail 设置与合并式宽屏播放舞台，并支持外接硬件键盘快捷键（`Space`、`⌘←/→`、`⌘F`、`⌘K`、`⌘L`、`⌘,`）。

---

## 模块化原生工程结构

`BreezeMusic-iOS` v2.0.0 彻底移除早期 KMP / Compose Multiplatform 与 Gradle 体系，采用 **XcodeGen + 6 个本地 Swift Packages + 2 个系统扩展** 架构：

```text
BreezeMusic-iOS/
├── project.yml                       # XcodeGen 工程规范（4 Targets: 主 App + 2 Extensions + Tests）
├── Packages/
│   ├── BreezeCore/                   # 领域模型、AtomicFileStore、KeychainStore、SecurityGuards、OKLab 与 App Group 桥接
│   ├── BreezeKugouKit/               # 纯 Swift 酷狗概念版 (appid=3116) 协议栈、CBreezeZlib、KRC 解码、识曲与分享解析
│   ├── BreezeRecommendation/         # 端云混合个性化推荐引擎（14 天半衰期 Thompson Sampling + 4D MMR）
│   ├── BreezeDspCore/                # 纯 C++17 零分配 64-bit Pure LTI 母带 DSP 内核与 4 路白噪音合成器
│   ├── BreezeAudioEngine/            # SFBAudioEngine (0.15.0+) + AVAudioEngine + ObjC++ AUv3 + 分片 LRU 缓存 + 本地解析
│   └── BreezeDesignSystem/           # 品牌色系、CoverColorRolesEngine、Metal 着色器库、弹簧动效与自适应布局
├── App/                              # Universal iPhone & iPadOS 主程序（8 大业务域 + 6 大系统集成 + WASM 安全验证沙箱）
├── Extensions/
│   ├── BreezeWidgets/                # WidgetKit 桌面/锁屏小组件 + Live Activity + iOS 18+ ControlWidget
│   └── BreezeShareExtension/         # 系统分享扩展（接收外部分享链接、口令与音频文件）
└── Tests/                            # 主工程集成与合规红线单元测试套件
```

### 核心工程与安全原则
1. **实时音频绝对安全**：`BreezeMasteringAUAudioUnit` 与 `BreezeAmbientSynthHost` 渲染回调严格执行纯 C++ 路径，零堆分配、零锁、零 ObjC/Swift 运行时开销。
2. **iOS 17.0+ 全面兼容**：所有 iOS 18+ 增强 API（`MeshGradient`、`ControlWidget`、`onScrollGeometryChange`）均严格通过 `#available(iOS 18.0, *)` 守卫并提供完整 iOS 17 降级路径；全部扩展满足 `APPLICATION_EXTENSION_API_ONLY = YES`。
3. **车载体验边界说明**：提供蓝牙路由自动识别、64-bit 座舱声学中心浮层、导航语音闪避与 AVRCP 车载同步歌词支持（完整保留原生旗舰黑胶/方封/沉浸播放舞台，不篡改播放页 UI），专注通用侧载与巨魔生态兼容，**不集成 Apple 受限的 CarPlay 车载投屏能力**。
4. **最小权限与安全传输**：`Info.plist` 移除全局明文放行 (`NSAllowsArbitraryLoads`)，仅对必要酷狗音图 CDN 子域配置精准 ATS 例外；核心登录与用户会话强制 HTTPS 并受硬件 Keychain（禁止 iCloud 备份迁移）保护；WKWebView 安全风控验证运行于严格 CSP 的自定义 `breeze-verify://` 沙箱。

---

## 获取与安装（单一完整版）

CI 仅维护并同源产出包含主 App、`BreezeWidgets` 与 `BreezeShareExtension` 的单一完整版安装包：

- **SideStore / AltStore 一键订阅源**：
  - 在 SideStore / AltStore 中添加源 URL：`https://raw.githubusercontent.com/reneryi7/BreezeMusic-iOS/main/altstore-source.json`
  - 对应安装包：`BreezeMusic-v2.0.0-iOS-sideload.ipa`（同样适用于 Sideloadly / Feather / ESign）
- **TrollStore（巨魔商店）永久免签安装**：
  - 从 GitHub Releases 下载同源伪签包：`BreezeMusic-v2.0.0-iOS-TrollStore.tipa`
  - 配合发布的 `SHA256SUMS.txt` 校验文件完整性后导入 TrollStore 即可安装。

> 系统要求：**iOS 17.0 或 iPadOS 17.0 及以上**（`arm64` Universal 通用包，同时适配 iPhone 与 iPad）。

---

## 从源码构建（macOS / CI）

### 环境要求
- macOS 15.4+ / macOS 26+ 与 Xcode 26+（兼容 `SFBAudioEngine 0.15.0+` 传递依赖的 Swift 6.1+ 工具链与 iOS 17.0+ 部署目标）
- Homebrew 安装 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 与 `ldid-procursus`（仅无证书伪签打包需要）

### 本地生成工程与运行测试
```bash
# 1. 安装 XcodeGen
brew install xcodegen

# 2. 根据 project.yml 生成原生 BreezeMusic.xcodeproj
xcodegen generate --spec project.yml

# 3. 使用 Xcode 打开工程或命令行运行单元测试
open BreezeMusic.xcodeproj
xcodebuild test \
  -project BreezeMusic.xcodeproj \
  -scheme BreezeMusic \
  -destination "platform=iOS Simulator,name=iPhone 16" \
  CODE_SIGNING_ALLOWED=NO
```

### GitHub Actions 云端流水线
推送至 `main` 或打 `v*` 标签后，[`.github/workflows/build-ios-ipa.yml`](.github/workflows/build-ios-ipa.yml) 默认在 `macos-26-intel`（自动确保 Xcode 26+，且支持通过 `workflow_dispatch` 手动切换 `macos-26-intel` / `macos-26` / `macos-15` 与可选跳过 UI 截屏测试）运行：
1. 生成工程并解析 6 个本地包与远程 `SFBAudioEngine`；
2. 在 iOS Simulator 上自动解析各包 Scheme 并运行全部 6 个本地 Package 与 `BreezeMusicTests` 单元测试；
3. 编译 `arm64` Release 无签 App Bundle，使用 `ldid` 由内向外对动态库、扩展与主程序注入各自 Entitlements 伪签；
4. 产出 `BreezeMusic-v2.0.0-iOS-sideload.ipa`、`BreezeMusic-v2.0.0-iOS-TrollStore.tipa`、`SHA256SUMS.txt` 与更新后的 `altstore-source.json`。

---

## 开源协议、隐私与合规声明

- 本项目遵循 **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)** 开源发布，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- 本项目为非商业性质的客户端音频工程与原生开发学习研究项目，不提供、不存储、不分发任何受版权保护的音频内容；全部音乐作品与相关版权归属原始版权方与对应平台所有。
- 涉及本地离线保存的可选功能默认关闭并隐藏于应用内「权限与隐私中心」，仅在用户明确知情并手动开启后生效；请严格遵守当地法律法规与内容授权协议，切勿用于任何商业或侵权用途。
