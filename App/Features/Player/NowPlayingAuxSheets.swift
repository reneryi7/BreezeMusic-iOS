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
    let titleBadge: String?
    let subtitle: String?
    let roles: CoverColorRoles
    let onDismiss: () -> Void
    let headerTrailing: () -> HeaderTrailing
    let content: () -> Content

    @Environment(\.breezeIsEnglishUI) private var isEnglish

    init(
        title: String,
        titleBadge: String? = nil,
        subtitle: String? = nil,
        roles: CoverColorRoles,
        onDismiss: @escaping () -> Void,
        @ViewBuilder headerTrailing: @escaping () -> HeaderTrailing = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.titleBadge = titleBadge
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
                // 标题栏（采用系统标准 .presentationDragIndicator(.visible)，不再重复手绘抓手条）
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text(title)
                                .font(.system(size: 18, weight: .heavy, design: .rounded))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            if let titleBadge, !titleBadge.isEmpty {
                                Text(titleBadge)
                                    .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(roles.controlAccent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(roles.controlAccent.opacity(roles.isDark ? 0.20 : 0.12))
                                    )
                            }
                        }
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
                            .foregroundStyle(primaryInk.opacity(0.84))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(primaryInk.opacity(roles.isDark ? 0.12 : 0.08)))
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle())
                    .accessibilityLabel(breezeText("关闭\(title)", "Close \(title)", isEnglish: isEnglish))
                    .accessibilityIdentifier("breeze.player.sheet.close")
                }
                .padding(.top, 16)
                .padding(.leading, 20)
                .padding(.trailing, 14)
                .padding(.bottom, 6)

                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .preferredColorScheme(roles.isDark ? .dark : .light)
        .environment(\.breezeThemePalette, BreezeColorPalette.resolved(isDark: roles.isDark))
        .environment(\.breezeIsDarkTheme, roles.isDark)
    }
}

// MARK: - 1. PlayQueueSheet (Redesigned Header + Climax Toggle + Locate + Reorder + Recent Queues)

