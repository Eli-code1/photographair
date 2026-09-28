import XCTest
@testable import IndoorAirMapperCore

/// After a rescan the doors and windows have new surface ids. A rescan is a new look at the room: the
/// state is what the new scan says, and answers given for the earlier scan's doors and windows are only
/// listed, as "from an earlier scan". Nothing is deleted.
final class OpeningRescanLinkTests: XCTestCase {
    private let start = OpeningTestRooms.start
    private let oldDoorID = UUID()
    private let oldWindowID = UUID()

    /// The classroom scanned again: the south door ("Door 2") and the east window ("Window 2") have new ids,
    /// and the new scan says the door is closed.
    private func rescanned() throws -> RoomGeometry {
        var geometry = try OpeningTestRooms.classroom()
        for id in [OpeningTestRooms.southDoorID, OpeningTestRooms.eastWindowID] {
            let index = try XCTUnwrap(geometry.surfaces.firstIndex { $0.id == id })
            geometry.surfaces[index].id = UUID()
        }
        return geometry
    }

    private func oldAnswers() throws -> OpeningStateLog {
        try OpeningStateLog(roomID: UUID())
            .appending(.change(target: .surface(oldDoorID), targetName: "Door 2", surfaceKind: .door, from: "closed", to: "open",
                               occurredAt: start, recordedAt: start, source: .user))
            .appending(.change(target: .surface(oldWindowID), targetName: "Window 2", surfaceKind: .window, from: "closed", to: "open",
                               occurredAt: start, recordedAt: start, source: .user))
    }

    func testADoorIsWhatTheNewScanSaysNotTheEarlierAnswer() throws {
        let openings = RoomOpenings(room: nil, geometry: try rescanned(), annotations: RoomAnnotations(roomID: UUID()), log: try oldAnswers())
        XCTAssertEqual(openings.items.first { $0.name == "Door 2" }?.resolved, ResolvedOpeningState(state: .closed, basis: .scan))
    }

    func testAWindowIsNotKnownUntilTheUserAnswersAgain() throws {
        let openings = RoomOpenings(room: nil, geometry: try rescanned(), annotations: RoomAnnotations(roomID: UUID()), log: try oldAnswers())
        XCTAssertEqual(openings.items.first { $0.name == "Window 2" }?.resolved, ResolvedOpeningState(state: .unknown, basis: .none))
    }

    func testTheChangeListShowsTheEarlierAnswersAsFromAnEarlierScan() throws {
        let geometry = try rescanned()
        let log = try oldAnswers()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let rows = OpeningStateText.rows(for: log, now: start, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"),
                                         currentSurfaceIDs: Set(geometry.surfaces.map(\.id)))
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.contains { $0.text.hasSuffix("Window 2 (from an earlier scan) opened") }, "\(rows.map(\.text))")
        XCTAssertTrue(rows.contains { $0.text.hasSuffix("Door 2 (from an earlier scan) opened") }, "\(rows.map(\.text))")
        XCTAssertEqual(log.entries.count, 2, "nothing is deleted")
        let same = OpeningStateText.rows(for: log, now: start, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"),
                                         currentSurfaceIDs: [oldDoorID, oldWindowID])
        XCTAssertTrue(same.allSatisfy { !$0.text.contains("earlier scan") })
    }
}
