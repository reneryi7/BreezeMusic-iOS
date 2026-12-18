import AVFoundation
import AVKit
import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Photos
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 1. 存储与缓存管理 (`SettingsStorageAndCacheView`)

/// 存储与缓存管理页（1:1 安卓无边框浮卡规范）：
/// - 实时展示 `DetailedCacheStats` 4 类缓存占比条与明细（音频分片 / 图片 / SWR 元数据 / 歌词与临时文件）；
/// - 支持 512MB – 10GB 音频分片缓存上限运行时热调整（无边框点选胶囊）；
/// - 分项清理与自绘自适应底抽屉一键全量清理；
/// - 本地/云盘默认首开页与本地曲目缺词自动联网补全开关。
public struct SettingsStorageAndCacheView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel
    @State private var showClearAllConfirm: Bool = false

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let stats = viewModel.cacheStats

        BreezeSettingsPageContainer(
            title: breezeText("存储与缓存管理", "Storage & Cache", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            // 1. 分项存储占用总览卡
            BreezeSettingsSectionCard(
                title: breezeText("分项存储占用", "Storage Breakdown", isEnglish: isEnglish),
                symbolName: "internaldrive.fill",
                accentColor: palette.brandPrimary
            ) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(breezeText("当前缓存总占用", "Total Cached Size", isEnglish: isEnglish))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                        Text(LocalMusicQueryEngine.formatBytes(stats.totalBytes))
                            .font(.system(size: 28, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(palette.textPrimary)
                    }
                    Spacer()
                    Button {
                        BreezeHaptics.lightImpact()
                        Task { await viewModel.refreshCacheStats() }
                    } label: {
                        HStack(spacing: 5) {
                            if viewModel.isRefreshingCache {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            Text(breezeText("刷新", "Refresh", isEnglish: isEnglish))
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(palette.brandPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(palette.brandPrimary.opacity(isDark ? 0.18 : 0.12), in: Capsule())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                }

                cacheDistributionBar(stats: stats)
                    .padding(.vertical, 2)

                VStack(spacing: 10) {
                    cacheLegendRow(
                        color: palette.brandPrimary,
                        title: breezeText("在线音频分片缓存", "Streaming Audio Cache", isEnglish: isEnglish),
                        detail: "\(stats.audioCachedKeysCount) 首分片 · 上限 \(viewModel.audioCacheLimit.label)",
                        bytes: stats.audioCacheBytes
                    )
                    cacheLegendRow(
                        color: palette.cyanAccent,
                        title: breezeText("封面与图片缓存", "Artwork & Image Cache", isEnglish: isEnglish),
                        detail: breezeText("磁盘 + 内存解图缓存", "Disk + memory decode cache", isEnglish: isEnglish),
                        bytes: stats.totalImageBytes
                    )
                    cacheLegendRow(
                        color: palette.violetAccent,
                        title: breezeText("SWR 歌单与发现元数据", "SWR Metadata Snapshots", isEnglish: isEnglish),
                        detail: "\(stats.swrPlaylistCount) 份歌单快照",
                        bytes: stats.totalSwrMetadataBytes
                    )
                    cacheLegendRow(
                        color: palette.amberAccent,
                        title: breezeText("歌词与临时缓存", "Lyrics & Temp Cache", isEnglish: isEnglish),
                        detail: "\(stats.lyricCacheCount) 份歌词 · 临时文件",
                        bytes: stats.lyricEstimatedBytes + stats.webViewAndTempBytes
                    )
                }
            }

            // 2. 音频分片缓存上限（运行时热更新）
            BreezeSettingsSectionCard(
                title: breezeText("音频分片缓存上限", "Audio Cache Quota", isEnglish: isEnglish),
                symbolName: "gauge.with.dots.needle.67percent",
                accentColor: palette.cyanAccent,
                footerNote: breezeText(
                    "边听边存 LRU 磁盘缓存（排除 iCloud 备份）。调低上限后将立即安全淘汰最久未播的分片，正在播放的曲目会自动 Pin 锁定保护。",
                    "LRU streaming cache excluded from iCloud backups. Lowering the cap safely evicts oldest slices while pinning the current track.",
                    isEnglish: isEnglish
                )
            ) {
                BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(AudioCacheLimit.allCases, id: \.self) { tier in
                        BreezeBorderlessChoicePill(
                            label: tier.label,
                            isSelected: viewModel.audioCacheLimit == tier,
                            accentColor: palette.cyanAccent
                        ) {
                            Task { await viewModel.setAudioCacheLimit(tier) }
                        }
                    }
                }
            }

            // 3. 分项与一键缓存清理
            BreezeSettingsSectionCard(
                title: breezeText("缓存清理", "Cache Cleanup", isEnglish: isEnglish),
                symbolName: "sparkles",
                accentColor: palette.coralAccent
            ) {
                cacheCleanupRow(
                    title: breezeText("清理在线音频分片缓存", "Clear Streaming Audio Cache", isEnglish: isEnglish),
                    symbol: "waveform.slash",
                    tint: palette.brandPrimary,
                    trailingText: LocalMusicQueryEngine.formatBytes(stats.audioCacheBytes)
                ) {
                    Task { await viewModel.clearAudioStreamCache() }
                }

                BreezeSettingsRowDivider()

                cacheCleanupRow(
                    title: breezeText("清理封面与图片缓存", "Clear Artwork & Image Cache", isEnglish: isEnglish),
                    symbol: "photo.on.rectangle.angled",
                    tint: palette.cyanAccent,
                    trailingText: LocalMusicQueryEngine.formatBytes(stats.totalImageBytes)
                ) {
                    Task { await viewModel.clearImageCache() }
                }

                BreezeSettingsRowDivider()

                cacheCleanupRow(
                    title: breezeText("清理歌单元数据与歌词缓存", "Clear Metadata & Lyrics Cache", isEnglish: isEnglish),
                    symbol: "text.bubble",
                    tint: palette.violetAccent,
                    trailingText: LocalMusicQueryEngine.formatBytes(stats.totalSwrMetadataBytes + stats.lyricEstimatedBytes)
                ) {
                    Task { await viewModel.clearSwrAndLyricCache() }
                }

                BreezeSettingsRowDivider()

                Button {
                    BreezeHaptics.warning()
                    showClearAllConfirm = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 14, weight: .bold))
                        Text(breezeText("一键清空全部缓存", "Clear All Caches", isEnglish: isEnglish))
                            .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        Spacer()
                        if viewModel.isClearingCache {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(LocalMusicQueryEngine.formatBytes(stats.totalBytes))
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                        }
                    }
                    .foregroundStyle(palette.coralAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(palette.coralAccent.opacity(isDark ? 0.16 : 0.10))
                    )
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.97))
                .disabled(viewModel.isClearingCache)
                .padding(.top, 2)
            }

            // 4. 本地曲库与云盘偏好
            BreezeSettingsSectionCard(
                title: breezeText("本地曲库与云盘偏好", "Local & Cloud Preferences", isEnglish: isEnglish),
                symbolName: "folder.fill",
                accentColor: palette.mintAccent
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(breezeText("本地 / 云盘默认首开页", "Default Local/Cloud Tab", isEnglish: isEnglish))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)

                    BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(LocalCloudDefaultTab.allCases, id: \.self) { tab in
                            BreezeBorderlessChoicePill(
                                label: tab.label,
                                isSelected: viewModel.playbackPreferences.localCloudDefaultTab == tab,
                                accentColor: palette.mintAccent
                            ) {
                                viewModel.updatePlaybackPreferences { $0.localCloudDefaultTab = tab }
                            }
                        }
                    }
                }

                BreezeSettingsRowDivider()

                BreezeSettingsToggleRow(
                    title: breezeText("本地曲目缺词自动联网补全", "Auto-fetch Missing Local Lyrics", isEnglish: isEnglish),
                    subtitle: breezeText(
                        "播放无内嵌或同名 .lrc 的本地歌曲时，在网络开启状态下自动联网匹配逐字歌词",
                        "Match online synced lyrics automatically when playing local tracks without embedded or sidecar .lrc files",
                        isEnglish: isEnglish
                    ),
                    isOn: Binding(
                        get: { viewModel.playbackPreferences.localMissingLyricOnlineFillEnabled },
                        set: { v in
                            BreezeHaptics.selection()
                            viewModel.updatePlaybackPreferences { $0.localMissingLyricOnlineFillEnabled = v }
                        }
                    ),
                    accentColor: palette.mintAccent
                )
            }
        }
        .task {
            await viewModel.refreshCacheStats()
        }
        .breezeAdaptiveBottomSheetOverlay(isPresented: $showClearAllConfirm, maxCardWidth: 420) { dismissSheet in
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(palette.coralAccent)
                        .frame(width: 36, height: 36)
                        .background(palette.coralAccent.opacity(isDark ? 0.20 : 0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    Text(breezeText("确认一键清空全部缓存？", "Clear All Caches?", isEnglish: isEnglish))
                        .font(.system(size: 17, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                }

                Text(breezeText(
                    "不会影响已收藏歌单、本地导入音乐文件、已下载曲目与账号登录状态。",
                    "Your playlists, imported local files, downloads, and login state will not be affected.",
                    isEnglish: isEnglish
                ))
                .font(.system(size: 13.5))
                .foregroundStyle(palette.textSecondary)

                HStack(spacing: 10) {
                    Button {
                        dismissSheet()
                    } label: {
                        Text(breezeText("取消", "Cancel", isEnglish: isEnglish))
                            .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(palette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(palette.surfaceVariant, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))

                    Button {
                        dismissSheet()
                        Task { await viewModel.clearAllCaches() }
                    } label: {
                        Text(breezeText("确认清空", "Clear All", isEnglish: isEnglish))
                            .font(.system(size: 14.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(palette.coralAccent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
    }

    private func cacheCleanupRow(
        title: String,
        symbol: String,
        tint: Color,
        trailingText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.lightImpact()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(isDark ? 0.18 : 0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)

                Spacer(minLength: 8)

                Text(trailingText)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.textSecondary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
        .disabled(viewModel.isClearingCache)
    }

    private func cacheDistributionBar(stats: DetailedCacheStats) -> some View {
        let total = max(Double(stats.totalBytes), 1.0)
        let audioFrac = Double(stats.audioCacheBytes) / total
        let imageFrac = Double(stats.totalImageBytes) / total
        let swrFrac = Double(stats.totalSwrMetadataBytes) / total
        let otherFrac = Double(stats.lyricEstimatedBytes + stats.webViewAndTempBytes) / total

        return GeometryReader { proxy in
            let w = max(proxy.size.width, 1)
            HStack(spacing: 2) {
                if stats.totalBytes == 0 {
                    Capsule().fill(palette.surfaceVariant)
                } else {
                    if audioFrac > 0.005 {
                        Capsule()
                            .fill(palette.brandPrimary)
                            .frame(width: max(6, w * audioFrac))
                    }
                    if imageFrac > 0.005 {
                        Capsule()
                            .fill(palette.cyanAccent)
                            .frame(width: max(6, w * imageFrac))
                    }
                    if swrFrac > 0.005 {
                        Capsule()
                            .fill(palette.violetAccent)
                            .frame(width: max(6, w * swrFrac))
                    }
                    if otherFrac > 0.005 {
                        Capsule()
                            .fill(palette.amberAccent)
                            .frame(width: max(6, w * otherFrac))
                    }
                }
            }
        }
        .frame(height: 10)
    }

    private func cacheLegendRow(color: Color, title: String, detail: String, bytes: Int64) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer()
            Text(LocalMusicQueryEngine.formatBytes(bytes))
                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(palette.textPrimary)
        }
    }
}

// MARK: - 2. iOS 8 项透明隐私与能力中心 (`SettingsPermissionsView`)

/// iOS 8 项透明隐私与能力控制中心（无边框浮卡规范）：
/// - 完整列出 `AppPermissionType.allCases` 的用途说明、隐私承诺、关闭影响及系统级实时授权状态；
/// - 内置默认关闭且隐藏的「音乐下载与歌词保存」开关，开启后设置主页、搜索结果与歌曲菜单即刻显现下载能力；
/// - 一键直跳 iOS 系统设置页。
public struct SettingsPermissionsView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Environment(\.scenePhase) private var scenePhase
    @Bindable public var viewModel: SettingsViewModel

    @State private var systemStatuses: [AppPermissionType: SystemPermissionGrantStatus] = [:]

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        BreezeSettingsPageContainer(
            title: breezeText("权限与隐私中心", "Privacy & Permissions", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            // 1. 隐私承诺总览卡
            BreezeSettingsSectionCard(
                title: breezeText("微风零追踪隐私承诺", "Zero-Tracking Privacy Commitment", isEnglish: isEnglish),
                symbolName: "checkmark.shield.fill",
                accentColor: palette.mintAccent
            ) {
                HStack(spacing: 8) {
                    Text(breezeText("当前已启用能力", "Enabled Capabilities", isEnglish: isEnglish))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                    Spacer()
                    Text("\(viewModel.permissions.enabledCount)/\(viewModel.permissions.totalCount)")
                        .font(.system(size: 13, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.mintAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(palette.mintAccent.opacity(isDark ? 0.18 : 0.12), in: Capsule())
                }

                Text(breezeText(
                    "所有能力开关均透明呈现用途、隐私边界与关闭影响。应用直连官方服务与本地沙盒，零广告 SDK、零第三方遥测上传。",
                    "Every capability transparently discloses its purpose, privacy boundary, and impact. Zero ad SDKs or third-party telemetry.",
                    isEnglish: isEnglish
                ))
                .font(.system(size: 12.5))
                .foregroundStyle(palette.textSecondary)
            }

            // 2. 逐项能力无边框卡（保留合规门控标识）
            ForEach(AppPermissionType.allCases) { permission in
                let isDownloadOptIn = (permission == .musicDownloadAndLyricSave)
                BreezeSettingsSectionCard(
                    title: isDownloadOptIn
                        ? breezeText("可选扩展能力（合规默认隐藏）", "Optional Capability (Hidden by Default)", isEnglish: isEnglish)
                        : permission.title,
                    symbolName: isDownloadOptIn ? "arrow.down.circle.fill" : "hand.raised.fill",
                    accentColor: isDownloadOptIn ? palette.amberAccent : palette.brandPrimary
                ) {
                    permissionDetailCard(permission, omitDuplicateTitle: !isDownloadOptIn)
                }
            }

            // 3. 恢复默认与跳转系统设置
            BreezeSettingsSectionCard(
                title: breezeText("权限快捷管理", "Quick Actions", isEnglish: isEnglish),
                symbolName: "gearshape.arrow.triangle.2.circlepath",
                accentColor: palette.cyanAccent,
                footerNote: breezeText(
                    "「恢复默认」仅恢复前 7 项基础能力开关，绝不会擅自替您开启「音乐下载与歌词保存」。",
                    "Restoring defaults only resets the 7 core capabilities and never enables Music Download automatically.",
                    isEnglish: isEnglish
                )
            ) {
                Button {
                    BreezeHaptics.mediumImpact()
                    viewModel.restoreDefaultCorePermissions()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.brandPrimary)
                        Text(breezeText("恢复 7 项核心能力默认开启", "Restore 7 Core Capabilities", isEnglish: isEnglish))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))

                BreezeSettingsRowDivider()

                Button {
                    BreezeHaptics.lightImpact()
                    openAppSystemSettings()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "gearshape.arrow.triangle.2.circlepath")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.cyanAccent)
                        Text(breezeText("前往 iOS「设置 → 微风音乐」管理系统授权", "Open iOS Settings → BreezeMusic", isEnglish: isEnglish))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
            }
        }
        .onAppear {
            refreshSystemGrantStatuses()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshSystemGrantStatuses()
            }
        }
    }

    private func permissionDetailCard(_ type: AppPermissionType, omitDuplicateTitle: Bool) -> some View {
        let isEnabled = viewModel.permissions.isEnabled(type)
        let sysStatus = systemStatuses[type]
        let isDownloadOptIn = (type == .musicDownloadAndLyricSave)
        let accent = isDownloadOptIn ? palette.amberAccent : palette.brandPrimary

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    if !omitDuplicateTitle {
                        Text(type.title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(palette.textPrimary)
                    }
                    HStack(spacing: 6) {
                        Text(type.badge)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(accent.opacity(isDark ? 0.18 : 0.13), in: Capsule())

                        if let sysStatus {
                            Text(sysStatus.statusLabel)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(sysStatus.isSystemGranted ? palette.mintAccent : palette.coralAccent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(
                                    (sysStatus.isSystemGranted ? palette.mintAccent : palette.coralAccent).opacity(isDark ? 0.18 : 0.13),
                                    in: Capsule()
                                )
                        }
                    }
                }

                Spacer(minLength: 8)

                Toggle(
                    "",
                    isOn: Binding(
                        get: { isEnabled },
                        set: { newValue in
                            BreezeHaptics.selection()
                            viewModel.setPermission(type, enabled: newValue)
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(BreezeCompactToggleStyle(onColor: accent))
            }

            VStack(alignment: .leading, spacing: 6) {
                permissionInfoLine(label: "用途", text: type.purposeDescription, tint: palette.textPrimary)
                permissionInfoLine(label: "隐私承诺", text: type.privacyCommitment, tint: palette.mintAccent)
                permissionInfoLine(label: "关闭影响", text: type.disabledImpactDescription, tint: palette.textSecondary)
                Text("iOS 能力：\(type.iosFrameworkCapability)")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(palette.textTertiary)
                    .padding(.top, 2)
            }

            if let actionTitle = sysStatus?.actionButtonLabel {
                Button {
                    BreezeHaptics.lightImpact()
                    openAppSystemSettings()
                } label: {
                    Label(actionTitle, systemImage: "arrow.up.forward.app")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(accent.opacity(isDark ? 0.18 : 0.12), in: Capsule())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
            }
        }
    }

    private func permissionInfoLine(label: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(label)：")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(palette.textSecondary)
        }
    }

    private func refreshSystemGrantStatuses() {
        var next: [AppPermissionType: SystemPermissionGrantStatus] = [:]

        // 1. 麦克风拾音
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            next[.microphoneRecognition] = SystemPermissionGrantStatus(
                statusLabel: "系统已授权",
                isSystemGranted: true
            )
        case .denied:
            next[.microphoneRecognition] = SystemPermissionGrantStatus(
                statusLabel: "系统已拒绝",
                isSystemGranted: false,
                actionButtonLabel: "前往 iOS 设置开启麦克风"
            )
        case .undetermined:
            next[.microphoneRecognition] = SystemPermissionGrantStatus(
                statusLabel: "首次使用时申请",
                isSystemGranted: true
            )
        @unknown default:
            break
        }

        // 2. 相册仅添加写入
        let photoStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch photoStatus {
        case .authorized, .limited:
            next[.photoLibraryAdd] = SystemPermissionGrantStatus(
                statusLabel: "系统已授权（仅添加）",
                isSystemGranted: true
            )
        case .denied, .restricted:
            next[.photoLibraryAdd] = SystemPermissionGrantStatus(
                statusLabel: "系统未授权",
                isSystemGranted: false,
                actionButtonLabel: "前往 iOS 设置开启相册写入"
            )
        case .notDetermined:
            next[.photoLibraryAdd] = SystemPermissionGrantStatus(
                statusLabel: "首次保存时申请",
                isSystemGranted: true
            )
        @unknown default:
            break
        }

        // 3. 画中画支持检测
        let pipSupported = AVPictureInPictureController.isPictureInPictureSupported()
        next[.pipFloatingLyric] = SystemPermissionGrantStatus(
            statusLabel: pipSupported ? "设备原生支持" : "当前设备不支持 PiP",
            isSystemGranted: pipSupported
        )

        // 4. 后台应用刷新状态
        #if canImport(UIKit)
        switch UIApplication.shared.backgroundRefreshStatus {
        case .available:
            next[.backgroundPlaybackAndVip] = SystemPermissionGrantStatus(
                statusLabel: "后台刷新可用",
                isSystemGranted: true
            )
        case .denied, .restricted:
            next[.backgroundPlaybackAndVip] = SystemPermissionGrantStatus(
                statusLabel: "系统后台刷新已关",
                isSystemGranted: false,
                actionButtonLabel: "前往 iOS 设置开启后台刷新"
            )
        @unknown default:
            break
        }
        #endif

        systemStatuses = next
    }

    private func openAppSystemSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #endif
    }
}

// MARK: - 3. 下载管理与队列子页 (`SettingsDownloadView` & `SettingsDownloadHistoryView`)

/// 下载管理配置页（合规门控：仅在「权限与隐私中心」手动开启下载开关后可见）。
public struct SettingsDownloadView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel
    @State private var isShowingDirectoryPicker: Bool = false

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let cfg = viewModel.downloadSnapshot.config

        BreezeSettingsPageContainer(
            title: breezeText("下载管理", "Downloads", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            // 1. 音质与格式策略
            BreezeSettingsSectionCard(
                title: breezeText("音质与格式策略", "Download Quality", isEnglish: isEnglish),
                symbolName: "hifispeaker.fill",
                accentColor: palette.brandPrimary,
                footerNote: breezeText(
                    "下载时将按所选音质请求音频流，如音源无对应高阶档位则自动无损顺延。",
                    "Downloads request the selected tier and automatically fall back to the highest available stream.",
                    isEnglish: isEnglish
                )
            ) {
                BreezeFlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(AudioQuality.allCases, id: \.self) { q in
                        BreezeBorderlessChoicePill(
                            label: q.label,
                            isSelected: cfg.defaultDownloadQuality == q,
                            accentColor: palette.brandPrimary
                        ) {
                            Task {
                                await viewModel.updateDownloadConfig { $0.defaultDownloadQuality = q }
                            }
                        }
                    }
                }
            }

            // 2. 标签、封面与歌词内嵌
            BreezeSettingsSectionCard(
                title: breezeText("标签、封面与歌词内嵌", "Metadata & Embedding", isEnglish: isEnglish),
                symbolName: "tag.fill",
                accentColor: palette.violetAccent
            ) {
                BreezeSettingsToggleRow(
                    title: breezeText("内嵌 1000P 高清专辑封面", "Embed 1000P Album Artwork", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { cfg.embedHdCover },
                        set: { v in Task { await viewModel.updateDownloadConfig { $0.embedHdCover = v } } }
                    ),
                    accentColor: palette.violetAccent
                )
                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("内嵌元数据与同步歌词标签", "Embed Synced Lyrics Tag", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { cfg.embedLyrics },
                        set: { v in Task { await viewModel.updateDownloadConfig { $0.embedLyrics = v } } }
                    ),
                    accentColor: palette.violetAccent
                )
                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("额外保存独立同名 .lrc 歌词文件", "Save Sidecar .lrc File", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { cfg.saveStandaloneLrcFile },
                        set: { v in Task { await viewModel.updateDownloadConfig { $0.saveStandaloneLrcFile = v } } }
                    ),
                    accentColor: palette.violetAccent
                )
                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("歌词导出包含双语译文", "Include Translation in Exported Lyrics", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { cfg.includeTranslationInLyric },
                        set: { v in Task { await viewModel.updateDownloadConfig { $0.includeTranslationInLyric = v } } }
                    ),
                    accentColor: palette.violetAccent
                )
                BreezeSettingsRowDivider()
                BreezeSettingsToggleRow(
                    title: breezeText("目标目录已存在同名曲目时自动跳过", "Skip Existing Tracks", isEnglish: isEnglish),
                    isOn: Binding(
                        get: { cfg.skipExistingFiles },
                        set: { v in Task { await viewModel.updateDownloadConfig { $0.skipExistingFiles = v } } }
                    ),
                    accentColor: palette.violetAccent
                )
            }

            // 3. Files App 导出与目录书签
            BreezeSettingsSectionCard(
                title: breezeText("Files App 导出与目录书签", "Export Folder & Bookmark", isEnglish: isEnglish),
                symbolName: "folder.badge.plus",
                accentColor: palette.cyanAccent,
                footerNote: breezeText(
                    "默认保存在系统「文件」App → 我的 iPhone/iPad → 微风音乐 → Downloads 目录，可直接跨 App 拷贝或导入电脑。",
                    "Saved under Files → On My iPhone/iPad → BreezeMusic → Downloads by default.",
                    isEnglish: isEnglish
                )
            ) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(cfg.customDirectoryBookmarkBase64.isEmpty ? "默认「文件」App 共享目录" : "已授权自定义导出目录")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text(cfg.downloadDirectoryPath)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(2)
                }

                BreezeSettingsRowDivider()

                Button {
                    BreezeHaptics.lightImpact()
                    isShowingDirectoryPicker = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.cyanAccent)
                        Text(breezeText("选择自定义导出文件夹 (Security-Scoped Bookmark)", "Choose Custom Export Folder", isEnglish: isEnglish))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))

                if !cfg.customDirectoryBookmarkBase64.isEmpty {
                    BreezeSettingsRowDivider()
                    Button {
                        BreezeHaptics.lightImpact()
                        Task { await viewModel.resetDownloadDirectoryToDefault() }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.coralAccent)
                            Text(breezeText("恢复默认 Documents/Downloads/ 目录", "Reset to Default Folder", isEnglish: isEnglish))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.coralAccent)
                            Spacer()
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
                }
            }

            // 4. 传输队列与记录
            BreezeSettingsSectionCard(
                title: breezeText("传输队列与记录", "Transfer Queue & History", isEnglish: isEnglish),
                symbolName: "list.bullet.rectangle",
                accentColor: palette.mintAccent
            ) {
                let active = viewModel.downloadSnapshot.badge.activeCount
                let total = viewModel.downloadSnapshot.tasks.count
                let statusText = active > 0 ? "进行中 \(active)" : "\(total) 条"

                if embeddedInSplit {
                    Button {
                        BreezeHaptics.selection()
                        viewModel.detailSubPagePath = [.downloadHistory]
                    } label: {
                        downloadHistoryLinkRow(statusText: statusText, isActive: active > 0)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
                } else {
                    NavigationLink {
                        SettingsDownloadHistoryView(viewModel: viewModel)
                    } label: {
                        downloadHistoryLinkRow(statusText: statusText, isActive: active > 0)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
                }
            }
        }
        .task {
            await viewModel.refreshDownloadSnapshot()
        }
        .fileImporter(
            isPresented: $isShowingDirectoryPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let folderURL = urls.first {
                    Task { await viewModel.setCustomDownloadDirectory(url: folderURL) }
                }
            case .failure(let error):
                viewModel.showToast("未选择文件夹：\(error.localizedDescription)")
            }
        }
    }

    private func downloadHistoryLinkRow(statusText: String, isActive: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.mintAccent)
            Text(breezeText("最近下载记录与传输队列", "Recent Downloads & Queue", isEnglish: isEnglish))
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
            Spacer()
            Text(statusText)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(isActive ? palette.brandPrimary : palette.textSecondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.textTertiary)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

