import CoreGraphics
import Foundation
import SwiftUI
import BreezeCore

// MARK: - Unified Soft-Press Button Style

/// Tactile press-scale & opacity feedback with automatic `accessibilityReduceMotion` support.
public struct BreezeSoftPressButtonStyle: ButtonStyle {
    public let pressedScale: CGFloat
    public let pressedOpacity: Double
    private let reducedMotionOverride: Bool?

    public init(
        pressedScale: CGFloat = 0.92,
        pressedOpacity: Double = 0.84,
        reducedMotion: Bool? = nil
    ) {
        self.pressedScale = pressedScale
        self.pressedOpacity = pressedOpacity
        self.reducedMotionOverride = reducedMotion
    }

    public init(
        pressScale: CGFloat,
        pressOpacity: Double = 0.80,
        reducedMotion: Bool? = nil
    ) {
        self.pressedScale = pressScale
        self.pressedOpacity = pressOpacity
        self.reducedMotionOverride = reducedMotion
    }

    public func makeBody(configuration: Configuration) -> some View {
        SoftPressBody(
            configuration: configuration,
            pressedScale: pressedScale,
            pressedOpacity: pressedOpacity,
            reducedMotionOverride: reducedMotionOverride
        )
    }

    private struct SoftPressBody: View {
        @Environment(\.accessibilityReduceMotion) private var envReduceMotion
        let configuration: Configuration
        let pressedScale: CGFloat
        let pressedOpacity: Double
        let reducedMotionOverride: Bool?

        private var isReducedMotion: Bool {
            reducedMotionOverride ?? envReduceMotion
        }

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !isReducedMotion ? pressedScale : 1.0)
                .opacity(configuration.isPressed ? pressedOpacity : 1.0)
                .animation(
                    BreezeMotion.resolved(
                        configuration.isPressed ? BreezeMotion.softPress : BreezeMotion.softRelease,
                        reducedMotion: isReducedMotion
                    ),
                    value: configuration.isPressed
                )
        }
    }
}

// MARK: - 1 & 2. BreezeSlidingCategoryTabItem & BreezeSlidingCategoryTabs

/// Data descriptor for an open typographic sliding category tab aligned with Android `ConceptCategoryTabItem`.
public struct BreezeSlidingCategoryTabItem<Key: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    public let key: Key
    public let label: String
    public let badgeText: String?
    public let accentColor: Color

    public var id: Key { key }

    public init(
        key: Key,
        label: String,
        badgeText: String? = nil,
        accentColor: Color
    ) {
        self.key = key
        self.label = label
        self.badgeText = badgeText
        self.accentColor = accentColor
    }
}

/// Pure math helpers for 1:1 continuous pager indicator tracking & centered pre-bias scrolling.
public enum BreezeSlidingCategoryTabsMath: Sendable {
    public static func clampedProgress(_ raw: CGFloat, tabCount: Int) -> CGFloat {
        guard tabCount > 1 else { return 0 }
        return min(max(raw, 0), CGFloat(tabCount - 1))
    }

    /// Interpolates continuous horizontal center X between adjacent tab frame centers.
    public static func interpolatedCenterX(centers: [CGFloat], progress: CGFloat) -> CGFloat {
        guard !centers.isEmpty else { return 0 }
        guard centers.count > 1 else { return centers[0] }
        let p = clampedProgress(progress, tabCount: centers.count)
        let low = Int(floor(p))
        let high = min(low + 1, centers.count - 1)
        let frac = p - CGFloat(low)
        return centers[low] + (centers[high] - centers[low]) * frac
    }

    /// Computes subtle rubber-stretch width expansion mid-swipe (peaking +35% at fractional progress 0.5).
    public static func fluidIndicatorWidth(baseWidth: CGFloat, progress: CGFloat) -> CGFloat {
        let frac = progress - floor(progress)
        let stretch = sin(Double(frac) * .pi)
        return baseWidth * (1.0 + 0.35 * CGFloat(stretch))
    }

    /// Computes centered pre-bias `UnitPoint` so edge tabs avoid awkward jump-back while middle tabs stay comfortably centered.
    public static func centeredPreBiasAnchor(index: Int, totalCount: Int) -> UnitPoint {
        guard totalCount > 2 else {
            return index == 0 ? .leading : .trailing
        }
        let ratio = CGFloat(index) / CGFloat(totalCount - 1)
        let biasedX = 0.24 + 0.52 * ratio
        return UnitPoint(x: biasedX, y: 0.5)
    }
}

private struct BreezeTabFramePreferenceKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { _, newer in newer }
    }
}

