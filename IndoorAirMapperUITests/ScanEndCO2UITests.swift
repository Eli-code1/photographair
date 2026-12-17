import XCTest

/// Task 111: the Room Scanned screen offers to place the CO2 sensor right then, in the scan's own session, and the button
/// opens the CO2 page's own placing screen (the guide's panel with Place Here); Cancel comes back to the Room Scanned
/// screen. The scan is the real scan flow with the stand-in capture (`-useMockRoomCapture`, a 4 by 3 m room with one
/// table); the simulator can't confirm the iPad's place, so `-uiTestingScanEndPlacesCO2` takes placing as open and the
/// camera as able to place, while whether the room has green is worked out from the saved scan as on the iPad.
/// Place Here itself needs a confirmed place, so it is checked on the iPad. Screenshots go to SCAN_END_CO2_SCREENSHOT_DIR
/// when set, and into the result bundle.
@MainActor
final class ScanEndCO2UITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String, of app: XCUIApplication) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SCAN_END_CO2_SCREENSHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func allowTheCameraIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for title in ["Allow", "OK"] where springboard.buttons[title].firstMatch.waitUntilExists(timeout: 2) {
            springboard.buttons[title].firstMatch.tap()
            return
        }
    }

    private func scanToTheRoomScannedScreen(forcingTheOffer: Bool, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-useMockRoomCapture", "-roomLocationScanHarness"] + extra
        if forcingTheOffer { app.launchArguments.append("-uiTestingScanEndPlacesCO2") }
        app.launch()
        scanFromTheGuidance(app)
        return app
    }

    /// From the scan's guidance to the Room Scanned screen, with the stand-in capture.
    private func scanFromTheGuidance(_ app: XCUIApplication) {
        let start = element("scan.startButton", in: app)
        XCTAssertTrue(start.waitUntilExists(timeout: 15), "the scan's guidance")
        start.tap()
        allowTheCameraIfAsked()
        XCTAssertTrue(element("scan.mockCaptureView", in: app).waitUntilExists(timeout: 15), "the scan runs")
        let finish = element("scan.finishButton", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "enabled == true"), on: finish, timeout: 20))
        finish.tap()
        let finishAnyway = element("scan.finishQuestion.finishAnyway", in: app)
        if finishAnyway.waitUntilExists(timeout: 4) { finishAnyway.tap() }
        XCTAssertTrue(element("scan.completeTitle", in: app).waitUntilExists(timeout: 20), "the Room Scanned screen")
    }

    func testCameraFramesWithoutScannerCannotFinish() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-useMockRoomCapture",
                               "-roomLocationScanHarness", "-scanReplay=framesOnly"]
        app.launch()
        let start = element("scan.startButton", in: app)
        XCTAssertTrue(start.waitUntilExists(timeout: 15))
        start.tap()
        allowTheCameraIfAsked()
        let camera = element("scan.mockCaptureView", in: app)
        XCTAssertTrue(camera.waitUntilExists(timeout: 15))
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "value == 'Frames without scanner'"), on: camera, timeout: 4))
        let finish = element("scan.finishButton", in: app)
        XCTAssertTrue(finish.exists)
        XCTAssertFalse(finish.isEnabled)
        save("Replay waiting for RoomPlan", of: app)
        XCTAssertTrue(element("scan.errorMessage", in: app).waitUntilExists(timeout: 15))
        XCTAssertTrue(element("scan.closeButton", in: app).isEnabled)
        XCTAssertFalse(element("scan.completeTitle", in: app).exists)
        save("Replay startup failure", of: app)
    }

    func testMovingCameraReachesRoomScanned() {
        let app = scanToTheRoomScannedScreen(forcingTheOffer: false, extra: ["-scanReplay=normal"])
        save("Replay completed room", of: app)
    }

    func testTheRoomScannedScreenOffersTheCO2SensorAndOpensItsPlacing() {
        let app = scanToTheRoomScannedScreen(forcingTheOffer: true)
        let offer = element("scan.placeCO2SensorButton", in: app)
        XCTAssertTrue(offer.waitUntilExists(timeout: 10), "the table of the scan has green, so the button shows")
        XCTAssertEqual(offer.label, "Place the CO2 Sensor Now")
        XCTAssertTrue(element("scan.completeCloseButton", in: app).exists, "Later stays")
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "enabled == true"), on: offer, timeout: 15))
        save("scan-end-co2-offer", of: app)

        offer.tap()
        let place = element("annotate.place", in: app)
        XCTAssertTrue(place.waitUntilExists(timeout: 15), "the CO2 page's own placing screen, with Place Here")
        // Task 120 (audit S3): the simulator can't confirm the iPad's place, so the check runs: the banner says what to
        // do and the panel has no line of its own ("Finding the best spot" was wrong there). Done stays away while the
        // panel's Cancel is there (m3).
        XCTAssertFalse(element("annotate.hint", in: app).exists, "no panel line while the place is checked")
        XCTAssertFalse(element("annotate.done", in: app).exists, "Cancel closes it")
        XCTAssertFalse(element("annotate.counts", in: app).exists, "the counts aren't about the sensor")
        save("scan-end-co2-placing", of: app)

        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitUntilExists(timeout: 5))
        cancel.tap()
        XCTAssertTrue(element("scan.completeTitle", in: app).waitUntilExists(timeout: 10), "back on the Room Scanned screen")
        XCTAssertTrue(element("scan.placeCO2SensorButton", in: app).waitUntilExists(timeout: 5), "nothing was placed, so the offer stays")
        XCTAssertFalse(element("scan.co2SpotSaved", in: app).exists)
        save("scan-end-co2-back", of: app)

        element("scan.completeCloseButton", in: app).tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "exists == false"), on: element("scan.completeTitle", in: app), timeout: 15),
                      "Later closes the scan as before")
    }

    /// Without the test's stand-in for a confirmed place the simulator's Room Scanned screen never offers it: placing
    /// isn't open there.
    func testNoOfferWhilePlacingIsNotOpen() {
        let app = scanToTheRoomScannedScreen(forcingTheOffer: false)
        XCTAssertTrue(element("scan.completeCloseButton", in: app).waitUntilExists(timeout: 10))
        XCTAssertFalse(element("scan.placeCO2SensorButton", in: app).waitUntilExists(timeout: 3))
    }

    // MARK: - Review of task 111

    /// The review's tests scan from the room screen (`-uiTestingRoomScreenScans`, the stand-in capture needs no LiDAR),
    /// and Place the CO2 Sensor Now saves its spot at once (`-uiTestingScanEndSavesCO2Spot`), as Place Here would: the
    /// simulator can't place with the camera. `-uiTestingRoomCanComeBack` lets the CO2 page place, so its sheet shows
    /// how the sensor sits.
    private let reviewArguments = ["-uiTestingScanEndSavesCO2Spot", "-uiTestingRoomScreenScans", "-uiTestingRoomCanComeBack", "-uiTestingAranetStub"]

    private func scrollTo(_ target: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 {
            guard !(target.exists && target.isHittable) else { break }
            app.swipeUp()
        }
    }

    /// Place the CO2 Sensor Now, and the line that says the spot is saved.
    private func placeTheSensorNow(_ app: XCUIApplication) {
        let offer = element("scan.placeCO2SensorButton", in: app)
        XCTAssertTrue(offer.waitUntilExists(timeout: 10), "the table of the scan has green, so the button shows")
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "enabled == true"), on: offer, timeout: 15))
        offer.tap()
        let saved = element("scan.co2SpotSaved", in: app)
        XCTAssertTrue(saved.waitUntilExists(timeout: 10), "the spot is saved")
        // Task 120 (audit S5): the line says the spot counts for 24 hours.
        XCTAssertEqual(saved.label, "The CO2 sensor's spot is saved for 24 hours, for a reading you start in that time.")
        save("t120-scan-end-spot-saved", of: app)
    }

    /// Later on the Room Scanned screen, then the room screen.
    private func laterToTheRoomScreen(_ app: XCUIApplication) {
        // The offer (or its saved line) shows once the green is worked out and moves Later down, so a tap before it
        // can land on Scan Again (seen in a run of this class).
        let settled = QuickWait.until(timeout: 15) {
            element("scan.placeCO2SensorButton", in: app).exists || element("scan.co2SpotSaved", in: app).exists
        }
        XCTAssertTrue(settled, "the Room Scanned screen shows its CO2 offer or line before Later")
        element("scan.completeCloseButton", in: app).tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "exists == false"), on: element("scan.completeTitle", in: app), timeout: 15))
        XCTAssertTrue(element("room.co2", in: app).waitUntilExists(timeout: 15), "the room screen, with its CO2 row")
    }

    /// Scan Again on the room screen, and the scan to its Room Scanned screen.
    private func scanAgainFromTheRoomScreen(_ app: XCUIApplication) {
        let scan = element("room.scanButton", in: app)
        XCTAssertTrue(scan.waitUntilExists(timeout: 10))
        scrollTo(scan, in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "enabled == true"), on: scan, timeout: 10))
        scan.tap()
        scanFromTheGuidance(app)
    }

    /// The CO2 page's Start a Reading sheet, and its row of how the sensor sits.
    private func startSheetPlaceRow(_ app: XCUIApplication) -> XCUIElement {
        let row = element("room.co2", in: app)
        scrollTo(row, in: app)
        row.tap()
        let start = element("co2.start", in: app)
        XCTAssertTrue(start.waitUntilExists(timeout: 10))
        start.tap()
        let place = element("co2.start.placeWithCamera", in: app)
        XCTAssertTrue(place.waitUntilExists(timeout: 10))
        return place
    }

    /// Item 1 of the review: the room screen's CO2 model was made before this scan from the room screen; the spot placed
    /// at its end still opens the next Start a Reading sheet as placed.
    func testASpotPlacedAfterAScanFromTheRoomScreenReachesTheNextReading() {
        let app = scanToTheRoomScannedScreen(forcingTheOffer: true, extra: reviewArguments)
        laterToTheRoomScreen(app)
        scanAgainFromTheRoomScreen(app)
        placeTheSensorNow(app)
        save("review-1-placed-from-the-room-screen", of: app)
        laterToTheRoomScreen(app)
        let place = startSheetPlaceRow(app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label CONTAINS %@", "Placed with the camera"), on: place, timeout: 5), place.label)
        XCTAssertTrue(place.label.contains("Place Again"), place.label)
        XCTAssertFalse((element("co2.start.height", in: app).value as? String ?? "").isEmpty, "the height comes from the spot")
        save("review-1-sheet-opens-placed", of: app)
    }

    /// Item 1 of the review: a rescan from the room screen replaces the scan the spot was placed in, so the next sheet
    /// never offers it.
    func testARescanFromTheRoomScreenClearsTheSpotOfTheEarlierScan() {
        let app = scanToTheRoomScannedScreen(forcingTheOffer: true, extra: reviewArguments)
        placeTheSensorNow(app)
        laterToTheRoomScreen(app)
        scanAgainFromTheRoomScreen(app)
        XCTAssertTrue(element("scan.placeCO2SensorButton", in: app).waitUntilExists(timeout: 10), "the new scan has no spot yet")
        laterToTheRoomScreen(app)
        let place = startSheetPlaceRow(app)
        XCTAssertFalse(QuickWait.until(NSPredicate(format: "label CONTAINS %@", "Placed with the camera"), on: place, timeout: 3), place.label)
        XCTAssertFalse(place.label.contains("Place Again"), place.label)
        save("review-1-rescan-clears-the-spot", of: app)
    }

    /// Item 2 of the review: after Scan Again on the Room Scanned screen, the screen shows the state of the scan on it:
    /// the new scan has no spot, so the button is back and the saved line is gone.
    func testScanAgainOnTheRoomScannedScreenShowsTheButtonForTheNewScan() {
        let app = scanToTheRoomScannedScreen(forcingTheOffer: true, extra: reviewArguments)
        placeTheSensorNow(app)
        var scanAgain = element("scan.scanAgainButton", in: app)
        if !scanAgain.waitUntilExists(timeout: 3) {
            element("scan.moreNotices", in: app).tap()
            scanAgain = element("scan.scanAgainButton", in: app)
        }
        XCTAssertTrue(scanAgain.waitUntilExists(timeout: 5))
        scanAgain.tap()
        scanFromTheGuidance(app)
        XCTAssertTrue(element("scan.placeCO2SensorButton", in: app).waitUntilExists(timeout: 10), "the button for the new scan")
        XCTAssertFalse(element("scan.co2SpotSaved", in: app).exists, "the earlier scan's spot isn't this scan's")
        save("review-2-scan-again-shows-the-button", of: app)
    }

    /// Review of task 111, the late button: the offer is decided a moment after the Room Scanned screen shows (here held
    /// back 4 seconds with `-uiTestingCO2GreenDelay`). Its place is held from the start, so Later doesn't move when the
    /// button appears, and a tap aimed at Later before that lands on Later, never on Scan Again or the offer.
    func testATapOnLaterAsTheOfferAppearsIsLater() {
        let app = scanToTheRoomScannedScreen(forcingTheOffer: true, extra: ["-uiTestingCO2GreenDelay", "4"])
        let later = element("scan.completeCloseButton", in: app)
        XCTAssertTrue(later.waitUntilExists(timeout: 5))
        XCTAssertFalse(element("scan.placeCO2SensorButton", in: app).exists, "the offer isn't decided yet")
        let aimedAt = later.frame
        save("late-button-before", of: app)

        XCTAssertTrue(element("scan.placeCO2SensorButton", in: app).waitUntilExists(timeout: 15), "the offer appears")
        XCTAssertEqual(later.frame.midY, aimedAt.midY, accuracy: 1, "Later stays where it was")
        save("late-button-after", of: app)

        // The tap a person aimed at Later before the button appeared.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: aimedAt.midX, dy: aimedAt.midY)).tap()
        XCTAssertTrue(element("room.co2", in: app).waitUntilExists(timeout: 15), "Later closed the scan: the room screen shows")
        XCTAssertFalse(element("scan.startButton", in: app).exists, "not Scan Again")
        XCTAssertFalse(element("annotate.place", in: app).exists, "not the offer")
    }
}
