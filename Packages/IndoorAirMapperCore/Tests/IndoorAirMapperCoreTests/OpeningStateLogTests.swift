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

/// Two screens of the same room each have their own editor. They share one gate per room, so two changes
/// made at the same moment run one after the other and both are recorded, every time.
final class OpeningStateTwoEditorsTests: XCTestCase {
    func testTwoEditorsOfOneRoomKeepEachOthersEntriesEveryTime() async throws {
        let start = OpeningTestRooms.start
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let review = OpeningStateEditor(store: store, projectID: project.id, roomID: room.id)
        let roomScreen = OpeningStateEditor(store: store, projectID: project.id, roomID: room.id)
        func entry(_ value: String, _ round: Int) -> OpeningStateLogEntry {
            .change(target: .surface(OpeningTestRooms.southDoorID), targetName: "Door 1", surfaceKind: .door, from: nil, to: value,
                    occurredAt: start.addingTimeInterval(Double(round)), recordedAt: start.addingTimeInterval(Double(round)), source: .user)
        }
        var failures = 0
        for round in 0..<200 {
            let first = entry("open", round), second = entry("closed", round)
            async let a: Void = review.record(first)
            async let b: Void = roomScreen.record(second)
            do { _ = try await (a, b) } catch { failures += 1 }
        }
        let stored = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(failures, 0, "rounds with a refused write, of 200")
        XCTAssertEqual(stored.entries.count, 400, "both entries of every round are kept")
    }
}

/// The second line: a write refused because another writer added entries first is read, appended, and
/// written again, up to three times, and only then reported.
final class OpeningStateRetryTests: XCTestCase {
    /// Adds one entry of "another writer" to the stored log just before each of the first `interruptions` saves.
    actor InterruptingStore: OpeningStateLogStoring {
        let wrapped = InMemoryProjectStore()
        var interruptions: Int
        var saves = 0

        init(interruptions: Int) { self.interruptions = interruptions }

        func loadOpeningStateLog(projectID: UUID, roomID: UUID) async throws -> OpeningStateLog {
            try await wrapped.loadOpeningStateLog(projectID: projectID, roomID: roomID)
        }

        func saveOpeningStateLog(_ log: OpeningStateLog, projectID: UUID) async throws {
            saves += 1
            if interruptions > 0 {
                interruptions -= 1
                let stored = try await wrapped.loadOpeningStateLog(projectID: projectID, roomID: log.roomID)
                let other = OpeningStateLogEntry.change(target: .allDoors, targetName: "All doors", surfaceKind: nil, from: nil, to: "open",
                                                        occurredAt: OpeningTestRooms.start, recordedAt: OpeningTestRooms.start, source: .user)
                try await wrapped.saveOpeningStateLog(try stored.appending(other), projectID: projectID)
            }
            try await wrapped.saveOpeningStateLog(log, projectID: projectID)
        }
    }

    private func setUp(_ interruptions: Int) async throws -> (InterruptingStore, OpeningStateEditor, UUID, UUID) {
        let store = InterruptingStore(interruptions: interruptions)
        let project = try await store.wrapped.createProject(ProjectDraft(name: "P", date: OpeningTestRooms.start))
        let room = try await store.wrapped.createRoom(projectID: project.id, name: "R")
        return (store, OpeningStateEditor(store: store, projectID: project.id, roomID: room.id), project.id, room.id)
    }

    private let mine = OpeningStateLogEntry.change(target: .surface(OpeningTestRooms.southDoorID), targetName: "Door 1", surfaceKind: .door, from: nil,
                                                   to: "open", occurredAt: OpeningTestRooms.start, recordedAt: OpeningTestRooms.start, source: .user)

    func testARefusedWriteIsReadAndWrittenAgain() async throws {
        let (store, editor, projectID, roomID) = try await setUp(2)
        try await editor.record(mine)
        let stored = try await store.loadOpeningStateLog(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.entries.count, 3, "both entries of the other writer and this one")
        XCTAssertEqual(stored.entries.last?.id, mine.id)
        let current = await editor.current
        XCTAssertEqual(current, stored)
    }

    func testAfterThreeRefusalsTheErrorIsShown() async throws {
        let (store, editor, projectID, roomID) = try await setUp(10)
        do {
            try await editor.record(mine)
            XCTFail("the fourth refusal is reported")
        } catch let error as OpeningStateLogError {
            XCTAssertEqual(error, .entriesWouldBeLost)
        }
        let saves = await store.saves
        XCTAssertEqual(saves, 3, "three tries")
        let stored = try await store.loadOpeningStateLog(projectID: projectID, roomID: roomID)
        XCTAssertFalse(stored.entries.contains { $0.id == mine.id })
    }
}

