import XCTest
import simd
@testable import IndoorAirMapperCore

final class AnnotationRotationTests: XCTestCase {
    private let step: Float = 15 * .pi / 180

    private func axis(_ transform: SpatialTransform, _ index: Int) -> SIMD3<Float> {
        let column = transform.simdMatrix[index]
        return SIMD3<Float>(column.x, column.y, column.z)
    }

    func testWallVentTurnsInItsOwnPlane() throws {
        let normal = SIMD3<Float>(0, 0, 1)
        let vent = try SpatialTransform.planeAligned(center: SIMD3<Float>(0.5, 2.1, -2), normal: normal)
        let rotated = try XCTUnwrap(AnnotationRotation.rotatedVent(vent, surfaceNormal: normal, radians: step))
        XCTAssertLessThan(simd_distance(axis(rotated, 2), normal), 1e-5)
        XCTAssertEqual(rotated.position, vent.position)
        XCTAssertEqual(simd_determinant(rotated.simdMatrix), 1, accuracy: 1e-5)
        XCTAssertEqual(simd_dot(axis(rotated, 0), axis(vent, 0)), cos(step), accuracy: 1e-5)
    }

    func testCeilingVentTurnsInItsOwnPlane() throws {
        let normal = SIMD3<Float>(0, -1, 0)
        let vent = try SpatialTransform.planeAligned(center: SIMD3<Float>(1, 2.7, 1), normal: normal)
        let rotated = try XCTUnwrap(AnnotationRotation.rotatedVent(vent, surfaceNormal: normal, radians: -step))
        XCTAssertLessThan(simd_distance(axis(rotated, 2), normal), 1e-5)
        XCTAssertEqual(rotated.position, vent.position)
        XCTAssertEqual(simd_determinant(rotated.simdMatrix), 1, accuracy: 1e-5)
    }

    func testVentWithoutAMeasuredNormalCannotBeRotated() throws {
        let vent = try SpatialTransform(translation: SIMD3<Float>(1, 2, 3))
        XCTAssertNil(AnnotationRotation.rotatedVent(vent, surfaceNormal: nil, radians: step))
        XCTAssertFalse(AnnotationRotation.canRotateVent(surfaceNormal: nil))
        XCTAssertTrue(AnnotationRotation.canRotateVent(surfaceNormal: SIMD3<Float>(0, 1, 0)))
    }

    func testSamplerTurnsAboutItsSurfaceNormal() throws {
        // A raycast hit on a wall: local Y is the wall normal.
        var matrix = matrix_identity_float4x4
        matrix.columns.0 = SIMD4<Float>(1, 0, 0, 0)
        matrix.columns.1 = SIMD4<Float>(0, 0, 1, 0)
        matrix.columns.2 = SIMD4<Float>(0, -1, 0, 0)
        matrix.columns.3 = SIMD4<Float>(0.4, 1.2, -2, 1)
        let hit = try SpatialTransform(validating: matrix)
        let normal = SIMD3<Float>(0, 0, 1)
        let rotated = AnnotationRotation.rotatedSampler(hit, surfaceNormal: normal, radians: step)
        XCTAssertLessThan(simd_distance(axis(rotated, 1), normal), 1e-5)
        XCTAssertEqual(rotated.position, hit.position)
        XCTAssertEqual(simd_determinant(rotated.simdMatrix), 1, accuracy: 1e-5)
    }

    func testSamplerWithoutANormalTurnsAboutWorldUp() throws {
        let sampler = try SpatialTransform(translation: SIMD3<Float>(1, 0.8, 2))
        let rotated = AnnotationRotation.rotatedSampler(sampler, surfaceNormal: nil, radians: step)
        let expected = sampler.rotatedAboutWorldY(radians: step)
        for index in 0..<16 {
            XCTAssertEqual(rotated.matrix[index], expected.matrix[index], accuracy: 1e-5)
        }
    }
}
