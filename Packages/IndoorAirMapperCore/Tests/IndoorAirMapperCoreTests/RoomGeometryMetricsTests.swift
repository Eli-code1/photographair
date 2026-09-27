import XCTest
import simd
@testable import IndoorAirMapperCore

final class RoomGeometryMetricsTests: XCTestCase {
    private let capturedAt = Date(timeIntervalSince1970: 1_790_000_000)

    /// A wall spanning the given world width (local X) and height (local Y), centered at `center`,
    /// oriented with `rotation` about the world origin's axes. Mirrors how `DemoClassroom` builds walls.
    private func wall(center: SIMD3<Float>, width: Float, height: Float, rotation: simd_quatf) throws -> RoomSurface {
        var matrix = simd_float4x4(rotation)
        matrix.columns.3 = SIMD4<Float>(center, 1)
        return RoomSurface(kind: .wall, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: height, z: 0))
    }

    /// A floor spanning world X and Z extents, centered at `center` (world Y is fixed by the rotation).
    private func floor(center: SIMD3<Float>, widthX: Float, widthZ: Float) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(center, 1)
        return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: widthX, y: widthZ, z: 0))
    }

    /// The demo room's 4 walls: 8 m (X) by 6 m (Z) by 3 m (Y), floor at y = 0, centered on the origin.
    private func demoWalls() throws -> [RoomSurface] {
        let identity = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        return [
            try wall(center: SIMD3(0, 1.5, -3), width: 8, height: 3, rotation: identity),
            try wall(center: SIMD3(0, 1.5, 3), width: 8, height: 3, rotation: simd_quatf(angle: .pi, axis: SIMD3(0, 1, 0))),
            try wall(center: SIMD3(4, 1.5, 0), width: 6, height: 3, rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 1, 0))),
            try wall(center: SIMD3(-4, 1.5, 0), width: 6, height: 3, rotation: simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0))),
        ]
    }

    private func geometry(surfaces: [RoomSurface]) -> RoomGeometry {
        RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: capturedAt)
    }

    func testDemoRoomGivesFullDimensions() throws {
        var surfaces = try demoWalls()
        surfaces.append(try floor(center: SIMD3(0, 0, 0), widthX: 8, widthZ: 6))
        let room = geometry(surfaces: surfaces)

        let floorY = try XCTUnwrap(room.floorY)
        let ceilingY = try XCTUnwrap(room.ceilingY)
        XCTAssertEqual(floorY, 0, accuracy: 1e-5)
        XCTAssertEqual(ceilingY, 3, accuracy: 1e-5)

        let dimensions = try XCTUnwrap(room.dimensions)
        let height = try XCTUnwrap(dimensions.heightMeters)
        let floorArea = try XCTUnwrap(dimensions.floorAreaSquareMeters)
        let volume = try XCTUnwrap(dimensions.volumeCubicMeters)
        XCTAssertEqual(dimensions.widthMeters, 8, accuracy: 1e-4)
        XCTAssertEqual(dimensions.lengthMeters, 6, accuracy: 1e-4)
        XCTAssertEqual(height, 3, accuracy: 1e-4)
        XCTAssertEqual(floorArea, 48, accuracy: 1e-4)
        XCTAssertEqual(volume, 144, accuracy: 1e-3)
        XCTAssertFalse(dimensions.volumeIsApproximate)
    }

    func testWallsWithNoFloorSurfaceGivesApproximateVolume() throws {
        let room = geometry(surfaces: try demoWalls())

        let dimensions = try XCTUnwrap(room.dimensions)
        let volume = try XCTUnwrap(dimensions.volumeCubicMeters)
        XCTAssertEqual(volume, 144, accuracy: 1e-3)
        XCTAssertTrue(dimensions.volumeIsApproximate)
    }

    func testNoSurfacesGivesNilDimensionsAndFloorY() {
        let room = geometry(surfaces: [])
        XCTAssertNil(room.dimensions)
        XCTAssertNil(room.floorY)
        XCTAssertNil(room.ceilingY)
        XCTAssertNil(room.boundsMin)
        XCTAssertNil(room.boundsMax)
    }

    func testSpatialContextMirrorsFloorAndCeiling() throws {
        let room = geometry(surfaces: try demoWalls())
        let context = room.spatialContext
        let floorY = try XCTUnwrap(context.floorY)
        let ceilingY = try XCTUnwrap(context.ceilingY)
        XCTAssertEqual(floorY, 0, accuracy: 1e-5)
        XCTAssertEqual(ceilingY, 3, accuracy: 1e-5)
    }
}