/// 最近下载记录与传输队列子页。
public struct SettingsDownloadHistoryView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let tasks = viewModel.downloadSnapshot.tasks

        BreezeSettingsPageContainer(
            title: breezeText("最近下载记录", "Download History", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit,
            trailing: {
                if !tasks.isEmpty {
                    Button {
                        BreezeHaptics.lightImpact()
                        Task { await viewModel.clearCompletedDownloadHistory() }
                    } label: {
                        Text(breezeText("清空历史", "Clear", isEnglish: isEnglish))
                            .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(palette.coralAccent)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(palette.coralAccent.opacity(isDark ? 0.16 : 0.10), in: Capsule())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                }
            }
        ) {
            if tasks.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(palette.textTertiary)
                    Text(breezeText("暂无下载任务记录", "No Download History", isEnglish: isEnglish))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                    Text(breezeText("开启下载权限后，可在播放页或歌曲更多菜单中将曲目导出到本地目录。", "Once enabled in Privacy, export tracks from the player or song menu.", isEnglish: isEnglish))
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.textTertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .padding(.horizontal, 20)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(palette.cardSurface)
                )
            } else {
                BreezeSettingsSectionCard(
                    title: breezeText("任务列表（\(tasks.count)）", "Tasks (\(tasks.count))", isEnglish: isEnglish),
                    symbolName: "arrow.down.circle.fill",
                    accentColor: palette.brandPrimary
                ) {
                    ForEach(Array(tasks.enumerated()), id: \.element.id) { idx, item in
                        downloadTaskRow(item)
                        if idx < tasks.count - 1 {
                            BreezeSettingsRowDivider()
                        }
                    }
                }
            }
        }
        .task {
            await viewModel.refreshDownloadSnapshot()
        }
    }

    private func downloadTaskRow(_ item: DownloadTaskItem) -> some View {
        let isActive = item.status == .queued || item.status == .resolving || item.status == .downloading || item.status == .embedding

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.song.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text("\(item.song.artist) · \(item.actualQuality.shortBadge)")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(item.status.label)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(statusTintColor(item.status))
            }

            if isActive {
                ProgressView(value: Double(item.progress))
                    .tint(palette.brandPrimary)
                HStack {
                    if item.totalBytes > 0 {
                        Text("\(LocalMusicQueryEngine.formatBytes(item.downloadedBytes)) / \(LocalMusicQueryEngine.formatBytes(item.totalBytes))")
                            .font(.system(size: 11, design: .rounded).monospacedDigit())
                            .foregroundStyle(palette.textTertiary)
                    }
                    Spacer()
                    Button {
                        BreezeHaptics.lightImpact()
                        Task { await viewModel.cancelDownloadTask(taskId: item.taskId) }
                    } label: {
                        Text("取消")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.coralAccent)
                    }
                    .buttonStyle(.plain)
                }
            } else if item.status == .failed {
                HStack {
                    Text(item.errorMessage ?? "下载失败")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.coralAccent)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        BreezeHaptics.lightImpact()
                        Task { await viewModel.retryDownloadTask(taskId: item.taskId) }
                    } label: {
                        Text("重试")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.brandPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(palette.brandPrimary.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                HStack(spacing: 6) {
                    if item.embeddedCover {
                        metaBadge("已嵌封面")
                    }
                    if item.embeddedLyric {
                        metaBadge("已嵌歌词")
                    }
                    if !item.savedLrcPath.isEmpty {
                        metaBadge(".lrc")
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func metaBadge(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(palette.mintAccent)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(palette.mintAccent.opacity(0.14), in: Capsule())
    }

    private func statusTintColor(_ status: DownloadTaskStatus) -> Color {
        switch status {
        case .completed, .skippedExisting: return palette.mintAccent
        case .failed: return palette.coralAccent
        case .queued, .resolving, .downloading, .embedding: return palette.brandPrimary
        }
    }
}

// MARK: - 4. VIP 每日守护子页 (`SettingsVipGuardianView`)

/// VIP 每日三层守护中心（无边框浮卡规范）：
/// - 第 1 层：前台零延迟补签状态与立即补签；
/// - 第 2 层：`BGAppRefreshTask` (`com.concept.music.ios.vip.refresh`) 状态展示；
/// - 第 3 层：Apple 快捷指令「每日 00:25 自动化领 VIP」3 步确定性配置指南。
public struct SettingsVipGuardianView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let scheduler = viewModel.vipScheduler
        let record = scheduler.record
        let isDone = scheduler.isTodayAlreadyCompleted

        BreezeSettingsPageContainer(
            title: breezeText("VIP 每日守护", "VIP Daily Guardian", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            // 第 1 层
            BreezeSettingsSectionCard(
                title: breezeText("第 1 层 · 前台零延迟补签", "Tier 1 · Instant Foreground Catch-Up", isEnglish: isEnglish),
                symbolName: "crown.fill",
                accentColor: palette.vipGold
            ) {
                HStack(spacing: 12) {
                    Image(systemName: isDone ? "crown.fill" : "clock.badge.exclamationmark")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(isDone ? palette.vipGold : palette.brandPrimary)
                        .frame(width: 44, height: 44)
                        .background(
                            (isDone ? palette.vipGold : palette.brandPrimary).opacity(isDark ? 0.20 : 0.14),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(isDone ? "今日概念版 VIP 已完成领取" : "今日尚未完成 VIP 签到")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(palette.textPrimary)
                        Text(record.lastMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                if !record.lastTriggerSource.isEmpty || record.lastAttemptEpochMs > 0 {
                    HStack(spacing: 8) {
                        if !record.lastTriggerSource.isEmpty {
                            Text("来源：\(record.lastTriggerSource)")
                        }
                        if record.lastAttemptEpochMs > 0 {
                            Text("· \(formatEpochMs(record.lastAttemptEpochMs))")
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textTertiary)
                }

                Button {
                    BreezeHaptics.mediumImpact()
                    Task {
                        let res = await scheduler.triggerForegroundCatchUpIfNeeded(
                            permissionEnabled: viewModel.permissions.backgroundPlaybackAndVipEnabled,
                            force: true
                        )
                        if let res {
                            viewModel.showToast(res.message)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if scheduler.isRunningClaim {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 14, weight: .bold))
                        }
                        Text(scheduler.isRunningClaim ? "正在执行签到..." : "立即执行今日 VIP 签到")
                            .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        LinearGradient(
                            colors: [palette.brandPrimary, palette.cyanAccent],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .opacity((scheduler.isRunningClaim || !viewModel.permissions.backgroundPlaybackAndVipEnabled) ? 0.5 : 1.0)
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.97))
                .disabled(scheduler.isRunningClaim || !viewModel.permissions.backgroundPlaybackAndVipEnabled)
            }

            // 第 2 层
            BreezeSettingsSectionCard(
                title: breezeText("第 2 层 · BGAppRefreshTask 后台刷新", "Tier 2 · Background App Refresh", isEnglish: isEnglish),
                symbolName: "arrow.triangle.2.circlepath",
                accentColor: palette.cyanAccent,
                footerNote: breezeText(
                    "受 iOS 电源调度影响，后台刷新为系统尽力而为唤醒；推荐同时完成下方「快捷指令」配置以实现 100% 每日准点自动领 VIP。",
                    "Background refresh is scheduled opportunistically by iOS. Configure Shortcuts below for deterministic daily timing.",
                    isEnglish: isEnglish
                )
            ) {
                HStack {
                    Text("后台任务注册状态")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text(scheduler.isBackgroundTaskRegistered ? "已注册" : "待启动注册")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(scheduler.isBackgroundTaskRegistered ? palette.mintAccent : palette.textSecondary)
                }

                BreezeSettingsRowDivider()

                HStack {
                    Text("Task Identifier")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text(VipBackgroundScheduler.taskIdentifier)
                        .font(.system(size: 11.5, design: .rounded))
                        .foregroundStyle(palette.textSecondary)
                }

                if let nextDate = scheduler.nextScheduledDate {
                    BreezeSettingsRowDivider()
                    HStack {
                        Text("预计下次刷新窗口")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Text(nextDate.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 12.5, design: .rounded).monospacedDigit())
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                BreezeSettingsRowDivider()

                Button {
                    BreezeHaptics.lightImpact()
                    scheduler.scheduleNextRefresh()
                    viewModel.showToast("已重新提交 6 小时周期后台刷新计划")
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13.5, weight: .bold))
                        Text("重新提交后台刷新计划")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                    }
                    .foregroundStyle(palette.cyanAccent)
                    .padding(.vertical, 4)
                    .opacity(viewModel.permissions.backgroundPlaybackAndVipEnabled ? 1.0 : 0.45)
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
                .disabled(!viewModel.permissions.backgroundPlaybackAndVipEnabled)
            }

            // 第 3 层
            BreezeSettingsSectionCard(
                title: breezeText("第 3 层 · 快捷指令「每日 00:25 自动化领 VIP」", "Tier 3 · Shortcuts 00:25 Automation", isEnglish: isEnglish),
                symbolName: "wand.and.stars",
                accentColor: palette.brandPrimary
            ) {
                ForEach(VipBackgroundScheduler.shortcutAutomationGuide) { step in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: step.symbolName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.brandPrimary)
                            .frame(width: 28, height: 28)
                            .background(palette.brandPrimary.opacity(isDark ? 0.18 : 0.12), in: Circle())
                            .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("第 \(step.id) 步 · \(step.title)")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                            Text(step.detail)
                                .font(.system(size: 12))
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                    .padding(.vertical, 2)
                }

                BreezeSettingsRowDivider()

                Button {
                    BreezeHaptics.lightImpact()
                    openShortcutsApp()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.forward.app.fill")
                            .font(.system(size: 14, weight: .semibold))
                        Text("打开系统「快捷指令」App 配置 00:25 自动化")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                    }
                    .foregroundStyle(palette.brandPrimary)
                    .padding(.vertical, 5)
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
            }
        }
    }

    private func formatEpochMs(_ ms: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func openShortcutsApp() {
        #if canImport(UIKit)
        if let url = URL(string: "shortcuts://") {
            UIApplication.shared.open(url)
        }
        #endif
    }
}

// MARK: - 5. 关于微风、更新、日志与问题反馈 (`SettingsAboutAndFeedbackView`)

/// 关于、版本更新检测、更新日志、反馈指南与 GPL-3.0 开源声明页（无边框浮卡规范）。
public struct SettingsAboutAndFeedbackView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        BreezeSettingsPageContainer(
            title: breezeText("关于微风与更新", "About & Updates", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            // 1. 品牌头卡
            VStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [palette.brandPrimary, palette.cyanAccent],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 72, height: 72)
                    Image(systemName: "wind")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)
                }
                .shadow(color: palette.brandPrimary.opacity(0.32), radius: 12, x: 0, y: 6)

                VStack(spacing: 4) {
                    Text(BreezeBuildInfo.appDisplayName)
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                    Text("版本 v\(BreezeBuildInfo.appVersion) (Build \(BreezeBuildInfo.buildNumber))")
                        .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.brandPrimary)
                    Text("纯原生 iOS 17+ · Swift 5.10 · SFBAudioEngine · C++17 64-bit DSP")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textTertiary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(palette.cardSurface)
            )
            .shadow(
                color: isDark ? Color.clear : Color(rgbHex: 0x0F1D33, alpha: 0.045),
                radius: 12,
                x: 0,
                y: 4
            )

            // 2. 版本检查与侧载通道
            BreezeSettingsSectionCard(
                title: breezeText("版本检查与侧载通道", "Update & Sideload Channels", isEnglish: isEnglish),
                symbolName: "arrow.triangle.2.circlepath.circle.fill",
                accentColor: palette.brandPrimary
            ) {
                Button {
                    BreezeHaptics.lightImpact()
                    Task { await viewModel.checkForUpdates() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.brandPrimary)
                        Text(breezeText("检查官方正式版更新", "Check for Official Updates", isEnglish: isEnglish))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        updateStatusBadge
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
                .disabled(viewModel.updateCheckState == .checking)

                BreezeSettingsRowDivider()

                Button {
                    BreezeHaptics.lightImpact()
                    openSafeBrowserURL(BreezeProjectLinks.releasesPageURLString)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "safari")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.cyanAccent)
                        Text(breezeText("打开 GitHub Releases 官方发布页", "Open GitHub Releases", isEnglish: isEnglish))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))

                if case .updateAvailable(let info) = viewModel.updateCheckState {
                    BreezeSettingsRowDivider()
                    Button {
                        BreezeHaptics.mediumImpact()
                        viewModel.presentingUpdateInfo = info
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 15, weight: .bold))
                            Text("查看新版 \(info.tagName) 更新通道（TrollStore / SideStore / AltStore）")
                                .font(.system(size: 13.5, weight: .bold))
                                .multilineTextAlignment(.leading)
                            Spacer()
                        }
                        .foregroundStyle(palette.brandPrimary)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
                }
            }

            // 3. 更新日志与问题反馈
            BreezeSettingsSectionCard(
                title: breezeText("更新日志与问题反馈", "Changelog & Feedback", isEnglish: isEnglish),
                symbolName: "doc.text.magnifyingglass",
                accentColor: palette.violetAccent
            ) {
                if embeddedInSplit {
                    Button {
                        BreezeHaptics.selection()
                        viewModel.detailSubPagePath = [.changelog]
                    } label: {
                        aboutNavRow(title: breezeText("历史更新日志 (CHANGELOG)", "Release Changelog", isEnglish: isEnglish), symbol: "doc.text.magnifyingglass", tint: palette.violetAccent)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
                } else {
                    NavigationLink {
                        SettingsChangelogView()
                    } label: {
                        aboutNavRow(title: breezeText("历史更新日志 (CHANGELOG)", "Release Changelog", isEnglish: isEnglish), symbol: "doc.text.magnifyingglass", tint: palette.violetAccent)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
                }

                BreezeSettingsRowDivider()

                if embeddedInSplit {
                    Button {
                        BreezeHaptics.selection()
                        viewModel.detailSubPagePath = [.feedbackGuide]
                    } label: {
                        aboutNavRow(title: breezeText("问题反馈指南与本机诊断信息", "Feedback & Diagnostics", isEnglish: isEnglish), symbol: "ladybug.fill", tint: palette.coralAccent)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
                } else {
                    NavigationLink {
                        SettingsFeedbackGuideView(viewModel: viewModel)
                    } label: {
                        aboutNavRow(title: breezeText("问题反馈指南与本机诊断信息", "Feedback & Diagnostics", isEnglish: isEnglish), symbol: "ladybug.fill", tint: palette.coralAccent)
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
                }

                BreezeSettingsRowDivider()

                Button {
                    BreezeHaptics.lightImpact()
                    openSafeBrowserURL(BreezeProjectLinks.repositoryURLString)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.mintAccent)
                            .frame(width: 22)
                        Text("访问开源仓库 reneryi7/BreezeMusic-iOS")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
            }

            // 4. 开源许可与版权免责声明
            BreezeSettingsSectionCard(
                title: breezeText("开源许可与版权免责声明", "Open Source License & Disclaimer", isEnglish: isEnglish),
                symbolName: "scroll.fill",
                accentColor: palette.mintAccent
            ) {
                HStack {
                    Text("开源许可证")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text(BreezeBuildInfo.licenseIdentifier)
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.brandPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.brandPrimary.opacity(isDark ? 0.18 : 0.12), in: Capsule())
                }

                Text("本项目遵循 GNU General Public License v3.0 (GPL-3.0) 开源协议，源代码公开托管于 https://github.com/reneryi7/BreezeMusic-iOS。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.textSecondary)

                Text("免责声明：微风音乐仅为个人学习与技术研究用途的开源原生 iOS 音频客户端，不提供任何音乐版权内容存储、分发或付费绕过服务。所有在线音频、歌词、封面与账号权益均归原音乐服务商及版权方所有，请支持正版音乐。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.textSecondary)

                BreezeSettingsRowDivider()

                Button {
                    BreezeHaptics.lightImpact()
                    openSafeBrowserURL(BreezeProjectLinks.licenseURLString)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "scroll")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.mintAccent)
                        Text("查看 GPL-3.0 协议全文")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.brandPrimary)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
            }
        }
    }

    private func aboutNavRow(title: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22)
            Text(title)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.textTertiary)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var updateStatusBadge: some View {
        switch viewModel.updateCheckState {
        case .idle:
            Text("v\(BreezeBuildInfo.appVersion)")
                .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(palette.textSecondary)
        case .checking:
            ProgressView().controlSize(.small)
        case .upToDate:
            Text("已是最新")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(palette.mintAccent)
        case .updateAvailable(let info):
            Text("发现 \(info.tagName)")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(palette.brandPrimary)
        case .failed:
            Text("重试")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(palette.coralAccent)
        }
    }

    private func openSafeBrowserURL(_ raw: String) {
        guard SecurityGuards.isSafeBrowserHttpUrl(raw), let url = URL(string: raw) else { return }
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #endif
    }
}

