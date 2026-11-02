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
        app.launchArguments = ["-annotateFormHarness", "-uiTestingSlowConfirmation"]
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
        if !element(field).waitForExistence(timeout: 6) {
            // A sheet asked for while the last one was still sliding away can be dropped by
            // SwiftUI; the harness button is simply tapped again.
            element(harnessButton).tap()
        }
        XCTAssertTrue(element(field).waitForExistence(timeout: 10), "\(field) did not appear")
    }

    /// Form rows below the fold are not in the hierarchy until scrolled to. Task 85: slow drags,
    /// up and then down; a flick shot an iPhone's form past the row.
    private func scrollTo(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(identifier)
        app.scrollGently(to: target, in: app)
        XCTAssertTrue(target.exists, "\(identifier) not found", file: file, line: line)
    }

    private func type(_ text: String, into identifier: String) {
        let field = element(identifier)
        focus(field)
        field.typeText(text)
    }

    /// Task 85: on an iPhone a tap on a field of a sheet still sliding in can miss it, and typing
    /// then fails for want of the keyboard. The tap is repeated until the field has it.
    private func focus(_ field: XCUIElement) {
        for _ in 0..<3 {
            field.tap()
            let deadline = Date().addingTimeInterval(1.5)
            while Date() < deadline {
                if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
        }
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

    func testPhotoFormSaves() {
        let before = count("photos")
        open("harness.photoForm", field: "annotate.photo.note")
        // Design batch E (review D, H11): the form shows the photo.
        XCTAssertTrue(element("annotate.photo.picture").exists, "the photo is not shown")
        saveScreenshot("design-e-photo-form")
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
            // Xcode 27.1: a tap while the sheet still slides in is dropped; wait until Cancel takes taps.
            let cancel = element("review.edit.cancel")
            expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: cancel)
            waitForExpectations(timeout: 10)
            cancel.tap()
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
        XCTAssertTrue(app.buttons["Air comes out"].waitForExistence(timeout: 5))
        dismissDialog()
        assertAppAlive()
        element("harness.hvacTypes").tap()
        XCTAssertTrue(app.buttons["Air comes out"].waitForExistence(timeout: 5))
        app.buttons["Air comes out"].firstMatch.tap()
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
        XCTAssertTrue(app.buttons["Air comes out"].waitForExistence(timeout: 5), "the type choice did not appear after Add")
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

    /// Waits for the confirmation with this text in one query: it goes away by itself after
    /// 2 s, so reading its label in a second step can find it already gone.
    private func assertSavedConfirmation(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let confirmation = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'annotate.savedConfirmation' AND label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), "no saved confirmation with \(text)", file: file, line: line)
    }

    func testDoneButtonAutosaveNoteAndCounts() {
        XCTAssertTrue(element("annotate.done").exists)
        XCTAssertEqual(element("annotate.done").label, "Done")
        XCTAssertFalse(app.buttons["Close"].exists)
        // Design D (review D, G3): no standing "saved automatically" line, the counts stay.
        XCTAssertFalse(element("annotate.autosaveNote").exists)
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
        // Task 85: each sheet is gone before the next is asked for. On an iPhone a sheet slides
        // out longer, and a form asked for meanwhile was dropped.
        waitForSheetGone("annotate.hvac.save")
        open("harness.photoForm", field: "annotate.photo.note")
        element("annotate.photo.save").tap()
        assertSavedConfirmation("Saved: photo")
        waitForSheetGone("annotate.photo.save")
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
        XCTAssertEqual(review.label, "Open Review in 3D")
        XCTAssertFalse(element("annotate.retryWorldFrame").exists)
        review.tap()
        assertAppAlive()
        XCTAssertTrue(readout()["events"]?.contains("openReview") ?? false)
    }

    // MARK: Every position path: refused when the frame is lost after aiming, written otherwise

    private func waitFor(_ key: String, _ value: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while readout()[key] != value, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertEqual(readout()[key], value, key, file: file, line: line)
    }

    /// The form stays open, shows why, keeps what was typed, and nothing is written.
    private func assertRefusedInForm(field: String, save: String, countKey: String, before: Int, typed: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        element("harness.frameUnverified").tap()
        element(save).tap()
        XCTAssertTrue(element("annotate.form.refusal").waitForExistence(timeout: 5), "no reason shown in the form", file: file, line: line)
        XCTAssertTrue(element(field).exists, "the form closed", file: file, line: line)
        if let typed { XCTAssertTrue(((element(field).value as? String) ?? "").contains(typed), "typed text lost", file: file, line: line) }
        XCTAssertEqual(count(countKey), before, "something was written", file: file, line: line)
        XCTAssertFalse(element("annotate.savedConfirmation").exists, file: file, line: line)
    }

    func testSamplerRefusedWhenTheFrameIsLostAfterAiming() {
        let before = count("samplers")
        open("harness.samplerForm", field: "annotate.sampler.samplerID")
        type("R-1", into: "annotate.sampler.samplerID")
        assertRefusedInForm(field: "annotate.sampler.samplerID", save: "annotate.sampler.save", countKey: "samplers", before: before, typed: "R-1")
    }

    func testVentRefusedWhenTheFrameIsLostAfterAiming() {
        let before = count("hvac")
        open("harness.hvacForm", field: "annotate.hvac.notes")
        type("n", into: "annotate.hvac.notes")
        assertRefusedInForm(field: "annotate.hvac.notes", save: "annotate.hvac.save", countKey: "hvac", before: before, typed: "n")
    }

    /// Design D: "Measure by corners" is with the sliders, under the size row's Change.
    private func openMeasureByCorners() {
        if !element("annotate.hvac.measureByCorners").exists {
            scrollTo("annotate.hvac.size.change")
            element("annotate.hvac.size.change").tap()
        }
        scrollTo("annotate.hvac.measureByCorners")
        element("annotate.hvac.measureByCorners").tap()
    }

    private func measureVentSize() {
        open("harness.hvacForm", field: "annotate.hvac.notes")
        openMeasureByCorners()
        for _ in 0..<3 {
            XCTAssertTrue(element("annotate.place").waitForExistence(timeout: 5))
            element("annotate.place").tap()
        }
        XCTAssertTrue(element("annotate.hvac.notes").waitForExistence(timeout: 10), "the vent form did not come back after the size step")
    }

    func testMeasuredVentRefusedWhenTheFrameIsLostAfterMeasuring() {
        let before = count("hvac")
        measureVentSize()
        assertRefusedInForm(field: "annotate.hvac.save", save: "annotate.hvac.save", countKey: "hvac", before: before)
    }

    func testMeasuredVentSavesWithItsSizeWhileVerified() {
        let before = count("hvacSized")
        measureVentSize()
        element("annotate.hvac.save").tap()
        waitForSheetGone("annotate.hvac.notes")
        XCTAssertEqual(count("hvacSized"), before + 1)
    }

    /// Verified, lost, verified again between two corners: the corners may be in different
    /// frames. The vent form comes back with the reason, and what was typed is kept.
    func testVentCornerRefusedAfterTheFrameWasLostInBetween() {
        open("harness.hvacForm", field: "annotate.hvac.notes")
        type("keep me", into: "annotate.hvac.notes")
        openMeasureByCorners()
        XCTAssertTrue(element("annotate.place").waitForExistence(timeout: 5))
        element("annotate.place").tap()
        element("harness.frameUnverified").tap()
        element("harness.frameVerified").tap()
        waitFor("markersShown", "true")
        element("annotate.place").tap()
        XCTAssertTrue(element("annotate.form.refusal").waitForExistence(timeout: 5), "no refusal after the frame changed")
        XCTAssertTrue(element("annotate.form.refusal").label.contains("(what you typed is kept)"))
        // The notes row may be scrolled out of the hierarchy; the form's own value is read instead.
        XCTAssertEqual(readout()["pendingNotes"], "keep_me")
    }

    /// After a refusal, Aim Again takes a new position and keeps what was typed; Save then writes.
    func testAimAgainKeepsWhatWasTypedAndSaves() {
        let before = count("samplers")
        open("harness.samplerForm", field: "annotate.sampler.samplerID")
        type("AIM-1", into: "annotate.sampler.samplerID")
        assertRefusedInForm(field: "annotate.sampler.samplerID", save: "annotate.sampler.save", countKey: "samplers", before: before, typed: "AIM-1")
        element("harness.frameVerified").tap()
        waitFor("markersShown", "true")
        element("annotate.form.aimAgain").tap()
        XCTAssertTrue(element("annotate.place").waitForExistence(timeout: 5))
        element("annotate.place").tap()
        XCTAssertTrue(element("annotate.sampler.samplerID").waitForExistence(timeout: 10))
        XCTAssertTrue(((element("annotate.sampler.samplerID").value as? String) ?? "").contains("AIM-1"), "typed ID lost")
        element("annotate.sampler.save").tap()
        waitForSheetGone("annotate.sampler.samplerID")
        XCTAssertEqual(count("samplers"), before + 1)
    }

    /// Design D (review D, G7): Measure is under More.
    private func measureTwoPoints() {
        element("annotate.tool.more").tap()
        let measure = element("annotate.tool.measure")
        XCTAssertTrue(measure.waitForExistence(timeout: 5))
        measure.tap()
        for _ in 0..<2 {
            XCTAssertTrue(element("annotate.place").waitForExistence(timeout: 5))
            element("annotate.place").tap()
        }
        XCTAssertTrue(element("annotate.measure.save").waitForExistence(timeout: 5))
    }

    func testMeasurementRefusedAfterTheFrameWasLostInBetween() {
        let before = count("measurements")
        measureTwoPoints()
        element("harness.frameUnverified").tap()
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == false"), object: element("annotate.measure.save"))
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 5), .completed, "Save must be off while unverified")
        element("harness.frameVerified").tap()
        waitFor("markersShown", "true")
        element("annotate.measure.save").tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), "no refusal")
        app.alerts.buttons["OK"].tap()
        XCTAssertEqual(count("measurements"), before)
    }

    func testMeasurementSavesWhileVerified() {
        let before = count("measurements")
        measureTwoPoints()
        element("annotate.measure.save").tap()
        assertSavedConfirmation("Saved: measurement")
        waitFor("measurements", String(before + 1))
    }

    func testMoveRefusedWhenTheFrameIsLostWhileAiming() {
        let x = readout()["firstSamplerPosition"]
        element("harness.selectSampler").tap()
        XCTAssertTrue(element("annotate.selection.move").waitForExistence(timeout: 5))
        element("annotate.selection.move").tap()
        element("harness.losesFrameOnNextHit").tap()
        element("annotate.place").tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), "no refusal")
        app.alerts.buttons["OK"].tap()
        XCTAssertEqual(readout()["firstSamplerPosition"], x, "the sampler moved")
    }

    func testMoveWritesWhileVerified() {
        let x = readout()["firstSamplerPosition"]
        element("harness.selectSampler").tap()
        XCTAssertTrue(element("annotate.selection.move").waitForExistence(timeout: 5))
        element("annotate.selection.move").tap()
        element("annotate.place").tap()
        assertSavedConfirmation("Saved: changes to")
        let deadline = Date().addingTimeInterval(5)
        while readout()["firstSamplerPosition"] == x, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertNotEqual(readout()["firstSamplerPosition"], x)
    }

    func testPhotoSavedWithoutPoseWhenTheFrameIsLostBeforeSave() {
        let before = count("photos")
        open("harness.photoForm", field: "annotate.photo.note")
        // Design batch E (review D, H11): no footer while the position is saved.
        XCTAssertFalse(element("annotate.photo.poseNote").exists)
        element("harness.frameUnverified").tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'The camera position is not saved'"), object: element("annotate.photo.poseNote"))
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, "the footer did not change")
        element("annotate.photo.save").tap()
        waitForSheetGone("annotate.photo.note")
        XCTAssertEqual(count("photos"), before + 1, "the picture itself is saved")
        XCTAssertEqual(readout()["storedPhotoPose"], "nil")
    }

    func testPhotoSavedWithPoseWhileVerified() {
        open("harness.photoForm", field: "annotate.photo.note")
        element("annotate.photo.save").tap()
        waitForSheetGone("annotate.photo.note")
        XCTAssertEqual(readout()["storedPhotoPose"], "stored")
    }

    private func openFirstCandidateConfirm() {
        element("harness.candidates").tap()
        let confirm = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.confirm.'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "no candidate to confirm")
        confirm.tap()
        XCTAssertTrue(element("hvacConfirm.saveButton").waitForExistence(timeout: 5))
        element("hvacConfirm.answer.airComesOut").tap()
    }

    func testCandidateConfirmRefusedWhenTheFrameIsLost() {
        let before = count("hvac")
        openFirstCandidateConfirm()
        element("harness.frameUnverified").tap()
        element("hvacConfirm.saveButton").tap()
        XCTAssertTrue(element("hvacConfirm.error").waitForExistence(timeout: 5), "no refusal in the confirm sheet")
        XCTAssertEqual(count("hvac"), before)
    }

    /// The frame is lost after Confirm was tapped and checked, before the vent is written:
    /// the second check refuses, and nothing is stored.
    func testCandidateConfirmRefusedWhenTheFrameIsLostDuringTheSave() {
        let before = count("hvac")
        openFirstCandidateConfirm()
        element("harness.losesFrameDuringConfirm").tap()
        element("hvacConfirm.saveButton").tap()
        XCTAssertTrue(element("hvacConfirm.error").waitForExistence(timeout: 5), "no refusal in the confirm sheet")
        XCTAssertEqual(count("hvac"), before)
    }

    func testCandidateConfirmWritesWhileVerified() {
        let before = count("hvac")
        openFirstCandidateConfirm()
        element("hvacConfirm.saveButton").tap()
        element("hvacReview.closeButton").tap()
        waitFor("hvac", String(before + 1), timeout: 10)
    }

    func testCandidatesToolIsOffWhileUnverified() {
        element("harness.frameUnverified").tap()
        waitFor("markersShown", "false")
        // Design D: Vents Found is on the toolbar itself.
        XCTAssertFalse(element("annotate.tool.hvacCandidates").isEnabled)
    }

    /// An ID already used in this room blocks Save, with the reason in the form.
    /// Design batch E (review D, H1, H2): the form opens without a red line; the missing ID is said
    /// once Save is tapped, and the form stays. The type is a three-part choice.
    func testSamplerFormSaysTheMissingIDOnlyAfterSave() {
        let before = count("samplers")
        open("harness.samplerForm", field: "annotate.sampler.samplerID")
        XCTAssertFalse(app.staticTexts["Enter a sampler ID."].exists, "an error before anything was typed")
        let type = app.segmentedControls.firstMatch
        XCTAssertTrue(type.exists, "the type is a segmented choice")
        for name in ["AerosolSense", "Apollo", "Other"] {
            XCTAssertTrue(type.buttons[name].exists, "missing \(name)")
        }
        saveScreenshot("design-e-sampler-form")
        element("annotate.sampler.save").tap()
        XCTAssertTrue(app.staticTexts["Enter a sampler ID."].waitForExistence(timeout: 5))
        XCTAssertTrue(element("annotate.sampler.samplerID").exists, "the form closed")
        XCTAssertEqual(count("samplers"), before)
        saveScreenshot("design-e-sampler-form-after-save")
    }

    func testDuplicateSamplerIDBlocksSaveWithTheReason() {
        let existing = readout()["samplerIDs"]?.split(separator: "|").first.map(String.init) ?? "AE-104"
        open("harness.samplerForm", field: "annotate.sampler.samplerID")
        type(existing.lowercased(), into: "annotate.sampler.samplerID")
        XCTAssertTrue(app.staticTexts["\(existing.lowercased()) is already used in this room. Give this sampler another ID."].waitForExistence(timeout: 5))
        saveScreenshot("duplicate-id-form")
        // Checked on screen (duplicate-id-form.png): Save is drawn greyed out. XCUI reports
        // `isEnabled` true for this toolbar button on iOS 26 anyway, so the test proves the
        // disabled state by its effect: the tap stores nothing and never reaches the editor.
        let save = element("annotate.sampler.save")
        let before = count("samplers")
        save.tap()
        XCTAssertTrue(element("annotate.sampler.samplerID").waitForExistence(timeout: 3), "the form closed")
        XCTAssertEqual(count("samplers"), before, "a second sampler with the same ID was saved")
        // A tap on a really disabled button never reaches the editor, so no save error exists.
        XCTAssertEqual(readout()["alert"], "none", "the tap reached the save")
    }

    // MARK: One-tap vent size (task 37)

    private func saveT37Screenshot(_ name: String) {
        let directory = ProcessInfo.processInfo.environment["T37_SCREENSHOT_DIR"] ?? ProcessInfo.processInfo.environment["ANNOTATE_SCREENSHOT_DIR"]
        guard let directory else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    /// The outline is shown with its size, and "Looks right" without a drag stores the size as
    /// measured by the app.
    func testOneTapOutlineLooksRightStoresAMeasuredSize() {
        element("harness.outlineFound").tap()
        element("harness.hvacForm").tap()
        let size = element("annotate.outline.size")
        XCTAssertTrue(size.waitForExistence(timeout: 5), "no outline shown")
        XCTAssertEqual(size.label, "40 × 20 cm")
        XCTAssertTrue(element("annotate.outline.looksRight").exists)
        saveT37Screenshot("outline-found")

        element("annotate.outline.looksRight").tap()
        XCTAssertTrue(element("annotate.hvac.save").waitForExistence(timeout: 5))
        scrollTo("annotate.hvac.measuredSize")
        XCTAssertTrue(element("annotate.hvac.measuredSize").label.contains("40 × 20 cm"))
        XCTAssertTrue(element("annotate.hvac.sizeMeasured").exists)
        let before = count("hvac")
        element("annotate.hvac.save").tap()
        waitForSheetGone("annotate.hvac.save")
        XCTAssertEqual(count("hvac"), before + 1)
        XCTAssertTrue(readout()["lastHVACSize"]?.hasSuffix(":measuredByApp") ?? false, readout()["lastHVACSize"] ?? "")
    }

    /// Review A, I3: a corner of a found outline is dragged and the size follows. The size is
    /// then the user's: "Looks right" stores it as set by the user, not as measured by the app.
    func testOneTapOutlineDraggedStoresTheSizeAsSetByTheUser() {
        element("harness.outlineFound").tap()
        element("harness.hvacForm").tap()
        let size = element("annotate.outline.size")
        XCTAssertTrue(size.waitForExistence(timeout: 5), "no outline shown")
        XCTAssertEqual(size.label, "40 × 20 cm")

        let corner = element("annotate.outline.corner1")
        let start = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 0)))
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != '40 × 20 cm'"), object: size)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, "the size did not follow the corner")
        let dragged = size.label
        saveT37Screenshot("outline-dragged")

        element("annotate.outline.looksRight").tap()
        XCTAssertTrue(element("annotate.hvac.save").waitForExistence(timeout: 5))
        scrollTo("annotate.hvac.measuredSize")
        XCTAssertEqual(element("annotate.hvac.measuredSize").label.contains(dragged), true)
        XCTAssertTrue(element("annotate.hvac.sizeSetByYou").exists)
        XCTAssertFalse(element("annotate.hvac.sizeMeasured").exists, "a dragged outline is not measured by the app")
        saveT37Screenshot("outline-form")
        let before = count("hvac")
        element("annotate.hvac.save").tap()
        waitForSheetGone("annotate.hvac.save")
        XCTAssertEqual(count("hvac"), before + 1)
        XCTAssertTrue(readout()["lastHVACSize"]?.hasSuffix(":userEntered") ?? false, readout()["lastHVACSize"] ?? "")
    }

    /// "Set size myself" opens the form with the sizes; a common size is stored as set by the user.
    func testSetSizeMyselfStoresAUserSize() {
        element("harness.outlineFound").tap()
        element("harness.hvacForm").tap()
        XCTAssertTrue(element("annotate.outline.setSizeMyself").waitForExistence(timeout: 5))
        element("annotate.outline.setSizeMyself").tap()
        XCTAssertTrue(element("annotate.hvac.save").waitForExistence(timeout: 5))
        XCTAssertFalse(element("annotate.hvac.outlineNotFound").exists)
        scrollTo("annotate.hvac.sizeNotKnown")
        let known = element("annotate.hvac.sizeNotKnown")
        known.switches.firstMatch.exists ? known.switches.firstMatch.tap() : known.tap()
        let common = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'annotate.hvac.commonSize.'")).firstMatch
        if !common.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(common.waitForExistence(timeout: 5))
        common.tap()
        element("annotate.hvac.save").tap()
        waitForSheetGone("annotate.hvac.save")
        XCTAssertTrue(readout()["lastHVACSize"]?.hasSuffix(":userEntered") ?? false, readout()["lastHVACSize"] ?? "")
    }

    /// No outline: the size is "Not known"; Change offers the sizes and says the edges were not found.
    func testNoOutlineOpensTheFormWithTheSizesAndSaysSo() {
        open("harness.hvacForm", field: "annotate.hvac.save")
        XCTAssertEqual(element("annotate.hvac.measuredSize").label, "Not known")
        XCTAssertFalse(element("annotate.hvac.sizeNotKnown").exists, "the sliders are folded")
        element("annotate.hvac.size.change").tap()
        scrollTo("annotate.hvac.outlineNotFound")
        XCTAssertEqual(element("annotate.hvac.outlineNotFound").label, "The edges couldn't be found. Pick a size, or set it with the sliders.")
        scrollTo("annotate.hvac.sizeNotKnown")
        saveT37Screenshot("outline-not-found")
    }

    /// Task 47: nothing found, so the app offers an outline on the ceiling to pull into shape. A
    /// corner is dragged, and "Looks right" stores the size as set by the user, not as measured.
    func testNothingFoundOffersAnOutlineAndLooksRightStoresAUserSize() {
        element("harness.outlineOffered").tap()
        element("harness.hvacForm").tap()
        let size = element("annotate.outline.size")
        XCTAssertTrue(size.waitForExistence(timeout: 8), "no outline offered")
        XCTAssertEqual(size.label, "30 × 30 cm", "a ceiling outline of the common size")
        XCTAssertEqual(element("annotate.outline.hint").label, "The edges couldn't be found. Pull the corners out to the vent's edges.")
        XCTAssertTrue(element("annotate.outline.looksRight").exists)
        XCTAssertTrue(element("annotate.outline.setSizeMyself").exists)
        saveT47Screenshot("outline-offered")

        let corner = element("annotate.outline.corner1")
        let start = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 0)))
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != '30 × 30 cm'"), object: size)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, "the size did not follow the corner")
        let dragged = size.label
        XCTAssertEqual(element("annotate.outline.hint").label, "The edges couldn't be found. Pull the corners out to the vent's edges.")
        saveT47Screenshot("outline-offered-dragged")

        element("annotate.outline.looksRight").tap()
        XCTAssertTrue(element("annotate.hvac.save").waitForExistence(timeout: 5))
        scrollTo("annotate.hvac.measuredSize")
        XCTAssertTrue(element("annotate.hvac.measuredSize").label.contains(dragged))
        XCTAssertTrue(element("annotate.hvac.sizeSetByYou").exists)
        XCTAssertFalse(element("annotate.hvac.sizeMeasured").exists, "an offered outline is not measured by the app")
        saveT47Screenshot("outline-offered-form")
        let before = count("hvac")
        element("annotate.hvac.save").tap()
        waitForSheetGone("annotate.hvac.save")
        XCTAssertEqual(count("hvac"), before + 1)
        XCTAssertTrue(readout()["lastHVACSize"]?.hasSuffix(":userEntered") ?? false, readout()["lastHVACSize"] ?? "")
    }

    /// Task 47: "Set size myself" on an offered outline opens the form, which still says the edges were not found.
    func testSetSizeMyselfOnAnOfferedOutlineSaysTheEdgesWereNotFound() {
        element("harness.outlineOffered").tap()
        element("harness.hvacForm").tap()
        XCTAssertTrue(element("annotate.outline.setSizeMyself").waitForExistence(timeout: 8))
        element("annotate.outline.setSizeMyself").tap()
        XCTAssertTrue(element("annotate.hvac.save").waitForExistence(timeout: 5))
        scrollTo("annotate.hvac.outlineNotFound")
        XCTAssertTrue(element("annotate.hvac.outlineNotFound").exists)
    }

    private func saveT47Screenshot(_ name: String) {
        guard let directory = ProcessInfo.processInfo.environment["T47_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    /// The owner's idea: outlines of what the app saw, a tap marks one and opens the confirm sheet
    /// with its size.
    func testHighlightedOutlinesATapMarksOneAndOpensTheConfirmSheet() {
        element("harness.highlights").tap()
        let outlines = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'ventHighlight.' AND identifier != 'ventHighlight.marked'"))
        let two = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count >= 2"), object: outlines)
        XCTAssertEqual(XCTWaiter.wait(for: [two], timeout: 5), .completed, "fewer than two outlines")
        saveT37Screenshot("highlights")
        // The one in the open middle of the picture, clear of the harness buttons at the sides.
        // Task 85: on an iPhone, clear of the harness column at the left and the strip at the top.
        let wide = app.frame.width > 800
        let free = outlines.allElementsBoundByIndex.first {
            wide ? ($0.frame.midX > 400 && $0.frame.midX < 1000) : ($0.frame.midX > 170 && $0.frame.midY > 220)
        } ?? outlines.element(boundBy: 0)
        free.tap()
        XCTAssertTrue(element("hvacConfirm.saveButton").waitForExistence(timeout: 10), "the confirm sheet did not open")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'cm' OR label CONTAINS ' m'")).firstMatch.exists, "no size in the confirm sheet")
        XCTAssertEqual(readout()["marked"], "1")
        saveT37Screenshot("highlight-confirm")
        let before = count("hvac")
        element("hvacConfirm.answer.airComesOut").tap()
        element("hvacConfirm.saveButton").tap()
        waitForSheetGone("hvacConfirm.saveButton")
        XCTAssertEqual(count("hvac"), before + 1)
        XCTAssertEqual(readout()["marked"], "0")
    }

    /// Task 38 keeps one camera view for the room: after Done and opening again, every outline is
    /// there once, not twice.
    func testReopeningShowsEachOutlineOnce() {
        let outlines = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'ventHighlight.' AND identifier != 'ventHighlight.marked'"))
        element("harness.highlights").tap()
        let two = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: outlines)
        XCTAssertEqual(XCTWaiter.wait(for: [two], timeout: 5), .completed, "not two outlines at first")
        element("annotate.done").tap()
        XCTAssertTrue(element("harness.reopen").waitForExistence(timeout: 5))
        element("harness.reopen").tap()
        XCTAssertTrue(element("annotate.done").waitForExistence(timeout: 5))
        element("harness.highlights").tap()
        let again = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: outlines)
        XCTAssertEqual(XCTWaiter.wait(for: [again], timeout: 5), .completed, "outlines doubled or missing after opening again")
        XCTAssertEqual(outlines.count, 2)
    }

    /// Review A, I1: a camera that moves every frame redraws the highlights, not the whole
    /// screen. The counts are of one second at 60 camera updates (DEBUG counter).
    func testAMovingCameraRedrawsTheHighlightsNotTheScreen() {
        let outlines = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'ventHighlight.' AND identifier != 'ventHighlight.marked'"))
        element("harness.highlights").tap()
        let two = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count >= 2"), object: outlines)
        XCTAssertEqual(XCTWaiter.wait(for: [two], timeout: 5), .completed, "fewer than two outlines")
        element("harness.cameraMoves").tap()
        let redraws = element("harness.redraws")
        let measured = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'screen='"), object: redraws)
        XCTAssertEqual(XCTWaiter.wait(for: [measured], timeout: 10), .completed, "no count of redraws")
        var counts: [String: Int] = [:]
        for pair in redraws.label.split(separator: " ") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { counts[String(parts[0])] = Int(parts[1]) }
        }
        let screen = counts["screen"] ?? -1, highlights = counts["highlights"] ?? -1
        XCTContext.runActivity(named: "redraws in one second of a moving camera: \(redraws.label)") { _ in }
        XCTAssertLessThanOrEqual(screen, 5, "the whole screen was drawn \(screen) times (\(redraws.label))")
        XCTAssertGreaterThanOrEqual(highlights, 10, "the highlights did not follow the camera (\(redraws.label))")
    }

    // MARK: Opening and markers

    func testOpeningPreparesPlacingExactlyOnce() {
        XCTAssertEqual(readout()["prepareCalls"], "1")
    }

    func testMarkersReturnWhenTheFrameIsVerifiedAgain() {
        element("harness.frameUnverified").tap()
        waitFor("markersShown", "false")
        element("harness.frameVerified").tap()
        waitFor("markersShown", "true")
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
