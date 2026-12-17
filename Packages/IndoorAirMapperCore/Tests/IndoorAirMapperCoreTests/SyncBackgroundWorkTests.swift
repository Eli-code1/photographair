import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 90: the iPad also sends while it charges on Wi-Fi with the app closed. iOS runs a
/// processing task when it likes (network and power); the app asks for one whenever a run ends
/// with work left and when it goes to the background. These are the rules of that decision and the
/// line the flight recorder writes for each background launch. Nothing here touches the network.
final class SyncBackgroundScheduleTests: XCTestCase {
    func testTheTasksHaveTheirNamesAndTheProcessingOneWantsNetworkAndPower() {
        XCTAssertEqual(SyncBackgroundSchedule.catchUpIdentifier, "edu.wisc.pathology.photographair.sync.catchup")
        XCTAssertEqual(SyncBackgroundSchedule.refreshIdentifier, "edu.wisc.pathology.photographair.sync.refresh")
        XCTAssertTrue(SyncBackgroundSchedule.catchUpNeedsNetwork)
        XCTAssertTrue(SyncBackgroundSchedule.catchUpNeedsPower)
        XCTAssertEqual(SyncBackgroundSchedule.permittedIdentifiers, [SyncBackgroundSchedule.catchUpIdentifier, SyncBackgroundSchedule.refreshIdentifier])
        XCTAssertGreaterThan(SyncBackgroundSchedule.refreshEarliestDelay, SyncBackgroundSchedule.catchUpEarliestDelay)
    }

    func testWorkLeftAsksForTheProcessingTask() {
        let files = SyncWorkLeft(files: 3, rowsWaiting: false, logsWaiting: false)
        XCTAssertEqual(SyncBackgroundSchedule.catchUp(files, hasKey: true, consented: true, paused: false), .schedule)
        let rows = SyncWorkLeft(files: 0, rowsWaiting: true, logsWaiting: false)
        XCTAssertEqual(SyncBackgroundSchedule.catchUp(rows, hasKey: true, consented: true, paused: false), .schedule, "a refused list tries again")
        let logs = SyncWorkLeft(files: 0, rowsWaiting: false, logsWaiting: true)
        XCTAssertEqual(SyncBackgroundSchedule.catchUp(logs, hasKey: true, consented: true, paused: false), .schedule)
    }

    func testNothingLeftOrNoKeyOrPausedCancelsIt() {
        XCTAssertEqual(SyncBackgroundSchedule.catchUp(.nothing, hasKey: true, consented: true, paused: false), .cancel)
        let files = SyncWorkLeft(files: 3, rowsWaiting: true, logsWaiting: true)
        XCTAssertEqual(SyncBackgroundSchedule.catchUp(files, hasKey: false, consented: true, paused: false), .cancel, "a build without a key sends nothing")
        XCTAssertEqual(SyncBackgroundSchedule.catchUp(files, hasKey: true, consented: true, paused: true), .cancel, "paused means nothing leaves the iPad")
    }

    func testTheWorkLeftAfterARun() {
        XCTAssertEqual(SyncBackgroundSchedule.workLeft(filesLeft: 0, failed: false, rowsRefused: false, logsDone: true), .nothing)
        XCTAssertEqual(SyncBackgroundSchedule.workLeft(filesLeft: 4, failed: false, rowsRefused: false, logsDone: true).files, 4)
        XCTAssertTrue(SyncBackgroundSchedule.workLeft(filesLeft: 0, failed: false, rowsRefused: true, logsDone: true).rowsWaiting)
        XCTAssertTrue(SyncBackgroundSchedule.workLeft(filesLeft: 0, failed: true, rowsRefused: false, logsDone: true).rowsWaiting, "a stopped run may have left rows")
        XCTAssertTrue(SyncBackgroundSchedule.workLeft(filesLeft: 0, failed: false, rowsRefused: false, logsDone: false).logsWaiting, "held before the logs")
        XCTAssertTrue(SyncWorkLeft.nothing.isEmpty)
    }

    func testTheWorkLeftIsKeptAsJSON() throws {
        let work = SyncWorkLeft(files: 7, rowsWaiting: true, logsWaiting: false)
        let data = try JSONEncoder().encode(work)
        XCTAssertEqual(try JSONDecoder().decode(SyncWorkLeft.self, from: data), work)
    }

