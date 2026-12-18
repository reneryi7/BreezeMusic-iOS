import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeDspCore
import BreezeKugouKit
import BreezeRecommendation
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

private enum BreezeLaunchEnvironment {
    @MainActor
    private static var hasAppliedUITestOverrides: Bool = false

    static var isUITestMode: Bool {
        ProcessInfo.processInfo.arguments.contains("-BreezeUITestMode")
    }

    static var isRunningUnitTests: Bool {
        !isUITestMode && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    @MainActor
    static func applyUITestOverridesIfNeeded(to container: BreezeAppContainer) {
        guard isUITestMode, !hasAppliedUITestOverrides else { return }
        hasAppliedUITestOverrides = true
        let args = ProcessInfo.processInfo.arguments
        let targetLang: BreezeAppLanguageMode
        if let langIdx = args.firstIndex(of: "-BreezeUITestLang"),
           args.indices.contains(langIdx + 1) {
            switch args[langIdx + 1].lowercased() {
            case "en", "english":
                targetLang = .english
            case "zh", "cn", "chinese":
                targetLang = .chinese
            default:
                targetLang = .chinese
            }
        } else {
            // Default UI test screenshots to primary Simplified Chinese parity unless explicitly overridden.
            targetLang = .chinese
        }
        if BreezeLanguageManager.shared.languageMode != targetLang {
            BreezeLanguageManager.shared.languageMode = targetLang
        }
        if let themeIdx = args.firstIndex(of: "-BreezeUITestTheme"),
           args.indices.contains(themeIdx + 1) {
            switch args[themeIdx + 1].lowercased() {
            case "dark":
                if container.themeManager.themeMode != .darkAbyss {
                    container.themeManager.themeMode = .darkAbyss
                }
            case "light":
                if container.themeManager.themeMode != .lightWatercolor {
                    container.themeManager.themeMode = .lightWatercolor
                }
            default:
                break
            }
        }
        if args.contains("-BreezeUITestSeedDemoPlayer") {
            BreezeUITestSeedSupport.seedAllUITestDemoData(into: container, seedDemoPlayer: true)
        } else {
            BreezeUITestSeedSupport.seedAllUITestDemoData(into: container, seedDemoPlayer: false)
        }
    }
}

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

        // Skip BGTaskScheduler registration, cross-process observers & foreground warmup when hosted by XCTest
        guard !BreezeLaunchEnvironment.isRunningUnitTests else {
            return true
        }

        // 2. Register BGAppRefreshTask synchronously during launch (required by Apple BGTaskScheduler contract)
        VipBackgroundScheduler.shared.registerBackgroundTask()

        // 3. Ensure main app composition root & cross-process Darwin observers (WidgetKit & Share Extension) are active immediately
        let container = BreezeAppContainer.shared
        if BreezeLaunchEnvironment.isUITestMode {
            BreezeLaunchEnvironment.applyUITestOverridesIfNeeded(to: container)
        } else {
            BreezeDeepLinkRouter.shared.startObservingCrossProcessBridges()
        }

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
        if !BreezeLaunchEnvironment.isRunningUnitTests,
           let shortcutItem = options.shortcutItem,
           let action = BreezeDeepLinkAction.fromShortcutType(shortcutItem.type) {
            BreezeDeepLinkRouter.shared.dispatch(action)
        }

        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = BreezeWindowSceneDelegate.self
        return config
    }

    public func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        guard !BreezeLaunchEnvironment.isRunningUnitTests else { return }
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
        guard !BreezeLaunchEnvironment.isRunningUnitTests else {
            completionHandler(false)
            return
        }
        let handled = BreezeAppContainer.shared.handleShortcutItemType(shortcutItem.type)
        completionHandler(handled)
    }
}
#endif

// MARK: - Production Scene Root View (Deferred Outside XCTest Host)

private struct BreezeMainSceneRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    let container: BreezeAppContainer

    var body: some View {
        BreezeRootShellView(container: container)
            .onAppear {
                BreezeLaunchEnvironment.applyUITestOverridesIfNeeded(to: container)
            }
            .onOpenURL { url in
                _ = container.handleIncomingURL(url)
            }
            .task {
                if BreezeLaunchEnvironment.isUITestMode {
                    BreezeLaunchEnvironment.applyUITestOverridesIfNeeded(to: container)
                    return
                }
                if scenePhase != .background {
                    await container.performForegroundColdStartPrewarm()
                } else {
                    await container.ensureHeadlessPlaybackReadyIfNeeded()
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard !BreezeLaunchEnvironment.isUITestMode else { return }
                container.handleScenePhaseChange(newPhase)
                if newPhase == .active && !container.hasCompletedColdStartPrewarm {
                    Task { @MainActor in
                        await container.performForegroundColdStartPrewarm()
                    }
                }
            }
    }
}

// MARK: - @main Application Entrypoint

@main
public struct BreezeMusicApp: App {
    #if canImport(UIKit)
    @UIApplicationDelegateAdaptor(BreezeAppDelegate.self) private var appDelegate
    #endif

    public init() {
        BreezeAudioEngineModule.registerMasteringAudioUnit()
    }

    public var body: some Scene {
        WindowGroup {
            if BreezeLaunchEnvironment.isRunningUnitTests {
                Color.clear
            } else {
                BreezeMainSceneRootView(container: BreezeAppContainer.shared)
            }
        }
        .commands {
            BreezeKeyboardCommands(
                container: BreezeLaunchEnvironment.isRunningUnitTests ? nil : BreezeAppContainer.shared
            )
        }
    }
}
