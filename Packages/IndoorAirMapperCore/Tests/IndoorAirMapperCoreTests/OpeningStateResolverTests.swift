import XCTest
@testable import IndoorAirMapperCore

final class OpeningStateResolverTests: XCTestCase {
    private let start = OpeningTestRooms.start
    private var roomID = UUID()

    private func door(scan: Bool?) throws -> RoomSurface {
        var surface = try XCTUnwrap(OpeningTestRooms.surface(OpeningTestRooms.southDoorID, in: try OpeningTestRooms.classroom()))
        surface.doorIsOpen = scan
        return surface
    }

    private func window() throws -> RoomSurface {
        try XCTUnwrap(OpeningTestRooms.surface(OpeningTestRooms.eastWindowID, in: try OpeningTestRooms.classroom()))
    }

    private func change(_ surface: RoomSurface, to state: SurfaceOpeningState, minutes: Double, source: OpeningChangeSource = .user) -> OpeningStateLogEntry {
        OpeningStateLogEntry.change(
            target: .surface(surface.id), targetName: "Door 1", surfaceKind: surface.kind,
            from: nil, to: state.rawValue, occurredAt: start.addingTimeInterval(minutes * 60),
            recordedAt: start.addingTimeInterval(minutes * 60), source: source
        )
    }

    private func roomWide(_ target: OpeningLogTarget, to state: OpeningState, minutes: Double) -> OpeningStateLogEntry {
        OpeningStateLogEntry.change(
            target: target, targetName: "All doors", surfaceKind: nil,
            from: nil, to: state.rawValue, occurredAt: start.addingTimeInterval(minutes * 60),
            recordedAt: start.addingTimeInterval(minutes * 60), source: .user
        )
    }

    private func log(_ entries: [OpeningStateLogEntry]) throws -> OpeningStateLog {
        var log = OpeningStateLog(roomID: roomID)
        for entry in entries { log = try log.appending(entry) }
        return log
    }

    func testNothingKnownIsNotKnown() throws {
        let resolved = OpeningStateResolver.resolve(surface: try door(scan: nil), room: OpeningTestRooms.room(), log: OpeningStateLog(roomID: roomID))
        XCTAssertEqual(resolved, ResolvedOpeningState(state: .unknown, basis: .none))
    }

    func testTheScanValueIsTheStartingValue() throws {
        XCTAssertEqual(OpeningStateResolver.resolve(surface: try door(scan: true), room: OpeningTestRooms.room(), log: OpeningStateLog(roomID: roomID)),
                       ResolvedOpeningState(state: .open, basis: .scan))
        XCTAssertEqual(OpeningStateResolver.resolve(surface: try door(scan: false), room: nil, log: OpeningStateLog(roomID: roomID)),
                       ResolvedOpeningState(state: .closed, basis: .scan))
    }

    func testTheRoomWideAnswerWinsOverTheScan() throws {
        let resolved = OpeningStateResolver.resolve(surface: try door(scan: true), room: OpeningTestRooms.room(doors: .closed), log: OpeningStateLog(roomID: roomID))
        XCTAssertEqual(resolved, ResolvedOpeningState(state: .closed, basis: .roomWide))
    }

    func testAnUnknownRoomWideAnswerDoesNotHideTheScan() throws {
        let resolved = OpeningStateResolver.resolve(surface: try door(scan: false), room: OpeningTestRooms.room(doors: .unknown), log: OpeningStateLog(roomID: roomID))
        XCTAssertEqual(resolved.basis, .scan)
    }

    func testOwnStateWinsOverAnOlderRoomWideAnswer() throws {
        let surface = try door(scan: false)
        let log = try log([roomWide(.allDoors, to: .closed, minutes: 1), change(surface, to: .open, minutes: 5)])
        let resolved = OpeningStateResolver.resolve(surface: surface, room: OpeningTestRooms.room(doors: .closed), log: log)
        XCTAssertEqual(resolved, ResolvedOpeningState(state: .open, basis: .own))
    }

    func testOwnStateWinsWhenTheRoomWideAnswerWasNeverLogged() throws {
        let surface = try door(scan: nil)
        let log = try log([change(surface, to: .partiallyOpen, minutes: 5)])
        let resolved = OpeningStateResolver.resolve(surface: surface, room: OpeningTestRooms.room(doors: .closed), log: log)
        XCTAssertEqual(resolved, ResolvedOpeningState(state: .partiallyOpen, basis: .own))
    }

