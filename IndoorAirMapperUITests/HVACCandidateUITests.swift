import XCTest

/// The HVAC candidate review screen (spec §34 to §36, §139). Nothing is detected in the simulator,
/// so the three fixture candidates are seeded with `-seedHVACCandidates`.
@MainActor
final class HVACCandidateUITests: XCTestCase {
    private let ceilingVentA = "B3D13A10-0000-4000-8000-000000000050"
    private let ceilingVentB = "B3D13A10-0000-4000-8000-000000000051"

    override func setUp() {
        continueAfterFailure = false
    }

    private func openReview(seedingCandidates: Bool, suspectAlignment: Bool = false, failingConfirm: Bool = false, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"]
            + (seedingCandidates ? ["-seedHVACCandidates"] : [])
            + (suspectAlignment ? ["-seedSuspectAlignment"] : [])
            + (failingConfirm ? ["-forceHVACConfirmFailure"] : [])
            + arguments
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.\(seedingCandidates ? "HVAC Candidate Test Room" : "Classroom 101")", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 5))
        room.tap()
        let candidatesButton = element("room.hvacCandidatesButton", in: app)
        XCTAssertTrue(candidatesButton.waitUntilExists(timeout: 5))
        candidatesButton.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", "Possible Vents")).firstMatch.waitUntilExists(timeout: 5))
        return app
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

    /// Task b113, fix round 1: pictures of the list in dark (the grey buttons must read clearly) and with large text
    /// (no button squeezed into a wrap), with one row under Others so Bring Back shows too.
    func testPicturesOfTheListInDarkAndWithLargeText() {
        addTeardownBlock { XCUIDevice.shared.appearance = .light }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let looks: [(name: String, appearance: XCUIDevice.Appearance, arguments: [String])] = [
            ("dark", .dark, []),
            ("large-text", .light, ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        ]
        for look in looks {
            XCUIDevice.shared.appearance = look.appearance
            let app = openReview(seedingCandidates: true, arguments: ["-seedRejectedCandidate"] + look.arguments)
            XCTAssertTrue(app.navigationBars["Possible Vents (2)"].waitUntilExists(timeout: 5), "one of the three is under Others")
            attachScreenshot("review-list-\(device)-\(look.name)-1-top", of: app)
            let others = element("hvacReview.lessLikely", in: app)
            // With large text on an iPhone the list is made as it scrolls: Others is further down.
            var swipes = 0
            while !others.waitUntilExists(timeout: 2), swipes < 4 {
                app.swipeUp()
                swipes += 1
            }
            XCTAssertTrue(others.exists, "no Others row")
            others.tap()
            // With large text the row under Others is below the screen.
            if look.name == "large-text" { app.swipeUp() }
            XCTAssertTrue(app.buttons["Bring Back"].waitUntilExists(timeout: 5))
            attachScreenshot("review-list-\(device)-\(look.name)-2-others-open", of: app)
            app.terminate()
        }
    }

    /// The seeded candidates are listed with their place and size and no confidence; one is confirmed
    /// as a supply and another rejected; Add Missed is still next to the one left. (Three tests until
    /// build 83, one after the other on one launch.)
    func testSeededCandidatesAreListedConfirmedRejectedAndAMissedOneCanBeAdded() {
        let app = openReview(seedingCandidates: true)
        XCTAssertTrue(app.navigationBars["Possible Vents (3)"].waitUntilExists(timeout: 5))
        // Task b80 (item 14): "Ceiling, 61 × 61 cm", the one spelling of a size. Design A: no word of confidence. The test room has the demo geometry.
        XCTAssertTrue(app.staticTexts["Ceiling, 61 × 61 cm"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", ", 84 × 25 cm")).firstMatch.exists)
        let confidence = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["Likely", "Possible", "Unlikely"])).firstMatch
        XCTAssertFalse(confidence.exists, "design A: no confidence on the list")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "%")).firstMatch.exists)
        XCTAssertTrue(element("hvacReview.addMissedFeatureButton", in: app).exists)
        attachScreenshot("hvac-review-candidates", of: app)