/// Borderless open-typography sliding category tab strip aligned with Android `ConceptSlidingCategoryTabs`.
/// - Zero capsule outline or background frame.
/// - Selected tab uses high-contrast heavy typography with subtle bottom-anchored scale; unselected tabs stay soft.
/// - Smooth `3pt` rounded colored underline slides via `@Namespace` + `.matchedGeometryEffect`, OR tracks interactive
///   horizontal pager dragging 1:1 with fluid mid-swipe stretch when `scrollProgress` is supplied.
/// - Scrollable strips use centered pre-bias scrolling so adjacent tabs remain visible ahead of swipe direction.
public struct BreezeSlidingCategoryTabs<Key: Hashable & Sendable, TrailingContent: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @ScaledMetric(relativeTo: .body) private var dynamicTypeScaleProbe: CGFloat = 17
    @ScaledMetric(relativeTo: .caption2) private var scaledBadgeFontSize: CGFloat = 11

    @Namespace private var indicatorNamespace
    @State private var tabFrames: [Int: CGRect] = [:]

    private let tabs: [BreezeSlidingCategoryTabItem<Key>]
    private let selectedKey: Key
    private let scrollProgress: CGFloat?
    private let itemSpacing: CGFloat
    private let fontSize: CGFloat
    private let indicatorWidth: CGFloat
    private let scrollable: Bool
    private let onSelectTab: (Key) -> Void
    private let hasTrailingContent: Bool
    private let trailingContent: () -> TrailingContent

    private let rowCoordSpace = "breezeSlidingCategoryTabsRowSpace"

    public init(
        tabs: [BreezeSlidingCategoryTabItem<Key>],
        selectedKey: Key,
        scrollProgress: CGFloat? = nil,
        itemSpacing: CGFloat = 20,
        fontSize: CGFloat = 14.5,
        indicatorWidth: CGFloat = 20,
        scrollable: Bool = false,
        onSelectTab: @escaping (Key) -> Void,
        @ViewBuilder trailingContent: @escaping () -> TrailingContent
    ) {
        self.tabs = tabs
        self.selectedKey = selectedKey
        self.scrollProgress = scrollProgress
        self.itemSpacing = itemSpacing
        self.fontSize = fontSize
        self.indicatorWidth = indicatorWidth
        self.scrollable = scrollable
        self.onSelectTab = onSelectTab
        self.hasTrailingContent = TrailingContent.self != EmptyView.self
        self.trailingContent = trailingContent
    }

    private var effectiveSelectedKey: Key? {
        if tabs.contains(where: { $0.key == selectedKey }) {
            return selectedKey
        }
        return tabs.first?.key
    }

    private var effectiveSelectedIndex: Int {
        guard let key = effectiveSelectedKey,
              let idx = tabs.firstIndex(where: { $0.key == key }) else {
            return 0
        }
        return idx
    }

    private var isMultiColor: Bool {
        Set(tabs.map(\.accentColor)).count > 1
    }

    private var activeAnimation: Animation {
        BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)
    }

    private var resolvedScaledFontSize: CGFloat {
        let ratio = min(max(dynamicTypeScaleProbe / 17.0, 0.92), 1.32)
        return fontSize * ratio
    }

    private var usesContinuousIndicator: Bool {
        guard scrollProgress != nil, tabs.count > 1 else { return false }
        return tabFrames.count >= tabs.count
    }

    public var body: some View {
        if !tabs.isEmpty {
            HStack(alignment: .bottom, spacing: hasTrailingContent ? 10 : 0) {
                if scrollable {
                    scrollableTabStrip
                } else {
                    tabsRow
                }

                if hasTrailingContent {
                    Spacer(minLength: 0)
                    trailingContent()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .animation(scrollProgress == nil ? activeAnimation : nil, value: selectedKey)
        }
    }

    private var scrollableTabStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                tabsRow
                    .padding(.leading, 4)
                    .padding(.trailing, 18)
            }
            .mask {
                // 横滑模式左右边缘软羽化遮罩，平滑消隐被裁切文字
                LinearGradient(
                    gradient: Gradient(stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .white, location: 0.015),
                        .init(color: .white, location: 0.91),
                        .init(color: .clear, location: 1.0)
                    ]),
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
            .padding(.leading, -4)
            .onChange(of: selectedKey) { _, newKey in
                let idx = tabs.firstIndex(where: { $0.key == newKey }) ?? 0
                let preBiasAnchor = BreezeSlidingCategoryTabsMath.centeredPreBiasAnchor(
                    index: idx,
                    totalCount: tabs.count
                )
                withAnimation(activeAnimation) {
                    proxy.scrollTo(newKey, anchor: preBiasAnchor)
                }
            }
        }
    }

    private var tabsRow: some View {
        HStack(alignment: .bottom, spacing: itemSpacing) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, item in
                tabButton(item: item, index: index)
                    .id(item.key)
                    .background {
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: BreezeTabFramePreferenceKey.self,
                                value: [index: geo.frame(in: .named(rowCoordSpace))]
                            )
                        }
                    }
            }
        }
        .coordinateSpace(name: rowCoordSpace)
        .onPreferenceChange(BreezeTabFramePreferenceKey.self) { next in
            tabFrames = next
        }
        .overlay(alignment: .bottomLeading) {
            if usesContinuousIndicator, let rawProgress = scrollProgress {
                let p = BreezeSlidingCategoryTabsMath.clampedProgress(rawProgress, tabCount: tabs.count)
                let centers = (0..<tabs.count).map { tabFrames[$0]?.midX ?? 0 }
                let centerX = BreezeSlidingCategoryTabsMath.interpolatedCenterX(centers: centers, progress: p)
                let dynamicW = BreezeSlidingCategoryTabsMath.fluidIndicatorWidth(baseWidth: indicatorWidth, progress: p)
                let lowIdx = Int(floor(p))
                let highIdx = min(lowIdx + 1, tabs.count - 1)
                let lowColor = tabs[lowIdx].accentColor
                let highColor = tabs[highIdx].accentColor

                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [lowColor, highColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: dynamicW, height: 3)
                    .offset(x: centerX - dynamicW * 0.5)
                    .allowsHitTesting(false)
            }
        }
    }

    private func tabFocusWeight(for index: Int) -> CGFloat {
        if let raw = scrollProgress, tabs.count > 1 {
            let p = BreezeSlidingCategoryTabsMath.clampedProgress(raw, tabCount: tabs.count)
            return max(0, 1 - abs(CGFloat(index) - p))
        }
        return index == effectiveSelectedIndex ? 1 : 0
    }

    private func tabButton(item: BreezeSlidingCategoryTabItem<Key>, index: Int) -> some View {
        let focus = tabFocusWeight(for: index)
        let isSelected = focus >= 0.5
        let scaleAnchor: UnitPoint = {
            if tabs.count <= 1 { return .bottom }
            if index == 0 { return .bottomLeading }
            if index == tabs.count - 1 { return .bottomTrailing }
            return .bottom
        }()

        return Button {
            if item.key != effectiveSelectedKey {
                BreezeHaptics.selection()
            }
            onSelectTab(item.key)
        } label: {
            VStack(alignment: .center, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(item.label)
                        .font(.system(size: resolvedScaledFontSize, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary.opacity(0.78 + 0.22 * Double(focus)))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: true)

                    if let badge = item.badgeText, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: min(scaledBadgeFontSize, 15), weight: .bold).monospacedDigit())
                            .foregroundStyle(isSelected ? item.accentColor : palette.textSecondary.opacity(0.58))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: true)
                    }
                }
                .scaleEffect(reducedMotion ? 1.0 : (1.0 + 0.06 * focus), anchor: scaleAnchor)
                .padding(.top, 4)

                ZStack {
                    Color.clear
                        .frame(width: indicatorWidth, height: 3)

                    if !usesContinuousIndicator && effectiveSelectedKey == item.key {
                        Capsule(style: .continuous)
                            .fill(indicatorFill(for: item, index: index))
                            .frame(width: indicatorWidth, height: 3)
                            .matchedGeometryEffect(
                                id: "breezeSlidingCategoryTabIndicator",
                                in: indicatorNamespace
                            )
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(
            BreezeSoftPressButtonStyle(
                pressScale: 0.92,
                pressOpacity: 0.76,
                reducedMotion: reducedMotion
            )
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func indicatorFill(for item: BreezeSlidingCategoryTabItem<Key>, index: Int) -> LinearGradient {
        guard isMultiColor, tabs.count > 1 else {
            return LinearGradient(
                colors: [item.accentColor, item.accentColor],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        let neighborIndex = index < tabs.count - 1 ? index + 1 : max(index - 1, 0)
        let neighborColor = tabs[neighborIndex].accentColor
        return LinearGradient(
            stops: [
                .init(color: item.accentColor, location: 0.0),
                .init(color: item.accentColor, location: 0.62),
                .init(color: neighborColor, location: 1.0)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

public extension BreezeSlidingCategoryTabs where TrailingContent == EmptyView {
    init(
        tabs: [BreezeSlidingCategoryTabItem<Key>],
        selectedKey: Key,
        scrollProgress: CGFloat? = nil,
        itemSpacing: CGFloat = 20,
        fontSize: CGFloat = 14.5,
        indicatorWidth: CGFloat = 20,
        scrollable: Bool = false,
        onSelectTab: @escaping (Key) -> Void
    ) {
        self.init(
            tabs: tabs,
            selectedKey: selectedKey,
            scrollProgress: scrollProgress,
            itemSpacing: itemSpacing,
            fontSize: fontSize,
            indicatorWidth: indicatorWidth,
            scrollable: scrollable,
            onSelectTab: onSelectTab,
            trailingContent: { EmptyView() }
        )
    }
}

// MARK: - 3. BreezeDiscoverDualStateIcon (1:1 Android BottomNavBar.kt L478–571)

/// Dual-state Discover navigation icon:
/// - `progress = 0`: clean rounded ring + 4-point compass star wireframe.
/// - `progress = 1`: solid blue-cyan gradient planet + tilted acoustic orbit + 45°-rotated white star + cyan star dot.
public struct BreezeDiscoverDualStateIcon: View, Animatable {
    public var progress: Double
    public var isDark: Bool

    public var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    public init(progress: Double, isDark: Bool) {
        self.progress = progress
        self.isDark = isDark
    }

    public var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 1, h > 1 else { return }

            let p = min(max(progress, 0.0), 1.0)
            let minDim = min(w, h)
            let dpScale: CGFloat = (minDim < 20 || minDim > 32) ? (minDim / 26.0) : 1.0

            let center = CGPoint(x: w / 2.0, y: h / 2.0)
            let radius = w * 0.36
            let inactiveColor = isDark ? Color(rgbHex: 0x8A9BB5) : Color(rgbHex: 0x2B405B)
            let activePrimary = Color(rgbHex: 0x2B8CFF)
            let activeSecondary = Color(rgbHex: 0x00C4A7)

            // 1. Tilted acoustic orbit ring
            if p > 0.02 {
                var orbitContext = context
                orbitContext.opacity = p
                orbitContext.translateBy(x: center.x, y: center.y)
                orbitContext.rotate(by: .degrees(-26.0 + 12.0 * p))
                orbitContext.translateBy(x: -center.x, y: -center.y)

                let orbitRect = CGRect(x: w * 0.05, y: h * 0.34, width: w * 0.90, height: h * 0.32)
                let orbitGradient = Gradient(colors: [
                    activeSecondary.opacity(0.85),
                    activePrimary.opacity(0.35),
                    activeSecondary.opacity(0.85)
                ])
                orbitContext.stroke(
                    Path(ellipseIn: orbitRect),
                    with: .linearGradient(
                        orbitGradient,
                        startPoint: CGPoint(x: orbitRect.minX, y: orbitRect.midY),
                        endPoint: CGPoint(x: orbitRect.maxX, y: orbitRect.midY)
                    ),
                    style: StrokeStyle(lineWidth: 2.1 * dpScale, lineCap: .round)
                )
            }

            // 2. Solid blue-cyan gradient planet body
            if p > 0.05 {
                let planetRadius = radius * CGFloat(0.88 + 0.12 * p)
                let planetRect = CGRect(
                    x: center.x - planetRadius,
                    y: center.y - planetRadius,
                    width: planetRadius * 2.0,
                    height: planetRadius * 2.0
                )
                var planetContext = context
                planetContext.opacity = p
                let planetGradient = Gradient(colors: [
                    activePrimary,
                    activeSecondary.opacity(0.92)
                ])
                planetContext.fill(
                    Path(ellipseIn: planetRect),
                    with: .linearGradient(
                        planetGradient,
                        startPoint: CGPoint(x: center.x - radius, y: center.y - radius),
                        endPoint: CGPoint(x: center.x + radius, y: center.y + radius)
                    )
                )
            }

            // 3. Unselected wireframe outer ring
            if p < 0.98 {
                let ringRect = CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2.0,
                    height: radius * 2.0
                )
                context.stroke(
                    Path(ellipseIn: ringRect),
                    with: .color(inactiveColor.opacity(1.0 - p * 0.85)),
                    style: StrokeStyle(lineWidth: 2.2 * dpScale, lineCap: .round)
                )
            }

            // 4. Four-point star core (rotates 45° and morphs to crisp white)
            let baseLen = radius * 0.66
            let baseWaist = radius * 0.16
            var starPath = Path()
            starPath.move(to: CGPoint(x: center.x, y: center.y - baseLen))
            starPath.addQuadCurve(
                to: CGPoint(x: center.x + baseLen, y: center.y),
                control: CGPoint(x: center.x + baseWaist, y: center.y - baseWaist)
            )
            starPath.addQuadCurve(
                to: CGPoint(x: center.x, y: center.y + baseLen),
                control: CGPoint(x: center.x + baseWaist, y: center.y + baseWaist)
            )
            starPath.addQuadCurve(
                to: CGPoint(x: center.x - baseLen, y: center.y),
                control: CGPoint(x: center.x - baseWaist, y: center.y + baseWaist)
            )
            starPath.addQuadCurve(
                to: CGPoint(x: center.x, y: center.y - baseLen),
                control: CGPoint(x: center.x - baseWaist, y: center.y - baseWaist)
            )
            starPath.closeSubpath()

            var starContext = context
            let needleScale = CGFloat(0.93 + 0.10 * p)
            starContext.translateBy(x: center.x, y: center.y)
            starContext.rotate(by: .degrees(45.0 * p))
            starContext.scaleBy(x: needleScale, y: needleScale)
            starContext.translateBy(x: -center.x, y: -center.y)
            let needleColor: Color = p > 0.5 ? .white : inactiveColor
            starContext.fill(starPath, with: .color(needleColor))

            // 5. Top-right cyan star accent dot
            if p > 0.1 {
                let dotRadius = 2.4 * dpScale * CGFloat(p)
                let dotCenter = CGPoint(x: w * 0.83, y: h * 0.20)
                let dotRect = CGRect(
                    x: dotCenter.x - dotRadius,
                    y: dotCenter.y - dotRadius,
                    width: dotRadius * 2.0,
                    height: dotRadius * 2.0
                )
                context.fill(Path(ellipseIn: dotRect), with: .color(activeSecondary.opacity(p)))
            }
        }
        .frame(idealWidth: 26, idealHeight: 26)
        .accessibilityHidden(true)
    }
}

// MARK: - 4. BreezeLibraryDualStateIcon (1:1 Android BottomNavBar.kt L579–681)

/// Dual-state Library navigation icon:
/// - `progress = 0`: plump rounded portrait wireframe.
/// - `progress = 1`: solid blue-cyan gradient portrait wearing over-ear headphones (arch + capsule earcups) + chest white dot.
public struct BreezeLibraryDualStateIcon: View, Animatable {
    public var progress: Double
    public var isDark: Bool

    public var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    public init(progress: Double, isDark: Bool) {
        self.progress = progress
        self.isDark = isDark
    }

    public var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 1, h > 1 else { return }

            let p = min(max(progress, 0.0), 1.0)
            let pCG = CGFloat(p)
            let minDim = min(w, h)
            let dpScale: CGFloat = (minDim < 20 || minDim > 32) ? (minDim / 26.0) : 1.0

            let inactiveColor = isDark ? Color(rgbHex: 0x8A9BB5) : Color(rgbHex: 0x2B405B)
            let activePrimary = Color(rgbHex: 0x2B8CFF)
            let activeSecondary = Color(rgbHex: 0x00C4A7)

            let headCenter = CGPoint(x: w * 0.5, y: h * CGFloat(0.36 + 0.02 * p))
            let headRadius = w * 0.19

            // 1. Selected headphones headband arch + left/right capsule earcups
            if p > 0.05 {
                let arcRadius = w * 0.30
                let rx = arcRadius
                let ry = arcRadius * 0.975
                let arcCenterX = headCenter.x
                let arcCenterY = headCenter.y - arcRadius * 1.02 + ry

                var headbandPath = Path()
                let segments = 32
                for step in 0...segments {
                    let deg = 185.0 + (170.0 * Double(step) / Double(segments))
                    let rad = deg * .pi / 180.0
                    let pt = CGPoint(
                        x: arcCenterX + rx * CGFloat(Foundation.cos(rad)),
                        y: arcCenterY + ry * CGFloat(Foundation.sin(rad))
                    )
                    if step == 0 {
                        headbandPath.move(to: pt)
                    } else {
                        headbandPath.addLine(to: pt)
                    }
                }

                context.stroke(
                    headbandPath,
                    with: .linearGradient(
                        Gradient(colors: [activeSecondary.opacity(p), activePrimary.opacity(p)]),
                        startPoint: CGPoint(x: arcCenterX - rx, y: arcCenterY),
                        endPoint: CGPoint(x: arcCenterX + rx, y: arcCenterY)
                    ),
                    style: StrokeStyle(lineWidth: 2.3 * dpScale * pCG, lineCap: .round, lineJoin: .round)
                )

                let cupW = 4.2 * dpScale * pCG
                let cupH = 7.6 * dpScale * pCG
                let leftCupRect = CGRect(
                    x: headCenter.x - arcRadius - cupW * 0.45,
                    y: headCenter.y - cupH * 0.45,
                    width: cupW,
                    height: cupH
                )
                context.fill(
                    Path(roundedRect: leftCupRect, cornerRadius: cupW / 2.0),
                    with: .color(activeSecondary.opacity(p))
                )

                let rightCupRect = CGRect(
                    x: headCenter.x + arcRadius - cupW * 0.55,
                    y: headCenter.y - cupH * 0.45,
                    width: cupW,
                    height: cupH
                )
                context.fill(
                    Path(roundedRect: rightCupRect, cornerRadius: cupW / 2.0),
                    with: .color(activePrimary.opacity(p))
                )
            }

            // 2. Head circle: wireframe -> solid blue-cyan gradient
            let headRect = CGRect(
                x: headCenter.x - headRadius,
                y: headCenter.y - headRadius,
                width: headRadius * 2.0,
                height: headRadius * 2.0
            )
            let headPath = Path(ellipseIn: headRect)
            if p > 0.05 {
                context.fill(
                    headPath,
                    with: .linearGradient(
                        Gradient(colors: [activePrimary.opacity(p), activeSecondary.opacity(p)]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: w, y: h)
                    )
                )
            }
            if p < 0.98 {
                context.stroke(
                    headPath,
                    with: .color(inactiveColor.opacity(1.0 - p * 0.85)),
                    style: StrokeStyle(lineWidth: 2.2 * dpScale, lineCap: .round)
                )
            }

            // 3. Plump shoulder capsule + glowing center white dot
            let bodyTop = h * 0.62
            let bodyWidth = w * 0.66
            let bodyHeight = h * 0.27
            let bodyLeft = (w - bodyWidth) / 2.0
            let bodyRect = CGRect(x: bodyLeft, y: bodyTop, width: bodyWidth, height: bodyHeight)
            let bodyPath = Path(roundedRect: bodyRect, cornerRadius: bodyHeight / 2.0)

            if p > 0.05 {
                context.fill(
                    bodyPath,
                    with: .linearGradient(
                        Gradient(colors: [activePrimary.opacity(p), activeSecondary.opacity(0.92 * p)]),
                        startPoint: CGPoint(x: bodyLeft, y: bodyTop),
                        endPoint: CGPoint(x: bodyLeft + bodyWidth, y: bodyTop)
                    )
                )

                let dotRadius = 2.2 * dpScale * pCG
                let dotCenter = CGPoint(x: w * 0.5, y: bodyTop + bodyHeight * 0.52)
                let dotRect = CGRect(
                    x: dotCenter.x - dotRadius,
                    y: dotCenter.y - dotRadius,
                    width: dotRadius * 2.0,
                    height: dotRadius * 2.0
                )
                context.fill(
                    Path(ellipseIn: dotRect),
                    with: .color(Color.white.opacity(0.92 * p))
                )
            }

            if p < 0.98 {
                context.stroke(
                    bodyPath,
                    with: .color(inactiveColor.opacity(1.0 - p * 0.85)),
                    style: StrokeStyle(lineWidth: 2.2 * dpScale, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .frame(idealWidth: 26, idealHeight: 26)
        .accessibilityHidden(true)
    }
}

// MARK: - 5. BreezeMiniQueueNoteIcon (1:1 Android MiniPlayerBar.kt L472–483)

/// Three staggered rounded queue lines + bottom-right cyan eighth-note accent.
public struct BreezeMiniQueueNoteIcon: View {
    private let isDark: Bool
    private let primaryColor: Color
    private let cyanColor: Color

    public init(
        isDark: Bool,
        primaryColor: Color = Color(rgbHex: 0x2B8CFF),
        cyanColor: Color = Color(rgbHex: 0x00C4A7)
    ) {
        self.isDark = isDark
        self.primaryColor = primaryColor
        self.cyanColor = cyanColor
    }

    public var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 1, h > 1 else { return }

            let minDim = min(w, h)
            let dpScale: CGFloat = (minDim < 14 || minDim > 22) ? (minDim / 18.0) : 1.0
            let strokeWidth = 2.1 * dpScale
            let iconTint = isDark ? Color.white.opacity(0.90) : primaryColor
            let lineStyle = StrokeStyle(lineWidth: strokeWidth, lineCap: .round)

            var barsPath = Path()
            barsPath.move(to: CGPoint(x: w * 0.16, y: h * 0.26))
            barsPath.addLine(to: CGPoint(x: w * 0.80, y: h * 0.26))
            barsPath.move(to: CGPoint(x: w * 0.16, y: h * 0.50))
            barsPath.addLine(to: CGPoint(x: w * 0.62, y: h * 0.50))
            barsPath.move(to: CGPoint(x: w * 0.16, y: h * 0.74))
            barsPath.addLine(to: CGPoint(x: w * 0.48, y: h * 0.74))
            context.stroke(barsPath, with: .color(iconTint), style: lineStyle)

            let noteRadius = 2.6 * dpScale
            let noteCenter = CGPoint(x: w * 0.72, y: h * 0.74)
            let noteRect = CGRect(
                x: noteCenter.x - noteRadius,
                y: noteCenter.y - noteRadius,
                width: noteRadius * 2.0,
                height: noteRadius * 2.0
            )
            context.fill(Path(ellipseIn: noteRect), with: .color(cyanColor))

            var stemPath = Path()
            stemPath.move(to: CGPoint(x: w * 0.80, y: h * 0.74))
            stemPath.addLine(to: CGPoint(x: w * 0.80, y: h * 0.40))
            context.stroke(
                stemPath,
                with: .color(cyanColor),
                style: StrokeStyle(lineWidth: strokeWidth * 0.9, lineCap: .round)
            )
        }
        .frame(idealWidth: 18, idealHeight: 18)
        .accessibilityHidden(true)
    }
}

// MARK: - 6. BreezePlayPauseMorphIcon (1:1 Android NowPlayingPlumpIcons.kt L49–190)

/// Continuous geometric Play <-> Pause morph icon:
/// - `progress = 0`: plump rounded play triangle.
/// - `progress = 1`: twin pill-rounded pause bars.
/// - Smoothly interpolates left/right split quads across `0 < progress < 1`.
public struct BreezePlayPauseMorphIcon: View, Animatable {
    public var progress: Double
    public var color: Color

    public var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    public init(progress: Double, color: Color = .white) {
        self.progress = progress
        self.color = color
    }

    public var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2 else { return }

            let p = min(max(progress, 0.0), 1.0)
            let pCG = CGFloat(p)

            if p <= 0.02 {
                let triPath = Self.makePlumpPlayTrianglePath(
                    centerX: w * 0.54,
                    centerY: h * 0.50,
                    size: min(w, h) * 0.84
                )
                context.fill(triPath, with: .color(color))
                return
            }

            if p >= 0.98 {
                let barW = w * 0.24
                let barH = h * 0.72
                let topY = (h - barH) / 2.0
                let leftX = w * 0.18
                let rightX = w - leftX - barW
                let radius = barW / 2.0

                context.fill(
                    Path(roundedRect: CGRect(x: leftX, y: topY, width: barW, height: barH), cornerRadius: radius),
                    with: .color(color)
                )
                context.fill(
                    Path(roundedRect: CGRect(x: rightX, y: topY, width: barW, height: barH), cornerRadius: radius),
                    with: .color(color)
                )
                return
            }

            @inline(__always)
            func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
                a + (b - a) * t
            }

            // Left morph quad: triangle left trapezoid -> left pause bar
            let lTopLeft = CGPoint(x: lerp(w * 0.19, w * 0.18, pCG), y: lerp(h * 0.14, h * 0.14, pCG))
            let lTopRight = CGPoint(x: lerp(w * 0.53, w * 0.42, pCG), y: lerp(h * 0.32, h * 0.14, pCG))
            let lBotRight = CGPoint(x: lerp(w * 0.53, w * 0.42, pCG), y: lerp(h * 0.68, h * 0.86, pCG))
            let lBotLeft = CGPoint(x: lerp(w * 0.19, w * 0.18, pCG), y: lerp(h * 0.86, h * 0.86, pCG))

            // Right morph quad: triangle right tip -> right pause bar
            let gapProgress = CGFloat(min(max((p - 0.10) / 0.90, 0.0), 1.0))
            let rTopLeft = CGPoint(x: lerp(w * 0.51, w * 0.58, gapProgress), y: lerp(h * 0.31, h * 0.14, pCG))
            let rTopRight = CGPoint(x: lerp(w * 0.87, w * 0.82, pCG), y: lerp(h * 0.50, h * 0.14, pCG))
            let rBotRight = CGPoint(x: lerp(w * 0.87, w * 0.82, pCG), y: lerp(h * 0.50, h * 0.86, pCG))
            let rBotLeft = CGPoint(x: lerp(w * 0.51, w * 0.58, gapProgress), y: lerp(h * 0.69, h * 0.86, pCG))

            var leftMorphPath = Path()
            leftMorphPath.move(to: lTopLeft)
            leftMorphPath.addLine(to: lTopRight)
            leftMorphPath.addLine(to: lBotRight)
            leftMorphPath.addLine(to: lBotLeft)
            leftMorphPath.closeSubpath()

            var rightMorphPath = Path()
            rightMorphPath.move(to: rTopLeft)
            rightMorphPath.addLine(to: rTopRight)
            rightMorphPath.addLine(to: rBotRight)
            rightMorphPath.addLine(to: rBotLeft)
            rightMorphPath.closeSubpath()

            let joinStroke = StrokeStyle(
                lineWidth: min(w, h) * 0.11,
                lineCap: .round,
                lineJoin: .round
            )

            context.fill(leftMorphPath, with: .color(color))
            context.stroke(leftMorphPath, with: .color(color), style: joinStroke)
            context.fill(rightMorphPath, with: .color(color))
            context.stroke(rightMorphPath, with: .color(color), style: joinStroke)
        }
        .frame(idealWidth: 20, idealHeight: 20)
        .accessibilityHidden(true)
    }

    private static func makePlumpPlayTrianglePath(
        centerX: CGFloat,
        centerY: CGFloat,
        size: CGFloat
    ) -> Path {
        let halfH = size * 0.50
        let leftX = centerX - size * 0.42
        let rightX = centerX + size * 0.48
        let topY = centerY - halfH
        let bottomY = centerY + halfH
        let corner = size * 0.19

        let p1 = CGPoint(x: leftX, y: topY)
        let p2 = CGPoint(x: rightX, y: centerY)
        let p3 = CGPoint(x: leftX, y: bottomY)

        func moveAlong(from: CGPoint, to: CGPoint, dist: CGFloat) -> CGPoint {
            let dx = Double(to.x - from.x)
            let dy = Double(to.y - from.y)
            let len = max(Foundation.sqrt(dx * dx + dy * dy), 0.001)
            let ratio = CGFloat(min(max(Double(dist) / len, 0.0), 0.45))
            return CGPoint(
                x: from.x + (to.x - from.x) * ratio,
                y: from.y + (to.y - from.y) * ratio
            )
        }

        let p1a = moveAlong(from: p1, to: p3, dist: corner)
        let p1b = moveAlong(from: p1, to: p2, dist: corner)
        let p2a = moveAlong(from: p2, to: p1, dist: corner)
        let p2b = moveAlong(from: p2, to: p3, dist: corner)
        let p3a = moveAlong(from: p3, to: p2, dist: corner)
        let p3b = moveAlong(from: p3, to: p1, dist: corner)

        var path = Path()
        path.move(to: p1b)
        path.addLine(to: p2a)
        path.addQuadCurve(to: p2b, control: p2)
        path.addLine(to: p3a)
        path.addQuadCurve(to: p3b, control: p3)
        path.addLine(to: p1a)
        path.addQuadCurve(to: p1b, control: p1)
        path.closeSubpath()
        return path
    }
}

// MARK: - 7. BreezeMicroQualityBadge (1:1 Android SongItemRow.kt BadgeTag)

/// Ultra-compact borderless audio quality / privilege badge (e.g. `SQ`, `HR`, `VIP`).
/// Strictly zero stroke border: tinted rounded square (`cornerRadius: 4.5`) + `9pt` heavy uppercase label.
public struct BreezeMicroQualityBadge: View {
    private let text: String
    private let color: Color
    private let isDark: Bool

    public init(text: String, color: Color, isDark: Bool) {
        self.text = text
        self.color = color
        self.isDark = isDark
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .heavy).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(color.opacity(isDark ? 0.17 : 0.13))
            )
    }
}

