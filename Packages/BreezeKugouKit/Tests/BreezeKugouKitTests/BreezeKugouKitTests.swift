import XCTest
@testable import BreezeKugouKit

final class BreezeKugouKitTests: XCTestCase {
    func testKugouProtocolConstants() {
        XCTAssertEqual(KugouProtocolConstants.appID, 3116)
        XCTAssertEqual(KugouProtocolConstants.clientVersion, 11440)
        XCTAssertEqual(KugouProtocolConstants.verificationURLScheme, "breeze-verify")
        XCTAssertEqual(KugouProtocolConstants.verificationAssetHost, "appassets")
        XCTAssertEqual(BreezeKugouKitModule.moduleName, "BreezeKugouKit")
    }
}
