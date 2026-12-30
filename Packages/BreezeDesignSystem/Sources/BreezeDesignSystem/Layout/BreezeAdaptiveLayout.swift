import CoreGraphics
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Adaptive Window Breakpoint Enums

/// Window width classification aligned with BreezeMusic's responsive breakpoints.
public enum BreezeWidthSizeClass: String, Codable, Hashable, Sendable {
    /// Narrow window (`width < 600pt`): iPhone portrait, iPad 1/3 Split View or Slide Over.
    case compact
    /// Medium window (`600pt <= width < 840pt`): iPad portrait, iPad 1/2 Split View.
    case medium
    /// Expanded window (`width >= 840pt`): iPad landscape full-screen or wide Stage Manager window.
    case expanded
}

/// Window height classification.
public enum BreezeHeightSizeClass: String, Codable, Hashable, Sendable {
    case compact   // height < 480pt
    case medium    // 480pt <= height < 900pt
    case expanded  // height >= 900pt
}

/// Top-level home navigation chrome mode.
public enum BreezeNavigationMode: String, Codable, Hashable, Sendable {
    /// Bottom floating glass navigation bar + mini player capsule (all iPhones, iPad portrait & Split View).
    case bottomBar
    /// Side-by-side Discover + Library dual-pane home (iPad landscape wide windows >= 840pt, hides bottom bar).
    case dualPaneHome
}

/// Platform idiom abstraction (decoupled from UIKit for deterministic unit testing).
public enum BreezeDeviceIdiom: String, Codable, Hashable, Sendable {
    case phone
    case pad

    #if canImport(UIKit)
    @MainActor
    public static var current: BreezeDeviceIdiom {
        UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
    }
    #else
    public static var current: BreezeDeviceIdiom { .phone }
    #endif
}

// MARK: - BreezeAdaptiveLayoutInfo

/// Deterministic adaptive layout descriptor computed from actual window `CGSize`, SwiftUI `UserInterfaceSizeClass`,
/// and device idiom (`phone` vs `pad`).
///
/// Design contract:
/// - **iPhone (`.phone`)**: Always preserves pure mobile navigation (floating bottom glass bar, capsule mini player,
///   single-column lists, independent landscape player support) without accidentally triggering iPad multi-pane layouts.
/// - **iPad (`.pad`)**: Dynamically adapts across full-screen landscape, portrait, Split View, Slide Over, and Stage Manager:
///   - `width >= 840 && isLandscape && height >= 460` -> `.dualPaneHome` (Discover left + Library right, bottom bar hidden).
///   - `isLandscape && width >= 820 && height >= 440` -> `useTwoPaneDetailLayout`.
///   - `isLandscape && width >= 760` -> `useMasterDetailSettings`.
///   - `isLandscape && width >= 680 && height >= 440` -> `isTabletLandscapePlayer`.
///   - Portrait & Split View fall back cleanly to 2-column grids (`width >= 600`) or controlled single-column + centered
///     floating bottom bar and width-capped mini player.
public struct BreezeAdaptiveLayoutInfo: Hashable, Sendable {
    public let idiom: BreezeDeviceIdiom
    public let windowSize: CGSize
    public let widthSizeClass: BreezeWidthSizeClass
    public let heightSizeClass: BreezeHeightSizeClass
    public let isLandscape: Bool
    public let isLargeScreenDevice: Bool
    public let navigationMode: BreezeNavigationMode
    public let useTwoColumnSongOrCardGrid: Bool
    public let useTwoPaneDetailLayout: Bool
    public let useMasterDetailSettings: Bool
    public let isTabletLandscapePlayer: Bool
    /// True on iPad standalone Discover windows (e.g., portrait / wide Split View `>= 680pt` outside `dualPaneHome`).
    public let useWideStandaloneDiscover: Bool
    /// `nil` means unconstrained full-width (iPhone); non-nil caps centered floating mini-player width on iPad.
    public let miniPlayerMaxWidth: CGFloat?
    /// `nil` means unconstrained full-width; non-nil prevents overly wide text lines in portrait/medium iPad windows.
    public let singleColumnMaxWidth: CGFloat?
    public let horizontalContentPadding: CGFloat
    public let gridColumnCount: Int

