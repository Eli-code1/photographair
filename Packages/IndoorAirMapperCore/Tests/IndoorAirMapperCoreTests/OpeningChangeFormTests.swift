import XCTest
@testable import IndoorAirMapperCore

final class OpeningChangeFormTests: XCTestCase {
    private let start = OpeningTestRooms.start

    private func openings() throws -> RoomOpenings {
        RoomOpenings(room: nil, geometry: try OpeningTestRooms.classroom(), annotations: RoomAnnotations(roomID: UUID()), log: OpeningStateLog(roomID: UUID()))
    }

    func testTheTargetsAreTheRoomAnswersThenEveryDoorAndWindow() throws {
        let targets = OpeningChangeForm.targets(openings: try openings())
        XCTAssertEqual(targets.map(\.name), ["All doors", "All windows", "Heating or air conditioning", "Door 1", "Door 2", "Window 1", "Window 2"])
        XCTAssertEqual(targets[2].choices, ["on", "off", "unknown"])
        XCTAssertEqual(targets[3].choices, ["open", "partiallyOpen", "closed", "unknown"])
        XCTAssertEqual(targets[5].choices, ["open", "partiallyOpen", "closed", "doesNotOpen", "unknown"])
        XCTAssertEqual(OpeningChangeForm.title(forValue: "unknown", target: .allDoors), "Not sure")
        XCTAssertEqual(OpeningChangeForm.title(forValue: "on", target: .hvacRunning), "Running")
        XCTAssertEqual(OpeningChangeForm.title(forValue: "doesNotOpen", target: targets[5].target), "Does not open")
    }

    func testAChangeInThePastTakesItsOldValueFromBeforeThatTime() throws {
        let option = try XCTUnwrap(OpeningChangeForm.targets(openings: try openings()).first { $0.name == "Door 1" })
        let closedAtEight = OpeningStateLogEntry.change(target: option.target, targetName: "Door 1", surfaceKind: .door, from: nil, to: "closed",
                                                        occurredAt: start, recordedAt: start, source: .user)
        let closedAtNine = OpeningStateLogEntry.change(target: option.target, targetName: "Door 1", surfaceKind: .door, from: "open", to: "closed",
                                                       occurredAt: start.addingTimeInterval(3600), recordedAt: start.addingTimeInterval(3600), source: .user)
        let log = try OpeningStateLog(roomID: UUID()).appending(closedAtEight).appending(closedAtNine)
        let now = start.addingTimeInterval(7200)
        let openedAtHalfPast = OpeningChangeForm.change(option: option, value: "open", occurredAt: start.addingTimeInterval(1800), note: " about ", log: log, now: now)
        XCTAssertEqual(openedAtHalfPast.oldValue, "closed")
        XCTAssertEqual(openedAtHalfPast.occurredAt, start.addingTimeInterval(1800))
        XCTAssertEqual(openedAtHalfPast.recordedAt, now)
        XCTAssertEqual(openedAtHalfPast.note, "about")
        let future = OpeningChangeForm.change(option: option, value: "open", occurredAt: now.addingTimeInterval(600), note: nil, log: log, now: now)
        XCTAssertEqual(future.occurredAt, now, "a change cannot happen in the future")
    }

    func testTheRoomFormFollowsACorrectionOfTheRoomAnswer() throws {
        var room = OpeningTestRooms.room(doors: .open)
        let wrong = OpeningStateLogEntry.change(target: .allDoors, targetName: "All doors", surfaceKind: nil, from: "closed", to: "open",
                                                occurredAt: start, recordedAt: start, source: .user)
        var log = try OpeningStateLog(roomID: room.id).appending(wrong)
        XCTAssertNil(OpeningChangeForm.roomWideValueToApply(log: log, target: .allDoors, room: room))
        log = try log.appending(try OpeningStateLogEntry.correction(of: wrong, to: "closed", recordedAt: start.addingTimeInterval(60), note: nil))
        XCTAssertEqual(OpeningChangeForm.roomWideValueToApply(log: log, target: .allDoors, room: room), "closed")
        room.doorState = .closed
        XCTAssertNil(OpeningChangeForm.roomWideValueToApply(log: log, target: .allDoors, room: room))
        XCTAssertEqual(OpeningChangeForm.choices(for: wrong), ["open", "partiallyOpen", "closed", "unknown"])
    }

    func testTheEditorLogsRoomAnswersOnceAndScanValuesOnce() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let editor = OpeningStateEditor(store: store, projectID: project.id, roomID: room.id)
        var updated = room
        updated.doorState = .closed
        let first = try await editor.recordRoomWideChanges(from: room, to: updated, at: start)
        let second = try await editor.recordRoomWideChanges(from: room, to: updated, at: start.addingTimeInterval(5))
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(second.count, 0, "the log already has closed")

        let geometry = try OpeningTestRooms.classroom()
        let names = OpeningNumbering.names(in: geometry, annotations: RoomAnnotations(roomID: room.id))
        var scanned = updated
        scanned.doorState = .closed
        let scan = try await editor.recordScan(geometry: geometry, names: names, previous: updated, updated: scanned, at: start)
        XCTAssertEqual(scan.count, 2)
        XCTAssertTrue(scan.allSatisfy { $0.source == .scan })
        let again = try await editor.recordScan(geometry: geometry, names: names, previous: updated, updated: scanned, at: start)
        XCTAssertTrue(again.isEmpty)
        let stored = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(stored.entries.count, 3)
    }
}
