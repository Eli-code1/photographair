import XCTest
@testable import IndoorAirMapperCore

final class OpeningStateLogTests: XCTestCase {
    private let start = OpeningTestRooms.start
    private let doorID = OpeningTestRooms.southDoorID

    private func opened(minutes: Double = 0) -> OpeningStateLogEntry {
        .change(target: .surface(doorID), targetName: "Door 1", surfaceKind: .door, from: SurfaceOpeningState.closed.rawValue,
                to: SurfaceOpeningState.open.rawValue, occurredAt: start.addingTimeInterval(minutes * 60),
                recordedAt: start.addingTimeInterval(minutes * 60), source: .user)
    }

    // MARK: Append only

    func testAppendingKeepsEveryEarlierEntryInOrder() throws {
        let first = opened()
        let second = opened(minutes: 5)
        let log = try OpeningStateLog(roomID: UUID()).appending(first).appending(second)
        XCTAssertEqual(log.entries, [first, second])
        XCTAssertTrue(log.isAppendOnlyExtension(of: OpeningStateLog(roomID: log.roomID)))
        XCTAssertTrue(log.isAppendOnlyExtension(of: try OpeningStateLog(roomID: log.roomID).appending(first)))
    }

    func testALogWithAChangedOrMissingEntryIsNotAnExtension() throws {
        let roomID = UUID()
        let stored = try OpeningStateLog(roomID: roomID).appending(opened()).appending(opened(minutes: 5))
        var edited = stored
        edited.entries[0].newValue = SurfaceOpeningState.closed.rawValue
        XCTAssertFalse(edited.isAppendOnlyExtension(of: stored))
        var shortened = stored
        shortened.entries.removeFirst()
        XCTAssertFalse(shortened.isAppendOnlyExtension(of: stored))
        XCTAssertFalse(OpeningStateLog(roomID: UUID()).isAppendOnlyExtension(of: OpeningStateLog(roomID: roomID)))
    }

    func testTheSameEntryCannotBeAddedTwice() throws {
        let entry = opened()
        let log = try OpeningStateLog(roomID: UUID()).appending(entry)
        XCTAssertThrowsError(try log.appending(entry))
    }

    func testAValueThatDoesNotFitTheTargetIsRefused() {
        var entry = opened()
        entry.newValue = HVACOperatingState.on.rawValue
        XCTAssertThrowsError(try OpeningStateLog(roomID: UUID()).appending(entry))
        let doorThatDoesNotOpen = OpeningStateLogEntry.change(
            target: .surface(doorID), targetName: "Door 1", surfaceKind: .door, from: nil,
            to: SurfaceOpeningState.doesNotOpen.rawValue, occurredAt: start, recordedAt: start, source: .user
        )
        XCTAssertThrowsError(try OpeningStateLog(roomID: UUID()).appending(doorThatDoesNotOpen))
        let hvac = OpeningStateLogEntry.change(target: .hvacRunning, targetName: "Heating or air conditioning", surfaceKind: nil,
                                               from: nil, to: SurfaceOpeningState.open.rawValue, occurredAt: start, recordedAt: start, source: .user)
        XCTAssertThrowsError(try OpeningStateLog(roomID: UUID()).appending(hvac))
    }

    // MARK: Corrections and notes

    func testACorrectionIsANewEntryAndTheWrongOneStays() throws {
        let wrong = opened(minutes: 5)
        let correction = try OpeningStateLogEntry.correction(of: wrong, to: SurfaceOpeningState.closed.rawValue, recordedAt: start.addingTimeInterval(900), note: "Misread the door")
        let log = try OpeningStateLog(roomID: UUID()).appending(wrong).appending(correction)
        XCTAssertEqual(log.entries.count, 2)
        XCTAssertEqual(log.entries[0], wrong)
        XCTAssertEqual(correction.kind, .correction)
        XCTAssertEqual(correction.refersToEntryID, wrong.id)
        XCTAssertEqual(correction.occurredAt, wrong.occurredAt, "a correction says what was true at that time")
        XCTAssertEqual(correction.target, wrong.target)
        XCTAssertTrue(log.isCorrected(wrong.id))
        XCTAssertEqual(log.currentEntry(for: .surface(doorID))?.id, correction.id)
    }

    func testACorrectionMustReferToAnEntryInTheLog() throws {
        let correction = try OpeningStateLogEntry.correction(of: opened(), to: SurfaceOpeningState.closed.rawValue, recordedAt: start, note: nil)
        XCTAssertThrowsError(try OpeningStateLog(roomID: UUID()).appending(correction))
    }

    func testANoteIsAddedAsItsOwnEntry() throws {
        let change = opened()
        let note = try OpeningStateLogEntry.note(on: change, text: "  Opened for the cleaning crew  ", recordedAt: start.addingTimeInterval(60))
        let log = try OpeningStateLog(roomID: UUID()).appending(change).appending(note)
        XCTAssertEqual(log.notes(for: change.id).map(\.note), ["Opened for the cleaning crew"])
        XCTAssertEqual(log.currentEntry(for: .surface(doorID))?.id, change.id, "a note is no change of state")
        XCTAssertThrowsError(try OpeningStateLogEntry.note(on: change, text: "   ", recordedAt: start))
    }

    // MARK: Room-wide answers

