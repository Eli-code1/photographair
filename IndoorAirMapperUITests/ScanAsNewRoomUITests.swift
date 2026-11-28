import XCTest

/// Task 139 (store recheck, pass 14): after Scan as New Room, closing the scan lands on the new room, so the new scan is
/// where the user ends up. The demo's Classroom 101 has samplers placed, so Scan Again there offers Scan as New Room; the
/// scan is the real scan flow with the stand-in capture (`-useMockRoomCapture`), started from the room screen
/// (`-uiTestingRoomScreenScans`, the simulator has no LiDAR). Screenshots go to SCAN_AS_NEW_ROOM_SCREENSHOT_DIR when
/// set, and into the result bundle.
@MainActor
final class ScanAsNewRoomUITests: XCTestCase {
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
        if let directory = ProcessInfo.processInfo.environment["SCAN_AS_NEW_ROOM_SCREENSHOT_DIR"] {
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

    /// The demo's Classroom 101, then Scan Again, which offers Scan as New Room since samplers are placed there.
    private func openScanAsNewRoom() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-useMockRoomCapture", "-uiTestingRoomScreenScans",
                               "-releaseNotes.lastSeenBuild", "999999"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        XCTAssertTrue(app.navigationBars["Classroom 101"].waitUntilExists(timeout: 10), "the room screen")
        let scan = element("room.scanButton", in: app)
        XCTAssertTrue(scan.waitUntilExists(timeout: 10))
        for _ in 0..<8 where !(scan.exists && scan.isHittable) { app.swipeUp() }
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "enabled == true"), on: scan, timeout: 10))
        scan.tap()
        let asNew = element("scan.scanAsNewRoomButton", in: app)
        XCTAssertTrue(asNew.waitUntilExists(timeout: 15), "samplers are placed, so the scan offers Scan as New Room")
        save("scan-as-new-room-offer", of: app)
        asNew.tap()
        XCTAssertTrue(element("scan.startButton", in: app).waitUntilExists(timeout: 15), "the scan's guidance, for the new room")
        return app
    }

    func testClosingTheScanLandsOnTheNewRoom() {
        let app = openScanAsNewRoom()
        element("scan.startButton", in: app).tap()
        allowTheCameraIfAsked()
        XCTAssertTrue(element("scan.mockCaptureView", in: app).waitUntilExists(timeout: 15), "the scan runs")
        let finish = element("scan.finishButton", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "enabled == true"), on: finish, timeout: 20))
        finish.tap()
        let finishAnyway = element("scan.finishQuestion.finishAnyway", in: app)
        if finishAnyway.waitUntilExists(timeout: 4) { finishAnyway.tap() }
        XCTAssertTrue(element("scan.completeTitle", in: app).waitUntilExists(timeout: 20), "the Room Scanned screen")
        // The stand-in room differs from Classroom 101, so the screen may ask whether it is the same room.
        let same = element("scan.sameRoomButton", in: app)
        if same.waitUntilExists(timeout: 3) { same.tap() }
        save("scan-as-new-room-scanned", of: app)
        let later = element("scan.completeCloseButton", in: app)
        for _ in 0..<8 where !(later.exists && later.isHittable) { app.swipeUp() }
        later.tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "exists == false"), on: element("scan.completeTitle", in: app), timeout: 15))
        XCTAssertTrue(app.navigationBars["Classroom 101 (rescan)"].waitUntilExists(timeout: 10),
                      "the new room's screen, where its scan is")
        XCTAssertTrue(element("room.reviewButton", in: app).waitUntilExists(timeout: 10), "the new room is scanned")
        save("scan-as-new-room-landed", of: app)
        // Back still leads to the project, which lists both rooms.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element("project.viewRoom.Classroom 101 (rescan)", in: app).waitUntilExists(timeout: 10))
        XCTAssertTrue(element("project.viewRoom.Classroom 101", in: app).exists)
    }

    /// Cancel before the scan starts: the new room is removed again, so the screen stays on Classroom 101.
    func testCancellingBeforeTheScanStaysOnTheRoom() {
        let app = openScanAsNewRoom()
        element("scan.guidanceCancelButton", in: app).tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "exists == false"), on: element("scan.startButton", in: app), timeout: 15))
        XCTAssertTrue(app.navigationBars["Classroom 101"].waitUntilExists(timeout: 10), "still the room it was started from")
        XCTAssertFalse(app.navigationBars["Classroom 101 (rescan)"].exists)
    }
}
