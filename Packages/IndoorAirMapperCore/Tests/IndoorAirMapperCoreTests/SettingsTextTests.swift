import XCTest
@testable import IndoorAirMapperCore

/// Design batch E, point 1 (review D, rank 12): Settings in four short sections, the Diagnostics
/// row at the bottom, no Release Notes page.
final class SettingsTextTests: XCTestCase {
    func testSettingsHasFourShortSectionsInThisOrder() {
        XCTAssertEqual(SettingsText.sections.map(SettingsText.title(of:)), ["About", "Sync", "Vent types", "Research pictures"])
    }

    /// Task b80 (the owner, 2026-11-02): one grey line in the About footer, "PhotographAir 0.2.0, build 79".
    func testTheVersionNamesTheApp() {
        XCTAssertEqual(SettingsText.versionLine(version: "0.2.0", build: "63"), "PhotographAir 0.2.0, build 63")
    }

    func testThePrivacySentenceIsTheFooterUnderAbout() {
        XCTAssertEqual(SettingsText.privacyFooter, "Rooms, readings, and the pictures you approve upload to LabKey. You look at each picture, and any you mark stay on this iPad.")
    }

    func testTheVentSuggestionNoteSaysPicturesGoOnlyAfterACheck() {
        XCTAssertEqual(VentSuggestionText.settingsFooter, "Suggestions are made on this iPad. Room pictures upload to LabKey only after you approve them.")
    }

    func testThePictureSwitchesAreShort() {
        XCTAssertEqual(SettingsText.saveScanPicturesSwitch, "Save scan pictures")
        XCTAssertEqual(SettingsText.saveVentPicturesSwitch, "Save vent pictures")
    }

    func testTheReleaseNotesPageIsGone() {
        XCTAssertNil(AppMessage(rawValue: "settingsReleaseNotes"), "the page and its text are cut (L10)")
        XCTAssertEqual(AppMessage.releaseNotesWhatsNew.texts, [ReleaseNotesText.whatsNewTitle, ReleaseNotesText.continueButton],
                       "the card has no link to the page any more (B4)")
    }

    /// Polish pass 2026-11-16: the alert after Load Demo Project comes from the package.
    func testTheDemoAlertSaysWhatWasAdded() {
        XCTAssertEqual(SettingsText.demoAddedTitle, "Demo Project Added")
        XCTAssertEqual(SettingsText.demoAddedMessage, "Demo Classroom is now in your project list.")
        XCTAssertTrue(SettingsText.allTexts.contains(SettingsText.demoAddedMessage))
    }

    func testTheTableReadsTheSettingsTexts() {
        XCTAssertEqual(AppMessage.settingsWords.texts, SettingsText.allTexts + [AppWords.findVentsSwitch] + DiagnosticsText.allTexts)
        XCTAssertEqual(AppMessage.settingsWords.place, .settings)
    }

    func testTheReleaseNotesRowShowsTheNewestBuild() throws {
        let data = Data("""
        [{"build": 3, "date": "2026-10-01", "title": "A", "lines": []},
         {"build": 9, "date": "2026-10-09", "title": "B", "lines": []}]
        """.utf8)
        let notes = try ReleaseNotes(data: data)
        XCTAssertEqual(SettingsText.releaseNotesRow, "Release notes")
        XCTAssertEqual(SettingsText.releaseNotesValue(newestBuild: notes.newest?.build), "Build 9")
        XCTAssertEqual(SettingsText.releaseNotesValue(newestBuild: nil), "")
        XCTAssertEqual(notes.newest?.longDate, "9 October 2026")
        XCTAssertEqual(SettingsText.releaseNotesEntryTitle(build: 9, title: "B"), "Build 9, B")
        XCTAssertEqual(SettingsText.releaseNotesBuildLabel(build: 9), "Build 9")
    }

    /// Task 139: from the store version on, the row and the page say the version people see in the App Store.
    func testTheReleaseNotesSayTheVersionWhenAnEntryHasOne() {
        XCTAssertEqual(SettingsText.releaseNotesValue(newestBuild: 104, version: "1.0"), "Version 1.0")
        XCTAssertEqual(SettingsText.releaseNotesBuildLabel(build: 104, version: "1.0"), "Version 1.0")
        XCTAssertEqual(SettingsText.releaseNotesValue(newestBuild: 9, version: nil), "Build 9")
        XCTAssertEqual(SettingsText.releaseNotesBuildLabel(build: 9, version: nil), "Build 9")
        XCTAssertEqual(SettingsText.releaseNotesValue(newestBuild: nil, version: nil), "")
    }
}