    func testRoomWideChangesAreLoggedWithTheLastLoggedValueAsTheOldOne() throws {
        let previous = OpeningTestRooms.room(doors: .closed, windows: .unknown)
        var updated = previous
        updated.doorState = .open
        updated.hvacOperatingState = .on
        let now = start.addingTimeInterval(120)
        let entries = OpeningStateLog(roomID: previous.id).roomWideChanges(from: previous, to: updated, at: now)
        XCTAssertEqual(entries.map(\.target), [.allDoors, .hvacRunning])
        XCTAssertEqual(entries.map(\.oldValue), ["closed", "unknown"])
        XCTAssertEqual(entries.map(\.newValue), ["open", "on"])
        XCTAssertEqual(entries.map(\.targetName), ["All doors", "Heating or air conditioning"])
        XCTAssertTrue(entries.allSatisfy { $0.occurredAt == now && $0.source == .user && $0.kind == .change })
    }

    func testARoomWideValueTheLogAlreadyHasIsNotLoggedAgain() throws {
        let previous = OpeningTestRooms.room(doors: .open)
        let log = try OpeningStateLog(roomID: previous.id).appending(
            .change(target: .allDoors, targetName: "All doors", surfaceKind: nil, from: "open", to: "closed", occurredAt: start, recordedAt: start, source: .user)
        )
        var updated = previous
        updated.doorState = .closed
        XCTAssertEqual(log.roomWideChanges(from: previous, to: updated, at: start).count, 0)
    }

    func testTheScanStartingValuesAreLoggedOnce() throws {
        let geometry = try OpeningTestRooms.classroom()
        let names = OpeningNumbering.names(in: geometry, annotations: RoomAnnotations(roomID: UUID()))
        let log = OpeningStateLog(roomID: UUID())
        let entries = log.scanEntries(geometry: geometry, names: names, recordedAt: start)
        // The demo door is closed, the added north door is open; windows have no scan value.
        XCTAssertEqual(Set(entries.map(\.target)), [.surface(OpeningTestRooms.southDoorID), .surface(OpeningTestRooms.northDoorID)])
        XCTAssertTrue(entries.allSatisfy { $0.source == .scan && $0.occurredAt == geometry.capturedAt })
        var updated = log
        for entry in entries { updated = try updated.appending(entry) }
        XCTAssertTrue(updated.scanEntries(geometry: geometry, names: names, recordedAt: start).isEmpty)
    }

    // MARK: Files

    func testTheLogRoundTripsWithSchemaVersionOne() throws {
        let log = try OpeningStateLog(roomID: UUID()).appending(opened())
        let data = try JSONCoding.encoder().encode(log)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["schemaVersion"] as? Int, 1)
        XCTAssertEqual(try SchemaMigration.decode(OpeningStateLog.self, from: data, file: "opening-states.json"), log)
    }

    func testTheDiskStoreKeepsTheLogInItsOwnFileAndRefusesToRewriteIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("opening-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProjectStore(rootDirectory: directory)
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let empty = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(empty, OpeningStateLog(roomID: room.id))

        let log = try empty.appending(opened())
        try await store.saveOpeningStateLog(log, projectID: project.id)
        let folder = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let roomFolder = try XCTUnwrap(folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: roomFolder.appendingPathComponent(OpeningStateLog.fileName).path))
        let reloaded = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(reloaded, log)

        do {
            try await store.saveOpeningStateLog(OpeningStateLog(roomID: room.id), projectID: project.id)
            XCTFail("a log that drops entries must be refused")
        } catch {}
        let afterRefusal = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(afterRefusal, log)
    }

    func testTheInMemoryStoreFollowsTheSameRules() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let log = try OpeningStateLog(roomID: room.id).appending(opened())
        try await store.saveOpeningStateLog(log, projectID: project.id)
        let reloaded = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(reloaded, log)
        do {
            try await store.saveOpeningStateLog(OpeningStateLog(roomID: room.id), projectID: project.id)
            XCTFail("a log that drops entries must be refused")
        } catch {}
    }

    /// A write the disk refuses (a read-only folder). A write cut off by the app being killed is covered by
    /// FileStore's temporary file and rename, which every save of the log goes through.
    func testAFailedWriteKeepsThePreviousLogOnDiskAndInTheEditor() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("opening-log-\(UUID().uuidString)")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = ProjectStore(rootDirectory: directory)
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let editor = OpeningStateEditor(store: store, projectID: project.id, roomID: room.id)
        let first = opened()
        try await editor.record(first)

        let folder = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let roomFolder = try XCTUnwrap(folder)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: roomFolder.path)
        do {
            try await editor.record(opened(minutes: 5))
            XCTFail("the write into a read-only folder must fail")
        } catch {}
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: roomFolder.path)

        let current = await editor.current
        XCTAssertEqual(current.entries, [first])
        let onDisk = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(onDisk.entries, [first])
    }
}

/// Two screens of the same room each have their own editor. Every write reads the stored log first
/// and the store refuses a write that would drop entries, so both screens' entries are kept.
final class OpeningStateTwoEditorsTests: XCTestCase {
    func testTwoEditorsOfOneRoomKeepEachOthersEntries() async throws {
        let start = OpeningTestRooms.start
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let review = OpeningStateEditor(store: store, projectID: project.id, roomID: room.id)
        let roomScreen = OpeningStateEditor(store: store, projectID: project.id, roomID: room.id)
        try await review.load()
        try await roomScreen.load()
        func entry(_ value: String, _ minutes: Double) -> OpeningStateLogEntry {
            .change(target: .surface(OpeningTestRooms.southDoorID), targetName: "Door 1", surfaceKind: .door, from: nil, to: value,
                    occurredAt: start.addingTimeInterval(minutes * 60), recordedAt: start.addingTimeInterval(minutes * 60), source: .user)
        }
        async let first: Void = review.record(entry("open", 1))
        async let second: Void = roomScreen.record(entry("closed", 2))
        _ = try await (first, second)
        let stored = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(Set(stored.entries.compactMap(\.newValue)), ["open", "closed"])
    }
}
