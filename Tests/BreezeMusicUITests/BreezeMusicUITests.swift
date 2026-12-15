import UIKit
import XCTest

/// Automated cold-start UI smoke & multi-screen visual acceptance suite for BreezeMusic-iOS.
///
/// Launches the real app with `-BreezeUITestMode` and deterministic offline preview state
/// (`-BreezeUITestSeedDemoPlayer`) so CI can verify core navigation flows and export full-resolution
/// PNG screenshots for both iPhone (Dark & Light) and iPad Landscape Dual-Pane without requiring a
/// physical iOS device or third-party account login.
final class BreezeMusicUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - 1. iPhone Dark Theme ("幽邃微蓝") Core Flow & Player Stage

    @MainActor
    func testIPhoneDarkThemeCoreFlow() throws {
        try XCTSkipIf(
            UIDevice.current.userInterfaceIdiom == .pad,
            "Compact bottom-bar smoke flow runs on iPhone Simulator."
        )

        XCUIDevice.shared.orientation = .portrait
        let app = launchBreezeApp(theme: "dark", seedDemoPlayer: true)

        // 1. Discover home (Dark)
        let discoverTab = app.buttons["breeze.tab.discover"].firstMatch
        XCTAssertTrue(discoverTab.waitForExistence(timeout: 15), "Discover bottom tab should appear after cold launch")
        captureScreenshot(named: "01_iphone_dark_discover")

        // 2. Switch to Library home (Dark)
        let libraryTab = app.buttons["breeze.tab.library"].firstMatch
        tapSafely(libraryTab, description: "Library bottom tab")
        let librarySettingsButton = app.buttons["breeze.library.settings"].firstMatch
        XCTAssertTrue(librarySettingsButton.waitForExistence(timeout: 10), "Library settings button should appear")
        captureScreenshot(named: "02_iphone_dark_library")

        // 3. Open Search screen and return
        let librarySearchButton = app.buttons["breeze.library.search"].firstMatch
        tapSafely(librarySearchButton, description: "Library search button")
        let searchBackButton = app.buttons["breeze.search.back"].firstMatch
        XCTAssertTrue(searchBackButton.waitForExistence(timeout: 10), "Search back button should appear")
        captureScreenshot(named: "03_iphone_dark_search")
        tapSafely(searchBackButton, description: "Search back button")

        // 4. Open Settings screen and dismiss
        XCTAssertTrue(librarySettingsButton.waitForExistence(timeout: 10), "Library screen should reappear after leaving search")
        tapSafely(librarySettingsButton, description: "Library settings button")
        waitForSettingsScreen(in: app)
        captureScreenshot(named: "04_iphone_dark_settings")
        dismissSettings(in: app)

        // 5. Expand MiniPlayerBar into full-screen NowPlayingSheet (Cover Stage)
        let miniPlayerTitle = app.descendants(matching: .any)["breeze.miniplayer.title"].firstMatch
        tapSafely(miniPlayerTitle, description: "MiniPlayerBar song title")
        let playerDismissButton = app.buttons["breeze.player.dismiss"].firstMatch
        XCTAssertTrue(playerDismissButton.waitForExistence(timeout: 10), "NowPlayingSheet dismiss button should appear")
        captureScreenshot(named: "05_iphone_dark_now_playing_cover")

        // 6. Switch to Dedicated Karaoke Lyrics Page
        let lyricTabButton = app.buttons["breeze.player.tab.lyric"].firstMatch
        tapSafely(lyricTabButton, description: "NowPlaying lyrics tab pill")
        captureScreenshot(named: "06_iphone_dark_now_playing_lyrics")

        // 7. Enter Car Driving Mode and return cleanly to root shell
        let carModeButton = app.buttons["breeze.player.carmode"].firstMatch
        tapSafely(carModeButton, description: "Car Driving Mode button")
        let carModeExitButton = app.buttons["breeze.carmode.exit"].firstMatch
        XCTAssertTrue(carModeExitButton.waitForExistence(timeout: 10), "Car Driving Mode exit button should appear")
        captureScreenshot(named: "07_iphone_dark_car_mode")

        tapSafely(carModeExitButton, description: "Car Driving Mode exit button")
        XCTAssertTrue(playerDismissButton.waitForExistence(timeout: 10), "NowPlayingSheet should return after exiting Car Mode")
        tapSafely(playerDismissButton, description: "NowPlayingSheet dismiss button")

        XCTAssertTrue(libraryTab.waitForExistence(timeout: 10), "Bottom tab bar should return after dismissing NowPlayingSheet")
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: - 2. iPhone Light Theme ("水彩浸润") Showcase

    @MainActor
    func testIPhoneLightThemeShowcase() throws {
        try XCTSkipIf(
            UIDevice.current.userInterfaceIdiom == .pad,
            "Compact light-theme showcase runs on iPhone Simulator."
        )

        XCUIDevice.shared.orientation = .portrait
        let app = launchBreezeApp(theme: "light", seedDemoPlayer: true)

        let discoverTab = app.buttons["breeze.tab.discover"].firstMatch
        XCTAssertTrue(discoverTab.waitForExistence(timeout: 15), "Discover bottom tab should appear in light theme")
        captureScreenshot(named: "08_iphone_light_discover")

        let libraryTab = app.buttons["breeze.tab.library"].firstMatch
        tapSafely(libraryTab, description: "Library bottom tab (light)")
        let librarySettingsButton = app.buttons["breeze.library.settings"].firstMatch
        XCTAssertTrue(librarySettingsButton.waitForExistence(timeout: 10), "Library settings button should appear in light theme")
        captureScreenshot(named: "09_iphone_light_library")

        tapSafely(librarySettingsButton, description: "Library settings button (light)")
        waitForSettingsScreen(in: app)
        captureScreenshot(named: "10_iphone_light_settings")
        dismissSettings(in: app)

        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: - 3. iPad Landscape Dual-Pane Adaptive Layout Showcase

    @MainActor
    func testIPadLandscapeDualPaneFlow() throws {
        try XCTSkipUnless(
            UIDevice.current.userInterfaceIdiom == .pad,
            "Dual-pane adaptive layout smoke flow runs on iPad Simulator."
        )

        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchBreezeApp(theme: "dark", seedDemoPlayer: true)
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 0.6)

        // Verify both Discover (left pane) and Library (right pane) are mounted simultaneously
        let discoverSearchButton = app.buttons["breeze.discover.search"].firstMatch
        let librarySettingsButton = app.buttons["breeze.library.settings"].firstMatch
        XCTAssertTrue(discoverSearchButton.waitForExistence(timeout: 15), "Left Discover pane search bar should be visible on iPad landscape")
        XCTAssertTrue(librarySettingsButton.waitForExistence(timeout: 10), "Right Library pane settings button should be visible on iPad landscape")
        captureScreenshot(named: "11_ipad_landscape_dark_dual_pane")

        // Open adaptive Master-Detail Settings on iPad
        tapSafely(librarySettingsButton, description: "iPad Library settings button")
        waitForSettingsScreen(in: app)
        captureScreenshot(named: "12_ipad_landscape_dark_settings_split")
        dismissSettings(in: app)

        // Open iPad landscape side-by-side NowPlaying stage
        let miniPlayerTitle = app.descendants(matching: .any)["breeze.miniplayer.title"].firstMatch
        tapSafely(miniPlayerTitle, description: "iPad MiniPlayerBar song title")
        let playerDismissButton = app.buttons["breeze.player.dismiss"].firstMatch
        XCTAssertTrue(playerDismissButton.waitForExistence(timeout: 10), "iPad landscape NowPlaying dismiss button should appear")
        captureScreenshot(named: "13_ipad_landscape_dark_now_playing")
        tapSafely(playerDismissButton, description: "iPad landscape NowPlaying dismiss button")

        // Relaunch in Light Watercolor theme to verify iPad dual-pane light rendering
        app.terminate()
        let lightApp = launchBreezeApp(theme: "light", seedDemoPlayer: true)
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(
            lightApp.buttons["breeze.library.settings"].firstMatch.waitForExistence(timeout: 15),
            "iPad dual-pane light home should render cleanly"
        )
        captureScreenshot(named: "14_ipad_landscape_light_dual_pane")
        XCTAssertEqual(lightApp.state, .runningForeground)
    }

    // MARK: - Helpers

    @MainActor
    private func launchBreezeApp(theme: String, seedDemoPlayer: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        var args = ["-BreezeUITestMode", "-BreezeUITestTheme", theme]
        if seedDemoPlayer {
            args.append("-BreezeUITestSeedDemoPlayer")
        }
        app.launchArguments = args
        app.launch()
        return app
    }

    @MainActor
    private func tapSafely(_ element: XCUIElement, description: String, timeout: TimeInterval = 12) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Expected '\(description)' to exist before tapping")
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    @MainActor
    private func waitForSettingsScreen(in app: XCUIApplication) {
        let doneButton = app.buttons["breeze.settings.done"].firstMatch
        let closeButton = app.buttons["breeze.settings.close"].firstMatch
        let appearanceRow = app.buttons["breeze.settings.category.appearance"].firstMatch
        let settingsNav = app.navigationBars["设置"].firstMatch
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if doneButton.exists || closeButton.exists || appearanceRow.exists || settingsNav.exists {
                return
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("Expected Settings screen to appear within 15s")
    }

    @MainActor
    private func dismissSettings(in app: XCUIApplication) {
        let doneButton = app.buttons["breeze.settings.done"].firstMatch
        if doneButton.waitForExistence(timeout: 3) {
            tapSafely(doneButton, description: "Settings Done button", timeout: 3)
            return
        }
        let closeButton = app.buttons["breeze.settings.close"].firstMatch
        if closeButton.waitForExistence(timeout: 3) {
            tapSafely(closeButton, description: "Settings Close button", timeout: 3)
            return
        }
        let fallbackBack = app.navigationBars.buttons.element(boundBy: 0)
        if fallbackBack.waitForExistence(timeout: 3) {
            tapSafely(fallbackBack, description: "Fallback Settings Back button", timeout: 3)
        }
    }

    @MainActor
    private func captureScreenshot(named name: String) {
        // Allow SwiftUI spring transitions and frosted surfaces to finish settling
        Thread.sleep(forTimeInterval: 0.85)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(name).png"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
