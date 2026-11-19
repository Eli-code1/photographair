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

    func testANewScanKeepsTheRoomsLocation() throws {
        var room = RoomRecord(projectID: UUID(), name: "R", scanStatus: .complete, geometrySource: .roomPlan, scanCompletedAt: start, createdAt: start, updatedAt: start)
        room.location = fix(12)
        XCTAssertEqual(ScanRules.roomRecordForNewScan(room, at: start)?.location, fix(12), "the fix of the new scan replaces it, not the reset")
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
        let saved = await RoomLocationSaving.save(fix(12), store: store, projectID: room.projectID, roomID: room.id)
        XCTAssertTrue(saved)
        let loaded = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(loaded.location, fix(12))
        XCTAssertEqual(loaded.roomNumber, "214")
        XCTAssertEqual(loaded.updatedAt, named.updatedAt, "the person didn't change the room")
    }

    func testTheFixOfAScanAgainReplacesTheOneBefore() async throws {
        let (store, room) = try await storeWithRoom()
        _ = await RoomLocationSaving.save(fix(12), store: store, projectID: room.projectID, roomID: room.id)
        _ = await RoomLocationSaving.save(fix(3_000, approximate: true, after: 60), store: store, projectID: room.projectID, roomID: room.id)
        let loaded = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(loaded.location, fix(3_000, approximate: true, after: 60), "the newest: approximate when the person chose that")
    }

    func testARoomThatIsGoneIsNotMadeAgain() async throws {
        let (store, room) = try await storeWithRoom()
        try await store.deleteRoom(projectID: room.projectID, roomID: room.id)
        let saved = await RoomLocationSaving.save(fix(12), store: store, projectID: room.projectID, roomID: room.id)
        XCTAssertFalse(saved)
        let rooms = try await store.roomSummaries(projectID: room.projectID)
        XCTAssertTrue(rooms.isEmpty)
    }

    // MARK: On the room screen

    func testTheRoomScreenShowsTheNumbersAsALabelAndValue() {
        XCTAssertEqual(RoomLocationText.label, "Location")
        XCTAssertEqual(RoomLocationText.value(fix(12.4)), "43.0731, -89.4012 (within 12 m)")
        XCTAssertEqual(RoomLocationText.value(fix(0.4)), "43.0731, -89.4012 (within 1 m)")
        XCTAssertEqual(RoomLocationText.value(fix(2_430)), "43.0731, -89.4012 (within 2.4 km)")
        XCTAssertEqual(RoomLocationText.value(fix(3_000, approximate: true)), "43.07, -89.40 (approximate)")
        XCTAssertEqual(RoomLocationText.value(fix(5, latitude: -33.86791, longitude: 151.20732)), "-33.8679, 151.2073 (within 5 m)")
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

/// Task b109, fix round 1 (review finding 1): saving the location must never undo another save of the room, nor bring
/// back a room that was removed. Another writer lands in the middle of the location's save.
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

    func testTheScansResetMidSaveIsKeptAndOnlyTheLocationChanges() async throws {
        let (store, room) = try await store(scanned: true)
        let resetAt = start.addingTimeInterval(5)
        await store.setAnotherWriter { inner in
            let current = try await inner.loadRoom(projectID: room.projectID, roomID: room.id)
            if let reset = ScanRules.roomRecordForNewScan(current, at: resetAt) { try await inner.saveRoom(reset) }
        }
        _ = await RoomLocationSaving.save(fix, store: store, projectID: room.projectID, roomID: room.id)
        let saved = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        var expected = try XCTUnwrap(ScanRules.roomRecordForNewScan(room, at: resetAt))
        expected.location = fix
        XCTAssertEqual(saved, expected, "not scanned, as the reset left it, with the location and nothing else changed")
    }

    func testTheScansCompletionMidSaveIsKeptAndOnlyTheLocationChanges() async throws {
        let (store, room) = try await store(scanned: false)
        let doneAt = start.addingTimeInterval(14)
        await store.setAnotherWriter { inner in
            var current = try await inner.loadRoom(projectID: room.projectID, roomID: room.id)
            current.scanStatus = .complete
            current.geometrySource = .roomPlan
            current.scanCompletedAt = doneAt
            current.updatedAt = doneAt
            try await inner.saveRoom(current)
        }
        _ = await RoomLocationSaving.save(fix, store: store, projectID: room.projectID, roomID: room.id)
        let saved = try await store.loadRoom(projectID: room.projectID, roomID: room.id)
        XCTAssertEqual(saved.scanStatus, .complete)
        XCTAssertEqual(saved.geometrySource, .roomPlan)
        XCTAssertEqual(saved.scanCompletedAt, doneAt)
        XCTAssertEqual(saved.updatedAt, doneAt)
        XCTAssertEqual(saved.roomNumber, "214")
        XCTAssertEqual(saved.location, fix)
    }

    func testARoomRemovedMidSaveStaysRemoved() async throws {
        let (store, room) = try await store(scanned: false)
        await store.setAnotherWriter { inner in
            try await inner.deleteRoom(projectID: room.projectID, roomID: room.id)
        }
        let saved = await RoomLocationSaving.save(fix, store: store, projectID: room.projectID, roomID: room.id)
        XCTAssertFalse(saved)
        let rooms = try await store.roomSummaries(projectID: room.projectID)
        XCTAssertTrue(rooms.isEmpty, "the removed room didn't come back")
    }
}

/// Task b109, fix round 1 (review finding 2): launches nobody answers questions in never ask for the location: the UI
/// tests, the iPad drive and the device self test.
final class RoomLocationSwitchTests: XCTestCase {
    func testAnOrdinaryLaunchAsksAndListens() {
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["IndoorAirMapper"], allowsSimulated: true), .live)
    }

    func testTheIPadDriveAndTheDeviceSelfTestAreOff() {
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["app", IPadDriveScenario.launchArgument, "ar"], allowsSimulated: true), .off)
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["app", "-deviceSelfTest", "walk"], allowsSimulated: true), .off)
        XCTAssertTrue(RoomLocationSwitch.unattendedArguments.contains("-deviceSelfTest"), "DeviceSelfTest.launchArgument in the app")
    }

    func testUITestLaunchesAndTheOffSwitchAreOff() {
        for argument in ["-uiTestingInMemoryStore", "-uiTestingTemporaryDiskStore", "-roomLocationOff"] {
            XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["app", argument], allowsSimulated: true), .off, argument)
        }
    }

    func testASimulatedPlaceOnlyInBuildsThatAllowIt() {
        let arguments = ["app", "-uiTestingInMemoryStore", "-uiTestingRoomLocation", "43.0731,-89.4012"]
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: arguments, allowsSimulated: true), .simulated(latitude: 43.0731, longitude: -89.4012))
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: arguments, allowsSimulated: false), .off, "a release build has no simulated place")
        XCTAssertEqual(RoomLocationSwitch.mode(arguments: ["app", "-uiTestingRoomLocation", "nowhere"], allowsSimulated: true), .live)
    }
}
