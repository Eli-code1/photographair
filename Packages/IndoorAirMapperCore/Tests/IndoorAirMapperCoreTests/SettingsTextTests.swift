import XCTest
@testable import IndoorAirMapperCore

/// Design batch E, point 1 (review D, rank 12): Settings in four short sections, the Diagnostics
/// row at the bottom, no Release Notes page.
final class SettingsTextTests: XCTestCase {
    func testSettingsHasFourShortSectionsInThisOrder() {
        XCTAssertEqual(SettingsText.sections.map(SettingsText.title(of:)), ["Vent types", "Research pictures", "Demo", "About"])
    }

    func testTheVersionNamesTheApp() {
        XCTAssertEqual(SettingsText.versionLine(version: "0.2.0", build: "63"), "PhotographAir 0.2.0 (63)")
    }

    func testThePrivacySentenceIsTheFooterUnderAbout() {
        XCTAssertEqual(SettingsText.privacyFooter, "Room scans stay on this iPad unless you export or share them.")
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

    func testTheTableReadsTheSettingsTexts() {
        XCTAssertEqual(AppMessage.settingsWords.texts, SettingsText.allTexts + [AppWords.findVentsSwitch])
        XCTAssertEqual(AppMessage.settingsWords.place, .settings)
    }
}
