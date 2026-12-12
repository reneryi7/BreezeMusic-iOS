import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Shared Dynamic Opaque Sheet Scaffold (WCAG AA + CoverColorRoles 3-Stop Gradient)

/// 播放页全系列配套弹窗统一底面：基于 `CoverColorRoles.sheetBackgroundGradient` 不透明三段渐变 + WCAG AA 自适应文字。
internal struct BreezePlayerSheetScaffold<HeaderTrailing: View, Content: View>: View {
    let title: String
    let subtitle: String?
    let roles: CoverColorRoles
    let onDismiss: () -> Void
    let headerTrailing: () -> HeaderTrailing
    let content: () -> Content

    init(
        title: String,
        subtitle: String? = nil,
        roles: CoverColorRoles,
        onDismiss: @escaping () -> Void,
        @ViewBuilder headerTrailing: @escaping () -> HeaderTrailing = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.roles = roles
        self.onDismiss = onDismiss
        self.headerTrailing = headerTrailing
        self.content = content
    }

    var body: some View {
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)

        ZStack {
            roles.sheetBackgroundGradient
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // 顶部抓取把手
                Capsule(style: .continuous)
                    .fill(primaryInk.opacity(0.22))
                    .frame(width: 38, height: 4.5)
                    .padding(.top, 10)
                    .padding(.bottom, 10)

                // 标题栏
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(primaryInk)
                            .lineLimit(1)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    headerTrailing()

                    Button {
                        BreezeHaptics.selection()
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(primaryInk.opacity(0.82))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(primaryInk.opacity(roles.isDark ? 0.12 : 0.08)))
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())
                    .accessibilityLabel("关闭\(title)")
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

                Rectangle()
                    .fill(primaryInk.opacity(roles.isDark ? 0.08 : 0.07))
                    .frame(height: 0.7)

                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .preferredColorScheme(roles.isDark ? .dark : .light)
    }
}

// MARK: - 1. PlayQueueSheet (Redesigned Header + Climax Toggle + Locate + Reorder + Recent Queues)

