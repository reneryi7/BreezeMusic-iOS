import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Pure Math for 120Hz Finger Drag Range Selection (1:1 Android ConceptDragRangeSelect.kt)

/// Pure, deterministic range-selection and edge-auto-scroll math aligned with Android `ConceptDragRangeSelect`.
public enum BreezeDragRangeSelectMath: Sendable {
    /// Width of the left checkbox hot zone where immediate vertical sweeping starts range selection.
    public static let leftHotZoneWidthPt: CGFloat = 64.0
    /// Top/bottom edge band height that triggers continuous auto-scrolling during drag selection.
    public static let edgeScrollZonePt: CGFloat = 92.0
    /// Maximum auto-scroll speed (points per second) when pointer reaches the viewport edge.
    public static let maxAutoScrollSpeedPtPerSec: CGFloat = 1120.0
    /// Minimum drag distance (points) before engaging range selection in the left hot zone.
    public static let touchSlopPt: CGFloat = 5.0

    public enum Action: String, Equatable, Sendable {
        case select
        case deselect
    }

    /// Computes the next selection set from an immutable `initialSelection` snapshot.
    /// Reversing drag direction naturally restores rows outside `[min(anchor, current)...max(anchor, current)]`
    /// back to their pre-drag state without manual undo bookkeeping.
    public static func computeSelectionRange(
        orderedKeys: [String],
        initialSelection: Set<String>,
        anchorIndex: Int,
        currentIndex: Int,
        action: Action,
        isKeySelectable: (String) -> Bool = { _ in true }
    ) -> Set<String> {
        guard !orderedKeys.isEmpty else { return initialSelection }
        let maxIdx = orderedKeys.count - 1
        let clampedAnchor = min(max(anchorIndex, 0), maxIdx)
        let clampedCurrent = min(max(currentIndex, 0), maxIdx)
        let low = min(clampedAnchor, clampedCurrent)
        let high = max(clampedAnchor, clampedCurrent)

        var result = initialSelection
        for idx in low...high {
            let key = orderedKeys[idx]
            guard isKeySelectable(key) else { continue }
            switch action {
            case .select:
                result.insert(key)
            case .deselect:
                result.remove(key)
            }
        }
        return result
    }

    /// Quadratic-eased edge auto-scroll velocity in points/sec.
    /// Returns negative speed near the top edge (scroll up), positive near the bottom edge (scroll down), and `0` in the middle.
    public static func computeAutoScrollSpeedPtPerSec(
        pointerY: CGFloat,
        viewportHeight: CGFloat,
        edgeZonePt: CGFloat = edgeScrollZonePt,
        maxSpeedPtPerSec: CGFloat = maxAutoScrollSpeedPtPerSec
    ) -> CGFloat {
        guard viewportHeight > 1, edgeZonePt > 0, maxSpeedPtPerSec > 0 else { return 0 }
        let effectiveZone = min(edgeZonePt, viewportHeight * 0.42)
        guard effectiveZone > 1 else { return 0 }

        if pointerY < effectiveZone {
            let ratio = min(max((effectiveZone - pointerY) / effectiveZone, 0), 1)
            return -(ratio * ratio) * maxSpeedPtPerSec
        }
        let distFromBottom = viewportHeight - pointerY
        if distFromBottom < effectiveZone {
            let ratio = min(max((effectiveZone - distFromBottom) / effectiveZone, 0), 1)
            return (ratio * ratio) * maxSpeedPtPerSec
        }
        return 0
    }

    /// Resolves the row index under `pointerY`, gracefully handling inter-row spacing gaps.
    public static func hitTestRowIndex(
        pointerY: CGFloat,
        rowFrames: [(index: Int, frame: CGRect)],
        maxGapTolerance: CGFloat = 28
    ) -> Int? {
        guard !rowFrames.isEmpty else { return nil }
        if let direct = rowFrames.first(where: { pointerY >= $0.frame.minY && pointerY <= $0.frame.maxY }) {
            return direct.index
        }
        var nearestIndex: Int?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for entry in rowFrames {
            let dist: CGFloat
            if pointerY < entry.frame.minY {
                dist = entry.frame.minY - pointerY
            } else {
                dist = pointerY - entry.frame.maxY
            }
            if dist < bestDistance {
                bestDistance = dist
                nearestIndex = entry.index
            }
        }
        guard bestDistance <= maxGapTolerance else { return nil }
        return nearestIndex
    }
}

