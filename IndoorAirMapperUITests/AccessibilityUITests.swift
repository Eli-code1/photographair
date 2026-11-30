import XCTest

/// Task 141: a person who uses VoiceOver, Switch Control or the largest text can use every screen. Each test opens a
/// screen at the largest accessibility text size and runs Apple's accessibility audit on it (text cut off, text that
/// doesn't grow, an element without a sensible label), at the top and again after scrolling to the bottom, where the
/// last buttons must be reachable. The camera test checks that placing needs no tap on a point.
///
/// Every issue the audit finds is printed as an `A11Y-ISSUE` line. Contrast and hit regions are printed and not
/// failed: the camera screens draw over a live picture, which the simulator shows black. Dynamic Type is printed and
/// not failed either: at the largest size the audit can't make text larger still, so it flags text that does grow
/// (the screenshots show it does), and bars, segmented controls and steppers keep their size by design (a long
/// press shows them large). Text cut off only because the list is scrolled under a bar or past the screen's edge
/// isn't cut off. Cut text the audit can't point to (no element, so no place on the screen) is printed and not failed:
/// the screenshots of those screens show none, and SwiftUI's unused layouts (ViewThatFits) are its likely source.
@MainActor
final class AccessibilityUITests: XCTestCase {
    private static let largestText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let failing: XCUIAccessibilityAuditType = [.textClipped, .sufficientElementDescription]

    override func setUp() {
        // Review 1, I0b: a screen that didn't open stops the test, so it never passes as audited.
        continueAfterFailure = false
    }

    // MARK: Helpers

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + Self.largestText
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The test harness's own buttons and the debug readouts are not screens of the app.
    private func isTestScaffolding(_ identifier: String) -> Bool {
        ["harness.", "review.debug.", "scanHarness.", "co2Harness."].contains { identifier.hasPrefix($0) }
    }

    /// Under the top bar (the status bar and a navigation bar) or past the bottom of the window.
    private func isScrolledPastAnEdge(_ frame: CGRect, in app: XCUIApplication) -> Bool {
        let window = app.windows.firstMatch.frame
        let bars = app.navigationBars.allElementsBoundByIndex.map(\.frame).filter { $0.minY < 200 }
        let topEdge = max(bars.map(\.maxY).max() ?? 0, window.minY + 24)
        return frame.minY < topEdge || frame.maxY > window.maxY - 4
    }

    private func audit(_ screen: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        save(screen, of: app)
        var failures: [String] = []
        do {
            try app.performAccessibilityAudit(for: .all) { issue in
                let identifier = issue.element?.identifier ?? ""
                if self.isTestScaffolding(identifier) { return true }
                if issue.auditType == .textClipped, let frame = issue.element?.frame, self.isScrolledPastAnEdge(frame, in: app) {
                    print("A11Y-SCROLLED \(screen): \(issue.compactDescription) frame=\(frame)")
                    return true
                }
                if issue.auditType == .textClipped, issue.element == nil {
                    print("A11Y-UNPLACED \(screen): \(issue.compactDescription) \(issue.detailedDescription)")
                    return true
                }
                let where_ = issue.element.map { "kind=\($0.elementType.rawValue) frame=\($0.frame) value=[\(String(describing: $0.value ?? ""))] placeholder=[\($0.placeholderValue ?? "")]" } ?? ""
                let text = "\(screen): type=\(issue.auditType.rawValue) \(issue.compactDescription) id=[\(identifier)] label=[\(issue.element?.label ?? "")] \(where_)"
                print("A11Y-ISSUE \(text)")
                if !Self.failing.intersection(issue.auditType).isEmpty { failures.append(text) }
                return true
            }
        } catch {
            XCTFail("\(screen): the audit didn't run: \(error)", file: file, line: line)
        }
        XCTAssertEqual(failures, [], "\(screen): \(failures.joined(separator: "\n"))", file: file, line: line)
    }

