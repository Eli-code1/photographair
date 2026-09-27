import XCTest
import simd
@testable import IndoorAirMapperCore

/// Taps on the saved room model in the 3D review: a camera ray against every surface rectangle and
/// every object box of `RoomGeometry`.
final class RoomModelRaycasterTests: XCTestCase {
    private let down = SIMD3<Float>(0, -1, 0)

    private func assertEqual(_ actual: SIMD3<Float>?, _ expected: SIMD3<Float>, accuracy: Float = 1e-4, file: StaticString = #filePath, line: UInt = #line) {
        guard let actual else { return XCTFail("no vector", file: file, line: line) }
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.z, expected.z, accuracy: accuracy, file: file, line: line)
    }

    private func transform(rotation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), at position: SIMD3<Float>) throws -> SpatialTransform {
        var matrix = simd_float4x4(rotation)
        matrix.columns.3 = SIMD4<Float>(position, 1)
        return try SpatialTransform(validating: matrix)
    }

    /// 8 m by 6 m, facing up, at y = 0 (RoomPlan floors are rotated -90 degrees about X).
    private func floor() throws -> RoomSurface {
        RoomSurface(kind: .floor, transform: try transform(rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)), at: .zero), dimensions: CodableVector3(x: 8, y: 6, z: 0))
    }

    /// Identity orientation: the rectangle spans X and Y, its normal is world +Z.
    private func wall(z: Float, width: Float = 8, height: Float = 3) throws -> RoomSurface {
        RoomSurface(kind: .wall, transform: try transform(at: SIMD3<Float>(0, height / 2, z)), dimensions: CodableVector3(x: width, y: height, z: 0))
    }

    private func table() throws -> RoomObject {
        RoomObject(category: "table", transform: try transform(at: SIMD3<Float>(0, 0.375, 0)), dimensions: CodableVector3(x: 1.6, y: 0.75, z: 0.8))
    }

    private func geometry(surfaces: [RoomSurface] = [], objects: [RoomObject] = []) -> RoomGeometry {
        RoomGeometry(source: .fixture, surfaces: surfaces, objects: objects, capturedAt: Date(timeIntervalSince1970: 0))
    }

    // MARK: Surfaces

    func testHitOnTheFloorFromAbove() throws {
        let floor = try floor()
        let hit = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(1, 5, 2), direction: down, in: geometry(surfaces: [floor])))

        assertEqual(hit.position, SIMD3<Float>(1, 0, 2))
        assertEqual(hit.normal, SIMD3<Float>(0, 1, 0))
        XCTAssertEqual(hit.target, .surface(kind: .floor, id: floor.id))
        XCTAssertEqual(hit.distance, 5, accuracy: 1e-4)
    }

    func testWallNormalFacesTheCameraFromBothSides() throws {
        let wall = try wall(z: 0)
        let room = geometry(surfaces: [wall])

        let front = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(1, 1, 3), direction: SIMD3<Float>(0, 0, -1), in: room))
        assertEqual(front.position, SIMD3<Float>(1, 1, 0))
        assertEqual(front.normal, SIMD3<Float>(0, 0, 1))

        let back = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(1, 1, -3), direction: SIMD3<Float>(0, 0, 1), in: room))
        assertEqual(back.position, SIMD3<Float>(1, 1, 0))
        assertEqual(back.normal, SIMD3<Float>(0, 0, -1))
        XCTAssertEqual(back.target, .surface(kind: .wall, id: wall.id))
    }

    func testTheNearestOfTwoSurfacesWins() throws {
        let near = try wall(z: 0)
        let far = try wall(z: -2)
        // Listed far first, so the order of the input does not decide.
        let hit = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 1, 3), direction: SIMD3<Float>(0, 0, -1), in: geometry(surfaces: [far, near])))

        XCTAssertEqual(hit.target, .surface(kind: .wall, id: near.id))
        XCTAssertEqual(hit.distance, 3, accuracy: 1e-4)
    }

    func testRayParallelToASurfaceMisses() throws {
        let room = geometry(surfaces: [try floor()])
        XCTAssertNil(RoomModelRaycaster.raycast(origin: SIMD3<Float>(-5, 1, 0), direction: SIMD3<Float>(1, 0, 0), in: room))
        XCTAssertNil(RoomModelRaycaster.raycast(origin: SIMD3<Float>(-5, 0, 0), direction: SIMD3<Float>(1, 0, 0), in: room), "A ray lying in the plane itself")
    }

    func testRayStartingBehindASurfaceMisses() throws {
        let room = geometry(surfaces: [try wall(z: 0)])
        XCTAssertNil(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 1, -1), direction: SIMD3<Float>(0, 0, -1), in: room))
    }

    func testRotatedWall() throws {
        let rotation = simd_quatf(angle: .pi / 6, axis: SIMD3<Float>(0, 1, 0))
        let center = SIMD3<Float>(2, 1.5, 0)
        let wall = RoomSurface(kind: .wall, transform: try transform(rotation: rotation, at: center), dimensions: CodableVector3(x: 4, y: 3, z: 0))
        let room = geometry(surfaces: [wall])
        let normal = rotation.act(SIMD3<Float>(0, 0, 1))
        let along = rotation.act(SIMD3<Float>(1, 0, 0))

        let hit = try XCTUnwrap(RoomModelRaycaster.raycast(origin: center + normal * 2, direction: -normal, in: room))
        assertEqual(hit.position, center)
        assertEqual(hit.normal, normal)
        XCTAssertEqual(hit.distance, 2, accuracy: 1e-4)

        XCTAssertNotNil(RoomModelRaycaster.raycast(origin: center + along * 1.9 + normal * 2, direction: -normal, in: room), "Inside the 4 m width")
        XCTAssertNil(RoomModelRaycaster.raycast(origin: center + along * 2.1 + normal * 2, direction: -normal, in: room), "Past the edge")
    }

    func testDegenerateSurfaceAndBoxOfSizeZeroAreNeverHit() throws {
        let flat = RoomSurface(kind: .wall, transform: try transform(at: SIMD3<Float>(0, 1, 0)), dimensions: CodableVector3(x: 0, y: 3, z: 0))
        let empty = RoomObject(category: "table", transform: try transform(at: SIMD3<Float>(0, 1, -1)), dimensions: CodableVector3(x: 1, y: 0, z: 1))
        let room = geometry(surfaces: [flat], objects: [empty])
        XCTAssertNil(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 1, 3), direction: SIMD3<Float>(0, 0, -1), in: room))
    }

    func testMiss() throws {
        let room = geometry(surfaces: [try floor(), try wall(z: -3)], objects: [try table()])
        XCTAssertNil(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 5, 0), direction: SIMD3<Float>(0, 1, 0), in: room))
        XCTAssertNil(RoomModelRaycaster.raycast(origin: SIMD3<Float>(20, 5, 0), direction: down, in: room), "Outside the floor rectangle")
    }

    func testRayThatIsNotUsableReturnsNoHit() throws {
        let room = geometry(surfaces: [try floor()])
        XCTAssertNil(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 5, 0), direction: .zero, in: room))
        XCTAssertNil(RoomModelRaycaster.raycast(origin: SIMD3<Float>(.nan, 5, 0), direction: down, in: room))
        XCTAssertNil(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 5, 0), direction: SIMD3<Float>(0, -.infinity, 0), in: room))
    }

    func testDirectionNeedNotBeUnitLength() throws {
        let hit = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 5, 0), direction: down * 10, in: geometry(surfaces: [try floor()])))
        XCTAssertEqual(hit.distance, 5, accuracy: 1e-4)
    }

    func testWindowInItsWallWinsOverTheWallAtTheSameDistance() throws {
        let wall = try wall(z: 0)
        let window = RoomSurface(kind: .window, transform: try transform(at: SIMD3<Float>(1, 1.5, 0)), dimensions: CodableVector3(x: 1.2, y: 1, z: 0), parentID: wall.id)
        let hit = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(1, 1.5, 3), direction: SIMD3<Float>(0, 0, -1), in: geometry(surfaces: [window, wall].reversed())))
        XCTAssertEqual(hit.target, .surface(kind: .window, id: window.id))
    }

    func testOpenDoorsAndOpeningsAreHitLikeOtherSurfaces() throws {
        let door = RoomSurface(kind: .door, transform: try transform(at: SIMD3<Float>(0, 1, 0)), dimensions: CodableVector3(x: 0.9, y: 2, z: 0), doorIsOpen: true)
        let opening = RoomSurface(kind: .opening, transform: try transform(at: SIMD3<Float>(3, 1, 0)), dimensions: CodableVector3(x: 1, y: 2, z: 0))
        let room = geometry(surfaces: [door, opening])
        XCTAssertEqual(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 1, 2), direction: SIMD3<Float>(0, 0, -1), in: room)?.target, .surface(kind: .door, id: door.id))
        XCTAssertEqual(RoomModelRaycaster.raycast(origin: SIMD3<Float>(3, 1, 2), direction: SIMD3<Float>(0, 0, -1), in: room)?.target, .surface(kind: .opening, id: opening.id))
    }

    // MARK: Objects

    func testTableTopWinsOverTheFloorUnderIt() throws {
        let table = try table()
        let hit = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0.2, 3, 0.1), direction: down, in: geometry(surfaces: [try floor()], objects: [table])))

        assertEqual(hit.position, SIMD3<Float>(0.2, 0.75, 0.1))
        assertEqual(hit.normal, SIMD3<Float>(0, 1, 0))
        XCTAssertEqual(hit.target, .object(category: "table", id: table.id, face: .top))
        XCTAssertEqual(hit.distance, 2.25, accuracy: 1e-4)
    }

    func testSideOfAnObject() throws {
        let table = try table()
        let hit = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(3, 0.5, 0), direction: SIMD3<Float>(-1, 0, 0), in: geometry(objects: [table])))
        assertEqual(hit.position, SIMD3<Float>(0.8, 0.5, 0))
        assertEqual(hit.normal, SIMD3<Float>(1, 0, 0))
        XCTAssertEqual(hit.target, .object(category: "table", id: table.id, face: .side))
    }

    func testRotatedObjectBox() throws {
        let rotation = simd_quatf(angle: .pi / 4, axis: SIMD3<Float>(0, 1, 0))
        let center = SIMD3<Float>(1, 0.5, -1)
        let box = RoomObject(category: "storage", transform: try transform(rotation: rotation, at: center), dimensions: CodableVector3(x: 2, y: 1, z: 0.5))
        let room = geometry(objects: [box])
        let localX = rotation.act(SIMD3<Float>(1, 0, 0))
        let localZ = rotation.act(SIMD3<Float>(0, 0, 1))

        let end = try XCTUnwrap(RoomModelRaycaster.raycast(origin: center + localX * 5, direction: -localX, in: room))
        XCTAssertEqual(end.distance, 4, accuracy: 1e-4)
        assertEqual(end.normal, localX)
        XCTAssertEqual(end.target, .object(category: "storage", id: box.id, face: .side))

        let front = try XCTUnwrap(RoomModelRaycaster.raycast(origin: center + localZ * 3, direction: -localZ, in: room))
        XCTAssertEqual(front.distance, 2.75, accuracy: 1e-4)
        assertEqual(front.normal, localZ)

        // Just past the rotated corner along local Z: inside the axis-aligned bounds, outside the box.
        XCTAssertNil(RoomModelRaycaster.raycast(origin: center + localX * 1.05 + localZ * 3, direction: -localZ, in: room))
    }

    func testRayOriginInsideAnObjectBoxIgnoresThatBox() throws {
        let floor = try floor()
        let hit = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 0.3, 0), direction: down, in: geometry(surfaces: [floor], objects: [try table()])))
        XCTAssertEqual(hit.target, .surface(kind: .floor, id: floor.id))
        XCTAssertEqual(hit.distance, 0.3, accuracy: 1e-4)
    }

    func testUndersideOfAnObject() throws {
        let table = try table()
        // A box standing off the floor, seen from below.
        let shelf = RoomObject(category: "storage", transform: try transform(at: SIMD3<Float>(0, 2, 0)), dimensions: CodableVector3(x: 1, y: 0.4, z: 0.4))
        let hit = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 1, 0), direction: SIMD3<Float>(0, 1, 0), in: geometry(objects: [table, shelf])))
        XCTAssertEqual(hit.target, .object(category: "storage", id: shelf.id, face: .bottom))
        assertEqual(hit.normal, SIMD3<Float>(0, -1, 0))
    }

    // MARK: Ceiling

    /// RoomPlan reports no ceiling surface. The ceiling is the top of the walls over the room's
    /// footprint, and it is only hit from below, because it is not drawn and must not catch taps
    /// from a camera looking down into the room.
    func testCeilingIsHitFromBelowOnly() throws {
        let floor = try floor()
        let room = geometry(surfaces: [floor, try wall(z: -3), try wall(z: 3)])

        let up = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(1, 1.5, 0), direction: SIMD3<Float>(0, 1, 0), in: room))
        XCTAssertEqual(up.target, .ceiling)
        assertEqual(up.position, SIMD3<Float>(1, 3, 0))
        assertEqual(up.normal, SIMD3<Float>(0, -1, 0))

        let fromAbove = try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3<Float>(1, 8, 0), direction: down, in: room))
        XCTAssertEqual(fromAbove.target, .surface(kind: .floor, id: floor.id))
    }

    func testNoCeilingWithoutWalls() throws {
        XCTAssertNil(RoomModelRaycaster.raycast(origin: SIMD3<Float>(0, 1, 0), direction: SIMD3<Float>(0, 1, 0), in: geometry(surfaces: [try floor()])))
    }
}
