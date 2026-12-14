import XCTest
import IndoorAirMapperCore
@testable import IndoorAirMapper

/// Audit TEST-5: the app's own state machines were reached only through screen harnesses that answer for the hardware,
/// or not at all. These run the real models in the simulator, on a store on disk, with no camera, no LiDAR and no
/// sensor: the paths that need none of them (a device that can't scan, a room that must be scanned as a new room, a
/// file that can't be read, a reading that ran past its limit while the app was closed, a photo with no camera
/// picture, a send held while the camera runs, the position check without a camera).
@MainActor
class AppModelTestCase: XCTestCase {
    var root: URL!

    override func setUp() {
        super.setUp()
        // Review of task 99: the lab stand-in's counts are kept for the whole process; each test starts from none.
        SyncUITestStub.reset()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("AppModelTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    func environment() -> AppEnvironment {
        AppEnvironment(projectStore: ProjectStore(rootDirectory: root), featureFlags: .defaults, isLiDARSupported: false)
    }

    func roomFolder(_ bundle: DemoProjectBundle, in environment: AppEnvironment) async throws -> URL {
        let directory = await environment.projectStore.roomDirectoryURL(projectID: bundle.project.id, roomID: bundle.room.id)
        return try XCTUnwrap(directory)
    }
}

@MainActor
final class ScanFlowModelTests: AppModelTestCase {
    private func flow(_ environment: AppEnvironment, projectID: UUID, roomID: UUID) -> ScanFlowModel {
        let session = environment.arSessionManager
        return ScanFlowModel(projectID: projectID, roomID: roomID, store: environment.projectStore, sessionManager: session,
                             sampler: DepthSampler(sessionManager: session), hvacPipeline: environment.hvacPipeline,
                             searchesForHVAC: false, savesWorldMap: false, makeCaptureService: { MockRoomCaptureService() })
    }

    func testADeviceThatCannotScanSaysSoAtOnce() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let model = ScanFlowModel(projectID: bundle.project.id, roomID: bundle.room.id, environment: environment)
        XCTAssertEqual(model.phase, .failed(message: "This iPad can't scan rooms."))
        XCTAssertNil(model.captureView)
        await model.prepare()
        XCTAssertEqual(model.phase, .failed(message: "This iPad can't scan rooms."), "preparing changes nothing")
    }

    func testARoomWithSamplersIsScannedAsANewRoomAndTwoTapsMakeOneRoom() async throws {
        let environment = environment()
        let store = environment.projectStore
        let bundle = try await DemoClassroom.install(into: store)
        let model = flow(environment, projectID: bundle.project.id, roomID: bundle.room.id)
        await model.prepare()
        XCTAssertEqual(model.phase, .rescanBlocked, "the demo room has samplers placed")

        let first = Task { await model.scanAsNewRoom() }
        let second = Task { await model.scanAsNewRoom() }
        await first.value
        await second.value
        XCTAssertEqual(model.phase, .guidance)
        XCTAssertNotEqual(model.roomID, bundle.room.id)
        let rooms = try await store.roomSummaries(projectID: bundle.project.id).map(\.room)
        XCTAssertEqual(rooms.count, 2, "audit SCAN-7: a second tap makes no second room")
        let made = try XCTUnwrap(rooms.first { $0.id == model.roomID })
        XCTAssertEqual(made.name, ScanRules.rescanRoomName(for: bundle.room.name, existingNames: [bundle.room.name]))
        let original = try await store.loadAnnotations(projectID: bundle.project.id, roomID: bundle.room.id)
        XCTAssertEqual(original.samplers.map(\.id), bundle.annotations.samplers.map(\.id), "the annotated room stays as it was")
    }

