import XCTest

/// Task 36: a vent placed by hand where the app saw a candidate (shown or not) is offered that
/// candidate's picture and size. Taking it keeps the answer as confirmed.
@MainActor
final class HVACSeenCandidateUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func attachScreenshot(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Opens Settings, the answers screen, reads the "Confirmed" count, and goes back to the projects.
    private func confirmedCount(in app: XCUIApplication, screenshot: String? = nil) -> Int {
        let settings = element("projects.settingsButton", in: app)
        XCTAssertTrue(settings.waitUntilExists(timeout: 10))
        settings.tap()
        // Design batch E: the learned answers are in Settings, Diagnostics.
        element("settings.diagnosticsLink", in: app).tap()
        let link = app.developerRow("settings.hvacAnswersLink")
        XCTAssertTrue(link.waitUntilExists(timeout: 5))
        link.tap()
        let row = element("hvacAnswers.count.Confirmed", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        sleep(1)
        let count = Int(row.value as? String ?? "") ?? -1
        if let screenshot { attachScreenshot(screenshot, of: app) }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let done = app.navigationBars.buttons["Done"]
        if done.waitUntilExists(timeout: 2) { done.tap() } else { app.navigationBars.buttons.element(boundBy: 0).tap() }
        return count
    }

    func testAVentPlacedWhereTheAppSawOneIsOfferedItsPictureAndSize() {
        let app = XCUIApplication()
        // A store on disk: the in-memory store cannot hand back the saved candidate pictures.
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-reviewPlacementProbes", "-uiTestingShowsDeveloper"]
        app.launch()
        XCTAssertTrue(element("projects.card.Demo Classroom", in: app).waitUntilExists(timeout: 10))
        let before = confirmedCount(in: app)
        XCTAssertGreaterThanOrEqual(before, 0)

        element("projects.card.Demo Classroom", in: app).tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitUntilExists(timeout: 5))
        review.tap()
        element("review.add", in: app).tap()
        let hvac = element("review.add.hvac", in: app)
        XCTAssertTrue(hvac.waitUntilExists(timeout: 5))
        hvac.tap()
        // Design D: the menu asks the three answers; the exhaust is chosen under More in the form.
        let goesIn = app.buttons["Air goes in"]
        XCTAssertTrue(goesIn.waitUntilExists(timeout: 5))
        goesIn.tap()
        element("review.debug.lookUpFromInside", in: app).tap()
        let probe = element("review.probe.ceiling", in: app)
        XCTAssertTrue(probe.waitUntilExists(timeout: 5))
        probe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        element("review.place.confirm", in: app).tap()

        let more = element("review.place.hvac.more", in: app)
        XCTAssertTrue(more.waitUntilExists(timeout: 10))
        more.tap()
        let exhaust = element("review.place.hvac.moreTypes", in: app).buttons["Exhaust Air"]
        XCTAssertTrue(exhaust.waitUntilExists(timeout: 5))
        exhaust.tap()
        let use = element("review.place.hvac.seen.use", in: app)
        XCTAssertTrue(use.waitUntilExists(timeout: 10), "the form offers what the app saw here")
        XCTAssertTrue(app.staticTexts["The app saw this here. Use its picture and size?"].exists)
        XCTAssertTrue(element("review.place.hvac.seen.picture", in: app).exists, "with the picture the app took")
        attachScreenshot("t36-review-seen-offer", of: app)
        use.tap()
        XCTAssertTrue(app.staticTexts["The app's picture and size are used."].waitUntilExists(timeout: 5))
        attachScreenshot("t36-review-seen-used", of: app)
        let save = element("review.place.hvac.save", in: app)
        XCTAssertTrue(save.waitUntilExists(timeout: 5))
        save.tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 10), "the saved vent is selected")
        sleep(1)
        attachScreenshot("t36-review-seen-saved", of: app)

        for _ in 0..<4 {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if element("projects.settingsButton", in: app).exists { break }
            if back.exists { back.tap() }
            sleep(1)
        }
        let after = confirmedCount(in: app, screenshot: "t36-settings-confirmed")
        XCTAssertEqual(after, before + 1, "taking what the app saw is a confirmed answer")
    }
}