/// 播放队列浮层：支持模式切换、Climax 30s 高潮速刷开关、一键定位当前播放、清空确认、拖拽重排与最近队列切换。
public struct PlayQueueSheet: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: QueueTab = .current
    @State private var isEditingOrder: Bool = false
    @State private var showClearConfirm: Bool = false
    @State private var locateTrigger: Int = 0

    private enum QueueTab: String, CaseIterable {
        case current = "当前队列"
        case recent = "最近队列"
    }

    public init(bindings: PlayerStageBindings, roles: CoverColorRoles) {
        self.bindings = bindings
        self.roles = roles
    }

    public var body: some View {
        let state = bindings.state
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.07 : 0.05)

        BreezePlayerSheetScaffold(
            title: "播放队列",
            subtitle: "共 \(state.queue.count) 首曲目 · \(state.playMode.label)",
            roles: roles,
            onDismiss: { dismiss() },
            headerTrailing: {
                if !state.recentQueues.isEmpty {
                    Picker("", selection: $selectedTab) {
                        ForEach(QueueTab.allCases, id: \.self) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 152)
                }
            }
        ) {
            if selectedTab == .current {
                VStack(spacing: 0) {
                    // 重做队列顶栏：播放模式 + Climax 30s 高潮速刷 + 一键定位 + 排序 + 清空
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            queueActionPill(
                                icon: playModeSymbol(state.playMode),
                                label: state.playMode.label,
                                isActive: false,
                                primaryInk: primaryInk,
                                cardFill: cardFill
                            ) {
                                BreezeHaptics.selection()
                                bindings.actions.onCyclePlayMode()
                            }

                            queueActionPill(
                                icon: "flame.fill",
                                label: state.climaxModeEnabled ? "高潮30s · 开" : "高潮30s",
                                isActive: state.climaxModeEnabled,
                                primaryInk: primaryInk,
                                cardFill: cardFill
                            ) {
                                BreezeHaptics.mediumImpact(intensity: 0.72)
                                bindings.actions.onToggleClimaxMode()
                            }

                            if !state.queue.isEmpty {
                                queueActionPill(
                                    icon: "scope",
                                    label: "定位当前",
                                    isActive: false,
                                    primaryInk: primaryInk,
                                    cardFill: cardFill
                                ) {
                                    BreezeHaptics.selection()
                                    locateTrigger += 1
                                }

                                queueActionPill(
                                    icon: isEditingOrder ? "checkmark.circle.fill" : "arrow.up.arrow.down",
                                    label: isEditingOrder ? "完成排序" : "拖拽排序",
                                    isActive: isEditingOrder,
                                    primaryInk: primaryInk,
                                    cardFill: cardFill
                                ) {
                                    BreezeHaptics.selection()
                                    withAnimation(BreezeMotion.expressiveMicro) {
                                        isEditingOrder.toggle()
                                    }
                                }

                                queueActionPill(
                                    icon: "trash",
                                    label: "清空",
                                    isActive: false,
                                    primaryInk: Color(rgbHex: 0xFF5A6E),
                                    cardFill: Color(rgbHex: 0xFF5A6E).opacity(roles.isDark ? 0.14 : 0.10)
                                ) {
                                    BreezeHaptics.warning()
                                    showClearConfirm = true
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                    }

                    if state.queue.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "music.note.list")
                                .font(.system(size: 34, weight: .light))
                                .foregroundStyle(secondaryInk.opacity(0.65))
                            Text("播放队列为空")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(primaryInk)
                            Text("去发现页或曲库挑几首好歌加入播放吧")
                                .font(.system(size: 12.5))
                                .foregroundStyle(secondaryInk)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollViewReader { proxy in
                            List {
                                ForEach(Array(state.queue.enumerated()), id: \.element.id) { idx, song in
                                    let isCurrent = song.id == state.currentSong?.id || idx == state.currentIndex
                                    HStack(spacing: 12) {
                                        if isCurrent {
                                            Image(systemName: state.isPlaying ? "waveform" : "play.fill")
                                                .font(.system(size: 12.5, weight: .bold))
                                                .foregroundStyle(roles.controlAccent)
                                                .frame(width: 22)
                                        } else {
                                            Text("\(idx + 1)")
                                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                                .foregroundStyle(secondaryInk)
                                                .frame(width: 22)
                                        }

                                        VStack(alignment: .leading, spacing: 2.5) {
                                            HStack(spacing: 6) {
                                                Text(song.title)
                                                    .font(.system(size: 14.5, weight: isCurrent ? .bold : .medium, design: .rounded))
                                                    .foregroundStyle(isCurrent ? roles.controlAccent : primaryInk)
                                                    .lineLimit(1)

                                                if song.isHiRes || song.isLossless {
                                                    Text(song.isHiRes ? "Hi-Res" : "SQ")
                                                        .font(.system(size: 9, weight: .bold, design: .rounded))
                                                        .foregroundStyle(roles.controlAccent)
                                                        .padding(.horizontal, 4.5)
                                                        .padding(.vertical, 1.5)
                                                        .background(Capsule().fill(roles.controlAccent.opacity(0.16)))
                                                }
                                            }

                                            Text(song.artist.isEmpty ? "未知歌手" : song.artist)
                                                .font(.system(size: 12))
                                                .foregroundStyle(secondaryInk)
                                                .lineLimit(1)
                                        }

                                        Spacer(minLength: 6)

                                        if !isEditingOrder {
                                            Button {
                                                BreezeHaptics.lightImpact(intensity: 0.6)
                                                bindings.actions.onRemoveFromQueue(song)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .foregroundStyle(secondaryInk)
                                                    .frame(width: 28, height: 28)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("从队列移除 \(song.title)")
                                        }
                                    }
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        guard !isEditingOrder else { return }
                                        BreezeHaptics.selection()
                                        bindings.actions.onPlayQueueSong(song)
                                    }
                                    .listRowBackground(
                                        isCurrent
                                            ? roles.controlAccent.opacity(roles.isDark ? 0.13 : 0.09)
                                            : Color.clear
                                    )
                                    .listRowSeparatorTint(primaryInk.opacity(0.08))
                                    .id(song.id)
                                }
                                .onMove { source, destination in
                                    guard let fromIdx = source.first else { return }
                                    let toIdx = destination > fromIdx ? destination - 1 : destination
                                    if fromIdx != toIdx {
                                        BreezeHaptics.selection()
                                        bindings.actions.onMoveQueueItem(fromIdx, toIdx)
                                    }
                                }
                            }
                            .listStyle(.plain)
                            .scrollContentBackground(.hidden)
                            .environment(\.editMode, .constant(isEditingOrder ? .active : .inactive))
                            .onAppear {
                                if let curId = state.currentSong?.id {
                                    proxy.scrollTo(curId, anchor: .center)
                                }
                            }
                            .onChange(of: locateTrigger) { _, _ in
                                if let curId = state.currentSong?.id {
                                    withAnimation(BreezeMotion.lyricSmoothScroll) {
                                        proxy.scrollTo(curId, anchor: .center)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                // 最近队列历史
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(state.recentQueues) { saved in
                            let isActiveQueue = saved.id == state.activeQueueId
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(saved.title.isEmpty ? "历史队列" : saved.title)
                                            .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                                            .foregroundStyle(isActiveQueue ? roles.controlAccent : primaryInk)
                                            .lineLimit(1)
                                        if isActiveQueue {
                                            Text("当前")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundStyle(roles.onPrimary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(roles.controlAccent))
                                        }
                                    }
                                    Text("\(saved.songs.count) 首曲目")
                                        .font(.system(size: 12))
                                        .foregroundStyle(secondaryInk)
                                }
                                Spacer()
                                if !isActiveQueue {
                                    Button {
                                        BreezeHaptics.lightImpact()
                                        bindings.actions.onDeleteRecentQueue(saved.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 13))
                                            .foregroundStyle(secondaryInk)
                                            .frame(width: 30, height: 30)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill))
                            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .onTapGesture {
                                BreezeHaptics.selection()
                                bindings.actions.onSwitchRecentQueue(saved.id)
                                selectedTab = .current
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .confirmationDialog("确定清空当前播放队列吗？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空全部曲目", role: .destructive) {
                BreezeHaptics.warning()
                bindings.actions.onClearQueue()
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func queueActionPill(
        icon: String,
        label: String,
        isActive: Bool,
        primaryInk: Color,
        cardFill: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(label)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(isActive ? roles.onPrimary : primaryInk)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(isActive ? roles.controlAccent : cardFill)
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
    }

    private func playModeSymbol(_ mode: PlayMode) -> String {
        switch mode {
        case .repeatAll: return "repeat"
        case .repeatOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }
}

// MARK: - 2. PlayerMoreControlSheet

/// 播放页更多控制抽屉：倍速/变调、睡眠定时、KTV 伴奏、封面/背景切换、声学工作台、专注舱、手机车载模式与权限守门下载入口。
public struct PlayerMoreControlSheet: View {
    public let song: Song
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles
    public let onOpenSpeedPitch: () -> Void
    public let onOpenSleepTimer: () -> Void
    public let onOpenAudioEffect: () -> Void
    public let onOpenFocusPod: () -> Void
    public let onOpenSongDetail: () -> Void
    public let onOpenSongDownload: () -> Void
    public let onOpenHdArtwork: () -> Void
    public let onOpenLyricPoster: () -> Void

    @Environment(\.dismiss) private var dismiss

    public init(
        song: Song,
        bindings: PlayerStageBindings,
        roles: CoverColorRoles,
        onOpenSpeedPitch: @escaping () -> Void,
        onOpenSleepTimer: @escaping () -> Void,
        onOpenAudioEffect: @escaping () -> Void,
        onOpenFocusPod: @escaping () -> Void,
        onOpenSongDetail: @escaping () -> Void,
        onOpenSongDownload: @escaping () -> Void,
        onOpenHdArtwork: @escaping () -> Void,
        onOpenLyricPoster: @escaping () -> Void
    ) {
        self.song = song
        self.bindings = bindings
        self.roles = roles
        self.onOpenSpeedPitch = onOpenSpeedPitch
        self.onOpenSleepTimer = onOpenSleepTimer
        self.onOpenAudioEffect = onOpenAudioEffect
        self.onOpenFocusPod = onOpenFocusPod
        self.onOpenSongDetail = onOpenSongDetail
        self.onOpenSongDownload = onOpenSongDownload
        self.onOpenHdArtwork = onOpenHdArtwork
        self.onOpenLyricPoster = onOpenLyricPoster
    }

    public var body: some View {
        let state = bindings.state
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.08 : 0.05)

        BreezePlayerSheetScaffold(
            title: "更多播控",
            subtitle: "\(song.title) · \(song.artist)",
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // 1. 曲目摘要头卡
                    HStack(spacing: 12) {
                        PlayerArtworkImage(
                            urlString: song.coverUrl,
                            sizeToken: "240",
                            accentColor: roles.primary,
                            placeholderSymbolSize: 20
                        )
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onTapGesture {
                            dismiss()
                            onOpenHdArtwork()
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.title)
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)
                            Text(song.artist.isEmpty ? "未知歌手" : song.artist)
                                .font(.system(size: 12.5))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)

                        Button {
                            BreezeHaptics.lightImpact()
                            dismiss()
                            bindings.actions.onShareSong(song)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(primaryInk)
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(cardFill))
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle())
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                    // 2. 高频快捷功能 4 列网格
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
                    LazyVGrid(columns: columns, spacing: 10) {
                        moreTile(
                            icon: "gauge.with.dots.needle.67percent",
                            title: "倍速变调",
                            badge: speedPitchShortBadge(state),
                            isActive: abs(state.playbackSpeed - 1.0) > 0.01 || abs(state.pitchSemitones) > 0.05,
                            primaryInk: primaryInk,
                            cardFill: cardFill
                        ) {
                            dismiss()
                            onOpenSpeedPitch()
                        }

                        moreTile(
                            icon: "moon.zzz.fill",
                            title: "睡眠定时",
                            badge: sleepTimerShortBadge(state.sleepTimer),
                            isActive: state.sleepTimer.isActive,
                            primaryInk: primaryInk,
                            cardFill: cardFill
                        ) {
                            dismiss()
                            onOpenSleepTimer()
                        }

                        moreTile(
                            icon: "waveform.path.ecg",
                            title: "声学调音",
                            badge: state.audioEffectConfig.isEnabled ? state.audioEffectConfig.currentPreset.label : "直通",
                            isActive: state.audioEffectConfig.isEnabled,
                            primaryInk: primaryInk,
                            cardFill: cardFill
                        ) {
                            dismiss()
                            onOpenAudioEffect()
                        }

                        moreTile(
                            icon: "cloud.rain.fill",
                            title: "心流专注",
                            badge: state.focusPodState.isRunning ? state.focusPodState.formattedRemaining : (state.ambientMixerState.masterEnabled ? "白噪音开" : nil),
                            isActive: state.focusPodState.isRunning || state.ambientMixerState.masterEnabled,
                            primaryInk: primaryInk,
                            cardFill: cardFill
                        ) {
                            dismiss()
                            onOpenFocusPod()
                        }

                        moreTile(
                            icon: "mic.slash.fill",
                            title: "KTV 伴奏",
                            badge: song.hasAccompaniment ? (state.accompanyModeEnabled ? "伴奏中" : "可切换") : "暂无",
                            isActive: state.accompanyModeEnabled,
                            primaryInk: primaryInk,
                            cardFill: cardFill
                        ) {
                            BreezeHaptics.selection()
                            bindings.actions.onToggleAccompanyMode()
                        }

                        moreTile(
                            icon: "car.fill",
                            title: "驾驶模式",
                            badge: state.isCarModeActive ? state.carCabinAcousticMode.shortBadge : nil,
                            isActive: state.isCarModeActive,
                            primaryInk: primaryInk,
                            cardFill: cardFill
                        ) {
                            dismiss()
                            bindings.actions.onOpenCarDrivingMode()
                        }

                        moreTile(
                            icon: "photo.artframe",
                            title: "歌词海报",
                            badge: "2K导出",
                            isActive: false,
                            primaryInk: primaryInk,
                            cardFill: cardFill
                        ) {
                            dismiss()
                            onOpenLyricPoster()
                        }

                        moreTile(
                            icon: "photo.fill",
                            title: "高清封面",
                            badge: "1000P",
                            isActive: false,
                            primaryInk: primaryInk,
                            cardFill: cardFill
                        ) {
                            dismiss()
                            onOpenHdArtwork()
                        }
                    }

                    // 3. 封面样式快速切换
                    VStack(alignment: .leading, spacing: 9) {
                        Text("封面视觉样式")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                        HStack(spacing: 8) {
                            ForEach(PlayerCoverStyle.allCases) { style in
                                let selected = state.coverStyle == style
                                Button {
                                    BreezeHaptics.selection()
                                    bindings.actions.onSelectCoverStyle(style)
                                } label: {
                                    Text(style.label)
                                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                        .foregroundStyle(selected ? roles.onPrimary : primaryInk)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(
                                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                .fill(selected ? roles.controlAccent : cardFill)
                                        )
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                            }
                        }
                    }

                    // 4. 动态背景快速切换 + 封面动态取色开关
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text("播放舞台背景")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(secondaryInk)
                            Spacer()
                            Toggle("封面智能取色", isOn: Binding(
                                get: { state.dynamicCoverAccentEnabled },
                                set: { enabled in
                                    BreezeHaptics.selection()
                                    bindings.actions.onSetDynamicCoverAccentEnabled(enabled)
                                }
                            ))
                            .labelsHidden()
                            .tint(roles.toggleOnTrack)
                            Text("封面取色")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(secondaryInk)
                        }

                        HStack(spacing: 8) {
                            ForEach(PlayerStageBackgroundStyle.allCases) { bg in
                                let selected = state.backgroundStyle == bg
                                Button {
                                    BreezeHaptics.selection()
                                    bindings.actions.onSelectBackgroundStyle(bg)
                                } label: {
                                    Text(bg.label)
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                        .foregroundStyle(selected ? roles.onPrimary : primaryInk)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(
                                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                .fill(selected ? roles.controlAccent : cardFill)
                                        )
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                            }
                        }
                    }

                    // 5. 曲目详情、歌单与严格合规守门的下载入口
                    VStack(spacing: 0) {
                        moreListRow(icon: "plus.rectangle.on.folder", title: "收藏到歌单", primaryInk: primaryInk, secondaryInk: secondaryInk) {
                            dismiss()
                            bindings.actions.onAddToPlaylist(song)
                        }
                        moreListRow(icon: "person.wave.2", title: "歌手：\(song.artist.isEmpty ? "未知歌手" : song.artist)", primaryInk: primaryInk, secondaryInk: secondaryInk) {
                            dismiss()
                            let firstArtist = PlayerFormatting.parseArtistNames(song.artist).first
                            bindings.actions.onOpenArtist(song, firstArtist)
                        }
                        let cleanAlbum = PlayerFormatting.sanitizeAlbumName(song.album)
                        if !cleanAlbum.isEmpty {
                            moreListRow(icon: "opticaldisc", title: "专辑：\(cleanAlbum)", primaryInk: primaryInk, secondaryInk: secondaryInk) {
                                dismiss()
                                bindings.actions.onOpenAlbum(song)
                            }
                        }
                        moreListRow(icon: "info.circle", title: "歌曲信息与音质参数", primaryInk: primaryInk, secondaryInk: secondaryInk) {
                            dismiss()
                            onOpenSongDetail()
                        }

                        // 合规铁律：下载入口默认关闭隐藏，仅当用户在「权限与隐私中心」手动启用后展示
                        if state.isMusicDownloadEnabled && !song.isLocalSong {
                            moreListRow(icon: "arrow.down.circle", title: "下载此曲至本地文件", primaryInk: roles.controlAccent, secondaryInk: secondaryInk) {
                                dismiss()
                                onOpenSongDownload()
                            }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
        }
    }

    private func moreTile(
        icon: String,
        title: String,
        badge: String?,
        isActive: Bool,
        primaryInk: Color,
        cardFill: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(isActive ? roles.onPrimary : primaryInk)
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(isActive ? roles.controlAccent : cardFill)
                    )
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)
                Text(badge ?? " ")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isActive ? roles.controlAccent : primaryInk.opacity(0.50))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
    }

    private func moreListRow(
        icon: String,
        title: String,
        primaryInk: Color,
        secondaryInk: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(primaryInk)
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(secondaryInk.opacity(0.65))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func speedPitchShortBadge(_ state: PlayerStageState) -> String {
        let spd = String(format: "%.2gx", state.playbackSpeed)
        if abs(state.pitchSemitones) < 0.05 { return spd }
        return "\(spd) \(String(format: "%+.0fst", state.pitchSemitones))"
    }

    private func sleepTimerShortBadge(_ timer: SleepTimerState) -> String? {
        guard timer.isActive else { return nil }
        if timer.pendingStopAtTrackEnd && timer.remainingSeconds == 0 {
            return "播完停"
        }
        let m = max(1, (timer.remainingSeconds + 59) / 60)
        return "\(m)分"
    }
}

// MARK: - 3. QualitySelectSheet

/// 音质选择弹窗：支持按歌曲实际可用挡位切换（128K / 320K / SQ 无损 / Hi-Res / 蝰蛇全景声）。
public struct QualitySelectSheet: View {
    public let song: Song
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss

    public init(song: Song, bindings: PlayerStageBindings, roles: CoverColorRoles) {
        self.song = song
        self.bindings = bindings
        self.roles = roles
    }

    public var body: some View {
        let state = bindings.state
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.07 : 0.05)
        let qualities = song.isLocalSong ? song.effectiveQualities : AudioQuality.allCases

        BreezePlayerSheetScaffold(
            title: "音质选择",
            subtitle: song.isLocalSong ? "本地离线原始母带直通解码" : "当前生效：\(state.currentQualityLabel)",
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(qualities, id: \.self) { quality in
                        let isSelected = state.preferredQuality == quality
                        let isSupported = song.effectiveQualities.contains(quality) || quality == .standard || quality == .high
                        Button {
                            BreezeHaptics.selection()
                            bindings.actions.onSelectQuality(quality)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(quality.label)
                                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                                            .foregroundStyle(isSelected ? roles.controlAccent : primaryInk)
                                        Text(quality.shortBadge)
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(isSelected ? roles.onPrimary : roles.controlAccent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(isSelected ? roles.controlAccent : roles.controlAccent.opacity(0.15)))
                                    }
                                    Text(qualitySubtitle(quality, supported: isSupported))
                                        .font(.system(size: 12))
                                        .foregroundStyle(secondaryInk)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 19))
                                        .foregroundStyle(roles.controlAccent)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 13)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(isSelected ? roles.controlAccent.opacity(roles.isDark ? 0.16 : 0.10) : cardFill)
                            )
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.97))
                    }
                }
                .padding(18)
            }
        }
    }

    private func qualitySubtitle(_ quality: AudioQuality, supported: Bool) -> String {
        let base: String
        switch quality {
        case .standard: base = "128 kbps · 极省流量快速起播"
        case .high: base = "320 kbps · 均衡清晰高品流"
        case .lossless: base = "FLAC 无损 · CD 级母带细节保留"
        case .hiRes: base = "24-bit 高解析 · 丰富高频泛音延伸"
        case .viperAtmos: base = "全景声多维空间封装"
        }
        return supported ? base : "\(base)（如当前曲无此档将自动顺滑回退）"
    }
}

