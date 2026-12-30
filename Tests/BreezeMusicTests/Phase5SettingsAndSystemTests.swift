@testable import BreezeMusic
import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeKugouKit
import Foundation
import XCTest

@MainActor
final class Phase5SettingsAndSystemTests: XCTestCase {
    private var sandboxDirectory: URL!
    private var isolatedDefaultsSuiteName: String!
    private var isolatedDefaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        sandboxDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BreezePhase5Tests_\(token)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxDirectory, withIntermediateDirectories: true)

        isolatedDefaultsSuiteName = "com.concept.music.ios.phase5.tests.\(token)"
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

    // MARK: - 1. AppUpdateService SemVer, Payload Safety & Dual-Mirror Quorum

    func testAppUpdateServiceSemVerAndPrereleaseOrdering() {
        XCTAssertEqual(AppUpdateService.normalizeVersionString("v2.1.0-beta.1+42"), "2.1.0")
        XCTAssertEqual(AppUpdateService.normalizeVersionString("V2.0.0"), "2.0.0")

        // SemVer 2.0.0: stable beats prerelease of same core version
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("2.0.0", "2.0.0-beta"), 1)
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("2.0.0-beta", "2.0.0"), -1)
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("v2.0.0", "2.0.0"), 0)

        // SemVer 2.0.0 prerelease identifier precedence
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("2.0.0-beta.2", "2.0.0-beta.1"), 1)
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("2.0.0-alpha.beta", "2.0.0-alpha.1"), 1)
        XCTAssertEqual(AppUpdateService.compareSemanticVersions("2.1.0", "2.0.9"), 1)
    }

    func testAppUpdateServiceEvaluatePayloadFiltersDraftPrereleaseAndPinsOfficialHost() throws {
        let validSha = String(repeating: "a", count: 64)
        let json = """
        [
          {
            "tag_name": "v2.5.0-rc.1",
            "name": "RC Build",
            "body": "prerelease",
            "draft": false,
            "prerelease": true,
            "published_at": "2026-12-28T10:00:00Z",
            "html_url": "https://github.com/reneryi7/BreezeMusic-iOS/releases/tag/v2.5.0-rc.1",
            "assets": []
          },
          {
            "tag_name": "v2.4.0",
            "name": "Draft Release",
            "body": "draft",
            "draft": true,
            "prerelease": false,
            "published_at": "2026-12-27T10:00:00Z",
            "html_url": "https://github.com/reneryi7/BreezeMusic-iOS/releases/tag/v2.4.0",
            "assets": []
          },
          {
            "tag_name": "v2.1.0",
            "name": "微风音乐 v2.1.0",
            "body": "SHA-256 (.tipa): `\(validSha)`",
            "draft": false,
            "prerelease": false,
            "published_at": "2026-12-29T08:00:00Z",
            "html_url": "https://evil.example.com/fake",
            "assets": [
              {
                "name": "BreezeMusic-v2.1.0.tipa",
                "browser_download_url": "https://github.com/reneryi7/BreezeMusic-iOS/releases/download/v2.1.0/BreezeMusic-v2.1.0.tipa"
              },
              {
                "name": "BreezeMusic-v2.1.0.ipa",
                "browser_download_url": "https://evil.example.com/hijack.ipa"
              }
            ]
          }
        ]
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let state = AppUpdateService.evaluateReleasesPayload(data: data, currentVersion: "2.0.0")

        guard case .updateAvailable(let info) = state else {
            return XCTFail("Expected .updateAvailable for stable v2.1.0, got \(state)")
        }
        XCTAssertEqual(info.tagName, "v2.1.0")
        XCTAssertEqual(info.normalizedVersion, "2.1.0")
        XCTAssertTrue(info.releasePageURLString.hasPrefix("https://github.com/reneryi7/BreezeMusic-iOS/releases"))
        XCTAssertEqual(info.channels.sha256Tipa, validSha)
        XCTAssertNotNil(info.channels.trollStoreInstallURL)
        // Hijacked non-official IPA host must be rejected (no /releases/download/ URL retained)
        XCTAssertNil(info.channels.ipaAssetURL)
    }

    func testAppUpdateServiceDualMirrorConsensusRequiresQuorum() throws {
        let payload21 = try XCTUnwrap("""
        [{"tag_name":"v2.1.0","name":"v2.1.0","body":"ok","draft":false,"prerelease":false,"published_at":"2026-12-29T00:00:00Z","html_url":"https://github.com/reneryi7/BreezeMusic-iOS/releases/tag/v2.1.0","assets":[]}]
        """.data(using: .utf8))
        let payload22 = try XCTUnwrap("""
        [{"tag_name":"v2.2.0","name":"v2.2.0","body":"conflict","draft":false,"prerelease":false,"published_at":"2026-12-29T00:00:00Z","html_url":"https://github.com/reneryi7/BreezeMusic-iOS/releases/tag/v2.2.0","assets":[]}]
        """.data(using: .utf8))

        // Single mirror is insufficient
        XCTAssertNil(AppUpdateService.evaluateMirrorConsensus(mirrorPayloads: [payload21], currentVersion: "2.0.0"))
        // Disagreeing mirrors fail consensus
        XCTAssertNil(AppUpdateService.evaluateMirrorConsensus(mirrorPayloads: [payload21, payload22], currentVersion: "2.0.0"))
        // 2 agreeing mirrors succeed
        let agreed = AppUpdateService.evaluateMirrorConsensus(mirrorPayloads: [payload21, payload21], currentVersion: "2.0.0")
        guard case .updateAvailable(let info)? = agreed else {
            return XCTFail("Expected quorum updateAvailable for agreeing mirrors")
        }
        XCTAssertEqual(info.tagName, "v2.1.0")
    }

    // MARK: - 2. SettingsSearchCatalog Coverage, Bilingual Titles & Section Anchors

    func testSettingsSearchCatalogPhase5CoverageBilingualAndSectionIds() {
        // Every catalog entry must define English copy & a valid section anchor
        for entry in SettingsSearchCatalog.allEntries {
            XCTAssertFalse(entry.titleEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing titleEn for \(entry.id)")
            XCTAssertFalse(entry.subtitleEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing subtitleEn for \(entry.id)")
            XCTAssertFalse((entry.sectionId ?? "").isEmpty, "Missing sectionId for \(entry.id)")
        }

        // Verify all Phase 5 newly wired entries are searchable in both CN and EN
        let expectedHits: [(query: String, expectedId: String)] = [
            ("定时", "sleep_timer"),
            ("sleep timer", "sleep_timer"),
            ("倍速", "playback_speed_pitch"),
            ("pitch", "playback_speed_pitch"),
            ("USB DAC", "usb_dac_direct"),
            ("卷积", "official_effects_convolver"),
            ("夜间", "night_loudness_compensation"),
            ("译文字号", "lyric_translation_scale"),
            ("手动切歌", "manual_skip_crossfade"),
            ("播停淡变", "fade_on_play_pause")
        ]

        for item in expectedHits {
            let matches = SettingsSearchCatalog.filter(rawQuery: item.query, musicDownloadEnabled: false)
            XCTAssertTrue(
                matches.contains(where: { $0.id == item.expectedId }),
                "Expected query '\(item.query)' to match entry '\(item.expectedId)'"
            )
        }

        // PiP search copy must reflect real 30fps engine cadence, not 60fps
        let pipEntry = SettingsSearchCatalog.allEntries.first(where: { $0.id == "pip_floating_lyric" })
        XCTAssertNotNil(pipEntry)
        XCTAssertTrue(pipEntry?.subtitle.contains("30fps") == true)
        XCTAssertFalse(pipEntry?.subtitle.contains("60fps") == true)
    }

    func testSettingsPlaybackPreferencesBackwardCompatibleDecoding() throws {
        // Legacy persisted JSON missing Phase 5 fields (`fadeOnPlayPauseEnabled`, `nightLoudnessCompensationEnabled`)
        let legacyJSON = """
        {
          "defaultOnlineQuality": "lossless",
          "cellularDataSaverEnabled": true,
          "cellularMaxQuality": "high",
          "volumeNormalizationEnabled": true,
          "antiClipEnabled": true,
          "crossfadeSeconds": 4,
          "autoResumeOnLaunch": false,
          "climaxPreviewEnabled": false,
          "audioFocusMode": "exclusive",
          "pauseOnHeadphoneUnplug": true,
          "avrcpLockScreenLyricEnabled": true,
          "localCloudDefaultTab": "local",
          "localMissingLyricOnlineFillEnabled": true
        }
        """
        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(SettingsPlaybackPreferences.self, from: data)
        XCTAssertEqual(decoded.crossfadeSeconds, 4)
        XCTAssertFalse(decoded.autoResumeOnLaunch)
        XCTAssertTrue(decoded.fadeOnPlayPauseEnabled)
        XCTAssertFalse(decoded.nightLoudnessCompensationEnabled)
        XCTAssertFalse(decoded.manualSkipCrossfadeEnabled)
        XCTAssertFalse(decoded.usbDirectAudioEnabled)
    }

    // MARK: - 3. BreezeLanguageManager Persistence & WidgetKit Sync Hook

    func testBreezeLanguageManagerPersistenceAndWidgetCallback() {
        let manager = BreezeLanguageManager(userDefaults: isolatedDefaults)
        var widgetReloadInvocations = 0
        manager.onLanguageChangedForWidgets = {
            widgetReloadInvocations += 1
        }

        manager.languageMode = .english
        XCTAssertTrue(manager.isEnglish)
        XCTAssertEqual(manager.text("设置", "Settings"), "Settings")
        XCTAssertEqual(breezeText("播放", "Play", isEnglish: manager.isEnglish), "Play")
        XCTAssertEqual(widgetReloadInvocations, 1)
        XCTAssertEqual(BreezeLanguageManager.readSharedLanguageMode(userDefaults: isolatedDefaults), .english)

        // Setting same value must not redundantly reload widgets
        manager.languageMode = .english
        XCTAssertEqual(widgetReloadInvocations, 1)

        manager.languageMode = .chinese
        XCTAssertFalse(manager.isEnglish)
        XCTAssertEqual(manager.text("设置", "Settings"), "设置")
        XCTAssertEqual(widgetReloadInvocations, 2)
        XCTAssertEqual(BreezeLanguageManager.readSharedLanguageMode(userDefaults: isolatedDefaults), .chinese)
    }

    // MARK: - 4. Unified BreezeAdaptiveLayoutInfo Breakpoints

    func testAdaptiveLayoutInfoUnifiedBreakpoints() {
        let phonePortrait = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 393, height: 852),
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            idiom: .phone
        )
        XCTAssertFalse(phonePortrait.isLargeScreenDevice)
        XCTAssertEqual(phonePortrait.navigationMode, .bottomBar)
        XCTAssertFalse(phonePortrait.useWideStandaloneDiscover)
        XCTAssertFalse(phonePortrait.useMasterDetailSettings)

        // iPad Portrait (820×1180): standalone Discover >= 680pt -> useWideStandaloneDiscover = true
        let ipadPortrait = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 820, height: 1180),
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            idiom: .pad
        )
        XCTAssertTrue(ipadPortrait.isLargeScreenDevice)
        XCTAssertEqual(ipadPortrait.navigationMode, .bottomBar)
        XCTAssertTrue(ipadPortrait.useWideStandaloneDiscover)
        XCTAssertTrue(ipadPortrait.useTwoColumnSongOrCardGrid)
        XCTAssertFalse(ipadPortrait.useMasterDetailSettings)

        // iPad Landscape (1194×834): dualPaneHome -> useWideStandaloneDiscover = false, masterDetail = true
        let ipadLandscape = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 1194, height: 834),
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            idiom: .pad
        )
        XCTAssertEqual(ipadLandscape.navigationMode, .dualPaneHome)
        XCTAssertFalse(ipadLandscape.useWideStandaloneDiscover)
        XCTAssertTrue(ipadLandscape.useMasterDetailSettings)
        XCTAssertTrue(ipadLandscape.useTwoPaneDetailLayout)
        XCTAssertTrue(ipadLandscape.isTabletLandscapePlayer)

        // iPad Narrow Split View (420×834)
        let ipadNarrowSplit = BreezeAdaptiveLayoutInfo.compute(
            windowSize: CGSize(width: 420, height: 834),
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            idiom: .pad
        )
        XCTAssertEqual(ipadNarrowSplit.navigationMode, .bottomBar)
        XCTAssertFalse(ipadNarrowSplit.useWideStandaloneDiscover)
        XCTAssertFalse(ipadNarrowSplit.useTwoColumnSongOrCardGrid)
    }

    // MARK: - 5. PiP Floating Lyric Layout Planner

    func testPipLyricLayoutPlannerVisualUnitsAndWordPreservingSplit() {
        XCTAssertEqual(PipLyricLayoutPlanner.estimateVisualCharUnits("微风"), 2.0, accuracy: 0.01)
        XCTAssertEqual(PipLyricLayoutPlanner.estimateVisualCharUnits("AB"), 1.12, accuracy: 0.01)

        let words: [LyricWord] = [
            LyricWord(startTimeMs: 0, durationMs: 300, text: "这一路上"),
            LyricWord(startTimeMs: 300, durationMs: 300, text: "走走停停，"),
            LyricWord(startTimeMs: 600, durationMs: 300, text: "顺着少年"),
            LyricWord(startTimeMs: 900, durationMs: 400, text: "漂流的痕迹")
        ]
        let longLine = LyricLine(
            startTimeMs: 0,
            durationMs: 1300,
            text: "这一路上走走停停，顺着少年漂流的痕迹",
            words: words
        )
        let (firstRow, secondRow) = PipLyricLayoutPlanner.splitLongLyricLineIntoTwoRows(
            longLine,
            maxVisualUnitsPerLine: 11.0
        )

        XCTAssertFalse(firstRow.text.isEmpty)
        XCTAssertFalse(secondRow.text.isEmpty)
        XCTAssertEqual(firstRow.words.count + secondRow.words.count, words.count)
        // Comma must stay attached to row 1, never orphaned at row 2 start
        XCTAssertFalse(secondRow.text.hasPrefix("，"))
        XCTAssertEqual(firstRow.startTimeMs, 0)
        XCTAssertGreaterThanOrEqual(secondRow.startTimeMs, firstRow.startTimeMs)
    }

    // MARK: - 6. LiveActivityLyricsManager & VipBackgroundScheduler Contracts

    func testLiveActivityLyricsManagerDefaultOffAndThrottleConstants() {
        XCTAssertEqual(LiveActivityLyricsManager.minimumLineUpdateIntervalSeconds, 3.5, accuracy: 0.001)
        XCTAssertEqual(LiveActivityLyricsManager.pauseAutoEndDelaySeconds, 90.0, accuracy: 0.001)
    }

    func testVipBackgroundSchedulerGuideAndChinaDateKey() {
        XCTAssertEqual(VipBackgroundScheduler.shortcutAutomationGuide.count, 3)
        XCTAssertEqual(VipBackgroundScheduler.shortcutAutomationGuide.map(\.id), [1, 2, 3])
        XCTAssertEqual(VipBackgroundScheduler.refreshIntervalSeconds, 6 * 60 * 60, accuracy: 0.1)

        // 2026-12-30 16:30:00 UTC == 2026-12-31 00:30:00 Asia/Shanghai
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.hour = 16
        comps.minute = 30
        let utcDate = comps.date!
        XCTAssertEqual(VipBackgroundScheduler.chinaTodayDateKey(date: utcDate), "2026-12-31")
    }

    // MARK: - 7. BreezeAppGroupBridge Interactive Intent Await Lifecycle

    func testAppGroupBridgePendingCommandAwaitLifecycle() {
        let store = AtomicFileStore(
            baseDirectory: sandboxDirectory.appendingPathComponent("AppGroupBridge", isDirectory: true)
        )
        let bridge = BreezeAppGroupBridge(
            appGroupIdentifier: "group.com.concept.music.ios.test",
            customStore: store,
            userDefaults: isolatedDefaults
        )

        let initialSnapshot = WidgetPlaybackSnapshot(
            songId: "track_1",
            title: "起风了",
            artist: "买辣椒也用券",
            isPlaying: false,
            isFavorite: false,
            playMode: .repeatAll
        )
        bridge.saveWidgetSnapshot(initialSnapshot, notify: false)

        let cmd = bridge.enqueueWidgetCommand(.playPause, source: "unit_test")
        XCTAssertTrue(bridge.hasPendingWidgetCommand(id: cmd.id))
        // Optimistic snapshot toggled isPlaying immediately for instant widget response
        XCTAssertTrue(bridge.loadWidgetSnapshot().isPlaying)

        let drained = bridge.drainWidgetCommands()
        XCTAssertEqual(drained.map(\.id), [cmd.id])
        XCTAssertFalse(bridge.hasPendingWidgetCommand(id: cmd.id))
    }

    // MARK: - 8. Verification Sandbox & SecurityGuards Allowlist Invariants

    func testVerificationSandboxProtocolConstantsAndSecurityGuards() {
        XCTAssertEqual(KugouProtocolConstants.verificationURLScheme, "breeze-verify")
        XCTAssertEqual(KugouProtocolConstants.verificationAssetHost, "appassets")
        XCTAssertEqual(KugouProtocolConstants.verificationBridgeHandlerName, "VerificationBridge")

        XCTAssertTrue(
            SecurityGuards.isSafeUpdateProbeHopUrl(
                BreezeProjectLinks.releasesAPIURLString,
                requireGitHubOfficialHost: true
            )
        )
        XCTAssertFalse(
            SecurityGuards.isSafeUpdateProbeHopUrl(
                "https://evil.example.com/repos/reneryi7/BreezeMusic-iOS/releases",
                requireGitHubOfficialHost: true
            )
        )
        let sanitizedFallback = SecurityGuards.sanitizeUpdateDownloadUrl(
            candidateUrl: "javascript:alert(1)",
            normalizedTag: "v2.0.0"
        )
        XCTAssertTrue(sanitizedFallback.hasPrefix("https://github.com/reneryi7/BreezeMusic-iOS/releases"))
    }
}
