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

    // MARK: When the iPad asks Apple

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

    // MARK: Which launches ask Apple

    func testAnOrdinaryLaunchAsksApple() {
        XCTAssertEqual(PlaceNameSwitch.mode(arguments: ["IndoorAirMapper"], allowsFixed: true), .live)
    }

    func testUITestsTheDriveTheSelfTestAndTheOffSwitchNeverAskApple() {
        for argument in RoomLocationSwitch.unattendedArguments + [RoomLocationSwitch.offArgument] {
            XCTAssertEqual(PlaceNameSwitch.mode(arguments: ["app", argument], allowsFixed: true), .off, argument)
        }
    }

    func testAFixedNameOnlyInBuildsThatAllowIt() {
        let arguments = ["app", "-uiTestingInMemoryStore", "-uiTestingPlaceName", "Main St, Madison"]
        XCTAssertEqual(PlaceNameSwitch.mode(arguments: arguments, allowsFixed: true), .fixed("Main St, Madison"))
        XCTAssertEqual(PlaceNameSwitch.mode(arguments: arguments, allowsFixed: false), .off, "a release build has no fixed name")
    }
}