// MARK: - 4. SpeedPitchSheet (Independent Speed 0.5x–2.0x + Pitch ±12 Semitones)

/// 倍速与独立 ±12 半音变调工作面板（驱动原生 `AVAudioUnitTimePitch`）。
public struct SpeedPitchSheet: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss

    private let speedPresets: [Float] = [0.75, 0.9, 1.0, 1.25, 1.5, 2.0]
    private let pitchPresets: [Float] = [-4, -2, -1, 0, 1, 2, 4]

    public init(bindings: PlayerStageBindings, roles: CoverColorRoles) {
        self.bindings = bindings
        self.roles = roles
    }

    public var body: some View {
        let state = bindings.state
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.07 : 0.05)

        BreezePlayerSheetScaffold(
            title: "倍速与独立变调",
            subtitle: "64-bit Spectral 引擎 · 零失真变速变调",
            roles: roles,
            onDismiss: { dismiss() },
            headerTrailing: {
                Button("重置") {
                    BreezeHaptics.selection()
                    bindings.actions.onResetSpeedAndPitch()
                }
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(roles.controlAccent)
            }
        ) {
            ScrollView {
                VStack(spacing: 16) {
                    // 1. 倍速模块
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("播放倍速")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            Text(String(format: "%.2fx", state.playbackSpeed))
                                .font(.system(size: 15, weight: .bold, design: .monospaced))
                                .foregroundStyle(roles.controlAccent)
                        }

                        Slider(
                            value: Binding(
                                get: { Double(state.playbackSpeed) },
                                set: { raw in
                                    let snapped = Float((raw * 20.0).rounded() / 20.0)
                                    let finalVal = abs(snapped - 1.0) < 0.03 ? 1.0 : snapped
                                    if abs(finalVal - 1.0) < 0.001 && abs(state.playbackSpeed - 1.0) >= 0.01 {
                                        BreezeHaptics.selection()
                                    }
                                    bindings.actions.onSetPlaybackSpeed(finalVal)
                                }
                            ),
                            in: 0.5 ... 2.0,
                            step: 0.05
                        )
                        .tint(roles.sliderActiveTrack)

                        HStack(spacing: 6) {
                            ForEach(speedPresets, id: \.self) { spd in
                                let selected = abs(state.playbackSpeed - spd) < 0.02
                                Button {
                                    BreezeHaptics.selection()
                                    bindings.actions.onSetPlaybackSpeed(spd)
                                } label: {
                                    Text(String(format: "%.2gx", spd))
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(selected ? roles.onPrimary : primaryInk)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background(Capsule().fill(selected ? roles.controlAccent : cardFill))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                            }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                    // 2. 独立半音升降调模块 (-12 .. +12 st)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("升降调（半音）")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            Text(PlayerFormatting.formatSemitones(state.pitchSemitones))
                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                .foregroundStyle(roles.controlAccent)
                        }

                        Slider(
                            value: Binding(
                                get: { Double(state.pitchSemitones) },
                                set: { raw in
                                    let snapped = Float((raw * 2.0).rounded() / 2.0)
                                    let finalVal = abs(snapped) < 0.25 ? 0.0 : snapped
                                    if abs(finalVal) < 0.01 && abs(state.pitchSemitones) >= 0.1 {
                                        BreezeHaptics.selection()
                                    }
                                    bindings.actions.onSetPitchSemitones(finalVal)
                                }
                            ),
                            in: -12.0 ... 12.0,
                            step: 0.5
                        )
                        .tint(roles.sliderActiveTrack)

                        HStack(spacing: 6) {
                            ForEach(pitchPresets, id: \.self) { st in
                                let selected = abs(state.pitchSemitones - st) < 0.2
                                Button {
                                    BreezeHaptics.selection()
                                    bindings.actions.onSetPitchSemitones(st)
                                } label: {
                                    Text(st == 0 ? "原调" : String(format: "%+.0f", st))
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(selected ? roles.onPrimary : primaryInk)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background(Capsule().fill(selected ? roles.controlAccent : cardFill))
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                            }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                    // 3. 变速连带变调（复古磁带/黑胶加速感）
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("变速连带变调")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Text("模拟实体黑胶变速时音高随转速同步变化的听感")
                                .font(.system(size: 12))
                                .foregroundStyle(secondaryInk)
                        }
                        Spacer(minLength: 10)
                        Toggle("", isOn: Binding(
                            get: { state.linkPitchToSpeed },
                            set: { on in
                                BreezeHaptics.selection()
                                bindings.actions.onSetLinkPitchToSpeed(on)
                            }
                        ))
                        .labelsHidden()
                        .tint(roles.toggleOnTrack)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
                }
                .padding(18)
            }
        }
    }
}