// MARK: - 8. BreezeFluidRefreshIcon (1:1 Android ConceptFluidRefreshIcon)

/// Symmetrical dual-arc fluid refresh icon:
/// - Incrementing `spinTrigger` triggers a smooth 650ms 360° turn.
/// - While `isRefreshing == true`, smoothly turns on a 650ms cadence.
/// - Strictly 0 FPS idle overhead when stopped.
public struct BreezeFluidRefreshIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    private let tint: Color
    private let isRefreshing: Bool
    private let spinTrigger: Int
    private let size: CGFloat

    @State private var spinTurns: Int = 0
    @State private var lastSpinTimestamp: TimeInterval = 0

    public init(
        tint: Color,
        isRefreshing: Bool,
        spinTrigger: Int,
        size: CGFloat = 17
    ) {
        self.tint = tint
        self.isRefreshing = isRefreshing
        self.spinTrigger = spinTrigger
        self.size = size
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            guard w > 1, h > 1 else { return }

            let minDim = min(w, h)
            let strokeW = min(max(minDim * 0.115, 1.3), minDim * 0.25)
            let pad = strokeW * 1.35
            let arcW = max(w - pad * 2.0, 0)
            let arcH = max(h - pad * 2.0, 0)
            guard arcW > 0.5, arcH > 0.5 else { return }

            let rx = arcW / 2.0
            let ry = arcH / 2.0
            let radius = min(rx, ry)
            let center = CGPoint(x: w / 2.0, y: h / 2.0)

            let arcStyle = StrokeStyle(lineWidth: strokeW, lineCap: .round)
            let arrowStyle = StrokeStyle(lineWidth: strokeW * 0.95, lineCap: .round, lineJoin: .round)

            func makeArcPath(startDeg: Double, sweepDeg: Double) -> Path {
                var path = Path()
                let steps = 24
                for i in 0...steps {
                    let deg = startDeg + sweepDeg * Double(i) / Double(steps)
                    let rad = deg * .pi / 180.0
                    let pt = CGPoint(
                        x: center.x + rx * CGFloat(Foundation.cos(rad)),
                        y: center.y + ry * CGFloat(Foundation.sin(rad))
                    )
                    if i == 0 {
                        path.move(to: pt)
                    } else {
                        path.addLine(to: pt)
                    }
                }
                return path
            }

            context.stroke(makeArcPath(startDeg: 22.0, sweepDeg: 136.0), with: .color(tint), style: arcStyle)
            context.stroke(makeArcPath(startDeg: 202.0, sweepDeg: 136.0), with: .color(tint), style: arcStyle)

            let arrowLen = strokeW * 1.55
            var arrowPath = Path()
            for endAngleDeg in [158.0, 338.0] {
                let rad = endAngleDeg * .pi / 180.0
                let tip = CGPoint(
                    x: center.x + radius * CGFloat(Foundation.cos(rad)),
                    y: center.y + radius * CGFloat(Foundation.sin(rad))
                )
                let wing1Rad = (endAngleDeg - 142.0) * .pi / 180.0
                let wing2Rad = (endAngleDeg - 42.0) * .pi / 180.0
                arrowPath.move(to: CGPoint(
                    x: tip.x + arrowLen * CGFloat(Foundation.cos(wing1Rad)),
                    y: tip.y + arrowLen * CGFloat(Foundation.sin(wing1Rad))
                ))
                arrowPath.addLine(to: tip)
                arrowPath.addLine(to: CGPoint(
                    x: tip.x + arrowLen * CGFloat(Foundation.cos(wing2Rad)),
                    y: tip.y + arrowLen * CGFloat(Foundation.sin(wing2Rad))
                ))
            }
            context.stroke(arrowPath, with: .color(tint), style: arrowStyle)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(Double(spinTurns) * 360.0))
        .animation(
            reducedMotion ? nil : .timingCurve(0.4, 0.0, 0.2, 1.0, duration: 0.65),
            value: spinTurns
        )
        .onChange(of: spinTrigger) { _, newValue in
            guard newValue > 0, !reducedMotion else { return }
            spinTurns += 1
            lastSpinTimestamp = Date().timeIntervalSinceReferenceDate
        }
        .task(id: isRefreshing) {
            guard isRefreshing, !reducedMotion else { return }
            if Date().timeIntervalSinceReferenceDate - lastSpinTimestamp < 0.25 {
                do {
                    try await Task.sleep(nanoseconds: 650_000_000)
                } catch {
                    return
                }
            }
            while !Task.isCancelled {
                spinTurns += 1
                lastSpinTimestamp = Date().timeIntervalSinceReferenceDate
                do {
                    try await Task.sleep(nanoseconds: 650_000_000)
                } catch {
                    break
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 9. BreezeAnchoredPopup & BreezePopupMenuItemRow (1:1 Android ConceptAnchoredPopup)

/// Borderless anchored popover card with dual-layer air-soft shadow, micro-bounce spring bloom (`0.86 -> 1.0`),
/// and interruptible outside-tap dismissal.
public struct BreezeAnchoredPopup<PopupContent: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    @Binding private var isPresented: Bool
    private let width: CGFloat
    private let cornerRadius: CGFloat
    private let anchor: UnitPoint
    private let alignmentOverride: Alignment?
    private let contentInsets: EdgeInsets
    private let content: (_ dismiss: @escaping () -> Void) -> PopupContent

    @State private var isMounted: Bool = false
    @State private var isRevealed: Bool = false
    @State private var unmountTask: Task<Void, Never>?

    public init(
        isPresented: Binding<Bool>,
        width: CGFloat = 200,
        cornerRadius: CGFloat = 18,
        anchor: UnitPoint = .topTrailing,
        @ViewBuilder content: @escaping (_ dismiss: @escaping () -> Void) -> PopupContent
    ) {
        self._isPresented = isPresented
        self.width = width
        self.cornerRadius = cornerRadius
        self.anchor = anchor
        self.alignmentOverride = nil
        self.contentInsets = EdgeInsets()
        self.content = content
    }

    fileprivate init(
        isPresented: Binding<Bool>,
        width: CGFloat,
        cornerRadius: CGFloat,
        anchor: UnitPoint,
        alignmentOverride: Alignment?,
        contentInsets: EdgeInsets,
        @ViewBuilder content: @escaping (_ dismiss: @escaping () -> Void) -> PopupContent
    ) {
        self._isPresented = isPresented
        self.width = width
        self.cornerRadius = cornerRadius
        self.anchor = anchor
        self.alignmentOverride = alignmentOverride
        self.contentInsets = contentInsets
        self.content = content
    }

    private var effectiveAlignment: Alignment {
        if let alignmentOverride {
            return alignmentOverride
        }
        if anchor == .topLeading { return .topLeading }
        if anchor == .top { return .top }
        if anchor == .topTrailing { return .topTrailing }
        if anchor == .leading { return .leading }
        if anchor == .center { return .center }
        if anchor == .trailing { return .trailing }
        if anchor == .bottomLeading { return .bottomLeading }
        if anchor == .bottom { return .bottom }
        if anchor == .bottomTrailing { return .bottomTrailing }

        if anchor.x < 0.33 {
            return anchor.y > 0.66 ? .bottomLeading : .topLeading
        } else if anchor.x > 0.66 {
            return anchor.y > 0.66 ? .bottomTrailing : .topTrailing
        } else {
            return anchor.y > 0.66 ? .bottom : .top
        }
    }

    private var surfaceFillColor: Color {
        isDark ? Color(rgbHex: 0x162033) : palette.cardSurface
    }

    public var body: some View {
        GeometryReader { viewport in
            let safeW = max(viewport.size.width, 200)
            let safeH = max(viewport.size.height, 200)
            let clampedWidth = min(width, max(168, safeW - 24))
            let clampedInsets = resolvedClampedInsets(
                viewportSize: CGSize(width: safeW, height: safeH),
                cardWidth: clampedWidth
            )

            ZStack(alignment: effectiveAlignment) {
                // Permanent 0x0 render node guarantees `.onChange(of: isPresented)` always fires even when closed.
                Color.clear
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)

                if isMounted {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .allowsHitTesting(isPresented)
                        .onTapGesture {
                            dismissPopup()
                        }

                    popupCard(resolvedWidth: clampedWidth)
                        .padding(clampedInsets)
                        .allowsHitTesting(isPresented)
                }
            }
            .frame(width: viewport.size.width, height: viewport.size.height)
        }
        .onAppear {
            if isPresented {
                handlePresentedChanged(true)
            }
        }
        .onChange(of: isPresented) { _, newValue in
            handlePresentedChanged(newValue)
        }
        .onDisappear {
            unmountTask?.cancel()
            unmountTask = nil
        }
    }

    private func resolvedClampedInsets(viewportSize: CGSize, cardWidth: CGFloat) -> EdgeInsets {
        let minMargin: CGFloat = 12
        let maxLeading = max(minMargin, viewportSize.width - cardWidth - minMargin)
        let maxTrailing = max(minMargin, viewportSize.width - cardWidth - minMargin)
        let maxTop = max(minMargin, viewportSize.height - 220)
        let maxBottom = max(minMargin, viewportSize.height - 220)

        let leading = contentInsets.leading > 0 ? min(max(contentInsets.leading, minMargin), maxLeading) : contentInsets.leading
        let trailing = contentInsets.trailing > 0 ? min(max(contentInsets.trailing, minMargin), maxTrailing) : contentInsets.trailing
        let top = contentInsets.top > 0 ? min(max(contentInsets.top, minMargin), maxTop) : contentInsets.top
        let bottom = contentInsets.bottom > 0 ? min(max(contentInsets.bottom, minMargin), maxBottom) : contentInsets.bottom
        return EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing)
    }

    private func popupCard(resolvedWidth: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let shadowProgress: Double = isRevealed ? 1.0 : 0.0

        return BreezeFrostedSurface(
            variant: .floatingCapsule,
            shape: shape,
            isInteractive: false
        ) {
            content {
                dismissPopup()
            }
            .padding(8)
            .frame(width: resolvedWidth)
            .background(surfaceFillColor.opacity(isDark ? 0.56 : 0.64))
        }
        .frame(width: resolvedWidth)
        .contentShape(shape)
        .onTapGesture {
            // Consume taps on non-interactive card padding so they do not dismiss through to backdrop.
        }
        .shadow(
            color: (isDark ? Color.black.opacity(0.36) : Color(rgbHex: 0x0F172A, alpha: 0.11))
                .opacity(shadowProgress),
            radius: isDark ? 20 : 18,
            x: 0,
            y: isDark ? 8 : 7
        )
        .scaleEffect(isRevealed || reducedMotion ? 1.0 : 0.86, anchor: anchor)
        .offset(y: isRevealed || reducedMotion ? 0 : (anchor.y > 0.66 ? 10 : -10))
        .opacity(isRevealed ? 1.0 : 0.0)
        .onAppear {
            guard isPresented else { return }
            withAnimation(BreezeMotion.resolved(BreezeMotion.anchoredPopupEnter, reducedMotion: reducedMotion)) {
                isRevealed = true
            }
        }
    }

    private func dismissPopup() {
        if isPresented {
            isPresented = false
        } else {
            handlePresentedChanged(false)
        }
    }

    private func handlePresentedChanged(_ presented: Bool) {
        unmountTask?.cancel()
        unmountTask = nil

        if presented {
            if isMounted {
                withAnimation(BreezeMotion.resolved(BreezeMotion.anchoredPopupEnter, reducedMotion: reducedMotion)) {
                    isRevealed = true
                }
            } else {
                isRevealed = false
                isMounted = true
            }
        } else if isMounted {
            withAnimation(BreezeMotion.resolved(BreezeMotion.anchoredPopupExit, reducedMotion: reducedMotion)) {
                isRevealed = false
            }
            let delayNs: UInt64 = reducedMotion ? 120_000_000 : 260_000_000
            unmountTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, !isPresented else { return }
                isMounted = false
            }
        }
    }
}