    func testAnEmptyRoomGoesStraightToTheGuidance() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let room = try await environment.projectStore.createRoom(projectID: bundle.project.id, name: "Room 2")
        let model = flow(environment, projectID: bundle.project.id, roomID: room.id)
        await model.prepare()
        XCTAssertEqual(model.phase, .guidance)
    }

    func testARoomWhoseFileCantBeReadStopsTheScanWithAMessage() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let folder = try await roomFolder(bundle, in: environment)
        try Data("{ not json".utf8).write(to: folder.appendingPathComponent("annotations.json"))
        let model = flow(environment, projectID: bundle.project.id, roomID: bundle.room.id)
        await model.prepare()
        guard case .failed(let message) = model.phase else { return XCTFail("\(model.phase)") }
        XCTAssertFalse(message.isEmpty)
        XCTAssertFalse(message.lowercased().contains("tracking"), message)
    }
}

@MainActor
final class RoomSensorModelTests: AppModelTestCase {
    func testAReadingThatRanPastItsLimitWhileTheAppWasClosedStopsWhenTheRoomOpens() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let folder = try await roomFolder(bundle, in: environment)
        let started = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 60 * 24 * 3600).rounded(.down))
        let session = CO2Session(roomID: bundle.room.id, sensorID: "Aranet4 1A2B3", purpose: .spotReading, startedAt: started,
                                 placement: .notPlaced(heightMeters: 1.1), notes: "", sensorIntervalSeconds: 60)
        try CO2SessionsFile.save([session], to: folder)
        XCTAssertTrue(try CO2SessionsFile.load(from: folder).first?.isRunning ?? false)

        let model = RoomSensorModel(projectID: bundle.project.id, roomID: bundle.room.id, store: environment.projectStore,
                                    scanner: AranetStubScanner(), listens: false, onChange: {})
        await model.load()
        XCTAssertNil(model.running, "the sensor's log ran out long ago, so the reading stopped by itself")
        let saved = try XCTUnwrap(try CO2SessionsFile.load(from: folder).first)
        XCTAssertFalse(saved.isRunning, "and the stop is saved on disk")
        let stoppedAt = try XCTUnwrap(saved.stoppedAt)
        XCTAssertEqual(stoppedAt.timeIntervalSince1970, CO2LogLimit.lastSafeDate(for: session).timeIntervalSince1970, accuracy: 1,
                       "it stops at the last safe date, not now")
    }

    func testADamagedReadingsFileIsSetAsideAndSaysSo() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let folder = try await roomFolder(bundle, in: environment)
        try Data("{ damaged".utf8).write(to: folder.appendingPathComponent(CO2SessionsFile.fileName))
        let model = RoomSensorModel(projectID: bundle.project.id, roomID: bundle.room.id, store: environment.projectStore,
                                    scanner: AranetStubScanner(), listens: false, onChange: {})
        await model.load()
        XCTAssertNotNil(model.sessionsLine, "the CO2 row says the readings couldn't be read")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0 != CO2SessionsFile.fileName && $0.hasPrefix("co2-sessions") }, "\(names)")
    }

    /// Review of task 111 (item 1): the room screen's model is made before a scan from the room screen, so a spot
    /// placed at the end of that scan is read when the scan is read again, not only when the model loads.
    func testASpotSavedAfterTheModelLoadedIsReadWithTheScan() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let folder = try await roomFolder(bundle, in: environment)
        let model = RoomSensorModel(projectID: bundle.project.id, roomID: bundle.room.id, store: environment.projectStore,
                                    scanner: AranetStubScanner(), listens: false, onChange: {})
        await model.load()
        XCTAssertNil(model.spotFromTheScan)

        let position = CodableVector3(x: 1, y: 0.75, z: -1)
        try CO2SensorSpotFromTheScan(position: position, placedAt: Date(), scanCapturedAt: bundle.geometry.capturedAt).save(to: folder)
        await model.reloadTheScan()
        XCTAssertEqual(model.spotFromTheScan?.position, position, "the spot of the scan on file waits for the next reading")
    }

    /// Review of task 111 (item 1): a newer scan replaces the one the spot was placed in, so the spot is never offered
    /// in the old scan's numbers.
    func testANewerScanClearsTheSpotOfTheOldOne() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let folder = try await roomFolder(bundle, in: environment)
        try CO2SensorSpotFromTheScan(position: CodableVector3(x: 1, y: 0.75, z: -1), placedAt: Date(), scanCapturedAt: bundle.geometry.capturedAt).save(to: folder)
        let model = RoomSensorModel(projectID: bundle.project.id, roomID: bundle.room.id, store: environment.projectStore,
                                    scanner: AranetStubScanner(), listens: false, onChange: {})
        await model.load()
        XCTAssertNotNil(model.spotFromTheScan, "the spot of the room's scan")

        var rescanned = bundle.geometry
        rescanned.capturedAt = bundle.geometry.capturedAt.addingTimeInterval(600)
        try await environment.projectStore.saveGeometry(rescanned, projectID: bundle.project.id, roomID: bundle.room.id)
        await model.reloadTheScan()
        XCTAssertNil(model.spotFromTheScan, "Scan Again replaced the scan the spot was placed in")
    }

    /// Task 117: a spot placed more than 24 hours ago isn't offered; its file stays, marked as not used because it was
    /// too old, and sync is told the room changed.
    func testASpotOlderThanADayIsNotOfferedAndItsFileSaysWhy() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let folder = try await roomFolder(bundle, in: environment)
        let position = CodableVector3(x: 1, y: 0.75, z: -1)
        let placedAt = Date().addingTimeInterval(-(24 * 3600 + 60))
        try CO2SensorSpotFromTheScan(position: position, placedAt: placedAt, scanCapturedAt: bundle.geometry.capturedAt).save(to: folder)
        var changes = 0
        let model = RoomSensorModel(projectID: bundle.project.id, roomID: bundle.room.id, store: environment.projectStore,
                                    scanner: AranetStubScanner(), listens: false, onChange: { changes += 1 })
        await model.load()
        XCTAssertNil(model.spotFromTheScan, "the sheet opens as if nothing was placed")
        let file = try XCTUnwrap(CO2SensorSpotFromTheScan.load(from: folder), "the file stays as a record")
        XCTAssertEqual(file.notUsedBecause, .tooOld)
        XCTAssertNotNil(file.notUsedAt)
        XCTAssertEqual(file.position, position)
        XCTAssertGreaterThanOrEqual(changes, 1, "sync is told")
        let afterLoad = changes
        await model.reloadTheScan()
        XCTAssertEqual(changes, afterLoad, "marked once, not again")
    }

    /// Task 117: a page left open past the 24 hours doesn't offer the spot it read earlier: the sheet asks again as it
    /// opens (`refreshSpotFromTheScan`).
    func testASpotThatTurnsOldWhileThePageIsOpenIsNotOffered() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let folder = try await roomFolder(bundle, in: environment)
        let placedAt = Date()
        try CO2SensorSpotFromTheScan(position: CodableVector3(x: 1, y: 0.75, z: -1), placedAt: placedAt, scanCapturedAt: bundle.geometry.capturedAt).save(to: folder)
        let model = RoomSensorModel(projectID: bundle.project.id, roomID: bundle.room.id, store: environment.projectStore,
                                    scanner: AranetStubScanner(), listens: false, onChange: {})
        await model.load()
        XCTAssertNotNil(model.spotFromTheScan, "just placed")
        model.refreshSpotFromTheScan(now: placedAt.addingTimeInterval(23 * 3600))
        XCTAssertNotNil(model.spotFromTheScan, "23 hours on, it still counts")
        model.refreshSpotFromTheScan(now: placedAt.addingTimeInterval(24 * 3600 + 60))
        XCTAssertNil(model.spotFromTheScan, "24 hours and a minute on, it doesn't")
        XCTAssertEqual(CO2SensorSpotFromTheScan.load(from: folder)?.notUsedBecause, .tooOld)
    }

    /// Review of task 111 (item 4): the spot file is written beside the store, so saving it tells sync the room changed.
    func testSavingTheSpotTellsSyncTheRoomChanged() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        var changes = 0
        let saved = await CO2ScanEndPlacing.saveSpot(CodableVector3(x: 1, y: 0.75, z: -1), store: environment.projectStore,
                                                     projectID: bundle.project.id, roomID: bundle.room.id,
                                                     roomChanged: { changes += 1 })
        XCTAssertTrue(saved)
        XCTAssertEqual(changes, 1)

        try await environment.projectStore.deleteGeometry(projectID: bundle.project.id, roomID: bundle.room.id)
        let notSaved = await CO2ScanEndPlacing.saveSpot(CodableVector3(x: 1, y: 0.75, z: -1), store: environment.projectStore,
                                                        projectID: bundle.project.id, roomID: bundle.room.id,
                                                        roomChanged: { changes += 1 })
        XCTAssertFalse(notSaved, "a room with no scan keeps no spot")
        XCTAssertEqual(changes, 1, "nothing saved, nothing to send")
    }

    /// Review of task 99: a seed argument given by mistake never overwrites a room's readings on the app's own store.
    /// Second review (M2): the store in use decides. This test's store sits outside the test stores, so even with the
    /// test store's argument it keeps its readings; a test store made as the app makes it takes them.
    func testMadeUpReadingsGoIntoARoomsFilesOnlyOnATestStore() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let file = try await roomFolder(bundle, in: environment).appendingPathComponent(CO2SessionsFile.fileName)
        let before = try? Data(contentsOf: file)
        for arguments in [[CO2SensorSpotSeeder.launchArgument],
                          [CO2SensorSpotSeeder.launchArgument, HVACCandidateDebugStore.temporaryStoreArgument],
                          [CO2SensorSpotSeeder.launchArgument, HVACCandidateDebugStore.namedStoreArgument, "../"]] {
            await CO2SensorSpotSeeder.seedIfRequested(arguments: arguments, store: environment.projectStore)
            XCTAssertEqual(try? Data(contentsOf: file), before, "not a test store: the room's readings are as they were \(arguments)")
        }

        let arguments = [CO2SensorSpotSeeder.launchArgument, HVACCandidateDebugStore.temporaryStoreArgument]
        let testStore = try XCTUnwrap(HVACCandidateDebugStore.temporaryStore(for: arguments))
        let testBundle = try await DemoClassroom.install(into: testStore)
        let maybeTestFolder = await testStore.roomDirectoryURL(projectID: testBundle.project.id, roomID: testBundle.room.id)
        let testFolder = try XCTUnwrap(maybeTestFolder)
        addTeardownBlock { try? FileManager.default.removeItem(at: testFolder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }
        await CO2SensorSpotSeeder.seedIfRequested(arguments: arguments, store: testStore)
        XCTAssertEqual(try CO2SessionsFile.load(from: testFolder).count, 6, "a test store gets the made-up readings")
    }

    func testOnlyATestStoreInUseTakesMadeUpReadings() throws {
        let temporary = FileManager.default.temporaryDirectory
        let testRoom = temporary.appendingPathComponent("UITestStore-relaunch/Projects/A/rooms/B", isDirectory: true)
        let debugRoom = temporary.appendingPathComponent("DebugStore-\(UUID().uuidString)/Projects/A/rooms/B", isDirectory: true)
        let ownRoom = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
            .appendingPathComponent("Projects/A/rooms/B", isDirectory: true)
        let named = [HVACCandidateDebugStore.namedStoreArgument, "relaunch"]
        let fresh = [HVACCandidateDebugStore.temporaryStoreArgument]
        XCTAssertTrue(HVACCandidateDebugStore.seedsMayWrite(arguments: named, directory: testRoom))
        XCTAssertTrue(HVACCandidateDebugStore.seedsMayWrite(arguments: fresh, directory: debugRoom))
        XCTAssertTrue(HVACCandidateDebugStore.seedsMayWrite(arguments: [], directory: nil), "a store without files")
        XCTAssertFalse(HVACCandidateDebugStore.seedsMayWrite(arguments: [], directory: testRoom), "no test store asked for")
        XCTAssertFalse(HVACCandidateDebugStore.seedsMayWrite(arguments: named, directory: ownRoom), "the app's own store")
        XCTAssertFalse(HVACCandidateDebugStore.seedsMayWrite(arguments: [HVACCandidateDebugStore.importArgument, "/a/folder"], directory: debugRoom))
        // A name with nothing usable makes no test store, so the app stays on its own store, which never takes a seed.
        XCTAssertNil(HVACCandidateDebugStore.temporaryStore(for: [HVACCandidateDebugStore.namedStoreArgument, "../"]))
        XCTAssertNil(HVACCandidateDebugStore.temporaryStore(for: [HVACCandidateDebugStore.namedStoreArgument]))
        XCTAssertFalse(HVACCandidateDebugStore.seedsMayWrite(arguments: [HVACCandidateDebugStore.namedStoreArgument, "../"], directory: ownRoom))
    }
}