/// 播放队列浮层：支持模式切换、Climax 30s 高潮速刷开关、一键定位当前播放、清空确认、拖拽重排与最近队列切换。
public struct PlayQueueSheet: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @State private var selectedTab: QueueTab = .current
    @State private var isEditingOrder: Bool = false
    @State private var showClearConfirm: Bool = false
    @State private var locateTrigger: Int = 0

    private enum QueueTab: String, CaseIterable, Hashable, Sendable {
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
        let cardFill = roles.isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.86)
        let queueBadge: String? = state.queue.isEmpty
            ? nil
            : "\(min(max(state.currentIndex + 1, 1), state.queue.count))/\(state.queue.count)"

        BreezePlayerSheetScaffold(
            title: breezeText("播放队列", "Play Queue", isEnglish: isEnglish),
            titleBadge: queueBadge,
            subtitle: nil,
            roles: roles,
            onDismiss: { dismiss() },
            headerTrailing: {
                if selectedTab == .current && !state.queue.isEmpty {
                    Button {
                        BreezeHaptics.warning()
                        showClearConfirm = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                                .font(.system(size: 11, weight: .bold))
                            Text(breezeText("清空", "Clear", isEnglish: isEnglish))
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(Color(rgbHex: 0xFF5A6E))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(rgbHex: 0xFF5A6E).opacity(roles.isDark ? 0.16 : 0.11))
                        )
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                    .accessibilityLabel(breezeText("清空队列", "Clear Queue", isEnglish: isEnglish))
                }
            }
        ) {
            VStack(spacing: 0) {
                if !state.recentQueues.isEmpty {
                    BreezeSlidingCategoryTabs(
                        tabs: [
                            BreezeSlidingCategoryTabItem(
                                key: QueueTab.current,
                                label: breezeText("当前队列", "Current Queue", isEnglish: isEnglish),
                                badgeText: "\(state.queue.count)",
                                accentColor: roles.controlAccent
                            ),
                            BreezeSlidingCategoryTabItem(
                                key: QueueTab.recent,
                                label: breezeText("最近队列", "Recent Queues", isEnglish: isEnglish),
                                badgeText: "\(state.recentQueues.count)",
                                accentColor: roles.controlAccent
                            )
                        ],
                        selectedKey: selectedTab,
                        itemSpacing: 22,
                        fontSize: 14.5,
                        indicatorWidth: 22,
                        scrollable: false
                    ) { tab in
                        BreezeHaptics.selection()
                        withAnimation(BreezeMotion.expressiveMicro) {
                            selectedTab = tab
                            if tab != .current {
                                isEditingOrder = false
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 2)
                    .padding(.bottom, 6)
                }

                if selectedTab == .current {
                    // 免横滑满宽拉伸工具栏（1:1 对齐 Android 16_play_queue_real.png：播放模式 | 副歌速刷 | 定位 | 排序）
                    HStack(spacing: 8) {
                        queueStretchedControlButton(
                            icon: playModeSymbol(state.playMode),
                            label: playModeLabel(state.playMode),
                            isActive: false,
                            flexible: true,
                            primaryInk: primaryInk,
                            cardFill: cardFill
                        ) {
                            BreezeHaptics.selection()
                            bindings.actions.onCyclePlayMode()
                        }

                        queueStretchedControlButton(
                            icon: "flame.fill",
                            label: state.climaxModeEnabled
                                ? breezeText("副歌速刷 · 开", "Chorus · On", isEnglish: isEnglish)
                                : breezeText("副歌速刷", "Chorus 30s", isEnglish: isEnglish),
                            isActive: state.climaxModeEnabled,
                            flexible: true,
                            primaryInk: primaryInk,
                            cardFill: cardFill
                        ) {
                            BreezeHaptics.mediumImpact(intensity: 0.72)
                            bindings.actions.onToggleClimaxMode()
                        }

                        if !state.queue.isEmpty {
                            queueStretchedControlButton(
                                icon: "scope",
                                label: breezeText("定位", "Locate", isEnglish: isEnglish),
                                isActive: false,
                                flexible: false,
                                primaryInk: primaryInk,
                                cardFill: cardFill
                            ) {
                                BreezeHaptics.selection()
                                locateTrigger += 1
                            }

                            if state.queue.count >= 2 {
                                Button {
                                    BreezeHaptics.selection()
                                    withAnimation(BreezeMotion.expressiveMicro) {
                                        isEditingOrder.toggle()
                                    }
                                } label: {
                                    Image(systemName: isEditingOrder ? "checkmark" : "arrow.up.arrow.down")
                                        .font(.system(size: 12.5, weight: .bold))
                                        .foregroundStyle(isEditingOrder ? roles.onPrimary : primaryInk)
                                        .frame(width: 36, height: 36)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(isEditingOrder ? roles.controlAccent : cardFill)
                                        )
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
                                .accessibilityLabel(
                                    isEditingOrder
                                        ? breezeText("完成排序", "Done Reordering", isEnglish: isEnglish)
                                        : breezeText("拖拽排序", "Reorder Queue", isEnglish: isEnglish)
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)

                    if state.queue.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "music.note.list")
                                .font(.system(size: 34, weight: .light))
                                .foregroundStyle(secondaryInk.opacity(0.65))
                            Text(breezeText("播放队列为空", "Queue is Empty", isEnglish: isEnglish))
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(primaryInk)
                            Text(breezeText("去发现页或曲库挑几首好歌加入播放吧", "Pick some tracks from Discover or Library to start playing", isEnglish: isEnglish))
                                .font(.system(size: 12.5))
                                .foregroundStyle(secondaryInk)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        // Apple Music 式透明背景原生 List：常规态即支持左滑移除 (.swipeActions) + 长按拖拽重排 (.onMove)，切换排序态展开三道杠手柄
                        ScrollViewReader { proxy in
                            List {
                                ForEach(Array(state.queue.enumerated()), id: \.element.id) { idx, song in
                                    let isCurrent = song.id == state.currentSong?.id || idx == state.currentIndex
                                    queueTrackRow(
                                        index: idx,
                                        song: song,
                                        isCurrent: isCurrent,
                                        isPlaying: state.isPlaying,
                                        showRemoveButton: !isEditingOrder,
                                        primaryInk: primaryInk,
                                        secondaryInk: secondaryInk
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .onTapGesture {
                                        guard !isEditingOrder else { return }
                                        BreezeHaptics.selection()
                                        bindings.actions.onPlayQueueSong(song)
                                    }
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        if !isEditingOrder {
                                            Button(role: .destructive) {
                                                BreezeHaptics.lightImpact(intensity: 0.65)
                                                bindings.actions.onRemoveFromQueue(song)
                                            } label: {
                                                Label(
                                                    breezeText("移除", "Remove", isEnglish: isEnglish),
                                                    systemImage: "trash"
                                                )
                                            }
                                        }
                                    }
                                    .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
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
                            .contentMargins(.bottom, 20, for: .scrollContent)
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
                } else {
                    // 最近队列 3D 错位叠卡（1:1 对齐 Android RecentQueuesDeckSection.kt）
                    RecentQueuesStaggeredDeckView(
                        queues: state.recentQueues,
                        activeQueueId: state.activeQueueId,
                        roles: roles,
                        primaryInk: primaryInk,
                        secondaryInk: secondaryInk,
                        cardFill: cardFill,
                        isEnglish: isEnglish,
                        onSelectQueue: { queueId in
                            BreezeHaptics.selection()
                            bindings.actions.onSwitchRecentQueue(queueId)
                            withAnimation(BreezeMotion.expressiveMicro) {
                                selectedTab = .current
                            }
                        },
                        onDeleteQueue: { queueId in
                            BreezeHaptics.lightImpact()
                            bindings.actions.onDeleteRecentQueue(queueId)
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("breeze.player.queue.sheet")
        .confirmationDialog(
            breezeText("确定清空当前播放队列吗？", "Clear current play queue?", isEnglish: isEnglish),
            isPresented: $showClearConfirm,
            titleVisibility: .visible
        ) {
            Button(breezeText("清空全部曲目", "Clear All Tracks", isEnglish: isEnglish), role: .destructive) {
                BreezeHaptics.warning()
                bindings.actions.onClearQueue()
                dismiss()
            }
            Button(breezeText("取消", "Cancel", isEnglish: isEnglish), role: .cancel) {}
        }
    }

    private func queueTrackRow(
        index: Int,
        song: Song,
        isCurrent: Bool,
        isPlaying: Bool,
        showRemoveButton: Bool,
        primaryInk: Color,
        secondaryInk: Color
    ) -> some View {
        HStack(spacing: 11) {
            if isCurrent {
                BreezePlayingWaveIndicator(isPlaying: isPlaying, tint: roles.controlAccent)
                    .frame(width: 24)
            } else {
                let order = index + 1
                Text(order < 100 ? String(format: "%02d", order) : "\(order)")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(secondaryInk)
                    .frame(width: 24)
            }

            PlayerArtworkImage(
                urlString: song.coverUrl,
                sizeToken: "150",
                accentColor: roles.primary,
                placeholderSymbolSize: 16
            )
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(size: 14.5, weight: isCurrent ? .bold : .semibold, design: .rounded))
                    .foregroundStyle(isCurrent ? roles.controlAccent : primaryInk)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    if song.isHiRes {
                        BreezeMicroQualityBadge(
                            text: "Hi-Res",
                            color: Color(rgbHex: 0xE5A93B),
                            isDark: roles.isDark
                        )
                    } else if song.isLossless {
                        BreezeMicroQualityBadge(
                            text: "SQ",
                            color: Color(rgbHex: 0x2B8CFF),
                            isDark: roles.isDark
                        )
                    }
                    if song.isVip {
                        BreezeMicroQualityBadge(
                            text: "VIP",
                            color: Color(rgbHex: 0xE5A93B),
                            isDark: roles.isDark
                        )
                    }

                    Text(song.artist.isEmpty ? breezeText("未知歌手", "Unknown Artist", isEnglish: isEnglish) : song.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if showRemoveButton {
                Button {
                    BreezeHaptics.lightImpact(intensity: 0.6)
                    bindings.actions.onRemoveFromQueue(song)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(secondaryInk.opacity(0.82))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(breezeText("从队列移除 \(song.title)", "Remove \(song.title)", isEnglish: isEnglish))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isCurrent ? roles.controlAccent.opacity(roles.isDark ? 0.20 : 0.12) : Color.clear)
        )
    }

    private func queueStretchedControlButton(
        icon: String,
        label: String,
        isActive: Bool,
        flexible: Bool,
        primaryInk: Color,
        cardFill: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                Text(label)
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? roles.onPrimary : primaryInk)
            .frame(maxWidth: flexible ? .infinity : nil)
            .padding(.horizontal, flexible ? 8 : 12)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isActive ? roles.controlAccent : cardFill)
            )
            .shadow(
                color: roles.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.035),
                radius: 5,
                x: 0,
                y: 2
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
    }

    private func playModeSymbol(_ mode: PlayMode) -> String {
        switch mode {
        case .repeatAll: return "repeat"
        case .repeatOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }

    private func playModeLabel(_ mode: PlayMode) -> String {
        switch mode {
        case .repeatAll: return breezeText(mode.label, "Loop All", isEnglish: isEnglish)
        case .repeatOne: return breezeText(mode.label, "Repeat One", isEnglish: isEnglish)
        case .shuffle: return breezeText(mode.label, "Shuffle", isEnglish: isEnglish)
        }
    }
}

// MARK: - 3D Recent Queues Staggered Card Deck (1:1 Android RecentQueuesDeckSection.kt)

private struct RecentQueuesStaggeredDeckView: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    let queues: [SavedPlayQueue]
    let activeQueueId: String
    let roles: CoverColorRoles
    let primaryInk: Color
    let secondaryInk: Color
    let cardFill: Color
    let isEnglish: Bool
    let onSelectQueue: (String) -> Void
    let onDeleteQueue: (String) -> Void

    @State private var settledIndex: Int = 0
    @State private var dragCardOffset: Double = 0.0
    @State private var isDraggingDeck: Bool = false

    private var effectivePagerPosition: Double {
        let raw = Double(settledIndex) + dragCardOffset
        let maxIdx = Double(max(queues.count - 1, 0))
        return BreezeRecentQueuesDeckMath.applyRubberBand(raw, maxIndex: maxIdx)
    }

    var body: some View {
        if queues.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "rectangle.stack")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(secondaryInk.opacity(0.6))
                Text(breezeText("暂无最近播放队列", "No Recent Queues", isEnglish: isEnglish))
                    .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryInk)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geo in
                let cardWidth = min(max(geo.size.width * 0.72, 236), 312)
                let cardHeight = min(max(geo.size.height - 88, 250), 336)
                let dragStride = max(cardWidth * 0.62, 160)
                let deckPos = effectivePagerPosition

                VStack(spacing: 14) {
                    Spacer(minLength: 4)

                    ZStack {
                        ForEach(Array(queues.enumerated()), id: \.element.id) { index, queue in
                            let rel = Double(index) - deckPos
                            let transform = BreezeRecentQueuesDeckMath.cardTransform(
                                relativePosition: rel,
                                cardSpacingPt: 58
                            )
                            if transform.isVisible {
                                let isFocused = index == settledIndex && !isDraggingDeck
                                recentQueueDeckCard(
                                    queue: queue,
                                    isActiveQueue: queue.id == activeQueueId,
                                    isFocused: isFocused,
                                    width: cardWidth,
                                    height: cardHeight
                                )
                                .scaleEffect(transform.scale)
                                .rotation3DEffect(
                                    .degrees(reducedMotion ? 0 : transform.rotationYDegrees),
                                    axis: (x: 0, y: 1, z: 0),
                                    perspective: 0.45
                                )
                                .rotationEffect(.degrees(reducedMotion ? 0 : transform.rotationZDegrees))
                                .offset(x: transform.translationX, y: transform.translationY)
                                .opacity(transform.opacity)
                                .zIndex(transform.zIndex)
                                .onTapGesture {
                                    if index == settledIndex {
                                        onSelectQueue(queue.id)
                                    } else {
                                        BreezeHaptics.selection()
                                        withAnimation(.spring(duration: 0.38, bounce: 0.14)) {
                                            settledIndex = index
                                            dragCardOffset = 0
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: cardHeight + 28)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                guard queues.count > 1 else { return }
                                isDraggingDeck = true
                                dragCardOffset = Double(-value.translation.width / dragStride)
                            }
                            .onEnded { value in
                                guard queues.count > 1 else {
                                    isDraggingDeck = false
                                    dragCardOffset = 0
                                    return
                                }
                                let predictedDelta = Double(value.predictedEndTranslation.width - value.translation.width)
                                let estimatedVelocityPtPerSec = predictedDelta * 4.2
                                let target = BreezeRecentQueuesDeckMath.resolveFlingTarget(
                                    startIndex: settledIndex,
                                    currentOffset: effectivePagerPosition,
                                    velocityPtPerSec: estimatedVelocityPtPerSec,
                                    itemCount: queues.count
                                )
                                if target != settledIndex {
                                    BreezeHaptics.selection()
                                }
                                withAnimation(.spring(duration: 0.40, bounce: 0.16)) {
                                    settledIndex = target
                                    dragCardOffset = 0
                                    isDraggingDeck = false
                                }
                            }
                    )

                    // Fluid stretching capsule page indicator dots
                    if queues.count > 1 {
                        HStack(spacing: 6) {
                            ForEach(0..<queues.count, id: \.self) { idx in
                                let dotW = BreezeRecentQueuesDeckMath.fluidDotWidth(
                                    dotIndex: idx,
                                    pagerOffset: deckPos
                                )
                                let dotAlpha = BreezeRecentQueuesDeckMath.fluidDotOpacity(
                                    dotIndex: idx,
                                    pagerOffset: deckPos
                                )
                                Capsule(style: .continuous)
                                    .fill(roles.controlAccent.opacity(dotAlpha))
                                    .frame(width: dotW, height: 6)
                                    .onTapGesture {
                                        BreezeHaptics.selection()
                                        withAnimation(.spring(duration: 0.36, bounce: 0.14)) {
                                            settledIndex = idx
                                            dragCardOffset = 0
                                        }
                                    }
                            }
                        }
                        .padding(.bottom, 4)
                    }

                    Text(
                        breezeText(
                            "左右滑动切换队列卡 · 点击居中卡立即切回播放",
                            "Swipe cards to browse · Tap focused card to switch",
                            isEnglish: isEnglish
                        )
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(secondaryInk.opacity(0.8))

                    Spacer(minLength: 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onAppear {
                if let activeIdx = queues.firstIndex(where: { $0.id == activeQueueId }) {
                    settledIndex = activeIdx
                } else {
                    settledIndex = min(settledIndex, max(queues.count - 1, 0))
                }
            }
            .onChange(of: queues.count) { _, count in
                settledIndex = min(settledIndex, max(count - 1, 0))
            }
        }
    }

    private func recentQueueDeckCard(
        queue: SavedPlayQueue,
        isActiveQueue: Bool,
        isFocused: Bool,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        let safeIdx = queue.songs.indices.contains(queue.currentIndex) ? queue.currentIndex : 0
        let currentTrack = queue.songs.indices.contains(safeIdx) ? queue.songs[safeIdx] : nil
        let previewSongs = Array(queue.songs.prefix(3))
        let cardShape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                PlayerArtworkImage(
                    urlString: currentTrack?.coverUrl ?? queue.songs.first?.coverUrl ?? "",
                    sizeToken: "240",
                    accentColor: roles.primary,
                    placeholderSymbolSize: 22
                )
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(queue.title.isEmpty ? breezeText("历史队列", "Recent Queue", isEnglish: isEnglish) : queue.title)
                            .font(.system(size: 15.5, weight: .heavy, design: .rounded))
                            .foregroundStyle(isActiveQueue ? roles.controlAccent : primaryInk)
                            .lineLimit(1)

                        if isActiveQueue {
                            Text(breezeText("当前", "Active", isEnglish: isEnglish))
                                .font(.system(size: 9.5, weight: .black))
                                .foregroundStyle(roles.onPrimary)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(roles.controlAccent, in: Capsule())
                        }
                    }

                    Text(
                        breezeText(
                            "\(queue.songs.count) 首曲目 · 停在第 \(safeIdx + 1) 首",
                            "\(queue.songs.count) tracks · at #\(safeIdx + 1)",
                            isEnglish: isEnglish
                        )
                    )
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(secondaryInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !isActiveQueue {
                    Button {
                        onDeleteQueue(queue.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(secondaryInk)
                            .frame(width: 28, height: 28)
                            .background(primaryInk.opacity(roles.isDark ? 0.10 : 0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(breezeText("删除该最近队列", "Delete recent queue", isEnglish: isEnglish))
                }
            }

            Divider().overlay(primaryInk.opacity(roles.isDark ? 0.10 : 0.07))

            // Preview of top 3 tracks in the queue card
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(previewSongs.enumerated()), id: \.element.id) { idx, song in
                    let isCursor = idx == safeIdx
                    HStack(spacing: 8) {
                        Text(String(format: "%02d", idx + 1))
                            .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(isCursor ? roles.controlAccent : secondaryInk.opacity(0.72))
                            .frame(width: 18)

                        Text(song.title)
                            .font(.system(size: 13, weight: isCursor ? .bold : .medium))
                            .foregroundStyle(isCursor ? roles.controlAccent : primaryInk)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text(song.artist)
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                            .frame(maxWidth: 88, alignment: .trailing)
                    }
                }
            }

            Spacer(minLength: 4)

            HStack {
                if queue.isPersonalFm {
                    Label("FM", systemImage: "radio.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(roles.controlAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(roles.controlAccent.opacity(roles.isDark ? 0.18 : 0.12), in: Capsule())
                }
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: isActiveQueue ? "waveform" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text(
                        isActiveQueue
                            ? breezeText("正在此队列", "Current Queue", isEnglish: isEnglish)
                            : breezeText("切换此队列", "Switch Queue", isEnglish: isEnglish)
                    )
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                }
                .foregroundStyle(isFocused ? roles.onPrimary : roles.controlAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    isFocused ? roles.controlAccent : roles.controlAccent.opacity(roles.isDark ? 0.18 : 0.12),
                    in: Capsule()
                )
            }
        }
        .padding(16)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(
            cardShape.fill(
                isActiveQueue
                    ? roles.controlAccent.opacity(roles.isDark ? 0.20 : 0.12)
                    : cardFill
            )
            .background(
                cardShape.fill(roles.isDark ? Color(rgbHex: 0x161E2E).opacity(0.94) : Color.white.opacity(0.94))
            )
        )
        .overlay(
            cardShape.strokeBorder(
                isActiveQueue
                    ? roles.controlAccent.opacity(0.45)
                    : primaryInk.opacity(roles.isDark ? 0.10 : 0.08),
                lineWidth: isActiveQueue ? 1.1 : 0.6
            )
        )
        .shadow(
            color: Color.black.opacity(roles.isDark ? 0.42 : 0.14),
            radius: isFocused ? 18 : 10,
            x: 0,
            y: isFocused ? 9 : 4
        )
    }
}

// MARK: - 2. PlayerMoreControlSheet (1:1 Android Unified Track/Artist/Album Card + Bento Grid + Cover & Smart Tint Card)

/// 播放页更多控制抽屉：一体化曲目与歌手/专辑双直达聚合卡、Bento 圆角声学播控矩阵、封面样式与智能取色整合视觉面板，以及严格权限守门的下载入口。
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
    public let onOpenCarDrivingMode: (() -> Void)?
    public let onOpenQuality: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.breezeIsEnglishUI) private var isEnglish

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
        onOpenLyricPoster: @escaping () -> Void,
        onOpenCarDrivingMode: (() -> Void)? = nil,
        onOpenQuality: (() -> Void)? = nil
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
        self.onOpenCarDrivingMode = onOpenCarDrivingMode
        self.onOpenQuality = onOpenQuality
    }

    public var body: some View {
        let state = bindings.state
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.62) : Color(rgbHex: 0x475569)
        let cardFill = roles.isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.86)
        let nestedFill = roles.isDark ? Color.white.opacity(0.06) : Color(rgbHex: 0x0F172A, alpha: 0.045)
        let parsedArtists = PlayerFormatting.parseArtistNames(song.artist)
        let artistNameDisplay = song.artist.isEmpty ? breezeText("未知歌手", "Unknown Artist", isEnglish: isEnglish) : song.artist
        let cleanAlbum = PlayerFormatting.sanitizeAlbumName(song.album)
        let subtitleMeta = cleanAlbum.isEmpty ? artistNameDisplay : "\(artistNameDisplay) · \(cleanAlbum)"

        BreezePlayerSheetScaffold(
            title: breezeText("更多播控", "More Controls", isEnglish: isEnglish),
            subtitle: nil,
            roles: roles,
            onDismiss: { dismiss() },
            headerTrailing: {
                Button {
                    BreezeHaptics.selection()
                    dismiss()
                    bindings.actions.onAddToPlaylist(song)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 11.5, weight: .bold))
                        Text(breezeText("加歌单", "Save", isEnglish: isEnglish))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(roles.controlAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(roles.controlAccent.opacity(roles.isDark ? 0.18 : 0.11))
                    )
                }
                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.93))
            }
        ) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. 一体化曲目与「歌手主页 / 所属专辑」双并排直达聚合卡（1:1 Android 11_player_more.png）
                    VStack(spacing: 10) {
                        HStack(spacing: 11) {
                            PlayerArtworkImage(
                                urlString: song.coverUrl,
                                sizeToken: "240",
                                accentColor: roles.primary,
                                placeholderSymbolSize: 18
                            )
                            .frame(width: 46, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .onTapGesture {
                                onOpenHdArtwork()
                            }

                            VStack(alignment: .leading, spacing: 2.5) {
                                Text(song.title)
                                    .font(.system(size: 15, weight: .bold, design: .rounded))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)
                                Text(subtitleMeta)
                                    .font(.system(size: 12))
                                    .foregroundStyle(secondaryInk)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                BreezeHaptics.selection()
                                onOpenSongDetail()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "info.circle")
                                        .font(.system(size: 11.5, weight: .bold))
                                    Text(breezeText("音频详情", "Audio Specs", isEnglish: isEnglish))
                                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                }
                                .foregroundStyle(roles.controlAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(roles.controlAccent.opacity(roles.isDark ? 0.18 : 0.11))
                                )
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                        }

                        HStack(spacing: 8) {
                            Button {
                                BreezeHaptics.selection()
                                dismiss()
                                bindings.actions.onOpenArtist(song, parsedArtists.first)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "person.wave.2.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(roles.controlAccent)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(
                                            parsedArtists.count > 1
                                                ? breezeText("歌手主页 (\(parsedArtists.count)位)", "Artists (\(parsedArtists.count))", isEnglish: isEnglish)
                                                : breezeText("歌手主页", "Artist", isEnglish: isEnglish)
                                        )
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(secondaryInk)
                                        .lineLimit(1)

                                        Text(artistNameDisplay)
                                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                            .foregroundStyle(primaryInk)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 2)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(secondaryInk.opacity(0.65))
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .fill(nestedFill)
                                )
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))

                            Button {
                                guard !cleanAlbum.isEmpty else {
                                    onOpenHdArtwork()
                                    return
                                }
                                BreezeHaptics.selection()
                                dismiss()
                                bindings.actions.onOpenAlbum(song)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: cleanAlbum.isEmpty ? "photo.fill" : "opticaldisc.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(roles.controlAccent)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(
                                            cleanAlbum.isEmpty
                                                ? breezeText("专辑封面", "Artwork", isEnglish: isEnglish)
                                                : breezeText("所属专辑", "Album", isEnglish: isEnglish)
                                        )
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(secondaryInk)
                                        .lineLimit(1)

                                        Text(cleanAlbum.isEmpty ? breezeText("查看 1000P 原图", "1000P Original", isEnglish: isEnglish) : cleanAlbum)
                                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                            .foregroundStyle(primaryInk)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 2)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(secondaryInk.opacity(0.65))
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .fill(nestedFill)
                                )
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(cardFill)
                    )
                    .shadow(
                        color: roles.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.04),
                        radius: 10,
                        x: 0,
                        y: 3
                    )

                    // 2. 声学与播放工具 Bento 圆角卡片矩阵（3 列 × 3 行）
                    VStack(alignment: .leading, spacing: 8) {
                        Text(breezeText("声学与播放工具", "Acoustic & Playback Tools", isEnglish: isEnglish))
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .foregroundStyle(secondaryInk)

                        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
                        LazyVGrid(columns: columns, spacing: 8) {
                            bentoToolCard(
                                icon: "flame.fill",
                                title: breezeText("副歌速刷", "Chorus 30s", isEnglish: isEnglish),
                                subtitle: state.climaxModeEnabled
                                    ? breezeText("已开启", "Active", isEnglish: isEnglish)
                                    : breezeText("已关闭", "Off", isEnglish: isEnglish),
                                isActive: state.climaxModeEnabled,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                BreezeHaptics.mediumImpact(intensity: 0.72)
                                bindings.actions.onToggleClimaxMode()
                            }

                            bentoToolCard(
                                icon: "mic.slash.fill",
                                title: breezeText("KTV 伴奏", "Karaoke", isEnglish: isEnglish),
                                subtitle: song.hasAccompaniment
                                    ? (state.accompanyModeEnabled
                                        ? breezeText("伴奏播放中", "Instrumental", isEnglish: isEnglish)
                                        : breezeText("点击切换伴奏", "Ready", isEnglish: isEnglish))
                                    : breezeText("暂无伴奏源", "Unavailable", isEnglish: isEnglish),
                                isActive: state.accompanyModeEnabled,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                BreezeHaptics.selection()
                                bindings.actions.onToggleAccompanyMode()
                            }

                            bentoToolCard(
                                icon: "sparkles",
                                title: breezeText("音质规格", "Quality", isEnglish: isEnglish),
                                subtitle: state.currentQualityLabel.isEmpty ? state.preferredQuality.label : state.currentQualityLabel,
                                isActive: state.preferredQuality >= .lossless,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                if let onOpenQuality {
                                    onOpenQuality()
                                } else {
                                    onOpenSongDetail()
                                }
                            }

                            bentoToolCard(
                                icon: "gauge.with.dots.needle.67percent",
                                title: breezeText("倍速与变调", "Speed & Pitch", isEnglish: isEnglish),
                                subtitle: speedPitchShortBadge(state),
                                isActive: abs(state.playbackSpeed - 1.0) > 0.01 || abs(state.pitchSemitones) > 0.05,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                onOpenSpeedPitch()
                            }

                            bentoToolCard(
                                icon: "moon.zzz.fill",
                                title: breezeText("睡眠定时", "Sleep Timer", isEnglish: isEnglish),
                                subtitle: sleepTimerShortBadge(state.sleepTimer) ?? breezeText("已关闭", "Off", isEnglish: isEnglish),
                                isActive: state.sleepTimer.isActive,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                onOpenSleepTimer()
                            }

                            bentoToolCard(
                                icon: "timer",
                                title: breezeText("心流专注", "Focus Pod", isEnglish: isEnglish),
                                subtitle: state.focusPodState.isRunning
                                    ? state.focusPodState.formattedRemaining
                                    : (state.ambientMixerState.masterEnabled
                                        ? breezeText("环境伴音开", "Ambient On", isEnglish: isEnglish)
                                        : breezeText("专注与伴音", "Timer & Synth", isEnglish: isEnglish)),
                                isActive: state.focusPodState.isRunning || state.ambientMixerState.masterEnabled,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                onOpenFocusPod()
                            }
                            .accessibilityIdentifier("breeze.player.more.focuspod")

                            bentoToolCard(
                                icon: "waveform.path.ecg",
                                title: breezeText("声学调音", "EQ & DSP", isEnglish: isEnglish),
                                subtitle: state.audioEffectConfig.isEnabled
                                    ? state.audioEffectConfig.currentPreset.label
                                    : breezeText("直通原音", "Bypass", isEnglish: isEnglish),
                                isActive: state.audioEffectConfig.isEnabled,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                onOpenAudioEffect()
                            }
                            .accessibilityIdentifier("breeze.player.more.audioEffect")

                            bentoToolCard(
                                icon: "car.fill",
                                title: breezeText("车载座舱", "Cabin DSP", isEnglish: isEnglish),
                                subtitle: state.isCarModeActive
                                    ? breezeText("车载 · \(state.carCabinAcousticMode.shortBadge)", state.carCabinAcousticMode.shortBadge, isEnglish: isEnglish)
                                    : breezeText("座舱声场与歌词", "64-bit Cabin", isEnglish: isEnglish),
                                isActive: state.isCarModeActive,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                BreezeHaptics.selection()
                                if !state.isCarModeActive {
                                    bindings.actions.onSetManualCarModeActive(true)
                                }
                                if let onOpenCarDrivingMode {
                                    onOpenCarDrivingMode()
                                } else {
                                    dismiss()
                                }
                            }
                            .accessibilityIdentifier("breeze.player.more.carmode")

                            bentoToolCard(
                                icon: "photo.artframe",
                                title: breezeText("歌词海报", "Lyric Poster", isEnglish: isEnglish),
                                subtitle: breezeText("2K 美学分享", "2K Export", isEnglish: isEnglish),
                                isActive: false,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                cardFill: cardFill
                            ) {
                                onOpenLyricPoster()
                            }

                            // 合规铁律：下载入口默认关闭隐藏，仅当用户在「权限与隐私中心」手动启用后展示
                            if state.isMusicDownloadEnabled && !song.isLocalSong {
                                bentoToolCard(
                                    icon: "arrow.down.circle.fill",
                                    title: breezeText("下载歌曲", "Download", isEnglish: isEnglish),
                                    subtitle: breezeText("内嵌封面歌词", "Save Locally", isEnglish: isEnglish),
                                    isActive: true,
                                    primaryInk: primaryInk,
                                    secondaryInk: secondaryInk,
                                    cardFill: cardFill
                                ) {
                                    onOpenSongDownload()
                                }
                            }
                        }
                    }

                    // 3. 整合式「封面样式与智能取色」视觉面板（1:1 Android 11_player_more.png）
                    VStack(alignment: .leading, spacing: 11) {
                        HStack(spacing: 8) {
                            Image(systemName: "paintpalette.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(roles.controlAccent)
                            Text(breezeText("封面样式与智能取色", "Cover Style & Dynamic Tint", isEnglish: isEnglish))
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            Button {
                                BreezeHaptics.selection()
                                bindings.actions.onSetDynamicCoverAccentEnabled(!state.dynamicCoverAccentEnabled)
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(state.dynamicCoverAccentEnabled ? roles.controlAccent : secondaryInk.opacity(0.55))
                                        .frame(width: 6.5, height: 6.5)
                                    Text(
                                        state.dynamicCoverAccentEnabled
                                            ? breezeText("智能取色 · 已开启", "Tint · On", isEnglish: isEnglish)
                                            : breezeText("智能取色 · 已关闭", "Tint · Off", isEnglish: isEnglish)
                                    )
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(state.dynamicCoverAccentEnabled ? roles.controlAccent : secondaryInk)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(
                                            state.dynamicCoverAccentEnabled
                                                ? roles.controlAccent.opacity(roles.isDark ? 0.18 : 0.12)
                                                : nestedFill
                                        )
                                )
                            }
                            .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                        }

                        HStack(spacing: 8) {
                            ForEach(PlayerCoverStyle.allCases) { style in
                                let selected = state.coverStyle == style
                                Button {
                                    BreezeHaptics.selection()
                                    bindings.actions.onSelectCoverStyle(style)
                                } label: {
                                    VStack(spacing: 4) {
                                        Image(systemName: coverStyleSymbol(style))
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(selected ? roles.controlAccent : secondaryInk)
                                        Text(style.label)
                                            .font(.system(size: 12.5, weight: selected ? .heavy : .bold, design: .rounded))
                                            .foregroundStyle(selected ? roles.controlAccent : primaryInk)
                                            .lineLimit(1)
                                        Text(coverStyleShortTag(style))
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(secondaryInk)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(selected ? roles.controlAccent.opacity(roles.isDark ? 0.22 : 0.14) : nestedFill)
                                    )
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                            }
                        }

                        if state.coverStyle == .immersive {
                            HStack(spacing: 7) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(roles.controlAccent)
                                Text(
                                    breezeText(
                                        "沉浸渐变自带封面融色背景，切回黑胶或方形可自定义背景动效",
                                        "Immersive Fade blends cover colors automatically; switch to Vinyl or Square for custom backgrounds",
                                        isEnglish: isEnglish
                                    )
                                )
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(2)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(nestedFill)
                            )
                        } else {
                            HStack(spacing: 6) {
                                ForEach(PlayerStageBackgroundStyle.allCases) { bg in
                                    let selected = state.backgroundStyle == bg
                                    Button {
                                        BreezeHaptics.selection()
                                        bindings.actions.onSelectBackgroundStyle(bg)
                                    } label: {
                                        Text(bg.label)
                                            .font(.system(size: 11.5, weight: selected ? .heavy : .semibold, design: .rounded))
                                            .foregroundStyle(selected ? roles.controlAccent : primaryInk)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .fill(selected ? roles.controlAccent.opacity(roles.isDark ? 0.20 : 0.13) : nestedFill)
                                            )
                                    }
                                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                                }
                            }
                        }
                    }
                    .padding(13)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(cardFill)
                    )
                    .shadow(
                        color: roles.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.04),
                        radius: 10,
                        x: 0,
                        y: 3
                    )
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("breeze.player.more.sheet")
    }

    private func bentoToolCard(
        icon: String,
        title: String,
        subtitle: String,
        isActive: Bool,
        primaryInk: Color,
        secondaryInk: Color,
        cardFill: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3.5) {
                Image(systemName: icon)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(isActive ? roles.controlAccent : primaryInk.opacity(0.86))
                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(isActive ? roles.controlAccent : primaryInk)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isActive ? roles.controlAccent.opacity(0.92) : secondaryInk)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9.5)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(isActive ? roles.controlAccent.opacity(roles.isDark ? 0.18 : 0.12) : cardFill)
            )
            .shadow(
                color: roles.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.035),
                radius: 6,
                x: 0,
                y: 2
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
    }

    private func coverStyleSymbol(_ style: PlayerCoverStyle) -> String {
        switch style {
        case .vinyl: return "opticaldisc.fill"
        case .square: return "square.on.square"
        case .immersive: return "sparkles.rectangle.stack.fill"
        }
    }

    private func coverStyleShortTag(_ style: PlayerCoverStyle) -> String {
        switch style {
        case .vinyl: return breezeText("拟真唱盘旋转", "Turntable", isEnglish: isEnglish)
        case .square: return breezeText("2.5D 棱镜方封", "2.5D Prism", isEnglish: isEnglish)
        case .immersive: return breezeText("全屏氛围融合", "Full Bleed", isEnglish: isEnglish)
        }
    }

    private func speedPitchShortBadge(_ state: PlayerStageState) -> String {
        let spd = String(format: "%.2gx", state.playbackSpeed)
        if abs(state.pitchSemitones) < 0.05 {
            return breezeText("\(spd) · 原调", spd, isEnglish: isEnglish)
        }
        return "\(spd) \(String(format: "%+.0fst", state.pitchSemitones))"
    }

    private func sleepTimerShortBadge(_ timer: SleepTimerState) -> String? {
        guard timer.isActive else { return nil }
        if timer.pendingStopAtTrackEnd && timer.remainingSeconds == 0 {
            return breezeText("播完本曲停", "End Track", isEnglish: isEnglish)
        }
        let m = max(1, (timer.remainingSeconds + 59) / 60)
        return breezeText("剩余 \(m)分", "\(m)m left", isEnglish: isEnglish)
    }
}

