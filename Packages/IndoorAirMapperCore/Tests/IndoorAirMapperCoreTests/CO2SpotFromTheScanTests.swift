import XCTest
@testable import IndoorAirMapperCore

/// Task 111: the Room Scanned screen offers to place the CO2 sensor right then, in the scan's own session, and the spot
/// waits in `co2-sensor-spot.json` for the room's next Start a Reading sheet.
final class CO2SpotFromTheScanTests: XCTestCase {
    private let scanAt = Date(timeIntervalSince1970: 1_800_000_000)
    private let spotPosition = CodableVector3(x: 0.4, y: 0.76, z: 0.1)

    private func target(patch: Int?) -> MonitorPlacementTarget {
        MonitorPlacementTarget(position: SIMD3(0.4, 0.76, 0.1), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: patch,
                               roomMeters: 0.1, areaSquareMeters: 0.3, isBest: true)
    }

    // MARK: - When the button shows

    func testTheButtonShowsBesidePlaceSamplersAndVentsWhenTheCameraCanPlaceAndTheRoomHasGreen() {
        XCTAssertTrue(CO2ScanEndOffer.shows(actions: [.continueToAnnotation, .done], canPlaceWithCamera: true, hasGreenSpot: true))
    }

    func testNoButtonWithoutGreenOrWithoutTheCamera() {
        XCTAssertFalse(CO2ScanEndOffer.shows(actions: [.continueToAnnotation, .done], canPlaceWithCamera: true, hasGreenSpot: false))
        XCTAssertFalse(CO2ScanEndOffer.shows(actions: [.continueToAnnotation, .done], canPlaceWithCamera: false, hasGreenSpot: true))
    }

    func testNoButtonWhilePlacingIsNotOpenAsItIs() {
        // The position to confirm first, a serious finding, a scan that couldn't be checked, a scan not saved.
        let closed: [[ScanCompletionAction]] = [
            [.checkPosition, .done, .scanAgain], [.done, .scanAgain],
            [.scanAgain, .continueAnyway, .done], [.continueUnchecked, .scanAgain, .done], [.scanAgain, .done],
        ]
        for actions in closed {
            XCTAssertFalse(CO2ScanEndOffer.shows(actions: actions, canPlaceWithCamera: true, hasGreenSpot: true), "\(actions)")
        }
    }

    func testTheButtonFollowsTheScreensOwnActions() {
        // A scan that is fine, and one with small findings only: Place Samplers and Vents is the main button.
        let fine = ScanRules.completionActions(verdict: .aligned, frameIsVerified: true, canCheckPosition: true)
        let small = ScanRules.completionActions(verdict: .suspect, frameIsVerified: true, canCheckPosition: true, findingKind: .small)
        let lost = ScanRules.completionActions(verdict: .aligned, frameIsVerified: false, canCheckPosition: true)
        XCTAssertTrue(CO2ScanEndOffer.shows(actions: fine, canPlaceWithCamera: true, hasGreenSpot: true))
        XCTAssertTrue(CO2ScanEndOffer.shows(actions: small, canPlaceWithCamera: true, hasGreenSpot: true))
        XCTAssertFalse(CO2ScanEndOffer.shows(actions: lost, canPlaceWithCamera: true, hasGreenSpot: true))
    }

    func testAGreenSpotIsAPatchTheSensorFitsNotTheMarkedSquare() {
        XCTAssertTrue(CO2ScanEndOffer.hasGreenSpot([target(patch: 0)]))
        XCTAssertTrue(CO2ScanEndOffer.hasGreenSpot([target(patch: nil), target(patch: 2)]))
        XCTAssertFalse(CO2ScanEndOffer.hasGreenSpot([target(patch: nil)]))
        XCTAssertFalse(CO2ScanEndOffer.hasGreenSpot([]))
    }

    func testARoomWithoutAModelHasNoGreenSpot() {
        let zones = MonitorPlacementZones(geometry: nil, vents: [])
        XCTAssertFalse(CO2ScanEndOffer.hasGreenSpot(MonitorPlacementTarget.targets(of: zones.spots)))
    }

