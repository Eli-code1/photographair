import XCTest
@testable import IndoorAirMapperCore

/// After a rescan the doors and windows have new surface ids. Entries of an id that is gone stay in the
/// log, keep their link by the door's name, and the change list says they are from an earlier scan.
final class OpeningRescanLinkTests: XCTestCase {
    private let start = OpeningTestRooms.start
    private let oldSouthDoorID = UUID()

    /// The classroom scanned again: the south door (named "Door 2") has a new id.
    private func rescanned() throws -> RoomGeometry {
        var geometry = try OpeningTestRooms.classroom()
        let index = try XCTUnwrap(geometry.surfaces.firstIndex { $0.id == OpeningTestRooms.southDoorID })
        geometry.surfaces[index].id = UUID()
        geometry.surfaces[index].doorIsOpen = nil
        return geometry
    }

    private func log(name: String) throws -> OpeningStateLog {
        try OpeningStateLog(roomID: UUID()).appending(.change(
            target: .surface(oldSouthDoorID), targetName: name, surfaceKind: .door, from: "closed", to: "open",
            occurredAt: start, recordedAt: start, source: .user
        ))
    }

    func testAnEntryOfAGoneDoorCountsForTheDoorWithTheSameName() throws {
        let geometry = try rescanned()
        let openings = RoomOpenings(room: nil, geometry: geometry, annotations: RoomAnnotations(roomID: UUID()), log: try log(name: "Door 2"))
        let door2 = try XCTUnwrap(openings.items.first { $0.name == "Door 2" })
        XCTAssertEqual(door2.resolved, ResolvedOpeningState(state: .open, basis: .own))
        XCTAssertEqual(openings.items.first { $0.name == "Door 1" }?.resolved.basis, .scan, "Door 1 is not linked")
    }

    func testNoDoorWithThatNameMeansNoLink() throws {
        let openings = RoomOpenings(room: nil, geometry: try rescanned(), annotations: RoomAnnotations(roomID: UUID()), log: try log(name: "Hall door"))
        XCTAssertEqual(openings.items.first { $0.name == "Door 2" }?.resolved.state, .unknown)
    }

    func testTheChangeListSaysFromAnEarlierScanAndKeepsTheEntry() throws {
        let geometry = try rescanned()
        let log = try log(name: "Door 2")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let rows = OpeningStateText.rows(for: log, now: start, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"),
                                         currentSurfaceIDs: Set(geometry.surfaces.map(\.id)))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows[0].text.hasSuffix("Door 2 (from an earlier scan) opened"), rows[0].text)
        XCTAssertEqual(log.entries.count, 1)
        let current = OpeningStateText.rows(for: log, now: start, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"),
                                            currentSurfaceIDs: [oldSouthDoorID])
        XCTAssertTrue(current[0].text.hasSuffix("Door 2 opened"))
    }
}
