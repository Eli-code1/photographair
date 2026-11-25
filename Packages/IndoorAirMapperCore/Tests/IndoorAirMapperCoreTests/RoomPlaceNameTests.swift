import XCTest
@testable import IndoorAirMapperCore

/// Task 90 (the owner, 2026-11-24: "no need to show exact longitude and latitude", "Use Apple's lookup", "if offline
/// just show nothing for location"): the room screen shows the street and town Apple Maps gives for the room's saved
/// location, and nothing when there's no name. The exact location stays as it was in the room, the export and the lab.
final class RoomPlaceNameTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func fix(_ name: String? = nil, latitude: Double = 43.0731, longitude: Double = -89.4012, after seconds: TimeInterval = 1) -> RoomLocation {
        var location = RoomLocation(latitude: latitude, longitude: longitude, horizontalAccuracyMeters: 12, isApproximate: false, takenAt: start.addingTimeInterval(seconds))
        location.placeName = name
        return location
    }

    // MARK: Saved with the location

    func testALocationSavedBeforeTheNameStillReads() throws {
        let older = """
        {"latitude":43.0731,"longitude":-89.4012,"horizontalAccuracyMeters":12,"isApproximate":false,"takenAt":"2027-01-15T08:00:01Z"}
        """
        let location = try JSONCoding.decoder().decode(RoomLocation.self, from: Data(older.utf8))
        XCTAssertNil(location.placeName)
        XCTAssertEqual(location, fix())
    }

    func testTheNameIsSavedNextToTheExactLocationAndReadBack() throws {
        var room = RoomRecord(projectID: UUID(), name: "R", createdAt: start, updatedAt: start)
        room.location = fix("1234 Main St, Madison")
        let data = try JSONCoding.encoder().encode(room)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let location = try XCTUnwrap(object["location"] as? [String: Any])
        XCTAssertEqual(location["placeName"] as? String, "1234 Main St, Madison")
        XCTAssertEqual(location["latitude"] as? Double, 43.0731, "the exact place stays")
        XCTAssertEqual(location["longitude"] as? Double, -89.4012)
        XCTAssertEqual(location["horizontalAccuracyMeters"] as? Double, 12)
        XCTAssertEqual(try JSONCoding.decoder().decode(RoomRecord.self, from: data), room)
    }

    func testALocationWithoutANameWritesNoNameKey() throws {
        let json = try XCTUnwrap(String(data: try JSONCoding.encoder().encode(fix()), encoding: .utf8))
        XCTAssertFalse(json.contains("placeName"), json)
    }

    func testTheLabRowAndTheExportKeepTheExactLocation() throws {
        var room = SyncTestFixtures.room()
        room.location = fix("1234 Main St, Madison")
        let row = SyncRows.roomVersionRow(room: room, samplerCount: 0, ventCount: 0, deviceID: "D", sentAt: start)
        XCTAssertEqual(row["latitude"], .number(43.0731))
        XCTAssertEqual(row["longitude"], .number(-89.4012))
        XCTAssertEqual(row["locationAccuracyMeters"], .number(12))
        XCTAssertNil(row["placeName"], "no new column on the lab's list")
    }

    // MARK: Apple's answer to text

    func testTheStreetAndTownMakeTheName() {
        XCTAssertEqual(RoomPlaceName.text(from: PlaceNameParts(number: "1234", street: "Main St", town: "Madison")), "1234 Main St, Madison")
        XCTAssertEqual(RoomPlaceName.text(from: PlaceNameParts(street: "University Ave", town: "Madison")), "University Ave, Madison")
        XCTAssertEqual(RoomPlaceName.text(from: PlaceNameParts(number: " 1234 ", street: " Main St\n", town: " Madison ")), "1234 Main St, Madison", "trimmed")
    }

    func testAppleMapsShortAddressWhenThereAreNoParts() {
        XCTAssertEqual(RoomPlaceName.text(from: PlaceNameParts(town: "Madison", shortAddress: "1234 Main St, Madison")), "1234 Main St, Madison")
        XCTAssertEqual(RoomPlaceName.text(from: PlaceNameParts(shortAddress: "1234 Main St\nMadison")), "1234 Main St, Madison", "one line")
        XCTAssertEqual(RoomPlaceName.text(from: PlaceNameParts(number: "1", street: "Main St", town: "Madison", shortAddress: "elsewhere")), "1 Main St, Madison", "the parts first")
    }

    func testFallsBackToWhatThereIs() {
        XCTAssertEqual(RoomPlaceName.text(from: PlaceNameParts(number: "1234", street: "Main St")), "1234 Main St")
        XCTAssertEqual(RoomPlaceName.text(from: PlaceNameParts(town: "Madison")), "Madison")
        XCTAssertEqual(RoomPlaceName.text(from: PlaceNameParts(number: "1234", town: "Madison")), "Madison", "a number alone names no street")
    }

    func testNothingUsableIsNoName() {
        XCTAssertNil(RoomPlaceName.text(from: PlaceNameParts()))
        XCTAssertNil(RoomPlaceName.text(from: PlaceNameParts(number: "1234", street: "  ", town: "\n", shortAddress: "")))
    }

    /// Review of task 90, item 4: an approximate location can be kilometres off, so only its town is named.
    func testAnApproximateLocationIsNamedByItsTownOnly() {
        let full = PlaceNameParts(number: "1234", street: "Main St", town: "Madison", shortAddress: "1234 Main St, Madison")
        var approximate = fix()
        approximate.isApproximate = true
        XCTAssertEqual(RoomPlaceName.text(from: RoomPlaceName.parts(full, for: approximate)), "Madison")
        XCTAssertNil(RoomPlaceName.text(from: RoomPlaceName.parts(PlaceNameParts(shortAddress: "1234 Main St, Madison"), for: approximate)), "no town, no name")
        XCTAssertEqual(RoomPlaceName.text(from: RoomPlaceName.parts(full, for: fix())), "1234 Main St, Madison", "a precise one keeps its street")
    }

    // MARK: When the iPad asks Apple

    /// Review of task 90, item 7: the person turned location off for the app, so saved locations don't go either.
    func testOnlyALaunchThatMayUseTheLocationNowAsksApple() {
        XCTAssertTrue(RoomPlaceName.mayLookUp(mode: .live, permission: .allowed))
        for permission in [LocationPermission.denied, .restricted, .notDetermined] {
            XCTAssertFalse(RoomPlaceName.mayLookUp(mode: .live, permission: permission), "\(permission)")
        }
        XCTAssertFalse(RoomPlaceName.mayLookUp(mode: .off, permission: .allowed))
        XCTAssertTrue(RoomPlaceName.mayLookUp(mode: .fixed("Main St, Madison"), permission: .denied), "UI tests never reach Apple")
    }

    func testOnlyARoomWithALocationAndNoNameIsLookedUp() {
        XCTAssertFalse(RoomPlaceName.needsLookup(nil), "no location: nothing goes to Apple")
        XCTAssertTrue(RoomPlaceName.needsLookup(fix()))
        XCTAssertFalse(RoomPlaceName.needsLookup(fix("1234 Main St, Madison")), "once named, never again")
    }

    func testTheNameGoesOnlyOnTheLocationItWasLookedUpFor() {
        var room = RoomRecord(projectID: UUID(), name: "R", createdAt: start, updatedAt: start)
        room.location = fix()
        XCTAssertTrue(RoomPlaceName.apply("1234 Main St, Madison", lookedUpFor: fix(), to: &room))
        XCTAssertEqual(room.location, fix("1234 Main St, Madison"))
        XCTAssertEqual(room.updatedAt, start, "a name is no edit of the room")

        var scannedAgain = RoomRecord(projectID: UUID(), name: "R", createdAt: start, updatedAt: start)
        scannedAgain.location = fix(latitude: 40.7128, longitude: -74.0060, after: 90)
        XCTAssertFalse(RoomPlaceName.apply("1234 Main St, Madison", lookedUpFor: fix(), to: &scannedAgain), "a newer scan's place keeps its own")
        XCTAssertNil(scannedAgain.location?.placeName)

        var cleared = RoomRecord(projectID: UUID(), name: "R", createdAt: start, updatedAt: start)
        XCTAssertFalse(RoomPlaceName.apply("1234 Main St, Madison", lookedUpFor: fix(), to: &cleared))
        XCTAssertNil(cleared.location)

        var named = RoomRecord(projectID: UUID(), name: "R", createdAt: start, updatedAt: start)
        named.location = fix("Old Name")
        XCTAssertFalse(RoomPlaceName.apply("1234 Main St, Madison", lookedUpFor: fix(), to: &named))
        XCTAssertEqual(named.location?.placeName, "Old Name")
    }

    func testTheNameIsSavedWithoutUndoingAnEditMadeMeanwhile() async throws {
        let store = InMemoryProjectStore(now: { Date(timeIntervalSince1970: 1_800_000_000) })
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        var room = try await store.createRoom(projectID: project.id, name: "Room 214")
        room.location = fix()
        try await store.saveRoom(room)
        _ = try await store.updateRoom(projectID: project.id, roomID: room.id) { $0.notes = "New notes" }
        let saved = try await RoomPlaceName.save("1234 Main St, Madison", lookedUpFor: fix(), store: store, projectID: project.id, roomID: room.id)
        XCTAssertEqual(saved, fix("1234 Main St, Madison"))
        let loaded = try await store.loadRoom(projectID: project.id, roomID: room.id)
        XCTAssertEqual(loaded.location?.placeName, "1234 Main St, Madison")
        XCTAssertEqual(loaded.notes, "New notes")
    }

    // MARK: Once, never in a loop

    func testEachLocationIsAskedAboutOnceAtATime() {
        var attempts = PlaceNameAttempts()
        let room = UUID()
        XCTAssertTrue(attempts.mayStart(roomID: room, location: fix()))
        XCTAssertFalse(attempts.mayStart(roomID: room, location: fix()), "one lookup at a time")
        attempts.finished(roomID: room, location: fix(), outcome: .named)
        XCTAssertFalse(attempts.mayStart(roomID: room, location: fix()), "named")
        XCTAssertTrue(attempts.mayStart(roomID: UUID(), location: fix()), "another room")
        XCTAssertTrue(attempts.mayStart(roomID: room, location: fix(latitude: 40.7128, longitude: -74.0060, after: 90)), "a new scan's place")
    }

    func testAnAnswerWithoutANameIsNotAskedAgainThisLaunch() {
        var attempts = PlaceNameAttempts()
        let room = UUID()
        XCTAssertTrue(attempts.mayStart(roomID: room, location: fix()))
        attempts.finished(roomID: room, location: fix(), outcome: .noName)
        XCTAssertFalse(attempts.mayStart(roomID: room, location: fix()))
    }

    func testOfflineMayTryAgainTheNextTimeTheScreenOpens() {
        var attempts = PlaceNameAttempts()
        let room = UUID()
        XCTAssertTrue(attempts.mayStart(roomID: room, location: fix()))
        attempts.finished(roomID: room, location: fix(), outcome: .offline)
        XCTAssertTrue(attempts.mayStart(roomID: room, location: fix()), "nothing reached Apple, so the next open asks")
    }

    /// Review of task 90, item 2: "once" holds across launches. Only the room and the time of the fix are kept,
    /// never the place.
    func testAnsweredLookupsAreRememberedAcrossLaunchesWithoutThePlace() {
        var attempts = PlaceNameAttempts()
        let room = UUID()
        XCTAssertTrue(attempts.mayStart(roomID: room, location: fix()))
        attempts.finished(roomID: room, location: fix(), outcome: .noName)
        let kept = attempts.answeredKeys
        XCTAssertEqual(kept.count, 1)
        XCTAssertTrue(kept[0].contains(room.uuidString))
        XCTAssertFalse(kept.joined().contains("43.07"), "no latitude")
        XCTAssertFalse(kept.joined().contains("89.40"), "no longitude")

        var nextLaunch = PlaceNameAttempts(answeredKeys: kept)
        XCTAssertFalse(nextLaunch.mayStart(roomID: room, location: fix()), "no name from Apple: not asked again")
        XCTAssertTrue(nextLaunch.mayStart(roomID: room, location: fix(after: 90)), "a new scan's fix is a new question")
    }

    func testOfflineLeavesNothingToRemember() {
        var attempts = PlaceNameAttempts()
        let room = UUID()
        XCTAssertTrue(attempts.mayStart(roomID: room, location: fix()))
        attempts.finished(roomID: room, location: fix(), outcome: .offline)
        XCTAssertTrue(attempts.answeredKeys.isEmpty)
    }

    func testTheKeepsListStaysSmall() {
        var attempts = PlaceNameAttempts()
        for _ in 0..<(PlaceNameAttempts.mostKept + 20) {
            let room = UUID()
            _ = attempts.mayStart(roomID: room, location: fix())
            attempts.finished(roomID: room, location: fix(), outcome: .noName)
        }
        XCTAssertEqual(attempts.answeredKeys.count, PlaceNameAttempts.mostKept)
    }

    /// Item 2: only an iPad that couldn't reach Apple counts as offline; an answer from Apple's servers doesn't.
    func testOnlyRealOfflineErrorsCountAsOffline() {
        XCTAssertTrue(PlaceNameOffline.isOffline(NSError(domain: "kCLErrorDomain", code: 2)), "CLError.network")
        XCTAssertTrue(PlaceNameOffline.isOffline(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))
        XCTAssertTrue(PlaceNameOffline.isOffline(NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)))
        XCTAssertTrue(PlaceNameOffline.isOffline(NSError(domain: NSURLErrorDomain, code: NSURLErrorDataNotAllowed)))
        let wrapped = NSError(domain: "MKErrorDomain", code: 1, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)])
        XCTAssertTrue(PlaceNameOffline.isOffline(wrapped), "a server failure because the iPad is offline")
        XCTAssertFalse(PlaceNameOffline.isOffline(NSError(domain: "MKErrorDomain", code: 1)), "a server failure reached Apple")
        XCTAssertFalse(PlaceNameOffline.isOffline(NSError(domain: "MKErrorDomain", code: 3)), "throttled reached Apple")
        XCTAssertFalse(PlaceNameOffline.isOffline(NSError(domain: "kCLErrorDomain", code: 8)), "CLError.geocodeFoundNoResult")
        XCTAssertFalse(PlaceNameOffline.isOffline(NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse)))
    }

    // MARK: The name is the iPad's own bookkeeping (review of task 90, item 3)

    /// Two hours ago: the room's last change before sending was turned off an hour ago.
    private let lastChange = Date().addingTimeInterval(-7200)
    private let offSince = Date().addingTimeInterval(-3600)

    private func diskRoom(_ name: String) async throws -> (ProjectStore, Project, RoomRecord, URL) {
        let store = ProjectStore(rootDirectory: try SyncTestFixtures.temporaryDirectory("place-" + name))
        let project = try await store.createProject(ProjectDraft(name: "P", date: start))
        var room = try await store.createRoom(projectID: project.id, name: "Room 214")
        room.location = fix()
        try await store.saveRoom(room)
        let found = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let folder = try XCTUnwrap(found)
        let projectFound = await store.projectDirectoryURL(projectID: project.id)
        let projectFolder = try XCTUnwrap(projectFound)
        for item in FileManager.default.enumerator(at: projectFolder, includingPropertiesForKeys: nil)?.compactMap({ $0 as? URL }) ?? [] {
            try FileManager.default.setAttributes([.modificationDate: lastChange], ofItemAtPath: item.path)
        }
        return (store, project, room, folder.appendingPathComponent("room.json"))
    }

    /// Read from the file system each time (a URL can keep what it read before).
    private func modified(_ file: URL) throws -> Date? {
        try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
    }

    func testTheNameKeepsRoomJSONsDate() async throws {
        let (store, project, room, file) = try await diskRoom("date")
        let saved = try await RoomPlaceName.save("1234 Main St, Madison", lookedUpFor: fix(), store: store, projectID: project.id, roomID: room.id)
        XCTAssertEqual(saved?.placeName, "1234 Main St, Madison")
        let date = try XCTUnwrap(try modified(file))
        XCTAssertEqual(date.timeIntervalSince1970, lastChange.timeIntervalSince1970, accuracy: 1, "the file's date is the person's last change, not the name")
        let loaded = try await store.loadRoom(projectID: project.id, roomID: room.id)
        XCTAssertEqual(loaded.location?.placeName, "1234 Main St, Madison", "the name is in the file")
    }

    func testASentRoomWhoseOnlyChangeIsItsNameIsNotMarkedWhenSendingIsOnAgain() async throws {
        let (store, project, room, file) = try await diskRoom("sweep")
        let folder = file.deletingLastPathComponent()
        let off = SyncOffSwitch(isOff: true)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        _ = try await RoomPlaceName.save("1234 Main St, Madison", lookedUpFor: fix(), store: watched, projectID: project.id, roomID: room.id)
        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: folder), "the name written while off marks nothing")
        let result = try await SyncOffSweep.markRecordedWhileOff(store: store, since: offSince, now: Date())
        XCTAssertEqual(result.rooms, 0)
        XCTAssertFalse(SyncOffMarks.roomStays(roomDirectory: folder), "and turning sending on finds nothing recorded")
    }

    /// The same room with an ordinary write in the off time is found, so the check above can fail.
    func testTurningOnStillFindsARoomTheStoreWroteInTheOffTime() async throws {
        let (store, project, room, file) = try await diskRoom("written")
        _ = try await store.updateRoom(projectID: project.id, roomID: room.id) { $0.notes = "New notes" }
        let result = try await SyncOffSweep.markRecordedWhileOff(store: store, since: offSince, now: Date())
        XCTAssertEqual(result.rooms, 1)
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: file.deletingLastPathComponent()))
    }

    func testAnEditWhileOffStillMarks() async throws {
        let (store, project, room, file) = try await diskRoom("edit")
        let off = SyncOffSwitch(isOff: true)
        let watched = ForwardingProjectStore(store, offSwitch: off)
        _ = try await watched.updateRoom(projectID: project.id, roomID: room.id) { $0.notes = "New notes" }
        XCTAssertTrue(SyncOffMarks.roomStays(roomDirectory: file.deletingLastPathComponent()), "the person's own edit is still recorded")
    }

    // MARK: Which launches ask Apple

    func testAnOrdinaryLaunchAsksApple() {
        XCTAssertEqual(PlaceNameSwitch.mode(arguments: ["IndoorAirMapper"], isDebugBuild: true), .live)
    }

    func testUITestsTheDriveTheSelfTestAndTheOffSwitchNeverAskApple() {
        for argument in RoomLocationSwitch.unattendedArguments + [RoomLocationSwitch.offArgument] {
            XCTAssertEqual(PlaceNameSwitch.mode(arguments: ["app", argument], isDebugBuild: true), .off, argument)
        }
    }

    func testAFixedNameOnlyInBuildsThatAllowIt() {
        let arguments = ["app", "-uiTestingInMemoryStore", "-uiTestingPlaceName", "Main St, Madison"]
        XCTAssertEqual(PlaceNameSwitch.mode(arguments: arguments, isDebugBuild: true), .fixed("Main St, Madison"))
        XCTAssertEqual(PlaceNameSwitch.mode(arguments: arguments, isDebugBuild: false), .live, "a release build has no fixed name")
        // Review of task 100, item 6: a release build reads none of the location switches, so it names every room.
        for argument in [RoomLocationSwitch.offArgument] + RoomLocationSwitch.unattendedArguments {
            XCTAssertEqual(PlaceNameSwitch.mode(arguments: ["app", argument], isDebugBuild: false), .live, argument)
        }
    }
}
