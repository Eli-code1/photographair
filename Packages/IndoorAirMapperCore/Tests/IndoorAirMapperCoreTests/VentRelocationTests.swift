import XCTest
import simd
@testable import IndoorAirMapperCore

final class VentRelocationTests: XCTestCase {
    /// A measured 0.6 x 0.4 ceiling vent turned 30 degrees about the vertical.
    private func measuredCeilingVent() throws -> HVACAnnotation {
        let angle: Float = 30 * .pi / 180
        let u = SIMD3<Float>(cos(angle), 0, sin(angle))
        let v = SIMD3<Float>(-sin(angle), 0, cos(angle))
        let center = SIMD3<Float>(1, 2.7, 1)
        let normal = SIMD3<Float>(0, -1, 0)
        guard case .success(let rectangle) = VentRectangleFromCorners.rectangle(
            a: center - 0.3 * u - 0.2 * v, b: center + 0.3 * u - 0.2 * v, c: center + 0.2 * v, planePoint: center, planeNormal: normal
        ) else {
            XCTFail("the made-up ceiling vent no longer makes a rectangle")
            throw VentFixtureError.noRectangle
        }
        return HVACAnnotation(
            type: .supply, transform: rectangle.transform, widthMeters: rectangle.widthMeters, heightMeters: rectangle.heightMeters,
            surfaceNormal: CodableVector3(normal), detectionMethod: .manual, detectionScore: nil, userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    private func localX(_ transform: SpatialTransform) -> SIMD3<Float> {
        let column = transform.simdMatrix.columns.0
        return SIMD3<Float>(column.x, column.y, column.z)
    }

    func testMoveAlongTheSameCeilingKeepsEdgeDirectionAndSize() throws {
        let vent = try measuredCeilingVent()
        let newPosition = vent.transform.position + SIMD3<Float>(0.5, 0, 0)
        let moved = try XCTUnwrap(VentRelocation.relocate(vent, to: newPosition, normal: SIMD3<Float>(0, -1, 0)))
        XCTAssertLessThan(simd_distance(localX(moved.transform), localX(vent.transform)), 1e-4)
        XCTAssertFalse(moved.clearsSize)
        XCTAssertEqual(moved.transform.position, newPosition)
        XCTAssertEqual(simd_determinant(moved.transform.simdMatrix), 1, accuracy: 1e-5)
    }

    func testSlightlyDifferentNormalCarriesTheRotationAcross() throws {
        let vent = try measuredCeilingVent()
        let tilted = simd_normalize(SIMD3<Float>(0.1, -1, 0))
        let moved = try XCTUnwrap(VentRelocation.relocate(vent, to: SIMD3<Float>(2, 2.7, 1), normal: tilted))
        let z = moved.transform.simdMatrix.columns.2
        XCTAssertLessThan(simd_distance(SIMD3<Float>(z.x, z.y, z.z), tilted), 1e-4)
        XCTAssertFalse(moved.clearsSize)
        XCTAssertEqual(simd_determinant(moved.transform.simdMatrix), 1, accuracy: 1e-5)
    }

    func testMoveOntoAWallClearsTheSizeAndUsesTheConventionPose() throws {
        let vent = try measuredCeilingVent()
        let wallNormal = SIMD3<Float>(0, 0, 1)
        let position = SIMD3<Float>(0.5, 2.0, -2)
        let moved = try XCTUnwrap(VentRelocation.relocate(vent, to: position, normal: wallNormal))
        XCTAssertTrue(moved.clearsSize)
        XCTAssertEqual(moved.transform, try SpatialTransform.planeAligned(center: position, normal: wallNormal))
        XCTAssertEqual(moved.transform.position, position)
        XCTAssertEqual(moved.surfaceNormal, wallNormal)
        XCTAssertEqual(simd_determinant(moved.transform.simdMatrix), 1, accuracy: 1e-5)
        XCTAssertEqual(VentRelocation.movedToDifferentSurfaceMessage, "The vent was moved to a different surface. Measure its size again.")
    }

    func testHitWithoutANormalClearsTheSize() throws {
        let vent = try measuredCeilingVent()
        let moved = try XCTUnwrap(VentRelocation.relocate(vent, to: SIMD3<Float>(2, 2.7, 1), normal: nil))
        XCTAssertTrue(moved.clearsSize)
        XCTAssertNil(moved.surfaceNormal)
    }

    func testVentWithoutASizeGetsTheConventionPoseAndNothingToClear() throws {
        var vent = try measuredCeilingVent()
        vent.widthMeters = nil
        vent.heightMeters = nil
        let position = SIMD3<Float>(2, 2.7, 1)
        let moved = try XCTUnwrap(VentRelocation.relocate(vent, to: position, normal: SIMD3<Float>(0, -1, 0)))
        XCTAssertFalse(moved.clearsSize)
        XCTAssertEqual(moved.transform, try SpatialTransform.planeAligned(center: position, normal: SIMD3<Float>(0, -1, 0)))
    }
}

private enum VentFixtureError: Error { case noRectangle }