// MARK: - 5. SleepTimerSheet (15–90m + Stop After Current Song + 5s Fade)

/// 睡眠定时关闭面板（含 15–90m 快捷挡位、自定义分钟、播完当前曲停止与最后 5 秒渐弱保护）。
public struct SleepTimerSheet: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss
    @State private var customMinutes: Double = 30

    private let quickMinutes: [Int] = [15, 30, 45, 60, 90]

    public init(bindings: PlayerStageBindings, roles: CoverColorRoles) {
        self.bindings = bindings
        self.roles = roles
    }

    public var body: some View {
        let timer = bindings.state.sleepTimer
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.07 : 0.05)

        BreezePlayerSheetScaffold(
            title: "睡眠定时",
            subtitle: timer.isActive ? activeStatusText(timer) : "定时柔和渐弱暂停，安心伴眠",
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            ScrollView {
                VStack(spacing: 16) {
                    if timer.isActive {
                        HStack(spacing: 12) {
                            Image(systemName: "moon.stars.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(roles.controlAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(activeStatusText(timer))
                                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                                    .foregroundStyle(primaryInk)
                                Text(timer.isInFinalFade ? "最后 5 秒平滑渐弱淡出中…" : "将在倒计时结束时自动平滑停播")
                                    .font(.system(size: 12))
                                    .foregroundStyle(secondaryInk)
                            }
                            Spacer()
                            Button("取消定时") {
                                BreezeHaptics.selection()
                                bindings.actions.onCancelSleepTimer()
                            }
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color(rgbHex: 0xFF5A6E))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color(rgbHex: 0xFF5A6E).opacity(0.14)))
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(roles.controlAccent.opacity(roles.isDark ? 0.16 : 0.10)))
                    }

                    // 快捷分钟档位 (15–90m)
                    let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)
                    LazyVGrid(columns: cols, spacing: 10) {
                        ForEach(quickMinutes, id: \.self) { mins in
                            Button {
                                BreezeHaptics.lightImpact()
                                bindings.actions.onSetSleepTimer(mins, timer.stopAfterCurrentSong)
                            } label: {
                                VStack(spacing: 2) {
                                    Text("\(mins)")
                                        .font(.system(size: 20, weight: .bold, design: .rounded))
                                    Text("分钟")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(secondaryInk)
                                }
                                .foregroundStyle(primaryInk)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill))
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                        }

                        Button {
                            BreezeHaptics.lightImpact()
                            bindings.actions.onSetSleepTimer(0, true)
                        } label: {
                            VStack(spacing: 2) {
                                Image(systemName: "music.note")
                                    .font(.system(size: 18, weight: .semibold))
                                Text("播完本曲")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(timer.pendingStopAtTrackEnd && timer.remainingSeconds == 0 ? roles.onPrimary : primaryInk)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(timer.pendingStopAtTrackEnd && timer.remainingSeconds == 0 ? roles.controlAccent : cardFill)
                            )
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                    }

                    // 自定义分钟滑块
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("自定义时长")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            Text("\(Int(customMinutes)) 分钟")
                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                .foregroundStyle(roles.controlAccent)
                        }
                        Slider(value: $customMinutes, in: 5 ... 120, step: 5)
                            .tint(roles.sliderActiveTrack)
                        Button {
                            BreezeHaptics.lightImpact()
                            bindings.actions.onSetSleepTimer(Int(customMinutes), timer.stopAfterCurrentSong)
                        } label: {
                            Text("启用 \(Int(customMinutes)) 分钟定时关闭")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(roles.onPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(Capsule().fill(roles.controlAccent))
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle())
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                    // 倒计时结束后播完当前曲停止开关
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("倒计时结束播完当前歌曲再停")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Text("避免在副歌高潮处突然中断")
                                .font(.system(size: 12))
                                .foregroundStyle(secondaryInk)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { timer.stopAfterCurrentSong },
                            set: { on in
                                BreezeHaptics.selection()
                                bindings.actions.onSetSleepStopAfterCurrentSong(on)
                            }
                        ))
                        .labelsHidden()
                        .tint(roles.toggleOnTrack)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
                }
                .padding(18)
            }
        }
    }

    private func activeStatusText(_ timer: SleepTimerState) -> String {
        if timer.remainingSeconds > 0 {
            let mins = timer.remainingSeconds / 60
            let secs = timer.remainingSeconds % 60
            return String(format: "剩余 %02lld:%02lld", mins, secs)
        }
        return "待当前歌曲播完后自动暂停"
    }
}