@MainActor
final class AnnotateModelTests: AppModelTestCase {
    func testAPhotoWithNoCameraPictureSaysSoAndSavesNothing() async throws {
        let environment = environment()
        let bundle = try await DemoClassroom.install(into: environment.projectStore)
        let model = AnnotateModel(projectID: bundle.project.id, roomID: bundle.room.id, environment: environment)
        model.capturePhoto()
        XCTAssertEqual(model.alert, .noPhoto(PhotoEncoder.noFrameMessage))
        XCTAssertEqual(model.alert?.title, "No Picture Taken")
        let annotations = try await environment.projectStore.loadAnnotations(projectID: bundle.project.id, roomID: bundle.room.id)
        XCTAssertEqual(annotations.photos.count, bundle.annotations.photos.count)
    }
}

@MainActor
final class SyncEngineTests: AppModelTestCase {
    func testWithoutAKeyNothingIsSetUpAndNothingRuns() async throws {
        let environment = environment()
        _ = try await DemoClassroom.install(into: environment.projectStore)
        let engine = SyncEngine.make(arguments: [], store: environment.projectStore, keepsSettings: false)
        engine.start()
        engine.run(reason: "a test")
        XCTAssertEqual(engine.status, .notSetUp, "a test store never reaches the lab, also in a build with the key")
    }