public extension View {
    /// Presents a borderless `BreezeAnchoredPopup` on a full-bleed transparent overlay above this view
    /// so ancestor `.clipShape` or `ScrollView` clipping never crops the popup or its soft shadow.
    func breezeAnchoredPopupOverlay<PopupContent: View>(
        isPresented: Binding<Bool>,
        width: CGFloat = 200,
        cornerRadius: CGFloat = 18,
        anchor: UnitPoint = .topTrailing,
        alignment: Alignment? = nil,
        edgeInsets: EdgeInsets = EdgeInsets(top: 56, leading: 16, bottom: 16, trailing: 16),
        @ViewBuilder content: @escaping (_ dismiss: @escaping () -> Void) -> PopupContent
    ) -> some View {
        overlay {
            BreezeAnchoredPopup(
                isPresented: isPresented,
                width: width,
                cornerRadius: cornerRadius,
                anchor: anchor,
                alignmentOverride: alignment,
                contentInsets: edgeInsets,
                content: content
            )
        }
    }
}

/// Borderless anchored popup menu row supporting optional icon, status dot, subtitle, and selected highlight.
public struct BreezePopupMenuItemRow: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    private let title: String
    private let subtitle: String?
    private let systemImage: String?
    private let dotColor: Color?
    private let accentColor: Color?
    private let isSelected: Bool
    private let action: () -> Void

    public init(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        dotColor: Color? = nil,
        accentColor: Color? = nil,
        isSelected: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.dotColor = dotColor
        self.accentColor = accentColor
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        let activeTint = accentColor ?? dotColor ?? palette.brandPrimary
        let rowShape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                        .shadow(color: isSelected ? dotColor.opacity(0.45) : .clear, radius: 4, x: 0, y: 0)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(isSelected ? activeTint : (accentColor ?? palette.textPrimary))
                        .frame(width: 20, height: 20)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: isSelected ? .bold : .semibold))
                        .foregroundStyle(isSelected ? activeTint : palette.textPrimary)
                        .lineLimit(1)

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 4)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(activeTint)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if isSelected {
                    rowShape.fill(activeTint.opacity(isDark ? 0.16 : 0.10))
                }
            }
            .contentShape(rowShape)
        }
        .buttonStyle(
            BreezeSoftPressButtonStyle(
                pressScale: 0.97,
                pressOpacity: 0.85,
                reducedMotion: reducedMotion
            )
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 10. BreezeAdaptiveBottomSheetOverlay (1:1 Android ConceptAdaptiveBottomSheetContainer)

/// Adaptive overlay sheet aligned with Android `ConceptAdaptiveBottomSheetContainer`:
/// - Phone portrait / compact Split View: edge-docked bottom drawer (`28pt` top corner radius, critically-damped
///   `BreezeMotion.spatialSheetEnter`, zero overshoot, drag-handle swipe-to-dismiss, content-hugging height).
/// - iPad / wide landscape: centered floating card (`maxWidth: 460`, `26pt` corner radius, zero border stroke).
public struct BreezeAdaptiveBottomSheetOverlay<SheetContent: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeAdaptiveLayout) private var adaptiveLayout
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    @Binding private var isPresented: Bool
    private let maxCardWidth: CGFloat
    private let wrapContentHeight: Bool
    private let showDragHandle: Bool
    private let dismissable: Bool
    private let content: (_ dismiss: @escaping () -> Void) -> SheetContent

    @State private var isMounted: Bool = false
    @State private var isRevealed: Bool = false
    @State private var dragOffsetY: CGFloat = 0
    @State private var unmountTask: Task<Void, Never>?

    public init(
        isPresented: Binding<Bool>,
        maxCardWidth: CGFloat = 460,
        wrapContentHeight: Bool = true,
        showDragHandle: Bool = true,
        dismissable: Bool = true,
        @ViewBuilder content: @escaping (_ dismiss: @escaping () -> Void) -> SheetContent
    ) {
        self._isPresented = isPresented
        self.maxCardWidth = maxCardWidth
        self.wrapContentHeight = wrapContentHeight
        self.showDragHandle = showDragHandle
        self.dismissable = dismissable
        self.content = content
    }

    private var isCardMode: Bool {
        (adaptiveLayout.isLargeScreenDevice && adaptiveLayout.widthSizeClass != .compact)
            || (adaptiveLayout.isLandscape && adaptiveLayout.windowSize.width >= 560)
    }

    private var enterAnimation: Animation {
        BreezeMotion.resolved(
            isCardMode ? BreezeMotion.floatingPopupEnter : BreezeMotion.spatialSheetEnter,
            reducedMotion: reducedMotion
        )
    }

    private var exitAnimation: Animation {
        BreezeMotion.resolved(
            isCardMode ? BreezeMotion.floatingPopupExit : BreezeMotion.spatialSheetExit,
            reducedMotion: reducedMotion
        )
    }

    public var body: some View {
        ZStack {
            // Permanent 0x0 render node guarantees `.onChange(of: isPresented)` always fires even when closed.
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

            if isMounted {
                GeometryReader { proxy in
                    let slideDistance = max(proxy.size.height * 0.65, 420)
                    let dragFade = isCardMode ? 1.0 : max(0.0, 1.0 - Double(dragOffsetY / max(slideDistance * 0.85, 1)))
                    let scrimOpacity = (isCardMode ? 0.56 : 0.50) * (isRevealed ? dragFade : 0.0)

                    ZStack(alignment: isCardMode ? .center : .bottom) {
                        Color.black
                            .opacity(scrimOpacity)
                            .ignoresSafeArea()
                            .allowsHitTesting(isPresented)
                            .onTapGesture {
                                if dismissable {
                                    dismissSheet()
                                }
                            }

                        if isCardMode {
                            centeredCardPanel(proxy: proxy)
                        } else {
                            bottomDrawerPanel(proxy: proxy, slideDistance: slideDistance)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
        }
        .onAppear {
            if isPresented {
                handlePresentedChanged(true)
            }
        }
        .onChange(of: isPresented) { _, newValue in
            handlePresentedChanged(newValue)
        }
        .onDisappear {
            unmountTask?.cancel()
            unmountTask = nil
        }
    }

    private func centeredCardPanel(proxy: GeometryProxy) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let maxHeight = min(proxy.size.height * 0.86, 660)

        return VStack(spacing: 0) {
            content {
                dismissSheet()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(
            maxWidth: min(maxCardWidth, max(proxy.size.width - 40, 280)),
            minHeight: wrapContentHeight ? nil : min(320, maxHeight),
            maxHeight: maxHeight
        )
        .background(palette.sheetSurface, in: shape)
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture {
            // Consume interior background taps.
        }
        .shadow(
            color: Color.black.opacity(isDark ? 0.44 : 0.16),
            radius: 24,
            x: 0,
            y: 12
        )
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .scaleEffect(isRevealed || reducedMotion ? 1.0 : 0.92)
        .opacity(isRevealed ? 1.0 : 0.0)
        .allowsHitTesting(isPresented)
        .onAppear {
            guard isPresented else { return }
            withAnimation(enterAnimation) {
                isRevealed = true
            }
        }
    }

    private func bottomDrawerPanel(proxy: GeometryProxy, slideDistance: CGFloat) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 28,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 28,
            style: .continuous
        )
        let maxHeight = min(proxy.size.height * 0.85, 640)

        return VStack(spacing: 0) {
            if showDragHandle {
                dragHandleHeader
            }

            content {
                dismissSheet()
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, showDragHandle ? 0 : 14)
        .padding(.bottom, max(proxy.safeAreaInsets.bottom, 12))
        .frame(
            maxWidth: min(maxCardWidth, proxy.size.width),
            minHeight: wrapContentHeight ? nil : min(320, maxHeight),
            maxHeight: maxHeight
        )
        .background {
            shape
                .fill(palette.sheetSurface)
                .ignoresSafeArea(edges: .bottom)
        }
        .contentShape(shape)
        .onTapGesture {
            // Consume interior background taps.
        }
        .shadow(
            color: Color.black.opacity(isDark ? 0.42 : 0.14),
            radius: 24,
            x: 0,
            y: -4
        )
        .offset(y: isRevealed ? dragOffsetY : (reducedMotion ? 0 : slideDistance))
        .opacity(reducedMotion ? (isRevealed ? 1.0 : 0.0) : 1.0)
        .allowsHitTesting(isPresented)
        .onAppear {
            guard isPresented else { return }
            withAnimation(enterAnimation) {
                isRevealed = true
            }
        }
    }

    private var dragHandleHeader: some View {
        HStack {
            Spacer()
            Capsule(style: .continuous)
                .fill(palette.textSecondary.opacity(0.28))
                .frame(width: 40, height: 4)
            Spacer()
        }
        .padding(.top, 10)
        .padding(.bottom, 10)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { value in
                    guard dismissable, isPresented else { return }
                    let dy = value.translation.height
                    dragOffsetY = dy > 0 ? dy * 0.94 : 0
                }
                .onEnded { value in
                    guard isPresented else { return }
                    let predictedY = value.predictedEndTranslation.height
                    if dismissable && (dragOffsetY > 96 || (dragOffsetY > 30 && predictedY > 260)) {
                        dismissSheet()
                    } else {
                        withAnimation(BreezeMotion.resolved(BreezeMotion.gentleBounce, reducedMotion: reducedMotion)) {
                            dragOffsetY = 0
                        }
                    }
                }
        )
    }

    private func dismissSheet() {
        if isPresented {
            isPresented = false
        } else {
            handlePresentedChanged(false)
        }
    }

    private func handlePresentedChanged(_ presented: Bool) {
        unmountTask?.cancel()
        unmountTask = nil

        if presented {
            dragOffsetY = 0
            if isMounted {
                withAnimation(enterAnimation) {
                    isRevealed = true
                }
            } else {
                isRevealed = false
                isMounted = true
            }
        } else if isMounted {
            withAnimation(exitAnimation) {
                isRevealed = false
            }
            let delayNs: UInt64 = reducedMotion ? 130_000_000 : 360_000_000
            unmountTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, !isPresented else { return }
                isMounted = false
                dragOffsetY = 0
            }
        }
    }
}

public extension View {
    /// Presents a `BreezeAdaptiveBottomSheetOverlay` cleanly above this view.
    func breezeAdaptiveBottomSheetOverlay<SheetContent: View>(
        isPresented: Binding<Bool>,
        maxCardWidth: CGFloat = 460,
        wrapContentHeight: Bool = true,
        showDragHandle: Bool = true,
        dismissable: Bool = true,
        @ViewBuilder content: @escaping (_ dismiss: @escaping () -> Void) -> SheetContent
    ) -> some View {
        overlay {
            BreezeAdaptiveBottomSheetOverlay(
                isPresented: isPresented,
                maxCardWidth: maxCardWidth,
                wrapContentHeight: wrapContentHeight,
                showDragHandle: showDragHandle,
                dismissable: dismissable,
                content: content
            )
        }
    }
}

// MARK: - 11. BreezeFloatingScrollToTopButton (1:1 Android FloatingScrollToTopButton)

/// Borderless `42pt` frosted circular scroll-to-top button with critically-damped entrance/exit and upward arrow.
public struct BreezeFloatingScrollToTopButton: View {
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    private let isVisible: Bool
    private let accentColor: Color
    private let action: () -> Void

    public init(
        isVisible: Bool,
        accentColor: Color,
        action: @escaping () -> Void
    ) {
        self.isVisible = isVisible
        self.accentColor = accentColor
        self.action = action
    }

    public var body: some View {
        ZStack {
            if isVisible {
                Button {
                    BreezeHaptics.selection()
                    action()
                } label: {
                    BreezeFrostedSurface(
                        circleVariant: .floatingCapsule,
                        isInteractive: true
                    ) {
                        Image(systemName: "arrow.up.to.line")
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                }
                .buttonStyle(
                    BreezeSoftPressButtonStyle(
                        pressScale: 0.90,
                        pressOpacity: 0.86,
                        reducedMotion: reducedMotion
                    )
                )
                .accessibilityLabel(breezeText("返回顶部", "Back to top", isEnglish: isEnglish))
                .transition(
                    reducedMotion
                        ? .opacity
                        : .scale(scale: 0.84).combined(with: .opacity).combined(with: .offset(y: 16))
                )
            }
        }
        .allowsHitTesting(isVisible)
        .animation(
            BreezeMotion.resolved(
                isVisible ? BreezeMotion.floatingPopupEnter : BreezeMotion.floatingPopupExit,
                reducedMotion: reducedMotion
            ),
            value: isVisible
        )
    }
}

// MARK: - 12. BreezeCompactToggleStyle (iOS-Proportioned Tactile Capsule Switch 48×28pt)

/// Native-feeling borderless capsule toggle switch (`48×28pt`, `44pt` vertical hit area):
/// - Supports both tap and horizontal swipe scrubbing, thumb elongation on press, selection haptics,
///   and iOS 17+ `.isToggle` bilingual VoiceOver accessibility while staying harmonized with Dark Abyss
///   & dynamic cover sheets.
public struct BreezeCompactToggleStyle: ToggleStyle {
    private let onColor: Color
    private let offTrackColor: Color?
    private let thumbColor: Color
    private let showsLabel: Bool

    public init(
        onColor: Color = BreezeColorPalette.darkAbyss.brandPrimary,
        offTrackColor: Color? = nil,
        thumbColor: Color = .white,
        showsLabel: Bool = false
    ) {
        self.onColor = onColor
        self.offTrackColor = offTrackColor
        self.thumbColor = thumbColor
        self.showsLabel = showsLabel
    }

    public func makeBody(configuration: Configuration) -> some View {
        CompactSwitchBody(
            configuration: configuration,
            onColor: onColor,
            offTrackColor: offTrackColor,
            thumbColor: thumbColor,
            showsLabel: showsLabel
        )
    }

    private struct CompactSwitchBody: View {
        @Environment(\.breezeIsDarkTheme) private var isDark
        @Environment(\.breezeIsEnglishUI) private var isEnglish
        @Environment(\.accessibilityReduceMotion) private var reducedMotion

        let configuration: Configuration
        let onColor: Color
        let offTrackColor: Color?
        let thumbColor: Color
        let showsLabel: Bool

        @State private var dragTargetOn: Bool? = nil

        var body: some View {
            let trackOff = offTrackColor ?? (isDark ? Color.white.opacity(0.18) : Color(rgbHex: 0x0F172A, alpha: 0.16))
            let effectiveIsOn = dragTargetOn ?? configuration.isOn
            let motion = BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)

            HStack(spacing: 10) {
                if showsLabel {
                    configuration.label
                    Spacer(minLength: 8)
                }

                Button {
                    BreezeHaptics.selection()
                    withAnimation(motion) {
                        configuration.isOn.toggle()
                    }
                } label: {
                    EmptyView()
                }
                .buttonStyle(
                    CompactCapsuleSwitchButtonStyle(
                        isOn: effectiveIsOn,
                        isDragging: dragTargetOn != nil,
                        onColor: onColor,
                        offTrackColor: trackOff,
                        thumbColor: thumbColor,
                        isDark: isDark,
                        reducedMotion: reducedMotion,
                        motion: motion
                    )
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { value in
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > abs(dy) * 1.2 else { return }
                            let desired = dx > 0
                            if dragTargetOn != desired {
                                dragTargetOn = desired
                            }
                        }
                        .onEnded { value in
                            let dx = value.translation.width
                            let dy = value.translation.height
                            let resolvedTarget = dragTargetOn ?? (abs(dx) > abs(dy) * 1.2 ? (dx > 0) : nil)
                            dragTargetOn = nil
                            if let target = resolvedTarget, target != configuration.isOn {
                                BreezeHaptics.selection()
                                withAnimation(motion) {
                                    configuration.isOn = target
                                }
                            }
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isToggle)
                .accessibilityValue(
                    configuration.isOn
                        ? breezeText("开", "On", isEnglish: isEnglish)
                        : breezeText("关", "Off", isEnglish: isEnglish)
                )
                .accessibilityAction {
                    BreezeHaptics.selection()
                    withAnimation(motion) {
                        configuration.isOn.toggle()
                    }
                }
            }
        }
    }

    private struct CompactCapsuleSwitchButtonStyle: ButtonStyle {
        let isOn: Bool
        let isDragging: Bool
        let onColor: Color
        let offTrackColor: Color
        let thumbColor: Color
        let isDark: Bool
        let reducedMotion: Bool
        let motion: Animation

        func makeBody(configuration: Configuration) -> some View {
            let stretched = (configuration.isPressed || isDragging) && !reducedMotion
            let thumbWidth: CGFloat = stretched ? 26 : 22

            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(isOn ? onColor : offTrackColor)
                    .frame(width: 48, height: 28)

                Capsule(style: .continuous)
                    .fill(thumbColor)
                    .frame(width: thumbWidth, height: 22)
                    .shadow(
                        color: Color.black.opacity(isDark ? 0.30 : 0.16),
                        radius: 3,
                        x: 0,
                        y: 1.2
                    )
                    .padding(3)
            }
            .frame(minWidth: 48, minHeight: 44)
            .contentShape(Rectangle())
            .animation(motion, value: isOn)
            .animation(motion, value: stretched)
        }
    }
}

// MARK: - 13. Native iOS-Polished Borderless Settings Components

private struct BreezeHighlightedSettingsSectionIdKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

public extension EnvironmentValues {
    var breezeHighlightedSettingsSectionId: String? {
        get { self[BreezeHighlightedSettingsSectionIdKey.self] }
        set { self[BreezeHighlightedSettingsSectionIdKey.self] = newValue }
    }
}

/// Full-canvas settings page scaffold backed by `BreezeStageBackground` with a borderless back header.
/// Automatically omits the back button when embedded inside iPad Landscape Master-Detail split view.
/// Supports `ScrollViewReader` auto-scrolling and pulse-highlighting a target `sectionId` jumped to from search.
public struct BreezeSettingsPageContainer<Trailing: View, Content: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsEnglishUI) private var isEnglish
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title3) private var titleFontSize: CGFloat = 20
    @ScaledMetric(relativeTo: .caption) private var subtitleFontSize: CGFloat = 12

    @State private var activeHighlightSectionId: String? = nil

    private let title: String
    private let subtitle: String?
    private let showsBackButton: Bool
    private let backAccessibilityIdentifier: String?
    private let targetSectionId: String?
    private let onDidScrollToTargetSection: (() -> Void)?
    private let onBack: (() -> Void)?
    private let trailing: () -> Trailing
    private let content: () -> Content

    public init(
        title: String,
        subtitle: String? = nil,
        showsBackButton: Bool = true,
        backAccessibilityIdentifier: String? = nil,
        targetSectionId: String? = nil,
        onDidScrollToTargetSection: (() -> Void)? = nil,
        onBack: (() -> Void)? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.showsBackButton = showsBackButton
        self.backAccessibilityIdentifier = backAccessibilityIdentifier
        self.targetSectionId = targetSectionId
        self.onDidScrollToTargetSection = onDidScrollToTargetSection
        self.onBack = onBack
        self.trailing = trailing
        self.content = content
    }

    public var body: some View {
        BreezeStageBackground {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if showsBackButton {
                        Button {
                            if let onBack {
                                onBack()
                            } else {
                                dismiss()
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                                .frame(width: 44, height: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(BreezeSoftPressButtonStyle(pressScale: 0.88))
                        .accessibilityLabel(breezeText("返回", "Back", isEnglish: isEnglish))
                        .modifier(OptionalAccessibilityIdentifierModifier(identifier: backAccessibilityIdentifier))
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: min(titleFontSize, 26), weight: .heavy, design: .rounded))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: min(subtitleFontSize, 16), weight: .medium))
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    trailing()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            content()
                        }
                        .environment(\.breezeHighlightedSettingsSectionId, activeHighlightSectionId)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 34)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .task(id: targetSectionId) {
                        guard let rawTarget = targetSectionId?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !rawTarget.isEmpty else {
                            return
                        }
                        // Allow one layout pass so ScrollViewReader resolves card anchors cleanly.
                        try? await Task.sleep(nanoseconds: 90_000_000)
                        guard !Task.isCancelled else { return }
                        if reducedMotion {
                            proxy.scrollTo(rawTarget, anchor: .top)
                        } else {
                            withAnimation(BreezeMotion.emphasizedDecelerate) {
                                proxy.scrollTo(rawTarget, anchor: .top)
                            }
                        }
                        withAnimation(BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)) {
                            activeHighlightSectionId = rawTarget
                        }
                        onDidScrollToTargetSection?()
                        try? await Task.sleep(nanoseconds: 1_550_000_000)
                        guard !Task.isCancelled else { return }
                        if activeHighlightSectionId == rawTarget {
                            withAnimation(.easeOut(duration: 0.35)) {
                                activeHighlightSectionId = nil
                            }
                        }
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

