import XCTest

/// Design batch B, point 2 (review D, rank 7): the room screen. The big button alone at the
/// top, plain rows under it, labelled Name and Number, no explanatory footer, one History row,
/// no "End AR Session", no dataset counts, and the line about an iPad that cannot scan once.
/// Screenshots go to DESIGN_B_SCREENSHOT_DIR when it is set (TEST_RUNNER_ in front of it on the
/// command line), and are always attached.
@MainActor
final class RoomScreenDesignUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["DESIGN_B_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func openRoom(_ name: String, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"] + arguments
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.\(name)", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        return app
    }

    func testTheRoomScreenAfterAScan() {
        let app = openRoom("HVAC Candidate Test Room", arguments: ["-seedHVACCandidates"])
        let review = app.buttons["room.reviewButton"]
        XCTAssertTrue(review.waitUntilExists(timeout: 5))
        let scanAgain = app.buttons["room.scanButton"]
        let vents = element("room.hvacCandidatesButton", in: app)
        XCTAssertTrue(vents.exists)
        // Build 84: no big button; Review in 3D is the first row, Possible Vents under it, Scan Again last.
        XCTAssertLessThanOrEqual(review.frame.maxY, vents.frame.minY)
        XCTAssertLessThan(vents.frame.minY, scanAgain.frame.minY)
        // The line that this iPad cannot scan, once.
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "room.unsupportedDeviceMessage").count, 1)
        // Task b110: a scanned room has its CO2 row and no line about scanning first.
        XCTAssertTrue(element("room.co2", in: app).waitUntilExists(timeout: 10), "the CO2 row after a scan")
        XCTAssertFalse(element("room.scanFirstLine", in: app).exists)
        // E5 and E10: no End AR Session, no dataset counts.
        for gone in ["room.endSessionButton", "room.datasetPictures", "room.answeredPictures"] {
            XCTAssertFalse(element(gone, in: app).exists, gone)
        }
        // E12: labelled Name and Number.
        XCTAssertTrue(app.staticTexts["Name"].exists)
        XCTAssertTrue(app.staticTexts["Number"].exists)
        save("design-b-room-scanned")

        // E14 and E17: no explanatory footer, one History row with the count.
        let history = element("room.history", in: app)
        for _ in 0..<8 {
            guard !(history.exists && history.isHittable) else { break }
            app.swipeUp()
        }
        XCTAssertTrue(history.waitUntilExists(timeout: 5))
        XCTAssertTrue(history.label.contains("History"), history.label)
        XCTAssertTrue(history.label.contains("No changes"), history.label)
        let texts = app.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertFalse(texts.contains { $0.hasPrefix("Record what you observe") }, "\(texts)")
        XCTAssertFalse(texts.contains { $0.hasPrefix("Every change of a door") }, "the log's footer is on its own page")
        save("design-b-room-form")

        history.tap()
        XCTAssertTrue(element("room.changes.empty", in: app).waitUntilExists(timeout: 5))
        // The Add button appears once the room's editor has loaded, a moment after the page.
        XCTAssertTrue(element("room.changes.add", in: app).waitUntilExists(timeout: 5))
        save("design-b-room-history")
    }

    func testTheRoomScreenBeforeAScan() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        element("project.addRoomButton", in: app).tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitUntilExists(timeout: 5))
        nameField.typeText("Room 102")
        app.alerts.buttons["Create"].tap()
        let scan = app.buttons["room.scanButton"]
        XCTAssertTrue(scan.waitUntilExists(timeout: 5))
        XCTAssertEqual(scan.label, "Scan Room")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "room.unsupportedDeviceMessage").count, 1)
        XCTAssertFalse(element("room.reviewButton", in: app).exists)
        XCTAssertFalse(element("room.hvacCandidatesButton", in: app).exists)
        // Task b110 (the owner, 2026-11-18): scan first; the other tasks come once the room has a scan.
        let line = element("room.scanFirstLine", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertEqual(line.label, "Scan the room first. Everything else builds on it.")
        XCTAssertGreaterThan(line.frame.minY, scan.frame.maxY - 1, "the line is under Scan Room")
        XCTAssertFalse(element("room.co2", in: app).waitUntilExists(timeout: 3), "no CO2 reading before a scan")
        XCTAssertFalse(element("room.annotateButton", in: app).exists)
        XCTAssertTrue(app.textFields["room.nameField"].exists, "the room's details stay")
        save("design-b-room-unscanned")
    }

    /// Task b85, ruling 1: once a sampler is placed, Review in 3D is the big button and "Place
    /// Samplers and Vents" is a plain row right above Scan Again. (The demo room has two samplers;
    /// `-uiTestingRoomCanComeBack` tells the room screen it can be placed in, as on the iPad.)
    func testARoomWithSamplersOffersPlacingAgainAsARowAboveScanAgain() {
        let app = openRoom("Classroom 101", arguments: ["-uiTestingRoomCanComeBack"])
        let review = app.buttons["room.reviewButton"]
        XCTAssertTrue(review.waitUntilExists(timeout: 5))
        XCTAssertEqual(review.label, "Review in 3D")
        let place = app.buttons["room.annotateButton"]
        XCTAssertTrue(place.waitUntilExists(timeout: 5))
        XCTAssertEqual(place.label, "Place Samplers and Vents")
        let scanAgain = app.buttons["room.scanButton"]
        XCTAssertEqual(scanAgain.label, "Scan Again")
        XCTAssertLessThan(review.frame.maxY, place.frame.minY, "Review in 3D is the big button on top")
        XCTAssertLessThan(place.frame.minY, scanAgain.frame.minY, "Place is right above Scan Again")
        XCTAssertLessThan(place.frame.width, review.frame.width + 1)
        XCTAssertEqual(app.buttons.matching(identifier: "room.annotateButton").count, 1, "one way to place, not two")
        save("b85-room-with-samplers")
    }

    /// Before any sampler, Place stays the big button (today's layout).
    /// The owner, build 82: Place Samplers and Vents is always a row, even before a sampler is placed. Build 84:
    /// a scanned room has no big button at all ("I just wanted to have no big button"), Review in 3D first.
    func testAScannedRoomHasEveryActionAsARowWithReviewFirst() {
        let app = openRoom("HVAC Candidate Test Room", arguments: ["-seedHVACCandidates", "-uiTestingRoomCanComeBack"])
        let place = app.buttons["room.annotateButton"]
        XCTAssertTrue(place.waitUntilExists(timeout: 5))
        XCTAssertEqual(place.label, "Place Samplers and Vents")
        let review = app.buttons["room.reviewButton"]
        XCTAssertTrue(review.exists)
        XCTAssertLessThan(review.frame.maxY, place.frame.minY, "Review in 3D is the first row, Place below it")
        // Task b107: the list has one name everywhere.
        XCTAssertEqual(app.buttons["room.hvacCandidatesButton"].label, "Possible Vents")
        save("b85-room-without-samplers")
    }
}