// MARK: - 3. QualitySelectSheet

/// 音质选择弹窗：支持按歌曲实际可用挡位切换（128K / 320K / SQ 无损 / Hi-Res / 蝰蛇全景声）。
public struct QualitySelectSheet: View {
    public let song: Song
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss
    @Environment(\.breezeIsEnglishUI) private var isEnglish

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
            title: breezeText("音质选择", "Audio Quality", isEnglish: isEnglish),
            subtitle: song.isLocalSong
                ? breezeText("本地离线原始母带直通解码", "Local Master Direct Decoding", isEnglish: isEnglish)
                : breezeText("当前生效：\(state.currentQualityLabel)", "Active: \(state.currentQualityLabel)", isEnglish: isEnglish),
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
                                    .fill(isSelected ? roles.controlAccent.opacity(roles.isDark ? 0.22 : 0.14) : cardFill)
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
        case .standard:
            base = breezeText("128 kbps · 极省流量快速起播", "128 kbps · Data-saving fast start", isEnglish: isEnglish)
        case .high:
            base = breezeText("320 kbps · 均衡清晰高品流", "320 kbps · Crisp high-bitrate stream", isEnglish: isEnglish)
        case .lossless:
            base = breezeText("FLAC 无损 · CD 级母带细节保留", "FLAC Lossless · CD-grade master detail", isEnglish: isEnglish)
        case .hiRes:
            base = breezeText("24-bit 高解析 · 丰富高频泛音延伸", "24-bit Hi-Res · Extended harmonic detail", isEnglish: isEnglish)
        case .viperAtmos:
            base = breezeText("全景声多维空间封装", "Spatial Atmos multi-dimensional mix", isEnglish: isEnglish)
        }
        if supported { return base }
        return breezeText(
            "\(base)（如当前曲无此档将自动顺滑回退）",
            "\(base) (auto-fallback if unavailable)",
            isEnglish: isEnglish
        )
    }
}

