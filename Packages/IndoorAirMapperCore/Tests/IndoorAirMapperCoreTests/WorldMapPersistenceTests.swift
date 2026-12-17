import XCTest
@testable import IndoorAirMapperCore

/// Task 53, point 1: the session's world map is saved with the scan, so the app can find the
/// room again on a later visit.
final class WorldMapPersistenceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WorldMapPersistenceTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let root, FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    // MARK: - The gate by the mapping status

    func testAMappedOrExtendingMapIsSavedAsGood() {
        for status in [WorldMappingStatus.mapped, .extending] {
            let decision = WorldMapSaveRule.decision(for: status)
            XCTAssertTrue(decision.saves, status.rawValue)
            XCTAssertTrue(decision.isGoodForComingBack, status.rawValue)
        }
    }

    func testALimitedMapIsSavedAnywayAndSaysSo() {
        for status in [WorldMappingStatus.limited, .notAvailable] {
            let decision = WorldMapSaveRule.decision(for: status)
            XCTAssertTrue(decision.saves, "a scan is never left without its map: \(status.rawValue)")
            XCTAssertFalse(decision.isGoodForComingBack, status.rawValue)
        }
    }

    func testNoFrameReadsAsNotAvailable() {
        XCTAssertEqual(WorldMappingStatus.worst(of: []), .notAvailable)
        XCTAssertEqual(WorldMappingStatus.worst(of: [.mapped, .limited, .extending]), .limited)
        XCTAssertEqual(WorldMappingStatus.worst(of: [.mapped, .extending]), .extending)
    }

    func testTheFeatureIsOnByDefault() {
        XCTAssertTrue(FeatureFlags.defaults.worldMapPersistence)
    }

    func testAStoredOffFromBeforeTheFeatureDoesNotKeepItOff() throws {
        // The flag had no switch in Settings, so a stored false is the old default, not a choice.
        let snapshot = #"{"schemaVersion":1,"flags":{"automaticHVACDetection":false,"worldMapPersistence":false},"developerDiagnostics":false}"#
        let decoded = try XCTUnwrap(FeatureFlagSnapshot.decode(Data(snapshot.utf8)))
        XCTAssertTrue(decoded.flags.worldMapPersistence)
        XCTAssertFalse(decoded.flags.automaticHVACDetection, "the other stored flags are kept")
        let legacy = #"{"automaticHVACDetection":true,"qualitativeAirflow":true,"airflowStreamlines":true,"hvacTrainingDataCapture":false,"worldMapPersistence":false}"#
        XCTAssertEqual(FeatureFlagSnapshot.decodeLegacyFlags(Data(legacy.utf8))?.flags.worldMapPersistence, true)
    }

    // MARK: - The record next to the map

    func testTheRecordKeepsTheStatusTheSizeAndTheAnchors() throws {
        let room = UUID()
        let record = WorldMapRecord(
            roomID: room, savedAt: Date(timeIntervalSince1970: 1_790_000_000), mappingStatus: .limited,
            bytes: 4_812_345, anchorCount: 37, includesTheMarker: true, secondsToGetTheMap: 0.42
        )
        let data = try JSONCoding.encoder().encode(record)
        let decoded = try JSONCoding.decoder().decode(WorldMapRecord.self, from: data)
        XCTAssertEqual(decoded, record)
        XCTAssertEqual(decoded.schemaVersion, SchemaVersion.current)
        XCTAssertFalse(decoded.isGoodForComingBack)
        XCTAssertEqual(
            record.recordLine,
            "world map saved: status=limited bytes=4812345 anchors=37 marker=true secondsToGetTheMap=0.42 savedOn=endOfScan session=unknown"
        )
    }

    func testTheFileNames() {
        XCTAssertEqual(RoomArtifact.worldMap.fileName, "world-map.arworldmap")
        XCTAssertEqual(RoomArtifact.worldMapRecord.fileName, "world-map.json")
    }

    // MARK: - Reading a room with and without a map

    func testARoomWithoutAMapReadsAsBefore() async throws {
        let store = ProjectStore(rootDirectory: root)
        let project = try await store.createProject(ProjectDraft(name: "P", date: Date()))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let read = await WorldMapFiles.read(store: store, projectID: project.id, roomID: room.id)
        XCTAssertNil(read)
    }

    func testARoomWithAMapReadsItAndItsRecord() async throws {
        let store = ProjectStore(rootDirectory: root)
        let project = try await store.createProject(ProjectDraft(name: "P", date: Date()))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let record = WorldMapRecord(
            roomID: room.id, savedAt: Date(timeIntervalSince1970: 1_790_000_000), mappingStatus: .mapped,
            bytes: 3, anchorCount: 2, includesTheMarker: true, secondsToGetTheMap: 0.3
        )
        try await WorldMapFiles.save(mapData: Data([1, 2, 3]), record: record, store: store, projectID: project.id)
        let read = await WorldMapFiles.read(store: store, projectID: project.id, roomID: room.id)
        XCTAssertEqual(read?.record, record)
        XCTAssertEqual(read?.mapURL.lastPathComponent, "world-map.arworldmap")
        XCTAssertEqual(read.flatMap { try? Data(contentsOf: $0.mapURL) }, Data([1, 2, 3]))
    }

    func testAMapWithoutItsRecordStillCounts() async throws {
        let store = ProjectStore(rootDirectory: root)
        let project = try await store.createProject(ProjectDraft(name: "P", date: Date()))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        try await store.saveArtifact(Data([9]), kind: .worldMap, projectID: project.id, roomID: room.id)
        let read = await WorldMapFiles.read(store: store, projectID: project.id, roomID: room.id)
        XCTAssertNotNil(read)
        XCTAssertNil(read?.record)
    }

    func testARecordOfAnotherRoomIsNotTaken() async throws {
        let store = ProjectStore(rootDirectory: root)
        let project = try await store.createProject(ProjectDraft(name: "P", date: Date()))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let record = WorldMapRecord(
            roomID: UUID(), savedAt: Date(), mappingStatus: .mapped, bytes: 1, anchorCount: 1, includesTheMarker: true, secondsToGetTheMap: 0.1
        )
        try await store.saveArtifact(Data([9]), kind: .worldMap, projectID: project.id, roomID: room.id)
        try await store.saveArtifact(try JSONCoding.encoder().encode(record), kind: .worldMapRecord, projectID: project.id, roomID: room.id)
        let read = await WorldMapFiles.read(store: store, projectID: project.id, roomID: room.id)
        XCTAssertNil(read?.record)
    }

    // MARK: - The hint during the scan

    func testTheHintComesOnceAfterItsEarliestTimeWhileTheMapIsStillLimited() {
        var hint = WorldMapCaptureHint()
        hint.observe(status: .limited, elapsedSeconds: 5)
        XCTAssertFalse(hint.isShown(elapsedSeconds: 5), "not before its earliest time")
        hint.observe(status: .limited, elapsedSeconds: WorldMapCaptureHint.earliestSeconds)
        XCTAssertTrue(hint.isShown(elapsedSeconds: WorldMapCaptureHint.earliestSeconds))
        hint.observe(status: .mapped, elapsedSeconds: 14)
        XCTAssertFalse(hint.isShown(elapsedSeconds: 14), "it goes once the map is good")
        hint.observe(status: .limited, elapsedSeconds: 16)
        XCTAssertFalse(hint.isShown(elapsedSeconds: 16), "said once")
    }

    func testTheHintGoesAfterItsTime() {
        var hint = WorldMapCaptureHint()
        hint.observe(status: .limited, elapsedSeconds: 12)
        XCTAssertTrue(hint.isShown(elapsedSeconds: 26.9))
        hint.observe(status: .limited, elapsedSeconds: 27)
        XCTAssertFalse(hint.isShown(elapsedSeconds: 27))
    }

    func testAGoodMapNeverGetsTheHint() {
        var hint = WorldMapCaptureHint()
        for second in stride(from: 0.0, to: 40, by: 0.25) {
            hint.observe(status: .extending, elapsedSeconds: second)
            XCTAssertFalse(hint.isShown(elapsedSeconds: second))
        }
    }

    func testTheHintIsInformationAndNeverBlocksFinishing() {
        XCTAssertEqual(AppMessage.captureFindAgainLater.kind, .information)
        XCTAssertEqual(AppMessage.captureFindAgainLater.texts, ["Move a little more so the app can find this room again later."])
        XCTAssertEqual(
            ScanCaptureAdvice.captureHint(for: [], lookUpReminderIsShown: false, findAgainHintIsShown: true),
            WorldMapCaptureHint.text
        )
        // What the user must know about the capture comes first, then the reminder to look up.
        XCTAssertEqual(
            ScanCaptureAdvice.captureHint(for: [.floorMissing], lookUpReminderIsShown: true, findAgainHintIsShown: true),
            ScanCaptureAdvice.warning(for: [.floorMissing])
        )
        XCTAssertEqual(
            ScanCaptureAdvice.captureHint(for: [], lookUpReminderIsShown: true, findAgainHintIsShown: true),
            ScanLookUpReminder.text
        )
        XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: []))
    }
}

