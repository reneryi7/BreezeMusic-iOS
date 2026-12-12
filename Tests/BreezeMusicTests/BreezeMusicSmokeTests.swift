import BreezeAudioEngine
import BreezeCore
import BreezeDesignSystem
import BreezeDspCore
import BreezeKugouKit
import BreezeRecommendation
import Foundation
import XCTest

final class BreezeMusicSmokeTests: XCTestCase {
    func testAllLocalPackagesLinkAndExposeExpectedContracts() throws {
        XCTAssertEqual(BreezeBuildInfo.appVersion, "2.0.0")
        XCTAssertEqual(BreezeBuildInfo.repositoryOwner, "reneryi7")
        XCTAssertEqual(KugouProtocolConstants.appID, 3116)
        XCTAssertEqual(BreezeRecommendationModule.defaults.mmrDiversityDimensions, 4)
        XCTAssertEqual(BreezeDesignSystemModule.moduleName, "BreezeDesignSystem")
        XCTAssertEqual(breeze_dsp_abi_version(), 1)

        let audioUnit = try BreezeAudioEngineModule.makeMasteringAudioUnit()
        XCTAssertEqual(audioUnit.dspAbiVersion, 1)
        XCTAssertTrue(BreezeAudioEngineModule.supportedDecoderExtensions.contains("flac"))
    }

    func testVerificationAssetsAreBundledInMainApplication() {
        let bundle = Bundle.main
        XCTAssertNotNil(
            bundle.url(forResource: "index", withExtension: "html", subdirectory: "verification"),
            "verification/index.html must be bundled into BreezeMusic.app"
        )
        XCTAssertNotNil(
            bundle.url(forResource: "verifycode", withExtension: "js", subdirectory: "verification"),
            "verification/verifycode.js must be bundled into BreezeMusic.app"
        )
        XCTAssertNotNil(
            bundle.url(forResource: "verifycode_bg_ios", withExtension: "wasm", subdirectory: "verification"),
            "verification/verifycode_bg_ios.wasm must be bundled into BreezeMusic.app"
        )
    }

    func testAppTransportSecurityDisallowsArbitraryLoads() {
        let ats = Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any]
        XCTAssertNotNil(ats, "NSAppTransportSecurity dictionary must be present")
        XCTAssertNil(
            ats?["NSAllowsArbitraryLoads"],
            "Global NSAllowsArbitraryLoads must never be enabled"
        )
        let exceptions = ats?["NSExceptionDomains"] as? [String: Any]
        XCTAssertNotNil(exceptions?["bssdl.kugou.com"])
    }
}