// MARK: - 4. SpeedPitchSheet (Independent Speed 0.5x–2.0x + Pitch ±12 Semitones)

/// 倍速与独立 ±12 半音变调工作面板（驱动原生 `AVAudioUnitTimePitch`）。
public struct SpeedPitchSheet: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss
    @Environment(\.breezeIsEnglishUI) private var isEnglish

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
            title: breezeText("倍速与独立变调", "Speed & Pitch", isEnglish: isEnglish),
            subtitle: breezeText("64-bit Spectral 引擎 · 零失真变速变调", "64-bit Spectral Engine · Lossless Time-Pitch", isEnglish: isEnglish),
            roles: roles,
            onDismiss: { dismiss() },
            headerTrailing: {
                Button(breezeText("重置", "Reset", isEnglish: isEnglish)) {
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
                            Text(breezeText("播放倍速", "Playback Speed", isEnglish: isEnglish))
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            Text(String(format: "%.2fx", state.playbackSpeed))
                                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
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
                                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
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
                            Text(breezeText("升降调（半音）", "Pitch (Semitones)", isEnglish: isEnglish))
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            Text(PlayerFormatting.formatSemitones(state.pitchSemitones))
                                .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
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
                                    Text(st == 0 ? breezeText("原调", "0", isEnglish: isEnglish) : String(format: "%+.0f", st))
                                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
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
                            Text(breezeText("变速连带变调", "Link Pitch to Speed", isEnglish: isEnglish))
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Text(breezeText("模拟实体黑胶变速时音高随转速同步变化的听感", "Simulate analog vinyl pitch shift as speed changes", isEnglish: isEnglish))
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
                        .toggleStyle(BreezeCompactToggleStyle(onColor: roles.toggleOnTrack))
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
    @Environment(\.breezeIsEnglishUI) private var isEnglish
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
            title: breezeText("睡眠定时", "Sleep Timer", isEnglish: isEnglish),
            subtitle: timer.isActive
                ? activeStatusText(timer)
                : breezeText("定时柔和渐弱暂停，安心伴眠", "Smooth fade-out pause for restful sleep", isEnglish: isEnglish),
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
                                    .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(primaryInk)
                                Text(timer.isInFinalFade
                                    ? breezeText("最后 5 秒平滑渐弱淡出中…", "Fading out smoothly over the last 5s…", isEnglish: isEnglish)
                                    : breezeText("将在倒计时结束时自动平滑停播", "Will gently pause when countdown ends", isEnglish: isEnglish)
                                )
                                    .font(.system(size: 12))
                                    .foregroundStyle(secondaryInk)
                            }
                            Spacer()
                            Button(breezeText("取消定时", "Cancel", isEnglish: isEnglish)) {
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
                                    Text(breezeText("分钟", "min", isEnglish: isEnglish))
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
                                Text(breezeText("播完本曲", "End Track", isEnglish: isEnglish))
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
                            Text(breezeText("自定义时长", "Custom Duration", isEnglish: isEnglish))
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Spacer()
                            Text(breezeText("\(Int(customMinutes)) 分钟", "\(Int(customMinutes)) min", isEnglish: isEnglish))
                                .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(roles.controlAccent)
                        }
                        Slider(value: $customMinutes, in: 5 ... 120, step: 5)
                            .tint(roles.sliderActiveTrack)
                        Button {
                            BreezeHaptics.lightImpact()
                            bindings.actions.onSetSleepTimer(Int(customMinutes), timer.stopAfterCurrentSong)
                        } label: {
                            Text(breezeText("启用 \(Int(customMinutes)) 分钟定时关闭", "Start \(Int(customMinutes)) min Timer", isEnglish: isEnglish))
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
                            Text(breezeText("倒计时结束播完当前歌曲再停", "Finish Current Track", isEnglish: isEnglish))
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Text(breezeText("避免在副歌高潮处突然中断", "Avoid pausing abruptly mid-chorus", isEnglish: isEnglish))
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
                        .toggleStyle(BreezeCompactToggleStyle(onColor: roles.toggleOnTrack))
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
            return isEnglish
                ? String(format: "%02lld:%02lld left", mins, secs)
                : String(format: "剩余 %02lld:%02lld", mins, secs)
        }
        return breezeText("待当前歌曲播完后自动暂停", "Pauses after current track ends", isEnglish: isEnglish)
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
    @Environment(\.breezeIsEnglishUI) private var isEnglish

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
            (breezeText("歌曲名", "Title", isEnglish: isEnglish), song.title),
            (breezeText("歌手", "Artist", isEnglish: isEnglish), detail.singerName),
            (breezeText("专辑", "Album", isEnglish: isEnglish), detail.albumName),
            (breezeText("音质规格", "Audio Quality", isEnglish: isEnglish), detail.audioQuality),
            (breezeText("采样 / 位深", "Sample / Depth", isEnglish: isEnglish), detail.sampleRate),
            (breezeText("参考码率", "Bitrate", isEnglish: isEnglish), detail.bitRate),
            (breezeText("文件体积", "File Size", isEnglish: isEnglish), detail.fileSize),
            (breezeText("发行时间", "Release Date", isEnglish: isEnglish), detail.publishTime),
            (breezeText("发行厂牌", "Label", isEnglish: isEnglish), detail.company),
            (breezeText("音频标识", "Audio ID", isEnglish: isEnglish), detail.fileHash.isEmpty ? song.id : detail.fileHash)
        ]

        BreezePlayerSheetScaffold(
            title: breezeText("曲目详情", "Track Details", isEnglish: isEnglish),
            subtitle: song.isLocalSong
                ? breezeText("本地无损文件元数据", "Local Lossless Metadata", isEnglish: isEnglish)
                : breezeText("音频技术规格与发行信息", "Audio Specs & Release Info", isEnglish: isEnglish),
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
                                    .font(.system(size: 13.5, weight: .semibold, design: idx == rows.count - 1 ? .monospaced : .default))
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
                                onToast(breezeText("已复制\(pair.0)", "Copied \(pair.0)", isEnglish: isEnglish))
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
    @Environment(\.breezeIsEnglishUI) private var isEnglish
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
            title: breezeText("下载至本地文件", "Download to Local Files", isEnglish: isEnglish),
            subtitle: breezeText("保存路径：\(options.downloadDirectoryHint)", "Path: \(options.downloadDirectoryHint)", isEnglish: isEnglish),
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            if !bindings.state.isMusicDownloadEnabled {
                VStack(spacing: 12) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 36))
                        .foregroundStyle(secondaryInk)
                    Text(breezeText("下载功能已关闭", "Downloads Disabled", isEnglish: isEnglish))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(primaryInk)
                    Text(breezeText("如需使用，请前往「设置 → 权限与隐私中心」手动开启。", "Enable this manually in Settings → Permissions & Privacy.", isEnglish: isEnglish))
                        .font(.system(size: 13))
                        .foregroundStyle(secondaryInk)
                        .multilineTextAlignment(.center)
                }
                .padding(28)
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(breezeText("选择下载音质", "Select Download Quality", isEnglish: isEnglish))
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
                                            .fill(selected ? roles.controlAccent.opacity(roles.isDark ? 0.22 : 0.14) : cardFill)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        VStack(spacing: 10) {
                            downloadToggleRow(breezeText("内嵌 1000P 高清专辑封面", "Embed 1000P HD Artwork", isEnglish: isEnglish), isOn: $options.embedHdCover, primaryInk: primaryInk)
                            downloadToggleRow(breezeText("内嵌同步双语歌词标签", "Embed Synced Lyrics Tag", isEnglish: isEnglish), isOn: $options.embedLyrics, primaryInk: primaryInk)
                            downloadToggleRow(breezeText("额外保存独立 .lrc 歌词文件", "Save Standalone .lrc File", isEnglish: isEnglish), isOn: $options.saveStandaloneLrcFile, primaryInk: primaryInk)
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
                                Text(breezeText("开始下载 · \(selectedQuality.shortBadge)", "Download · \(selectedQuality.shortBadge)", isEnglish: isEnglish))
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
                .toggleStyle(BreezeCompactToggleStyle(onColor: roles.toggleOnTrack))
        }
    }
}

