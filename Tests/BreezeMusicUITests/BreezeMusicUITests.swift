import UIKit
import XCTest

/// Automated cold-start UI smoke & multi-screen visual acceptance suite for BreezeMusic-iOS.
///
/// Launches the real app with `-BreezeUITestMode` and deterministic offline preview state
/// (`-BreezeUITestSeedDemoPlayer`) so CI can verify core navigation flows, secondary detail pages,
/// live bilingual switching, and export 29 full-resolution PNG screenshots across iPhone (Dark &
/// Light) and iPad (Landscape Dual-Pane & Portrait Side Nav) without requiring a physical device.
final class BreezeMusicUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    override func tearDown() async throws {
        XCUIApplication().terminate()
        try await super.tearDown()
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
        assertExistsOrCaptureDiagnostic(
            discoverTab,
            timeout: 15,
            failureScreenshotName: "failure_iphone_dark_cold_launch",
            message: "Discover bottom tab should appear after cold launch"
        )
        captureScreenshot(named: "01_iphone_dark_discover")

        // 1b. Discover Secondary Pages (P3: Daily Recommend, New Song Express, Rank Square, Radio Square, Inspiration Playlists)
        let dailyBanner = app.descendants(matching: .any)["breeze.discover.dailyBanner"].firstMatch
        XCTAssertTrue(dailyBanner.waitForExistence(timeout: 10), "Daily Recommend hero banner should appear")
        dailyBanner.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.50)).tap()
        let dailyBackButton = app.buttons["breeze.daily.back"].firstMatch
        XCTAssertTrue(dailyBackButton.waitForExistence(timeout: 10), "DailyRecommendView back button should appear")
        captureScreenshot(named: "20_iphone_dark_daily_recommend")
        // Verify restored iOS native left-edge interactive swipe-back gesture on hidden-nav-bar detail pages (I0)
        performLeftEdgeSwipeBack(in: app, expectingToReveal: discoverTab)
        XCTAssertTrue(
            discoverTab.waitForExistence(timeout: 8),
            "Native iOS left-edge swipe-back should pop DailyRecommendView back to Discover"
        )

        let newSongsMore = app.buttons["breeze.discover.newSongs.more"].firstMatch
        scrollIntoSafeTapZoneAndTap(newSongsMore, in: app, description: "Discover New Song Express More button")
        let newSongBackButton = app.buttons["breeze.newsong.back"].firstMatch
        XCTAssertTrue(newSongBackButton.waitForExistence(timeout: 10), "NewSongExpressView back button should appear")
        XCTAssertFalse(
            app.buttons["breeze.newsong.scrollToTop"].exists,
            "NewSongExpressView floating scroll-to-top button must remain hidden at scroll top (I0)"
        )
        captureScreenshot(named: "21_iphone_dark_new_song_express")
        tapSafely(newSongBackButton, description: "NewSongExpressView back button")
        XCTAssertTrue(discoverTab.waitForExistence(timeout: 10), "Discover tab should return after New Song Express")

        let ranksMore = app.buttons["breeze.discover.ranks.more"].firstMatch
        scrollIntoSafeTapZoneAndTap(ranksMore, in: app, description: "Discover Top Ranks More button")
        let rankBackButton = app.buttons["breeze.rank.back"].firstMatch
        XCTAssertTrue(rankBackButton.waitForExistence(timeout: 10), "RankSquareAndDetailView back button should appear")
        captureScreenshot(named: "22_iphone_dark_rank_square")
        tapSafely(rankBackButton, description: "RankSquareAndDetailView back button")
        XCTAssertTrue(discoverTab.waitForExistence(timeout: 10), "Discover tab should return after Rank Square")

        let radioMore = app.buttons["breeze.discover.radio.more"].firstMatch
        scrollIntoSafeTapZoneAndTap(radioMore, in: app, description: "Discover Radio Square More button")
        let radioBackButton = app.buttons["breeze.radio.back"].firstMatch
        XCTAssertTrue(radioBackButton.waitForExistence(timeout: 10), "RadioSquareView back button should appear")
        captureScreenshot(named: "23_iphone_dark_radio_square")
        tapSafely(radioBackButton, description: "RadioSquareView back button")
        XCTAssertTrue(discoverTab.waitForExistence(timeout: 10), "Discover tab should return after Radio Square")

        let inspirationMore = app.buttons["breeze.discover.inspiration.more"].firstMatch
        scrollIntoSafeTapZoneAndTap(inspirationMore, in: app, description: "Discover Inspiration Playlists More button")
        let inspirationBackButton = app.buttons["breeze.inspiration.back"].firstMatch
        XCTAssertTrue(inspirationBackButton.waitForExistence(timeout: 10), "InspirationPlaylistView back button should appear")
        captureScreenshot(named: "24_iphone_dark_inspiration_playlists")
        tapSafely(inspirationBackButton, description: "InspirationPlaylistView back button")
        XCTAssertTrue(discoverTab.waitForExistence(timeout: 10), "Discover tab should return after Inspiration Playlists")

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

        // 4. Open Settings screen, inspect Appearance subpage (P3), and dismiss
        XCTAssertTrue(librarySettingsButton.waitForExistence(timeout: 10), "Library screen should reappear after leaving search")
        tapSafely(librarySettingsButton, description: "Library settings button")
        waitForSettingsScreen(in: app)
        captureScreenshot(named: "04_iphone_dark_settings")

        let appearanceCategoryRow = app.buttons["breeze.settings.category.appearance"].firstMatch
        tapSafely(appearanceCategoryRow, description: "Settings Appearance category row (dark)")
        let settingsSubpageBack = app.buttons["breeze.settings.subpage.back"].firstMatch
        XCTAssertTrue(settingsSubpageBack.waitForExistence(timeout: 10), "SettingsAppearanceView back button should appear")
        let englishLanguageOption = app.descendants(matching: .any)["breeze.settings.language.en"].firstMatch
        XCTAssertTrue(englishLanguageOption.waitForExistence(timeout: 8), "In-app English language option should appear in Appearance settings")
        captureScreenshot(named: "26_iphone_dark_settings_appearance")
        tapSafely(settingsSubpageBack, description: "SettingsAppearanceView back button (dark)")
        waitForSettingsScreen(in: app)
        dismissSettings(in: app)
        XCTAssertTrue(librarySettingsButton.waitForExistence(timeout: 10), "Library screen should reappear after dismissing settings")
        Thread.sleep(forTimeInterval: 0.45)

        // 4b. Open Demo Playlist Detail from Library (P3: 8 offline Hi-Res demo tracks)
        let demoPlaylistRow = app.buttons["breeze.library.playlist.demo_created_1"].firstMatch
        scrollIntoSafeTapZoneAndTap(demoPlaylistRow, in: app, description: "Library demo created playlist row")
        let playlistBackButton = app.buttons["breeze.playlist.back"].firstMatch
        XCTAssertTrue(playlistBackButton.waitForExistence(timeout: 10), "PlaylistDetailView back button should appear")
        captureScreenshot(named: "25_iphone_dark_playlist_detail")
        tapSafely(playlistBackButton, description: "PlaylistDetailView back button")
        XCTAssertTrue(libraryTab.waitForExistence(timeout: 10), "Library tab should return after Playlist Detail")

        // 5. Expand MiniPlayerBar into full-screen NowPlayingSheet (Cover Stage)
        let miniPlayerTitle = app.descendants(matching: .any)["breeze.miniplayer.title"].firstMatch
        tapSafely(miniPlayerTitle, description: "MiniPlayerBar song title")
        let playerDismissButton = app.buttons["breeze.player.dismiss"].firstMatch
        XCTAssertTrue(playerDismissButton.waitForExistence(timeout: 10), "NowPlayingSheet dismiss button should appear")
        XCTAssertFalse(
            app.buttons["breeze.player.carmode"].exists,
            "Car Driving Mode pill must stay hidden in portrait top bar when unconnected"
        )
        captureScreenshot(named: "05_iphone_dark_now_playing_cover")

        // 6. Switch to Dedicated Karaoke Lyrics Page via Left-Aligned Lyric Preview
        let lyricPreview = app.descendants(matching: .any)["breeze.player.lyric.preview"].firstMatch
        tapSafely(lyricPreview, description: "NowPlaying left-aligned lyric preview")
        let lyricSettingsButton = app.buttons["breeze.player.lyric.settings"].firstMatch
        XCTAssertTrue(
            lyricSettingsButton.waitForExistence(timeout: 10),
            "DedicatedLyricView right-bottom settings button must appear after tapping lyric preview"
        )
        captureScreenshot(named: "06_iphone_dark_now_playing_lyrics")

        // Return from Dedicated Lyrics back to Cover Stage
        tapSafely(playerDismissButton, description: "Return from Dedicated Lyrics to Cover Stage")
        let queueButton = app.buttons["breeze.player.queue"].firstMatch
        XCTAssertTrue(queueButton.waitForExistence(timeout: 10), "Cover Stage transport controls should return")

        // 7. Capture Play Queue Sheet (P1)
        tapSafely(queueButton, description: "NowPlaying play queue button")
        let queueSheetClose = app.buttons["breeze.player.sheet.close"].firstMatch
        XCTAssertTrue(queueSheetClose.waitForExistence(timeout: 10), "PlayQueueSheet close button should appear")
        captureScreenshot(named: "16_iphone_dark_play_queue")
        tapSafely(queueSheetClose, description: "PlayQueueSheet close button")
        waitForDismissal(of: queueSheetClose)

        // 8. Capture 3-Tab Viper Audio Effect Workbench (P1)
        let audioEffectButton = app.buttons["breeze.player.audioEffect"].firstMatch
        tapWhenHittable(audioEffectButton, description: "NowPlaying Viper audio effect button")
        let audioEffectAbButton = app.buttons["breeze.audioEffect.ab"].firstMatch
        XCTAssertTrue(audioEffectAbButton.waitForExistence(timeout: 10), "AudioEffectWorkbenchView A/B button should appear")
        captureScreenshot(named: "17_iphone_dark_audio_effect")
        let audioEffectClose = app.buttons["breeze.player.sheet.close"].firstMatch
        tapSafely(audioEffectClose, description: "AudioEffectWorkbenchView close button")
        waitForDismissal(of: audioEffectAbButton)

        // 9. Capture Player More Sheet & Focus Pod Sheet (P1)
        let moreButton = app.buttons["breeze.player.more"].firstMatch
        tapWhenHittable(moreButton, description: "NowPlaying more control button")
        let moreCarModeTile = app.buttons["breeze.player.more.carmode"].firstMatch
        XCTAssertTrue(moreCarModeTile.waitForExistence(timeout: 10), "PlayerMoreControlSheet Car Mode tile should appear")
        captureScreenshot(named: "18_iphone_dark_player_more")

        let moreFocusPodTile = app.buttons["breeze.player.more.focuspod"].firstMatch
        tapSafely(moreFocusPodTile, description: "PlayerMoreControlSheet Focus Pod tile")
        let focusPodToggleButton = app.buttons["breeze.focuspod.toggle"].firstMatch
        XCTAssertTrue(focusPodToggleButton.waitForExistence(timeout: 12), "FocusPodSheet primary button should appear via chained transition")
        captureScreenshot(named: "19_iphone_dark_focus_pod")
        let focusPodClose = app.buttons["breeze.player.sheet.close"].firstMatch
        tapSafely(focusPodClose, description: "FocusPodSheet close button")
        waitForDismissal(of: focusPodToggleButton)

        // 10. Open non-intrusive Car Cabin Acoustics quick sheet over NowPlayingSheet (1:1 Android CarModeOverlays) and return cleanly to root shell
        tapWhenHittable(moreButton, description: "NowPlaying more control button for Car Cabin Acoustics")
        tapWhenHittable(moreCarModeTile, description: "Car Cabin Acoustics tile inside More Sheet")
        let carModeExitButton = app.buttons["breeze.carmode.exit"].firstMatch
        XCTAssertTrue(carModeExitButton.waitForExistence(timeout: 12), "Car Cabin Acoustics exit/restore button should appear over NowPlayingSheet")
        captureScreenshot(named: "07_iphone_dark_car_mode")

        tapSafely(carModeExitButton, description: "Exit Car Cabin Acoustics and restore everyday audio")
        waitForDismissal(of: carModeExitButton)
        XCTAssertTrue(playerDismissButton.waitForExistence(timeout: 10), "Flagship NowPlayingSheet should remain intact after exiting Car Cabin Acoustics")
        XCTAssertFalse(
            app.buttons["breeze.player.carmode"].exists,
            "Car Cabin top pill should disappear immediately after exiting car state"
        )
        tapWhenHittable(playerDismissButton, description: "Dismiss NowPlayingSheet back to Library")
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
        assertExistsOrCaptureDiagnostic(
            discoverTab,
            timeout: 15,
            failureScreenshotName: "failure_iphone_light_cold_launch",
            message: "Discover bottom tab should appear in light theme"
        )
        captureScreenshot(named: "08_iphone_light_discover")

        let libraryTab = app.buttons["breeze.tab.library"].firstMatch
        tapSafely(libraryTab, description: "Library bottom tab (light)")
        let librarySettingsButton = app.buttons["breeze.library.settings"].firstMatch
        XCTAssertTrue(librarySettingsButton.waitForExistence(timeout: 10), "Library settings button should appear in light theme")
        captureScreenshot(named: "09_iphone_light_library")

        // Light Search with FlowRow hot search tag cloud (P3)
        let librarySearchButton = app.buttons["breeze.library.search"].firstMatch
        tapSafely(librarySearchButton, description: "Library search button (light)")
        let searchBackButton = app.buttons["breeze.search.back"].firstMatch
        XCTAssertTrue(searchBackButton.waitForExistence(timeout: 10), "Search back button should appear in light theme")
        captureScreenshot(named: "27_iphone_light_search")
        tapSafely(searchBackButton, description: "Search back button (light)")
        XCTAssertTrue(librarySettingsButton.waitForExistence(timeout: 10), "Library screen should reappear after light search")

        // Light Settings root + Appearance subpage + Live Bilingual (ZH -> EN -> ZH) verification (P3)
        tapSafely(librarySettingsButton, description: "Library settings button (light)")
        waitForSettingsScreen(in: app)
        captureScreenshot(named: "10_iphone_light_settings")

        let appearanceCategoryRow = app.buttons["breeze.settings.category.appearance"].firstMatch
        tapSafely(appearanceCategoryRow, description: "Settings Appearance category row (light)")
        let settingsSubpageBack = app.buttons["breeze.settings.subpage.back"].firstMatch
        XCTAssertTrue(settingsSubpageBack.waitForExistence(timeout: 10), "SettingsAppearanceView back button should appear (light)")
        captureScreenshot(named: "28_iphone_light_settings_appearance")

        let englishLanguageOption = app.descendants(matching: .any)["breeze.settings.language.en"].firstMatch
        tapSafely(englishLanguageOption, description: "Settings English language option")
        let englishHeader = app.staticTexts["Appearance & Player Style"].firstMatch
        XCTAssertTrue(
            englishHeader.waitForExistence(timeout: 8),
            "Appearance settings title should live-switch to English immediately"
        )
        captureScreenshot(named: "29_iphone_light_settings_english")

        let chineseLanguageOption = app.descendants(matching: .any)["breeze.settings.language.zh"].firstMatch
        tapSafely(chineseLanguageOption, description: "Settings Chinese language option")
        let chineseHeader = app.staticTexts["外观与播放样式"].firstMatch
        XCTAssertTrue(
            chineseHeader.waitForExistence(timeout: 8),
            "Appearance settings title should live-switch back to Simplified Chinese"
        )

        tapSafely(settingsSubpageBack, description: "SettingsAppearanceView back button (light)")
        waitForSettingsScreen(in: app)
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

        // Verify iPad portrait left-edge floating vertical capsule navigation bar
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(
            lightApp.buttons["breeze.tab.discover"].firstMatch.waitForExistence(timeout: 12),
            "iPad portrait left floating navigation capsule should appear"
        )
        captureScreenshot(named: "15_ipad_portrait_light_side_nav")
        XCTAssertEqual(lightApp.state, .runningForeground)
    }

    @MainActor
    func testIPhoneSettingsSearchJumpAndWidgetStudioFlow() throws {
        try XCTSkipIf(
            UIDevice.current.userInterfaceIdiom == .pad,
            "Compact Settings inline search & Widget Studio smoke flow runs on iPhone Simulator."
        )

        XCUIDevice.shared.orientation = .portrait
        let app = launchBreezeApp(theme: "dark", seedDemoPlayer: true)

        let libraryTab = app.buttons["breeze.tab.library"].firstMatch
        XCTAssertTrue(libraryTab.waitForExistence(timeout: 15), "Library tab should appear")
        tapSafely(libraryTab, description: "Library tab for Settings search test")

        let librarySettingsButton = app.buttons["breeze.library.settings"].firstMatch
        tapSafely(librarySettingsButton, description: "Open Settings from Library")
        waitForSettingsScreen(in: app)

        // 1. Inline search for newly indexed Sleep Timer entry and jump directly to Playback Control
        let searchField = app.textFields["breeze.settings.searchField"].firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 8), "Settings inline search field should exist")
        searchField.tap()
        searchField.typeText("定时")

        let sleepTimerResult = app.buttons["breeze.settings.searchResult.sleep_timer"].firstMatch
        XCTAssertTrue(
            sleepTimerResult.waitForExistence(timeout: 8),
            "Searching '定时' must match sleep_timer in SettingsSearchCatalog"
        )
        tapSafely(sleepTimerResult, description: "Sleep Timer search result row")
        Thread.sleep(forTimeInterval: 0.55)

        // Pop back to Settings root via back chevron
        let backButton = app.buttons["返回"].firstMatch
        if backButton.waitForExistence(timeout: 5) {
            tapSafely(backButton, description: "Return from Playback Control to Settings")
        }
        waitForSettingsScreen(in: app)

        // Clear search query to inspect Widget Studio
        let clearSearch = app.buttons["清除搜索"].firstMatch
        if clearSearch.exists {
            tapSafely(clearSearch, description: "Clear settings search query")
        }

        let widgetsCategoryRow = app.buttons["breeze.settings.category.widgets"].firstMatch
        scrollIntoSafeTapZoneAndTap(widgetsCategoryRow, in: app, description: "Settings Widget Studio row")
        Thread.sleep(forTimeInterval: 0.55)
        XCTAssertEqual(app.state, .runningForeground)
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
    private func tapWhenHittable(_ element: XCUIElement, description: String, timeout: TimeInterval = 12) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Expected '\(description)' to exist before tapping")
        let deadline = Date().addingTimeInterval(min(timeout, 6))
        while !element.isHittable && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.15)
        }
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    @MainActor
    private func scrollIntoSafeTapZoneAndTap(
        _ element: XCUIElement,
        in app: XCUIApplication,
        description: String,
        maxSwipes: Int = 8
    ) {
        // Allow any preceding NavigationStack pop / sheet dismiss transition to settle before dragging.
        Thread.sleep(forTimeInterval: 0.35)
        let appFrame = app.frame
        let safeTop = max(112.0, appFrame.height * 0.14)
        let safeBottom = max(safeTop + 140.0, appFrame.height - 178.0)

        func isInSafeTapBand() -> Bool {
            guard element.exists else { return false }
            let frame = element.frame
            guard !frame.isEmpty else { return false }
            return frame.minY >= safeTop && frame.maxY <= safeBottom
        }

        for _ in 0 ..< maxSwipes {
            if isInSafeTapBand() && element.isHittable {
                break
            }
            if element.exists && !element.frame.isEmpty && element.frame.minY < safeTop {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
                start.press(forDuration: 0.04, thenDragTo: end)
            } else {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
                start.press(forDuration: 0.04, thenDragTo: end)
            }
            Thread.sleep(forTimeInterval: 0.42)
        }

        XCTAssertTrue(
            element.waitForExistence(timeout: 4),
            "Expected '\(description)' to exist after scrolling into safe tap zone"
        )
        if element.isHittable && isInSafeTapBand() {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    @MainActor
    private func performLeftEdgeSwipeBack(
        in app: XCUIApplication,
        expectingToReveal target: XCUIElement
    ) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.50))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.50))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.05)
        if target.waitForExistence(timeout: 4) {
            return
        }
        // Retry once with wider fast edge drag in case Simulator animation throttled the first drag
        let fastEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.50))
        start.press(forDuration: 0.03, thenDragTo: fastEnd, withVelocity: .fast, thenHoldForDuration: 0.05)
    }

    @MainActor
    private func waitForDismissal(of element: XCUIElement, timeout: TimeInterval = 6) {
        let deadline = Date().addingTimeInterval(timeout)
        while element.exists && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.15)
        }
        Thread.sleep(forTimeInterval: 0.30)
    }

    @MainActor
    private func waitForSettingsScreen(in app: XCUIApplication) {
        let appearanceRow = app.buttons["breeze.settings.category.appearance"].firstMatch
        let settingsNav = app.navigationBars["设置"].firstMatch
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if appearanceRow.exists || settingsNav.exists {
                return
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("Expected Settings screen to appear within 15s")
    }

    @MainActor
    private func dismissSettings(in app: XCUIApplication) {
        let doneButton = app.buttons["breeze.settings.done"].firstMatch
        if doneButton.exists {
            tapSafely(doneButton, description: "Settings Done button", timeout: 3)
            return
        }
        let closeButton = app.buttons["breeze.settings.close"].firstMatch
        if closeButton.exists {
            tapSafely(closeButton, description: "Settings Close button", timeout: 3)
            return
        }
        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        tapSafely(backButton, description: "Settings Navigation Back button", timeout: 5)
    }

    @MainActor
    private func assertExistsOrCaptureDiagnostic(
        _ element: XCUIElement,
        timeout: TimeInterval,
        failureScreenshotName: String,
        message: String
    ) {
        if element.waitForExistence(timeout: timeout) {
            return
        }
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(failureScreenshotName).png"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTFail(message)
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
