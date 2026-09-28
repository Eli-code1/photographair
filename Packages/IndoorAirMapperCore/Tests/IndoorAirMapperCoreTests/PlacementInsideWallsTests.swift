import XCTest
import simd
@testable import IndoorAirMapperCore

/// A suggested spot is always inside the walls of the room. RoomPlan reports the floor as one rectangle,
/// and in a room that is no rectangle that floor reaches behind the walls (found in a real room of the
/// owner on 2026-09-28: the floor was 5.33 by 5.51 m, the walls had a notch).
final class PlacementInsideWallsTests: XCTestCase {
    private static let date = AirflowTestRooms.date
    private static let roomID = UUID(uuidString: "0B7E57A1-0000-4000-8000-0000000000A1") ?? UUID()

    private func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        let yaw = atan2(along.x, along.y) + .pi / 2
        return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, 1.5, middle.y), width: simd_length(along), height: 3, yaw: yaw)
    }

    private func floor(center: SIMD2<Float>, width: Float, length: Float) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        matrix.columns.3 = SIMD4(center.x, 0, center.y, 1)
        return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: length, z: 0))
    }

    /// An L: 8 by 6 m with the 4 by 3 m corner at +X, +Z cut away, and ONE floor rectangle of 8 by 6 m
    /// under all of it, as RoomPlan reports it.
    private func lShapedRoom(objects: [RoomObject] = []) throws -> RoomGeometry {
        let outline: [SIMD2<Float>] = [SIMD2(-4, -3), SIMD2(4, -3), SIMD2(4, 0), SIMD2(0, 0), SIMD2(0, 3), SIMD2(-4, 3)]
        var surfaces = try zip(outline, outline.dropFirst() + [outline[0]]).map { try wall($0, $1) }
        surfaces.append(try floor(center: .zero, width: 8, length: 6))
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: objects, capturedAt: Self.date)
    }

    private func isInsideL(_ point: SIMD3<Float>, margin: Float = 0) -> Bool {
        let inBox = point.x >= -4 + margin && point.x <= 4 - margin && point.z >= -3 + margin && point.z <= 3 - margin
        let inCutAway = point.x > 0 - margin && point.z > 0 - margin
        return inBox && !inCutAway
    }

    private func candidates(in geometry: RoomGeometry, standRadius: Float = 0.3) throws -> [PlacementCandidate] {
        let room = try XCTUnwrap(PlacementGeometry(geometry: geometry, annotations: RoomAnnotations(roomID: Self.roomID)))
        return PlacementCandidateGenerator.allCandidates(in: room, footprint: .forKind("Apollo"), floorClearanceRadius: standRadius)
    }

    func testNoFloorSpotLiesBehindTheWallsOfAnLShapedRoom() throws {
        let spots = try candidates(in: try lShapedRoom()).filter { $0.supportingObject == nil }
        XCTAssertFalse(spots.isEmpty)
        let outside = spots.filter { !isInsideL($0.position) }
        XCTAssertTrue(outside.isEmpty, "\(outside.count) of \(spots.count) floor spots lie behind the walls, for example \(String(describing: outside.first?.position))")
    }

    func testFloorSpotsKeepTheirDistanceFromTheWallsOfTheNotch() throws {
        let radius: Float = 0.3
        let spots = try candidates(in: try lShapedRoom(), standRadius: radius).filter { $0.supportingObject == nil }
        let tooClose = spots.filter { !isInsideL($0.position, margin: radius - 0.001) }
        XCTAssertTrue(tooClose.isEmpty, "\(tooClose.count) floor spots are closer than \(radius) m to a wall, for example \(String(describing: tooClose.first?.position))")
    }

    func testBothArmsOfTheLStillGetFloorSpots() throws {
        let spots = try candidates(in: try lShapedRoom()).filter { $0.supportingObject == nil }
        XCTAssertTrue(spots.contains { $0.position.x < -1 && $0.position.z > 1 }, "no spot in the arm at -X, +Z")
        XCTAssertTrue(spots.contains { $0.position.x > 1 && $0.position.z < -1 }, "no spot in the arm at +X, -Z")
    }

    func testATableBehindTheWallsGivesNoSpot() throws {
        let inside = try AirflowTestRooms.object("table", center: SIMD3(-2, 0.375, 0), size: SIMD3(1.2, 0.75, 0.8))
        let behind = try AirflowTestRooms.object("table", center: SIMD3(2, 0.375, 1.5), size: SIMD3(1.2, 0.75, 0.8))
        let spots = try candidates(in: try lShapedRoom(objects: [inside, behind])).filter { $0.supportingObject != nil }
        XCTAssertTrue(spots.contains { $0.supportingObject?.object.id == inside.id }, "the table inside the room gives no spot")
        XCTAssertFalse(spots.contains { $0.supportingObject?.object.id == behind.id }, "the table behind the walls gives a spot")
    }

    func testEverySuggestionOfTheAdvisorIsInsideTheWalls() throws {
        let behind = try AirflowTestRooms.object("table", center: SIMD3(2, 0.375, 1.5), size: SIMD3(1.2, 0.75, 0.8))
        let geometry = try lShapedRoom(objects: [behind])
        for standAvailable in [true, false] {
            let result = PlacementGuidanceAdvisor.advise(
                roomID: Self.roomID, geometry: geometry, annotations: RoomAnnotations(roomID: Self.roomID),
                samplerKind: "Apollo", standAvailable: standAvailable, now: Self.date
            )
            for suggestion in result.suggestions {
                XCTAssertTrue(isInsideL(suggestion.basePosition.simd), "stand \(standAvailable): \(suggestion.basePosition) lies behind the walls")
            }
            if standAvailable {
                XCTAssertFalse(result.suggestions.isEmpty)
            }
        }
    }

    /// A partial scan: two walls that meet, and a floor. There is no outline to close, so the floor decides as before.
    func testARoomWithTwoWallsStillGetsFloorSpots() throws {
        let surfaces = [
            try wall(SIMD2(-2, -2), SIMD2(2, -2)),
            try wall(SIMD2(-2, -2), SIMD2(-2, 2)),
            try floor(center: .zero, width: 4, length: 4),
        ]
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: Self.date)
        XCTAssertFalse(try candidates(in: geometry).isEmpty)
    }

    /// The box room of the other tests must not lose spots.
    func testARectangularRoomKeepsItsSpots() throws {
        let geometry = try AirflowTestRooms.standardRoom()
        let spots = try candidates(in: geometry).filter { $0.supportingObject == nil }
        XCTAssertGreaterThan(spots.count, 50)
    }
}