// MARK: - 8. LyricSettingsSheet (2×2 Toggle Grid + 6 Themes + Bluetooth Delay Calibration + PiP/AVRCP)

/// 歌词设置面板：6 套流光主题、对齐排版、字号/行距/景深调节、2×2 快捷开关网格、蓝牙延迟校准 (`-5000..+5000ms`) 与 PiP/AVRCP 歌词开关。
public struct LyricSettingsSheet: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss
    @Environment(\.breezeIsEnglishUI) private var isEnglish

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
            title: breezeText("歌词样式与校准", "Lyrics & Calibration", isEnglish: isEnglish),
            subtitle: breezeText("统一逐字流光 · 蓝牙延迟精准对齐", "Karaoke Glow · Bluetooth Latency Sync", isEnglish: isEnglish),
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. 6 套高亮流光主题 (3 列 × 2 行，无边框着色选中)
                    VStack(alignment: .leading, spacing: 9) {
                        Text(breezeText("逐字流光主题", "Highlight Theme", isEnglish: isEnglish))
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
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(LinearGradient(colors: [pCol, sCol], startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 13, height: 13)
                                        Text(theme.label)
                                            .font(.system(size: 12, weight: selected ? .bold : .semibold, design: .rounded))
                                            .foregroundStyle(selected ? roles.controlAccent : primaryInk)
                                            .lineLimit(1)
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 9.5, weight: .heavy))
                                                .foregroundStyle(roles.controlAccent)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(selected ? roles.controlAccent.opacity(roles.isDark ? 0.22 : 0.14) : cardFill)
                                    )
                                }
                                .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.95))
                            }
                        }
                    }

                    // 2. 2×2 网格核心特性开关（逐字扫光 / 景深模糊 / 双语翻译 / 罗马音注音）
                    VStack(alignment: .leading, spacing: 9) {
                        Text(breezeText("显示特性", "Display Features", isEnglish: isEnglish))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(secondaryInk)

                        let gridCols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                        LazyVGrid(columns: gridCols, spacing: 10) {
                            gridToggleCard(
                                icon: "sparkles",
                                title: breezeText("逐字流光", "Karaoke Glow", isEnglish: isEnglish),
                                subtitle: breezeText("KRC 逐字扫光微抬", "Word-by-word sweep & lift", isEnglish: isEnglish),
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
                                title: breezeText("景深模糊", "Depth Blur", isEnglish: isEnglish),
                                subtitle: breezeText("非焦点行距离虚化", "Distance-based bokeh blur", isEnglish: isEnglish),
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
                                title: breezeText("双语译文", "Translation", isEnglish: isEnglish),
                                subtitle: breezeText("外语歌曲译文对照", "Bilingual translated lines", isEnglish: isEnglish),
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
                                title: breezeText("罗马音注音", "Phonetics", isEnglish: isEnglish),
                                subtitle: breezeText("日韩粤拼辅助跟唱", "Romaji & pronunciation guide", isEnglish: isEnglish),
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
                            Text(breezeText("排版对齐", "Alignment", isEnglish: isEnglish))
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
                            title: breezeText("主歌词字号", "Lyric Font Size", isEnglish: isEnglish),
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
                            title: breezeText("歌词行距", "Line Spacing", isEnglish: isEnglish),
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
                            title: breezeText("背景压暗", "Background Dim", isEnglish: isEnglish),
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
                                Text(breezeText("蓝牙延迟自动校准", "Bluetooth Latency Sync", isEnglish: isEnglish))
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                Text(extras.isBluetoothOutputConnected
                                    ? breezeText("蓝牙音频已连接 · 实时补偿生效", "Bluetooth connected · Live offset active", isEnglish: isEnglish)
                                    : breezeText("未连接蓝牙 · 连接后自动叠加生效", "No Bluetooth · Applies when connected", isEnglish: isEnglish)
                                )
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
                            .toggleStyle(BreezeCompactToggleStyle(onColor: roles.toggleOnTrack))
                        }

                        lyricSliderRow(
                            title: breezeText("蓝牙补偿值", "Bluetooth Offset", isEnglish: isEnglish),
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
                            title: breezeText("本曲手动偏移", "Track Manual Offset", isEnglish: isEnglish),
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
                                Text(breezeText("画中画 (PiP) 悬浮逐字歌词", "PiP Floating Karaoke Lyrics", isEnglish: isEnglish))
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                Text(breezeText("切到桌面或其他 App 时悬浮展示 60fps 逐字歌词", "Float 60fps word-synced lyrics over other apps", isEnglish: isEnglish))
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
                            .toggleStyle(BreezeCompactToggleStyle(onColor: roles.toggleOnTrack))
                        }

                        Rectangle().fill(primaryInk.opacity(0.07)).frame(height: 0.6)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(breezeText("锁屏与蓝牙 AVRCP 标题歌词", "Lock Screen & AVRCP Lyrics", isEnglish: isEnglish))
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                Text(breezeText("通过系统媒体元数据向车载屏幕或蓝牙仪表同步当前句", "Sync current lyric line to Bluetooth displays", isEnglish: isEnglish))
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
                            .toggleStyle(BreezeCompactToggleStyle(onColor: roles.toggleOnTrack))
                        }

                        Rectangle().fill(primaryInk.opacity(0.07)).frame(height: 0.6)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(breezeText("歌词页保持屏幕常亮", "Keep Screen Awake on Lyrics", isEnglish: isEnglish))
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                Text(breezeText("跟唱或练歌期间自动防止熄屏", "Prevent auto-lock while reading lyrics", isEnglish: isEnglish))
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
                            .toggleStyle(BreezeCompactToggleStyle(onColor: roles.toggleOnTrack))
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
                    HStack(spacing: 3) {
                        if isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .heavy))
                        }
                        Text(isOn ? breezeText("已开", "On", isEnglish: isEnglish) : breezeText("关闭", "Off", isEnglish: isEnglish))
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundStyle(isOn ? roles.controlAccent : secondaryInk)
                }
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(isOn ? roles.controlAccent : primaryInk)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isOn ? roles.controlAccent.opacity(roles.isDark ? 0.22 : 0.14) : cardFill)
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
        let hapticBinding = Binding<Double>(
            get: { value.wrappedValue },
            set: { newVal in
                let prev = value.wrappedValue
                if abs(newVal - prev) >= max(step * 0.5, 0.0001) {
                    BreezeHaptics.selection()
                }
                value.wrappedValue = newVal
            }
        )
        return VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(primaryInk)
                Spacer()
                Text(valueText)
                    .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(roles.controlAccent)
            }
            Slider(value: hapticBinding, in: range, step: step)
                .tint(roles.sliderActiveTrack)
        }
    }
}