public extension BreezeSettingsPageContainer where Trailing == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        showsBackButton: Bool = true,
        backAccessibilityIdentifier: String? = nil,
        targetSectionId: String? = nil,
        onDidScrollToTargetSection: (() -> Void)? = nil,
        onBack: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            showsBackButton: showsBackButton,
            backAccessibilityIdentifier: backAccessibilityIdentifier,
            targetSectionId: targetSectionId,
            onDidScrollToTargetSection: onDidScrollToTargetSection,
            onBack: onBack,
            trailing: { EmptyView() },
            content: content
        )
    }
}

private struct OptionalAccessibilityIdentifierModifier: ViewModifier {
    let identifier: String?
    func body(content: Content) -> some View {
        if let identifier, !identifier.isEmpty {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

/// 22pt borderless floating settings card with pure iOS SF Symbol section header (zero Android vertical bar).
public struct BreezeSettingsSectionCard<Content: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.breezeHighlightedSettingsSectionId) private var highlightedSectionId
    @ScaledMetric(relativeTo: .headline) private var headerFontSize: CGFloat = 15.5
    @ScaledMetric(relativeTo: .caption) private var footerFontSize: CGFloat = 11.5

    private let title: String
    private let symbolName: String
    private let accentColor: Color
    private let footerNote: String?
    private let sectionId: String?
    private let content: () -> Content

    public init(
        title: String,
        symbolName: String,
        accentColor: Color,
        footerNote: String? = nil,
        sectionId: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.symbolName = symbolName
        self.accentColor = accentColor
        self.footerNote = footerNote
        self.sectionId = sectionId
        self.content = content
    }

    public var body: some View {
        let isHighlighted = sectionId != nil && sectionId == highlightedSectionId

        let card = VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Capsule(style: .continuous)
                    .fill(accentColor)
                    .frame(width: 3.5, height: 16)

                Image(systemName: symbolName)
                    .font(.system(size: min(headerFontSize, 20), weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 20, alignment: .center)

                Text(title)
                    .font(.system(size: min(headerFontSize, 20), weight: .bold, design: .rounded))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
            }
            .padding(.bottom, 1)

            VStack(alignment: .leading, spacing: 10) {
                content()
            }

            if let footerNote, !footerNote.isEmpty {
                Text(footerNote)
                    .font(.system(size: min(footerFontSize, 15.5), weight: .regular))
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(palette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    isHighlighted ? accentColor.opacity(isDark ? 0.85 : 0.72) : Color.clear,
                    lineWidth: isHighlighted ? 1.8 : 0
                )
        )
        .shadow(
            color: isHighlighted
                ? accentColor.opacity(isDark ? 0.28 : 0.20)
                : (isDark ? Color.clear : Color(rgbHex: 0x0F1D33, alpha: 0.045)),
            radius: isHighlighted ? 16 : 12,
            x: 0,
            y: 4
        )

        if let sectionId, !sectionId.isEmpty {
            card.id(sectionId)
        } else {
            card
        }
    }
}

/// Native iOS single-selection card row using spring-animated `checkmark` indicator (zero Material radio rings).
public struct BreezeSettingsRadioCardRow<Leading: View>: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @ScaledMetric(relativeTo: .body) private var titleFontSize: CGFloat = 14.5
    @ScaledMetric(relativeTo: .caption) private var subtitleFontSize: CGFloat = 12

