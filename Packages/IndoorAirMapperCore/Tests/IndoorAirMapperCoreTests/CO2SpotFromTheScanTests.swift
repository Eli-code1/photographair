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
        let waiting = CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt.addingTimeInterval(0.4))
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
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt.addingTimeInterval(120)))
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: nil))
    }

    func testASpotAReadingStartedFromIsKeptWithItAndNotOfferedAgain() {
        let spot = CO2SensorSpotFromTheScan(position: spotPosition, placedAt: scanAt, scanCapturedAt: scanAt)
        let reading = UUID()
        let kept = spot.takenBy(readingID: reading, placement: CO2SensorPlacement(position: spotPosition, heightMeters: 0.76))
        XCTAssertEqual(kept.readingID, reading)
        XCTAssertEqual(kept.readingKeptIt, true)
        XCTAssertEqual(kept.position, spotPosition, "where it was stays in the file")
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(kept, scanCapturedAt: scanAt))
        let moved = spot.takenBy(readingID: reading, placement: .notPlaced(heightMeters: nil))
        XCTAssertEqual(moved.readingKeptIt, false)
    }

    func testASpotThatIsNotANumberIsNeverOffered() {
        let spot = CO2SensorSpotFromTheScan(position: CodableVector3(x: .nan, y: 0.7, z: 0), placedAt: scanAt, scanCapturedAt: scanAt)
        XCTAssertNil(CO2SensorSpotFromTheScan.waiting(spot, scanCapturedAt: scanAt))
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
        XCTAssertNotNil(CO2SensorSpotFromTheScan.waiting(loaded, scanCapturedAt: scanAt))
        try Data("not json".utf8).write(to: directory.appendingPathComponent(CO2SensorSpotFromTheScan.fileName))
        XCTAssertNil(CO2SensorSpotFromTheScan.load(from: directory))
    }

    // MARK: - Review of task 111

    /// Item 2: the Room Scanned screen says the spot is saved only for the scan on screen. After Scan Again the new scan
    /// has its own time, so the line goes and the button comes back.
    func testTheSavedLineBelongsToTheScanOnScreen() {
        let spot = CO2SensorSpotFromTheScan(position: spotPosition, placedAt: scanAt.addingTimeInterval(40), scanCapturedAt: scanAt)
        XCTAssertTrue(CO2ScanEndOffer.spotIsSaved(spot, forScanCapturedAt: scanAt))
        XCTAssertFalse(CO2ScanEndOffer.spotIsSaved(spot, forScanCapturedAt: scanAt.addingTimeInterval(90)), "Scan Again")
        XCTAssertFalse(CO2ScanEndOffer.spotIsSaved(nil, forScanCapturedAt: scanAt), "a new room after Scan as New Room has no file")
        XCTAssertFalse(CO2ScanEndOffer.spotIsSaved(spot, forScanCapturedAt: nil))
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
}
