import XCTest
import simd
@testable import IndoorAirMapperCore

final class WorldRectangleEstimatorTests: XCTestCase {
    /// A 0.6 x 0.4 m rectangle flat on the ceiling at y = 3, corners in image order
    /// topLeft, topRight, bottomRight, bottomLeft.
    private let ceilingCorners: [SIMD3<Float>] = [
        SIMD3(-0.3, 3, -0.2),
        SIMD3(0.3, 3, -0.2),
        SIMD3(0.3, 3, 0.2),
        SIMD3(-0.3, 3, 0.2),
    ]
    private let cameraBelowCeiling = SIMD3<Float>(0, 1.5, 0)

    func testCeilingRectangleGivesExpectedWidthHeightNormalAndFlatPlane() throws {
        let observation = try XCTUnwrap(WorldRectangleEstimator.estimate(
            corners: ceilingCorners,
            cameraPosition: cameraBelowCeiling,
            visionConfidence: 0.9,
            grilleScore: nil,
            timestamp: 1
        ))

        XCTAssertEqual(observation.widthMeters, 0.6, accuracy: 1e-4)
        XCTAssertEqual(observation.heightMeters, 0.4, accuracy: 1e-4)
        XCTAssertEqual(observation.normal.x, 0, accuracy: 1e-4)
        XCTAssertEqual(observation.normal.y, -1, accuracy: 1e-4)
        XCTAssertEqual(observation.normal.z, 0, accuracy: 1e-4)
        XCTAssertEqual(observation.planeFitErrorMeters, 0, accuracy: 1e-4)
        XCTAssertEqual(observation.visionConfidence, 0.9)
        XCTAssertEqual(observation.timestamp, 1)
    }

    func testCornerOffPlaneRaisesPlaneFitError() throws {
        var perturbedCorners = ceilingCorners
        perturbedCorners[0].y += 0.05

        let observation = try XCTUnwrap(WorldRectangleEstimator.estimate(
            corners: perturbedCorners,
            cameraPosition: cameraBelowCeiling,
            visionConfidence: 0.9,
            grilleScore: nil,
            timestamp: 1
        ))

        XCTAssertGreaterThan(observation.planeFitErrorMeters, 0.01)
    }

    func testCollinearCornersReturnNil() {
        let collinear: [SIMD3<Float>] = [
            SIMD3(0, 0, 0),
            SIMD3(1, 0, 0),
            SIMD3(2, 0, 0),
            SIMD3(3, 0, 0),
        ]
        XCTAssertNil(WorldRectangleEstimator.estimate(
            corners: collinear,
            cameraPosition: cameraBelowCeiling,
            visionConfidence: 0.9,
            grilleScore: nil,
            timestamp: 1
        ))
    }

    func testNaNCornerReturnsNil() {
        var corners = ceilingCorners
        corners[1].x = Float.nan
        XCTAssertNil(WorldRectangleEstimator.estimate(
            corners: corners,
            cameraPosition: cameraBelowCeiling,
            visionConfidence: 0.9,
            grilleScore: nil,
            timestamp: 1
        ))
    }

    func testThreeCornersReturnNil() {
        XCTAssertNil(WorldRectangleEstimator.estimate(
            corners: Array(ceilingCorners.prefix(3)),
            cameraPosition: cameraBelowCeiling,
            visionConfidence: 0.9,
            grilleScore: nil,
            timestamp: 1
        ))
    }

    func testTwoIdenticalCornersReturnNil() {
        var corners = ceilingCorners
        corners[1] = corners[0]
        XCTAssertNil(WorldRectangleEstimator.estimate(
            corners: corners,
            cameraPosition: cameraBelowCeiling,
            visionConfidence: 0.9,
            grilleScore: nil,
            timestamp: 1
        ))
    }
}