    private let title: String
    private let subtitle: String?
    private let badgeText: String?
    private let isSelected: Bool
    private let accentColor: Color
    private let leading: () -> Leading
    private let onSelect: () -> Void

    public init(
        title: String,
        subtitle: String? = nil,
        badgeText: String? = nil,
        isSelected: Bool,
        accentColor: Color,
        @ViewBuilder leading: @escaping () -> Leading,
        onSelect: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.badgeText = badgeText
        self.isSelected = isSelected
        self.accentColor = accentColor
        self.leading = leading
        self.onSelect = onSelect
    }

    public var body: some View {
        let checkMotion = BreezeMotion.resolved(BreezeMotion.expressiveMicro, reducedMotion: reducedMotion)

        Button {
            BreezeHaptics.selection()
            onSelect()
        } label: {
            HStack(spacing: 12) {
                leading()

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: min(titleFontSize, 20), weight: isSelected ? .bold : .semibold, design: .rounded))
                            .foregroundStyle(isSelected ? accentColor : palette.textPrimary)
                            .lineLimit(2)

                        if let badgeText, !badgeText.isEmpty {
                            Text(badgeText)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(palette.amberAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.amberAccent.opacity(0.16), in: Capsule())
                        }
                    }

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: min(subtitleFontSize, 16), weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ZStack {
                    Circle()
                        .strokeBorder(
                            isSelected ? accentColor : palette.textTertiary.opacity(isDark ? 0.42 : 0.36),
                            lineWidth: isSelected ? 2.0 : 1.65
                        )
                        .frame(width: 20, height: 20)

                    Circle()
                        .fill(accentColor)
                        .frame(width: 10, height: 10)
                        .scaleEffect(isSelected ? 1.0 : (reducedMotion ? 1.0 : 0.35))
                        .opacity(isSelected ? 1.0 : 0.0)
                }
                .frame(width: 22, height: 22)
                .animation(checkMotion, value: isSelected)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        isSelected
                            ? accentColor.opacity(isDark ? 0.18 : 0.11)
                            : Color.clear
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressScale: 0.975))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

