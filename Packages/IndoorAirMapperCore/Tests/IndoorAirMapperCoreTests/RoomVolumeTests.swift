import XCTest
import simd
@testable import IndoorAirMapperCore

/// Audit H6: the room's volume feeds the fresh air math (liters per second and the infection estimate), so it
/// follows the floor inside the walls and the walls' own heights, not the floor's rectangle times the tallest wall.
final class RoomVolumeTests: XCTestCase {
    private func room(_ surfaces: [RoomSurface]) -> RoomGeometry {
        RoomGeometry(source: .fixture, surfaces: surfaces, objects: [], capturedAt: AirflowTestRooms.date)
    }

    /// Walls around `outline` in order, each `heights[i]` tall (or `height`), and one floor rectangle around it all.
    private func room(outline: [SIMD2<Float>], height: Float = 3, heights: [Float]? = nil, floor: Bool = true, leaveOut: Int? = nil) throws -> RoomGeometry {
        var surfaces: [RoomSurface] = []
        for (index, pair) in zip(outline, outline.dropFirst() + [outline[0]]).enumerated() where index != leaveOut {
            surfaces.append(try AlcoveTestRoom.wall(pair.0, pair.1, height: heights?[index] ?? height))
        }
        if floor {
            let xs = outline.map(\.x), zs = outline.map(\.y)
            surfaces.append(try AlcoveTestRoom.floor(minimum: SIMD2(xs.min()!, zs.min()!), maximum: SIMD2(xs.max()!, zs.max()!)))
        }
        return room(surfaces)
    }