    public init(
        idiom: BreezeDeviceIdiom,
        windowSize: CGSize,
        widthSizeClass: BreezeWidthSizeClass,
        heightSizeClass: BreezeHeightSizeClass,
        isLandscape: Bool,
        isLargeScreenDevice: Bool,
        navigationMode: BreezeNavigationMode,
        useTwoColumnSongOrCardGrid: Bool,
        useTwoPaneDetailLayout: Bool,
        useMasterDetailSettings: Bool,
        isTabletLandscapePlayer: Bool,
        useWideStandaloneDiscover: Bool = false,
        miniPlayerMaxWidth: CGFloat?,
        singleColumnMaxWidth: CGFloat?,
        horizontalContentPadding: CGFloat,
        gridColumnCount: Int
    ) {
        self.idiom = idiom
        self.windowSize = windowSize
        self.widthSizeClass = widthSizeClass
        self.heightSizeClass = heightSizeClass
        self.isLandscape = isLandscape
        self.isLargeScreenDevice = isLargeScreenDevice
        self.navigationMode = navigationMode
        self.useTwoColumnSongOrCardGrid = useTwoColumnSongOrCardGrid
        self.useTwoPaneDetailLayout = useTwoPaneDetailLayout
        self.useMasterDetailSettings = useMasterDetailSettings
        self.isTabletLandscapePlayer = isTabletLandscapePlayer
        self.useWideStandaloneDiscover = useWideStandaloneDiscover
        self.miniPlayerMaxWidth = miniPlayerMaxWidth
        self.singleColumnMaxWidth = singleColumnMaxWidth
        self.horizontalContentPadding = horizontalContentPadding
        self.gridColumnCount = gridColumnCount
    }

    public static let defaultPhonePortrait = compute(
        windowSize: CGSize(width: 393, height: 852),
        horizontalSizeClass: .compact,
        verticalSizeClass: .regular,
        idiom: .phone
    )

    /// Pure deterministic breakpoint computation (100% unit-testable across all iPhone/iPad/Split View geometries).
    public static func compute(
        windowSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        verticalSizeClass: UserInterfaceSizeClass? = nil,
        idiom: BreezeDeviceIdiom
    ) -> BreezeAdaptiveLayoutInfo {
        let safeWidth = max(windowSize.width, 280)
        let safeHeight = max(windowSize.height, 280)
        let safeSize = CGSize(width: safeWidth, height: safeHeight)
        let isLandscape = safeWidth > safeHeight

        // iPhone: strictly preserve pure phone layout in both portrait and landscape player orientations
        if idiom == .phone {
            return BreezeAdaptiveLayoutInfo(
                idiom: .phone,
                windowSize: safeSize,
                widthSizeClass: .compact,
                heightSizeClass: isLandscape ? .compact : .medium,
                isLandscape: isLandscape,
                isLargeScreenDevice: false,
                navigationMode: .bottomBar,
                useTwoColumnSongOrCardGrid: false,
                useTwoPaneDetailLayout: false,
                useMasterDetailSettings: false,
                isTabletLandscapePlayer: false,
                useWideStandaloneDiscover: false,
                miniPlayerMaxWidth: nil,
                singleColumnMaxWidth: nil,
                horizontalContentPadding: 16,
                gridColumnCount: 1
            )
        }

        // iPadOS: compute breakpoints from active window geometry + SwiftUI SizeClass hints
        let widthClass: BreezeWidthSizeClass
        if safeWidth < 600 || horizontalSizeClass == .compact {
            widthClass = .compact
        } else if safeWidth < 840 {
            widthClass = .medium
        } else {
            widthClass = .expanded
        }

        let heightClass: BreezeHeightSizeClass
        if safeHeight < 480 || verticalSizeClass == .compact {
            heightClass = .compact
        } else if safeHeight < 900 {
            heightClass = .medium
        } else {
            heightClass = .expanded
        }

        let isCompactHorizontalHint = horizontalSizeClass == .compact

        let navigationMode: BreezeNavigationMode = (
            widthClass == .expanded && isLandscape && safeHeight >= 460 && !isCompactHorizontalHint
        ) ? .dualPaneHome : .bottomBar

        let useTwoColumnGrid = safeWidth >= 600 && !isCompactHorizontalHint
        let useTwoPaneDetail = isLandscape && safeWidth >= 820 && safeHeight >= 440 && !isCompactHorizontalHint
        let useMasterDetailSettings = isLandscape && safeWidth >= 760 && !isCompactHorizontalHint
        let isTabletLandscapePlayer = isLandscape && safeWidth >= 680 && safeHeight >= 440 && !isCompactHorizontalHint
        let useWideStandaloneDiscover = navigationMode != .dualPaneHome && safeWidth >= 680 && !isCompactHorizontalHint

        let miniPlayerMaxWidth: CGFloat
        switch widthClass {
        case .expanded: miniPlayerMaxWidth = 500
        case .medium: miniPlayerMaxWidth = 460
        case .compact: miniPlayerMaxWidth = 400
        }

        let singleColumnMaxWidth: CGFloat?
        switch widthClass {
        case .expanded: singleColumnMaxWidth = 820
        case .medium: singleColumnMaxWidth = 740
        case .compact: singleColumnMaxWidth = nil
        }

        let horizontalPadding: CGFloat
        switch widthClass {
        case .expanded: horizontalPadding = 24
        case .medium: horizontalPadding = 20
        case .compact: horizontalPadding = 14
        }

        let gridColumnCount: Int
        if safeWidth >= 1024 && !isCompactHorizontalHint {
            gridColumnCount = 3
        } else if useTwoColumnGrid {
            gridColumnCount = 2
        } else {
            gridColumnCount = 1
        }

        return BreezeAdaptiveLayoutInfo(
            idiom: .pad,
            windowSize: safeSize,
            widthSizeClass: widthClass,
            heightSizeClass: heightClass,
            isLandscape: isLandscape,
            isLargeScreenDevice: true,
            navigationMode: navigationMode,
            useTwoColumnSongOrCardGrid: useTwoColumnGrid,
            useTwoPaneDetailLayout: useTwoPaneDetail,
            useMasterDetailSettings: useMasterDetailSettings,
            isTabletLandscapePlayer: isTabletLandscapePlayer,
            useWideStandaloneDiscover: useWideStandaloneDiscover,
            miniPlayerMaxWidth: miniPlayerMaxWidth,
            singleColumnMaxWidth: singleColumnMaxWidth,
            horizontalContentPadding: horizontalPadding,
            gridColumnCount: gridColumnCount
        )
    }
}

