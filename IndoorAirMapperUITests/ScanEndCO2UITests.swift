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

    private func scanToTheRoomScannedScreen(forcingTheOffer: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-useMockRoomCapture", "-roomLocationScanHarness"]
        if forcingTheOffer { app.launchArguments.append("-uiTestingScanEndPlacesCO2") }
        app.launch()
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
        return app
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
        XCTAssertTrue(element("annotate.hint", in: app).exists, "the guide's one line")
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
}
