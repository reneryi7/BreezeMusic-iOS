import XCTest
@testable import BreezeRecommendation

final class BreezeRecommendationTests: XCTestCase {
    func testRecommendationDefaults() {
        let defaults = BreezeRecommendationModule.defaults
        XCTAssertEqual(defaults.banditHalfLifeDays, 14.0, accuracy: 0.0001)
        XCTAssertEqual(defaults.mmrDiversityDimensions, 4)
        XCTAssertEqual(defaults.feedbackDebounceMilliseconds, 400)
        XCTAssertEqual(BreezeRecommendationModule.upstreamProtocolAppID, 3116)
    }
}