// MARK: - 6. SongDetailSheet (Right-Aligned Up To 2-Line Technical Metadata)

/// 曲目技术详情弹窗（右对齐双行展示完整曲目/码率/采样率/位深/大小/专辑/Hash，一键复制 Hash）。
public struct SongDetailSheet: View {
    public let song: Song
    public let detail: SongDetailInfo
    public let roles: CoverColorRoles
    public let onToast: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    public init(song: Song, detail: SongDetailInfo, roles: CoverColorRoles, onToast: @escaping (String) -> Void) {
        self.song = song
        self.detail = detail
        self.roles = roles
        self.onToast = onToast
    }

    public var body: some View {
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.07 : 0.05)

        let rows: [(String, String)] = [
            ("歌曲名", song.title),
            ("歌手", detail.singerName),
            ("专辑", detail.albumName),
            ("音质规格", detail.audioQuality),
            ("采样 / 位深", detail.sampleRate),
            ("参考码率", detail.bitRate),
            ("文件体积", detail.fileSize),
            ("发行时间", detail.publishTime),
            ("发行厂牌", detail.company),
            ("音频标识", detail.fileHash.isEmpty ? song.id : detail.fileHash)
        ]

        BreezePlayerSheetScaffold(
            title: "曲目详情",
            subtitle: song.isLocalSong ? "本地无损文件元数据" : "音频技术规格与发行信息",
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            ScrollView {
                VStack(spacing: 16) {
                    HStack(spacing: 14) {
                        PlayerArtworkImage(
                            urlString: song.coverUrl,
                            sizeToken: "480",
                            accentColor: roles.primary,
                            placeholderSymbolSize: 22
                        )
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(song.title)
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                                .lineLimit(2)
                            Text(detail.singerName)
                                .font(.system(size: 13))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { idx, pair in
                            HStack(alignment: .top, spacing: 12) {
                                Text(pair.0)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(secondaryInk)
                                    .frame(width: 82, alignment: .leading)

                                Spacer(minLength: 8)

                                Text(pair.1.isEmpty ? "—" : pair.1)
                                    .font(.system(size: 13.5, weight: .semibold, design: pair.0 == "音频标识" ? .monospaced : .default))
                                    .foregroundStyle(primaryInk)
                                    .multilineTextAlignment(.trailing)
                                    .lineLimit(2)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11.5)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                #if canImport(UIKit)
                                UIPasteboard.general.string = pair.1
                                #endif
                                BreezeHaptics.selection()
                                onToast("已复制\(pair.0)")
                            }

                            if idx < rows.count - 1 {
                                Rectangle()
                                    .fill(primaryInk.opacity(0.07))
                                    .frame(height: 0.6)
                                    .padding(.leading, 14)
                            }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
                }
                .padding(18)
            }
        }
    }
}

