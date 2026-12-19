import SwiftUI

#if canImport(UIKit)
import UIKit

/// Restores UIKit's native interactive edge-swipe back gesture (`interactivePopGestureRecognizer`)
/// for pushed SwiftUI `NavigationStack` destinations that hide the system navigation bar with
/// `.toolbar(.hidden, for: .navigationBar)`.
///
/// Key safety invariants:
/// 1. Only enables popping when `viewControllers.count > 1 && transitionCoordinator == nil`,
///    preventing root-screen freezes on left-edge swipes.
/// 2. Prioritizes the screen-edge pop recognizer over inner horizontal `UIScrollView` pan gestures
///    so edge swipes never get swallowed by horizontal carousels or tabs.
/// 3. Uses a `UIViewControllerRepresentable` host embedded inside pushed destinations instead of
///    global method swizzling, keeping compatibility clean across iOS 17, 18, and 26+.
public struct BreezeInteractivePopGestureModifier: ViewModifier {
    private let isEnabled: Bool

    public init(isEnabled: Bool = true) {
        self.isEnabled = isEnabled
    }

    public func body(content: Content) -> some View {
        content.background {
            if isEnabled {
                BreezeInteractivePopBridgeView()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct BreezeInteractivePopBridgeView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> BreezeInteractivePopBridgeController {
        BreezeInteractivePopBridgeController()
    }

    func updateUIViewController(_ uiViewController: BreezeInteractivePopBridgeController, context: Context) {
        uiViewController.attachInteractivePopIfNeeded()
    }
}

@MainActor
private final class BreezeInteractivePopBridgeController: UIViewController, UIGestureRecognizerDelegate {
    private weak var attachedNavigationController: UINavigationController?

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        attachInteractivePopIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        attachInteractivePopIfNeeded()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent != nil {
            attachInteractivePopIfNeeded()
        }
    }

    func attachInteractivePopIfNeeded() {
        guard let nav = resolveNavigationController() else { return }
        attachedNavigationController = nav
        if let popGesture = nav.interactivePopGestureRecognizer {
            popGesture.delegate = self
            popGesture.isEnabled = true
        }
    }

    private func resolveNavigationController() -> UINavigationController? {
        if let direct = navigationController {
            return direct
        }
        var current = parent
        while let candidate = current {
            if let nav = candidate as? UINavigationController {
                return nav
            }
            if let nav = candidate.navigationController {
                return nav
            }
            current = candidate.parent
        }
        return nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let nav = attachedNavigationController ?? resolveNavigationController() else {
            return false
        }
        return nav.viewControllers.count > 1 && nav.transitionCoordinator == nil
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let nav = attachedNavigationController ?? resolveNavigationController(),
              gestureRecognizer === nav.interactivePopGestureRecognizer else {
            return false
        }
        return otherGestureRecognizer is UIPanGestureRecognizer
    }
}

public extension View {
    /// Re-enables iOS native left-edge interactive swipe-back on pushed views with hidden navigation bars.
    func breezeEnableInteractivePopGesture(_ isEnabled: Bool = true) -> some View {
        modifier(BreezeInteractivePopGestureModifier(isEnabled: isEnabled))
    }
}
#else
public extension View {
    func breezeEnableInteractivePopGesture(_ isEnabled: Bool = true) -> some View {
        self
    }
}
#endif

// MARK: - Unified iOS 17 / 18+ Scroll Offset Threshold Tracker

private struct BreezeScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Zero-height top anchor placed inside a `ScrollView` to report scroll offset on iOS 17
/// (iOS 18+ uses native `.onScrollGeometryChange` with zero layout geometry overhead).
public struct BreezeScrollTopAnchorReporter: View {
    private let coordinateSpaceName: String

    public init(coordinateSpaceName: String) {
        self.coordinateSpaceName = coordinateSpaceName
    }

    public var body: some View {
        if #available(iOS 18.0, *) {
            Color.clear.frame(height: 1)
        } else {
            GeometryReader { geo in
                Color.clear.preference(
                    key: BreezeScrollOffsetPreferenceKey.self,
                    value: geo.frame(in: .named(coordinateSpaceName)).minY
                )
            }
            .frame(height: 1)
        }
    }
}

public extension View {
    /// Updates `isScrolled` to `true` only once the user scrolls past `threshold` points.
    @ViewBuilder
    func breezeTrackScrollThreshold(
        isScrolled: Binding<Bool>,
        threshold: CGFloat = 180,
        coordinateSpaceName: String
    ) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: Bool.self) { geo in
                (geo.contentOffset.y + geo.contentInsets.top) > threshold
            } action: { _, passed in
                if isScrolled.wrappedValue != passed {
                    isScrolled.wrappedValue = passed
                }
            }
        } else {
            self
                .coordinateSpace(name: coordinateSpaceName)
                .onPreferenceChange(BreezeScrollOffsetPreferenceKey.self) { minY in
                    let passed = minY < -threshold
                    if isScrolled.wrappedValue != passed {
                        isScrolled.wrappedValue = passed
                    }
                }
        }
    }
}