    /// One line per background launch, so the controller can see on the iPad whether iOS ran it.
    func testTheFlightRecorderLineOfABackgroundLaunch() {
        let line = SyncBackgroundSchedule.launchLine(task: .catchUp, startedAt: SyncTestFixtures.day, seconds: 42.4, filesBefore: 10, filesLeft: 4, outcome: "out of time")
        XCTAssertEqual(line, "background launch task=catchup started=2026-10-14T00:00:00Z seconds=42 files sent=6 left=4 outcome=out of time")
        let refresh = SyncBackgroundSchedule.launchLine(task: .refresh, startedAt: SyncTestFixtures.day, seconds: 0, filesBefore: 0, filesLeft: 0, outcome: "catch up asked")
        XCTAssertTrue(refresh.hasPrefix("background launch task=refresh started=2026-10-14T00:00:00Z"), refresh)
        XCTAssertFalse(line.contains("\u{2014}"))
    }
}

/// Task 90: the logs step is not starved by the order. The closed log files go right after the
/// Devices row, before every room (they are small), so a short run still delivers them; the piece
/// of the live file goes at the end, as before.
final class SyncRunOrderTests: XCTestCase {
    func testTheStepsOfARun() {
        XCTAssertEqual(SyncRunOrder.steps, [.deviceRow, .consentRecord, .ontologyTerms, .closedLogs, .projectsAndRooms, .liveLog])
        let steps = SyncRunOrder.steps
        XCTAssertLessThan(steps.firstIndex(of: .closedLogs)!, steps.firstIndex(of: .projectsAndRooms)!, "the logs before the bulk pictures")
    }

    /// Task b99: the record of the person's yes goes right after the Devices row, so even a short run
    /// delivers it.
    func testTheRecordOfTheYesGoesRightAfterTheDevicesRow() {
        let steps = SyncRunOrder.steps
        XCTAssertEqual(steps.firstIndex(of: .consentRecord), steps.firstIndex(of: .deviceRow)! + 1)
    }

    private func logFile(_ name: String, bytes: Int64, live: Bool) -> SyncLogFile {
        SyncLogFile(name: name, url: URL(fileURLWithPath: "/logs/" + name), bytes: bytes, startedAt: SyncTestFixtures.day, isLive: live)
    }

    func testTheClosedPartHoldsOnlyTheClosedFilesAndTheLivePartOnlyTheLiveOne() {
        let files = [logFile("flight-A.log", bytes: 5000, live: false), logFile("flight-B.log", bytes: 70_000, live: true), logFile("selftest-1.log", bytes: 300, live: false)]
        let closed = SyncLogs.plan(files, record: LogSendRecord(), deviceID: "D", endOfSession: false, part: .closed)
        XCTAssertEqual(closed.map(\.file.name), ["flight-A.log", "selftest-1.log"])
        let live = SyncLogs.plan(files, record: LogSendRecord(), deviceID: "D", endOfSession: false, part: .live)
        XCTAssertEqual(live.map(\.file.name), ["flight-B.log"])
        let all = SyncLogs.plan(files, record: LogSendRecord(), deviceID: "D", endOfSession: false)
        XCTAssertEqual(all.map(\.file.name), ["flight-A.log", "flight-B.log", "selftest-1.log"], "the old call is unchanged")
    }
}

/// Task 90: big files (over 4 MB: world maps, models, long logs) may go on a background upload
/// session when the app leaves the front with them queued. A WebDAV PUT needs no token. The book
/// keeps what was handed off; the results update the send record on the next plan; a failed
/// upload simply goes again on the ordinary path.
final class SyncHandoffTests: XCTestCase {
    private func file(_ path: String, bytes: Int64, kind: SyncFileKind = .model) -> SyncFile {
        SyncFile(kind: kind, localURL: URL(fileURLWithPath: "/room/" + path), relativePath: path, sha256: "hash-" + path, bytes: bytes, labKeyPath: "devices/D/rooms/R/" + path, picture: nil)
    }

    func testOnlyFilesOverFourMegabytesAreHandedOff() {
        let small = file("room.json", bytes: 2000, kind: .roomFile)
        let edge = file("edge.usdz", bytes: SyncHandoff.minimumBytes)
        let big = file("room.usdz", bytes: SyncHandoff.minimumBytes + 1)
        let map = file("world-map.data", bytes: 80_000_000, kind: .worldMap)
        XCTAssertEqual(SyncHandoff.minimumBytes, 4 * 1024 * 1024)
        let picked = SyncHandoff.files(toHandOff: [small, edge, big, map], book: SyncHandoffBook(), inFlight: nil, hold: nil)
        XCTAssertEqual(picked.map(\.relativePath), ["room.usdz", "world-map.data"])
    }

