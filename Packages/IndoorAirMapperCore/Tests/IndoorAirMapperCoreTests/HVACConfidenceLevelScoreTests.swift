import XCTest
@testable import IndoorAirMapperCore

final class HVACConfidenceLevelScoreTests: XCTestCase {
    func testBoundaries() {
        XCTAssertEqual(HVACConfidenceLevel(score: 100), .high)
        XCTAssertEqual(HVACConfidenceLevel(score: 70), .high)
        XCTAssertEqual(HVACConfidenceLevel(score: 69), .medium)
        XCTAssertEqual(HVACConfidenceLevel(score: 45), .medium)
        XCTAssertEqual(HVACConfidenceLevel(score: 44), .low)
        XCTAssertEqual(HVACConfidenceLevel(score: 0), .low)
    }
}
