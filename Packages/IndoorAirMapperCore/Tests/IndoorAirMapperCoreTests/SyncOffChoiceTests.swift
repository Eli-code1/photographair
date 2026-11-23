import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task b86a. The owner, 2026-11-06: "replace this with 'This room was not uploaded to the lab. Would you
/// like to upload it?' or something and then a button to do so or not." A room recorded while Send to the
/// lab was off asks once whether to send it; the answer is the consent for that room alone.
final class SyncOffChoiceTests: XCTestCase {
    private let decline = Date(timeIntervalSince1970: 1_800_000_000)
    private var answer: Date { decline.addingTimeInterval(3_600) }

    private func makeStore(_ name: String) throws -> ProjectStore {
        ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("choice-" + name))
    }

    private func roomDirectory(_ store: any ProjectStoring, _ project: Project, _ room: RoomRecord) async throws -> URL {
        let found = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        return try XCTUnwrap(found)
    }

    private func projectDirectory(_ store: any ProjectStoring, _ project: Project) async throws -> URL {
        let found = await store.projectDirectoryURL(projectID: project.id)
        return try XCTUnwrap(found)
    }

    private func goingRooms(_ store: any ProjectStoring, onlyCheckedPictures: Bool = false) async throws -> [String] {
        let plan = try await SyncPlan.make(store: store, deviceID: "D", onlyCheckedPictures: onlyCheckedPictures)
        return plan.projects.flatMap(\.rooms).map(\.room.name).sorted()
    }

    /// A project made while on with two rooms, both recorded into while off.
    private func twoRoomsRecordedWhileOff(_ name: String) async throws -> (ProjectStore, Project, RoomRecord, RoomRecord) {
        let store = try makeStore(name)
        let off = SyncOffSwitch(isOff: false)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        let first = try await watched.createRoom(projectID: project.id, name: "First")
        let second = try await watched.createRoom(projectID: project.id, name: "Second")
        off.isOff = true
        try await watched.saveAnnotations(RoomAnnotations(roomID: first.id), projectID: project.id)
        try await watched.saveAnnotations(RoomAnnotations(roomID: second.id), projectID: project.id)
        off.isOff = false
        return (store, project, first, second)
    }

    // MARK: The states

    func testARoomRecordedWhileOnIsNotAsked() async throws {
        let store = try makeStore("on")
        let project = try await store.createProject(ProjectDraft(name: "P", date: decline))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let state = SyncOffChoice.state(roomDirectory: try await roomDirectory(store, project, room))
        XCTAssertEqual(state, .notRecordedWhileOff)
        XCTAssertFalse(state.recordedWhileOff)
        XCTAssertFalse(SyncOffChoice.asksOnScreen(state, sendsToLab: true, walkPending: false))
        XCTAssertFalse(SyncOffChoice.offersMenuRow(state, sendsToLab: true, walkPending: false))
    }

    func testAMarkedRoomIsNotAskedYetAndAsksOnlyWhileSendingIsOn() async throws {
        let (store, project, first, _) = try await twoRoomsRecordedWhileOff("asks")
        let state = SyncOffChoice.state(roomDirectory: try await roomDirectory(store, project, first))
        XCTAssertEqual(state, .notAskedYet)
        XCTAssertTrue(state.recordedWhileOff)
        XCTAssertTrue(SyncOffChoice.asksOnScreen(state, sendsToLab: true, walkPending: false))
        XCTAssertFalse(SyncOffChoice.asksOnScreen(state, sendsToLab: false, walkPending: false), "while sending is off nothing goes, so nothing asks")
        XCTAssertFalse(SyncOffChoice.offersMenuRow(state, sendsToLab: true, walkPending: false), "the question is on the screen already")
    }

    /// Task b85a wrote marks without an answer: they read as "not asked yet".
    func testAnOldMarkReadsAsNotAskedYet() throws {
        let room = try SyncTestFixtures.temporaryDirectory("old-mark")
        let old = #"{"kind":"room","cause":"savedWhileOff","markedAt":"2027-01-15T08:00:00Z"}"#
        try Data(old.utf8).write(to: room.appendingPathComponent(SyncOffMarks.fileName))
        XCTAssertEqual(SyncOffMarks.mark(in: room)?.choice, nil)
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: room), .notAskedYet)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: room))
    }

    func testAMarkThatCannotBeReadIsNotAskedYetAndStillHolds() throws {
        let room = try SyncTestFixtures.temporaryDirectory("unreadable-choice")
        try Data("not json".utf8).write(to: room.appendingPathComponent(SyncOffMarks.fileName))
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: room), .notAskedYet)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: room))
    }

    // MARK: Send to the Lab

    func testSendClearsOnlyThisRoomAndTheNextSyncSendsIt() async throws {
        let (store, project, first, second) = try await twoRoomsRecordedWhileOff("send")
        let found1 = try await goingRooms(store)
        XCTAssertEqual(found1, [])
        let firstFolder = try await roomDirectory(store, project, first)
        let sent = try SyncOffChoice.send(roomDirectory: firstFolder, at: answer)
        XCTAssertEqual(sent.projectReleased, .none)
        XCTAssertEqual(sent.otherRoomsKept, 0)

        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: firstFolder))
        XCTAssertFalse(SyncOffMarks.keepsBack(firstFolder.appendingPathComponent("room.json")), "the last look lets it go")
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: firstFolder), .sentToTheLab)
        let secondFolder = try await roomDirectory(store, project, second)
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: secondFolder), .notAskedYet, "the other room keeps its mark")
        let found2 = try await goingRooms(store)
        XCTAssertEqual(found2, ["First"])
        let held = try await SyncOffSweep.heldIDs(store: store)
        XCTAssertFalse(held.contains(first.id))
        XCTAssertTrue(held.contains(second.id))
    }

    func testTheSentRecordKeepsWhenTheRoomWasMarkedAndWhenItWasSent() async throws {
        let (store, project, first, _) = try await twoRoomsRecordedWhileOff("record")
        let folder = try await roomDirectory(store, project, first)
        let before = try XCTUnwrap(SyncOffMarks.mark(in: folder))
        try SyncOffChoice.send(roomDirectory: folder, at: answer)
        let record = try XCTUnwrap(SyncOffChoice.sentRecord(in: folder))
        XCTAssertEqual(record.choice, .sentToTheLab)
        XCTAssertEqual(record.answeredAt, answer)
        XCTAssertEqual(record.markedAt, before.markedAt)
        XCTAssertEqual(record.cause, before.cause)
        XCTAssertFalse(SyncTestFixtures.roomFiles(in: folder).contains { $0.relativePath.contains("sent") }, "the record itself never goes")
    }

    func testPicturesStillWaitForTheCheckAfterSend() async throws {
        let store = try makeStore("pictures")
        let off = SyncOffSwitch(isOff: false)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        let room = try await watched.createRoom(projectID: project.id, name: "R")
        off.isOff = true
        _ = try await watched.savePhoto(Data("photo".utf8), fileExtension: "heic", projectID: project.id, roomID: room.id)
        off.isOff = false
        let folder = try await roomDirectory(store, project, room)
        try SyncOffChoice.send(roomDirectory: folder, at: answer)

        let plan = try await SyncPlan.make(store: store, deviceID: "D", onlyCheckedPictures: true)
        let item = try XCTUnwrap(plan.projects.first?.rooms.first)
        XCTAssertGreaterThan(item.picturesKeptBack, 0, "the photo waits for Check Pictures")
        XCTAssertFalse(plan.unsentFiles.contains { $0.localURL.lastPathComponent.hasSuffix(".heic") })
        XCTAssertEqual(PictureReview.tiles(of: PictureReview.waiting(inRoomDirectory: folder)).count, 1, "the room asks for the check as any room")
    }

    func testSendAlsoLetsTheProjectDetailsGoWhenTheyWereHeld() async throws {
        let store = try makeStore("details")
        let off = SyncOffSwitch(isOff: false)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        let other = try await watched.createRoom(projectID: project.id, name: "Other")
        off.isOff = true
        // Making a room rewrites project.json: the project's details are held too.
        let room = try await watched.createRoom(projectID: project.id, name: "Made while off")
        try await watched.saveAnnotations(RoomAnnotations(roomID: other.id), projectID: project.id)
        off.isOff = false
        let folder = try await roomDirectory(store, project, room)
        let projectFolder = try await projectDirectory(store, project)
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: projectFolder), .details)
        XCTAssertTrue(SyncOffChoice.projectGoesToo(roomDirectory: folder))
        XCTAssertEqual(SyncOffChoice.questionDetail(projectGoesToo: true), "Its project's details go too: the name, date, site, and notes.")

        let sent = try SyncOffChoice.send(roomDirectory: folder, at: answer)
        XCTAssertEqual(sent.projectReleased, .details)
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: projectFolder), .none)
        XCTAssertFalse(SyncOffMarks.keepsBack(projectFolder.appendingPathComponent("project.json")))
        XCTAssertNotNil(SyncOffChoice.sentRecord(in: projectFolder), "the project remembers it was let go")
        let plan = try await SyncPlan.make(store: store, deviceID: "D")
        let item = try XCTUnwrap(plan.projects.first)
        XCTAssertFalse(item.manifest.isEmpty, "project.json goes with the room")
        XCTAssertEqual(item.rooms.map(\.room.name), ["Made while off"], "the other room recorded while off stays")
        XCTAssertEqual(plan.held.projectDetails, 0)
    }

    func testAProjectMadeWhileOffGoesWithTheRoomAndItsOtherRoomsStay() async throws {
        let store = try makeStore("made-off")
        let off = SyncOffSwitch(isOff: true)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "Made while off", date: decline))
        let chosen = try await watched.createRoom(projectID: project.id, name: "Chosen")
        off.isOff = false
        // Recorded while on, but it stays with its project: it has no mark of its own.
        let later = try await watched.createRoom(projectID: project.id, name: "Later")
        let laterFolder = try await roomDirectory(store, project, later)
        XCTAssertNil(SyncOffMarks.mark(in: laterFolder))
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: laterFolder), .notAskedYet, "it stays with its project, so it asks")
        let folder = try await roomDirectory(store, project, chosen)
        XCTAssertTrue(SyncOffChoice.projectGoesToo(roomDirectory: folder))

        let sent = try SyncOffChoice.send(roomDirectory: folder, at: answer)
        XCTAssertEqual(sent.projectReleased, .everything)
        XCTAssertEqual(sent.otherRoomsKept, 1)
        XCTAssertEqual(SyncOffMarks.mark(in: laterFolder)?.cause, .withItsProject, "the other room gets a mark of its own first")
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: laterFolder))
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: laterFolder), .notAskedYet)
        let projectFolder = try await projectDirectory(store, project)
        XCTAssertEqual(SyncOffMarks.projectHold(projectDirectory: projectFolder), .none)
        let found3 = try await goingRooms(store)
        XCTAssertEqual(found3, ["Chosen"])
        let plan = try await SyncPlan.make(store: store, deviceID: "D")
        XCTAssertFalse(try XCTUnwrap(plan.projects.first).manifest.isEmpty, "the project's details go with the room")
    }

    func testTheQuestionSaysNothingOfTheProjectWhenItIsNotHeld() async throws {
        let (store, project, first, _) = try await twoRoomsRecordedWhileOff("no-project")
        let found4 = try await roomDirectory(store, project, first)
        XCTAssertFalse(SyncOffChoice.projectGoesToo(roomDirectory: found4))
        XCTAssertNil(SyncOffChoice.questionDetail(projectGoesToo: false))
    }

    // MARK: Keep on This iPad

    func testKeepKeepsTheRoomForGoodAndTheQuestionDoesNotComeBack() async throws {
        let (store, project, first, second) = try await twoRoomsRecordedWhileOff("keep")
        let folder = try await roomDirectory(store, project, first)
        let before = try XCTUnwrap(SyncOffMarks.mark(in: folder))
        try SyncOffChoice.keep(roomDirectory: folder, at: answer)

        let state = SyncOffChoice.state(roomDirectory: folder)
        XCTAssertEqual(state, .keptOnThisIPad)
        XCTAssertFalse(SyncOffChoice.asksOnScreen(state, sendsToLab: true, walkPending: false), "the question doesn't come back")
        XCTAssertTrue(SyncOffChoice.offersMenuRow(state, sendsToLab: true, walkPending: false), "the way back is in the room's menu")
        XCTAssertFalse(SyncOffChoice.offersMenuRow(state, sendsToLab: false, walkPending: false))
        let mark = try XCTUnwrap(SyncOffMarks.mark(in: folder))
        XCTAssertEqual(mark.choice, .keptOnThisIPad)
        XCTAssertEqual(mark.answeredAt, answer)
        XCTAssertEqual(mark.markedAt, before.markedAt, "the mark keeps when it was made")
        XCTAssertEqual(mark.cause, before.cause)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: folder))
        XCTAssertTrue(SyncOffMarks.keepsBack(folder.appendingPathComponent("room.json")))
        let found5 = try await goingRooms(store)
        XCTAssertEqual(found5, [], "the sync engine's work list skips a kept room")
        let found6 = try await roomDirectory(store, project, second)
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: found6), .notAskedYet)
    }

    func testAKeptRoomStaysAfterTheWalksAndANewMark() async throws {
        let (store, project, first, _) = try await twoRoomsRecordedWhileOff("keep-walk")
        let folder = try await roomDirectory(store, project, first)
        try SyncOffChoice.keep(roomDirectory: folder, at: answer)
        XCTAssertFalse(try SyncOffMarks.markRoom(folder, cause: .foundWhenTurnedOn, at: answer.addingTimeInterval(60)))
        _ = try await SyncOffSweep.markRecordedWhileOff(store: store, since: decline, now: answer.addingTimeInterval(60))
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: folder), .keptOnThisIPad)
    }

    func testKeepInAProjectMadeWhileOffGivesTheRoomAMarkOfItsOwn() async throws {
        let store = try makeStore("keep-made-off")
        let off = SyncOffSwitch(isOff: true)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        off.isOff = false
        let room = try await watched.createRoom(projectID: project.id, name: "Later")
        let folder = try await roomDirectory(store, project, room)
        try SyncOffChoice.keep(roomDirectory: folder, at: answer)
        let mark = try XCTUnwrap(SyncOffMarks.mark(in: folder))
        XCTAssertEqual(mark.kind, .room)
        XCTAssertEqual(mark.cause, .withItsProject)
        XCTAssertEqual(mark.choice, .keptOnThisIPad)
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: folder), .keptOnThisIPad)
    }

    func testTheMenuRowAsksAgainAndSendLetsAKeptRoomGo() async throws {
        let (store, project, first, _) = try await twoRoomsRecordedWhileOff("keep-then-send")
        let folder = try await roomDirectory(store, project, first)
        try SyncOffChoice.keep(roomDirectory: folder, at: answer)
        try SyncOffChoice.send(roomDirectory: folder, at: answer.addingTimeInterval(60))
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: folder), .sentToTheLab)
        let found7 = try await goingRooms(store)
        XCTAssertEqual(found7, ["First"])
    }

    // MARK: A later off time

    func testARoomSentBeforeIsMarkedAgainWhenRecordedIntoWhileOffAgain() async throws {
        let store = try makeStore("again")
        let off = SyncOffSwitch(isOff: true)
        let watched = ForwardingProjectStore(store, offSwitch: SyncOffSwitch(isOff: false))
        let project = try await watched.createProject(ProjectDraft(name: "P", date: decline))
        let room = try await watched.createRoom(projectID: project.id, name: "R")
        let offStore = ForwardingProjectStore(store, offSwitch: off)
        try await offStore.saveAnnotations(RoomAnnotations(roomID: room.id), projectID: project.id)
        let folder = try await roomDirectory(store, project, room)
        try SyncOffChoice.send(roomDirectory: folder, at: answer)
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: folder), .sentToTheLab)

        try await offStore.saveAnnotations(RoomAnnotations(roomID: room.id), projectID: project.id)
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: folder), .notAskedYet, "a new off time asks again")
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: folder))
        let found8 = try await goingRooms(store)
        XCTAssertEqual(found8, [])
    }

    // MARK: Fix round 1

    /// Review note 4: while the turn-on walk is owed or running, a Send would be undone by the walk, so
    /// nothing asks and the menu row waits too.
    func testNothingAsksWhileTheTurnOnWalkIsPending() {
        XCTAssertFalse(SyncOffChoice.asksOnScreen(.notAskedYet, sendsToLab: true, walkPending: true))
        XCTAssertFalse(SyncOffChoice.offersMenuRow(.keptOnThisIPad, sendsToLab: true, walkPending: true))
        XCTAssertTrue(SyncOffChoice.asksOnScreen(.notAskedYet, sendsToLab: true, walkPending: false))
        XCTAssertTrue(SyncOffChoice.offersMenuRow(.keptOnThisIPad, sendsToLab: true, walkPending: false))
    }

    /// Review note 6: a room the lab already has (an earlier version went) asks about its changes.
    func testARoomTheLabHasAsksAboutItsChanges() async throws {
        let (store, project, first, _) = try await twoRoomsRecordedWhileOff("changes")
        let folder = try await roomDirectory(store, project, first)
        XCTAssertFalse(SyncOffChoice.labHasAnEarlierVersion(roomDirectory: folder))
        XCTAssertEqual(SyncOffChoice.question(labHasAnEarlierVersion: false), SyncText.roomNotSentQuestion)
        var record = SendRecord()
        let file = try XCTUnwrap(SyncManifest.files(forRoomDirectory: folder, deviceID: "D", projectID: project.id, roomID: first.id).first)
        record.record(file, answer: .created, at: decline)
        try record.save(toDirectory: folder)
        XCTAssertTrue(SyncOffChoice.labHasAnEarlierVersion(roomDirectory: folder))
        XCTAssertEqual(SyncOffChoice.question(labHasAnEarlierVersion: true), SyncText.roomChangesNotSentQuestion)
    }

    /// Ruling 2: an answer that can't be saved changes nothing (the screen then says so).
    func testAnAnswerThatCanNotBeSavedChangesNothing() throws {
        let missing = try SyncTestFixtures.temporaryDirectory("missing").appendingPathComponent("rooms").appendingPathComponent("gone")
        XCTAssertThrowsError(try SyncOffChoice.send(roomDirectory: missing, at: answer))
        XCTAssertThrowsError(try SyncOffChoice.keep(roomDirectory: missing, at: answer))
        XCTAssertEqual(SyncOffChoice.state(roomDirectory: missing), .notRecordedWhileOff)
    }

    /// Ruling 3: the Settings footer while off agrees with the policy.
    func testTheSettingsFooterOffersTheRoomsChoice() {
        XCTAssertEqual(ConsentText.settingsOffFooter, "Nothing goes to the lab from this iPad. What you record while this is off stays here even after you turn it on, unless you send a room from its screen. If you turn it on, the other rooms on this iPad start uploading to LabKey. Their pictures upload after you approve them. What the lab already has stays there.")
        XCTAssertFalse(ConsentText.settingsOffFooter.contains("\u{2014}"))
    }

    // MARK: The texts

    func testTheQuestionIsInTheOwnersVoice() {
        XCTAssertEqual(SyncText.roomNotSentQuestion, "This room hasn't been sent to the lab. Send it now?")
        XCTAssertEqual(SyncText.sendRoomButton, "Send to the Lab")
        XCTAssertEqual(SyncText.keepRoomButton, "Keep on This iPad")
        XCTAssertEqual(SyncText.sendRoomRow, "Send This Room to the Lab")
        XCTAssertEqual(SyncText.roomNotSentProjectToo, "Its project's details go too: the name, date, site, and notes.")
        XCTAssertEqual(SyncText.roomChangesNotSentQuestion, "This room's changes haven't gone to the lab. Send them now?")
        XCTAssertEqual(SyncText.roomAnswerNotSaved, "Your answer couldn't be saved, so this room stays on this iPad for now. Try again.")
        XCTAssertEqual(AppMessage.roomAnswerNotSaved.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.roomAnswerNotSaved.place, .roomScreen)
        XCTAssertEqual(AppMessage.roomAnswerNotSaved.texts, [SyncText.roomAnswerNotSaved])
        XCTAssertEqual(AppMessage.roomNotSentQuestion.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.roomNotSentQuestion.place, .roomScreen)
        XCTAssertEqual(AppMessage.roomNotSentQuestion.texts, [SyncText.roomNotSentQuestion, SyncText.roomChangesNotSentQuestion, SyncText.roomNotSentProjectToo, SyncText.sendRoomButton, SyncText.keepRoomButton, SyncText.sendRoomRow])
        for text in AppMessage.roomNotSentQuestion.texts + AppMessage.roomAnswerNotSaved.texts {
            for word in ["tracking", "frame", "coordinate", "relocaliz", "features", "please", "!", "\u{2014}", "\u{2013}", "simply"] {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
        for button in [SyncText.sendRoomButton, SyncText.keepRoomButton, SyncText.sendRoomRow] {
            let words = button.split(separator: " ")
            for word in words where !["to", "the", "on"].contains(word) || word == words.first {
                XCTAssertTrue(word.first?.isUppercase == true || word.hasPrefix("i"), "Title Case: \(button)")
            }
        }
    }

    func testTheFlightRecorderLines() {
        XCTAssertEqual(SyncOffChoice.Sent(projectReleased: .none, otherRoomsKept: 0).line,
                       "a room recorded while sending was off: the person chose Send to the Lab, project details go too=no, other rooms of its project kept=0")
        XCTAssertEqual(SyncOffChoice.Sent(projectReleased: .everything, otherRoomsKept: 2).line,
                       "a room recorded while sending was off: the person chose Send to the Lab, project details go too=yes, other rooms of its project kept=2")
        XCTAssertEqual(SyncOffChoice.keptLine, "a room recorded while sending was off: the person chose Keep on This iPad")
    }

    // MARK: The export

    func testTheExportSaysWhetherTheRoomWasRecordedWhileOffAndTheChoice() throws {
        let room = RoomRecord(projectID: UUID(), name: "R", createdAt: decline, updatedAt: decline)
        let plain = ExportRoomDocument(room, folder: "rooms/r")
        XCTAssertFalse(plain.recordedWhileSendingWasOff)
        XCTAssertNil(plain.labChoice)
        for state in [SyncOffRoomState.notAskedYet, .keptOnThisIPad, .sentToTheLab] {
            let document = ExportRoomDocument(room, folder: "rooms/r", offState: state)
            XCTAssertTrue(document.recordedWhileSendingWasOff)
            XCTAssertEqual(document.labChoice, state)
            let json = try XCTUnwrap(String(data: try JSONCoding.encoder().encode(document), encoding: .utf8))
            XCTAssertTrue(json.contains("\"labChoice\" : \"\(state.rawValue)\"") || json.contains("\"labChoice\":\"\(state.rawValue)\""), json)
        }
        // Task b109: the room's location is in the exported room.json when it has one, and left out when not.
        XCTAssertNil(plain.location)
        XCTAssertFalse(try XCTUnwrap(String(data: try JSONCoding.encoder().encode(plain), encoding: .utf8)).contains("location"))
        var located = room
        located.location = RoomLocation(latitude: 43.0731, longitude: -89.4012, horizontalAccuracyMeters: 12, isApproximate: true, takenAt: decline)
        let exported = try JSONCoding.decoder().decode(ExportRoomDocument.self, from: try JSONCoding.encoder().encode(ExportRoomDocument(located, folder: "rooms/r")))
        XCTAssertEqual(exported.location, located.location)
        XCTAssertEqual(SyncOffRoomState.notAskedYet.rawValue, "notAskedYet")
        XCTAssertEqual(SyncOffRoomState.keptOnThisIPad.rawValue, "keptOnThisIPad")
        XCTAssertEqual(SyncOffRoomState.sentToTheLab.rawValue, "sentToTheLab")
    }

    func testTheExportOfAProjectCarriesTheRoomsChoice() async throws {
        let (store, project, first, second) = try await twoRoomsRecordedWhileOff("export")
        try SyncOffChoice.keep(roomDirectory: try await roomDirectory(store, project, first), at: answer)
        let root = try SyncTestFixtures.temporaryDirectory("export-out")
        _ = try await ProjectPackager(store: store, appVersion: "test", exportedAt: answer).stage(projectID: project.id, into: root)
        let rooms = root.appendingPathComponent("rooms")
        let folders = try FileManager.default.contentsOfDirectory(at: rooms, includingPropertiesForKeys: nil)
        var choices: [String: SyncOffRoomState?] = [:]
        for folder in folders {
            let document = try JSONCoding.decoder().decode(ExportRoomDocument.self, from: Data(contentsOf: folder.appendingPathComponent("room.json")))
            XCTAssertTrue(document.recordedWhileSendingWasOff)
            choices[document.name] = document.labChoice
        }
        XCTAssertEqual(choices[first.name], .keptOnThisIPad)
        XCTAssertEqual(choices[second.name], .notAskedYet)
    }
}
