import XCTest
import simd
@testable import IndoorAirMapperCore

final class SpatialMathTests: XCTestCase {
    /// A 2 x 2 meter rectangle centered at (0, 1, 0) in the XY plane, counter-clockwise seen from +Z.
    private let rectangle: [SIMD3<Float>] = [
        SIMD3(-1, 0, 0),
        SIMD3(1, 0, 0),
        SIMD3(1, 2, 0),
        SIMD3(-1, 2, 0),
    ]

    func testDistanceThreeFourFiveIsFive() {
        XCTAssertEqual(SpatialMath.distance(SIMD3(0, 0, 0), SIMD3(3, 4, 0)), 5)
    }

    func testSegmentThroughRectangleReturnsCrossingPoint() throws {
        let hit = try XCTUnwrap(SpatialMath.segmentIntersection(from: SIMD3(0, 1, -1), to: SIMD3(0, 1, 1), rectangleCorners: rectangle))
        XCTAssertEqual(hit.x, 0, accuracy: 1e-6)
        XCTAssertEqual(hit.y, 1, accuracy: 1e-6)
        XCTAssertEqual(hit.z, 0, accuracy: 1e-6)
    }

    func testCornerOrderDoesNotMatter() {
        let clockwise = Array(rectangle.reversed())
        XCTAssertNotNil(SpatialMath.segmentIntersection(from: SIMD3(0.5, 1.5, 1), to: SIMD3(0.5, 1.5, -1), rectangleCorners: clockwise))
    }

    func testSegmentStoppingShortOfPlaneReturnsNil() {
        XCTAssertNil(SpatialMath.segmentIntersection(from: SIMD3(0, 1, -1), to: SIMD3(0, 1, -0.1), rectangleCorners: rectangle))
    }

    func testSegmentCrossingPlaneOutsideRectangleReturnsNil() {
        XCTAssertNil(SpatialMath.segmentIntersection(from: SIMD3(3, 1, -1), to: SIMD3(3, 1, 1), rectangleCorners: rectangle))
    }

    func testSegmentParallelToPlaneReturnsNil() {
        XCTAssertNil(SpatialMath.segmentIntersection(from: SIMD3(-2, 1, 0.5), to: SIMD3(2, 1, 0.5), rectangleCorners: rectangle))
    }

    func testFewerThanFourCornersReturnsNil() {
        XCTAssertNil(SpatialMath.segmentIntersection(from: SIMD3(0, 1, -1), to: SIMD3(0, 1, 1), rectangleCorners: Array(rectangle.prefix(3))))
    }

    func testCollinearCornersReturnNil() {
        let degenerate: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(2, 0, 0), SIMD3(3, 0, 0)]
        XCTAssertNil(SpatialMath.segmentIntersection(from: SIMD3(1, 0, -1), to: SIMD3(1, 0, 1), rectangleCorners: degenerate))
    }

    func testNonFiniteInputReturnsNil() {
        XCTAssertNil(SpatialMath.segmentIntersection(from: SIMD3<Float>(.nan, 1, -1), to: SIMD3(0, 1, 1), rectangleCorners: rectangle))
    }

    func testCornersThatAreNotInOnePlaneGiveNoCrossingPoint() {
        var bent = rectangle
        bent[2].z = 0.2
        XCTAssertNil(SpatialMath.segmentIntersection(from: SIMD3(0, 1, -1), to: SIMD3(0, 1, 1), rectangleCorners: bent))
    }

    func testCornersOffTheirPlaneByRoundingStillGiveTheCrossingPoint() throws {
        var almostFlat = rectangle
        almostFlat[2].z = 0.0002
        let hit = try XCTUnwrap(SpatialMath.segmentIntersection(from: SIMD3(0, 1, -1), to: SIMD3(0, 1, 1), rectangleCorners: almostFlat))
        XCTAssertEqual(hit.z, 0, accuracy: 1e-3)
    }
}