// MARK: - 6. 发现新版 iOS 三渠道更新弹窗 (`AppUpdateReleaseSheetView`)

/// 发现正式版更新后的 iOS 三通道更新落地 Sheet（无边框统一视觉）：
/// 1. TrollStore 一键直装 (`apple-magnifier://install?url=...`)；
/// 2. SideStore / AltStore 订阅源一键刷新 (`sidestore://source?url=...` / `altstore://source?url=...`)；
/// 3. Safari 打开官方 GitHub Release 页下载并展示 SHA-256 哈希校验值。
public struct AppUpdateReleaseSheetView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.dismiss) private var dismiss

    public let updateInfo: AppReleaseUpdateInfo
    @State private var copiedShaToast: Bool = false

    public init(updateInfo: AppReleaseUpdateInfo) {
        self.updateInfo = updateInfo
    }

    public var body: some View {
        BreezeStageBackground {
            VStack(spacing: 0) {
                HStack {
                    Text("官方版本更新")
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Button {
                        BreezeHaptics.lightImpact()
                        dismiss()
                    } label: {
                        Text("稍后")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(palette.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(palette.surfaceVariant, in: Capsule())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 10)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        // 新版标题与发布日期
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("发现正式新版")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(palette.brandPrimary, in: Capsule())

                                Text(updateInfo.tagName)
                                    .font(.system(size: 14, weight: .heavy, design: .rounded).monospacedDigit())
                                    .foregroundStyle(palette.brandPrimary)

                                if !updateInfo.publishedAt.isEmpty {
                                    Text("· \(updateInfo.publishedAt)")
                                        .font(.system(size: 12))
                                        .foregroundStyle(palette.textTertiary)
                                }
                            }

                            Text(updateInfo.releaseTitle)
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(palette.textPrimary)

                            Text("当前版本 v\(BreezeBuildInfo.appVersion) → 最新正式版 v\(updateInfo.normalizedVersion)")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.textSecondary)
                        }

                        // 三大 iOS 更新落地渠道（无描边纯色层）
                        VStack(spacing: 10) {
                            if let trollURL = updateInfo.channels.trollStoreInstallURL {
                                updateChannelButton(
                                    title: "通道 1 · TrollStore 一键直装 (.tipa)",
                                    subtitle: updateInfo.channels.trollStoreAssetName ?? "调用 apple-magnifier:// 直接安装无签名过期版本",
                                    symbol: "bolt.shield.fill",
                                    accent: palette.brandPrimary
                                ) {
                                    openRawURL(trollURL)
                                }
                            }

                            HStack(spacing: 10) {
                                if let sideStoreURL = updateInfo.channels.sideStoreSourceURL {
                                    compactChannelButton(
                                        title: "SideStore 订阅更新",
                                        subtitle: "sidestore:// 刷新源",
                                        symbol: "arrow.clockwise.circle.fill",
                                        accent: palette.cyanAccent
                                    ) {
                                        openRawURL(sideStoreURL)
                                    }
                                }
                                if let altStoreURL = updateInfo.channels.altStoreSourceURL {
                                    compactChannelButton(
                                        title: "AltStore 订阅更新",
                                        subtitle: "altstore:// 刷新源",
                                        symbol: "square.and.arrow.down.on.square.fill",
                                        accent: palette.violetAccent
                                    ) {
                                        openRawURL(altStoreURL)
                                    }
                                }
                            }

                            if let releasePageURL = updateInfo.channels.releasePageURL {
                                updateChannelButton(
                                    title: "通道 3 · Safari 打开官方 Release 页面下载",
                                    subtitle: "查看完整资产列表与官方签名信息",
                                    symbol: "safari.fill",
                                    accent: palette.mintAccent
                                ) {
                                    openRawURL(releasePageURL)
                                }
                            }
                        }

                        // SHA-256 哈希展示与复制
                        if let sha256 = updateInfo.channels.primarySha256Display {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label("安装包 SHA-256 校验值", systemImage: "checkmark.seal.fill")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(palette.mintAccent)
                                    Spacer()
                                    Button(copiedShaToast ? "已复制" : "复制哈希") {
                                        copyToPasteboard(sha256)
                                        copiedShaToast = true
                                    }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(palette.brandPrimary)
                                    .buttonStyle(.plain)
                                }

                                Text(sha256)
                                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                                    .foregroundStyle(palette.textSecondary)
                                    .textSelection(.enabled)
                            }
                            .padding(14)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(palette.cardSurface)
                            )
                        }

                        // 更新说明正文
                        VStack(alignment: .leading, spacing: 8) {
                            Text("版本更新内容")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(palette.textPrimary)
                            Text(updateInfo.releaseNotes)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.textSecondary)
                                .lineSpacing(4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(palette.cardSurface)
                        )
                    }
                    .padding(18)
                }
            }
        }
    }

    private func updateChannelButton(
        title: String,
        subtitle: String,
        symbol: String,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.mediumImpact()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 38, height: 38)
                    .background(accent.opacity(isDark ? 0.20 : 0.13), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(palette.cardSurface)
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.975))
    }

    private func compactChannelButton(
        title: String,
        subtitle: String,
        symbol: String,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.mediumImpact()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(palette.cardSurface)
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.97))
    }

    private func openRawURL(_ url: URL) {
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #endif
    }

    private func copyToPasteboard(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
        BreezeHaptics.success()
    }
}

