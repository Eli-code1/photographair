import XCTest

/// Every sheet, dialog, and alert of the live annotation screen, opened through the real
/// `AnnotateScreen` in the DEBUG form harness (`-annotateFormHarness`, fake hits, throwaway
/// temporary store on disk). The placement forms crashed on the iPad on Cancel and on Save
/// (2026-09-27) because nothing had ever presented them in a test.
@MainActor
final class AnnotateFormsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-annotateFormHarness", "-uiTestingSlowConfirmation"]
        app.launch()
        XCTAssertTrue(element("harness.samplerForm").waitUntilExists(timeout: 15))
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
        XCTAssertTrue(element("harness.readout").waitUntilExists(timeout: 5), file: file, line: line)
    }

    private func waitForSheetGone(_ fieldIdentifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = element(fieldIdentifier)
        let gone = NSPredicate(format: "exists == false")
        XCTAssertTrue(QuickWait.until(gone, on: field, timeout: 10), "\(fieldIdentifier) is still on screen", file: file, line: line)
        assertAppAlive(file: file, line: line)
        XCTAssertEqual(readout()["sheet"], "none", file: file, line: line)
    }

    private func open(_ harnessButton: String, field: String) {
        element(harnessButton).tap()
        if !element(field).waitUntilExists(timeout: 6) {
            // A sheet asked for while the last one was still sliding away can be dropped by
            // SwiftUI; the harness button is simply tapped again.
            element(harnessButton).tap()
        }
        XCTAssertTrue(element(field).waitUntilExists(timeout: 10), "\(field) did not appear")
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

    /// Every form cancels without crashing, five times in a row, and typing then canceling at once
    /// doesn't crash either. (Until build 83 also a test of one cancel each, the first round of the
    /// five, and a test of its own for typing then canceling.)
    func testEveryPlacementFormCancelsFiveTimesInARowAndAfterTyping() {
        for form in forms {
            for _ in 0..<5 {
                open(form.button, field: form.field)
                element("annotate.form.cancel").tap()
                waitForSheetGone(form.field)
            }
        }
        // Typing then canceling at once.
        for form in forms {
            open(form.button, field: form.field)
            type("X", into: form.field)
            element("annotate.form.cancel").tap()
            waitForSheetGone(form.field)
        }
    }

    /// The sampler, vent and photo forms each save one, and a photo taken while the position is
    /// checked keeps its pose. (Four tests until build 83, one after the other on one launch.)
    func testEveryFormSavesAndAPhotoKeepsItsPose() {
        let before = count("samplers")
        open("harness.samplerForm", field: "annotate.sampler.samplerID")
        type("UI-001", into: "annotate.sampler.samplerID")
        element("annotate.sampler.save").tap()
        waitForSheetGone("annotate.sampler.samplerID")
        XCTAssertEqual(count("samplers"), before + 1)
        XCTAssertTrue(readout()["samplerIDs"]?.contains("UI-001") ?? false)

        let ventsBefore = count("hvac")
        open("harness.hvacForm", field: "annotate.hvac.notes")
        type("vent note", into: "annotate.hvac.notes")
        element("annotate.hvac.save").tap()
        waitForSheetGone("annotate.hvac.notes")
        XCTAssertEqual(count("hvac"), ventsBefore + 1, "vent form: one more vent")

        let photosBefore = count("photos")
        open("harness.photoForm", field: "annotate.photo.note")
        // Design batch E (review D, H11): the form shows the photo.
        XCTAssertTrue(element("annotate.photo.picture").exists, "the photo is not shown")
        saveScreenshot("design-e-photo-form")
        type("overview", into: "annotate.photo.note")
        element("annotate.photo.save").tap()
        waitForSheetGone("annotate.photo.note")
        XCTAssertEqual(count("photos"), photosBefore + 1, "photo form: one more photo")
        XCTAssertEqual(readout()["storedPhotoPose"], "stored", "photo form: saved with its pose while verified")
    }

    // MARK: Edit sheets

    /// Both edit sheets cancel, and the sampler's edited notes save. (Two tests until build 83.)
    func testEditSheetsCancelAndSamplerNotesSave() {
        for button in ["harness.editSampler", "harness.editHVAC"] {
            element(button).tap()
            XCTAssertTrue(element("review.edit.save").waitUntilExists(timeout: 10))
            // Xcode 27.1: a tap while the sheet still slides in is dropped; wait until Cancel takes taps.
            let cancel = element("review.edit.cancel")
            XCTAssertTrue(QuickWait.until(NSPredicate(format: "isHittable == true"), on: cancel, timeout: 10))
            cancel.tap()
            waitForSheetGone("review.edit.save")
        }

        element("harness.editSampler").tap()
        XCTAssertTrue(element("review.edit.notes").waitUntilExists(timeout: 10))
        type(" edited", into: "review.edit.notes")
        element("review.edit.save").tap()
        waitForSheetGone("review.edit.save")
        XCTAssertTrue(readout()["notes"]?.contains("edited") ?? false, readout().description)
    }

    /// Audit H9: the iPad losing its place while an Edit sheet is open kept clearing the marker the sheet is drawn
    /// from, so the form went blank and lost what was typed.
    func testTheEditSheetKeepsWhatWasTypedWhenThePositionIsLost() {
        element("harness.editSampler").tap()
        XCTAssertTrue(element("review.edit.notes").waitUntilExists(timeout: 10))
        type("kept", into: "review.edit.notes")
        element("harness.frameUnverified").tap()
        XCTAssertTrue(QuickWait.until(timeout: 5) { self.readout()["markersShown"] == "false" }, "the position is still confirmed")
        // The camera screen looks four times a second; the form must outlast several looks.
        XCTAssertFalse(element("review.edit.save").waitForNonExistence(timeout: 2), "the Edit sheet went blank")
        XCTAssertEqual(readout()["selected"], "one")
        type("-too", into: "review.edit.notes")
        element("review.edit.save").tap()
        waitForSheetGone("review.edit.save")
        XCTAssertTrue(readout()["notes"]?.contains("kept-too") ?? false, readout().description)
        XCTAssertEqual(readout()["selected"], "none", "a marker that isn't drawn doesn't stay selected once the sheet closes")
    }

    // MARK: Dialogs, the candidate review, the lost frame, the alert

    func testHVACTypeChooserDismissesAndChooses() {
        element("harness.hvacTypes").tap()
        XCTAssertTrue(app.buttons["Air comes out"].waitUntilExists(timeout: 5))
        dismissDialog()
        assertAppAlive()
        element("harness.hvacTypes").tap()
        XCTAssertTrue(app.buttons["Air comes out"].waitUntilExists(timeout: 5))
        app.buttons["Air comes out"].firstMatch.tap()
        assertAppAlive()
        XCTAssertEqual(readout()["mode"], "busy")
        XCTAssertTrue(element("annotate.hint").waitUntilExists(timeout: 5))
    }

    /// Task 147: Sampler asks which sampler first; aiming then shows that type's own hint, the form starts on it, and
    /// the next Sampler tap asks again with the last answer picked out.
    func testSamplerAsksTheTypeFirstThenAimsWithItsHint() {
        let hints = [
            "AerosolSense": "Aim at the round white cap on top. That's the air intake.",
            "Apollo": "Aim at the grille on the side with the logo, not the one above the power jack. That's the air intake.",
            "OOTA": "Aim at the filter in the round opening on the front. That's the air intake.",
            "Other": "Aim at the sampler's air intake.",
        ]
        for type in ["Apollo", "AerosolSense", "OOTA", "Other"] {
            element("annotate.tool.sampler").tap()
            XCTAssertTrue(element("annotate.samplerQuestion").waitUntilExists(timeout: 5), "the question comes first")
            XCTAssertEqual(element("annotate.samplerQuestion").label, "Which sampler is it?")
            XCTAssertFalse(element("annotate.place").exists, "nothing to place before the answer")
            for choice in hints.keys { XCTAssertTrue(element("annotate.samplerType.\(choice)").exists, choice) }
            if type == "Apollo" { screenshot("t147-question") }
            element("annotate.samplerType.\(type)").tap()
            XCTAssertTrue(element("annotate.hint").waitUntilExists(timeout: 5))
            XCTAssertEqual(element("annotate.hint").label, hints[type])
            XCTAssertFalse(element("annotate.samplerQuestion").exists)
            screenshot("t147-aim-\(type)")
            element("annotate.place").tap()
            XCTAssertTrue(element("annotate.sampler.samplerID").waitUntilExists(timeout: 10))
            XCTAssertTrue(app.segmentedControls["annotate.sampler.type"].buttons[type].isSelected, "the form starts on \(type)")
            element("annotate.form.cancel").tap()
            waitForSheetGone("annotate.sampler.samplerID")
            // Asked again, with the last answer picked out.
            element("annotate.tool.sampler").tap()
            XCTAssertTrue(element("annotate.samplerType.\(type)").waitUntilExists(timeout: 5))
            XCTAssertTrue(element("annotate.samplerType.\(type)").isSelected, "\(type) is picked out")
            element("annotate.samplerQuestion.cancel").tap()
            XCTAssertTrue(QuickWait.until(timeout: 5) { self.readout()["mode"] == "idle" })
        }
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDeleteAsksFirstThenDeletes() {
        let before = count("samplers")
        element("harness.selectSampler").tap()
        XCTAssertTrue(element("annotate.selection.delete").waitUntilExists(timeout: 5))
        element("annotate.selection.delete").tap()
        XCTAssertTrue(element("annotate.selection.confirmDelete").waitUntilExists(timeout: 5))
        dismissDialog()
        assertAppAlive()
        XCTAssertEqual(count("samplers"), before)

        element("annotate.selection.delete").tap()
        XCTAssertTrue(element("annotate.selection.confirmDelete").waitUntilExists(timeout: 5))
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
        XCTAssertTrue(element("hvacReview.closeButton").waitUntilExists(timeout: 10))
        element("hvacReview.closeButton").tap()
        waitForSheetGone("hvacReview.closeButton")

        element("harness.candidates").tap()
        let add = element("hvacReview.addFeatureButton").waitUntilExists(timeout: 10) ? element("hvacReview.addFeatureButton") : element("hvacReview.addMissedFeatureButton")
        XCTAssertTrue(add.waitUntilExists(timeout: 5))
        add.tap()
        waitForSheetGone("hvacReview.closeButton")
        XCTAssertTrue(app.buttons["Air comes out"].waitUntilExists(timeout: 5), "the type choice did not appear after Add")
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
        XCTAssertTrue(confirmation.waitUntilExists(timeout: 5), "no saved confirmation with \(text)", file: file, line: line)
    }

    /// Done, no standing autosave line, and the counts; then saving a sampler names it in a
    /// confirmation that goes away by itself. (Two tests until build 83.)
    func testDoneAndCountsThenTheSavedConfirmationNamesTheSamplerAndGoesAway() {
        XCTAssertTrue(element("annotate.done").exists)
        XCTAssertEqual(element("annotate.done").label, "Done")
        XCTAssertFalse(app.buttons["Close"].exists)
        // Design D (review D, G3): no standing "saved automatically" line, the counts stay.
        XCTAssertFalse(element("annotate.autosaveNote").exists)
        let counts = element("annotate.counts").label
        XCTAssertTrue(counts.contains("sampler") && counts.contains("vent") && counts.contains("picture"), counts)
        saveScreenshot("annotate-done-button")

        let before = element("annotate.counts").label
        element("harness.saveSamplerNow").tap()
        assertSavedConfirmation("Saved: Apollo A-01")
        saveScreenshot("annotate-saved-confirmation")
        XCTAssertNotEqual(element("annotate.counts").label, before, "counts did not update")
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "exists == false"), on: element("annotate.savedConfirmation"), timeout: 8), "the confirmation did not go away by itself")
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
        assertSavedConfirmation("Saved: picture")
        waitForSheetGone("annotate.photo.save")
        open("harness.samplerForm", field: "annotate.sampler.samplerID")
        type("UI-002", into: "annotate.sampler.samplerID")
        element("annotate.sampler.save").tap()
        assertSavedConfirmation("UI-002")
    }

    /// Audit ANNO-10: this was "Done closes without pausing the session", with an assertion that could not fail (the
    /// read-out was worked out from a list that never holds a pause). Since task 73 the real Done ends the session
    /// (`AnnotateView.close`, `beginClosingCameraScreen`), which the harness doesn't run; what the harness shows is the
    /// model's own close: the vent search stops.
    func testDoneStopsTheVentSearch() {
        element("annotate.done").tap()
        assertAppAlive()
        XCTAssertTrue(readout()["events"]?.contains("done") ?? false)
        XCTAssertEqual(readout()["closeActions"], "stopCandidateDetection")
    }

    /// Task 137: a small spinner while the camera picture is still black (the harness's camera is a black stand-in,
    /// and its buttons play the picture's readings), with every button still there to tap; it goes once the picture
    /// shows.
    func testTheCameraSpinnerShowsWhileThePictureIsBlackAndGoesWhenItShows() {
        let spinner = element("annotate.cameraLoading")
        XCTAssertFalse(spinner.exists, "a spinner before the picture was known black")
        element("harness.cameraBlack").tap()
        XCTAssertTrue(spinner.waitUntilExists(timeout: 5), "no spinner while the picture is black")
        XCTAssertTrue(element("annotate.done").isHittable, "the spinner covers Done")
        saveScreenshot("annotate-camera-spinner")
        element("harness.cameraShows").tap()
        spinner.assertCloses("the spinner", staysGoneFor: 1)
        element("annotate.done").tap()
        assertAppAlive()
        XCTAssertTrue(readout()["events"]?.contains("done") ?? false)
    }

    // MARK: Frame not verified

    func testUnverifiedFrameHidesMarkersDisablesToolsAndStoresNoPhotoPose() {
        XCTAssertEqual(readout()["markersShown"], "true")
        XCTAssertEqual(readout()["samplerTool"], "true")
        element("harness.frameUnverified").tap()
        XCTAssertTrue(QuickWait.until(timeout: 5) { self.readout()["markersShown"] == "false" }, "markers still shown")
        XCTAssertEqual(readout()["samplerTool"], "false")
        XCTAssertFalse(element("annotate.tool.sampler").isEnabled)
        // Design D: Possible Vents is on the toolbar itself, and it is off too (a test of its own until build 83).
        XCTAssertFalse(element("annotate.tool.hvacCandidates").isEnabled, "Possible Vents is off while unverified")
        XCTAssertTrue(element("annotate.status").label.contains("Checking the iPad's position"))
        element("harness.photoForm").tap()
        XCTAssertTrue(element("annotate.photo.note").waitUntilExists(timeout: 10))
        XCTAssertEqual(readout()["photoPose"], "nil")
        element("annotate.form.cancel").tap()
        waitForSheetGone("annotate.photo.note")
    }

    func testTryAgainCallsPrepareOnceAndMarkersReturn() {
        let callsBefore = Int(readout()["prepareCalls"] ?? "") ?? -1
        element("harness.frameUnverified").tap()
        let retry = element("annotate.retryWorldFrame")
        XCTAssertTrue(retry.waitUntilExists(timeout: 5))
        retry.tap()
        XCTAssertTrue(QuickWait.until(timeout: 5) { self.readout()["markersShown"] == "true" }, "markers did not come back")
        XCTAssertEqual(Int(readout()["prepareCalls"] ?? ""), callsBefore + 1)
        XCTAssertEqual(readout()["samplerTool"], "true")
    }

    func testVerifyingShowsProgressAndGivingUpOffersTheReview() {
        element("harness.frameVerifying").tap()
        XCTAssertTrue(element("annotate.frameProgress").waitUntilExists(timeout: 5))
        XCTAssertFalse(element("annotate.retryWorldFrame").exists)
        element("harness.frameGaveUp").tap()
        let review = element("annotate.openReview")
        XCTAssertTrue(review.waitUntilExists(timeout: 5))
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
        XCTAssertTrue(element("annotate.form.refusal").waitUntilExists(timeout: 5), "no reason shown in the form", file: file, line: line)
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

    /// Design D: "Measure by Corners" is with the sliders, under the size row's Change.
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
            XCTAssertTrue(element("annotate.place").waitUntilExists(timeout: 5))
            element("annotate.place").tap()
        }
        XCTAssertTrue(element("annotate.hvac.notes").waitUntilExists(timeout: 10), "the vent form did not come back after the size step")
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
        XCTAssertTrue(element("annotate.place").waitUntilExists(timeout: 5))
        element("annotate.place").tap()
        element("harness.frameUnverified").tap()
        element("harness.frameVerified").tap()
        waitFor("markersShown", "true")
        element("annotate.place").tap()
        XCTAssertTrue(element("annotate.form.refusal").waitUntilExists(timeout: 5), "no refusal after the frame changed")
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
        XCTAssertTrue(element("annotate.place").waitUntilExists(timeout: 5))
        element("annotate.place").tap()
        XCTAssertTrue(element("annotate.sampler.samplerID").waitUntilExists(timeout: 10))
        XCTAssertTrue(((element("annotate.sampler.samplerID").value as? String) ?? "").contains("AIM-1"), "typed ID lost")
        element("annotate.sampler.save").tap()
        waitForSheetGone("annotate.sampler.samplerID")
        XCTAssertEqual(count("samplers"), before + 1)
    }

    /// Design D (review D, G7): Measure is under More.
    private func measureTwoPoints() {
        element("annotate.tool.more").tap()
        let measure = element("annotate.tool.measure")
        XCTAssertTrue(measure.waitUntilExists(timeout: 5))
        measure.tap()
        for _ in 0..<2 {
            XCTAssertTrue(element("annotate.place").waitUntilExists(timeout: 5))
            element("annotate.place").tap()
        }
        XCTAssertTrue(element("annotate.measure.save").waitUntilExists(timeout: 5))
    }

    func testMeasurementRefusedAfterTheFrameWasLostInBetween() {
        let before = count("measurements")
        measureTwoPoints()
        element("harness.frameUnverified").tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "isEnabled == false"), on: element("annotate.measure.save"), timeout: 5), "Save must be off while unverified")
        element("harness.frameVerified").tap()
        waitFor("markersShown", "true")
        element("annotate.measure.save").tap()
        XCTAssertTrue(app.alerts.firstMatch.waitUntilExists(timeout: 5), "no refusal")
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
        XCTAssertTrue(element("annotate.selection.move").waitUntilExists(timeout: 5))
        element("annotate.selection.move").tap()
        element("harness.losesFrameOnNextHit").tap()
        element("annotate.place").tap()
        XCTAssertTrue(app.alerts.firstMatch.waitUntilExists(timeout: 5), "no refusal")
        app.alerts.buttons["OK"].tap()
        XCTAssertEqual(readout()["firstSamplerPosition"], x, "the sampler moved")
    }

    func testMoveWritesWhileVerified() {
        let x = readout()["firstSamplerPosition"]
        element("harness.selectSampler").tap()
        XCTAssertTrue(element("annotate.selection.move").waitUntilExists(timeout: 5))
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
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label BEGINSWITH \"The camera position isn't saved\""), on: element("annotate.photo.poseNote"), timeout: 5), "the footer did not change")
        element("annotate.photo.save").tap()
        waitForSheetGone("annotate.photo.note")
        XCTAssertEqual(count("photos"), before + 1, "the picture itself is saved")
        XCTAssertEqual(readout()["storedPhotoPose"], "nil")
    }

    private func openFirstCandidateConfirm() {
        element("harness.candidates").tap()
        let confirm = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.confirm.'")).firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 10), "no candidate to confirm")
        confirm.tap()
        XCTAssertTrue(element("hvacConfirm.saveButton").waitUntilExists(timeout: 5))
        element("hvacConfirm.answer.airComesOut").tap()
    }

    func testCandidateConfirmRefusedWhenTheFrameIsLost() {
        let before = count("hvac")
        openFirstCandidateConfirm()
        element("harness.frameUnverified").tap()
        element("hvacConfirm.saveButton").tap()
        XCTAssertTrue(element("hvacConfirm.error").waitUntilExists(timeout: 5), "no refusal in the confirm sheet")
        XCTAssertEqual(count("hvac"), before)
    }

    /// The frame is lost after Confirm was tapped and checked, before the vent is written:
    /// the second check refuses, and nothing is stored.
    func testCandidateConfirmRefusedWhenTheFrameIsLostDuringTheSave() {
        let before = count("hvac")
        openFirstCandidateConfirm()
        element("harness.losesFrameDuringConfirm").tap()
        element("hvacConfirm.saveButton").tap()
        XCTAssertTrue(element("hvacConfirm.error").waitUntilExists(timeout: 5), "no refusal in the confirm sheet")
        XCTAssertEqual(count("hvac"), before)
    }

    func testCandidateConfirmWritesWhileVerified() {
        let before = count("hvac")
        openFirstCandidateConfirm()
        element("hvacConfirm.saveButton").tap()
        element("hvacReview.closeButton").tap()
        waitFor("hvac", String(before + 1), timeout: 10)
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
        for name in ["AerosolSense", "Apollo", "OOTA", "Other"] {
            XCTAssertTrue(type.buttons[name].exists, "missing \(name)")
        }
        saveScreenshot("design-e-sampler-form")
        element("annotate.sampler.save").tap()
        XCTAssertTrue(app.staticTexts["Enter a sampler ID."].waitUntilExists(timeout: 5))
        XCTAssertTrue(element("annotate.sampler.samplerID").exists, "the form closed")
        XCTAssertEqual(count("samplers"), before)
        saveScreenshot("design-e-sampler-form-after-save")
    }

    func testDuplicateSamplerIDBlocksSaveWithTheReason() {
        let existing = readout()["samplerIDs"]?.split(separator: "|").first.map(String.init) ?? "AE-104"
        open("harness.samplerForm", field: "annotate.sampler.samplerID")
        type(existing.lowercased(), into: "annotate.sampler.samplerID")
        XCTAssertTrue(app.staticTexts["\(existing.lowercased()) is already used in this room. Give this sampler another ID."].waitUntilExists(timeout: 5))
        saveScreenshot("duplicate-id-form")
        // Checked on screen (duplicate-id-form.png): Save is drawn greyed out. XCUI reports
        // `isEnabled` true for this toolbar button on iOS 26 anyway, so the test proves the
        // disabled state by its effect: the tap stores nothing and never reaches the editor.
        let save = element("annotate.sampler.save")
        let before = count("samplers")
        save.tap()
        XCTAssertTrue(element("annotate.sampler.samplerID").waitUntilExists(timeout: 3), "the form closed")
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

    /// The outline is shown with its size, and "Looks Right" without a drag stores the size as
    /// measured by the app.
    func testOneTapOutlineLooksRightStoresAMeasuredSize() {
        element("harness.outlineFound").tap()
        element("harness.hvacForm").tap()
        let size = element("annotate.outline.size")
        XCTAssertTrue(size.waitUntilExists(timeout: 5), "no outline shown")
        XCTAssertEqual(size.label, "40 × 20 cm")
        XCTAssertTrue(element("annotate.outline.looksRight").exists)
        saveT37Screenshot("outline-found")

        element("annotate.outline.looksRight").tap()
        XCTAssertTrue(element("annotate.hvac.save").waitUntilExists(timeout: 5))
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
    /// then the user's: "Looks Right" stores it as set by the user, not as measured by the app.
    func testOneTapOutlineDraggedStoresTheSizeAsSetByTheUser() {
        element("harness.outlineFound").tap()
        element("harness.hvacForm").tap()
        let size = element("annotate.outline.size")
        XCTAssertTrue(size.waitUntilExists(timeout: 5), "no outline shown")
        XCTAssertEqual(size.label, "40 × 20 cm")

        let corner = element("annotate.outline.corner1")
        let start = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 0)))
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label != '40 × 20 cm'"), on: size, timeout: 5), "the size did not follow the corner")
        let dragged = size.label
        saveT37Screenshot("outline-dragged")

        element("annotate.outline.looksRight").tap()
        XCTAssertTrue(element("annotate.hvac.save").waitUntilExists(timeout: 5))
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

    /// "Set Size Myself" opens the form with the sizes; a common size is stored as set by the user.
    func testSetSizeMyselfStoresAUserSize() {
        element("harness.outlineFound").tap()
        element("harness.hvacForm").tap()
        XCTAssertTrue(element("annotate.outline.setSizeMyself").waitUntilExists(timeout: 5))
        element("annotate.outline.setSizeMyself").tap()
        XCTAssertTrue(element("annotate.hvac.save").waitUntilExists(timeout: 5))
        XCTAssertFalse(element("annotate.hvac.outlineNotFound").exists)
        scrollTo("annotate.hvac.sizeNotKnown")
        let known = element("annotate.hvac.sizeNotKnown")
        known.switches.firstMatch.exists ? known.switches.firstMatch.tap() : known.tap()
        let common = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'annotate.hvac.commonSize.'")).firstMatch
        if !common.waitUntilExists(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(common.waitUntilExists(timeout: 5))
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
    /// corner is dragged, and "Looks Right" stores the size as set by the user, not as measured.
    func testNothingFoundOffersAnOutlineAndLooksRightStoresAUserSize() {
        element("harness.outlineOffered").tap()
        element("harness.hvacForm").tap()
        let size = element("annotate.outline.size")
        XCTAssertTrue(size.waitUntilExists(timeout: 8), "no outline offered")
        XCTAssertEqual(size.label, "30 × 30 cm", "a ceiling outline of the common size")
        XCTAssertEqual(element("annotate.outline.hint").label, "The edges couldn't be found. Pull the corners out to the vent's edges.")
        XCTAssertTrue(element("annotate.outline.looksRight").exists)
        XCTAssertTrue(element("annotate.outline.setSizeMyself").exists)
        saveT47Screenshot("outline-offered")

        let corner = element("annotate.outline.corner1")
        let start = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 0)))
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label != '30 × 30 cm'"), on: size, timeout: 5), "the size did not follow the corner")
        let dragged = size.label
        XCTAssertEqual(element("annotate.outline.hint").label, "The edges couldn't be found. Pull the corners out to the vent's edges.")
        saveT47Screenshot("outline-offered-dragged")

        element("annotate.outline.looksRight").tap()
        XCTAssertTrue(element("annotate.hvac.save").waitUntilExists(timeout: 5))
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

    /// Task 47: "Set Size Myself" on an offered outline opens the form, which still says the edges were not found.
    func testSetSizeMyselfOnAnOfferedOutlineSaysTheEdgesWereNotFound() {
        element("harness.outlineOffered").tap()
        element("harness.hvacForm").tap()
        XCTAssertTrue(element("annotate.outline.setSizeMyself").waitUntilExists(timeout: 8))
        element("annotate.outline.setSizeMyself").tap()
        XCTAssertTrue(element("annotate.hvac.save").waitUntilExists(timeout: 5))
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
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "count >= 2"), on: outlines, timeout: 5), "fewer than two outlines")
        saveT37Screenshot("highlights")
        // The one in the open middle of the picture, clear of the harness buttons at the sides.
        // Task 85: on an iPhone, clear of the harness column at the left and the strip at the top.
        let wide = app.frame.width > 800
        let free = outlines.allElementsBoundByIndex.first {
            wide ? ($0.frame.midX > 400 && $0.frame.midX < 1000) : ($0.frame.midX > 170 && $0.frame.midY > 220)
        } ?? outlines.element(boundBy: 0)
        free.tap()
        XCTAssertTrue(element("hvacConfirm.saveButton").waitUntilExists(timeout: 10), "the confirm sheet did not open")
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
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "count == 2"), on: outlines, timeout: 5), "not two outlines at first")
        element("annotate.done").tap()
        XCTAssertTrue(element("harness.reopen").waitUntilExists(timeout: 5))
        element("harness.reopen").tap()
        XCTAssertTrue(element("annotate.done").waitUntilExists(timeout: 5))
        element("harness.highlights").tap()
        // A second for a doubling to show before the count is read: Apple's old wait made its first look about a
        // second after the tap, so outlines drawn twice within that second were caught (review of build 83).
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "count == 2"), on: outlines, timeout: 5), "outlines doubled or missing after opening again")
        XCTAssertEqual(outlines.count, 2, "outlines doubled after opening again")
    }

    /// Review A, I1: a camera that moves every frame redraws the highlights, not the whole
    /// screen. The counts are of one second at 60 camera updates (DEBUG counter).
    func testAMovingCameraRedrawsTheHighlightsNotTheScreen() {
        let outlines = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'ventHighlight.' AND identifier != 'ventHighlight.marked'"))
        element("harness.highlights").tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "count >= 2"), on: outlines, timeout: 5), "fewer than two outlines")
        element("harness.cameraMoves").tap()
        let redraws = element("harness.redraws")
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label BEGINSWITH 'screen='"), on: redraws, timeout: 10), "no count of redraws")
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
        XCTAssertTrue(ok.waitUntilExists(timeout: 5))
        ok.tap()
        assertAppAlive()
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }
}
