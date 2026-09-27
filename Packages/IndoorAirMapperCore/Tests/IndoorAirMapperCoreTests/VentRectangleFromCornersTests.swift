import XCTest
import simd
@testable import IndoorAirMapperCore

final class VentRectangleFromCornersTests: XCTestCase {
    private let ceilingCenter = SIMD3<Float>(1.2, 2.7, -0.8)
    private let ceilingNormal = SIMD3<Float>(0, -1, 0)
    private let wallCenter = SIMD3<Float>(0.5, 2.1, -2.0)
    private let wallNormal = SIMD3<Float>(0, 0, 1)

    /// Corners of a 0.6 x 0.4 rectangle: A and B on one long edge, C on the opposite edge.
    private func corners(center: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        (center - 0.3 * u - 0.2 * v, center + 0.3 * u - 0.2 * v, center + 0.1 * u + 0.2 * v)
    }

    private func success(_ result: Result<VentRectangle, VentRectangleRejection>, file: StaticString = #filePath, line: UInt = #line) throws -> VentRectangle {
        switch result {
        case .success(let rectangle): return rectangle
        case .failure(let reason): XCTFail("rejected: \(reason)", file: file, line: line); throw XCTSkip()
        }
    }

    private func assertRectangle(_ rectangle: VentRectangle, center: SIMD3<Float>, edge u: SIMD3<Float>, normal: SIMD3<Float>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rectangle.widthMeters, 0.6, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(rectangle.heightMeters, 0.4, accuracy: 0.001, file: file, line: line)
        XCTAssertLessThan(simd_distance(rectangle.center, center), 0.001, file: file, line: line)
        let m = rectangle.transform.simdMatrix
        let x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        XCTAssertEqual(simd_dot(x, u), 1, accuracy: 1e-4, file: file, line: line)
        XCTAssertEqual(simd_dot(z, normal), 1, accuracy: 1e-4, file: file, line: line)
        XCTAssertEqual(simd_determinant(m), 1, accuracy: 1e-4, file: file, line: line)
        XCTAssertLessThan(simd_distance(rectangle.transform.position, center), 0.001, file: file, line: line)
    }

    func testCeilingRectangleKeepsItsSizeAtAnyTurnAboutVertical() throws {
        for degrees: Float in [0, 30, 45, 77] {
            let angle = degrees * .pi / 180
            let u = SIMD3<Float>(cos(angle), 0, sin(angle))
            let v = SIMD3<Float>(-sin(angle), 0, cos(angle))
            let (a, b, c) = corners(center: ceilingCenter, u: u, v: v)
            let rectangle = try success(VentRectangleFromCorners.rectangle(a: a, b: b, c: c, planePoint: ceilingCenter, planeNormal: ceilingNormal))
            assertRectangle(rectangle, center: ceilingCenter, edge: u, normal: ceilingNormal)
        }
    }

    func testWallRectangleKeepsItsSizeAtAnyTurnInThePlane() throws {
        for degrees: Float in [0, 30, 45, 77] {
            let angle = degrees * .pi / 180
            let u = SIMD3<Float>(cos(angle), sin(angle), 0)
            let v = SIMD3<Float>(-sin(angle), cos(angle), 0)
            let (a, b, c) = corners(center: wallCenter, u: u, v: v)
            let rectangle = try success(VentRectangleFromCorners.rectangle(a: a, b: b, c: c, planePoint: wallCenter, planeNormal: wallNormal))
            assertRectangle(rectangle, center: wallCenter, edge: u, normal: wallNormal)
        }
    }

    func testSwappingAAndBGivesTheSameSizeAndCenter() throws {
        let u = SIMD3<Float>(1, 0, 0), v = SIMD3<Float>(0, 0, 1)
        let (a, b, c) = corners(center: ceilingCenter, u: u, v: v)
        let forward = try success(VentRectangleFromCorners.rectangle(a: a, b: b, c: c, planePoint: ceilingCenter, planeNormal: ceilingNormal))
        let backward = try success(VentRectangleFromCorners.rectangle(a: b, b: a, c: c, planePoint: ceilingCenter, planeNormal: ceilingNormal))
        XCTAssertEqual(forward.widthMeters, backward.widthMeters, accuracy: 1e-5)
        XCTAssertEqual(forward.heightMeters, backward.heightMeters, accuracy: 1e-5)
        XCTAssertLessThan(simd_distance(forward.center, backward.center), 1e-4)
        XCTAssertEqual(simd_determinant(backward.transform.simdMatrix), 1, accuracy: 1e-4)
    }