// MARK: - SwiftUI Preference Key & Row Frame Collector

public struct BreezeDragSelectRowFrame: Equatable, Sendable {
    public let key: String
    public let index: Int
    public let frame: CGRect

    public init(key: String, index: Int, frame: CGRect) {
        self.key = key
        self.index = index
        self.frame = frame
    }
}

private struct BreezeDragSelectRowFramesPreferenceKey: PreferenceKey {
    static let defaultValue: [String: BreezeDragSelectRowFrame] = [:]

    static func reduce(value: inout [String: BreezeDragSelectRowFrame], nextValue: () -> [String: BreezeDragSelectRowFrame]) {
        value.merge(nextValue()) { _, newer in newer }
    }
}

public extension View {
    /// Registers a multi-selectable row's frame within the enclosing `BreezeDragRangeSelectHost` coordinate space.
    func breezeDragRangeSelectRow(
        key: String,
        index: Int,
        coordinateSpaceName: String,
        enabled: Bool = true
    ) -> some View {
        self
            .id(key)
            .background {
                if enabled {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: BreezeDragSelectRowFramesPreferenceKey.self,
                            value: [
                                key: BreezeDragSelectRowFrame(
                                    key: key,
                                    index: index,
                                    frame: proxy.frame(in: .named(coordinateSpaceName))
                                )
                            ]
                        )
                    }
                }
            }
    }
}

// MARK: - 120Hz Drag Range Select Host Modifier

/// Multi-select host providing 120Hz finger drag range selection on any `ScrollView`:
/// 1. Direct vertical sweep inside the left `64pt` checkbox hot zone while `isSelectionMode` is active;
/// 2. Long-press (~0.28s) anywhere on a row followed by continuous vertical sweeping;
/// 3. Reverse-drag automatically restores previously swept rows to their initial snapshot;
/// 4. Continuous 120Hz `TimelineView` edge auto-scroll via `ScrollViewProxy` when dragging near top/bottom edges.
public struct BreezeDragRangeSelectHostModifier: ViewModifier {
    let isSelectionMode: Bool
    let orderedKeys: [String]
    let selectedKeys: Set<String>
    let coordinateSpaceName: String
    let scrollProxy: ScrollViewProxy?
    let leftHotZoneWidth: CGFloat
    let isKeySelectable: (String) -> Bool
    let onSelectionChanged: (Set<String>) -> Void

    @State private var rowFrames: [String: BreezeDragSelectRowFrame] = [:]
    @State private var viewportSize: CGSize = .zero

    @State private var isDragSelecting: Bool = false
    @State private var dragAnchorIndex: Int?
    @State private var lastAppliedIndex: Int?
    @State private var dragAction: BreezeDragRangeSelectMath.Action = .select
    @State private var initialSelectionSnapshot: Set<String> = []
    @State private var currentPointerY: CGFloat = 0
    @State private var autoScrollStepAccumulator: CGFloat = 0
    @State private var lastTimelineTimestamp: TimeInterval = 0

    private var sortedVisibleFrames: [(index: Int, frame: CGRect)] {
        rowFrames.values
            .map { (index: $0.index, frame: $0.frame) }
            .sorted { $0.index < $1.index }
    }

