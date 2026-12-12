import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeDspCore
import BreezeKugouKit
import BreezeRecommendation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - App & Scene Delegates (Quick Actions, BGTask Early Registration, Memory Warnings)

#if canImport(UIKit)
@MainActor
public final class BreezeAppDelegate: NSObject, UIApplicationDelegate {
    public func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // 1. Register custom C++17 64-bit Pure LTI Mastering AUAudioUnit before any AVAudioEngine startup
        BreezeAudioEngineModule.registerMasteringAudioUnit()

        // 2. Register BGAppRefreshTask synchronously during launch (required by Apple BGTaskScheduler contract)
        VipBackgroundScheduler.shared.registerBackgroundTask()

        // 3. Ensure cross-process Darwin observers (WidgetKit & Share Extension) are active immediately
        BreezeDeepLinkRouter.shared.startObservingCrossProcessBridges()

        // 4. Route cold-start Home Screen Quick Action (e.g., long-press "听歌识曲")
        if let shortcutItem = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem,
           let action = BreezeDeepLinkAction.fromShortcutType(shortcutItem.type) {
            BreezeDeepLinkRouter.shared.dispatch(action)
        }

        return true
    }

    public func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if let shortcutItem = options.shortcutItem,
           let action = BreezeDeepLinkAction.fromShortcutType(shortcutItem.type) {
            BreezeDeepLinkRouter.shared.dispatch(action)
        }

        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = BreezeWindowSceneDelegate.self
        return config
    }

    public func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        BreezeAppContainer.shared.handleMemoryWarning()
    }
}

@MainActor
public final class BreezeWindowSceneDelegate: NSObject, UIWindowSceneDelegate {
    public func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let handled = BreezeAppContainer.shared.handleShortcutItemType(shortcutItem.type)
        completionHandler(handled)
    }
}
#endif

// MARK: - @main Application Entrypoint

@main
public struct BreezeMusicApp: App {
    #if canImport(UIKit)
    @UIApplicationDelegateAdaptor(BreezeAppDelegate.self) private var appDelegate
    #endif

    @Environment(\.scenePhase) private var scenePhase
    private let container: BreezeAppContainer = .shared

    public init() {
        BreezeAudioEngineModule.registerMasteringAudioUnit()
    }

    public var body: some Scene {
        WindowGroup {
            BreezeRootShellView(container: container)
                .onOpenURL { url in
                    _ = container.handleIncomingURL(url)
                }
                .task {
                    if scenePhase != .background {
                        await container.performForegroundColdStartPrewarm()
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    container.handleScenePhaseChange(newPhase)
                    if newPhase == .active && !container.hasCompletedColdStartPrewarm {
                        Task { @MainActor in
                            await container.performForegroundColdStartPrewarm()
                        }
                    }
                }
        }
        .commands {
            BreezeKeyboardCommands(container: container)
        }
    }
}
