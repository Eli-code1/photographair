import XCTest
@testable import IndoorAirMapperCore

/// Task 81: the Sync section of Settings, in the owner's voice and the lab's words.
final class SyncTextTests: XCTestCase {
    func testTheRowsOfTheSection() {
        XCTAssertEqual(SyncText.sectionTitle, "Sync")
        XCTAssertEqual(SyncText.syncNowRow, "Sync now")
        XCTAssertEqual(SyncText.cellularSwitch, "Use cellular")
        XCTAssertEqual(SyncText.pauseSwitch, "Pause sync")
        XCTAssertEqual(SyncText.lastSentLabel, "Last sent")
        XCTAssertEqual(SyncText.lastSentNever, "Nothing yet")
    }

    func testTheSectionSitsUnderAbout() {
        XCTAssertEqual(SettingsText.sections.map(SettingsText.title(of:)), ["About", "Sync", "Vent types", "Research pictures", "Demo"])
    }

    func testNoTextNamesTheMachinery() {
        for text in SyncText.allTexts {
            for word in ["upload", "server", "backend", "auth", "labkey", "webdav", "api", "tracking", "frame", "coordinate", "relocaliz", "feature", "\u{2014}", "please", "!"] {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
        XCTAssertTrue(SyncText.footer.contains("sent to the lab"))
        XCTAssertTrue(SyncText.allTexts.contains("The lab didn't take the last send. It tries again."), "task 87")
    }

    /// Task 88: the iPad sends while the app is open and for a short while after, so the footer says so.
    func testTheFooterSaysWhenTheIPadSends() {
        XCTAssertTrue(SyncText.footer.contains("while the app is open"), SyncText.footer)
        XCTAssertTrue(SyncText.footer.contains("a short while after"), SyncText.footer)
        XCTAssertFalse(SyncText.footer.lowercased().contains("background"), "the screen doesn't name the machinery")
    }

    /// Task 90: it also sends while the iPad charges on Wi-Fi, with the app closed.
    func testTheFooterSaysItAlsoSendsWhileTheIPadCharges() {
        XCTAssertTrue(SyncText.footer.contains("while the iPad charges on Wi-Fi"), SyncText.footer)
        XCTAssertTrue(SyncText.footer.contains("Pause it"), SyncText.footer)
    }

    func testTheTableReadsTheSyncTexts() {
        XCTAssertEqual(AppMessage.settingsSync.texts, SyncText.allTexts)
        XCTAssertEqual(AppMessage.settingsSync.place, .settings)
        XCTAssertEqual(AppMessage.settingsSync.kind, .information)
    }

    func testTheLastSentValueIsADateAndTime() {
        let text = SyncText.lastSentValue(SyncTestFixtures.day, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertTrue(text.contains("2026"), text)
        XCTAssertEqual(SyncText.lastSentValue(nil, timeZone: .current), "Nothing yet")
    }
}
