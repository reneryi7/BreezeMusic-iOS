import XCTest
@testable import BreezeCore

final class BreezeCoreTests: XCTestCase {
    func testBuildInfoConstantsMatchNativeBaseline() {
        XCTAssertEqual(BreezeBuildInfo.appVersion, "2.0.0")
        XCTAssertEqual(BreezeBuildInfo.buildNumber, 1)
        XCTAssertEqual(BreezeBuildInfo.bundleIdentifier, "com.concept.music.ios")
        XCTAssertEqual(BreezeBuildInfo.appGroupIdentifier, "group.com.concept.music.ios")
        XCTAssertEqual(BreezeBuildInfo.repositoryOwner, "reneryi7")
        XCTAssertEqual(BreezeBuildInfo.repositoryName, "BreezeMusic-iOS")
        XCTAssertEqual(BreezeBuildInfo.licenseIdentifier, "GPL-3.0")
        XCTAssertEqual(BreezeCoreModule.minimumIOSVersion, "17.0")
    }

    func testResolvedAppGroupFallsBackToDefaultIdentifier() {
        let groupID = BreezeBuildInfo.resolvedAppGroupIdentifier(bundle: Bundle(for: BreezeCoreTests.self))
        XCTAssertEqual(groupID, BreezeBuildInfo.appGroupIdentifier)
    }
}