    func testFilesThatDependOnPictureApprovalStayOnTheAppManagedPath() {
        let bytes = SyncHandoff.minimumBytes + 1
        let photo = file("photos/001.heic", bytes: bytes, kind: .photo)
        let sidecar = file("dataset-frames/frame-0001.json", bytes: bytes, kind: .scanPictureSidecar)
        var annotations = file("annotations.json", bytes: bytes, kind: .roomFile)
        annotations.pictureApproval = .init(directory: URL(fileURLWithPath: "/room"), hashes: [photo.sha256])
        let model = file("room.usdz", bytes: bytes)
        let picked = SyncHandoff.files(
            toHandOff: [photo, sidecar, annotations, model], book: SyncHandoffBook(), inFlight: nil, hold: nil
        )
        XCTAssertEqual(picked, [model])
    }

    func testTheFileInFlightAndTheFilesHandedOffBeforeStay() {
        let big = file("room.usdz", bytes: 9_000_000)
        let map = file("world-map.data", bytes: 80_000_000, kind: .worldMap)
        var book = SyncHandoffBook()
        book.handedOff(map, at: SyncTestFixtures.day)
        XCTAssertEqual(SyncHandoff.files(toHandOff: [big, map], book: book, inFlight: nil, hold: nil).map(\.relativePath), ["room.usdz"])
        XCTAssertEqual(SyncHandoff.files(toHandOff: [big, map], book: SyncHandoffBook(), inFlight: big.labKeyPath, hold: nil).map(\.relativePath), ["world-map.data"])
    }

    func testPausedOrNoKeyHandsNothingOffAndAWaitForWiFiStillDoes() {
        let big = file("room.usdz", bytes: 9_000_000)
        XCTAssertTrue(SyncHandoff.files(toHandOff: [big], book: SyncHandoffBook(), inFlight: nil, hold: .paused).isEmpty)
        XCTAssertTrue(SyncHandoff.files(toHandOff: [big], book: SyncHandoffBook(), inFlight: nil, hold: .notSetUp).isEmpty)
        for hold in [SyncHold.wiFiOnly, .noConnection, .lowBattery, .lowDataMode] {
            XCTAssertEqual(SyncHandoff.files(toHandOff: [big], book: SyncHandoffBook(), inFlight: nil, hold: hold).count, 1, "the system waits for the link itself: \(hold)")
        }
    }

    func testTheAnswersOfABackgroundUploadAreThePutRules() {
        let big = file("room.usdz", bytes: 9_000_000)
        for (status, answer) in [(201, LabKeyAnswer.created), (204, .created), (412, .alreadyThere)] {
            var book = SyncHandoffBook()
            book.handedOff(big, at: SyncTestFixtures.day)
            XCTAssertEqual(book.finish(labKeyPath: big.labKeyPath, status: status, at: SyncTestFixtures.laterDay), answer, "\(status)")
            XCTAssertTrue(book.pending.isEmpty)
            XCTAssertEqual(book.finished[big.labKeyPath]?.answer, answer)
        }
    }

    func testAFailedUploadGoesAgainOnTheOrdinaryPath() {
        let big = file("room.usdz", bytes: 9_000_000)
        for status: Int? in [nil, 403, 405, 409, 500, 401] {
            var book = SyncHandoffBook()
            book.handedOff(big, at: SyncTestFixtures.day)
            XCTAssertNil(book.finish(labKeyPath: big.labKeyPath, status: status, at: SyncTestFixtures.laterDay), "\(String(describing: status))")
            XCTAssertTrue(book.pending.isEmpty, "no longer waited for")
            XCTAssertTrue(book.finished.isEmpty, "not in the record: it goes again (a 403 may be a name the lab holds; the ordinary path asks)")
        }
    }

    func testAnUploadTheSystemNoLongerHoldsGoesAgain() {
        let big = file("room.usdz", bytes: 9_000_000)
        let map = file("world-map.data", bytes: 80_000_000, kind: .worldMap)
        var book = SyncHandoffBook()
        book.handedOff(big, at: SyncTestFixtures.day)
        book.handedOff(map, at: SyncTestFixtures.day)
        let dropped = book.reconcile(running: [map.labKeyPath])
        XCTAssertEqual(dropped, [big.labKeyPath], "the app was closed from the switcher, or the iPad restarted")
        XCTAssertEqual(Set(book.pending.keys), [map.labKeyPath])
    }