public extension BreezeSettingsRadioCardRow where Leading == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        badgeText: String? = nil,
        isSelected: Bool,
        accentColor: Color,
        onSelect: @escaping () -> Void
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            badgeText: badgeText,
            isSelected: isSelected,
            accentColor: accentColor,
            leading: { EmptyView() },
            onSelect: onSelect
        )
    }
}

/// Borderless tonal choice pill with iOS native checkmark accent (zero outer stroke).
public struct BreezeBorderlessChoicePill: View {
    @Environment(\.breezeThemePalette) private var palette
    @Environment(\.breezeIsDarkTheme) private var isDark
    @ScaledMetric(relativeTo: .subheadline) private var pillFontSize: CGFloat = 12.5

    private let label: String
    private let isSelected: Bool
    private let accentColor: Color
    private let leadingSymbol: String?
    private let onTap: () -> Void

    public init(
        label: String,
        isSelected: Bool,
        accentColor: Color,
        leadingSymbol: String? = nil,
        onTap: @escaping () -> Void
    ) {
        self.label = label
        self.isSelected = isSelected
        self.accentColor = accentColor
        self.leadingSymbol = leadingSymbol
        self.onTap = onTap
    }

    public var body: some View {
        Button {
            BreezeHaptics.selection()
            onTap()
        } label: {
            HStack(spacing: 6) {
                if let leadingSymbol {
                    Image(systemName: leadingSymbol)
                        .font(.system(size: min(pillFontSize, 16), weight: .semibold))
                        .foregroundStyle(isSelected ? accentColor : palette.textSecondary)
                } else if isSelected {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 6, height: 6)
                }

                Text(label)
                    .font(.system(size: min(pillFontSize, 16.5), weight: isSelected ? .heavy : .semibold, design: .rounded))
                    .foregroundStyle(isSelected ? accentColor : palette.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        isSelected
                            ? accentColor.opacity(isDark ? 0.22 : 0.14)
                            : palette.surfaceVariant.opacity(isDark ? 0.85 : 0.72)
                    )
            )
        }
        .buttonStyle(BreezeSoftPressButtonStyle(pressScale: 0.93))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Borderless toggle row using `BreezeCompactToggleStyle` (matches Android `SettingToggleRow`).
public struct BreezeSettingsToggleRow: View {
    @Environment(\.breezeThemePalette) private var palette
    @ScaledMetric(relativeTo: .body) private var titleFontSize: CGFloat = 14.5
    @ScaledMetric(relativeTo: .caption) private var subtitleFontSize: CGFloat = 12