    /// The audit's example: 8 by 6 m with a 4 by 3 m corner missing.
    private let lShape: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 3), SIMD2(4, 3), SIMD2(4, 6), SIMD2(0, 6)]

    func testAnLShapedRoomCountsOnlyTheFloorInsideItsWalls() throws {
        let dimensions = try XCTUnwrap(try room(outline: lShape).dimensions)
        XCTAssertEqual(try XCTUnwrap(dimensions.floorAreaSquareMeters), 36, accuracy: 0.01, "not the rectangle's 48")
        XCTAssertEqual(try XCTUnwrap(dimensions.volumeCubicMeters), 108, accuracy: 0.05)
        XCTAssertFalse(dimensions.volumeIsApproximate, "the walls close and are all one height")
    }

    func testTheAlcoveRoomCountsItsAlcoveAndNotTheCutCorner() throws {
        let dimensions = try XCTUnwrap(try AlcoveTestRoom.geometry().dimensions)
        // Main room 5.2 by 3.9 m plus the alcove 1.9 by 1.2 m; the floor rectangle is 5.2 by 5.1 m.
        XCTAssertEqual(try XCTUnwrap(dimensions.floorAreaSquareMeters), 22.56, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(dimensions.volumeCubicMeters), 22.56 * 2.5, accuracy: 0.05)
    }

    func testWallsOfDifferentHeightsGiveTheirMeanHeightAndAnApproximateVolume() throws {
        // South 2.4 m, north 4.0 m, east and west 3.2 m: a ceiling that slopes from one side to the other.
        let box: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 6), SIMD2(0, 6)]
        let dimensions = try XCTUnwrap(try room(outline: box, heights: [2.4, 3.2, 4.0, 3.2]).dimensions)
        // Weighted by length: (8 x 2.4 + 6 x 3.2 + 8 x 4.0 + 6 x 3.2) / 28 = 3.2 m, not the tallest wall's 4.0 m.
        XCTAssertEqual(try XCTUnwrap(dimensions.heightMeters), 3.2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(dimensions.volumeCubicMeters), 153.6, accuracy: 0.05)
        XCTAssertTrue(dimensions.volumeIsApproximate)
    }

    func testWallsWithinAFewCentimetersOfEachOtherKeepTheTallest() throws {
        let box: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 6), SIMD2(0, 6)]
        let dimensions = try XCTUnwrap(try room(outline: box, heights: [3.0, 2.98, 3.0, 2.97]).dimensions)
        XCTAssertEqual(try XCTUnwrap(dimensions.heightMeters), 3.0, accuracy: 0.001)
        XCTAssertFalse(dimensions.volumeIsApproximate)
    }

    func testAnOutlineThatDoesNotCloseKeepsTheFloorAndSaysItIsApproximate() throws {
        let dimensions = try XCTUnwrap(try room(outline: lShape, leaveOut: 3).dimensions)
        XCTAssertEqual(try XCTUnwrap(dimensions.floorAreaSquareMeters), 48, accuracy: 0.01)
        XCTAssertTrue(dimensions.volumeIsApproximate)
    }

    func testWallsThatMeetOnlyRoughlyStillClose() throws {
        // Each wall stops 10 cm short of the next, as RoomPlan's walls often do.
        let corners: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 3), SIMD2(4, 3), SIMD2(4, 6), SIMD2(0, 6)]
        var surfaces: [RoomSurface] = []
        for (a, b) in zip(corners, corners.dropFirst() + [corners[0]]) {
            let along = simd_normalize(b - a)
            surfaces.append(try AlcoveTestRoom.wall(a + along * 0.05, b - along * 0.05))
        }
        surfaces.append(try AlcoveTestRoom.floor(minimum: SIMD2(0, 0), maximum: SIMD2(8, 6)))
        let dimensions = try XCTUnwrap(room(surfaces).dimensions)
        XCTAssertEqual(try XCTUnwrap(dimensions.floorAreaSquareMeters), 36, accuracy: 0.3)
        XCTAssertFalse(dimensions.volumeIsApproximate)
    }

    func testABoxRoomKeepsItsNumbers() throws {
        let dimensions = try XCTUnwrap(try AirflowTestRooms.standardRoom().dimensions)
        XCTAssertEqual(try XCTUnwrap(dimensions.floorAreaSquareMeters), 48, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(dimensions.heightMeters), 3, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(dimensions.volumeCubicMeters), 144, accuracy: 1e-3)
        XCTAssertFalse(dimensions.volumeIsApproximate)
        XCTAssertEqual(try XCTUnwrap(DemoClassroom.make().geometry.dimensions?.volumeCubicMeters), 144, accuracy: 0.01, "the demo room is unchanged")
    }

    func testATurnedBoxRoomKeepsItsNumbers() throws {
        let turn = simd_float4x4(simd_quatf(angle: 30 * .pi / 180, axis: SIMD3<Float>(0, 1, 0)))
        let surfaces = try AirflowTestRooms.boxSurfaces(width: 5.3, length: 5.5, height: 2.7).map { surface in
            var turned = surface
            turned.transform = try SpatialTransform(validating: turn * surface.transform.simdMatrix)
            return turned
        }
        let dimensions = try XCTUnwrap(room(surfaces).dimensions)
        XCTAssertEqual(try XCTUnwrap(dimensions.floorAreaSquareMeters), 29.15, accuracy: 0.01)
        XCTAssertFalse(dimensions.volumeIsApproximate)
    }

    func testTheCO2PageLineForARoughSizeIsInTheWordChecks() {
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.roughRoomSizeLine))
    }

    /// Review of task 92, M4: a half wall (a counter or a low partition RoomPlan calls a wall) pulled the height down
    /// to the length weighted mean.
    func testAHalfWallDoesNotPullTheHeightDown() throws {
        var surfaces = try AirflowTestRooms.boxSurfaces(width: 8, length: 6, height: 3)
        surfaces.append(try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(0, 0.55, 0), width: 4, height: 1.1, yaw: 0))
        let dimensions = try XCTUnwrap(room(surfaces).dimensions)
        XCTAssertEqual(try XCTUnwrap(dimensions.heightMeters), 3, accuracy: 0.001)
    }

    /// Review of task 92, L1: walls joined into a crossed shape (a wrong pick near a pillar) gave a far too small area.
    func testACrossedLoopIsNotTrusted() throws {
        let walls = try [
            AlcoveTestRoom.wall(SIMD2(0, 0), SIMD2(6, 6)), AlcoveTestRoom.wall(SIMD2(6, 6), SIMD2(6, 0)),
            AlcoveTestRoom.wall(SIMD2(6, 0), SIMD2(0, 6)), AlcoveTestRoom.wall(SIMD2(0, 6), SIMD2(0, 0)),
        ]
        XCTAssertNil(RoomWallLoop(walls: walls))
        let dimensions = try XCTUnwrap(room(walls + [AlcoveTestRoom.floor(minimum: SIMD2(0, 0), maximum: SIMD2(6, 6))]).dimensions)
        XCTAssertEqual(try XCTUnwrap(dimensions.floorAreaSquareMeters), 36, accuracy: 0.01)
        XCTAssertTrue(dimensions.volumeIsApproximate)
    }

    func testALoopUnderAQuarterOfTheFloorIsNotTrusted() throws {
        let tiny: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1.5, 0), SIMD2(1.5, 1.5), SIMD2(0, 1.5)]
        var surfaces = try zip(tiny, tiny.dropFirst() + [tiny[0]]).map { try AlcoveTestRoom.wall($0, $1) }
        surfaces.append(try AlcoveTestRoom.floor(minimum: SIMD2(0, 0), maximum: SIMD2(8, 6)))
        let dimensions = try XCTUnwrap(room(surfaces).dimensions)
        XCTAssertEqual(try XCTUnwrap(dimensions.floorAreaSquareMeters), 48, accuracy: 0.01)
        XCTAssertTrue(dimensions.volumeIsApproximate)
    }

    /// Review of task 93, F2: an attic room with knee walls on its long sides. The knee walls are set aside as half
    /// walls, so the height reads 3 m; that must at least say it is rough.
    func testWallsSetAsideAsHalfWallsMakeTheHeightRough() throws {
        let box: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 6), SIMD2(0, 6)]
        let dimensions = try XCTUnwrap(try room(outline: box, heights: [1.2, 3.0, 1.2, 3.0]).dimensions)
        XCTAssertTrue(dimensions.volumeIsApproximate)
    }
}