    func testAFinishedUploadGoesIntoTheRecordOnceAndThePendingOnesWait() {
        let big = file("room.usdz", bytes: 9_000_000)
        let map = file("world-map.data", bytes: 80_000_000, kind: .worldMap)
        let json = file("room.json", bytes: 100, kind: .roomFile)
        var book = SyncHandoffBook()
        book.handedOff(big, at: SyncTestFixtures.day)
        book.handedOff(map, at: SyncTestFixtures.day)
        book.finish(labKeyPath: big.labKeyPath, status: 201, at: SyncTestFixtures.laterDay)
        var record = SendRecord()
        let applied = book.apply(to: &record, manifest: [json, big, map])
        XCTAssertEqual(applied, [big.labKeyPath])
        XCTAssertTrue(record.isSent(big))
        XCTAssertEqual(record.entries.first?.sentAt, SyncTestFixtures.laterDay)
        XCTAssertFalse(record.isSent(map))
        XCTAssertEqual(book.withoutPending([json, big, map]).map(\.relativePath), ["room.json", "room.usdz"], "the one still uploading is not sent twice")
        book.forgetFinished(applied)
        XCTAssertTrue(book.finished.isEmpty)
    }

    func testTheBookIsKeptOnDisk() throws {
        let directory = try SyncTestFixtures.temporaryDirectory("handoff")
        XCTAssertEqual(SyncHandoffBook.load(fromDirectory: directory), SyncHandoffBook(), "no book is an empty one")
        var book = SyncHandoffBook()
        book.handedOff(file("room.usdz", bytes: 9_000_000), at: SyncTestFixtures.day)
        try book.save(toDirectory: directory)
        XCTAssertEqual(SyncHandoffBook.load(fromDirectory: directory), book)
    }

    /// Task 138 (store audit, lab upload and pass 18): a project deleted on the iPad cancels the uploads the system still
    /// holds for it, and only those: another project's, and the device's own files, go on.
    func testADeletedProjectCancelsOnlyItsOwnBackgroundUploads() {
        let deleted = UUID()
        let other = UUID()
        let paths = [
            SyncManifest.roomFolder(deviceID: "D", projectID: deleted, roomID: UUID()) + "/room.usdz",
            SyncManifest.projectFolder(deviceID: "D", projectID: deleted) + "/project.json",
            SyncManifest.roomFolder(deviceID: "D", projectID: other, roomID: UUID()) + "/room.usdz",
            "devices/D/logs/flight-1.log",
        ]
        XCTAssertEqual(paths.filter { SyncHandoff.belongs($0, toProject: deleted) }, Array(paths.prefix(2)))
        XCTAssertEqual(paths.filter { SyncHandoff.belongs($0, toProject: other) }, [paths[2]])
        XCTAssertFalse(SyncHandoff.belongs(paths[3], toProject: deleted))
        // A project id that only starts the same never matches.
        let prefix = SyncManifest.projectFolder(deviceID: "D", projectID: deleted) + "0/room.usdz"
        XCTAssertFalse(SyncHandoff.belongs(prefix, toProject: deleted))
        XCTAssertFalse(SyncHandoff.belongs(nil, toProject: deleted), "a task with no description is left alone")
    }

    /// Fix round 1 of task 138 (review M1): an upload cancelled with its deleted project ends as cancelled, not as a
    /// failure that goes again, so the recorder says so and the iPad isn't woken for it. Any other upload with no
    /// answer still goes again, and an answer is still an answer.
    func testAnUploadCancelledWithItsDeletedProjectNeitherFailsNorGoesAgain() {
        let deleted = UUID()
        let gone = SyncManifest.roomFolder(deviceID: "D", projectID: deleted, roomID: UUID()) + "/room.usdz"
        let kept = SyncManifest.roomFolder(deviceID: "D", projectID: UUID(), roomID: UUID()) + "/room.usdz"
        var book = SyncHandoffBook()
        book.pending[gone] = .init(sha256: "a", bytes: 9_000_000, handedAt: SyncTestFixtures.day)
        book.pending[kept] = .init(sha256: "b", bytes: 9_000_000, handedAt: SyncTestFixtures.day)

        XCTAssertEqual(book.end(labKeyPath: gone, status: nil, at: SyncTestFixtures.laterDay, cancelledProjects: [deleted]), .cancelledWithItsProject)
        XCTAssertNil(book.pending[gone])
        XCTAssertNil(book.finished[gone], "nothing to write into a record")
        XCTAssertEqual(book.end(labKeyPath: kept, status: nil, at: SyncTestFixtures.laterDay, cancelledProjects: [deleted]), .goesAgain)

        var answered = SyncHandoffBook()
        answered.pending[gone] = .init(sha256: "a", bytes: 9_000_000, handedAt: SyncTestFixtures.day)
        XCTAssertEqual(answered.end(labKeyPath: gone, status: 201, at: SyncTestFixtures.laterDay, cancelledProjects: [deleted]), .answered(.created))
        var empty = SyncHandoffBook()
        XCTAssertEqual(empty.end(labKeyPath: kept, status: nil, at: SyncTestFixtures.day, cancelledProjects: []), .goesAgain)
    }