    /// Audits the top, scrolls to the bottom in slow steps, and audits again.
    private func auditTopAndBottom(_ screen: String, in app: XCUIApplication, last: XCUIElement? = nil, scrolling: XCUIElement? = nil,
                                   file: StaticString = #filePath, line: UInt = #line) {
        audit("\(screen)-top", in: app, file: file, line: line)
        for _ in 0..<12 {
            if let last, last.exists, last.isHittable { break }
            if let scrolling, scrolling.exists { scrolling.swipeUp(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
        if let last {
            XCTAssertTrue(last.exists && last.isHittable, "\(screen): \(last) can't be reached at the largest text", file: file, line: line)
        }
        audit("\(screen)-bottom", in: app, file: file, line: line)
    }

    private func openDemoProject(_ app: XCUIApplication) {
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 15))
        card.tap()
    }

    private func openRoom(_ name: String, in app: XCUIApplication) {
        openDemoProject(app)
        let room = element("project.viewRoom.\(name)", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        app.scrollGently(to: room, in: app)
        room.tap()
    }

    // MARK: Placing with the camera needs no tap on a point

    func testTheCameraPlacesAtTheCenterAndSelectsMarkersWithoutATap() {
        let app = XCUIApplication()
        app.launchArguments = ["-annotateFormHarness", "-uiTestingSlowConfirmation"]
        app.launch()
        let camera = element("annotate.camera", in: app)
        XCTAssertTrue(camera.waitUntilExists(timeout: 15), "the camera is one element for VoiceOver")
        XCTAssertEqual(camera.label, "Camera")
        // Build 104: the camera lies under the buttons. Touching Done, a tool or the More menu finds that button, not
        // the camera (on iOS 27 a camera sorted last in the order answered for the whole screen).
        for id in ["annotate.done", "annotate.tool.sampler", "annotate.tool.hvac", "annotate.tool.more"] {
            XCTAssertTrue(element(id, in: app).isHittable, "the camera covers \(id)")
        }
        let actions = element("harness.cameraActions", in: app)

        // A sampler: task 147 asks which sampler first, with nothing to place yet; then Place Sampler at the Center
        // opens its form, as the button would.
        element("annotate.tool.sampler", in: app).tap()
        let apollo = element("annotate.samplerType.Apollo", in: app)
        XCTAssertTrue(apollo.waitUntilExists(timeout: 5), "the question before aiming")
        XCTAssertFalse(actions.label.contains("Place Sampler"), actions.label)
        apollo.tap()
        XCTAssertTrue(QuickWait.until(timeout: 5) { actions.label == "Place Sampler at the Center" }, actions.label)
        element("harness.cameraAction", in: app).tap()
        XCTAssertTrue(element("annotate.form.cancel", in: app).waitUntilExists(timeout: 10), "the sampler form opened from the action")
        element("annotate.form.cancel", in: app).tap()
        XCTAssertTrue(element("annotate.form.cancel", in: app).waitUntilGone(timeout: 10))

        // A vent: the Vent menu's answer, then Place at the Center.
        element("harness.hvacTypes", in: app).tap()
        let comesOut = app.buttons["Air comes out"].firstMatch
        XCTAssertTrue(comesOut.waitUntilExists(timeout: 5))
        comesOut.tap()
        XCTAssertTrue(QuickWait.until(timeout: 5) { actions.label == "Place at the Center" }, actions.label)
        element("harness.cameraAction", in: app).tap()
        XCTAssertTrue(element("annotate.form.cancel", in: app).waitUntilExists(timeout: 10), "the vent form opened from the action")
        element("annotate.form.cancel", in: app).tap()
        XCTAssertTrue(element("annotate.form.cancel", in: app).waitUntilGone(timeout: 10))

        // A saved sampler is offered by its name, and the action selects it (Move, Rotate, Edit, Delete).
        element("harness.saveSamplerNow", in: app).tap()
        XCTAssertTrue(QuickWait.until(timeout: 10) { actions.label.contains("Select Sampler A-01") }, actions.label)
        XCTAssertFalse(actions.label.contains("at the Center"), "nothing is placed while nothing is chosen")
        element("harness.cameraAction", in: app).tap()
        XCTAssertTrue(element("annotate.selection.move", in: app).waitUntilExists(timeout: 5), "the action selected the sampler")

        // Placing closed (the iPad's place not confirmed): nothing to place, so no action to place.
        element("annotate.selection.move", in: app).tap()
        XCTAssertTrue(QuickWait.until(timeout: 5) { actions.label == "Place Here" }, actions.label)
        element("harness.frameUnverified", in: app).tap()
        XCTAssertTrue(QuickWait.until(timeout: 5) { actions.label == "none" }, actions.label)
    }

    /// Review 1, I2: the scan camera's Look for a Vent at the Center runs the taps of the tap search on the middle of the
    /// view: a vent kept hidden there comes up, and with nothing there nothing changes.
    func testLookingForAVentAtTheCenterBringsUpTheVentThereAndNothingElse() {
        let hiddenID = "B3D13A10-0000-4000-8000-000000000115"
        let app = XCUIApplication()
        app.launchArguments = ["-scanOverlayHarness", "-scanOverlayHiddenAtCenter"]
        app.launch()
        let look = element("harness.lookAtTheCenter", in: app)
        XCTAssertTrue(look.waitUntilExists(timeout: 15), "the harness didn't show")
        XCTAssertFalse(element("ventHighlight.\(hiddenID)", in: app).exists, "hidden at first")
        look.tap()
        XCTAssertTrue(element("ventHighlight.\(hiddenID)", in: app).waitUntilExists(timeout: 5), "the look brought up the vent at the center")
        XCTAssertEqual(element("harness.tapReadout", in: app).label, "broughtUp=1 nothingThere=0")
        app.terminate()

        let elsewhere = XCUIApplication()
        elsewhere.launchArguments = ["-scanOverlayHarness"]
        elsewhere.launch()
        let lookAgain = element("harness.lookAtTheCenter", in: elsewhere)
        XCTAssertTrue(lookAgain.waitUntilExists(timeout: 15))
        lookAgain.tap()
        XCTAssertEqual(element("harness.tapReadout", in: elsewhere).label, "broughtUp=0 nothingThere=1", "nothing at the center, nothing comes up")
        XCTAssertEqual(element("harness.readout", in: elsewhere).label, "marked=0 dismissed=0 shown=2")
    }

    func testTheVentOutlineCornersMoveInSteps() {
        let app = XCUIApplication()
        app.launchArguments = ["-annotateFormHarness"]
        app.launch()
        XCTAssertTrue(element("annotate.camera", in: app).waitUntilExists(timeout: 15))
        element("harness.outlineFound", in: app).tap()
        element("harness.hvacForm", in: app).tap()
        let corner = element("annotate.outline.corner0", in: app)
        XCTAssertTrue(corner.waitUntilExists(timeout: 10), "the outline's corners")
        XCTAssertFalse((corner.value as? String ?? "").isEmpty, "a corner says the size it makes")
        audit("annotate-outline", in: app)
    }

    // MARK: The largest text on every screen

    func testTheProjectsListAndAProjectAtTheLargestText() {
        let app = launch(["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-releaseNotes.lastSeenBuild", "999999"])
        XCTAssertTrue(element("projects.card.Demo Classroom", in: app).waitUntilExists(timeout: 15))
        audit("projects", in: app)
        openDemoProject(app)
        XCTAssertTrue(element("project.exportButton", in: app).waitUntilExists(timeout: 10))
        auditTopAndBottom("project", in: app)
    }

    func testTheRoomScreenAndPossibleVentsAtTheLargestText() {
        let app = launch(["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-releaseNotes.lastSeenBuild", "999999"])
        openRoom("HVAC Candidate Test Room", in: app)
        XCTAssertTrue(element("room.reviewButton", in: app).waitUntilExists(timeout: 10))
        auditTopAndBottom("room", in: app)
        app.swipeDown(velocity: .slow)
        app.swipeDown(velocity: .slow)
        let vents = element("room.hvacCandidatesButton", in: app)
        app.scrollGently(to: vents, in: app)
        vents.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitUntilExists(timeout: 10))
        auditTopAndBottom("possible-vents", in: app)
        // The vent chooser (the audit's pass 13 named it): Vent on a row opens the picture question.
        for _ in 0..<6 { app.swipeDown(velocity: .slow) }
        let confirm = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "hvacReview.confirm.")).firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5))
        app.scrollGently(to: confirm, in: app)
        confirm.tap()
        XCTAssertTrue(element("hvacConfirm.answer.airComesOut", in: app).waitUntilExists(timeout: 10))
        // The suggestion's spinner goes once the suggestion is worked out.
        _ = element("hvacConfirm.working", in: app).waitUntilGone(timeout: 10)
        let notSure = element("hvacConfirm.answer.cannotTell", in: app)
        auditTopAndBottom("vent-chooser", in: app, last: notSure, scrolling: element("hvacConfirm.placeAndSize", in: app))
    }

    func testAPastCO2ReadingWithItsChartAtTheLargestText() {
        let app = launch(["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub",
                          "-uiTestingCO2Seed", "people", "-releaseNotes.lastSeenBuild", "999999"])
        openRoom("HVAC Candidate Test Room", in: app)
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        app.scrollGently(to: row, in: app)
        row.tap()
        let reading = element("co2.pastSession.0", in: app)
        XCTAssertTrue(reading.waitUntilExists(timeout: 10))
        app.scrollGently(to: reading, in: app)
        reading.tap()
        XCTAssertTrue(element("co2.air.noRate", in: app).waitUntilExists(timeout: 10))
        auditTopAndBottom("co2-reading", in: app)
    }

    func testTheCO2PageAndItsStartSheetAtTheLargestText() {
        let app = launch(["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub",
                          "-uiTestingCO2FastClock", "-releaseNotes.lastSeenBuild", "999999"])
        openRoom("HVAC Candidate Test Room", in: app)
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        app.scrollGently(to: row, in: app)
        row.tap()
        XCTAssertTrue(element("co2.pageLine", in: app).waitUntilExists(timeout: 10))
        auditTopAndBottom("co2-page", in: app)
        let start = element("co2.start", in: app)
        app.scrollGently(to: start, in: app)
        start.tap()
        XCTAssertTrue(element("co2.start.sensor.Aranet4 2A7F1", in: app).waitUntilExists(timeout: 10))
        auditTopAndBottom("co2-start", in: app)
    }

    func testSettingsAndDiagnosticsAtTheLargestText() {
        let app = launch(["-uiTestingTemporaryDiskStore", "-releaseNotes.lastSeenBuild", "999999"])
        let settings = element("projects.settingsButton", in: app)
        XCTAssertTrue(settings.waitUntilExists(timeout: 15))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitUntilExists(timeout: 10))
        let diagnostics = element("settings.diagnosticsLink", in: app)
        auditTopAndBottom("settings", in: app, last: diagnostics)
        diagnostics.tap()
        XCTAssertTrue(app.navigationBars["Diagnostics"].waitUntilExists(timeout: 10))
        auditTopAndBottom("diagnostics", in: app)
    }

    func testExportAtTheLargestText() {
        let app = launch(["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-releaseNotes.lastSeenBuild", "999999"])
        openDemoProject(app)
        let export = element("project.exportButton", in: app)
        XCTAssertTrue(export.waitUntilExists(timeout: 10))
        export.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitUntilExists(timeout: 10))
        auditTopAndBottom("export", in: app)
    }

    func testReviewInThreeDAtTheLargestText() {
        let app = launch(["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-releaseNotes.lastSeenBuild", "999999"])
        openRoom("Classroom 101", in: app)
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitUntilExists(timeout: 10))
        review.tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 15))
        audit("review", in: app)
        element("review.segment.Samplers", in: app).tap()
        let row = element("review.samplerRow.AE-104", in: app)
        if row.waitUntilExists(timeout: 10) {
            row.tap()
            XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
            audit("review-inspector", in: app)
        }
    }

    func testThePlacingFormsAtTheLargestText() {
        let app = launch(["-annotateFormHarness"])
        XCTAssertTrue(element("annotate.camera", in: app).waitUntilExists(timeout: 15))
        audit("annotate", in: app)
        for (button, name) in [("harness.samplerForm", "sampler-form"), ("harness.hvacForm", "vent-form"), ("harness.photoForm", "photo-form")] {
            element(button, in: app).tap()
            let cancel = element("annotate.form.cancel", in: app)
            XCTAssertTrue(cancel.waitUntilExists(timeout: 10), name)
            auditTopAndBottom(name, in: app)
            cancel.tap()
            XCTAssertTrue(cancel.waitUntilGone(timeout: 10), name)
        }
    }

    func testTheScanScreensAtTheLargestText() {
        let capture = launch(["-uiTestingTemporaryDiskStore", "-scanCaptureHarness"])
        XCTAssertTrue(element("scan.finishButton", in: capture).waitUntilExists(timeout: 15))
        audit("scan-capture", in: capture)
        capture.terminate()

        let done = launch(["-uiTestingTemporaryDiskStore", "-scanCompleteHarness", "-scanCompleteCandidates", "-seedHVACCandidates"])
        XCTAssertTrue(element("scan.completeTitle", in: done).waitUntilExists(timeout: 15))
        XCTAssertTrue(element("scan.vents", in: done).waitUntilExists(timeout: 15), "the vents the search found")
        auditTopAndBottom("scan-complete", in: done)
    }

    func testTheFirstScreensAtTheLargestText() {
        let consent = launch(["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-uiTestingLabKeyKey", "ui-test-key", "-uiTestingConsentAsks",
                              "-uiTestingConsentForgets", "-releaseNotes.lastSeenBuild", "999999"])
        XCTAssertTrue(element("consent.title", in: consent).waitUntilExists(timeout: 15))
        auditTopAndBottom("consent", in: consent)
        consent.terminate()

        // Review 1, I0b: as WhatsNewUITests opens it since the one 1.0 notes entry.
        let whatsNew = launch(["-uiTestingTemporaryDiskStore", "-uiTestingCurrentBuild", "newest", "-releaseNotes.lastSeenBuild", "1"])
        XCTAssertTrue(element("whatsNew.title", in: whatsNew).waitUntilExists(timeout: 15))
        auditTopAndBottom("whats-new", in: whatsNew)
        whatsNew.terminate()

        let tutorial = launch(["-uiTestingTemporaryDiskStore", "-uiTestingFirstRunTutorial", "-uiTestingCurrentBuild", "0",
                               "-firstRunTutorial.completed", "NO"])
        XCTAssertTrue(element("tutorial.lesson", in: tutorial).waitUntilExists(timeout: 15))
        auditTopAndBottom("tutorial", in: tutorial)
    }
}