        // Confirm as a supply, then reject another.
        let confirm = element("hvacReview.confirm.\(ceilingVentA)", in: app)
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5))
        confirm.tap()

        // Task 66: the type is one picture question; "Air comes out" is a supply.
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitUntilExists(timeout: 5))
        // A square ceiling vent opens with Air comes out suggested, so choose the other way first.
        element("hvacConfirm.answer.airGoesIn", in: app).tap()
        XCTAssertTrue(element("hvacConfirm.direction.current", in: app).waitUntilGone(timeout: 5), "asked only for supplies")
        element("hvacConfirm.answer.airComesOut", in: app).tap()
        XCTAssertTrue(element("hvacConfirm.direction.current", in: app).waitUntilExists(timeout: 5))
        // The choices are further down the sheet: short drags without momentum until the row is on screen.
        let allSides = element("hvacConfirm.direction.toAllSides", in: app)
        for _ in 0..<8 {
            guard !(allSides.exists && allSides.isHittable) else { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        allSides.tap()
        attachScreenshot("hvac-confirm-supply", of: app)
        element("hvacConfirm.saveButton", in: app).tap()

        XCTAssertTrue(app.navigationBars["Possible Vents (2)"].waitUntilExists(timeout: 5))
        XCTAssertFalse(element("hvacReview.confirm.\(ceilingVentA)", in: app).exists)

        element("hvacReview.reject.\(ceilingVentB)", in: app).tap()
        XCTAssertTrue(app.navigationBars["Possible Vents (1)"].waitUntilExists(timeout: 5))
        XCTAssertFalse(element("hvacReview.reject.\(ceilingVentB)", in: app).exists)
        attachScreenshot("hvac-review-after-decisions", of: app)

        // Add Missed, next to the candidates.
        let addMissed = element("hvacReview.addMissedFeatureButton", in: app)
        XCTAssertTrue(addMissed.waitUntilExists(timeout: 5), "add missed: the button")
        addMissed.tap()
        // Task 103 (the owner): Add a Vent opens Review in 3D for the room, not a message.
        XCTAssertTrue(element("review.resetButton", in: app).waitUntilExists(timeout: 10), "add missed: Review in 3D")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no message")
    }

    /// Spec §139 text verbatim, and the manual fallback is always offered (spec §36).
    func testEmptyStateOffersManualPlacement() {
        let app = openReview(seedingCandidates: false)
        XCTAssertTrue(app.navigationBars["Possible Vents (0)"].waitUntilExists(timeout: 5))
        XCTAssertTrue(element("hvacReview.emptyState", in: app).exists)
        XCTAssertTrue(app.staticTexts["No vents were found."].exists)
        XCTAssertTrue(app.staticTexts["You can add them by hand."].exists)
        attachScreenshot("hvac-review-empty", of: app)

        // Task 103 (the owner: "the add a vent button in the possible vents screen should redirect to the review in 3D
        // page"): until build 97 it showed "Add a Vent by Hand" with one OK, which read as an error. Now Review in 3D
        // opens for the room, already placing a vent, and Back leads to the room screen.
        element("hvacReview.addFeatureButton", in: app).tap()
        XCTAssertTrue(element("review.resetButton", in: app).waitUntilExists(timeout: 10), "Review in 3D shows")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no message")
        XCTAssertTrue(element("review.place.cancel", in: app).waitUntilExists(timeout: 5), "ready to place a vent")
        attachScreenshot("hvac-review-add-a-vent-opens-review", of: app)
        element("review.place.cancel", in: app).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element("room.reviewButton", in: app).waitUntilExists(timeout: 5), "Back leads to the room screen")
    }

    /// A scan whose room model may not line up (and no "Continue Anyway"): warning, no Confirm, Reject still works.
    func testSuspectAlignmentShowsWarningAndDisablesConfirm() {
        let app = openReview(seedingCandidates: true, suspectAlignment: true)
        let warning = app.staticTexts["The room model may not line up with the camera view, so the possible vents from this scan may sit in the wrong place."]
        XCTAssertTrue(warning.waitUntilExists(timeout: 5))
        XCTAssertFalse(app.buttons["hvacReview.confirm.\(ceilingVentA)"].isEnabled)
        XCTAssertTrue(app.buttons["hvacReview.reject.\(ceilingVentA)"].isEnabled)
        attachScreenshot("hvac-review-suspect-alignment", of: app)
    }

    /// A failed save is shown inside the confirm sheet, and the candidate stays listed exactly once.
    func testFailedConfirmShowsTheErrorInTheSheetAndKeepsTheCandidate() {
        let app = openReview(seedingCandidates: true, failingConfirm: true)
        let confirm = element("hvacReview.confirm.\(ceilingVentA)", in: app)
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitUntilExists(timeout: 5))
        element("hvacConfirm.saveButton", in: app).tap()

        let error = element("hvacConfirm.error", in: app)
        XCTAssertTrue(error.waitUntilExists(timeout: 5))
        let message = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "save that change")).firstMatch
        XCTAssertTrue(message.exists, "the save failure text is shown inside the sheet")
        attachScreenshot("hvac-confirm-failed", of: app)

        element("hvacConfirm.cancelButton", in: app).tap()
        XCTAssertTrue(app.navigationBars["Possible Vents (3)"].waitUntilExists(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "hvacReview.confirm.\(ceilingVentA)").count, 1)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }
}