    func testCOnEitherSideOfABWorks() throws {
        let u = SIMD3<Float>(1, 0, 0), v = SIMD3<Float>(0, 1, 0)
        // A and B on the top edge, C on the bottom edge this time.
        let a = wallCenter - 0.3 * u + 0.2 * v
        let b = wallCenter + 0.3 * u + 0.2 * v
        let c = wallCenter - 0.25 * u - 0.2 * v
        let rectangle = try success(VentRectangleFromCorners.rectangle(a: a, b: b, c: c, planePoint: wallCenter, planeNormal: wallNormal))
        assertRectangle(rectangle, center: wallCenter, edge: u, normal: wallNormal)
    }

    func testCornerOffThePlaneIsRejectedAndNamed() {
        let u = SIMD3<Float>(1, 0, 0), v = SIMD3<Float>(0, 0, 1)
        var (a, b, c) = corners(center: ceilingCenter, u: u, v: v)
        c += SIMD3<Float>(0, -0.10, 0)
        XCTAssertEqual(VentRectangleFromCorners.rectangle(a: a, b: b, c: c, planePoint: ceilingCenter, planeNormal: ceilingNormal), .failure(.cornerOffPlane(index: 2)))
        (a, b, c) = corners(center: ceilingCenter, u: u, v: v)
        a += SIMD3<Float>(0, -1.0, 0)
        XCTAssertEqual(VentRectangleFromCorners.rectangle(a: a, b: b, c: c, planePoint: ceilingCenter, planeNormal: ceilingNormal), .failure(.cornerOffPlane(index: 0)))
    }

    func testCollinearCornersAreRejected() {
        let a = wallCenter, b = wallCenter + SIMD3<Float>(0.6, 0, 0), c = wallCenter + SIMD3<Float>(0.3, 0, 0)
        XCTAssertEqual(VentRectangleFromCorners.rectangle(a: a, b: b, c: c, planePoint: wallCenter, planeNormal: wallNormal), .failure(.sideTooShort))
    }

    func testNonFiniteInputIsRejected() {
        let u = SIMD3<Float>(1, 0, 0), v = SIMD3<Float>(0, 1, 0)
        let (a, b, c) = corners(center: wallCenter, u: u, v: v)
        XCTAssertEqual(VentRectangleFromCorners.rectangle(a: SIMD3<Float>(.nan, 0, 0), b: b, c: c, planePoint: wallCenter, planeNormal: wallNormal), .failure(.nonFinite))
        XCTAssertEqual(VentRectangleFromCorners.rectangle(a: a, b: b, c: c, planePoint: wallCenter, planeNormal: SIMD3<Float>(0, 0, 0)), .failure(.nonFinite))
    }

    func testSidesOutsideTheLimitsAreRejected() {
        let a = wallCenter, b = wallCenter + SIMD3<Float>(0.04, 0, 0), c = wallCenter + SIMD3<Float>(0, 0.4, 0)
        XCTAssertEqual(VentRectangleFromCorners.rectangle(a: a, b: b, c: c, planePoint: wallCenter, planeNormal: wallNormal), .failure(.sideTooShort))
        let far = wallCenter + SIMD3<Float>(3.5, 0, 0)
        XCTAssertEqual(VentRectangleFromCorners.rectangle(a: a, b: far, c: c, planePoint: wallCenter, planeNormal: wallNormal), .failure(.sideTooLong))
    }

    func testCornersTiltedAgainstTheSurfaceNormalAreRejected() {
        // Every corner within 3 cm of the plane, but the three of them span a plane tilted by
        // about 31 degrees: they are not on the surface that was hit.
        let a = wallCenter + SIMD3<Float>(0, 0, 0.03)
        let b = wallCenter + SIMD3<Float>(0.1, 0, -0.03)
        let c = wallCenter + SIMD3<Float>(0, 0.2, 0.03)
        XCTAssertEqual(VentRectangleFromCorners.rectangle(a: a, b: b, c: c, planePoint: wallCenter, planeNormal: wallNormal), .failure(.tiltedAgainstSurface))
    }

    func testRejectionMessagesNameTheCornerToAimAgain() {
        XCTAssertEqual(VentRectangleRejection.cornerOffPlane(index: 1).message, "Corner 2 is not on the vent's surface. Aim at it again.")
        XCTAssertEqual(VentRectangleRejection.cornerOffPlane(index: 1).cornerToRepeat, 1)
        XCTAssertNil(VentRectangleRejection.sideTooShort.cornerToRepeat)
    }
}
