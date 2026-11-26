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
        XCTAssertEqual(OpeningChangeForm.title(forValue: "unknown", target: .allDoors), "Not Sure")
        XCTAssertEqual(OpeningChangeForm.title(forValue: "on", target: .hvacRunning), "Running")
        XCTAssertEqual(OpeningChangeForm.title(forValue: "doesNotOpen", target: targets[5].target), "Does Not Open")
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

    /// Task 103 (the owner: "hide the history from the public view; that should be in the background that we can see
    /// on LabKey but NOT on the frontend for users"): the room screen has no History row, and a changed answer is still
    /// written to the room's change file, which the export carries (and the lab gets with the room).
    func testAChangedAnswerIsStillWrittenAndExportedWithNoHistoryOnTheRoomScreen() async throws {
        XCTAssertFalse(AppMessage.roomScreenLines.texts.contains { $0.contains("History") || $0.hasSuffix("changes") || $0 == "No changes" })
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        var updated = room
        updated.windowState = .partiallyOpen
        let editor = OpeningStateEditor(store: store, projectID: project.id, roomID: room.id)
        let recorded = try await editor.recordRoomWideChanges(from: room, to: updated, at: start)
        XCTAssertEqual(recorded.count, 1)
        let stored = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(stored.entries.map(\.newValue), ["partiallyOpen"])
        let files = try await OpeningStateExport.files(store: store, room: updated, projectID: project.id, folderName: "R", geometry: nil, annotations: RoomAnnotations(roomID: room.id))
        let csv = String(decoding: try XCTUnwrap(files.first { $0.name == OpeningStateExport.csvFileName }).data, as: UTF8.self)
        XCTAssertTrue(csv.contains("partiallyOpen"), csv)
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

final class OpeningRoomAnswerQuestionTests: XCTestCase {
    private let start = OpeningTestRooms.start

    private func openings(_ entries: [OpeningStateLogEntry], room: RoomRecord) throws -> RoomOpenings {
        var log = OpeningStateLog(roomID: room.id)
        for entry in entries { log = try log.appending(entry) }
        return RoomOpenings(room: room, geometry: try OpeningTestRooms.classroom(), annotations: RoomAnnotations(roomID: room.id), log: log)
    }

    private func own(_ id: UUID, _ name: String, _ kind: SurfaceKind, _ state: SurfaceOpeningState) -> OpeningStateLogEntry {
        .change(target: .surface(id), targetName: name, surfaceKind: kind, from: nil, to: state.rawValue, occurredAt: start, recordedAt: start, source: .user)
    }

    func testOnlyOwnAnswersThatDifferAreAskedAbout() throws {
        let room = OpeningTestRooms.room(doors: .closed, windows: .closed)
        let openings = try openings([
            own(OpeningTestRooms.northDoorID, "Door 1", .door, .open),
            own(OpeningTestRooms.southDoorID, "Door 2", .door, .closed),
            own(OpeningTestRooms.westWindowID, "Window 1", .window, .doesNotOpen),
            own(OpeningTestRooms.eastWindowID, "Window 2", .window, .partiallyOpen),
        ], room: room)
        XCTAssertEqual(OpeningChangeForm.ownAnswersDiffering(from: .closed, kind: .door, openings: openings).map(\.name), ["Door 1"])
        // A window that does not open keeps its answer whatever the room answer says.
        XCTAssertEqual(OpeningChangeForm.ownAnswersDiffering(from: .open, kind: .window, openings: openings).map(\.name), ["Window 2"])
        XCTAssertTrue(OpeningChangeForm.ownAnswersDiffering(from: .partiallyOpen, kind: .window, openings: openings).isEmpty)
    }

    func testAllDoorsRecordsOneChangePerDoor() throws {
        let room = OpeningTestRooms.room(doors: .closed)
        let openings = try openings([own(OpeningTestRooms.northDoorID, "Door 1", .door, .open)], room: room)
        let items = OpeningChangeForm.ownAnswersDiffering(from: .closed, kind: .door, openings: openings)
        let entries = OpeningChangeForm.changesForAll(items, to: .closed, at: start.addingTimeInterval(60))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].target, .surface(OpeningTestRooms.northDoorID))
        XCTAssertEqual(entries[0].oldValue, "open")
        XCTAssertEqual(entries[0].newValue, "closed")
        XCTAssertEqual(entries[0].source, .user)
        XCTAssertEqual(entries[0].targetName, "Door 1")
    }

    func testTheQuestionIsInPlainWords() {
        let question = OpeningStateText.roomAnswerQuestion(kind: .door, names: ["Door 1", "Door 3"])
        XCTAssertEqual(question.title, "Some doors have their own answer")
        XCTAssertEqual(question.message, "Door 1 and Door 3 were set one by one. Change them too, or only the other doors?")
        XCTAssertEqual(question.allButton, "All Doors")
        XCTAssertEqual(question.othersButton, "Only the Others")
        XCTAssertEqual(OpeningStateText.roomAnswerQuestion(kind: .window, names: ["Window 2"]).message,
                       "Window 2 was set on its own. Change it too, or only the other windows?")
        XCTAssertEqual(OpeningStateText.roomAnswerQuestion(kind: .window, names: ["A", "B", "C"]).message,
                       "A, B, and C were set one by one. Change them too, or only the other windows?")
    }
}