    /// The camera pause: while a camera screen has the iPad, not one request goes; once it closes, the room goes.
    /// The lab is the stand-in of the screen tests, which answers everything and counts what it was sent.
    func testASendWaitsWhileTheCameraRunsAndGoesOnceItCloses() async throws {
        let environment = environment()
        _ = try await DemoClassroom.install(into: environment.projectStore)
        let engine = SyncEngine.make(arguments: ["-uiTestingLabKeyKey", "not-a-real-key"], store: environment.projectStore, keepsSettings: false)
        var cameraOn = true
        engine.cameraRuns = { cameraOn }
        engine.start()
        engine.run(reason: "a test")
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(SyncUITestStub.requestsSummary, "requests=0", "nothing went while the camera ran")
        if case .sending = engine.status { XCTFail("\(engine.status)") }

        cameraOn = false
        engine.run(reason: "the camera closed")
        for _ in 0..<200 where engine.status != .everythingSent { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(engine.status, .everythingSent)
        XCTAssertNotEqual(SyncUITestStub.requestsSummary, "requests=0")
        XCTAssertTrue(SyncUITestStub.summary.hasPrefix("rooms=1 projects=1"), SyncUITestStub.summary)
    }

    /// Second review of task 99 (F1): everything was sent, then the link went and a room changed. The new work isn't
    /// counted yet, so the status never says "Everything sent"; it says what it waits for.
    func testARoomChangedWithNoConnectionIsNeverEverythingSent() async throws {
        let environment = environment()
        _ = try await DemoClassroom.install(into: environment.projectStore)
        let engine = SyncEngine.make(arguments: ["-uiTestingLabKeyKey", "not-a-real-key"], store: environment.projectStore, keepsSettings: false)
        engine.start()
        engine.run(reason: "a test")
        for _ in 0..<200 where engine.status != .everythingSent { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(engine.status, .everythingSent)

        engine.conditions.forcesNoConnection = true
        engine.roomChanged()
        XCTAssertNotEqual(engine.status, .everythingSent)
        XCTAssertEqual(engine.status, .heldUncounted(.noConnection))
        XCTAssertEqual(SyncText.statusLine(engine.status), "Waiting for a connection")
    }

    /// Task 150: LabKey rejects or revokes the key (401) in the run iOS gives the app in the background. The status says
    /// only that the LabKey connection is away for now, nothing is marked sent, what waits is kept, and rooms still open
    /// and save. Once LabKey takes the key again, the next run sends everything that waited.
    func testARevokedKeyInTheBackgroundSaysTheConnectionIsAwayAndEverythingGoesOnceItIsBack() async throws {
        let environment = environment()
        let demo = try await DemoClassroom.install(into: environment.projectStore)
        let engine = SyncEngine.make(arguments: ["-uiTestingLabKeyKey", "not-a-real-key"], store: environment.projectStore, keepsSettings: false)
        SyncUITestStub.answer("401")
        engine.start()
        try await waitForTheLink(engine)
        _ = await engine.runInSystemTask()
        XCTAssertEqual(engine.status, .labKeyUnavailable, SyncText.statusLine(engine.status))
        XCTAssertEqual(SyncText.statusLine(engine.status), "LabKey connection is temporarily unavailable.")
        XCTAssertNotEqual(SyncUITestStub.requestsSummary, "requests=0", "the run asked LabKey")
        XCTAssertEqual(SyncUITestStub.summary, "rooms=0 projects=0 roomRows=0", "nothing went")
        XCTAssertFalse(engine.workLeft.isEmpty, "what waits is kept: \(engine.workLeft)")

        // The rest of the app goes on: the room opens, a new room saves.
        _ = try await environment.projectStore.loadRoom(projectID: demo.project.id, roomID: demo.room.id)
        _ = try await environment.projectStore.createRoom(projectID: demo.project.id, name: "Room while LabKey is away")

        SyncUITestStub.answer(nil)
        engine.run(reason: "LabKey takes the key again")
        for _ in 0..<200 where engine.status != .everythingSent { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(engine.status, .everythingSent, SyncText.statusLine(engine.status))
        XCTAssertTrue(SyncUITestStub.summary.contains("projects=1"), SyncUITestStub.summary)
        XCTAssertFalse(SyncUITestStub.summary.hasPrefix("rooms=0"), SyncUITestStub.summary)
        XCTAssertTrue(engine.workLeft.isEmpty, "\(engine.workLeft)")
    }

    /// Task 150: a key that may no longer add: the token is handed out, and every row, file and look gets 403, so the
    /// client gives the refusal to the key. The status says the connection is away, in the app, and it comes back.
    func testAForbiddenKeyInTheAppSaysTheConnectionIsAwayAndComesBack() async throws {
        let environment = environment()
        _ = try await DemoClassroom.install(into: environment.projectStore)
        let engine = SyncEngine.make(arguments: ["-uiTestingLabKeyKey", "not-a-real-key"], store: environment.projectStore, keepsSettings: false)
        SyncUITestStub.answer("403")
        engine.start()
        engine.run(reason: "a test")
        for _ in 0..<200 where engine.status != .labKeyUnavailable { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(engine.status, .labKeyUnavailable, SyncText.statusLine(engine.status))
        XCTAssertEqual(SyncUITestStub.summary, "rooms=0 projects=0 roomRows=0", "nothing went")

        SyncUITestStub.answer(nil)
        engine.run(reason: "LabKey takes the key again")
        for _ in 0..<200 where engine.status != .everythingSent { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(engine.status, .everythingSent, SyncText.statusLine(engine.status))
        XCTAssertTrue(SyncUITestStub.summary.hasPrefix("rooms=1 projects=1"), SyncUITestStub.summary)
    }

    /// Task 150: an add-only key. Its rows and new files go; the project's file, which the lab already holds, gets 403 for
    /// its conditional PUT and its look, so it stays pending and is never marked sent. A run where something went never
    /// counts as the key refused (`SyncRunReport.keyRefused`). A later run that only tries that file and takes nothing
    /// still ends as the key not accepted (task b101's final 403), but the lab has taken a file from this iPad before,
    /// so its line stays the lab's refusal, not the connection's (`keyRefused(stoppedBy:labTookBefore:)`).
    func testAnAddOnlyKeyKeepsTheFileItCannotConfirmPending() async throws {
        let environment = environment()
        _ = try await DemoClassroom.install(into: environment.projectStore)
        let engine = SyncEngine.make(arguments: ["-uiTestingLabKeyKey", "not-a-real-key"], store: environment.projectStore, keepsSettings: false)
        SyncUITestStub.answer("submitter")
        engine.start()
        try await waitForTheLink(engine)
        _ = await engine.runInSystemTask()
        XCTAssertTrue(SyncUITestStub.requestsSummary.contains("PROPFIND="), SyncUITestStub.requestsSummary)
        XCTAssertTrue(SyncUITestStub.summary.hasPrefix("rooms=1 projects=0"), SyncUITestStub.summary)
        XCTAssertGreaterThan(engine.workLeft.files, 0, "the project's file still waits: \(engine.workLeft)")
        XCTAssertNotEqual(engine.status, .everythingSent, "the project's file still waits")
    }

    /// The path monitor reports the link a moment after the engine starts; a run before that is held, as on a device.
    private func waitForTheLink(_ engine: SyncEngine) async throws {
        for _ in 0..<100 where !engine.conditions.current(hasKey: true, consented: true, paused: false, cellularAllowed: true).onWiFi {
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}

@MainActor
final class ARSessionManagerTests: AppModelTestCase {
    func testWithoutACameraNothingMayBePlacedOrPictured() {
        let manager = ARSessionManager()
        let room = UUID()
        XCTAssertFalse(manager.isCameraLive)
        XCTAssertFalse(manager.isFrameVerified)
        XCTAssertFalse(manager.isFrameVerified(for: room))
        XCTAssertFalse(manager.isPlacementAllowed)
        XCTAssertNil(manager.verifiedCameraTransform(for: room), "a photo's pose is never stored without a checked position")
        XCTAssertNil(manager.frameMessage, "no room, nothing to say")
        XCTAssertFalse(manager.offersTryAgainForFrame)
        XCTAssertEqual(manager.trackingCondition, .noFrame)
    }

    func testAPassedPositionCheckWithoutACameraStillAllowsNoPlacing() {
        let manager = ARSessionManager()
        manager.frameVerificationBegan()
        XCTAssertTrue(manager.isConfirmingPosition)
        manager.frameVerificationAsks(for: nil)
        manager.frameVerificationEnded(outcome: .passed, result: nil)
        XCTAssertFalse(manager.isConfirmingPosition)
        XCTAssertFalse(manager.isPlacementAllowed, "a camera that isn't live never places, whatever the check said")
        XCTAssertEqual(manager.trueFloorShiftMeters, 0)
    }
}