// MARK: - 9. PlayerCarCabinQuickSheet (1:1 Android CarModeOverlays.kt CarModeQuickControlSheet)

/// 播放页车载座舱声学快捷控制面板（不替换、不篡改底层旗舰播放页，1:1 对齐 Android `CarModeOverlays.kt`）：
/// - 一秒切换 4 款 64-bit 座舱声场预设（主驾皇帝位 / 全车均衡环绕 / 车载重低音炮 / 原车音响直通）；
/// - 车机中控与仪表盘蓝牙 AVRCP 同步歌词开关 + `-5000 .. +5000 ms` 延迟校准；
/// - 导航播报自动柔和降音开关；
/// - 置底一键跳转完整车载设置或退出当前车载状态并无感还原日常耳机音效。
public struct PlayerCarCabinQuickSheet: View {
    public let bindings: PlayerStageBindings
    public let roles: CoverColorRoles

    @Environment(\.dismiss) private var dismiss
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @State private var showManualOffsetAlert: Bool = false
    @State private var manualOffsetInputText: String = ""

    public init(bindings: PlayerStageBindings, roles: CoverColorRoles) {
        self.bindings = bindings
        self.roles = roles
    }

    private var cyanAccent: Color {
        roles.isDark ? Color(rgbHex: 0x00D4B6) : Color(rgbHex: 0x009E88)
    }