    private let title: String
    private let subtitle: String?
    private let badgeText: String?
    @Binding private var isOn: Bool
    private let accentColor: Color
    private let isDisabled: Bool

    public init(
        title: String,
        subtitle: String? = nil,
        badgeText: String? = nil,
        isOn: Binding<Bool>,
        accentColor: Color,
        isDisabled: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.badgeText = badgeText
        self._isOn = isOn
        self.accentColor = accentColor
        self.isDisabled = isDisabled
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: min(titleFontSize, 20), weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    if let badgeText, !badgeText.isEmpty {
                        Text(badgeText)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.amberAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(palette.amberAccent.opacity(0.16), in: Capsule())
                    }
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: min(subtitleFontSize, 16)))
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(BreezeCompactToggleStyle(onColor: accentColor))
                .disabled(isDisabled)
        }
        .padding(.vertical, 2)
        .opacity(isDisabled ? 0.55 : 1.0)
    }
}

/// Subtle borderless row divider matching Android `SettingsGroupedDivider`.
public struct BreezeSettingsRowDivider: View {
    @Environment(\.breezeThemePalette) private var palette
    private let leadingInset: CGFloat

    public init(leadingInset: CGFloat = 0) {
        self.leadingInset = leadingInset
    }

    public var body: some View {
        Rectangle()
            .fill(palette.divider.opacity(0.65))
            .frame(height: 0.6)
            .padding(.leading, leadingInset)
    }
}

/// Environment key indicating whether a settings detail page is embedded inside iPad Master-Detail split view
/// (when true, child pages suppress their own back arrow so the outer split header handles navigation).
private struct BreezeSettingsEmbeddedInSplitKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

public extension EnvironmentValues {
    var breezeSettingsEmbeddedInSplit: Bool {
        get { self[BreezeSettingsEmbeddedInSplitKey.self] }
        set { self[BreezeSettingsEmbeddedInSplitKey.self] = newValue }
    }
}
