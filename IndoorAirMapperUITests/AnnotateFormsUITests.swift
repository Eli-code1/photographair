import XCTest

/// Every sheet, dialog, and alert of the live annotation screen, opened through the real
/// `AnnotateScreen` in the DEBUG form harness (`-annotateFormHarness`, fake hits, throwaway
/// in-memory store). The placement forms crashed on the iPad on Cancel and on Save
/// (2026-09-27) because nothing had ever presented them in a test.
@MainActor
final class AnnotateFormsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-annotateFormHarness"]
        app.launch()
        XCTAssertTrue(element("harness.samplerForm").waitForExistence(timeout: 15))
    }

    // MARK: Helpers

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func readout() -> [String: String] {
        let text = element("harness.readout").label
        var values: [String: String] = [:]
        for pair in text.split(separator: " ") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { values[String(parts[0])] = String(parts[1]) }
        }
        return values
    }

    private func count(_ key: String) -> Int {
        Int(readout()[key] ?? "") ?? -1
    }

    private func assertAppAlive(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, "the app is no longer running", file: file, line: line)
        XCTAssertTrue(element("harness.readout").waitForExistence(timeout: 5), file: file, line: line)
    }

    private func waitForSheetGone(_ fieldIdentifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = element(fieldIdentifier)
        let gone = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: gone, object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed, "\(fieldIdentifier) is still on screen", file: file, line: line)
        assertAppAlive(file: file, line: line)
        XCTAssertEqual(readout()["sheet"], "none", file: file, line: line)
    }

    private func open(_ harnessButton: String, field: String) {
        element(harnessButton).tap()
        XCTAssertTrue(element(field).waitForExistence(timeout: 10), "\(field) did not appear")
    }

    private func type(_ text: String, into identifier: String) {
        let field = element(identifier)
        field.tap()
        field.typeText(text)
    }

    /// Dismisses a confirmation dialog without choosing: a Cancel button on iPhone-style
    /// presentation, a tap outside the popover on iPad.
    private func dismissDialog() {
        let cancel = app.buttons["Cancel"]
        if cancel.exists && cancel.isHittable {
            cancel.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.12)).tap()
        }
    }

    // MARK: Placement forms: Cancel, Save, repeated Cancel, typing then Cancel

    private let forms: [(button: String, field: String)] = [
        ("harness.samplerForm", "annotate.sampler.samplerID"),
        ("harness.hvacForm", "annotate.hvac.notes"),
        ("harness.referencePointForm", "annotate.referencePoint.label"),
        ("harness.photoForm", "annotate.photo.note"),
    ]

    func testEveryPlacementFormCancelsWithoutCrashing() {
        for form in forms {
            open(form.button, field: form.field)
            element("annotate.form.cancel").tap()
            waitForSheetGone(form.field)
        }
    }

    func testEveryPlacementFormCancelsFiveTimesInARow() {
        for form in forms {
            for _ in 0..<5 {
                open(form.button, field: form.field)
                element("annotate.form.cancel").tap()
                waitForSheetGone(form.field)
            }
        }
    }

    func testTypingThenCancelingAtOnceDoesNotCrash() {
        for form in forms {
            open(form.button, field: form.field)
            type("X", into: form.field)
            element("annotate.form.cancel").tap()
            waitForSheetGone(form.field)
        }
    }

    func testSamplerFormSaves() {
        let before = count("samplers")
        open("harness.samplerForm", field: "annotate.sampler.samplerID")
        type("UI-001", into: "annotate.sampler.samplerID")
        element("annotate.sampler.save").tap()
        waitForSheetGone("annotate.sampler.samplerID")
        XCTAssertEqual(count("samplers"), before + 1)
        XCTAssertTrue(readout()["samplerIDs"]?.contains("UI-001") ?? false)
    }

    func testHVACFormSaves() {
        let before = count("hvac")
        open("harness.hvacForm", field: "annotate.hvac.notes")
        type("vent note", into: "annotate.hvac.notes")
        element("annotate.hvac.save").tap()
        waitForSheetGone("annotate.hvac.notes")
        XCTAssertEqual(count("hvac"), before + 1)
    }

    func testReferencePointFormSaves() {
        let before = count("referencePoints")
        open("harness.referencePointForm", field: "annotate.referencePoint.label")
        type("Door frame", into: "annotate.referencePoint.label")
        element("annotate.referencePoint.save").tap()
        waitForSheetGone("annotate.referencePoint.label")
        XCTAssertEqual(count("referencePoints"), before + 1)
    }

    func testPhotoFormSaves() {
        let before = count("photos")
        open("harness.photoForm", field: "annotate.photo.note")
        type("overview", into: "annotate.photo.note")
        element("annotate.photo.save").tap()
        waitForSheetGone("annotate.photo.note")
        XCTAssertEqual(count("photos"), before + 1)
    }

    // MARK: Edit sheets

    func testEditSheetsCancel() {
        for button in ["harness.editSampler", "harness.editHVAC"] {
            element(button).tap()
            XCTAssertTrue(element("review.edit.save").waitForExistence(timeout: 10))
            app.navigationBars.buttons["Cancel"].tap()
            waitForSheetGone("review.edit.save")
        }
    }

    func testEditSamplerNotesSave() {
        element("harness.editSampler").tap()
        XCTAssertTrue(element("review.edit.notes").waitForExistence(timeout: 10))
        type(" edited", into: "review.edit.notes")
        element("review.edit.save").tap()
        waitForSheetGone("review.edit.save")
        XCTAssertTrue(readout()["notes"]?.contains("edited") ?? false, readout().description)
    }

    // MARK: Dialogs, the candidate review, the lost frame, the alert

    func testHVACTypeChooserDismissesAndChooses() {
        element("harness.hvacTypes").tap()
        XCTAssertTrue(app.buttons["Supply"].waitForExistence(timeout: 5))
        dismissDialog()
        assertAppAlive()
        element("harness.hvacTypes").tap()
        XCTAssertTrue(app.buttons["Supply"].waitForExistence(timeout: 5))
        app.buttons["Supply"].tap()
        assertAppAlive()
        XCTAssertEqual(readout()["mode"], "busy")
        XCTAssertTrue(element("annotate.hint").waitForExistence(timeout: 5))
    }

    func testDeleteAsksFirstThenDeletes() {
        let before = count("samplers")
        element("harness.selectSampler").tap()
        XCTAssertTrue(element("annotate.selection.delete").waitForExistence(timeout: 5))
        element("annotate.selection.delete").tap()
        XCTAssertTrue(element("annotate.selection.confirmDelete").waitForExistence(timeout: 5))
        dismissDialog()
        assertAppAlive()
        XCTAssertEqual(count("samplers"), before)

        element("annotate.selection.delete").tap()
        XCTAssertTrue(element("annotate.selection.confirmDelete").waitForExistence(timeout: 5))
        element("annotate.selection.confirmDelete").tap()
        assertAppAlive()
        let deadline = Date().addingTimeInterval(10)
        while count("samplers") != before - 1, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(count("samplers"), before - 1)
    }

    func testCandidateReviewClosesAndAddManuallyStartsPlacement() {
        element("harness.candidates").tap()
        XCTAssertTrue(element("hvacReview.closeButton").waitForExistence(timeout: 10))
        element("hvacReview.closeButton").tap()
        waitForSheetGone("hvacReview.closeButton")

        element("harness.candidates").tap()
        let add = element("hvacReview.addFeatureButton").waitForExistence(timeout: 10) ? element("hvacReview.addFeatureButton") : element("hvacReview.addMissedFeatureButton")
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        waitForSheetGone("hvacReview.closeButton")
        XCTAssertTrue(app.buttons["Supply"].waitForExistence(timeout: 5), "the HVAC type choice did not appear after Add")
        dismissDialog()
        assertAppAlive()
    }

    // MARK: Saving is obvious

    /// Written to TEST_RUNNER_ANNOTATE_SCREENSHOT_DIR when that is set, for the report.
    private func saveScreenshot(_ name: String) {
        guard let directory = ProcessInfo.processInfo.environment["ANNOTATE_SCREENSHOT_DIR"] else { return }
        let url = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    private func assertSavedConfirmation(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let confirmation = element("annotate.savedConfirmation")
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), "no saved confirmation", file: file, line: line)
        XCTAssertTrue(confirmation.label.contains(text), confirmation.label, file: file, line: line)
    }

    func testDoneButtonAutosaveNoteAndCounts() {
        XCTAssertTrue(element("annotate.done").exists)
        XCTAssertEqual(element("annotate.done").label, "Done")
        XCTAssertFalse(app.buttons["Close"].exists)
        XCTAssertEqual(element("annotate.autosaveNote").label, "Everything is saved automatically.")
        let counts = element("annotate.counts").label
        XCTAssertTrue(counts.contains("sampler") && counts.contains("vent") && counts.contains("photo"), counts)
        saveScreenshot("annotate-done-button")
    }

    func testSavedConfirmationNamesTheSamplerThenGoesAway() {
        let before = element("annotate.counts").label
        element("harness.saveSamplerNow").tap()
        assertSavedConfirmation("Saved: Apollo A-01")
        saveScreenshot("annotate-saved-confirmation")
        XCTAssertNotEqual(element("annotate.counts").label, before, "counts did not update")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element("annotate.savedConfirmation"))
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed, "the confirmation did not go away by itself")
    }

    func testSavedConfirmationAfterEachKindOfSave() {
        open("harness.hvacForm", field: "annotate.hvac.notes")
        element("annotate.hvac.save").tap()
        assertSavedConfirmation("Saved: supply vent")
        open("harness.referencePointForm", field: "annotate.referencePoint.label")
        type("Door frame", into: "annotate.referencePoint.label")
        element("annotate.referencePoint.save").tap()
        assertSavedConfirmation("Saved: reference point Door frame")
        open("harness.photoForm", field: "annotate.photo.note")
        element("annotate.photo.save").tap()
        assertSavedConfirmation("Saved: photo")
        open("harness.samplerForm", field: "annotate.sampler.samplerID")
        type("UI-002", into: "annotate.sampler.samplerID")
        element("annotate.sampler.save").tap()
        assertSavedConfirmation("UI-002")
    }

    func testDoneClosesWithoutPausingTheSession() {
        element("annotate.done").tap()
        assertAppAlive()
        XCTAssertTrue(readout()["events"]?.contains("done") ?? false)
        XCTAssertEqual(readout()["closeActions"], "stopCandidateDetection")
        XCTAssertEqual(readout()["sessionPaused"], "false")
    }

    // MARK: Frame not verified

    func testUnverifiedFrameHidesMarkersDisablesToolsAndStoresNoPhotoPose() {
        XCTAssertEqual(readout()["markersShown"], "true")
        XCTAssertEqual(readout()["samplerTool"], "true")
        element("harness.frameUnverified").tap()
        let hidden = NSPredicate { _, _ in self.readout()["markersShown"] == "false" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hidden, object: nil)], timeout: 5), .completed)
        XCTAssertEqual(readout()["samplerTool"], "false")
        XCTAssertFalse(element("annotate.tool.sampler").isEnabled)
        XCTAssertTrue(element("annotate.status").label.contains("Checking the iPad's position"))
        element("harness.photoForm").tap()
        XCTAssertTrue(element("annotate.photo.note").waitForExistence(timeout: 10))
        XCTAssertEqual(readout()["photoPose"], "nil")
        element("annotate.form.cancel").tap()
        waitForSheetGone("annotate.photo.note")
    }

    func testTryAgainCallsPrepareOnceAndMarkersReturn() {
        let callsBefore = Int(readout()["prepareCalls"] ?? "") ?? -1
        element("harness.frameUnverified").tap()
        let retry = element("annotate.retryWorldFrame")
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        retry.tap()
        let returned = NSPredicate { _, _ in self.readout()["markersShown"] == "true" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: returned, object: nil)], timeout: 5), .completed, "markers did not come back")
        XCTAssertEqual(Int(readout()["prepareCalls"] ?? ""), callsBefore + 1)
        XCTAssertEqual(readout()["samplerTool"], "true")
    }

    func testVerifyingShowsProgressAndGivingUpOffersTheReview() {
        element("harness.frameVerifying").tap()
        XCTAssertTrue(element("annotate.frameProgress").waitForExistence(timeout: 5))
        XCTAssertFalse(element("annotate.retryWorldFrame").exists)
        element("harness.frameGaveUp").tap()
        let review = element("annotate.openReview")
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertEqual(review.label, "Open 3D Review")
        XCTAssertFalse(element("annotate.retryWorldFrame").exists)
        review.tap()
        assertAppAlive()
        XCTAssertTrue(readout()["events"]?.contains("openReview") ?? false)
    }

    func testMessageAlertDismisses() {
        element("harness.alert").tap()
        let ok = app.alerts.buttons["OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 5))
        ok.tap()
        assertAppAlive()
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }
}
