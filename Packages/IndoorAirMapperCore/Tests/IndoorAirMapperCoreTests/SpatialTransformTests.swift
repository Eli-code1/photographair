import XCTest
import simd
@testable import IndoorAirMapperCore

final class SpatialTransformTests: XCTestCase {
    private func yawTransform(degrees: Float, translation: SIMD3<Float>) -> simd_float4x4 {
        let radians = degrees * .pi / 180
        var matrix = simd_float4x4(simd_quatf(angle: radians, axis: SIMD3<Float>(0, 1, 0)))
        matrix.columns.3 = SIMD4<Float>(translation, 1)
        return matrix
    }

    func testRoundTripThroughJSONPreservesEveryElement() throws {
        let original = try SpatialTransform(validating: yawTransform(degrees: 30, translation: SIMD3(1.5, -2.25, 3)))
        let data = try JSONCoding.encoder().encode(original)
        let decoded = try JSONCoding.decoder().decode(SpatialTransform.self, from: data)

        XCTAssertEqual(decoded.matrix.count, 16)
        for index in 0..<16 {
            XCTAssertEqual(decoded.matrix[index], original.matrix[index], "element \(index)")
        }
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.position, SIMD3<Float>(1.5, -2.25, 3))
    }

    func testFifteenElementsThrowsInvalidElementCount() {
        XCTAssertThrowsError(try SpatialTransform(matrix: Array(repeating: 0, count: 15))) { error in
            XCTAssertEqual(error as? SpatialTransformError, .invalidElementCount(15))
        }
    }

    func testNaNElementThrowsNonFiniteElement() {
        var values = SpatialTransform.identity.matrix
        values[7] = .nan
        XCTAssertThrowsError(try SpatialTransform(matrix: values)) { error in
            XCTAssertEqual(error as? SpatialTransformError, .nonFiniteElement(index: 7))
        }
    }

    func testInfiniteElementThrowsNonFiniteElement() {
        var values = SpatialTransform.identity.matrix
        values[7] = .infinity
        XCTAssertThrowsError(try SpatialTransform(matrix: values)) { error in
            XCTAssertEqual(error as? SpatialTransformError, .nonFiniteElement(index: 7))
        }
    }

    func testValidatingSIMDInitializerRejectsNaN() {
        var matrix = matrix_identity_float4x4
        matrix.columns.3.x = .nan
        XCTAssertThrowsError(try SpatialTransform(validating: matrix)) { error in
            XCTAssertEqual(error as? SpatialTransformError, .nonFiniteElement(index: 12))
        }
    }

    func testTranslationInitializerRejectsInfinity() {
        XCTAssertThrowsError(try SpatialTransform(translation: SIMD3<Float>(0, .infinity, 0))) { error in
            XCTAssertEqual(error as? SpatialTransformError, .nonFiniteElement(index: 13))
        }
    }

    func testDecodingWrongElementCountThrowsDecodingError() {
        let json = Data(#"{"matrix":[1,2,3]}"#.utf8)
        XCTAssertThrowsError(try JSONCoding.decoder().decode(SpatialTransform.self, from: json)) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("got \(error)")
            }
            XCTAssertEqual(context.codingPath.map(\.stringValue), ["matrix"])
        }
    }

    func testPositionReturnsColumnThree() throws {
        let transform = try SpatialTransform(translation: SIMD3(1, 2, 3))
        XCTAssertEqual(transform.position, SIMD3<Float>(1, 2, 3))
        XCTAssertEqual(transform.simdMatrix.columns.3, SIMD4<Float>(1, 2, 3, 1))
    }

    func testSettingPositionChangesOnlyColumnThree() throws {
        let original = try SpatialTransform(validating: yawTransform(degrees: 30, translation: SIMD3(1, 2, 3)))
        let moved = try original.settingPosition(SIMD3(-4, 5, 6.5))

        XCTAssertEqual(moved.position, SIMD3<Float>(-4, 5, 6.5))
        XCTAssertEqual(moved.simdMatrix.columns.0, original.simdMatrix.columns.0)
        XCTAssertEqual(moved.simdMatrix.columns.1, original.simdMatrix.columns.1)
        XCTAssertEqual(moved.simdMatrix.columns.2, original.simdMatrix.columns.2)
        XCTAssertEqual(moved.simdMatrix.columns.3.w, 1)
    }

    func testSettingNonFinitePositionThrows() throws {
        XCTAssertThrowsError(try SpatialTransform.identity.settingPosition(SIMD3<Float>(.nan, 0, 0)))
    }

    func testRotatedAboutWorldYKeepsPositionAndMapsLocalXToWorldMinusZ() throws {
        let original = try SpatialTransform(translation: SIMD3(1.5, -2.25, 3))
        let rotated = original.rotatedAboutWorldY(radians: .pi / 2)

        XCTAssertEqual(rotated.position, original.position)
        let localX = rotated.simdMatrix.columns.0
        XCTAssertEqual(localX.x, 0, accuracy: 1e-5)
        XCTAssertEqual(localX.y, 0, accuracy: 1e-5)
        XCTAssertEqual(localX.z, -1, accuracy: 1e-5)
        XCTAssertEqual(localX.w, 0)
    }

    func testRotatedAboutWorldYWithNonFiniteAngleLeavesTransformUnchanged() throws {
        let original = try SpatialTransform(translation: SIMD3(1, 2, 3))
        XCTAssertEqual(original.rotatedAboutWorldY(radians: .nan), original)
    }

    func testIdentityIsTheIdentityMatrix() {
        XCTAssertEqual(SpatialTransform.identity.simdMatrix, matrix_identity_float4x4)
    }

    func testEncodedJSONHasOnlyMatrixKeyWithSixteenNumbers() throws {
        let transform = try SpatialTransform(translation: SIMD3(1, 2, 3))
        let data = try JSONCoding.encoder().encode(transform)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(Array(object.keys), ["matrix"])
        let numbers = try XCTUnwrap(object["matrix"] as? [NSNumber])
        XCTAssertEqual(numbers.count, 16)
    }
}
