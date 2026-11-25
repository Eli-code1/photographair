import XCTest

/// Task 33: a rejected candidate is remembered by the room, and the answer is kept for learning.
@MainActor
final class HVACCandidateAnswersUITests: XCTestCase {
    private let ceilingVentA = "B3D13A10-0000-4000-8000-000000000050"

    override func setUp() {
        continueAfterFailure = false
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

    private func openCandidates(_ app: XCUIApplication) {
        let candidates = element("room.hvacCandidatesButton", in: app)
        XCTAssertTrue(candidates.waitUntilExists(timeout: 10))
        candidates.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", "Possible Vents")).firstMatch.waitUntilExists(timeout: 10))
    }

    func testARejectedCandidateComesBackAsRejectedBeforeAndCanBeBroughtBack() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingShowsDeveloper"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        openCandidates(app)
        XCTAssertTrue(app.navigationBars["Possible Vents (3)"].waitUntilExists(timeout: 10))

        XCTAssertTrue(app.buttons["hvacReview.picture.1"].exists)
        element("hvacReview.reject.\(ceilingVentA)", in: app).tap()
        XCTAssertTrue(app.navigationBars["Possible Vents (2)"].waitUntilExists(timeout: 10))
        XCTAssertTrue(app.buttons["hvacReview.picture.1"].exists, "the crossed-out picture stays in its row")
        XCTAssertTrue(element("hvacReview.notAVentCross.1", in: app).exists)

        // Leave the screen and come back.
        element("hvacReview.closeButton", in: app).tap()
        openCandidates(app)
        XCTAssertTrue(app.navigationBars["Possible Vents (2)"].waitUntilExists(timeout: 10), "not offered as new")
        let lessLikely = element("hvacReview.lessLikely", in: app)
        XCTAssertTrue(lessLikely.waitUntilExists(timeout: 5))
        lessLikely.tap()
        let note = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Rejected before")).firstMatch
        XCTAssertTrue(note.waitUntilExists(timeout: 5), "listed under Less likely as Rejected before")
        // Found by its title: inside the "Less likely" group the row's identifiers are not all exposed.
        let bringBack = app.buttons["Bring Back"]
        XCTAssertTrue(bringBack.waitUntilExists(timeout: 5), "can be brought back")
        let prefix = NSPredicate(format: "identifier BEGINSWITH %@", "hvacReview.notAVentCross.")
        let cross = app.descendants(matching: .any).matching(prefix).firstMatch
        XCTAssertTrue(cross.exists, "the rejection still has its cross")
        let number = try XCTUnwrap(cross.identifier.split(separator: ".").last)
        let picture = app.buttons["hvacReview.picture.\(number)"]
        let showInRoom = app.buttons["hvacReview.showInRoom.\(number)"]
        XCTAssertTrue(picture.exists, "the saved crop is still tappable after reopening")
        XCTAssertEqual(showInRoom.label, "Show in Room")
        if app.frame.width >= 700 {
            XCTAssertEqual(bringBack.frame.midY, showInRoom.frame.midY, accuracy: 1)
        }
        attachScreenshot("t33-rejected-before", of: app)

        bringBack.tap()
        XCTAssertTrue(app.navigationBars["Possible Vents (3)"].waitUntilExists(timeout: 10), "offered again")
        XCTAssertTrue(element("hvacReview.reject.\(ceilingVentA)", in: app).waitUntilExists(timeout: 5))
        attachScreenshot("t33-brought-back", of: app)

        // The answer was kept, and Bring Back was kept too: Settings shows what the file holds.
        element("hvacReview.closeButton", in: app).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let settings = element("projects.settingsButton", in: app)
        XCTAssertTrue(settings.waitUntilExists(timeout: 10))
        settings.tap()
        // Design batch E: the learned answers are in Settings, Diagnostics.
        app.openDiagnosticsFromSettings()
        let answers = app.developerRow("settings.hvacAnswersLink")
        XCTAssertTrue(answers.waitUntilExists(timeout: 5))
        answers.tap()
        XCTAssertTrue(app.navigationBars["What the app learned from your answers"].waitUntilExists(timeout: 5))
        // Audit TEST-11: the numbers, not any element with the word. The rejection and its taking back are both in the
        // file, and a rejection taken back counts as no answer, so the Rejected row reads 0.
        let file = element("hvacAnswers.debug.file", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "value == 'rejected=1 takenBack=1'"), on: file, timeout: 5), "the file: \(file.value ?? "nothing")")
        let rejectedCount = element("hvacAnswers.count.Rejected", in: app)
        XCTAssertTrue(rejectedCount.waitUntilExists(timeout: 5))
        XCTAssertEqual(rejectedCount.value as? String, "0", "brought back, so it counts as no answer")
        attachScreenshot("t33-settings", of: app)
    }
}