// MARK: - SwiftUI Environment Integration

private struct BreezeAdaptiveLayoutKey: EnvironmentKey {
    static let defaultValue: BreezeAdaptiveLayoutInfo = .defaultPhonePortrait
}

public extension EnvironmentValues {
    /// Active adaptive layout info computed from the current window geometry and device idiom.
    var breezeAdaptiveLayout: BreezeAdaptiveLayoutInfo {
        get { self[BreezeAdaptiveLayoutKey.self] }
        set { self[BreezeAdaptiveLayoutKey.self] = newValue }
    }
}

/// Root container that measures live window bounds and injects `EnvironmentValues.breezeAdaptiveLayout`.
public struct BreezeAdaptiveLayoutEnvironment<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private let idiomOverride: BreezeDeviceIdiom?
    private let content: (BreezeAdaptiveLayoutInfo) -> Content

    public init(
        idiomOverride: BreezeDeviceIdiom? = nil,
        @ViewBuilder content: @escaping (BreezeAdaptiveLayoutInfo) -> Content
    ) {
        self.idiomOverride = idiomOverride
        self.content = content
    }

    public var body: some View {
        let resolvedIdiom = idiomOverride ?? BreezeDeviceIdiom.current
        GeometryReader { proxy in
            let info = BreezeAdaptiveLayoutInfo.compute(
                windowSize: proxy.size,
                horizontalSizeClass: horizontalSizeClass,
                verticalSizeClass: verticalSizeClass,
                idiom: resolvedIdiom
            )
            content(info)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .environment(\.breezeAdaptiveLayout, info)
        }
    }
}

public extension View {
    /// Measures this view's available window bounds and injects `EnvironmentValues.breezeAdaptiveLayout`.
    func breezeProvideAdaptiveLayout(idiomOverride: BreezeDeviceIdiom? = nil) -> some View {
        BreezeAdaptiveLayoutEnvironment(idiomOverride: idiomOverride) { _ in
            self
        }
    }
}