    /// The request of a background upload: the PUT of the ordinary path, the key in its header,
    /// `If-None-Match: *`, and no token (a PUT needs none).
    func testTheBackgroundRequestIsTheOrdinaryPut() {
        let client = LabKeyClient(baseURL: ExampleLab.baseURL, folderPath: ExampleLab.folderPath, apiKey: "test-key-not-real", configuration: .ephemeral)
        let request = client.putRequest(to: "devices/D/a.usdz")
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url, client.webDAVURL(for: "devices/D/a.usdz"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "test-key-not-real")
        XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "*")
        XCTAssertNil(request.value(forHTTPHeaderField: LabKeyClient.csrfHeader))
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
    }
}

/// Task 90: the plan reads the handoff book: a finished upload is in the room's record, one still
/// uploading is left out of the run.
final class SyncPlanHandoffTests: XCTestCase {
    func testThePlanAppliesTheFinishedUploadsAndLeavesOutThePendingOnes() async throws {
        let store = ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("plan-handoff"))
        let project = try await store.createProject(ProjectDraft(name: "A", date: SyncTestFixtures.day))
        var room = try await store.createRoom(projectID: project.id, name: "A1")
        room.scanStatus = .complete
        try await store.saveRoom(room)
        try await store.saveArtifact(Data("usdz bytes".utf8), kind: .usdz, projectID: project.id, roomID: room.id)
        let first = try await SyncPlan.make(store: store, deviceID: "D")
        let model = try XCTUnwrap(first.projects[0].rooms[0].manifest.first { $0.kind == .model })
        let roomJSON = try XCTUnwrap(first.projects[0].rooms[0].manifest.first { $0.relativePath == "room.json" })

        var book = SyncHandoffBook()
        book.handedOff(model, at: SyncTestFixtures.day)
        let waiting = try await SyncPlan.make(store: store, deviceID: "D", handoff: book)
        XCTAssertFalse(waiting.unsentFiles.contains { $0.labKeyPath == model.labKeyPath }, "still uploading in the background")
        XCTAssertTrue(waiting.unsentFiles.contains { $0.labKeyPath == roomJSON.labKeyPath })
        XCTAssertTrue(waiting.handoffApplied.isEmpty)

        book.finish(labKeyPath: model.labKeyPath, status: 201, at: SyncTestFixtures.laterDay)
        let done = try await SyncPlan.make(store: store, deviceID: "D", handoff: book)
        XCTAssertEqual(done.handoffApplied, [model.labKeyPath])
        XCTAssertTrue(done.projects[0].rooms[0].record.isSent(model))
        XCTAssertFalse(done.unsentFiles.contains { $0.labKeyPath == model.labKeyPath })
        let reread = try await SyncPlan.make(store: store, deviceID: "D")
        XCTAssertTrue(reread.projects[0].rooms[0].record.isSent(model), "the record was written")
    }
}

/// Task 90: the app's Info.plist lists the two task names and the background modes they need.
final class SyncBackgroundInfoPlistTests: XCTestCase {
    func testInfoPlistPermitsBothTasksAndTheModes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Config/Info.plist"))
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        // And the camera-only test's room finding, which keeps going outside the app (`ContinuedWorkLedger`).
        XCTAssertEqual(plist["BGTaskSchedulerPermittedIdentifiers"] as? [String],
                       SyncBackgroundSchedule.permittedIdentifiers + [ContinuedWorkLedger.permittedIdentifier])
        let modes = try XCTUnwrap(plist["UIBackgroundModes"] as? [String])
        XCTAssertTrue(modes.contains("processing"))
        XCTAssertTrue(modes.contains("fetch"), "the refresh task")
    }
}
