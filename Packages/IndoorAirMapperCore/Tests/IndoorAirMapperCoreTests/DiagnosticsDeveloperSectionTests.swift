import XCTest
@testable import IndoorAirMapperCore

/// Task b110, rulings 3 to 6. The owner, 2026-11-18: "The iPad ID should be on the diagnostics page", "audit the
/// diagnostics page ... Or maybe like if you tap the app 8 times it'll show up", Load Demo Project "moved to the
/// diagnostics page", and Share Pictures for Research is "somehow separate from the automatic upload".
final class DiagnosticsDeveloperSectionTests: XCTestCase {
    // MARK: The Developer section

    func testTheDeveloperSectionShowsAfterEightTapsOnTheVersionLine() {
        XCTAssertEqual(DiagnosticsText.tapsToShowDeveloper, 8)
        var unlock = DeveloperSectionUnlock()
        XCTAssertFalse(unlock.isShown)
        for tap in 1...7 {
            unlock.tapVersionLine()
            XCTAssertFalse(unlock.isShown, "tap \(tap)")
        }
        unlock.tapVersionLine()
        XCTAssertTrue(unlock.isShown, "the eighth tap")
        unlock.tapVersionLine()
        XCTAssertTrue(unlock.isShown, "more taps keep it")
    }

    /// Fix round 1 (review M9): 8 taps in a row; leaving Diagnostics before the eighth starts the count again.
    func testLeavingBeforeTheEighthTapStartsTheCountAgain() {
        var unlock = DeveloperSectionUnlock()
        for _ in 1...4 { unlock.tapVersionLine() }
        unlock.screenClosed()
        for _ in 1...4 { unlock.tapVersionLine() }
        XCTAssertFalse(unlock.isShown)
        for _ in 1...4 { unlock.tapVersionLine() }
        XCTAssertTrue(unlock.isShown)
        unlock.screenClosed()
        XCTAssertTrue(unlock.isShown, "once shown it stays for the launch")
    }

    func testANewLaunchStartsHidden() {
        XCTAssertFalse(DeveloperSectionUnlock().isShown, "nothing about it is kept, so the next launch hides it again")
    }

    func testTheSectionsOfDiagnostics() {
        XCTAssertEqual(DiagnosticsText.developerSection, "Developer")
        XCTAssertEqual(DiagnosticsText.thisIPadSection, "This iPad")
        XCTAssertEqual(DiagnosticsText.title, SettingsText.diagnosticsRow)
    }

    func testTheTextsAreAMessageOfSettings() {
        for text in DiagnosticsText.allTexts {
            XCTAssertTrue(AppMessage.settingsWords.texts.contains(text), text)
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.contains("!"), text)
        }
    }

    // MARK: Load Demo Project leaves Settings

    func testSettingsHasNoDemoSection() {
        XCTAssertEqual(SettingsText.sections, [.about, .sync, .ventTypes, .researchPictures])
        XCTAssertEqual(SettingsText.loadDemoButton, "Load Demo Project", "still in the Developer section")
    }

    // MARK: The iPad ID moves to Diagnostics

    func testTheIPadIDIsInDiagnostics() {
        XCTAssertEqual(DeviceIDText.whereItIs, "Settings, under Diagnostics")
        XCTAssertEqual(DeviceIDText.whereItIs, "Settings, under \(DiagnosticsText.title)")
    }

    // MARK: Share Pictures for Research

    func testTheShareRowSaysItIsSeparateFromTheAutomaticUpload() {
        XCTAssertEqual(PicturesForResearch.rowLine, "Makes a file of your approved pictures to send yourself (by AirDrop or email, for example), separate from the automatic upload to the lab.")
        XCTAssertEqual(PicturesForResearch.projectsHeader, "Projects")
        XCTAssertEqual(PicturesForResearch.countsLine(pictures: 12, answered: 3), "12 scan pictures, 3 vent pictures")
        let texts = AppMessage.settingsSharePictures.texts
        XCTAssertTrue(texts.contains(PicturesForResearch.rowLine))
        XCTAssertTrue(texts.contains(PicturesForResearch.projectsHeader))
    }
}
