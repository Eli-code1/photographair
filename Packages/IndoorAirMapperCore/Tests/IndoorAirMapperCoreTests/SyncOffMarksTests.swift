import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task b85a. The owner: "Make sure if someone decides to send to the lab later that any data they
/// recorded while they are not sending to the lab is not sent." A room (or project) recorded into while
/// Send to the lab is off gets a mark in its own folder, and the mark keeps it on this iPad for good.
final class SyncOffMarksTests: XCTestCase {
    private let decline = Date(timeIntervalSince1970: 1_800_000_000)

    private func declined(at date: Date? = nil) -> ConsentRecord {
        ConsentRecord(policyVersion: ConsentRule.currentPolicyVersion, choice: .declined, answeredAt: date ?? decline)
    }

    private func agreed() -> ConsentRecord {
        ConsentRecord(policyVersion: ConsentRule.currentPolicyVersion, choice: .agreed, answeredAt: decline)
    }

    private func makeStore(_ name: String) throws -> ProjectStore {
        ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("off-" + name))
    }

    private func roomDirectory(_ store: any ProjectStoring, _ project: Project, _ room: RoomRecord) async throws -> URL {
        let found = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        return try XCTUnwrap(found)
    }

    private func setModified(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    /// Every file under the folder dated `date`, as if written then.
    private func age(_ folder: URL, to date: Date) throws {
        let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for item in items { try setModified(item, date) }
        try setModified(folder, date)
    }

    // MARK: What "off" is

    func testOffIsThePersonSayingNoInABuildWithAKey() {
        XCTAssertTrue(SyncOffMarks.sendingIsOff(declined(), hasKey: true))
        XCTAssertFalse(SyncOffMarks.sendingIsOff(agreed(), hasKey: true), "agreed is on")
        XCTAssertFalse(SyncOffMarks.sendingIsOff(nil, hasKey: true), "no answer yet is not off")
    }

    func testABuildWithoutAKeyNeverMarks() {
        XCTAssertFalse(SyncOffMarks.sendingIsOff(declined(), hasKey: false), "a build without a key never asked")
    }

    /// Pause only holds new sends for a while: it is not an input of the rule at all, so a person who
    /// agreed and paused records rooms that go later.
    func testPauseIsNotOff() async throws {
        let store = try makeStore("pause")
        let off = SyncOffSwitch(isOff: SyncOffMarks.sendingIsOff(agreed(), hasKey: true))
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "Paused", date: decline))
        let room = try await watched.createRoom(projectID: project.id, name: "Room")
        try await watched.saveAnnotations(RoomAnnotations(roomID: room.id), projectID: project.id)
        let directory = try await roomDirectory(store, project, room)
        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: directory))
    }

    // MARK: Marking on save

    func testASaveWhileOffMarksTheRoomAndASaveWhileOnDoesNot() async throws {
        let store = try makeStore("save")
        let off = SyncOffSwitch(isOff: false)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        let onRoom = try await watched.createRoom(projectID: project.id, name: "On")
        let offRoom = try await watched.createRoom(projectID: project.id, name: "Off")
        try await watched.saveAnnotations(RoomAnnotations(roomID: onRoom.id), projectID: project.id)
        let folder1 = try await roomDirectory(store, project, onRoom)
        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: folder1), "on: no mark")

        off.isOff = true
        try await watched.saveAnnotations(RoomAnnotations(roomID: offRoom.id), projectID: project.id)
        let offDirectory = try await roomDirectory(store, project, offRoom)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: offDirectory), "off: marked")
        XCTAssertEqual(SyncOffMarks.mark(in: offDirectory)?.kind, .room)
        let folder2 = try await roomDirectory(store, project, onRoom)
        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: folder2), "the other room is untouched")
    }

    func testEveryKindOfRoomWriteWhileOffMarks() async throws {
        let store = try makeStore("kinds")
        let off = SyncOffSwitch(isOff: false)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        var rooms: [RoomRecord] = []
        for index in 0..<12 { rooms.append(try await watched.createRoom(projectID: project.id, name: "R\(index)")) }
        let photo = try await watched.savePhoto(Data("photo".utf8), fileExtension: "heic", projectID: project.id, roomID: rooms[7].id)
        try await watched.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: rooms[8].id)
        try age(try await roomDirectory(store, project, rooms[7]), to: decline)
        let imported = try SyncTestFixtures.temporaryDirectory("import").appendingPathComponent("room.usdz")
        try Data("usdz".utf8).write(to: imported)
        // A room before the off time has no mark.
        let folder101 = try await roomDirectory(store, project, rooms[7])
        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: folder101))
        off.isOff = true
        var renamed = rooms[0]
        renamed.name = "Renamed"
        try await watched.saveRoom(renamed)
        try await watched.saveAirflow(AirflowDocument(roomID: rooms[1].id), projectID: project.id)
        try await watched.saveArtifact(Data("usdz".utf8), kind: .usdz, projectID: project.id, roomID: rooms[2].id)
        _ = try await watched.savePhoto(Data("photo".utf8), fileExtension: "heic", projectID: project.id, roomID: rooms[3].id)
        try await watched.saveCandidateThumbnail(Data("jpg".utf8), candidateID: UUID(), projectID: project.id, roomID: rooms[4].id)
        try await watched.deleteArtifact(.worldMap, projectID: project.id, roomID: rooms[5].id)
        try await watched.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: rooms[6].id)
        try await watched.deletePhoto(relativePath: photo, projectID: project.id, roomID: rooms[7].id)
        try await watched.deleteGeometry(projectID: project.id, roomID: rooms[8].id)
        try await watched.importArtifact(from: imported, kind: .usdz, projectID: project.id, roomID: rooms[9].id)
        try await watched.saveTrainingSample(image: Data("jpg".utf8), fileExtension: "jpg", metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: rooms[10].id)
        try await watched.deleteCandidateThumbnails(projectID: project.id, roomID: rooms[11].id, keeping: [])
        for room in rooms {
            let folder3 = try await roomDirectory(store, project, room)
            XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: folder3), room.name)
        }
    }

    func testTheMarkSticksAfterSendingIsOnAgain() async throws {
        let store = try makeStore("sticks")
        let off = SyncOffSwitch(isOff: false)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        let room = try await watched.createRoom(projectID: project.id, name: "R")
        off.isOff = true
        try await watched.saveAnnotations(RoomAnnotations(roomID: room.id), projectID: project.id)
        off.isOff = false
        try await watched.saveAnnotations(RoomAnnotations(roomID: room.id), projectID: project.id)
        _ = try await watched.savePhoto(Data("later".utf8), fileExtension: "heic", projectID: project.id, roomID: room.id)
        let directory = try await roomDirectory(store, project, room)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: directory), "what is added later stays with it")
        let plan = try await SyncPlan.make(store: store, deviceID: "D")
        XCTAssertTrue(plan.projects.flatMap(\.rooms).isEmpty, "the room never goes")
    }

    /// A write that began while off is marked even when sending is on before it ends: the inner store
    /// turns sending on right after its own write, and the room is still marked.
    func testAWriteThatBeganWhileOffIsMarkedWhenSendingIsOnBeforeItEnds() async throws {
        let store = try makeStore("in-flight")
        let off = SyncOffSwitch(isOff: false)
        let flipping = ForwardingProjectStore(store) { off.isOff = false }
        let watched = ForwardingProjectStore(flipping, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        off.isOff = true
        let room = try await watched.createRoom(projectID: project.id, name: "Made while off")
        XCTAssertFalse(off.isOff, "sending was turned on during the write")
        let folder102 = try await roomDirectory(store, project, room)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: folder102), "marked after the write")
    }

    /// The mark goes on before the write: a save that fails after it began still leaves the room marked.
    func testTheMarkIsOnBeforeTheWrite() async throws {
        let store = try makeStore("before")
        let off = SyncOffSwitch(isOff: false)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        var room = try await watched.createRoom(projectID: project.id, name: "R")
        off.isOff = true
        room.name = ""
        do {
            try await watched.saveRoom(room)
            XCTFail("an empty name is refused")
        } catch {}
        let folder103 = try await roomDirectory(store, project, room)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: folder103))
    }

    // MARK: CO2 readings across the off time

    private func session(started: Date, stopped: Date?, room: UUID) -> CO2Session {
        var session = CO2Session(roomID: room, sensorID: "Aranet4 1", purpose: .spotReading, startedAt: started, placement: .notPlaced(heightMeters: nil), notes: "")
        session.stoppedAt = stopped
        return session
    }

    /// A reading that runs on through the off time writes nothing into the room until its stop. Its
    /// minutes of the off time are recorded while off, so the room stays.
    func testAReadingThatRanThroughTheOffTimeMarksTheRoom() async throws {
        let store = try makeStore("co2")
        let project = try await store.createProject(ProjectDraft(name: "P", date: decline))
        let running = try await store.createRoom(projectID: project.id, name: "Running")
        let spanned = try await store.createRoom(projectID: project.id, name: "Stopped after the no")
        let earlier = try await store.createRoom(projectID: project.id, name: "Stopped before the no")
        let before = decline.addingTimeInterval(-3600)
        let cases: [(RoomRecord, Date?)] = [(running, nil), (spanned, decline.addingTimeInterval(120)), (earlier, decline.addingTimeInterval(-600))]
        for (room, stopped) in cases {
            let folder = try await roomDirectory(store, project, room)
            try CO2SessionsFile.save([session(started: before, stopped: stopped, room: room.id)], to: folder)
            try age(folder, to: before)
        }
        let result = try await SyncOffSweep.markRecordedWhileOff(store: store, since: decline, now: decline.addingTimeInterval(300))
        XCTAssertEqual(result.rooms, 2)
        let folder104 = try await roomDirectory(store, project, running)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: folder104), "still reading")
        let folder105 = try await roomDirectory(store, project, spanned)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: folder105), "stopped in the off time")
        let folder106 = try await roomDirectory(store, project, earlier)
        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: folder106), "stopped before the no")
    }

    func testAReadingsFileThatCanNotBeReadMarksTheRoomWhenSendingIsOnAgain() async throws {
        let store = try makeStore("co2-damaged")
        let project = try await store.createProject(ProjectDraft(name: "P", date: decline))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let folder = try await roomDirectory(store, project, room)
        try Data("not json".utf8).write(to: folder.appendingPathComponent(CO2SessionsFile.fileName))
        try age(folder, to: decline.addingTimeInterval(-3600))
        _ = try await SyncOffSweep.markRecordedWhileOff(store: store, since: decline, now: decline.addingTimeInterval(60))
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: folder), "unknown sessions could have run through the off time")
    }

    // MARK: Held ids never reach the lab in a log line

    func testTheIDsOfHeldRoomsAndProjects() async throws {
        let store = try makeStore("held-ids")
        let off = SyncOffSwitch(isOff: false)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let onProject = try await watched.createProject(ProjectDraft(name: "On", date: decline))
        let goes = try await watched.createRoom(projectID: onProject.id, name: "Goes")
        let stays = try await watched.createRoom(projectID: onProject.id, name: "Stays")
        off.isOff = true
        try await watched.saveAnnotations(RoomAnnotations(roomID: stays.id), projectID: onProject.id)
        let offProject = try await watched.createProject(ProjectDraft(name: "Off", date: decline))
        off.isOff = false
        let inOffProject = try await watched.createRoom(projectID: offProject.id, name: "In it")
        let held = try await SyncOffSweep.heldIDs(store: store)
        XCTAssertEqual(held, [stays.id, offProject.id, inOffProject.id])
        XCTAssertFalse(held.contains(goes.id))
        XCTAssertFalse(held.contains(onProject.id), "a project with held details still files rooms that go")
    }

    func testALogLineLosesTheIDsOfWhatIsHeld() {
        let held = UUID(uuidString: "3F2A0000-0000-4000-8000-000000000001")!
        let other = UUID(uuidString: "1B000000-0000-4000-8000-000000000002")!
        let text = "co2 session starts room=\(held.uuidString)\nroom \(held.uuidString.lowercased()) opened\nroom=\(other.uuidString)\n"
        let sent = String(decoding: SyncLogs.redact(Data(text.utf8), ids: [held]), as: UTF8.self)
        XCTAssertFalse(sent.contains(held.uuidString))
        XCTAssertFalse(sent.lowercased().contains(held.uuidString.lowercased()))
        XCTAssertTrue(sent.contains("room=\(SyncLogs.heldIDText)"))
        XCTAssertTrue(sent.contains(other.uuidString), "other ids stay")
        XCTAssertEqual(SyncLogs.redact(Data(text.utf8), ids: []), Data(text.utf8))
    }

    func testTheLastLookClimbsToTheProjectsFolderWhateverTheDepth() async throws {
        let store = try makeStore("deep")
        let project = try await store.createProject(ProjectDraft(name: "P", date: decline))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let roomFolder = try await roomDirectory(store, project, room)
        let found = await store.projectDirectoryURL(projectID: project.id)
        XCTAssertTrue(try SyncOffMarks.markProject(try XCTUnwrap(found), madeWhileOff: true, cause: .savedWhileOff, at: decline))
        var deep = roomFolder
        for part in ["a", "b", "c", "d", "e", "f", "g"] { deep.appendPathComponent(part) }
        XCTAssertTrue(SyncOffMarks.keepsBack(deep.appendingPathComponent("frame.jpg")))
    }

    // MARK: The work list

    func testAMarkedRoomSendsNothingAtAll() async throws {
        let store = try makeStore("plan")
        let project = try await store.createProject(ProjectDraft(name: "P", date: decline))
        let kept = try await store.createRoom(projectID: project.id, name: "Kept")
        let goes = try await store.createRoom(projectID: project.id, name: "Goes")
        let keptDirectory = try await roomDirectory(store, project, kept)
        try SyncTestFixtures.writeRoom(into: keptDirectory)
        // The fixture's room.json is another room's: the room's own goes back.
        try await store.saveRoom(kept)
        try Data(CO2ReadingsFile.csv([CO2ReadingsTests.reading(0)]).utf8).write(to: keptDirectory.appendingPathComponent(CO2ReadingsFile.fileName))
        // Rows a run before left waiting stay waiting too.
        var record = SendRecord()
        let files = SyncManifest.files(forRoomDirectory: keptDirectory, deviceID: "D", projectID: project.id, roomID: kept.id)
        if let picture = files.first(where: { $0.kind == .scanPicture }) { record.record(picture, answer: .created, at: decline) }
        try record.save(toDirectory: keptDirectory)
        XCTAssertTrue(try SyncOffMarks.markRoom(keptDirectory, cause: .savedWhileOff, at: decline))

        let plan = try await SyncPlan.make(store: store, deviceID: "D")
        let rooms = plan.projects.flatMap(\.rooms)
        XCTAssertEqual(rooms.map(\.room.name), ["Goes"], "no files, no rows, no pictures, no sensor data of the kept room")
        XCTAssertFalse(plan.unsentFiles.contains { $0.localURL.path.hasPrefix(keptDirectory.path) })
        XCTAssertEqual(plan.held.rooms, 1)
    }

    func testTheMarkItselfNeverGoesAndAMarkTwiceKeepsTheFirst() throws {
        let room = try SyncTestFixtures.temporaryDirectory("mark-file")
        try SyncTestFixtures.writeRoom(into: room)
        XCTAssertTrue(try SyncOffMarks.markRoom(room, cause: .savedWhileOff, at: decline))
        XCTAssertFalse(try SyncOffMarks.markRoom(room, cause: .foundWhenTurnedOn, at: decline.addingTimeInterval(60)), "already marked")
        XCTAssertEqual(SyncOffMarks.mark(in: room)?.cause, .savedWhileOff)
        XCTAssertEqual(SyncOffMarks.mark(in: room)?.markedAt, decline)
        XCTAssertFalse(SyncTestFixtures.roomFiles(in: room).contains { $0.relativePath.contains("stays") })
    }

    func testAMarkThatCannotBeReadStillHolds() throws {
        let room = try SyncTestFixtures.temporaryDirectory("unreadable")
        try Data("not json".utf8).write(to: room.appendingPathComponent(SyncOffMarks.fileName))
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: room))
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: room), .everything, "an unreadable project mark holds everything")
    }

    // MARK: Projects

    func testAProjectMadeWhileOffStaysWithAllItsRooms() async throws {
        let store = try makeStore("project-off")
        let off = SyncOffSwitch(isOff: true)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "Made while off", date: decline))
        let directory = await store.projectDirectoryURL(projectID: project.id)
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: try XCTUnwrap(directory)), .everything)
        off.isOff = false
        let room = try await watched.createRoom(projectID: project.id, name: "Recorded while on")
        try await watched.saveAnnotations(RoomAnnotations(roomID: room.id), projectID: project.id)
        let roomFolder = try await roomDirectory(store, project, room)
        XCTAssertFalse(SyncOffMarks.mark(in: roomFolder) != nil, "the room itself has no mark")
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: roomFolder), "but it stays with its project")
        let plan = try await SyncPlan.make(store: store, deviceID: "D")
        XCTAssertTrue(plan.projects.isEmpty)
        XCTAssertEqual(plan.held.projects, 1)
    }

    func testAProjectWhoseDetailsWereSavedWhileOffKeepsThemButItsRoomsGoOneByOne() async throws {
        let store = try makeStore("project-details")
        let off = SyncOffSwitch(isOff: false)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        var project = try await watched.createProject(ProjectDraft(name: "Made while on", date: decline))
        let onRoom = try await watched.createRoom(projectID: project.id, name: "On")
        off.isOff = true
        project = try await watched.loadProject(id: project.id)
        project.notes = "typed while off"
        try await watched.saveProject(project)
        off.isOff = false
        let laterRoom = try await watched.createRoom(projectID: project.id, name: "Later, on")
        let directory = await store.projectDirectoryURL(projectID: project.id)
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: try XCTUnwrap(directory)), .details)

        let plan = try await SyncPlan.make(store: store, deviceID: "D")
        let item = try XCTUnwrap(plan.projects.first)
        XCTAssertTrue(item.manifest.isEmpty, "project.json never goes again")
        XCTAssertTrue(item.listsWaiting.isEmpty, "no ProjectVersions row")
        XCTAssertEqual(Set(item.rooms.map(\.room.id)), [onRoom.id, laterRoom.id], "rooms recorded while on go, with the project's id only")
        XCTAssertEqual(plan.held.projectDetails, 1)
    }

    func testARoomMadeWhileOffMarksItselfAndTheProjectDetailsItRewrote() async throws {
        let store = try makeStore("room-made-off")
        let off = SyncOffSwitch(isOff: false)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        off.isOff = true
        let room = try await watched.createRoom(projectID: project.id, name: "Off")
        let folder4 = try await roomDirectory(store, project, room)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: folder4))
        let directory = await store.projectDirectoryURL(projectID: project.id)
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: try XCTUnwrap(directory)), .details, "project.json now lists the room")
    }

    func testAProjectMarkOnlyGrowsFromDetailsToEverything() throws {
        let folder = try SyncTestFixtures.temporaryDirectory("grows")
        XCTAssertTrue(try SyncOffMarks.markProject(folder, madeWhileOff: false, cause: .savedWhileOff, at: decline))
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: folder), .details)
        XCTAssertTrue(try SyncOffMarks.markProject(folder, madeWhileOff: true, cause: .foundWhenTurnedOn, at: decline))
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: folder), .everything)
        XCTAssertFalse(try SyncOffMarks.markProject(folder, madeWhileOff: false, cause: .savedWhileOff, at: decline))
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: folder), .everything, "never back")
    }

    // MARK: The last look before a file goes

    func testTheLastLookBeforeAFileGoes() async throws {
        let store = try makeStore("last-look")
        let project = try await store.createProject(ProjectDraft(name: "P", date: decline))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let roomFolder = try await roomDirectory(store, project, room)
        let found = await store.projectDirectoryURL(projectID: project.id)
        let projectFolder = try XCTUnwrap(found)
        let roomFile = roomFolder.appendingPathComponent("room.json")
        let frame = roomFolder.appendingPathComponent(DatasetFrames.folderName).appendingPathComponent("frame-0001.jpg")
        let projectFile = projectFolder.appendingPathComponent("project.json")
        XCTAssertFalse(SyncOffMarks.keepsBack(roomFile))
        XCTAssertFalse(SyncOffMarks.keepsBack(projectFile))

        XCTAssertTrue(try SyncOffMarks.markProject(projectFolder, madeWhileOff: false, cause: .savedWhileOff, at: decline))
        XCTAssertTrue(SyncOffMarks.keepsBack(projectFile), "the project's details stay")
        XCTAssertFalse(SyncOffMarks.keepsBack(roomFile), "its rooms go one by one")

        XCTAssertTrue(try SyncOffMarks.markRoom(roomFolder, cause: .savedWhileOff, at: decline))
        XCTAssertTrue(SyncOffMarks.keepsBack(roomFile))
        XCTAssertTrue(SyncOffMarks.keepsBack(frame), "a picture deeper in the room too")
    }

    func testTheLastLookHoldsEveryFileOfAProjectMadeWhileOff() async throws {
        let store = try makeStore("last-look-made")
        let project = try await store.createProject(ProjectDraft(name: "P", date: decline))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let roomFolder = try await roomDirectory(store, project, room)
        let found = await store.projectDirectoryURL(projectID: project.id)
        XCTAssertTrue(try SyncOffMarks.markProject(try XCTUnwrap(found), madeWhileOff: true, cause: .savedWhileOff, at: decline))
        XCTAssertTrue(SyncOffMarks.keepsBack(roomFolder.appendingPathComponent("room.json")))
    }

    // MARK: Turning sending on again

    /// Files written past the store (the sensor's readings, the scan pictures) are found by their date
    /// when sending is turned on, before anything can go.
    func testTurningOnMarksEveryRoomWithAFileWrittenWhileOff() async throws {
        let store = try makeStore("sweep")
        let project = try await store.createProject(ProjectDraft(name: "P", date: decline))
        let quiet = try await store.createRoom(projectID: project.id, name: "Quiet")
        let readings = try await store.createRoom(projectID: project.id, name: "Readings")
        let bookkeeping = try await store.createRoom(projectID: project.id, name: "Bookkeeping")
        let before = decline.addingTimeInterval(-3600)
        for room in [quiet, readings, bookkeeping] { try age(try await roomDirectory(store, project, room), to: before) }
        let found = await store.projectDirectoryURL(projectID: project.id)
        let projectFolder = try XCTUnwrap(found)
        try age(projectFolder, to: before)

        let readingsFolder = try await roomDirectory(store, project, readings)
        try Data(CO2ReadingsFile.csv([CO2ReadingsTests.reading(0)]).utf8).write(to: readingsFolder.appendingPathComponent(CO2ReadingsFile.fileName))
        try setModified(readingsFolder.appendingPathComponent(CO2ReadingsFile.fileName), decline.addingTimeInterval(60))
        // The iPad's own bookkeeping is not recording: the send record and the picture check.
        let bookkeepingFolder = try await roomDirectory(store, project, bookkeeping)
        try SendRecord().save(toDirectory: bookkeepingFolder)
        try Data("{}".utf8).write(to: bookkeepingFolder.appendingPathComponent(SyncPeopleBook.fileName))
        try setModified(bookkeepingFolder.appendingPathComponent(SendRecord.fileName), decline.addingTimeInterval(60))
        try setModified(bookkeepingFolder.appendingPathComponent(SyncPeopleBook.fileName), decline.addingTimeInterval(60))

        let result = try await SyncOffSweep.markRecordedWhileOff(store: store, since: decline, now: decline.addingTimeInterval(120))
        XCTAssertEqual(result.rooms, 1)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: readingsFolder))
        XCTAssertEqual(SyncOffMarks.mark(in: readingsFolder)?.cause, .foundWhenTurnedOn)
        let folder5 = try await roomDirectory(store, project, quiet)
        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: folder5))
        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: bookkeepingFolder))
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: projectFolder), .none, "project.json not touched")
    }

    func testTurningOnFindsAProjectMadeOrChangedWhileOff() async throws {
        let clockTimes = [decline.addingTimeInterval(-7200), decline.addingTimeInterval(30)]
        let index = Counter()
        let store = ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("sweep-projects")) { clockTimes[min(index.next(), 1)] }
        let old = try await store.createProject(ProjectDraft(name: "Old", date: decline))
        let new = try await store.createProject(ProjectDraft(name: "New", date: decline))
        let oldFound = await store.projectDirectoryURL(projectID: old.id)
        let newFound = await store.projectDirectoryURL(projectID: new.id)
        let oldFolder = try XCTUnwrap(oldFound)
        let newFolder = try XCTUnwrap(newFound)
        try setModified(oldFolder.appendingPathComponent("project.json"), decline.addingTimeInterval(40))
        try setModified(newFolder.appendingPathComponent("project.json"), decline.addingTimeInterval(30))

        let result = try await SyncOffSweep.markRecordedWhileOff(store: store, since: decline, now: decline.addingTimeInterval(120))
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: oldFolder), .details)
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: newFolder), .everything, "made while off")
        XCTAssertEqual(result.projects, 1)
        XCTAssertEqual(result.projectDetails, 1)
    }

    // MARK: Existing installs

    func testTheFirstLaunchMarksEverythingOnlyWhenTheAnswerIsNo() async throws {
        for (answer, marks) in [(Optional(declined()), true), (Optional(agreed()), false), (nil, false)] {
            let store = try makeStore("migration")
            let project = try await store.createProject(ProjectDraft(name: "P", date: decline))
            let room = try await store.createRoom(projectID: project.id, name: "R")
            let result = try await SyncOffSweep.markForExistingInstall(store: store, consent: answer, hasKey: true, now: decline.addingTimeInterval(60))
            let roomFolder = try await roomDirectory(store, project, room)
            let projectFound = await store.projectDirectoryURL(projectID: project.id)
            let projectFolder = try XCTUnwrap(projectFound)
            XCTAssertEqual(SyncOffMarks.roomStays(roomDirectory: roomFolder), marks, String(describing: answer?.choice))
            XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: projectFolder) != .none, marks)
            XCTAssertEqual(result.rooms, marks ? 1 : 0)
            if marks { XCTAssertEqual(SyncOffMarks.mark(in: roomFolder)?.cause, .existingInstall) }
        }
    }

    func testTheFirstLaunchOfABuildWithoutAKeyMarksNothing() async throws {
        let store = try makeStore("migration-keyless")
        let project = try await store.createProject(ProjectDraft(name: "P", date: decline))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        _ = try await SyncOffSweep.markForExistingInstall(store: store, consent: declined(), hasKey: false, now: decline)
        let folder6 = try await roomDirectory(store, project, room)
        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: folder6))
    }

    // MARK: Logs

    private func logFile(_ name: String, bytes: Int64, live: Bool = false) -> SyncLogFile {
        SyncLogFile(name: name, url: URL(fileURLWithPath: "/tmp/" + name), bytes: bytes, startedAt: decline, isLive: live)
    }

    func testLogLinesWrittenWhileOffNeverGo() {
        let before = logFile("flight-before.log", bytes: 500)
        let during = logFile("flight-during.log", bytes: 800)
        let live = logFile("flight-live.log", bytes: 300, live: true)
        var record = LogSendRecord()
        record.cutOff([
            dated(before, decline.addingTimeInterval(-600)), dated(during, decline.addingTimeInterval(60)), dated(live, decline.addingTimeInterval(90)),
        ], since: decline)

        var sends = SyncLogs.plan([before, during, live], record: record, deviceID: "D", endOfSession: true)
        XCTAssertEqual(sends.map(\.file.name), ["flight-before.log"], "a file closed before the off time goes as before; the rest is cut")

        // Lines written after sending is on again go, from the cut on.
        let grownLive = logFile("flight-live.log", bytes: 450, live: true)
        let closedDuring = logFile("flight-during.log", bytes: 900)
        sends = SyncLogs.plan([closedDuring, grownLive], record: record, deviceID: "D", endOfSession: true)
        XCTAssertEqual(sends.map { [$0.start, $0.end] }, [[800, 900], [300, 450]])
        XCTAssertFalse(sends.contains { $0.isWhole }, "a cut file never goes whole")
        for send in sends { record.recordSent(send) }
        XCTAssertTrue(SyncLogs.plan([closedDuring, logFile("flight-live.log", bytes: 450)], record: record, deviceID: "D", endOfSession: true).isEmpty, "nothing twice")
    }

    private func dated(_ file: SyncLogFile, _ date: Date) -> SyncLogFile {
        var file = file
        file.modifiedAt = date
        return file
    }

    /// A log record that can't be read (an empty one) still keeps the off time's lines out: a file
    /// written to in a recorded off time goes not at all.
    func testWithoutTheRecordTheOffWindowsStillHoldTheFiles() {
        let window = DateInterval(start: decline, end: decline.addingTimeInterval(300))
        var closedBefore = logFile("flight-before.log", bytes: 500)
        closedBefore.startedAt = decline.addingTimeInterval(-900)
        closedBefore.modifiedAt = decline.addingTimeInterval(-600)
        var spans = logFile("flight-spans.log", bytes: 800)
        spans.startedAt = decline.addingTimeInterval(-900)
        spans.modifiedAt = decline.addingTimeInterval(600)
        var after = logFile("flight-after.log", bytes: 200)
        after.startedAt = decline.addingTimeInterval(400)
        after.modifiedAt = decline.addingTimeInterval(500)
        let sends = SyncLogs.plan([closedBefore, spans, after], record: LogSendRecord(), deviceID: "D", endOfSession: true, offWindows: [window])
        XCTAssertEqual(sends.map(\.file.name), ["flight-before.log", "flight-after.log"])
    }

    /// The AppLogs row of a piece of a cut file counts the warnings of what goes, not of the cut lines.
    func testTheRowOfACutFileCountsOnlyWhatGoes() {
        let text = Data("WARNING one\nerror two\nfine\nfailed three\n".utf8)
        let file = logFile("flight-a.log", bytes: Int64(text.count))
        let cutAt = Int64("WARNING one\nerror two\n".utf8.count)
        let piece = SyncLogSend(file: file, start: cutAt, end: Int64(text.count), labKeyPath: "x")
        XCTAssertEqual(SyncLogs.warningCount(in: SyncLogs.rowText(of: piece, fileData: text, cut: true)), 1)
        XCTAssertEqual(SyncLogs.warningCount(in: SyncLogs.rowText(of: piece, fileData: text, cut: false)), 3, "as before for a file that was never cut")
    }

    func testAnOldRecordWithoutTheCutStillReads() throws {
        let data = Data("{\"files\":{\"flight-a.log\":{\"sentBytes\":10,\"closedSent\":true}}}".utf8)
        let record = try JSONCoding.decoder().decode(LogSendRecord.self, from: data)
        XCTAssertEqual(record.files["flight-a.log"]?.sentBytes, 10)
    }

    // MARK: The room's line

    func testTheRoomLineIsCalmInformation() {
        XCTAssertEqual(AppMessage.roomStaysOnThisIPad.kind, .information)
        XCTAssertEqual(AppMessage.roomStaysOnThisIPad.place, .roomScreen)
        XCTAssertEqual(AppMessage.roomStaysOnThisIPad.texts, [SyncText.roomStaysOnThisIPad])
        XCTAssertEqual(SyncText.roomStaysOnThisIPad, "Recorded while Send to the lab was off, so it stays on this iPad.")
        XCTAssertFalse(ConsentText.settingsOffFooter.contains("the rooms on this iPad start going"), "the footer no longer promises every room goes")
        XCTAssertTrue(ConsentText.settingsOffFooter.contains("stays"))
    }
}

/// A count for a clock that answers in turn.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = -1
    func next() -> Int { lock.withLock { value += 1; return value } }
}