    func testTheButtonIsCalmTitleCaseAndSaysNoForbiddenWord() {
        let title = CO2ScanEndOffer.buttonTitle
        XCTAssertEqual(title, "Place the CO2 Sensor Now")
        for text in [title, CO2ScanEndOffer.placedLine] {
            XCTAssertFalse(text.contains("\u{2014}"))
            for word in ["tracking", "frame", "coordinate", "relocaliz", "features", "!", "please"] {
                XCTAssertFalse(text.lowercased().contains(word), word)
            }
        }
        XCTAssertEqual(AppMessage.scanPlaceCO2SensorNow.texts, [title, CO2ScanEndOffer.placedLine])
        XCTAssertEqual(AppMessage.scanPlaceCO2SensorNow.kind, .information)
        XCTAssertEqual(AppMessage.scanPlaceCO2SensorNow.place, .scanCompletion)
    }

    // MARK: - The spot waits for the next reading

    func testTheNextSheetOpensWithTheSpotOfThisScan() {
        let spot = CO2SensorSpotFromTheScan(position: spotPosition, placedAt: scanAt.addingTimeInterval(30), scanCapturedAt: scanAt)
        let waiting = CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt.addingTimeInterval(0.4), now: scanAt.addingTimeInterval(60))
        XCTAssertEqual(waiting, spot)
        XCTAssertEqual(CO2SensorSpotFromTheScan.startingPlace(.undecided, waiting: waiting), .placed(spotPosition))
    }

    func testAChoiceAlreadyMadeStays() {
        let spot = CO2SensorSpotFromTheScan(position: spotPosition, placedAt: scanAt, scanCapturedAt: scanAt)
        XCTAssertEqual(CO2SensorSpotFromTheScan.startingPlace(.notPlaced, waiting: spot), .notPlaced)
        let other = CodableVector3(x: 1, y: 1, z: 1)
        XCTAssertEqual(CO2SensorSpotFromTheScan.startingPlace(.placed(other), waiting: spot), .placed(other))
        XCTAssertEqual(CO2SensorSpotFromTheScan.startingPlace(.undecided, waiting: nil), .undecided)
    }

    func testASpotOfAnotherScanIsNeverOffered() {
        // Scan Again after placing: the new scan has numbers of its own.
        let spot = CO2SensorSpotFromTheScan(position: spotPosition, placedAt: scanAt, scanCapturedAt: scanAt)
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt.addingTimeInterval(120), now: scanAt))
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: nil, now: scanAt))
    }

    func testASpotAReadingStartedFromIsKeptWithItAndNotOfferedAgain() {
        let spot = CO2SensorSpotFromTheScan(position: spotPosition, placedAt: scanAt, scanCapturedAt: scanAt)
        let reading = UUID()
        let kept = spot.takenBy(readingID: reading, placement: CO2SensorPlacement(position: spotPosition, heightMeters: 0.76))
        XCTAssertEqual(kept.readingID, reading)
        XCTAssertEqual(kept.readingKeptIt, true)
        XCTAssertEqual(kept.position, spotPosition, "where it was stays in the file")
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(kept, scanCapturedAt: scanAt, now: scanAt))
        let moved = spot.takenBy(readingID: reading, placement: .notPlaced(heightMeters: nil))
        XCTAssertEqual(moved.readingKeptIt, false)
    }

    func testASpotThatIsNotANumberIsNeverOffered() {
        let spot = CO2SensorSpotFromTheScan(position: CodableVector3(x: .nan, y: 0.7, z: 0), placedAt: scanAt, scanCapturedAt: scanAt)
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt, now: scanAt))
    }

    func testTheFileRoundTripsAndAMissingOrBrokenOneIsNoSpot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("co2-spot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(CO2SensorSpotFromTheScan.load(from: directory))
        let spot = CO2SensorSpotFromTheScan(position: spotPosition, placedAt: scanAt.addingTimeInterval(12.7), scanCapturedAt: scanAt)
        try spot.save(to: directory)
        let loaded = try XCTUnwrap(CO2SensorSpotFromTheScan.load(from: directory))
        XCTAssertEqual(loaded, spot)
        XCTAssertEqual(loaded.schemaVersion, 1)
        XCTAssertNotNil(CO2SensorSpotFromTheScan.waiting(loaded, scanCapturedAt: scanAt, now: scanAt.addingTimeInterval(60)))
        try Data("not json".utf8).write(to: directory.appendingPathComponent(CO2SensorSpotFromTheScan.fileName))
        XCTAssertNil(CO2SensorSpotFromTheScan.load(from: directory))
    }

    // MARK: - Review of task 111

    /// Item 2: the Room Scanned screen says the spot is saved only for the scan on screen. After Scan Again the new scan
    /// has its own time, so the line goes and the button comes back.
    func testTheSavedLineBelongsToTheScanOnScreen() {
        let spot = CO2SensorSpotFromTheScan(position: spotPosition, placedAt: scanAt.addingTimeInterval(40), scanCapturedAt: scanAt)
        XCTAssertTrue(CO2ScanEndOffer.spotIsSaved(spot, forScanCapturedAt: scanAt, now: scanAt.addingTimeInterval(41)))
        XCTAssertFalse(CO2ScanEndOffer.spotIsSaved(spot, forScanCapturedAt: scanAt.addingTimeInterval(90), now: scanAt.addingTimeInterval(91)), "Scan Again")
        XCTAssertFalse(CO2ScanEndOffer.spotIsSaved(nil, forScanCapturedAt: scanAt, now: scanAt), "a new room after Scan as New Room has no file")
        XCTAssertFalse(CO2ScanEndOffer.spotIsSaved(spot, forScanCapturedAt: nil, now: scanAt))
    }

    /// Item 3 (the controller's decision): the spot placed at the end of the scan needs no camera to be used, so the
    /// sheet shows it even where the CO2 page can't place; only Place Again needs the camera.
    func testASpotFromTheScanIsUsedWithoutTheCameraAndOnlyPlaceAgainNeedsIt() {
        XCTAssertTrue(CO2StartSheetPlace.showsPlaceRows(canPlaceWithCamera: false, hasSpotFromTheScan: true))
        XCTAssertFalse(CO2StartSheetPlace.placeButtonIsOn(canPlaceWithCamera: false))
        XCTAssertFalse(CO2StartSheetPlace.showsNeedsScanLine(canPlaceWithCamera: false, hasSpotFromTheScan: true))
        // Without a spot, as before: nothing to choose, Not placed by itself, and the line about the scan.
        XCTAssertFalse(CO2StartSheetPlace.showsPlaceRows(canPlaceWithCamera: false, hasSpotFromTheScan: false))
        XCTAssertTrue(CO2StartSheetPlace.showsNeedsScanLine(canPlaceWithCamera: false, hasSpotFromTheScan: false))
        // Where the camera can place, everything as before.
        XCTAssertTrue(CO2StartSheetPlace.showsPlaceRows(canPlaceWithCamera: true, hasSpotFromTheScan: false))
        XCTAssertTrue(CO2StartSheetPlace.placeButtonIsOn(canPlaceWithCamera: true))
        XCTAssertFalse(CO2StartSheetPlace.showsNeedsScanLine(canPlaceWithCamera: true, hasSpotFromTheScan: true))
    }

    /// Item 3: the sheet takes a spot that arrives a moment late over the Not placed it chose by itself (no camera),
    /// never over a choice the person made.
    func testALateSpotReplacesOnlyTheSheetsOwnNotPlaced() {
        XCTAssertTrue(CO2StartSheetPlace.takesTheSpot(current: .undecided, choiceIsTheSheets: false))
        XCTAssertTrue(CO2StartSheetPlace.takesTheSpot(current: .notPlaced, choiceIsTheSheets: true))
        XCTAssertFalse(CO2StartSheetPlace.takesTheSpot(current: .notPlaced, choiceIsTheSheets: false))
        XCTAssertFalse(CO2StartSheetPlace.takesTheSpot(current: .placed(CodableVector3(x: 1, y: 1, z: 1)), choiceIsTheSheets: false))
    }

    /// Review of task 111, the late button: the offer's place is held from the moment the Room Scanned screen shows
    /// whenever everything but the green allows it (the green takes a moment to work out), so nothing below it moves
    /// when the button appears, and nothing moves up when the room turns out to have no green.
    func testTheOffersPlaceIsHeldFromTheStartWheneverItCouldShow() {
        XCTAssertTrue(CO2ScanEndOffer.holdsItsPlace(actions: [.continueToAnnotation, .done], canPlaceWithCamera: true))
        XCTAssertFalse(CO2ScanEndOffer.holdsItsPlace(actions: [.continueToAnnotation, .done], canPlaceWithCamera: false))
        XCTAssertFalse(CO2ScanEndOffer.holdsItsPlace(actions: [.checkPosition, .done, .scanAgain], canPlaceWithCamera: true))
        // Wherever the button can show, its place was held first.
        for actions: [ScanCompletionAction] in [[.continueToAnnotation, .done], [.checkPosition, .done], [.done, .scanAgain]] {
            for camera in [true, false] {
                if CO2ScanEndOffer.shows(actions: actions, canPlaceWithCamera: camera, hasGreenSpot: true) {
                    XCTAssertTrue(CO2ScanEndOffer.holdsItsPlace(actions: actions, canPlaceWithCamera: camera), "\(actions)")
                }
            }
        }
    }
    // MARK: - Task 117: a spot from the scan counts for 24 hours

    /// The owner: "if there's just like a couple days go between after you placed it on that screen and then when you
    /// start the reading, the user should still have to replace it again." The controller: 24 hours from Place Here.
    private var placedAt: Date { scanAt.addingTimeInterval(30) }
    private var spot: CO2SensorSpotFromTheScan {
        CO2SensorSpotFromTheScan(position: spotPosition, placedAt: placedAt, scanCapturedAt: scanAt)
    }
    private let hour: TimeInterval = 3600

    func testTheLimitIs24Hours() {
        XCTAssertEqual(CO2SensorSpotFromTheScan.usableSeconds, 24 * hour)
    }

    func testASpotJustPlacedIsUsed() {
        XCTAssertEqual(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt, now: placedAt), spot)
        XCTAssertNil(spot.notUsedReason(now: placedAt))
        XCTAssertNil(CO2SensorSpotFromTheScan.setAside(spot, scanCapturedAt: scanAt, now: placedAt), "nothing to write")
    }

    func testASpotPlaced23HoursAgoIsUsed() {
        let now = placedAt.addingTimeInterval(23 * hour)
        XCTAssertEqual(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt, now: now), spot)
        XCTAssertNil(CO2SensorSpotFromTheScan.setAside(spot, scanCapturedAt: scanAt, now: now))
    }

    func testASpotPlacedExactly24HoursAgoStillCounts() {
        let now = placedAt.addingTimeInterval(24 * hour)
        XCTAssertEqual(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt, now: now), spot)
    }

    func testASpotPlaced24HoursAndOneMinuteAgoIsNotUsedAndTheFileSaysItWasTooOld() throws {
        let now = placedAt.addingTimeInterval(24 * hour + 60)
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt, now: now), "the sheet opens as if nothing was placed")
        XCTAssertEqual(spot.notUsedReason(now: now), .tooOld)
        let marked = try XCTUnwrap(CO2SensorSpotFromTheScan.setAside(spot, scanCapturedAt: scanAt, now: now.addingTimeInterval(0.6)))
        XCTAssertEqual(marked.notUsedBecause, .tooOld)
        XCTAssertEqual(marked.notUsedAt, now, "to the whole second, as placedAt")
        // The file stays a record: where and when it was placed, and its scan, are kept as they were.
        XCTAssertEqual(marked.position, spot.position)
        XCTAssertEqual(marked.placedAt, spot.placedAt)
        XCTAssertEqual(marked.scanCapturedAt, spot.scanCapturedAt)
        XCTAssertNil(marked.readingID)
    }

    func testASpotSetAsideStaysSetAsideEvenIfTheClockComesBack() throws {
        let marked = try XCTUnwrap(CO2SensorSpotFromTheScan.setAside(spot, scanCapturedAt: scanAt, now: placedAt.addingTimeInterval(30 * hour)))
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(marked, scanCapturedAt: scanAt, now: placedAt), "never offered again")
        XCTAssertNil(CO2SensorSpotFromTheScan.setAside(marked, scanCapturedAt: scanAt, now: placedAt.addingTimeInterval(40 * hour)),
                     "written once: the first time it was found too old stays")
        XCTAssertFalse(CO2ScanEndOffer.spotIsSaved(marked, forScanCapturedAt: scanAt, now: placedAt))
    }

    /// The iPad's clock set back after Place Here: how old the spot is can't be told, so the person places it again.
    /// A small move (the clock put right by a few seconds) keeps it.
    func testAClockSetBackMeansTheSpotIsPlacedAgain() throws {
        let now = placedAt.addingTimeInterval(-2 * hour)
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt, now: now))
        XCTAssertEqual(spot.notUsedReason(now: now), .placedTimeUnknown)
        let marked = try XCTUnwrap(CO2SensorSpotFromTheScan.setAside(spot, scanCapturedAt: scanAt, now: now))
        XCTAssertEqual(marked.notUsedBecause, .placedTimeUnknown)
        XCTAssertEqual(CO2SensorSpotFromTheScan.clockSlackSeconds, 60)
        XCTAssertEqual(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt, now: placedAt.addingTimeInterval(-20)), spot)
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt, now: placedAt.addingTimeInterval(-61)))
    }

    /// A file without `placedAt` (written by hand, or damaged) still reads, so it stays a record and is marked, but
    /// its age can't be told, so it is never used.
    func testAMissingPlacedTimeMeansTheSpotIsPlacedAgain() throws {
        let json = """
        {"schemaVersion": 1, "position": {"x": 0.4, "y": 0.76, "z": 0.1}, "scanCapturedAt": "2027-01-15T08:00:00Z"}
        """
        let loaded = try JSONCoding.decoder().decode(CO2SensorSpotFromTheScan.self, from: Data(json.utf8))
        XCTAssertNil(loaded.placedAt)
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(loaded, scanCapturedAt: loaded.scanCapturedAt, now: loaded.scanCapturedAt))
        XCTAssertEqual(loaded.notUsedReason(now: loaded.scanCapturedAt), .placedTimeUnknown)
        let marked = try XCTUnwrap(CO2SensorSpotFromTheScan.setAside(loaded, scanCapturedAt: loaded.scanCapturedAt, now: loaded.scanCapturedAt))
        XCTAssertEqual(marked.notUsedBecause, .placedTimeUnknown)
        XCTAssertEqual(marked.position, loaded.position)
    }

    /// Only a spot the sheet would have offered is marked: one of another scan (it was replaced, not too old), one a
    /// reading already started from, or no file at all is left as it is.
    func testOnlyASpotThatWouldHaveBeenOfferedIsMarked() {
        let late = placedAt.addingTimeInterval(48 * hour)
        XCTAssertNil(CO2SensorSpotFromTheScan.setAside(spot, scanCapturedAt: scanAt.addingTimeInterval(600), now: late))
        XCTAssertNil(CO2SensorSpotFromTheScan.setAside(spot, scanCapturedAt: nil, now: late))
        let taken = spot.takenBy(readingID: UUID(), placement: CO2SensorPlacement(position: spotPosition, heightMeters: 0.76))
        XCTAssertNil(CO2SensorSpotFromTheScan.setAside(taken, scanCapturedAt: scanAt, now: late))
        XCTAssertNil(CO2SensorSpotFromTheScan.setAside(nil, scanCapturedAt: scanAt, now: late))
    }

    func testAMarkedFileRoundTrips() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("co2-spot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marked = try XCTUnwrap(CO2SensorSpotFromTheScan.setAside(spot, scanCapturedAt: scanAt, now: placedAt.addingTimeInterval(25 * hour)))
        try marked.save(to: directory)
        XCTAssertEqual(CO2SensorSpotFromTheScan.load(from: directory), marked)
        let text = try String(contentsOf: directory.appendingPathComponent(CO2SensorSpotFromTheScan.fileName), encoding: .utf8)
        XCTAssertTrue(text.contains("\"notUsedBecause\" : \"tooOld\""), text)
    }
}
