import XCTest
@testable import IndoorAirMapperCore

/// Task b109: the iPad's location is taken once when a room scan starts and saved with the room. The owner approved
/// collecting it on 2026-11-18 ("I think location should be automatically recorded").
final class RoomLocationTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func fix(_ accuracy: Double, approximate: Bool = false, after seconds: TimeInterval = 1, latitude: Double = 43.0731, longitude: Double = -89.4012) -> RoomLocation {
        RoomLocation(latitude: latitude, longitude: longitude, horizontalAccuracyMeters: accuracy, isApproximate: approximate, takenAt: start.addingTimeInterval(seconds))
    }

    // MARK: The saved record

    func testAnOlderRoomWithoutALocationStillReads() throws {
        let older = """
        {"schemaVersion":1,"id":"22222222-2222-2222-2222-222222222222","projectID":"11111111-1111-1111-1111-111111111111",
         "name":"Room 214","doorState":"unknown","windowState":"unknown","hvacOperatingState":"unknown","scanStatus":"complete",
         "createdAt":"2026-10-14T00:00:00Z","updatedAt":"2026-10-14T01:00:00Z"}
        """
        let room = try JSONCoding.decoder().decode(RoomRecord.self, from: Data(older.utf8))
        XCTAssertEqual(room.name, "Room 214")
        XCTAssertNil(room.location)
    }

    func testARoomWithoutALocationWritesNoLocationKey() throws {
        let room = RoomRecord(projectID: UUID(), name: "R", createdAt: start, updatedAt: start)
        let json = try XCTUnwrap(String(data: try JSONCoding.encoder().encode(room), encoding: .utf8))
        XCTAssertFalse(json.contains("location"), json)
    }

    func testTheLocationIsSavedInRoomJSONAndReadBack() throws {
        var room = RoomRecord(projectID: UUID(), name: "R", createdAt: start, updatedAt: start)
        room.location = fix(12)
        let data = try JSONCoding.encoder().encode(room)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let location = try XCTUnwrap(object["location"] as? [String: Any])
        XCTAssertEqual(Set(location.keys), ["latitude", "longitude", "horizontalAccuracyMeters", "isApproximate", "takenAt"])
        XCTAssertEqual(location["latitude"] as? Double, 43.0731)
        XCTAssertEqual(location["longitude"] as? Double, -89.4012)
        XCTAssertEqual(location["horizontalAccuracyMeters"] as? Double, 12)
        XCTAssertEqual(location["isApproximate"] as? Bool, false)
        XCTAssertEqual(location["takenAt"] as? String, "2027-01-15T08:00:01Z")
        XCTAssertEqual(try JSONCoding.decoder().decode(RoomRecord.self, from: data), room)
    }

    func testAResetKeepsThePriorLocationUntilAReplacementScanCommits() throws {
        var room = RoomRecord(projectID: UUID(), name: "R", scanStatus: .complete, geometrySource: .roomPlan, scanCompletedAt: start, createdAt: start, updatedAt: start)
        room.location = fix(12)
        XCTAssertEqual(ScanRules.roomRecordForNewScan(room, at: start)?.location, fix(12))
    }

    func testTheDemoProjectHasNoLocation() {
        XCTAssertNil(DemoClassroom.make(now: start).room.location)
    }

    // MARK: One fix, not a stream

    func testAFixUnder100MetresEndsTheWait() {
        XCTAssertEqual(RoomLocationRule.goodEnoughMeters, 100)
        XCTAssertEqual(RoomLocationRule.longestWaitSeconds, 15)
        XCTAssertTrue(RoomLocationRule.isGoodEnough(fix(65)))
        XCTAssertFalse(RoomLocationRule.isGoodEnough(fix(100)))
        XCTAssertFalse(RoomLocationRule.isGoodEnough(fix(1_500)))
        XCTAssertTrue(RoomLocationRule.isGoodEnough(fix(3_000, approximate: true)), "an approximate fix gets no better, so the first one ends it")
    }

    func testTheWaitEndsAfter15SecondsWithTheBestFixSoFar() {
        XCTAssertFalse(RoomLocationRule.stops(best: nil, startedAt: start, now: start.addingTimeInterval(14.9)))
        XCTAssertTrue(RoomLocationRule.stops(best: nil, startedAt: start, now: start.addingTimeInterval(15)))
        XCTAssertFalse(RoomLocationRule.stops(best: fix(400), startedAt: start, now: start.addingTimeInterval(5)))
        XCTAssertTrue(RoomLocationRule.stops(best: fix(40), startedAt: start, now: start.addingTimeInterval(2)))
    }

    func testTheMoreExactFixIsKept() {
        XCTAssertEqual(RoomLocationRule.better(nil, fix(400)), fix(400))
        XCTAssertEqual(RoomLocationRule.better(fix(400), fix(60, after: 3)), fix(60, after: 3))
        XCTAssertEqual(RoomLocationRule.better(fix(60), fix(400, after: 3)), fix(60))
        XCTAssertEqual(RoomLocationRule.better(fix(60), fix(60, after: 3)), fix(60, after: 3), "the same accuracy: the newer one")
    }

    func testAFixThatCannotBeTrustedIsLeftOut() {
        XCTAssertTrue(RoomLocationRule.isUsable(fix(12), startedAt: start))
        XCTAssertFalse(RoomLocationRule.isUsable(fix(-1), startedAt: start), "iPadOS says a negative accuracy when the fix is not valid")
        XCTAssertFalse(RoomLocationRule.isUsable(fix(.nan), startedAt: start))
        XCTAssertFalse(RoomLocationRule.isUsable(fix(12, latitude: 91), startedAt: start))
        XCTAssertFalse(RoomLocationRule.isUsable(fix(12, longitude: -181), startedAt: start))
        XCTAssertFalse(RoomLocationRule.isUsable(fix(12, after: -60), startedAt: start), "an old fix the iPad kept from somewhere else")
        XCTAssertTrue(RoomLocationRule.isUsable(fix(12, after: -5), startedAt: start), "a fix of a moment before the scan started")
    }

    // MARK: Saved into the room

    private func storeWithRoom() async throws -> (InMemoryProjectStore, RoomRecord) {
        let store = InMemoryProjectStore(now: { Date(timeIntervalSince1970: 1_800_000_000) })
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        let room = try await store.createRoom(projectID: project.id, name: "Room 214")
        return (store, room)
    }

    func testTheFixIsSavedWithTheRoomAndTheRestOfTheRoomStays() async throws {
        let (store, room) = try await storeWithRoom()
        var named = room
        named.roomNumber = "214"
        try await store.saveRoom(named)
        let completedAt = start.addingTimeInterval(20)
        let geometry = try PersistenceFixtures.geometry()
        _ = try await ScanRules.completeScan(store: store, projectID: room.projectID, roomID: room.id,
                                             geometry: geometry, location: fix(12), at: completedAt)
        let loaded = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(loaded.location, fix(12))
        XCTAssertEqual(loaded.roomNumber, "214")
        XCTAssertEqual(loaded.scanStatus, .complete)
        XCTAssertEqual(loaded.geometrySource, geometry.source)
        XCTAssertEqual(loaded.scanCompletedAt, completedAt)
        XCTAssertEqual(loaded.updatedAt, completedAt)
    }

    func testTheFixOfAScanAgainReplacesTheOneBefore() async throws {
        let (store, room) = try await storeWithRoom()
        let geometry = try PersistenceFixtures.geometry()
        _ = try await ScanRules.completeScan(store: store, projectID: room.projectID, roomID: room.id,
                                             geometry: geometry, location: fix(12), at: start.addingTimeInterval(15))
        _ = try await ScanRules.completeScan(store: store, projectID: room.projectID, roomID: room.id,
                                             geometry: geometry, location: fix(3_000, approximate: true, after: 60), at: start.addingTimeInterval(75))
        let loaded = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(loaded.location, fix(3_000, approximate: true, after: 60), "the newest: approximate when the person chose that")
    }

    func testAReplacementWithoutAFixClearsThePriorLocation() async throws {
        let (store, room) = try await storeWithRoom()
        let geometry = try PersistenceFixtures.geometry()
        _ = try await ScanRules.completeScan(store: store, projectID: room.projectID, roomID: room.id,
                                             geometry: geometry, location: fix(12), at: start.addingTimeInterval(15))
        _ = try await ScanRules.completeScan(store: store, projectID: room.projectID, roomID: room.id,
                                             geometry: geometry, location: nil, at: start.addingTimeInterval(75))
        let loaded = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertNil(loaded.location)
        XCTAssertEqual(loaded.scanStatus, .complete)
    }

    // MARK: On the room screen

    /// Task 90 (the owner, 2026-11-24: "no need to show exact longitude and latitude", "genuinely no one cares about
    /// being within 52m"): the row shows the street and town Apple Maps gave, never the numbers or how exact they are.
    func testTheRoomScreenShowsThePlaceNameAsALabelAndValue() {
        XCTAssertEqual(RoomLocationText.label, "Location")
        var named = fix(52)
        named.placeName = "1234 Main St, Madison"
        XCTAssertEqual(RoomLocationText.value(named), "1234 Main St, Madison")
        var approximate = fix(3_000, approximate: true)
        approximate.placeName = "Madison"
        XCTAssertEqual(RoomLocationText.value(approximate), "Madison")
    }

    /// The owner: "if offline just show nothing for location". No name, no row.
    func testWithoutANameTheRoomScreenShowsNoLocationRow() {
        XCTAssertNil(RoomLocationText.value(fix(12)))
        XCTAssertNil(RoomLocationText.value(nil))
        var blank = fix(12)
        blank.placeName = "  "
        XCTAssertNil(RoomLocationText.value(blank))
    }

    func testTheLocationTextsAreCalmAndAMessageOfTheRoomScreen() {
        XCTAssertEqual(AppMessage.roomLocation.kind, .information)
        XCTAssertEqual(AppMessage.roomLocation.place, .roomScreen)
        XCTAssertEqual(AppMessage.roomLocation.texts, RoomLocationText.allTexts)
        for text in RoomLocationText.allTexts + [RoomLocationText.permissionText(appName: "PhotographAir")] {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            for word in ["tracking", "coordinate", "frame", "features", "gps", "please", "!"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in \(text)")
            }
        }
    }

    // MARK: The question iPadOS asks

    /// .../Packages/IndoorAirMapperCore/Tests/IndoorAirMapperCoreTests/ThisFile.swift, up to the repository.
    private var repository: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }

    private func file(_ path: String) throws -> String {
        try String(contentsOf: repository.appendingPathComponent(path), encoding: .utf8)
    }

    func testThePermissionTextIsOneSentenceOfWhatAndWhy() {
        XCTAssertEqual(RoomLocationText.permissionText(appName: "PhotographAir"),
                       "PhotographAir saves where each room is when you scan it, so the lab can link rooms to the building they're in.")
    }

    func testEveryBuildAsksWithThatTextAndOnlyWhileTheAppIsInUse() throws {
        let key = "INFOPLIST_KEY_NSLocationWhenInUseUsageDescription"
        let release = try file("Config/PhotographAir.xcconfig")
        XCTAssertTrue(release.contains("\(key) = \(RoomLocationText.permissionText(appName: "PhotographAir"))"), "the PhotographAir build")
        let developer = RoomLocationText.permissionText(appName: "Indoor Air Mapper")
        XCTAssertTrue(try file("project.yml").contains("\(key): \(developer)"), "project.yml")
        let project = try file("IndoorAirMapper.xcodeproj/project.pbxproj")
        XCTAssertEqual(project.components(separatedBy: "\(key) = \"\(developer)\";").count - 1, 2, "Debug and Release of the app target")
        for text in [release, try file("project.yml"), project, try file("Config/Info.plist")] {
            XCTAssertFalse(text.contains("NSLocationAlways"), "never Always")
        }
    }
}