// MARK: - 7. 历史更新日志 (`SettingsChangelogView`) & 问题反馈指南 (`SettingsFeedbackGuideView`)

private struct BuiltinChangelogRelease: Identifiable {
    let id: String
    let version: String
    let date: String
    let headline: String
    let highlights: [String]
}

/// 内置历史更新日志页（对标仓库 `CHANGELOG.md`）。
public struct SettingsChangelogView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @State private var expandedIds: Set<String> = ["2.0.0"]

    private static let releases: [BuiltinChangelogRelease] = [
        BuiltinChangelogRelease(
            id: "2.0.0",
            version: "v2.0.0",
            date: "2026-12-12",
            headline: "纯原生 iOS 17+ / iPadOS 全面重构里程碑",
            highlights: [
                "全新纯原生 Swift + SwiftUI + C++17 64-bit DSP + Metal 架构，彻底告别跨平台框架拖累，全面支持 120Hz ProMotion 交互、物理弹簧动效与 iPadOS 双栏自适应及外接键盘快捷键。",
                "音频引擎一步到位接入 SFBAudioEngine + AVAudioEngine + 无锁 64-bit Biquad 调音台，原生支持 FLAC / ALAC / WAV / MP3 / AAC / OGG / Opus / APE / DSD 解码与 512MB–10GB 分片 LRU 边听边存。",
                "完整对标并重塑发现广场、端云混合推荐引擎（BetaBandit + 4D MMR）、综合搜索原唱折叠、歌词搜歌与「微风声纹音符」流式递进听歌识曲沉浸舞台。",
                "上线原生 WidgetKit 桌面/锁屏交互小组件（液态杂志 & 水彩画廊）、CVPixelBufferPool 60fps PiP 画中画悬浮歌词、3.5s 节流灵动岛歌词、Share Extension 与 Apple 快捷指令每日 00:25 VIP 守护。",
                "全链路安全加固：Keychain 硬件加密、AtomicFileStore 原子写盘、严格 ATS 域名白名单、防 SSRF 更新校验与合规默认隐藏下载权限开关。"
            ]
        )
    ]

    public init() {}

    public var body: some View {
        BreezeSettingsPageContainer(
            title: breezeText("历史更新日志", "Changelog", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            ForEach(Self.releases) { release in
                let isExpanded = expandedIds.contains(release.id)
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        BreezeHaptics.selection()
                        withAnimation(BreezeMotion.expressiveMicro) {
                            if isExpanded {
                                expandedIds.remove(release.id)
                            } else {
                                expandedIds.insert(release.id)
                            }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(release.version)
                                        .font(.system(size: 16, weight: .heavy, design: .rounded).monospacedDigit())
                                        .foregroundStyle(palette.brandPrimary)
                                    Text(release.date)
                                        .font(.system(size: 12, design: .rounded).monospacedDigit())
                                        .foregroundStyle(palette.textTertiary)
                                }
                                Text(release.headline)
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundStyle(palette.textPrimary)
                            }
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(palette.textTertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isExpanded {
                        BreezeSettingsRowDivider()
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(release.highlights, id: \.self) { point in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(palette.brandPrimary)
                                        .frame(width: 6, height: 6)
                                        .padding(.top, 6)
                                    Text(point)
                                        .font(.system(size: 13))
                                        .foregroundStyle(palette.textSecondary)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(palette.cardSurface)
                )
                .shadow(
                    color: isDark ? Color.clear : Color(rgbHex: 0x0F1D33, alpha: 0.045),
                    radius: 12,
                    x: 0,
                    y: 4
                )
            }
        }
    }
}

/// 问题反馈指南与一键复制本机真实 iOS 环境诊断信息页。
public struct SettingsFeedbackGuideView: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.breezeSettingsEmbeddedInSplit) private var embeddedInSplit
    @Bindable public var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let diagnosticReport = buildDiagnosticSnapshot()

        BreezeSettingsPageContainer(
            title: breezeText("问题反馈指南", "Feedback & Diagnostics", isEnglish: isEnglish),
            showsBackButton: !embeddedInSplit
        ) {
            BreezeSettingsSectionCard(
                title: breezeText("高效反馈 4 要素", "4 Tips for Great Reports", isEnglish: isEnglish),
                symbolName: "checklist",
                accentColor: palette.brandPrimary
            ) {
                feedbackChecklistRow(index: 1, title: "明确复现步骤", detail: "描述从哪个页面点击什么操作触发问题（例如：搜索页切换歌词搜歌后点击播放）。")
                BreezeSettingsRowDivider()
                feedbackChecklistRow(index: 2, title: "注明播放源与音质档位", detail: "说明是在线曲目、云盘曲目还是本地 FLAC/DSD 文件，以及是否开启了 DSP 音效或蓝牙设备。")
                BreezeSettingsRowDivider()
                feedbackChecklistRow(index: 3, title: "附带本机诊断信息", detail: "点击下方「一键复制本机诊断信息」直接粘贴到 GitHub Issue，自动脱敏不包含任何账号或 Cookie。")
                BreezeSettingsRowDivider()
                feedbackChecklistRow(index: 4, title: "优先补充截图或录屏", detail: "若涉及界面排版、歌词同步或小组件显示异常，附上截图可显著加快定位修复。")
            }

            BreezeSettingsSectionCard(
                title: breezeText("本机环境诊断摘要（零隐私泄露）", "Sanitized Diagnostics", isEnglish: isEnglish),
                symbolName: "ladybug.fill",
                accentColor: palette.coralAccent,
                footerNote: "仓库地址：https://github.com/reneryi7/BreezeMusic-iOS/issues"
            ) {
                Text(diagnosticReport)
                    .font(.system(size: 11.5, design: .rounded))
                    .foregroundStyle(palette.textSecondary)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(palette.surfaceVariant.opacity(isDark ? 0.72 : 0.65))
                    )

                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = diagnosticReport
                    #endif
                    BreezeHaptics.success()
                    viewModel.showToast("已复制脱敏本机 iOS 诊断信息")
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(size: 14, weight: .bold))
                        Text("一键复制本机诊断信息")
                            .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(palette.brandPrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.97))

                Button {
                    BreezeHaptics.lightImpact()
                    if SecurityGuards.isSafeBrowserHttpUrl(BreezeProjectLinks.newIssueURLString),
                       let url = URL(string: BreezeProjectLinks.newIssueURLString) {
                        #if canImport(UIKit)
                        UIApplication.shared.open(url)
                        #endif
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.forward.app.fill")
                            .font(.system(size: 14, weight: .semibold))
                        Text("前往 GitHub Issues 提交问题反馈")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                        Spacer()
                    }
                    .foregroundStyle(palette.coralAccent)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.98))
            }
        }
    }

    private func feedbackChecklistRow(index: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(palette.brandPrimary, in: Circle())
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func buildDiagnosticSnapshot() -> String {
        #if canImport(UIKit)
        let device = UIDevice.current
        let osLine = "\(device.systemName) \(device.systemVersion)"
        let modelLine = "\(device.model) (\(hardwareIdentifier()))"
        #else
        let osLine = ProcessInfo.processInfo.operatingSystemVersionString
        let modelLine = hardwareIdentifier()
        #endif

        let lines: [String] = [
            "App: BreezeMusic-iOS v\(BreezeBuildInfo.appVersion) (Build \(BreezeBuildInfo.buildNumber))",
            "OS: \(osLine)",
            "Device: \(modelLine)",
            "Language: \(viewModel.languageManager.languageMode.rawValue)",
            "Theme: \(viewModel.themeManager.themeMode.rawValue) / Cover: \(viewModel.themeManager.coverStyle.rawValue)",
            "Quality: \(viewModel.playbackPreferences.defaultOnlineQuality.rawValue) (CellularSaver=\(viewModel.playbackPreferences.cellularDataSaverEnabled))",
            "AudioFocus: \(viewModel.playbackPreferences.audioFocusMode.rawValue) / Crossfade: \(viewModel.playbackPreferences.crossfadeSeconds)s",
            "AudioCache: \(LocalMusicQueryEngine.formatBytes(viewModel.cacheStats.audioCacheBytes)) / Limit \(viewModel.audioCacheLimit.label)",
            "Permissions: \(viewModel.permissions.enabledCount)/\(viewModel.permissions.totalCount) (Network=\(viewModel.permissions.networkAccessEnabled), DownloadOptIn=\(viewModel.permissions.musicDownloadAndLyricSaveEnabled))",
            "LiveActivity: enabled=\(viewModel.liveActivityManager.isEnabled), systemAllowed=\(viewModel.liveActivityManager.areSystemLiveActivitiesEnabled)",
            "PiP: enabled=\(viewModel.pipEngine.preferences.enabled), supported=\(AVPictureInPictureController.isPictureInPictureSupported())",
            "Repo: https://github.com/reneryi7/BreezeMusic-iOS"
        ]
        return lines.joined(separator: "\n")
    }

    private func hardwareIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let id = mirror.children.reduce(into: "") { acc, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            acc.append(Character(UnicodeScalar(UInt8(bitPattern: value))))
        }
        return id.isEmpty ? "arm64" : id
    }
}
