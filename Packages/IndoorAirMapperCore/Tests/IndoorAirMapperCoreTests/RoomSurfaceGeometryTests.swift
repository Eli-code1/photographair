import XCTest
import simd
@testable import IndoorAirMapperCore

final class RoomSurfaceGeometryTests: XCTestCase {
    private func assertEqual(_ actual: SIMD3<Float>, _ expected: SIMD3<Float>, accuracy: Float = 1e-5, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.z, expected.z, accuracy: accuracy, file: file, line: line)
    }

    func testIdentityWallCornersAndNormal() {
        let wall = RoomSurface(kind: .wall, transform: .identity, dimensions: CodableVector3(x: 4, y: 2.5, z: 0))
        let corners = wall.worldCorners

        XCTAssertEqual(corners.count, 4)
        assertEqual(corners[0], SIMD3(-2, -1.25, 0))
        assertEqual(corners[1], SIMD3(2, -1.25, 0))
        assertEqual(corners[2], SIMD3(2, 1.25, 0))
        assertEqual(corners[3], SIMD3(-2, 1.25, 0))
        assertEqual(wall.worldNormal, SIMD3(0, 0, 1))
    }

    func testFloorRotatedMinusNinetyAboutXFacesUp() throws {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(1, 0, 2, 1)
        let floor = RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: 6, y: 8, z: 0))

        assertEqual(floor.worldNormal, SIMD3(0, 1, 0))
        for corner in floor.worldCorners {
            XCTAssertEqual(corner.y, 0, accuracy: 1e-5)
        }
    }

    func testTranslatedSurfaceCornersFollowTransform() throws {
        let door = RoomSurface(kind: .door, transform: try SpatialTransform(translation: SIMD3(1, 1, -3)), dimensions: CodableVector3(x: 1, y: 2, z: 0))
        assertEqual(door.worldCorners[0], SIMD3(0.5, 0, -3))
        assertEqual(door.worldCorners[2], SIMD3(1.5, 2, -3))
    }
}