/// Another writer can edit or remove the room while the scanning result is being committed.
final class RoomLocationSaveRaceTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var fix: RoomLocation {
        RoomLocation(latitude: 43.0731, longitude: -89.4012, horizontalAccuracyMeters: 12, isApproximate: false, takenAt: start)
    }

    private func store(scanned: Bool) async throws -> (FailingProjectStore, RoomRecord) {
        let store = FailingProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        var room = try await store.createRoom(projectID: project.id, name: "Room 214")
        room.roomNumber = "214"
        if scanned {
            room.scanStatus = .complete
            room.geometrySource = .roomPlan
            room.scanCompletedAt = start
        }
        try await store.saveRoom(room)
        return (store, room)
    }

    func testCompletingTheScanKeepsMetadataSavedByAnotherWriter() async throws {
        let (store, room) = try await store(scanned: false)
        let doneAt = start.addingTimeInterval(14)
        let geometry = try PersistenceFixtures.geometry()
        await store.setAnotherWriter { inner in
            _ = try await inner.updateRoom(projectID: room.projectID, roomID: room.id) {
                $0.roomNumber = "214A"
                $0.notes = "New notes"
            }
        }
        _ = try await ScanRules.completeScan(store: store, projectID: room.projectID, roomID: room.id,
                                             geometry: geometry, location: fix, at: doneAt)
        let saved = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(saved.scanStatus, .complete)
        XCTAssertEqual(saved.geometrySource, geometry.source)
        XCTAssertEqual(saved.scanCompletedAt, doneAt)
        XCTAssertEqual(saved.updatedAt, doneAt)
        XCTAssertEqual(saved.roomNumber, "214A")
        XCTAssertEqual(saved.notes, "New notes")
        XCTAssertEqual(saved.location, fix)
    }

    func testARoomRemovedMidSaveStaysRemoved() async throws {
        let (store, room) = try await store(scanned: false)
        await store.setAnotherWriter { inner in
            try await inner.deleteRoom(projectID: room.projectID, roomID: room.id)
        }
        let geometry = try PersistenceFixtures.geometry()
        do {
            _ = try await ScanRules.completeScan(store: store, projectID: room.projectID, roomID: room.id,
                                                 geometry: geometry, location: fix, at: start)
            XCTFail("Completing a removed room should fail")
        } catch let error as PersistenceError {
            guard case .roomNotFound = error else { return XCTFail("Unexpected error: \(error)") }
        }
        let rooms = try await store.roomSummaries(projectID: room.projectID)
        XCTAssertTrue(rooms.isEmpty, "the removed room didn't come back")
    }
}