    public func body(content: Content) -> some View {
        let hotZoneGesture = DragGesture(
            minimumDistance: BreezeDragRangeSelectMath.touchSlopPt,
            coordinateSpace: .named(coordinateSpaceName)
        )
        .onChanged { value in
            guard isSelectionMode, !orderedKeys.isEmpty else { return }
            if !isDragSelecting {
                // Only engage direct drag when started in the left checkbox hot zone and moving predominantly vertically.
                guard value.startLocation.x <= leftHotZoneWidth else { return }
                let dx = abs(value.translation.width)
                let dy = abs(value.translation.height)
                guard dy >= BreezeDragRangeSelectMath.touchSlopPt, dy >= dx * 0.85 else { return }
                beginDragSelection(at: value.startLocation.y, currentY: value.location.y)
            } else {
                updateDragSelection(pointerY: value.location.y)
            }
        }
        .onEnded { _ in
            endDragSelection()
        }

        let longPressSweepGesture = LongPressGesture(minimumDuration: 0.26)
            .sequenced(
                before: DragGesture(
                    minimumDistance: 0,
                    coordinateSpace: .named(coordinateSpaceName)
                )
            )
            .onChanged { phase in
                guard isSelectionMode, !orderedKeys.isEmpty else { return }
                switch phase {
                case .first:
                    break
                case .second(true, let drag):
                    guard let drag else { return }
                    if !isDragSelecting {
                        beginDragSelection(at: drag.startLocation.y, currentY: drag.location.y)
                    } else {
                        updateDragSelection(pointerY: drag.location.y)
                    }
                case .second(false, _):
                    break
                }
            }
            .onEnded { _ in
                endDragSelection()
            }

        content
            .coordinateSpace(name: coordinateSpaceName)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { viewportSize = proxy.size }
                        .onChange(of: proxy.size) { _, next in viewportSize = next }
                }
            }
            .onPreferenceChange(BreezeDragSelectRowFramesPreferenceKey.self) { next in
                rowFrames = next
            }
            .highPriorityGesture(hotZoneGesture, including: isSelectionMode ? .all : .subviews)
            .simultaneousGesture(longPressSweepGesture, including: isSelectionMode ? .all : .subviews)
            .overlay {
                if isDragSelecting {
                    TimelineView(.animation(minimumInterval: 1.0 / 120.0, paused: !isDragSelecting)) { timeline in
                        Color.clear
                            .allowsHitTesting(false)
                            .onChange(of: timeline.date) { _, now in
                                handleAutoScrollTick(now: now.timeIntervalSinceReferenceDate)
                            }
                    }
                }
            }
            .onChange(of: isSelectionMode) { _, active in
                if !active {
                    endDragSelection()
                }
            }
    }

    private func beginDragSelection(at startY: CGFloat, currentY: CGFloat) {
        let frames = sortedVisibleFrames
        guard let hitIdx = BreezeDragRangeSelectMath.hitTestRowIndex(pointerY: startY, rowFrames: frames),
              hitIdx >= 0, hitIdx < orderedKeys.count else {
            return
        }
        let anchorKey = orderedKeys[hitIdx]
        guard isKeySelectable(anchorKey) else { return }

        isDragSelecting = true
        dragAnchorIndex = hitIdx
        lastAppliedIndex = hitIdx
        initialSelectionSnapshot = selectedKeys
        dragAction = selectedKeys.contains(anchorKey) ? .deselect : .select
        currentPointerY = currentY
        autoScrollStepAccumulator = 0
        lastTimelineTimestamp = Date().timeIntervalSinceReferenceDate

        BreezeHaptics.lightImpact()
        applySelection(targetIndex: hitIdx)
        updateDragSelection(pointerY: currentY)
    }

    private func updateDragSelection(pointerY: CGFloat) {
        guard isDragSelecting else { return }
        currentPointerY = pointerY
        let frames = sortedVisibleFrames
        guard let hitIdx = BreezeDragRangeSelectMath.hitTestRowIndex(pointerY: pointerY, rowFrames: frames),
              hitIdx >= 0, hitIdx < orderedKeys.count else {
            return
        }
        if hitIdx != lastAppliedIndex {
            applySelection(targetIndex: hitIdx)
            BreezeHaptics.selection()
        }
    }

    private func applySelection(targetIndex: Int) {
        guard let anchor = dragAnchorIndex else { return }
        lastAppliedIndex = targetIndex
        let nextSelection = BreezeDragRangeSelectMath.computeSelectionRange(
            orderedKeys: orderedKeys,
            initialSelection: initialSelectionSnapshot,
            anchorIndex: anchor,
            currentIndex: targetIndex,
            action: dragAction,
            isKeySelectable: isKeySelectable
        )
        if nextSelection != selectedKeys {
            onSelectionChanged(nextSelection)
        }
    }

    private func handleAutoScrollTick(now: TimeInterval) {
        guard isDragSelecting, let scrollProxy else { return }
        let dt = min(max(now - lastTimelineTimestamp, 0), 0.05)
        lastTimelineTimestamp = now
        guard dt > 0 else { return }

        let speed = BreezeDragRangeSelectMath.computeAutoScrollSpeedPtPerSec(
            pointerY: currentPointerY,
            viewportHeight: viewportSize.height
        )
        guard abs(speed) > 1 else {
            autoScrollStepAccumulator = 0
            return
        }

        let avgRowHeight: CGFloat = {
            let heights = rowFrames.values.map(\.frame.height).filter { $0 > 20 }
            guard !heights.isEmpty else { return 64 }
            return heights.reduce(0, +) / CGFloat(heights.count)
        }()

        autoScrollStepAccumulator += speed * CGFloat(dt)
        let stepThreshold = max(36, avgRowHeight * 0.72)

        if abs(autoScrollStepAccumulator) >= stepThreshold {
            let direction = autoScrollStepAccumulator > 0 ? 1 : -1
            autoScrollStepAccumulator -= CGFloat(direction) * stepThreshold

            let currentIdx = lastAppliedIndex ?? dragAnchorIndex ?? 0
            let nextIdx = min(max(currentIdx + direction, 0), max(orderedKeys.count - 1, 0))
            if nextIdx != currentIdx, nextIdx < orderedKeys.count {
                let targetKey = orderedKeys[nextIdx]
                withAnimation(.linear(duration: 0.08)) {
                    scrollProxy.scrollTo(targetKey, anchor: direction > 0 ? .bottom : .top)
                }
                applySelection(targetIndex: nextIdx)
                BreezeHaptics.selection()
            }
        }
    }

    private func endDragSelection() {
        isDragSelecting = false
        dragAnchorIndex = nil
        lastAppliedIndex = nil
        initialSelectionSnapshot = []
        autoScrollStepAccumulator = 0
    }
}