// MARK: - 7. SongDownloadSheet (Strictly Permission-Gated)

/// 单曲多音质下载与内嵌封面/歌词确认弹窗（仅当用户在「权限与隐私中心」主动开启下载开关后可见）。
public struct SongDownloadSheet: View {
    public let song: Song
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss
    @State private var selectedQuality: AudioQuality
    @State private var options: PlayerDownloadOptions

    public init(song: Song, bindings: PlayerStageBindings, roles: CoverColorRoles) {
        self.song = song
        self.bindings = bindings
        self.roles = roles
        _selectedQuality = State(initialValue: bindings.state.downloadOptions.defaultDownloadQuality)
        _options = State(initialValue: bindings.state.downloadOptions)
    }

    public var body: some View {
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.07 : 0.05)

        BreezePlayerSheetScaffold(
            title: "下载至本地文件",
            subtitle: "保存路径：\(options.downloadDirectoryHint)",
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            if !bindings.state.isMusicDownloadEnabled {
                VStack(spacing: 12) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 36))
                        .foregroundStyle(secondaryInk)
                    Text("下载功能已关闭")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(primaryInk)
                    Text("如需使用，请前往「设置 → 权限与隐私中心」手动开启。")
                        .font(.system(size: 13))
                        .foregroundStyle(secondaryInk)
                        .multilineTextAlignment(.center)
                }
                .padding(28)
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("选择下载音质")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(secondaryInk)

                            ForEach(AudioQuality.allCases, id: \.self) { q in
                                let selected = selectedQuality == q
                                Button {
                                    BreezeHaptics.selection()
                                    selectedQuality = q
                                } label: {
                                    HStack {
                                        Text(q.label)
                                            .font(.system(size: 14.5, weight: .semibold))
                                            .foregroundStyle(selected ? roles.controlAccent : primaryInk)
                                        Spacer()
                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(roles.controlAccent)
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 11)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(selected ? roles.controlAccent.opacity(0.15) : cardFill)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        VStack(spacing: 10) {
                            downloadToggleRow("内嵌 1000P 高清专辑封面", isOn: $options.embedHdCover, primaryInk: primaryInk)
                            downloadToggleRow("内嵌同步双语歌词标签", isOn: $options.embedLyrics, primaryInk: primaryInk)
                            downloadToggleRow("额外保存独立 .lrc 歌词文件", isOn: $options.saveStandaloneLrcFile, primaryInk: primaryInk)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                        Button {
                            BreezeHaptics.success()
                            var updated = options
                            updated.defaultDownloadQuality = selectedQuality
                            bindings.actions.onUpdateDownloadOptions(updated)
                            bindings.actions.onDownloadSong(song, selectedQuality, updated)
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.down.circle.fill")
                                Text("开始下载 · \(selectedQuality.shortBadge)")
                            }
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(roles.onPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Capsule().fill(roles.controlAccent))
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle())
                    }
                    .padding(18)
                }
            }
        }
    }

    private func downloadToggleRow(_ title: String, isOn: Binding<Bool>, primaryInk: Color) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(primaryInk)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(roles.toggleOnTrack)
        }
    }
}