/// Task b109, fix round 1 (review finding 2): launches nobody answers questions in never ask for the location: the UI
/// tests, the iPad drive and the device self test.
final class RoomLocationSwitchTests: XCTestCase {
    func testAnOrdinaryLaunchAsksAndListens() {
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["IndoorAirMapper"], isDebugBuild: true), .live)
    }

    func testTheIPadDriveAndTheDeviceSelfTestAreOff() {
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["app", IPadDriveScenario.launchArgument, "ar"], isDebugBuild: true), .off)
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["app", "-deviceSelfTest", "walk"], isDebugBuild: true), .off)
        XCTAssertTrue(RoomLocationSwitch.unattendedArguments.contains("-deviceSelfTest"), "DeviceSelfTest.launchArgument in the app")
    }

    func testUITestLaunchesAndTheOffSwitchAreOff() {
        for argument in ["-uiTestingInMemoryStore", "-uiTestingTemporaryDiskStore", "-roomLocationOff"] {
            XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["app", argument], isDebugBuild: true), .off, argument)
        }
    }

    /// Audit APP-5: a TestFlight build reads no launch argument, so it always takes the room's location from iPadOS.
    func testAReleaseBuildReadsNoLaunchArgument() {
        for argument in [RoomLocationSwitch.offArgument] + RoomLocationSwitch.unattendedArguments {
            XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["app", argument], isDebugBuild: false), .live, argument)
        }
    }

    func testASimulatedPlaceOnlyInBuildsThatAllowIt() {
        let arguments = ["app", "-uiTestingInMemoryStore", "-uiTestingRoomLocation", "43.0731,-89.4012"]
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: arguments, isDebugBuild: true), .simulated(latitude: 43.0731, longitude: -89.4012))
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: arguments, isDebugBuild: false), .live, "a release build has no simulated place")
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["app", "-uiTestingRoomLocation", "nowhere"], isDebugBuild: true), .live)
    }
}