/// Design batch B, points 1 and 3: the scan complete screen in three lines, and the guidance
/// before a scan in three lines with symbols (the harnesses, since the simulator cannot scan).
@MainActor
final class ScanScreensDesignUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["DESIGN_B_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    func testTheScanCompleteScreenInThreeLines() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-scanCompleteHarness", "-scanCompleteSmallFindings"]
        app.launch()
        let title = element("scan.completeTitle", in: app)
        XCTAssertTrue(title.waitUntilExists(timeout: 10))
        XCTAssertEqual(title.label, "Room Scanned")
        XCTAssertFalse(element("scan.lookingForVents", in: app).exists, "task b85: no spinner line")
        XCTAssertEqual(element("scan.continueButton", in: app).label, "Place Samplers and Vents")
        XCTAssertEqual(element("scan.completeCloseButton", in: app).label, "Later")
        let texts = app.staticTexts.allElementsBoundByIndex.map(\.label)
        for gone in ["Room geometry captured.", "Searching for possible HVAC features...", "Place samplers and vents now", "Looking for vents"] {
            XCTAssertFalse(texts.contains { $0.hasPrefix(gone) }, gone)
        }
        XCTAssertFalse(app.buttons["More"].exists, "the More control goes")
        save("design-b-scan-complete")
        app.openDetails("scan.moreNotices")
        XCTAssertTrue(element("scan.note", in: app).waitUntilExists(timeout: 5))
        save("design-b-scan-complete-notes")
    }

    func testTheGuidanceBeforeAScanInThreeLines() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-scanGuidanceHarness"]
        app.launch()
        let guidance = element("scan.guidanceText", in: app)
        XCTAssertTrue(guidance.waitUntilExists(timeout: 10))
        XCTAssertTrue(guidance.label.contains("Scan the room"), guidance.label)
        XCTAssertTrue(guidance.label.contains("Look up at the ceiling once"), guidance.label)
        XCTAssertFalse(guidance.label.contains("For best results"), guidance.label)
        XCTAssertTrue(element("scan.startButton", in: app).exists)
        save("design-b-scan-guidance")
    }
}