/// The new map was written but its record wasn't (a full disk for a moment): the record of the map before must not
/// stay beside the new map and describe it.
extension WorldMapPersistenceTests {
    func testARecordThatFailsToSaveLeavesNoOldRecordBesideTheNewMap() async throws {
        let store = FailingProjectStore(wrapping: ProjectStore(rootDirectory: root))
        let project = try await store.createProject(ProjectDraft(name: "P", date: Date()))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let old = WorldMapRecord(
            roomID: room.id, savedAt: Date(timeIntervalSince1970: 1_790_000_000), mappingStatus: .mapped,
            bytes: 3, anchorCount: 2, includesTheMarker: true, secondsToGetTheMap: 0.3
        )
        try await WorldMapFiles.save(mapData: Data([1, 2, 3]), record: old, store: store, projectID: project.id)
        await store.setArtifactThatFailsSave(.worldMapRecord)
        var new = old
        new.mappingStatus = .limited
        new.bytes = 5
        do {
            try await WorldMapFiles.save(mapData: Data([4, 5, 6, 7, 8]), record: new, store: store, projectID: project.id)
            XCTFail("the record's failure is still reported")
        } catch {}
        let read = await WorldMapFiles.read(store: store, projectID: project.id, roomID: room.id)
        XCTAssertEqual(read.flatMap { try? Data(contentsOf: $0.mapURL) }, Data([4, 5, 6, 7, 8]))
        XCTAssertNil(read?.record, "no record rather than the old map's")
    }
}