    private var mintAccent: Color {
        roles.isDark ? Color(rgbHex: 0x00C4A7) : Color(rgbHex: 0x00947E)
    }

    private var coralAccent: Color {
        Color(rgbHex: 0xFF5A6E)
    }

    public var body: some View {
        let carState = bindings.state.carState
        let primaryInk = roles.isDark ? Color.white : Color(rgbHex: 0x0F172A)
        let secondaryInk = roles.isDark ? Color.white.opacity(0.64) : Color(rgbHex: 0x475569)
        let cardFill = roles.isDark ? Color.white.opacity(0.075) : Color.white.opacity(0.86)
        let nestedFill = roles.isDark ? Color.white.opacity(0.07) : Color(rgbHex: 0x0F172A, alpha: 0.05)

        let deviceText = carState.activeCarDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPlaceholderManualDevice = deviceText.isEmpty
            || deviceText == "手机驾驶模式"
            || deviceText == "手动驾驶模式"
            || deviceText == "座舱运行中"
        let sourceLabel: String = {
            if !carState.isCarModeActive {
                return breezeText("当前为手机日常模式 · 选择声场即可开启座舱预览", "Everyday audio active · tap a preset to preview cabin DSP", isEnglish: isEnglish)
            }
            if carState.manualPreviewActive || carState.activeConnectionSource == .manualDrivingMode {
                let suffix = isPlaceholderManualDevice
                    ? breezeText("已自动保护日常音效", "Everyday EQ protected", isEnglish: isEnglish)
                    : deviceText
                return breezeText("手动车载预览 · \(suffix)", "Manual Cabin Preview · \(suffix)", isEnglish: isEnglish)
            }
            let tail = isPlaceholderManualDevice
                ? breezeText("已自动保护日常音效", "Everyday EQ protected", isEnglish: isEnglish)
                : deviceText
            return "\(carState.activeConnectionSource.label) · \(tail)"
        }()

        BreezePlayerSheetScaffold(
            title: breezeText("车载座舱声学中心", "Car Cabin Acoustics", isEnglish: isEnglish),
            titleBadge: carState.isCarModeActive ? carState.cabinAcousticMode.shortBadge : nil,
            subtitle: sourceLabel,
            roles: roles,
            onDismiss: { dismiss() }
        ) {
            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        // 1. 64-bit 座舱声场预设（2×2 无边框色阶卡片，1:1 Android CarModeOverlays.kt）
                        VStack(alignment: .leading, spacing: 8) {
                            Text(breezeText("64-bit 座舱声场预设", "64-bit Cabin Presets", isEnglish: isEnglish))
                                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                .foregroundStyle(secondaryInk)

                            let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(CarCabinAcousticMode.allCases, id: \.self) { mode in
                                    let selected = carState.cabinAcousticMode == mode && carState.isCarModeActive
                                    Button {
                                        BreezeHaptics.selection()
                                        if !carState.isCarModeActive {
                                            bindings.actions.onSetManualCarModeActive(true)
                                        }
                                        bindings.actions.onSelectCarCabinMode(mode)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 6) {
                                                if selected {
                                                    Circle()
                                                        .fill(cyanAccent)
                                                        .frame(width: 7, height: 7)
                                                }
                                                Text(mode.label)
                                                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                                                    .foregroundStyle(selected ? cyanAccent : primaryInk)
                                                    .lineLimit(1)
                                            }
                                            Text(cabinModeSpecSubtitle(mode))
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(selected ? cyanAccent.opacity(0.88) : secondaryInk)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 12)
                                        .background(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .fill(selected ? cyanAccent.opacity(roles.isDark ? 0.20 : 0.13) : cardFill)
                                        )
                                    }
                                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
                                }
                            }
                        }

                        // 2. 车机中控同步歌词与导航柔和降音联动卡
                        VStack(spacing: 12) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2.5) {
                                    Text(breezeText("车机中控与仪表盘同步歌词", "Bluetooth AVRCP Car Lyrics", isEnglish: isEnglish))
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .foregroundStyle(primaryInk)
                                    Text(breezeText("前奏自动跳过制作信息 · 间奏优雅显示音符", "Skips intro credits · shows musical notes on interludes", isEnglish: isEnglish))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(secondaryInk)
                                }
                                Spacer(minLength: 8)
                                Toggle("", isOn: Binding(
                                    get: { carState.carBluetoothLyricEnabled },
                                    set: { on in
                                        BreezeHaptics.selection()
                                        bindings.actions.onSetCarBluetoothLyricEnabled(on)
                                    }
                                ))
                                .labelsHidden()
                                .toggleStyle(BreezeCompactToggleStyle(onColor: cyanAccent))
                            }

                            if carState.carBluetoothLyricEnabled {
                                VStack(alignment: .leading, spacing: 7) {
                                    let offsetMs = carState.carLyricOffsetMs
                                    let offsetSign = offsetMs > 0 ? "+" : ""
                                    HStack {
                                        Text(breezeText("车机歌词延迟校准（负延后 · 正提前）", "Car Lyric Latency Offset", isEnglish: isEnglish))
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(primaryInk.opacity(0.84))
                                        Spacer()
                                        Button {
                                            manualOffsetInputText = String(offsetMs)
                                            showManualOffsetAlert = true
                                        } label: {
                                            HStack(spacing: 3.5) {
                                                Text("\(offsetSign)\(offsetMs) ms")
                                                    .font(.system(size: 12, weight: .heavy, design: .rounded).monospacedDigit())
                                                Image(systemName: "pencil")
                                                    .font(.system(size: 10.5, weight: .bold))
                                            }
                                            .foregroundStyle(cyanAccent)
                                            .padding(.horizontal, 8.5)
                                            .padding(.vertical, 3.5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(cyanAccent.opacity(roles.isDark ? 0.18 : 0.12))
                                            )
                                        }
                                        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
                                    }

                                    Slider(
                                        value: Binding(
                                            get: { Double(offsetMs) },
                                            set: { raw in
                                                let snapped = Int64((raw / 50.0).rounded()) * 50
                                                bindings.actions.onSetCarLyricOffsetMs(min(max(snapped, -5_000), 5_000))
                                            }
                                        ),
                                        in: -5_000 ... 5_000
                                    )
                                    .tint(cyanAccent)

                                    HStack(spacing: 6) {
                                        cabinOffsetPill("-200", targetMs: offsetMs - 200, highlighted: false, primaryInk: primaryInk, nestedFill: nestedFill)
                                        cabinOffsetPill("-50", targetMs: offsetMs - 50, highlighted: false, primaryInk: primaryInk, nestedFill: nestedFill)
                                        cabinOffsetPill(breezeText("默认", "Default", isEnglish: isEnglish), targetMs: -250, highlighted: offsetMs == -250, primaryInk: primaryInk, nestedFill: nestedFill)
                                        cabinOffsetPill("+50", targetMs: offsetMs + 50, highlighted: false, primaryInk: primaryInk, nestedFill: nestedFill)
                                        cabinOffsetPill("+200", targetMs: offsetMs + 200, highlighted: false, primaryInk: primaryInk, nestedFill: nestedFill)
                                    }
                                }
                                .padding(.top, 2)
                            }

                            Rectangle()
                                .fill(primaryInk.opacity(0.07))
                                .frame(height: 0.6)

                            let duckPct = Int((carState.navDuckingTargetGain * 100).rounded())
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2.5) {
                                    Text(
                                        breezeText(
                                            "导航播报自动柔和降音 (\(duckPct)%)",
                                            "Navigation Smart Ducking (\(duckPct)%)",
                                            isEnglish: isEnglish
                                        )
                                    )
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(primaryInk)
                                    Text(
                                        breezeText(
                                            "导航说话时自然压低音乐并让出人声，听清每句路况提示",
                                            "Smoothly lowers music and carves out vocal frequencies for turn prompts",
                                            isEnglish: isEnglish
                                        )
                                    )
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                                }
                                Spacer(minLength: 8)
                                Toggle("", isOn: Binding(
                                    get: { carState.smartNavDuckingEnabled },
                                    set: { on in
                                        BreezeHaptics.selection()
                                        bindings.actions.onSetCarSmartNavDuckingEnabled(on)
                                    }
                                ))
                                .labelsHidden()
                                .toggleStyle(BreezeCompactToggleStyle(onColor: mintAccent))
                            }
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(cardFill)
                        )
                        .shadow(
                            color: roles.isDark ? .clear : Color(rgbHex: 0x0F172A, alpha: 0.035),
                            radius: 8,
                            x: 0,
                            y: 2
                        )
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                }

                // 3. 置底快捷操作栏（左完整车载设置，右一键退出车载并无感还原日常音效）
                HStack(spacing: 10) {
                    Button {
                        BreezeHaptics.selection()
                        dismiss()
                        bindings.actions.onOpenCarSettings()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text(breezeText("完整车载设置", "Car Settings", isEnglish: isEnglish))
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(primaryInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(cardFill)
                        )
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))

                    Button {
                        BreezeHaptics.mediumImpact(intensity: 0.76)
                        if carState.isCarModeActive {
                            bindings.actions.onDisconnectCarSessionTemporarily()
                            dismiss()
                        } else {
                            bindings.actions.onSetManualCarModeActive(true)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: carState.isCarModeActive ? "power" : "car.fill")
                                .font(.system(size: 13.5, weight: .bold))
                            Text(
                                carState.isCarModeActive
                                    ? breezeText("退出车载并还原音效", "Exit Car DSP", isEnglish: isEnglish)
                                    : breezeText("开启座舱声学", "Enable Cabin DSP", isEnglish: isEnglish)
                            )
                            .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                            .lineLimit(1)
                        }
                        .foregroundStyle(carState.isCarModeActive ? coralAccent : Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(
                                    carState.isCarModeActive
                                        ? coralAccent.opacity(roles.isDark ? 0.18 : 0.12)
                                        : cyanAccent
                                )
                        )
                    }
                    .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.96))
                    .accessibilityIdentifier("breeze.carmode.exit")
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
        }
        .alert(breezeText("手动设置车载蓝牙歌词校准", "Car Bluetooth Lyric Offset", isEnglish: isEnglish), isPresented: $showManualOffsetAlert) {
            TextField("-5000 .. +5000", text: $manualOffsetInputText)
                .keyboardType(.numbersAndPunctuation)
            Button(breezeText("取消", "Cancel", isEnglish: isEnglish), role: .cancel) {}
            Button(breezeText("确定", "Apply", isEnglish: isEnglish)) {
                if let parsed = Int64(manualOffsetInputText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    bindings.actions.onSetCarLyricOffsetMs(min(max(parsed, -5_000), 5_000))
                }
            }
        } message: {
            Text(
                breezeText(
                    "车机歌词慢于歌声请填正数（如 +1200 提前推送）；声音慢于歌词请填负数（如 -1200 延后推送）。",
                    "Use positive ms to push lyrics earlier, or negative ms to delay lyrics (-5000 to +5000 ms).",
                    isEnglish: isEnglish
                )
            )
        }
    }

    private func cabinModeSpecSubtitle(_ mode: CarCabinAcousticMode) -> String {
        switch mode {
        case .driverSweetSpot:
            return breezeText("2.25ms 主驾声像校准", "2.25ms ITD Sweet Spot", isEnglish: isEnglish)
        case .fullCabinSurround:
            return breezeText("前后排宽甜区包裹", "Balanced Full Cabin", isEnglish: isEnglish)
        case .carSubwoofer:
            return breezeText("低频下潜与车门抑振", "Sub-Bass & Anti-Boom", isEnglish: isEnglish)
        case .directBypass:
            return breezeText("原车音响纯净直出", "Bit-Clean Bypass", isEnglish: isEnglish)
        }
    }

    private func cabinOffsetPill(
        _ label: String,
        targetMs: Int64,
        highlighted: Bool,
        primaryInk: Color,
        nestedFill: Color
    ) -> some View {
        Button {
            BreezeHaptics.selection()
            bindings.actions.onSetCarLyricOffsetMs(min(max(targetMs, -5_000), 5_000))
        } label: {
            Text(label)
                .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(highlighted ? cyanAccent : primaryInk.opacity(0.86))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(highlighted ? cyanAccent.opacity(roles.isDark ? 0.22 : 0.14) : nestedFill)
                )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressedScale: 0.94))
    }
}
