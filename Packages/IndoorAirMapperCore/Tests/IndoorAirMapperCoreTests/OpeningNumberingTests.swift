import XCTest
import simd
@testable import IndoorAirMapperCore

final class OpeningNumberingTests: XCTestCase {
    private let annotations = RoomAnnotations(roomID: UUID())

    func testDoorsAndWindowsAreNumberedSeparately() throws {
        let names = OpeningNumbering.names(in: try OpeningTestRooms.classroom(), annotations: annotations)
        XCTAssertEqual(Set(names.values), ["Door 1", "Door 2", "Window 1", "Window 2"])
        XCTAssertEqual(names.count, 4, "walls and the floor get no name")
    }

    func testTheOrderFollowsTheWallsFromTheLongestWall() throws {
        let geometry = try OpeningTestRooms.classroom()
        let names = OpeningNumbering.names(in: geometry, annotations: annotations)
        // Longest walls are south and north (8 m); the tie is broken by the wall id, so the walk
        // starts at the south wall's first corner (x = -4, z = -3) and turns counterclockwise seen
        // from above: west window, north door, east window, then the south door.
        let ordered = OpeningNumbering.orderedSurfaces(in: geometry)
        XCTAssertEqual(ordered.map(\.id), [OpeningTestRooms.westWindowID, OpeningTestRooms.northDoorID, OpeningTestRooms.eastWindowID, OpeningTestRooms.southDoorID])
        XCTAssertEqual(names[OpeningTestRooms.northDoorID], "Door 1")
        XCTAssertEqual(names[OpeningTestRooms.southDoorID], "Door 2")
        XCTAssertEqual(names[OpeningTestRooms.westWindowID], "Window 1")
        XCTAssertEqual(names[OpeningTestRooms.eastWindowID], "Window 2")
    }

    func testTheNumbersDoNotChangeWhenTheRoomIsTurnedAndMoved() throws {
        let geometry = try OpeningTestRooms.classroom()
        let before = OpeningNumbering.names(in: geometry, annotations: annotations)
        for radians in [Float(0.3), 1.2, 2.5, -2.0, 3.1] {
            let turned = try OpeningTestRooms.rotated(geometry, radians: radians, offset: SIMD3(7, 0.2, -3))
            XCTAssertEqual(OpeningNumbering.names(in: turned, annotations: annotations), before, "turned by \(radians)")
        }
    }

    func testTheOrderDoesNotDependOnTheOrderOfTheSurfacesInTheFile() throws {
        let geometry = try OpeningTestRooms.classroom()
        var shuffled = geometry
        shuffled.surfaces.reverse()
        XCTAssertEqual(OpeningNumbering.names(in: shuffled, annotations: annotations), OpeningNumbering.names(in: geometry, annotations: annotations))
    }

    func testAUserNameReplacesTheNumberAndBlankNamesAreIgnored() throws {
        var named = annotations
        named.openings = [
            OpeningAnnotation(surfaceID: OpeningTestRooms.southDoorID, name: "  Hall door "),
            OpeningAnnotation(surfaceID: OpeningTestRooms.northDoorID, name: "   "),
        ]
        let names = OpeningNumbering.names(in: try OpeningTestRooms.classroom(), annotations: named)
        XCTAssertEqual(names[OpeningTestRooms.southDoorID], "Hall door")
        XCTAssertEqual(names[OpeningTestRooms.northDoorID], "Door 1")
    }

    func testARoomWithoutWallsStillNumbersItsDoors() throws {
        var geometry = try OpeningTestRooms.classroom()
        geometry.surfaces.removeAll { $0.kind == .wall || $0.kind == .floor }
        let names = OpeningNumbering.names(in: geometry, annotations: annotations)
        XCTAssertEqual(Set(names.values), ["Door 1", "Door 2", "Window 1", "Window 2"])
    }
}
