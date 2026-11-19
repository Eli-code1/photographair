import XCTest

/// Task 66: scan first on a room not yet scanned, the group "Marked during the scan" with its one
/// step, and the type as one picture question. Portrait. The simulator has no LiDAR, so Scan Room
/// is drawn but cannot be tapped, and a tapped outline is seeded (`-seedScanMark`).
@MainActor
final class ScanFirstAndMarkedVentsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let directory = ProcessInfo.processInfo.environment["T66_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    private func openProject(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"] + arguments
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 15))
        card.tap()
        return app
    }

    func testARoomNotYetScannedShowsScanRoomFirstAndNothingElseOfTheScan() {
        let app = openProject([])
        element("project.addRoomButton", in: app).tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitUntilExists(timeout: 5))
        nameField.typeText("Room 102")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.navigationBars["Room 102"].waitUntilExists(timeout: 5))
        let scan = app.buttons["room.scanButton"]
        XCTAssertTrue(scan.waitUntilExists(timeout: 5))
        XCTAssertEqual(scan.label, "Scan Room")
        XCTAssertFalse(element("room.annotateButton", in: app).exists, "no annotation before a scan")
        XCTAssertFalse(element("room.hvacCandidatesButton", in: app).exists, "no candidates before a scan")
        // The big button is the first thing on the screen, over the whole width.
        XCTAssertGreaterThan(scan.frame.width, app.frame.width * 0.7)
        save("t66-room-unscanned", app)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let scanFromRow = element("project.scanRoom.Room 102", in: app)
        XCTAssertTrue(scanFromRow.waitUntilExists(timeout: 5), "the new room's row offers Scan Room")
        XCTAssertFalse(element("project.scanRoom.Classroom 101", in: app).exists, "a scanned room has no Scan Room on its row")
        save("t66-project-rows", app)

        element("project.viewRoom.Classroom 101", in: app).tap()
        let review = app.buttons["room.reviewButton"]
        XCTAssertTrue(review.waitUntilExists(timeout: 5))
        XCTAssertEqual(review.label, "Review in 3D", "a scanned room that cannot be found again opens Review in 3D first")
        XCTAssertEqual(app.buttons["room.scanButton"].label, "Scan Again")
        XCTAssertGreaterThan(review.frame.minY, 0)
        XCTAssertLessThan(review.frame.minY, app.buttons["room.scanButton"].frame.minY, "the big button is on top")
        save("t66-room-scanned", app)
    }

    /// Task b85, ruling 2: the vent tapped during the scan is saved as it was when the list opens;
    /// the list asks only about the others.
    func testTheListKeepsTheMarkedVentWithoutAskingAndOffersTheOthers() {
        let app = openProject(["-seedHVACCandidates", "-seedScanMark"])
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 5))
        room.tap()
        let candidates = element("room.hvacCandidatesButton", in: app)
        XCTAssertTrue(candidates.waitUntilExists(timeout: 5))
        candidates.tap()
        XCTAssertTrue(app.navigationBars["Possible Vents (2)"].waitUntilExists(timeout: 10), "the marked vent was not kept")
        XCTAssertFalse(element("hvacReview.marked", in: app).exists, "no group that asks")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.answer.airComesOut'")).firstMatch.exists, "no question on the list")
        XCTAssertFalse(app.buttons["hvacReview.confirm.B3D13A10-0000-4000-8000-000000000050"].exists, "the marked vent has no row")
        save("b85-list-after-marked-kept", app)
    }

    func testTheTypeIsOnePictureQuestionWithThreeAnswersAndMoreFolded() {
        let app = openProject(["-seedHVACCandidates"])
        element("project.viewRoom.HVAC Candidate Test Room", in: app).tap()
        let candidates = element("room.hvacCandidatesButton", in: app)
        XCTAssertTrue(candidates.waitUntilExists(timeout: 5))
        candidates.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.confirm.'")).firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 10))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitUntilExists(timeout: 5))
        for (answer, title) in [("airComesOut", "Air comes out"), ("airGoesIn", "Air goes in"), ("cannotTell", "Not sure")] {
            let button = element("hvacConfirm.answer.\(answer)", in: app)
            XCTAssertTrue(button.exists, "missing \(answer)")
            XCTAssertEqual(button.label, title)
        }
        XCTAssertFalse(element("hvacConfirm.answer.systemOff", in: app).exists, "design A: The system is off is not asked")
        XCTAssertFalse(element("hvacConfirm.moreTypes", in: app).exists, "the finer type is folded")
        XCTAssertFalse(element("ventSuggestion.because", in: app).exists, "no reason line")
        sleep(1)
        save("t66-type-question", app)

        element("hvacConfirm.answer.airComesOut", in: app).tap()
        XCTAssertTrue(element("hvacConfirm.direction.current", in: app).waitUntilExists(timeout: 5), "a supply is asked which way it blows")
        element("hvacConfirm.more", in: app).tap()
        XCTAssertTrue(element("hvacConfirm.moreTypes", in: app).waitUntilExists(timeout: 5))
        sleep(1)
        save("t66-type-question-chosen-more", app)
        element("hvacConfirm.cancelButton", in: app).tap()
    }
}
