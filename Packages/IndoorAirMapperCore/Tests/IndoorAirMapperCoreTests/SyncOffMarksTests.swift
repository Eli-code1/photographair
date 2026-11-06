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
        for index in 0..<6 { rooms.append(try await watched.createRoom(projectID: project.id, name: "R\(index)")) }
        off.isOff = true
        var renamed = rooms[0]
        renamed.name = "Renamed"
        try await watched.saveRoom(renamed)
        try await watched.saveAirflow(AirflowDocument(roomID: rooms[1].id), projectID: project.id)
        try await watched.saveArtifact(Data("usdz".utf8), kind: .usdz, projectID: project.id, roomID: rooms[2].id)
        _ = try await watched.savePhoto(Data("photo".utf8), fileExtension: "heic", projectID: project.id, roomID: rooms[3].id)
        try await watched.saveCandidateThumbnail(Data("jpg".utf8), candidateID: UUID(), projectID: project.id, roomID: rooms[4].id)
        try await watched.deleteArtifact(.worldMap, projectID: project.id, roomID: rooms[5].id)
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
        record.cutOff([before, during, live], modifiedAt: [
            before.name: decline.addingTimeInterval(-600), during.name: decline.addingTimeInterval(60), live.name: decline.addingTimeInterval(90),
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