// MARK: - 8. LyricSettingsSheet (2×2 Toggle Grid + 6 Themes + Bluetooth Delay Calibration + PiP/AVRCP)

/// 歌词设置面板：6 套流光主题、对齐排版、字号/行距/景深调节、2×2 快捷开关网格、蓝牙延迟校准 (`-5000..+5000ms`) 与 PiP/AVRCP 歌词开关。
public struct LyricSettingsSheet: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss

    public init(bindings: PlayerStageBindings, roles: CoverColorRoles) {
        self.bindings = bindings
        self.roles = roles
    }

    public var body: some View {
        let state = bindings.state
        let prefs = state.lyricPreferences
        let extras = state.lyricSyncExtras
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = primaryInk.opacity(roles.isDark ? 0.07 : 0.05)

        BreezePlayerSheetScaffold(
            title: "歌词样式与校准",
            subtitle: "统一逐字流光 · 蓝牙延迟精准对齐",
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. 6 套高亮流光主题 (3 列 × 2 行)
                    VStack(alignment: .leading, spacing: 9) {
                        Text("逐字流光主题")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(secondaryInk)

                        let themeCols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
                        LazyVGrid(columns: themeCols, spacing: 8) {
                            ForEach(LyricHighlightTheme.allCases, id: \.self) { theme in
                                let selected = prefs.highlightTheme == theme
                                let pCol = theme == .dynamicCover ? roles.stageLyricPrimary : Color(argbHex: theme.primaryHex)
                                let sCol = theme == .dynamicCover ? roles.controlAccent : Color(argbHex: theme.secondaryHex)
                                Button {
                                    var next = prefs
                                    next.highlightTheme = theme
                                    BreezeHaptics.selection()
                                    bindings.actions.onUpdateLyricPreferences(next)
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(LinearGradient(colors: [pCol, sCol], startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 14, height: 14)
                                        Text(theme.label)
                                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                                            .foregroundStyle(selected ? roles.controlAccent : primaryInk)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(selected ? roles.controlAccent.opacity(0.16) : cardFill)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(selected ? roles.controlAccent : Color.clear, lineWidth: 1.2)
                                    )
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                            }
                        }
                    }

                    // 2. 2×2 网格核心特性开关（逐字扫光 / 景深模糊 / 双语翻译 / 罗马音注音）
                    VStack(alignment: .leading, spacing: 9) {
                        Text("显示特性")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(secondaryInk)

                        let gridCols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                        LazyVGrid(columns: gridCols, spacing: 10) {
                            gridToggleCard(
                                icon: "sparkles",
                                title: "逐字流光",
                                subtitle: "KRC 逐字扫光微抬",
                                isOn: prefs.wordByWord,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                var next = prefs
                                next.wordByWord.toggle()
                                bindings.actions.onUpdateLyricPreferences(next)
                            }

                            gridToggleCard(
                                icon: "camera.aperture",
                                title: "景深模糊",
                                subtitle: "非焦点行距离虚化",
                                isOn: prefs.blurEnabled,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                var next = prefs
                                next.blurEnabled.toggle()
                                bindings.actions.onUpdateLyricPreferences(next)
                            }

                            gridToggleCard(
                                icon: "character.book.closed",
                                title: "双语译文",
                                subtitle: "外语歌曲译文对照",
                                isOn: prefs.showTranslation,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                var next = prefs
                                next.showTranslation.toggle()
                                bindings.actions.onUpdateLyricPreferences(next)
                            }

                            gridToggleCard(
                                icon: "abc",
                                title: "罗马音注音",
                                subtitle: "日韩粤拼辅助跟唱",
                                isOn: prefs.showPhonetic,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                var next = prefs
                                next.showPhonetic.toggle()
                                bindings.actions.onUpdateLyricPreferences(next)
                            }
                        }
                    }

                    // 3. 排版对齐 & 字号/行距调节
                    VStack(spacing: 12) {
                        HStack {
                            Text("排版对齐")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            HStack(spacing: 6) {
                                ForEach(LyricAlignment.allCases, id: \.self) { align in
                                    let selected = prefs.alignment == align
                                    Button {
                                        var next = prefs
                                        next.alignment = align
                                        BreezeHaptics.selection()
                                        bindings.actions.onUpdateLyricPreferences(next)
                                    } label: {
                                        Text(align.label)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(selected ? roles.onPrimary : primaryInk)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Capsule().fill(selected ? roles.controlAccent : cardFill))
                                    }
                                    .buttonStyle(BreezeSoftPressButtonStyle())
                                }
                            }
                        }

                        lyricSliderRow(
                            title: "主歌词字号",
                            valueText: "\(Int(prefs.fontSize)) pt",
                            value: Binding(
                                get: { Double(prefs.fontSize) },
                                set: { v in
                                    var next = prefs
                                    next.fontSize = Float(v.rounded())
                                    bindings.actions.onUpdateLyricPreferences(next)
                                }
                            ),
                            range: 16 ... 34,
                            step: 1,
                            primaryInk: primaryInk
                        )

                        lyricSliderRow(
                            title: "歌词行距",
                            valueText: "\(Int(prefs.lineSpacing)) pt",
                            value: Binding(
                                get: { Double(prefs.lineSpacing) },
                                set: { v in
                                    var next = prefs
                                    next.lineSpacing = Float(v.rounded())
                                    bindings.actions.onUpdateLyricPreferences(next)
                                }
                            ),
                            range: 8 ... 26,
                            step: 1,
                            primaryInk: primaryInk
                        )

                        lyricSliderRow(
                            title: "背景压暗",
                            valueText: "\(Int((prefs.backgroundDim * 100).rounded()))%",
                            value: Binding(
                                get: { Double(prefs.backgroundDim) },
                                set: { v in
                                    var next = prefs
                                    next.backgroundDim = Float(v)
                                    bindings.actions.onUpdateLyricPreferences(next)
                                }
                            ),
                            range: 0.40 ... 0.90,
                            step: 0.02,
                            primaryInk: primaryInk
                        )
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                    // 4. 蓝牙音频延迟独立校准 (-5000ms .. +5000ms) + 通用手动偏移
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("蓝牙延迟自动校准")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                Text(extras.isBluetoothOutputConnected ? "蓝牙音频已连接 · 实时补偿生效" : "未连接蓝牙 · 连接后自动叠加生效")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(extras.isBluetoothOutputConnected ? roles.controlAccent : secondaryInk)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { prefs.bluetoothOffsetEnabled },
                                set: { on in
                                    var next = prefs
                                    next.bluetoothOffsetEnabled = on
                                    BreezeHaptics.selection()
                                    bindings.actions.onUpdateLyricPreferences(next)
                                }
                            ))
                            .labelsHidden()
                            .tint(roles.toggleOnTrack)
                        }

                        lyricSliderRow(
                            title: "蓝牙补偿值",
                            valueText: String(format: "%+lld ms", prefs.bluetoothOffsetMs),
                            value: Binding(
                                get: { Double(prefs.bluetoothOffsetMs) },
                                set: { v in
                                    var next = prefs
                                    let snapped = Int64((v / 50.0).rounded() * 50.0)
                                    next.bluetoothOffsetMs = min(
                                        max(snapped, LyricDisplayPreferences.bluetoothOffsetMinMs),
                                        LyricDisplayPreferences.bluetoothOffsetMaxMs
                                    )
                                    bindings.actions.onUpdateLyricPreferences(next)
                                }
                            ),
                            range: Double(LyricDisplayPreferences.bluetoothOffsetMinMs) ... Double(LyricDisplayPreferences.bluetoothOffsetMaxMs),
                            step: 50,
                            primaryInk: primaryInk
                        )
                        .opacity(prefs.bluetoothOffsetEnabled ? 1.0 : 0.45)

                        lyricSliderRow(
                            title: "本曲手动偏移",
                            valueText: String(format: "%+lld ms", prefs.offsetMs),
                            value: Binding(
                                get: { Double(prefs.offsetMs) },
                                set: { v in
                                    var next = prefs
                                    let snapped = Int64((v / 100.0).rounded() * 100.0)
                                    next.offsetMs = min(
                                        max(snapped, LyricDisplayPreferences.manualOffsetMinMs),
                                        LyricDisplayPreferences.manualOffsetMaxMs
                                    )
                                    bindings.actions.onUpdateLyricPreferences(next)
                                }
                            ),
                            range: -5000 ... 5000,
                            step: 100,
                            primaryInk: primaryInk
                        )
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))

                    // 5. 系统歌词生态：PiP 画中画悬浮歌词 & 锁屏/蓝牙 AVRCP 标题歌词 & 屏幕常亮
                    VStack(spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("画中画 (PiP) 悬浮逐字歌词")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                Text("切到桌面或其他 App 时悬浮展示 60fps 逐字歌词")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { extras.pipFloatingLyricEnabled },
                                set: { _ in
                                    BreezeHaptics.lightImpact()
                                    bindings.actions.onTogglePipFloatingLyric()
                                }
                            ))
                            .labelsHidden()
                            .tint(roles.toggleOnTrack)
                        }

                        Rectangle().fill(primaryInk.opacity(0.07)).frame(height: 0.6)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("锁屏与蓝牙 AVRCP 标题歌词")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                Text("通过系统媒体元数据向车载屏幕或蓝牙仪表同步当前句")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { extras.lockScreenAndAvrcpLyricEnabled },
                                set: { on in
                                    BreezeHaptics.selection()
                                    bindings.actions.onSetLockScreenAndAvrcpLyricEnabled(on)
                                }
                            ))
                            .labelsHidden()
                            .tint(roles.toggleOnTrack)
                        }

                        Rectangle().fill(primaryInk.opacity(0.07)).frame(height: 0.6)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("歌词页保持屏幕常亮")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                Text("跟唱或练歌期间自动防止熄屏")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { prefs.keepScreenOn },
                                set: { on in
                                    var next = prefs
                                    next.keepScreenOn = on
                                    BreezeHaptics.selection()
                                    bindings.actions.onUpdateLyricPreferences(next)
                                }
                            ))
                            .labelsHidden()
                            .tint(roles.toggleOnTrack)
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
                }
                .padding(18)
            }
        }
    }

    private func gridToggleCard(
        icon: String,
        title: String,
        subtitle: String,
        isOn: Bool,
        primaryInk: Color,
        secondaryInk: Color,
        cardFill: Color,
        onTap: @escaping () -> Void
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            onTap()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isOn ? roles.onPrimary : roles.controlAccent)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(isOn ? roles.controlAccent : roles.controlAccent.opacity(0.15)))
                    Spacer()
                    Text(isOn ? "已开" : "关闭")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(isOn ? roles.controlAccent : secondaryInk)
                }
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(primaryInk)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isOn ? roles.controlAccent.opacity(roles.isDark ? 0.16 : 0.10) : cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isOn ? roles.controlAccent.opacity(0.45) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
    }

    private func lyricSliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        primaryInk: Color
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(primaryInk)
                Spacer()
                Text(valueText)
                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(roles.controlAccent)
            }
            Slider(value: value, in: range, step: step)
                .tint(roles.sliderActiveTrack)
        }
    }
}
