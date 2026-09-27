import XCTest
import simd
@testable import IndoorAirMapperCore

final class VentSizeFromCornersTests: XCTestCase {
    func testWallVentSizeComesFromTheExtentsAlongThePlaneAxes() throws {
        let plane = try SpatialTransform.planeAligned(center: SIMD3<Float>(0.3, 0.2, 0), normal: SIMD3<Float>(0, 0, 1))
        let size = try XCTUnwrap(VentSizeFromCorners.size(cornerA: SIMD3<Float>(0, 0, 0), cornerB: SIMD3<Float>(0.6, 0.4, 0), plane: plane))
        XCTAssertEqual(size.widthMeters, 0.6, accuracy: 1e-5)
        XCTAssertEqual(size.heightMeters, 0.4, accuracy: 1e-5)
    }

    func testCeilingVentSizeDoesNotDependOnWhichCornerIsFirst() throws {
        let plane = try SpatialTransform.planeAligned(center: SIMD3<Float>(1, 2.7, 1), normal: SIMD3<Float>(0, -1, 0))
        let a = SIMD3<Float>(0.7, 2.7, 0.8)
        let b = SIMD3<Float>(1.3, 2.7, 1.4)
        let forward = try XCTUnwrap(VentSizeFromCorners.size(cornerA: a, cornerB: b, plane: plane))
        let backward = try XCTUnwrap(VentSizeFromCorners.size(cornerA: b, cornerB: a, plane: plane))
        XCTAssertEqual(forward.widthMeters, backward.widthMeters, accuracy: 1e-6)
        XCTAssertEqual(forward.heightMeters, backward.heightMeters, accuracy: 1e-6)
        XCTAssertEqual(forward.widthMeters, 0.6, accuracy: 1e-5)
        XCTAssertEqual(forward.heightMeters, 0.6, accuracy: 1e-5)
    }

    func testIdenticalCornersGiveNoSize() throws {
        let plane = try SpatialTransform.planeAligned(center: .zero, normal: SIMD3<Float>(0, 0, 1))
        XCTAssertNil(VentSizeFromCorners.size(cornerA: SIMD3<Float>(0.2, 0.2, 0), cornerB: SIMD3<Float>(0.2, 0.2, 0), plane: plane))
    }

    func testCornersOnOneLineAcrossThePlaneGiveNoSize() throws {
        // Two corners straight above each other span no width, so this is not a rectangle measurement.
        let plane = try SpatialTransform.planeAligned(center: .zero, normal: SIMD3<Float>(0, 0, 1))
        XCTAssertNil(VentSizeFromCorners.size(cornerA: SIMD3<Float>(0, 0, 0), cornerB: SIMD3<Float>(0, 0.5, 0), plane: plane))
    }

    func testNonFiniteCornerGivesNoSize() throws {
        let plane = try SpatialTransform.planeAligned(center: .zero, normal: SIMD3<Float>(0, 0, 1))
        XCTAssertNil(VentSizeFromCorners.size(cornerA: SIMD3<Float>(.nan, 0, 0), cornerB: SIMD3<Float>(0.6, 0.4, 0), plane: plane))
    }

    func testDepthDifferenceAlongTheNormalIsIgnored() throws {
        // A corner hit a few millimeters proud of the wall still measures the in-plane size.
        let plane = try SpatialTransform.planeAligned(center: .zero, normal: SIMD3<Float>(0, 0, 1))
        let size = try XCTUnwrap(VentSizeFromCorners.size(cornerA: SIMD3<Float>(0, 0, 0.01), cornerB: SIMD3<Float>(0.6, 0.4, 0), plane: plane))
        XCTAssertEqual(size.widthMeters, 0.6, accuracy: 1e-5)
        XCTAssertEqual(size.heightMeters, 0.4, accuracy: 1e-5)
    }
}
