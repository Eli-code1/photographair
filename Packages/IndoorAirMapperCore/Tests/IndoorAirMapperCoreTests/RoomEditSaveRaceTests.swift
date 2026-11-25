import XCTest
@testable import IndoorAirMapperCore

/// Task b110, item 7 (task b109's review): the room form's save and the scan screen's "Another Room" rename read,
/// changed and wrote room.json in separate steps, so a location saved in the same moment could be lost. Both now go
/// through the store's one step (`ProjectStoring.updateRoom`) and change only the fields the person edited.
final class RoomEditSaveRaceTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var fix: RoomLocation {
        RoomLocation(latitude: 43.0731, longitude: -89.4012, horizontalAccuracyMeters: 12, isApproximate: false, takenAt: start)
    }

    private func store() async throws -> (FailingProjectStore, RoomRecord) {
        try await Self.makeFixture(start: start)
    }

    private static func makeFixture(start: Date) async throws -> (FailingProjectStore, RoomRecord) {
        let store = FailingProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        var room = try await store.createRoom(projectID: project.id, name: "Room 214")
        room.roomNumber = "214"
        try await store.saveRoom(room)
        _ = try await store.createRoom(projectID: project.id, name: "Room 215")
        return (store, try await store.loadRoom(projectID: project.id, roomID: room.id))
    }

    // MARK: The room form

    func testTheFormsSaveKeepsALocationSavedInTheSameMoment() async throws {
        let (store, room) = try await store()
        let fix = fix
        await store.setAnotherWriter { inner in
            _ = try await inner.updateRoom(projectID: room.projectID, roomID: room.id) { $0.location = fix }
        }
        let baseline = RoomMetadataFormValues(room: room)
        var values = baseline
        values.notes = "Two windows"
        let saved = try await RoomMetadataSaving.save(values, baseline: baseline, store: store, projectID: room.projectID, roomID: room.id, now: start)
        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(after.location, fix, "the location saved in the same moment is kept")
        XCTAssertEqual(after.notes, "Two windows")
        XCTAssertEqual(saved?.after, after)
    }

    func testTheFormChangesOnlyTheFieldsThePersonEdited() async throws {
        let (store, room) = try await store()
        // Another screen changed the doors and the number while the form was open.
        await store.setAnotherWriter { inner in
            _ = try await inner.updateRoom(projectID: room.projectID, roomID: room.id) {
                $0.doorState = .open
                $0.roomNumber = "214B"
            }
        }
        let baseline = RoomMetadataFormValues(room: room)
        var values = baseline
        values.occupancyText = "10"
        _ = try await RoomMetadataSaving.save(values, baseline: baseline, store: store, projectID: room.projectID, roomID: room.id, now: start)
        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(after.approximateOccupancy, 10)
        XCTAssertEqual(after.doorState, .open, "a field the person didn't edit keeps the newer value")
        XCTAssertEqual(after.roomNumber, "214B")
        XCTAssertEqual(after.updatedAt, start)
    }

    /// Audit H10: one field the form can't read held back every other field, and leaving the screen lost them all.
    func testAWrongOccupancyDoesNotHoldBackTheOtherFields() async throws {
        let (store, room) = try await store()
        let baseline = RoomMetadataFormValues(room: room)
        var values = baseline
        values.occupancyText = "20-25"
        values.notes = "Kept for later"
        values.doorState = .open
        values.hvacOperatingState = .on
        let saved = try await RoomMetadataSaving.save(values, baseline: baseline, store: store, projectID: room.projectID, roomID: room.id, now: start)
        XCTAssertEqual(saved?.changed, true)
        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(after.notes, "Kept for later")
        XCTAssertEqual(after.doorState, .open)
        XCTAssertEqual(after.hvacOperatingState, .on)
        XCTAssertEqual(after.approximateOccupancy, room.approximateOccupancy, "only the field with the issue waits")
        XCTAssertEqual(after.updatedAt, start)
    }

    func testAnEmptyNameKeepsTheNameItHadAndSavesTheRest() async throws {
        let (store, room) = try await store()
        let baseline = RoomMetadataFormValues(room: room)
        var values = baseline
        values.notes = "Kept for later"
        values.name = "  "
        _ = try await RoomMetadataSaving.save(values, baseline: baseline, store: store, projectID: room.projectID, roomID: room.id, now: start)
        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(after.name, "Room 214")
        XCTAssertEqual(after.notes, "Kept for later")
    }

    func testAFormWhoseOnlyEditHasAnIssueDoesNotTouchTheStore() async throws {
        let (store, room) = try await store()
        let touched = Flag()
        await store.setAnotherWriter { _ in touched.set() }
        let baseline = RoomMetadataFormValues(room: room)
        var values = baseline
        values.occupancyText = "about 20"
        let saved = try await RoomMetadataSaving.save(values, baseline: baseline, store: store, projectID: room.projectID, roomID: room.id, now: start)
        XCTAssertNil(saved)
        XCTAssertFalse(touched.isSet, "no read or write of the room")
    }

    func testTheOccupancyIsSavedOnceItIsAWholeNumber() async throws {
        let (store, room) = try await store()
        let first = RoomMetadataFormValues(room: room)
        var wrong = first
        wrong.occupancyText = "20-25"
        wrong.notes = "Two windows"
        _ = try await RoomMetadataSaving.save(wrong, baseline: first, store: store, projectID: room.projectID, roomID: room.id, now: start)
        // The queue takes what was saved as the next baseline: the wrong text isn't in it (review M2).
        let saved = RoomMetadataForm.savedValues(from: first, to: wrong)
        XCTAssertEqual(saved.occupancyText, first.occupancyText)
        XCTAssertEqual(saved.notes, "Two windows")
        var right = wrong
        right.occupancyText = "22"
        _ = try await RoomMetadataSaving.save(right, baseline: saved, store: store, projectID: room.projectID, roomID: room.id, now: start)
        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(after.approximateOccupancy, 22)
        XCTAssertEqual(after.notes, "Two windows")
    }

    func testAnUneditedFormWritesNothing() async throws {
        let (store, room) = try await store()
        let baseline = RoomMetadataFormValues(room: room)
        let saved = try await RoomMetadataSaving.save(baseline, baseline: baseline, store: store, projectID: room.projectID, roomID: room.id, now: start.addingTimeInterval(60))
        XCTAssertNil(saved, "nothing to save")
        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(after.updatedAt, room.updatedAt)
    }

    /// Fix round 1 (review M2): a form back at its saved values doesn't touch the store at all, so the store's wrapper
    /// can't mark the room as recorded while sending was off.
    func testAFormBackAtItsSavedValuesDoesNotTouchTheStore() async throws {
        let (store, room) = try await store()
        let touched = Flag()
        await store.setAnotherWriter { _ in touched.set() }
        let baseline = RoomMetadataFormValues(room: room)
        let saved = try await RoomMetadataSaving.save(baseline, baseline: baseline, store: store, projectID: room.projectID, roomID: room.id, now: start)
        XCTAssertNil(saved)
        XCTAssertFalse(touched.isSet, "no read or write of the room")
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    func testEveryFieldOfTheFormIsApplied() {
        let room = RoomRecord(projectID: UUID(), name: "A", createdAt: start, updatedAt: start)
        let baseline = RoomMetadataFormValues(room: room)
        var values = baseline
        values.name = " B "
        values.roomNumber = "7"
        values.occupancyText = "12"
        values.activity = "Lecture"
        values.notes = "Note"
        values.doorState = .closed
        values.windowState = .open
        values.hvacOperatingState = .on
        let later = start.addingTimeInterval(9)
        let updated = RoomMetadataForm.applyingEdits(from: baseline, to: values, on: room, now: later)
        XCTAssertEqual(updated, RoomMetadataForm.updatedRoom(room, with: values, now: later), "the same result as the whole form when every field was edited")
    }

    @MainActor
    func testFinishingAnOlderWriteKeepsTheNewEditAvailableToFlushAndProtectsItFromReload() async throws {
        let (store, room) = try await Self.makeFixture(start: start)
        let baseline = RoomMetadataFormValues(room: room)
        var firstEdit = baseline
        firstEdit.notes = "First edit"
        var nextEdit = firstEdit
        nextEdit.notes = "Latest edit"
        let queue = RoomMetadataSaveQueue()
        XCTAssertTrue(queue.acceptReload(baseline, showing: nil, startingAt: queue.revision))

        let (started, notifyStarted) = AsyncStream.makeStream(of: Void.self)
        let (unblocked, unblock) = AsyncStream.makeStream(of: Void.self)
        let write: RoomMetadataSaveQueue.Write = { [firstEdit, start] values, previous in
            if values == firstEdit {
                notifyStarted.yield()
                for await _ in unblocked { break }
            }
            return (try? await RoomMetadataSaving.save(values, baseline: previous, store: store, projectID: room.projectID, roomID: room.id, now: start)) != nil
        }
        let first = try XCTUnwrap(queue.flush(firstEdit, write: write))
        for await _ in started { break }
        queue.schedule(nextEdit, after: .seconds(60), write: write)
        unblock.yield()
        await first.value

        XCTAssertFalse(queue.acceptReload(firstEdit, showing: nextEdit, startingAt: queue.revision))
        let final = try XCTUnwrap(queue.flush(nextEdit, write: write))
        await final.value
        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(after.notes, nextEdit.notes)
    }

    /// Review of task 92, M2: after a wrong occupancy and a door change, the door saved and the queue took the wrong
    /// text as saved, so the next visit's reload replaced the form and the typed text was gone without a word.
    @MainActor
    func testAFieldWithAnIssueKeepsItsTypedTextThroughALaterReload() async throws {
        let (store, room) = try await Self.makeFixture(start: start)
        let baseline = RoomMetadataFormValues(room: room)
        var typed = baseline
        typed.occupancyText = "20-25"
        typed.doorState = .open
        let queue = RoomMetadataSaveQueue()
        XCTAssertTrue(queue.acceptReload(baseline, showing: nil, startingAt: queue.revision))
        let write: RoomMetadataSaveQueue.Write = { [start] values, previous in
            (try? await RoomMetadataSaving.save(values, baseline: previous, store: store, projectID: room.projectID, roomID: room.id, now: start)) != nil
        }
        await queue.flush(typed, write: write)?.value
        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(after.doorState, .open)
        XCTAssertFalse(queue.acceptReload(RoomMetadataFormValues(room: after), showing: typed, startingAt: queue.revision),
                       "the form still holds text that isn't saved, so a reload doesn't replace it")
    }

    @MainActor
    func testFlushingARevertedEditWaitsForTheWriteItReverts() async throws {
        let (store, room) = try await Self.makeFixture(start: start)
        let baseline = RoomMetadataFormValues(room: room)
        var firstEdit = baseline
        firstEdit.notes = "Temporary note"
        let queue = RoomMetadataSaveQueue()
        XCTAssertTrue(queue.acceptReload(baseline, showing: nil, startingAt: queue.revision))
        let originalRevision = queue.revision
        let write: RoomMetadataSaveQueue.Write = { [start] values, previous in
            (try? await RoomMetadataSaving.save(values, baseline: previous, store: store, projectID: room.projectID, roomID: room.id, now: start)) != nil
        }
        XCTAssertNotNil(queue.flush(firstEdit, write: write))
        let revert = try XCTUnwrap(queue.flush(baseline, write: write))
        await revert.value

        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertNil(after.notes)
        XCTAssertFalse(queue.acceptReload(firstEdit, showing: baseline, startingAt: originalRevision), "a read made before the writes can't replace the form after both complete")
    }

    // MARK: Another Room, on the scan screen

    func testTheRenameKeepsALocationSavedInTheSameMoment() async throws {
        let (store, room) = try await store()
        let fix = fix
        await store.setAnotherWriter { inner in
            _ = try await inner.updateRoom(projectID: room.projectID, roomID: room.id) { $0.location = fix }
        }
        let outcome = try await RoomRenaming.rename(room.id, in: room.projectID, to: " Room 301 ", store: store, now: start)
        XCTAssertEqual(outcome, .renamed("Room 301"))
        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(after.name, "Room 301")
        XCTAssertEqual(after.location, fix)
        XCTAssertEqual(after.roomNumber, "214")
        XCTAssertEqual(after.updatedAt, start)
    }

    func testANameAnotherRoomHasIsRefusedAndNothingChanges() async throws {
        let (store, room) = try await store()
        for taken in ["Room 215", "room 214", "   "] {
            let outcome = try await RoomRenaming.rename(room.id, in: room.projectID, to: taken, store: store, now: start)
            XCTAssertEqual(outcome, .nameNotUsable, taken)
        }
        let after = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(after, room)
    }

    func testARoomThatIsGoneIsNotMadeAgain() async throws {
        let (store, room) = try await store()
        await store.setAnotherWriter { inner in
            try await inner.deleteRoom(projectID: room.projectID, roomID: room.id)
        }
        do {
            _ = try await RoomRenaming.rename(room.id, in: room.projectID, to: "Room 301", store: store, now: start)
            XCTFail("the rename of a removed room throws")
        } catch {}
        let names = try await store.roomSummaries(projectID: room.projectID).map(\.room.name)
        XCTAssertEqual(names, ["Room 215"])
    }
}