public extension View {
    /// Attaches 120Hz finger drag range selection (left hot-zone sweep + long-press sweep + edge auto-scroll).
    func breezeDragRangeSelectHost(
        isSelectionMode: Bool,
        orderedKeys: [String],
        selectedKeys: Set<String>,
        coordinateSpaceName: String,
        scrollProxy: ScrollViewProxy? = nil,
        leftHotZoneWidth: CGFloat = BreezeDragRangeSelectMath.leftHotZoneWidthPt,
        isKeySelectable: @escaping (String) -> Bool = { _ in true },
        onSelectionChanged: @escaping (Set<String>) -> Void
    ) -> some View {
        modifier(
            BreezeDragRangeSelectHostModifier(
                isSelectionMode: isSelectionMode,
                orderedKeys: orderedKeys,
                selectedKeys: selectedKeys,
                coordinateSpaceName: coordinateSpaceName,
                scrollProxy: scrollProxy,
                leftHotZoneWidth: leftHotZoneWidth,
                isKeySelectable: isKeySelectable,
                onSelectionChanged: onSelectionChanged
            )
        )
    }
}

// MARK: - Subtle Multi-Select Drag Sweep Guidance Pill

/// Compact, borderless micro-hint banner shown when entering multi-select mode.
public struct BreezeDragRangeSelectHintBanner: View {
    @Environment(\.breezeThemePalette) private var palette
    public let accentColor: Color
    public let selectedCount: Int
    public let totalCount: Int

    public init(accentColor: Color, selectedCount: Int, totalCount: Int) {
        self.accentColor = accentColor
        self.selectedCount = selectedCount
        self.totalCount = totalCount
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.draw.fill")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(accentColor)
            Text("沿左侧勾选区上下滑动，或长按任意行即可连续范围多选")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            Text("\(selectedCount)/\(totalCount)")
                .font(.system(size: 11.5, weight: .heavy).monospacedDigit())
                .foregroundStyle(accentColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7.5)
        .background(
            accentColor.opacity(palette.isDark ? 0.14 : 0.09),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }
}
