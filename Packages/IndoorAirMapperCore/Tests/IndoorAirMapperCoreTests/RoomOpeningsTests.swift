import XCTest
@testable import IndoorAirMapperCore

final class RoomOpeningsTests: XCTestCase {
    private let start = OpeningTestRooms.start

    private func openings(room: RoomRecord?, log: OpeningStateLog? = nil) throws -> RoomOpenings {
        let annotations = RoomAnnotations(roomID: UUID())
        return RoomOpenings(room: room, geometry: try OpeningTestRooms.classroom(), annotations: annotations, log: log ?? OpeningStateLog(roomID: annotations.roomID))
    }

    func testItemsAreDoorsThenWindowsInNumberOrder() throws {
        let items = try openings(room: nil).items
        XCTAssertEqual(items.map(\.name), ["Door 1", "Door 2", "Window 1", "Window 2"])
        XCTAssertEqual(items.first?.id, OpeningTestRooms.northDoorID)
    }

    /// Task b85: the drawing names each door and window as the Doors and windows list does,
    /// a renamed one with its new name.
    func testTheDrawingNamesEachOpeningAsTheListDoes() throws {
        let geometry = try OpeningTestRooms.classroom()
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.setOpeningDetails(OpeningAnnotation(surfaceID: OpeningTestRooms.eastWindowID, name: "By the Sink"))
        let openings = RoomOpenings(room: nil, geometry: geometry, annotations: annotations, log: OpeningStateLog(roomID: annotations.roomID))
        for item in openings.items {
            XCTAssertEqual(openings.drawingPlan(for: item.surface, depth: 0.05)?.namePlate, item.name)
        }
        XCTAssertEqual(openings.item(for: OpeningTestRooms.eastWindowID)?.name, "By the Sink")
        let surface = try XCTUnwrap(OpeningTestRooms.surface(OpeningTestRooms.eastWindowID, in: geometry))
        XCTAssertEqual(openings.drawingPlan(for: surface, depth: 0.05)?.namePlate, "By the Sink")
    }

    func testTheCurrentGeometryMakesOpenDoorsAndWindowsPassages() throws {
        let geometry = try OpeningTestRooms.classroom()
        let room = OpeningTestRooms.room(doors: .unknown, windows: .open)
        let current = try openings(room: room).currentGeometry(geometry)
        let byID = Dictionary(uniqueKeysWithValues: (current?.surfaces ?? []).map { ($0.id, $0) })
        // South door closed from the scan, north door open from the scan, both windows open room-wide.
        XCTAssertEqual(byID[OpeningTestRooms.southDoorID]?.letsAirThrough, false)
        XCTAssertEqual(byID[OpeningTestRooms.northDoorID]?.letsAirThrough, true)
        XCTAssertEqual(byID[OpeningTestRooms.eastWindowID]?.letsAirThrough, true)
        XCTAssertEqual(byID[OpeningTestRooms.westWindowID]?.letsAirThrough, true)
        XCTAssertEqual(current?.surfaces.filter { $0.kind == .wall }.allSatisfy { !$0.letsAirThrough }, true)
        XCTAssertEqual(current?.surfaces.map(\.kind), geometry.surfaces.map(\.kind), "nothing is added, removed, or renamed")
        XCTAssertEqual(current?.surfaces.map(\.transform), geometry.surfaces.map(\.transform))
    }

    func testAClosedStateMakesAScannedOpenDoorAWall() throws {
        let geometry = try OpeningTestRooms.classroom()
        let current = try openings(room: OpeningTestRooms.room(doors: .closed)).currentGeometry(geometry)
        XCTAssertEqual(current?.surfaces.first { $0.id == OpeningTestRooms.northDoorID }?.letsAirThrough, false)
        XCTAssertNil(try openings(room: nil).currentGeometry(nil))
    }

    func testAPlainOpeningIsAlwaysAPassage() throws {
        let surface = RoomSurface(kind: .opening, transform: .identity, dimensions: CodableVector3(x: 1, y: 2, z: 0))
        XCTAssertTrue(surface.letsAirThrough)
    }
}