    /// A room-wide answer never silently replaces a door's own answer; the room screen asks instead
    /// and records a change for each door the user wants changed too.
    func testANewerRoomWideAnswerDoesNotReplaceOwnState() throws {
        let surface = try door(scan: nil)
        let log = try log([change(surface, to: .open, minutes: 1), roomWide(.allDoors, to: .closed, minutes: 5)])
        let resolved = OpeningStateResolver.resolve(surface: surface, room: OpeningTestRooms.room(doors: .closed), log: log)
        XCTAssertEqual(resolved, ResolvedOpeningState(state: .open, basis: .own))
    }

    func testAScanEntryInTheLogIsAStartingValueOnly() throws {
        let surface = try door(scan: nil)
        let log = try log([change(surface, to: .open, minutes: 5, source: .scan)])
        XCTAssertEqual(OpeningStateResolver.resolve(surface: surface, room: OpeningTestRooms.room(doors: .closed), log: log).basis, .roomWide)
        XCTAssertEqual(OpeningStateResolver.resolve(surface: surface, room: OpeningTestRooms.room(), log: log),
                       ResolvedOpeningState(state: .open, basis: .scan))
    }

    func testTheLastEntryIsTheCurrentStateEvenWhenAddedLater() throws {
        let surface = try door(scan: nil)
        // Closed at 9:00, then the user adds that it was opened at 8:30. Closed is still the last entry in time.
        let closed = change(surface, to: .closed, minutes: 30)
        var opened = change(surface, to: .open, minutes: 0)
        opened.recordedAt = start.addingTimeInterval(45 * 60)
        let log = try log([closed, opened])
        XCTAssertEqual(OpeningStateResolver.resolve(surface: surface, room: nil, log: log).state, .closed)
    }

    func testAWindowThatDoesNotOpenStaysShutWhateverTheRoomWideAnswer() throws {
        let surface = try window()
        let entry = OpeningStateLogEntry.change(
            target: .surface(surface.id), targetName: "Window 1", surfaceKind: .window, from: nil,
            to: SurfaceOpeningState.doesNotOpen.rawValue, occurredAt: start, recordedAt: start, source: .user
        )
        let log = try log([entry, roomWide(.allWindows, to: .open, minutes: 10)])
        XCTAssertEqual(OpeningStateResolver.resolve(surface: surface, room: OpeningTestRooms.room(windows: .open), log: log),
                       ResolvedOpeningState(state: .doesNotOpen, basis: .own))
    }

    func testWindowsFollowTheWindowAnswerAndDoorsTheDoorAnswer() throws {
        let room = OpeningTestRooms.room(doors: .closed, windows: .open)
        XCTAssertEqual(OpeningStateResolver.resolve(surface: try window(), room: room, log: OpeningStateLog(roomID: roomID)).state, .open)
        XCTAssertEqual(OpeningStateResolver.resolve(surface: try door(scan: nil), room: room, log: OpeningStateLog(roomID: roomID)).state, .closed)
    }

    func testACorrectedEntryNoLongerCounts() throws {
        let surface = try door(scan: nil)
        let wrong = change(surface, to: .open, minutes: 5)
        let correction = try OpeningStateLogEntry.correction(of: wrong, to: SurfaceOpeningState.closed.rawValue, recordedAt: start.addingTimeInterval(600), note: nil)
        let log = try log([wrong, correction])
        XCTAssertEqual(OpeningStateResolver.resolve(surface: surface, room: nil, log: log), ResolvedOpeningState(state: .closed, basis: .own))
    }

    func testWallsAndPlainOpeningsHaveNoState() throws {
        let geometry = try OpeningTestRooms.classroom()
        let wall = try XCTUnwrap(geometry.surfaces.first { $0.kind == .wall })
        XCTAssertNil(OpeningStateResolver.resolveIfApplicable(surface: wall, room: nil, log: OpeningStateLog(roomID: roomID)))
    }

    func testPassageMeansOpenOrPartlyOpen() {
        XCTAssertEqual(SurfaceOpeningState.allCases.filter(\.letsAirThrough), [.open, .partiallyOpen])
    }
}
