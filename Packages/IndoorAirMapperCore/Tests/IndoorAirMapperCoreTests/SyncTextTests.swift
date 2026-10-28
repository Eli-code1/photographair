import XCTest
@testable import IndoorAirMapperCore

/// Task 81: the Sync section of Settings, in the owner's voice and the lab's words.
final class SyncTextTests: XCTestCase {
    func testTheRowsOfTheSection() {
        XCTAssertEqual(SyncText.sectionTitle, "Sync")
        XCTAssertEqual(SyncText.cellularSwitch, "Use cellular")
        XCTAssertEqual(SyncText.pauseSwitch, "Pause sync")
        XCTAssertEqual(SyncText.lastSentNever, "Nothing sent yet")
    }

    /// The owner, 2026-10-27: the status isn't an option. It shows as a line with a mark, never as a
    /// row or a button; there is no Sync now (it sends by itself). Only the two switches are rows.
    func testTheSectionHasNoSyncNowButton() {
        XCTAssertFalse(SyncText.allTexts.contains("Sync now"))
    }

    func testEachStatusHasALook() {
        XCTAssertEqual(SyncText.look(of: .everythingSent), .done)
        XCTAssertEqual(SyncText.look(of: .sending(filesLeft: 3)), .sending)
        XCTAssertEqual(SyncText.look(of: .tryingAgain(filesLeft: 3)), .waiting)
        XCTAssertEqual(SyncText.look(of: .held(.noConnection, filesLeft: 3)), .waiting)
        XCTAssertEqual(SyncText.look(of: .held(.lowBattery, filesLeft: 3)), .waiting)
        XCTAssertEqual(SyncText.look(of: .waitingForWiFi), .waiting)
        XCTAssertEqual(SyncText.look(of: .paused), .paused)
        XCTAssertEqual(SyncText.look(of: .held(.paused, filesLeft: 3)), .paused)
        XCTAssertEqual(SyncText.look(of: .labRefused), .refused)
        XCTAssertEqual(SyncText.look(of: .notSetUp), .off)
        XCTAssertEqual(SyncText.look(of: .held(.notSetUp, filesLeft: 0)), .off)
    }

    func testTheLastSentLineSitsUnderTheStatus() {
        let text = SyncText.lastSentLine(SyncTestFixtures.day, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertTrue(text.hasPrefix("Last sent "), text)
        XCTAssertTrue(text.contains("2026"), text)
        XCTAssertEqual(SyncText.lastSentLine(nil, timeZone: .current), "Nothing sent yet")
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

    /// The owner, 2026-10-27: pictures with people stay on the iPad, and the footer says so.
    func testTheFooterSaysPicturesWithPeopleStay() {
        XCTAssertTrue(SyncText.footer.contains("Pictures go only after you check them on the room's screen, and any with people in them stay on the iPad."), SyncText.footer)
    }

    func testTheTableReadsTheSyncTexts() {
        XCTAssertEqual(AppMessage.settingsSync.texts, SyncText.allTexts)
        XCTAssertEqual(AppMessage.settingsSync.place, .settings)
        XCTAssertEqual(AppMessage.settingsSync.kind, .information)
    }

}
