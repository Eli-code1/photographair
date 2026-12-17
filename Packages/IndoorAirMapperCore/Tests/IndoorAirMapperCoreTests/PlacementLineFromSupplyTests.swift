import XCTest
import simd
@testable import IndoorAirMapperCore

/// The straight line from a supply to a spot, as the facts for the on-device model state it.
final class PlacementLineFromSupplyTests: XCTestCase {
    /// A vent of unknown type is taken as a supply by the guidance (audit H14), so its facts trace the line too.
    func testAVentOfUnknownTypeGetsTheLineASupplyGets() throws {
        var room = try PlacementTestRooms.smallRoom()
        room.annotations.hvac[0].type = .unknown
        let facts = PlacementTestRooms.facts(room.geometry, room.annotations)
        XCTAssertFalse(facts.candidates.isEmpty)
        for candidate in facts.candidates {
            let vent = try XCTUnwrap(candidate.vents.first { $0.label == "V1" })
            XCTAssertNotNil(vent.lineFromSupply, candidate.id)
            XCTAssertNil(try XCTUnwrap(candidate.vents.first { $0.label == "V2" }).lineFromSupply, "a return has none")
        }
    }

    /// A doorway, an open door, an opening or an open window in a wall lets the line through. RoomPlan's wall runs
    /// across it, so the wall alone read as blocking.
    func testTheLineGoesThroughAnOpenWayInAWall() throws {
        let wall = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(0, 1.5, 0), width: 8, height: 3, yaw: 0)
        let supply = SIMD3<Float>(-2, 1.0, -2)
        let spot = SIMD3<Float>(-2, 0.8, 2)
        let ways: [(String, RoomSurface)] = [
            ("opening", try AirflowTestRooms.verticalSurface(.opening, center: SIMD3(-2, 1.0, 0), width: 1.2, height: 2.0, yaw: 0)),
            ("open door", try AirflowTestRooms.verticalSurface(.door, center: SIMD3(-2, 1.0, 0.03), width: 0.9, height: 2.0, yaw: 0, doorIsOpen: true)),
            ("open window", try AirflowTestRooms.verticalSurface(.window, center: SIMD3(-2, 0.9, 0), width: 1.0, height: 1.0, yaw: 0, doorIsOpen: true)),
        ]
        for (name, way) in ways {
            let room = try XCTUnwrap(PlacementGeometry(geometry: try AirflowTestRooms.standardRoom(extraSurfaces: [wall, way]),
                                                       annotations: RoomAnnotations(roomID: PlacementTestRooms.roomID)))
            XCTAssertEqual(room.lineFromSupply(supply, to: spot, supportingObjectID: nil), .clear, name)
            XCTAssertEqual(room.lineFromSupply(SIMD3(2, 1.0, -2), to: SIMD3(2, 0.8, 2), supportingObjectID: nil), .blocked(by: "a wall"),
                           "\(name): beside it the wall still blocks")
        }
    }

    /// A closed door, or one whose state isn't known, blocks the line, and the facts name the door, not the wall.
    func testAClosedDoorBlocksTheLineByName() throws {
        let wall = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(0, 1.5, 0), width: 8, height: 3, yaw: 0)
        for state in [false, nil] as [Bool?] {
            let door = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(-2, 1.0, 0.03), width: 0.9, height: 2.0, yaw: 0, doorIsOpen: state)
            let room = try XCTUnwrap(PlacementGeometry(geometry: try AirflowTestRooms.standardRoom(extraSurfaces: [wall, door]),
                                                       annotations: RoomAnnotations(roomID: PlacementTestRooms.roomID)))
            XCTAssertEqual(room.lineFromSupply(SIMD3(-2, 1.0, -2), to: SIMD3(-2, 0.8, 2), supportingObjectID: nil), .blocked(by: "D1"),
                           String(describing: state))
        }
    }
}
