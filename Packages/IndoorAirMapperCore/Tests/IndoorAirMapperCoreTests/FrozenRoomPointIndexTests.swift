import XCTest
import simd
@testable import IndoorAirMapperCore

/// The frozen room checks sort measured points into 5 cm squares by whole numbers. A point from a damaged
/// level-points.json far past any room made a square number too large for a 32-bit whole number, which stopped the
/// test run instead of failing one check.
final class FrozenRoomPointIndexTests: XCTestCase {
    func testAPointFarPastAnyRoomDoesNotStopTheRun() {
        let far = SIMD3<Float>(1e10, 0.75, -1e10)
        let index = FrozenRoomChecks.PointIndex([SIMD3(0, 0.75, 0), SIMD3(0.02, 0.75, 0), far])
        XCTAssertEqual(index.near(SIMD3(0, 0.75, 0), radius: 0.05).count, 2)
        XCTAssertTrue(index.near(far, radius: 0.05).contains(far))
    }
}
