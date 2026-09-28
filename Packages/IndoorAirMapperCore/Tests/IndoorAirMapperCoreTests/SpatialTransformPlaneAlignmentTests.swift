import XCTest
import simd
@testable import IndoorAirMapperCore

final class SpatialTransformPlaneAlignmentTests: XCTestCase {
    private func determinant(_ transform: SpatialTransform) -> Float {
        let m = transform.simdMatrix
        let basis = simd_float3x3(
            SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z),
            SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z),
            SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        )
        return simd_determinant(basis)
    }

    private func localZ(_ transform: SpatialTransform) -> SIMD3<Float> {
        let column = transform.simdMatrix.columns.2
        return SIMD3<Float>(column.x, column.y, column.z)
    }

    private func localY(_ transform: SpatialTransform) -> SIMD3<Float> {
        let column = transform.simdMatrix.columns.1
        return SIMD3<Float>(column.x, column.y, column.z)
    }

    func testCeilingNormalGivesMatchingLocalZAndPositiveDeterminant() throws {
        let transform = try SpatialTransform.planeAligned(center: SIMD3<Float>(1, 2, 3), normal: SIMD3<Float>(0, -1, 0))
        XCTAssertEqual(localZ(transform), SIMD3<Float>(0, -1, 0), accuracy: 1e-5)
        XCTAssertEqual(determinant(transform), 1, accuracy: 1e-4)
        XCTAssertEqual(transform.position, SIMD3<Float>(1, 2, 3), accuracy: 1e-5)
    }

    func testWallNormalGivesMatchingLocalZAndWorldUpLocalY() throws {
        let transform = try SpatialTransform.planeAligned(center: SIMD3<Float>(0, 0, 0), normal: SIMD3<Float>(-1, 0, 0))
        XCTAssertEqual(localZ(transform), SIMD3<Float>(-1, 0, 0), accuracy: 1e-5)
        XCTAssertEqual(localY(transform), SIMD3<Float>(0, 1, 0), accuracy: 1e-5)
        XCTAssertEqual(determinant(transform), 1, accuracy: 1e-4)
    }

    func testTiltedNormalIsNormalized() throws {
        let transform = try SpatialTransform.planeAligned(center: .zero, normal: SIMD3<Float>(2, 2, 0))
        let z = localZ(transform)
        XCTAssertEqual(simd_length(z), 1, accuracy: 1e-5)
        XCTAssertEqual(z, simd_normalize(SIMD3<Float>(2, 2, 0)), accuracy: 1e-5)
        XCTAssertEqual(determinant(transform), 1, accuracy: 1e-4)
    }

    func testZeroNormalThrows() {
        XCTAssertThrowsError(try SpatialTransform.planeAligned(center: .zero, normal: .zero)) { error in
            XCTAssertEqual(error as? SpatialTransformError, .unusableNormal)
        }
    }

    func testNaNNormalThrows() {
        XCTAssertThrowsError(try SpatialTransform.planeAligned(center: .zero, normal: SIMD3<Float>(.nan, 0, 0))) { error in
            XCTAssertEqual(error as? SpatialTransformError, .unusableNormal)
        }
    }

    func testNonFiniteCenterThrows() {
        // Element 13 is the y of the position in the 16 numbers of a pose.
        XCTAssertThrowsError(try SpatialTransform.planeAligned(center: SIMD3<Float>(0, .infinity, 0), normal: SIMD3<Float>(0, 1, 0))) { error in
            XCTAssertEqual(error as? SpatialTransformError, .nonFiniteElement(index: 13))
        }
    }
}

private func XCTAssertEqual(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>, accuracy: Float, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(lhs.x, rhs.x, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(lhs.y, rhs.y, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(lhs.z, rhs.z, accuracy: accuracy, file: file, line: line)
}
