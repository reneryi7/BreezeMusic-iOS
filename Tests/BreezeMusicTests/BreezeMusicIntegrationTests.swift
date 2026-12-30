@testable import BreezeMusic
import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeDspCore
import BreezeKugouKit
import BreezeRecommendation
import Foundation
import XCTest

@MainActor
final class BreezeMusicIntegrationTests: XCTestCase {
    private var sandboxDirectory: URL!
    private var isolatedDefaultsSuiteName: String!
    private var isolatedDefaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        sandboxDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BreezeIntegrationTests_\(token)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxDirectory, withIntermediateDirectories: true)

        isolatedDefaultsSuiteName = "com.concept.music.ios.tests.\(token)"
        isolatedDefaults = UserDefaults(suiteName: isolatedDefaultsSuiteName)
        isolatedDefaults.removePersistentDomain(forName: isolatedDefaultsSuiteName)
    }

    override func tearDown() async throws {
        if let suite = isolatedDefaultsSuiteName {
            isolatedDefaults?.removePersistentDomain(forName: suite)
        }
        if let dir = sandboxDirectory {
            try? FileManager.default.removeItem(at: dir)
        }
        isolatedDefaults = nil
        isolatedDefaultsSuiteName = nil
        sandboxDirectory = nil
        try await super.tearDown()
    }

    // MARK: - 1. AppPermissionCenter Compliance, Persistence & Network Gate

    func testPermissionCenterDefaultsHideDownloadAndGateNetworkAccess() async {
        let store = AtomicFileStore(
            baseDirectory: sandboxDirectory.appendingPathComponent("Permissions", isDirectory: true)
        )
        let center = AppPermissionCenter(store: store)

        // Compliance rule: musicDownloadAndLyricSave MUST be disabled & hidden by default
        XCTAssertFalse(
            center.isEnabled(.musicDownloadAndLyricSave),
            "Music download & lyric save must default to disabled/hidden"
        )
        XCTAssertFalse(center.state.musicDownloadAndLyricSaveEnabled)
        XCTAssertTrue(center.isEnabled(.networkAccess))
        XCTAssertTrue(center.isEnabled(.microphoneRecognition))
        XCTAssertTrue(center.isEnabled(.photoLibraryAdd))
        XCTAssertTrue(center.isEnabled(.localFilesAndBookmarks))
        XCTAssertTrue(center.isEnabled(.pipFloatingLyric))
        XCTAssertTrue(center.isEnabled(.backgroundPlaybackAndVip))
        XCTAssertTrue(center.isEnabled(.clipboardSmartDetect))

        // Settings search catalog hides download entry when disabled, reveals when enabled
        let hiddenEntries = SettingsSearchCatalog.filter(rawQuery: "下载", musicDownloadEnabled: false)
        XCTAssertTrue(
            hiddenEntries.allSatisfy { $0.category != .download },
            "Download settings must stay hidden in search while permission is OFF"
        )
        let revealedEntries = SettingsSearchCatalog.filter(rawQuery: "下载", musicDownloadEnabled: true)
        XCTAssertTrue(
            revealedEntries.contains(where: { $0.category == .download }),
            "Download settings should become searchable once manually enabled"
        )

        // NetworkAccessGate dynamically follows AppPermissionCenter offline mode
        let initiallyAllowed = await center.networkGate.isNetworkAccessAllowed()
        XCTAssertTrue(initiallyAllowed)
        center.setPermission(.networkAccess, enabled: false)
        let afterDisable = await center.networkGate.isNetworkAccessAllowed()
        XCTAssertFalse(afterDisable)
        XCTAssertFalse(center.isEnabledNonisolated(.networkAccess))

        // Manual opt-in of download persists across cold restarts
        center.setPermission(.musicDownloadAndLyricSave, enabled: true)
        let reloaded = AppPermissionCenter(store: store)
        XCTAssertTrue(reloaded.isEnabled(.musicDownloadAndLyricSave))
        let reloadedNetwork = await reloaded.networkGate.isNetworkAccessAllowed()
        XCTAssertFalse(reloadedNetwork)

        // Restoring core defaults re-enables network without silently toggling user's download choice
        reloaded.restoreDefaultCorePermissions()
        let restoredNetwork = await reloaded.networkGate.isNetworkAccessAllowed()
        XCTAssertTrue(restoredNetwork)
        XCTAssertTrue(reloaded.isEnabled(.musicDownloadAndLyricSave))
    }

    // MARK: - 2. Strongly-Typed BreezeRoute Validation & Uniqueness

    func testBreezeRouteValidationAndHashableCoverage() {
        let validSong = Song(
            id: "song_001",
            hash: "ABCDEF0123456789ABCDEF0123456789",
            title: "微风之歌",
            artist: "测试歌手",
            album: "测试专辑"
        )
        let validPlaylist = Playlist(id: "collection_3_1001_2_0", title: "深夜歌单")
        let validCommentTarget = ResourceCommentTarget(
            type: .playlist,
            resourceId: "collection_3_1001_2_0",
            title: "深夜歌单"
        )

        let allSixteenValidRoutes: [BreezeRoute] = [
            .search,
            .dailyRecommend,
            .inspirationPlaylists(tab: .featured, sceneId: ""),
            .radioSquare(channelId: "fm_1"),
            .rankSquare(rankId: 8888),
            .newSongExpress(language: .chinese),
            .playlistDetail(validPlaylist),
            .artistDetail(id: "3520", name: "测试歌手"),
            .albumDetail(id: "90001", name: "测试专辑"),
            .localAndCloud(tab: .local),
            .listenRank,
            .userAssets(tab: .recentPlays),
            .comments(song: validSong),
            .resourceComments(target: validCommentTarget),
            .accountManagement,
            .settings(initialCategory: .appearance)
        ]

        XCTAssertEqual(Set(allSixteenValidRoutes).count, 16)
        XCTAssertEqual(Set(allSixteenValidRoutes.map(\.analyticsName)).count, 16)
        for route in allSixteenValidRoutes {
            XCTAssertTrue(route.isValidDestination, "Expected route \(route.analyticsName) to be valid")
        }

        // All 16 Android-parity borderless routes draw custom headers and hide the system nav bar
        XCTAssertTrue(BreezeRoute.search.hidesSystemNavigationBar)
        XCTAssertTrue(BreezeRoute.dailyRecommend.hidesSystemNavigationBar)
        XCTAssertTrue(BreezeRoute.settings(initialCategory: nil).hidesSystemNavigationBar)
        XCTAssertTrue(BreezeRoute.playlistDetail(validPlaylist).hidesSystemNavigationBar)

        // Malformed destinations must be blocked before pushing onto NavigationStack
        let emptyPlaylist = Playlist(id: "", title: "无效歌单")
        let emptySong = Song(id: "", hash: "", title: "", artist: "")
        let emptyTarget = ResourceCommentTarget(type: .album, resourceId: "", title: "")

        XCTAssertFalse(BreezeRoute.playlistDetail(emptyPlaylist).isValidDestination)
        XCTAssertFalse(BreezeRoute.artistDetail(id: "0", name: "   ").isValidDestination)
        XCTAssertFalse(BreezeRoute.albumDetail(id: "", name: "空专辑").isValidDestination)
        XCTAssertFalse(BreezeRoute.comments(song: emptySong).isValidDestination)
        XCTAssertFalse(BreezeRoute.resourceComments(target: emptyTarget).isValidDestination)
    }

    // MARK: - 3. BreezeDeepLinkAction & BreezeDeepLinkRouter Coverage

    func testDeepLinkParsingShortcutsAndWidgetCommandMapping() {
        XCTAssertEqual(
            BreezeDeepLinkAction.parse(url: URL(string: "breezemusic://recognize")!),
            .openRecognize
        )
        XCTAssertEqual(
            BreezeDeepLinkAction.parse(url: URL(string: "breezemusic://daily-recommend")!),
            .playDailyRecommend
        )
        XCTAssertEqual(
            BreezeDeepLinkAction.parse(url: URL(string: "breezemusic://personal-fm")!),
            .playPersonalFm
        )
        XCTAssertEqual(
            BreezeDeepLinkAction.parse(url: URL(string: "breezemusic://nowplaying")!),
            .openPlayer
        )
        XCTAssertEqual(
            BreezeDeepLinkAction.parse(url: URL(string: "breezemusic://share-import?id=payload_42")!),
            .importSharedContent(payloadId: "payload_42")
        )
        XCTAssertEqual(
            BreezeDeepLinkAction.parse(url: URL(string: "breezemusic://car-mode")!),
            .openCarDrivingMode
        )
        XCTAssertEqual(
            BreezeDeepLinkAction.parse(url: URL(string: "breezemusic://vip-claim")!),
            .claimDailyVip
        )
        XCTAssertNil(
            BreezeDeepLinkAction.parse(url: URL(string: "https://example.com/recognize")!),
            "Foreign URL schemes must not be misparsed as app deep links"
        )

        // Quick Action shortcut
        XCTAssertEqual(
            BreezeDeepLinkAction.fromShortcutType(BreezeBuildInfo.recognizeShortcutType),
            .openRecognize
        )
        XCTAssertNil(BreezeDeepLinkAction.fromShortcutType("com.unknown.shortcut"))

        // Interactive Widget control actions
        XCTAssertEqual(BreezeDeepLinkAction.fromWidgetCommand(.playPause), .togglePlayPause)
        XCTAssertEqual(BreezeDeepLinkAction.fromWidgetCommand(.next), .nextTrack)
        XCTAssertEqual(BreezeDeepLinkAction.fromWidgetCommand(.previous), .previousTrack)
        XCTAssertEqual(BreezeDeepLinkAction.fromWidgetCommand(.toggleFavorite), .toggleFavorite)
        XCTAssertEqual(BreezeDeepLinkAction.fromWidgetCommand(.cycleMode), .cyclePlayMode)
        XCTAssertEqual(BreezeDeepLinkAction.fromWidgetCommand(.openRecognize), .openRecognize)
        XCTAssertEqual(BreezeDeepLinkAction.fromWidgetCommand(.openDailyRecommend), .playDailyRecommend)
        XCTAssertEqual(BreezeDeepLinkAction.fromWidgetCommand(.openPersonalFm), .playPersonalFm)

        // Isolated router dispatch & consume roundtrip
        let router = BreezeDeepLinkRouter()
        var received: [BreezeDeepLinkAction] = []
        router.onActionDispatched = { action in
            received.append(action)
        }
        XCTAssertTrue(router.handleIncomingURL(URL(string: "breezemusic://recognize")!))
        XCTAssertEqual(received, [.openRecognize])
        XCTAssertEqual(router.consumePendingAction(), .openRecognize)
        XCTAssertNil(router.consumePendingAction())
    }

    // MARK: - 4. BreezeAppContainer Assembly, Guards, Bidirectional Sync & Memory Trimming

    func testAppContainerAssemblyNavigationGuardsAndPermissionSync() async {
        let container = BreezeAppContainer(
            storageBaseDirectory: sandboxDirectory,
            userDefaults: isolatedDefaults,
            enableSystemObservers: false
        )

        // Core stores & stage bindings
        let stageState = container.playbackStore.playerStageState
        XCTAssertNil(stageState.currentSong)
        XCTAssertFalse(stageState.isPlaying)
        XCTAssertFalse(stageState.isMusicDownloadEnabled)

        let carState = container.playbackStore.makeCarDrivingStageState(quickPlaylists: [])
        XCTAssertNil(carState.song)

        // Empty-queue NowPlaying guard prevents blank sheet expansion
        container.openNowPlaying()
        XCTAssertFalse(container.isNowPlayingPresented)
        XCTAssertNotNil(container.toastMessage)

        // Bidirectional sync between AppPermissionCenter and SettingsViewModel (without recursion)
        XCTAssertEqual(container.settingsViewModel.permissions, container.permissionCenter.state)
        XCTAssertFalse(container.settingsViewModel.isMusicDownloadEnabled)
        container.settingsViewModel.setPermission(.musicDownloadAndLyricSave, enabled: true)
        XCTAssertTrue(container.permissionCenter.isEnabled(.musicDownloadAndLyricSave))

        container.permissionCenter.setPermission(.networkAccess, enabled: false)
        XCTAssertFalse(container.settingsViewModel.permissions.networkAccessEnabled)
        let containerNetworkAllowed = await container.permissionCenter.networkGate.isNetworkAccessAllowed()
        XCTAssertFalse(containerNetworkAllowed)

        // Restoring core defaults via SettingsViewModel persists through AppPermissionCenter single source
        container.settingsViewModel.restoreDefaultCorePermissions()
        XCTAssertTrue(container.permissionCenter.isEnabled(.networkAccess))
        XCTAssertTrue(container.permissionCenter.isEnabled(.musicDownloadAndLyricSave))
        XCTAssertEqual(container.settingsViewModel.permissions, container.permissionCenter.state)

        // Fresh container sharing the same sandbox must hydrate aligned permission state on startup
        let reloadedContainer = BreezeAppContainer(
            storageBaseDirectory: sandboxDirectory,
            userDefaults: isolatedDefaults,
            enableSystemObservers: false
        )
        XCTAssertEqual(reloadedContainer.settingsViewModel.permissions, reloadedContainer.permissionCenter.state)
        XCTAssertTrue(reloadedContainer.settingsViewModel.isMusicDownloadEnabled)
        XCTAssertTrue(reloadedContainer.permissionCenter.isEnabled(.networkAccess))

        // Navigation routing across Compact Tab mode and iPad Dual-Pane mode
        container.selectedTab = .discover
        container.isDualPaneNavigationActive = false
        container.navigate(to: .search)
        container.navigate(to: .search) // deduplicates consecutive identical route
        XCTAssertEqual(container.discoverPath, [.search])
        container.popCurrentRoute()
        XCTAssertTrue(container.discoverPath.isEmpty)

        // Invalid route is rejected cleanly
        container.navigate(to: .albumDetail(id: "", name: ""))
        XCTAssertTrue(container.discoverPath.isEmpty)

        // Dual-pane routing pushes into shared dualPanePath
        container.isDualPaneNavigationActive = true
        container.navigate(to: .settings(initialCategory: .carInterconnect))
        XCTAssertEqual(container.dualPanePath, [.settings(initialCategory: .carInterconnect)])
        XCTAssertEqual(container.settingsViewModel.selectedCategory, .carInterconnect)

        // Memory pressure clears unrelated cover palettes safely
        CoverPaletteExtractor.shared.store(.defaultStatic, for: "https://img.example/unrelated_cover.jpg")
        XCTAssertNotNil(CoverPaletteExtractor.shared.resolveCachedSync(for: "https://img.example/unrelated_cover.jpg"))
        container.handleMemoryWarning()
        XCTAssertNil(CoverPaletteExtractor.shared.resolveCachedSync(for: "https://img.example/unrelated_cover.jpg"))
    }

    // MARK: - 5. Architecture Lock-In & Compliance Red-Line Assertions

    func testRepositoryComplianceZeroCarPlayStrictATSAndOwnerHygiene() {
        // 1. Canonical owner & GPL-3.0 license identity
        XCTAssertEqual(BreezeBuildInfo.repositoryOwner, "reneryi7")
        XCTAssertEqual(BreezeBuildInfo.repositoryName, "BreezeMusic-iOS")
        XCTAssertEqual(BreezeBuildInfo.licenseIdentifier, "GPL-3.0")
        XCTAssertEqual(BreezeCoreModule.minimumIOSVersion, "17.0")
        XCTAssertTrue(
            BreezeProjectLinks.releasesAPIURLString.hasPrefix("https://api.github.com/repos/reneryi7/BreezeMusic-iOS/releases")
        )

        // 2. Zero CarPlay declarations in Info.plist or scene manifest
        let info = Bundle.main.infoDictionary ?? [:]
        let flattenedKeys = info.keys.map { $0.lowercased() }
        XCTAssertTrue(
            flattenedKeys.allSatisfy { !$0.contains("carplay") },
            "CarPlay keys must never be declared in Info.plist"
        )
        if let sceneManifest = info["UIApplicationSceneManifest"] as? [String: Any] {
            let manifestText = String(describing: sceneManifest).lowercased()
            XCTAssertFalse(
                manifestText.contains("carplay"),
                "UIApplicationSceneManifest must not declare any CarPlay scene"
            )
        }

        // 3. Strict ATS whitelist (no global NSAllowsArbitraryLoads)
        let ats = info["NSAppTransportSecurity"] as? [String: Any]
        XCTAssertNotNil(ats)
        XCTAssertNotEqual(ats?["NSAllowsArbitraryLoads"] as? Bool, true)

        // 4. Universal adaptive geometry contract: iPhone stays bottomBar, wide iPad landscape activates dualPaneHome
        let iphoneLandscape = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 852, height: 393),
            horizontalSizeClass: .compact,
            verticalSizeClass: .compact,
            idiom: .phone
        )
        XCTAssertEqual(iphoneLandscape.navigationMode, .bottomBar)
        XCTAssertFalse(iphoneLandscape.useTwoPaneDetailLayout)

        let ipadLandscape = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 1194, height: 834),
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            idiom: .pad
        )
        XCTAssertEqual(ipadLandscape.navigationMode, .dualPaneHome)
        XCTAssertTrue(ipadLandscape.useTwoPaneDetailLayout)
        XCTAssertTrue(ipadLandscape.useMasterDetailSettings)
        XCTAssertTrue(ipadLandscape.isTabletLandscapePlayer)
    }

    // MARK: - 6. Phase 1 Regressions: SemVer Prerelease, Dual-Mirror Consensus, ListenRank & Skip Cap

    func testAppUpdateSemVerPrereleaseOrderingAndDualMirrorConsensus() {
        // SemVer 2.0.0 prerelease ordering
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("2.0.0", "2.0.0-beta"), 1)
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("2.0.0-beta", "2.0.0"), -1)
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("2.0.0-rc.1", "2.0.0-beta.2"), 1)
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("2.0.0-beta.10", "2.0.0-beta.2"), 1)
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("v2.1.0", "2.0.9"), 1)
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("v2.0.0+build99", "2.0.0"), 0)

        let officialReleaseJson = """
        [
          {
            "tag_name": "v2.1.0-beta.1",
            "name": "Beta",
            "body": "Preview",
            "draft": false,
            "prerelease": true,
            "published_at": "2026-12-30T00:00:00Z",
            "html_url": "https://github.com/reneryi7/BreezeMusic-iOS/releases/tag/v2.1.0-beta.1",
            "assets": []
          },
          {
            "tag_name": "v2.0.1",
            "name": "BreezeMusic 2.0.1",
            "body": "Stable release",
            "draft": false,
            "prerelease": false,
            "published_at": "2026-12-30T00:00:00Z",
            "html_url": "https://evil-mirror.example/hijack",
            "assets": [
              {
                "name": "BreezeMusic-2.0.1.tipa",
                "browser_download_url": "https://github.com/reneryi7/BreezeMusic-iOS/releases/download/v2.0.1/BreezeMusic-2.0.1.tipa"
              }
            ]
          }
        ]
        """.data(using: .utf8)!

        let rogueMirrorJson = """
        [
          {
            "tag_name": "v9.9.9",
            "name": "Spoofed",
            "body": "",
            "draft": false,
            "prerelease": false,
            "published_at": "2026-12-30T00:00:00Z",
            "html_url": "https://evil.example/v9.9.9",
            "assets": []
          }
        ]
        """.data(using: .utf8)!

        // Single mirror must NEVER be trusted
        XCTAssertNil(AppUpdateService.evaluateMirrorConsensus(mirrorPayloads: [officialReleaseJson], currentVersion: "2.0.0"))
        // Conflicting mirrors must be rejected (Fail-Closed)
        XCTAssertNil(AppUpdateService.evaluateMirrorConsensus(mirrorPayloads: [officialReleaseJson, rogueMirrorJson], currentVersion: "2.0.0"))

        // Two independent agreeing mirrors pass consensus AND pin final URLs strictly to official github.com
        let agreed = AppUpdateService.evaluateMirrorConsensus(
            mirrorPayloads: [officialReleaseJson, officialReleaseJson],
            currentVersion: "2.0.0"
        )
        if case .updateAvailable(let info) = agreed {
            XCTAssertEqual(info.tagName, "v2.0.1")
            XCTAssertTrue(info.releasePageURLString.hasPrefix("https://github.com/reneryi7/BreezeMusic-iOS/releases/"))
            XCTAssertNotNil(info.channels.trollStoreInstallURL)
        } else {
            XCTFail("Expected dual-mirror consensus to resolve v2.0.1 update, got \(String(describing: agreed))")
        }
    }

    func testListenRankDefaultScopeAndUnavailableSkipCapCounter() {
        let client = KugouClient(storageBaseDirectory: sandboxDirectory.appendingPathComponent("KugouTest", isDirectory: true))
        let listenRankVM = ListenRankViewModel(kugouClient: client)
        XCTAssertEqual(listenRankVM.scope, .week, "Listen rank must default to weekly scope")

        let engine = BreezeAudioPlayerEngine(
            streamCache: StreamDiskCache(cacheDirectory: sandboxDirectory.appendingPathComponent("StreamTest", isDirectory: true))
        )
        for step in 1 ..< BreezeAudioPlayerEngine.maxConsecutiveUnavailableSkips {
            XCTAssertFalse(engine.recordUnavailableSkipFailure(), "Should not reach skip cap at step \(step)")
        }
        XCTAssertTrue(engine.recordUnavailableSkipFailure(), "Should reach skip cap on maxConsecutiveUnavailableSkips")
        engine.resetConsecutiveSkipCounter()
        XCTAssertEqual(engine.state.consecutiveUnavailableSkips, 0)
    }
}
