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
        XCTAssertEqual(SyncText.look(of: .labKeyUnavailable), .waiting, "task 150: away for now, calm")
        XCTAssertEqual(SyncText.look(of: .notSetUp), .off)
        XCTAssertEqual(SyncText.look(of: .held(.notSetUp, filesLeft: 0)), .off)
    }

    func testTheLastSentLineSitsUnderTheStatus() {
        let text = SyncText.lastSentLine(SyncTestFixtures.day, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertTrue(text.hasPrefix("Last sent "), text)
        XCTAssertTrue(text.contains("2026"), text)
        XCTAssertEqual(SyncText.lastSentLine(nil, timeZone: .current), "Nothing sent yet")
    }

    func testNoTextNamesTheMachinery() {
        for text in SyncText.allTexts {
            for word in ["server", "backend", "auth", "webdav", "api", "tracking", "frame", "coordinate", "relocaliz", "feature", "\u{2014}", "please", "!"] {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
        XCTAssertTrue(SyncText.footer.contains("upload to LabKey"))
        XCTAssertTrue(SyncText.allTexts.contains("The lab didn't take the last send, so the iPad will try again."), "task 87")
        XCTAssertTrue(SyncText.allTexts.contains("LabKey connection is temporarily unavailable."), "task 150")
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

    /// A person checks each picture and the ones they mark stay; the footer promises no more than that.
    func testTheFooterSaysAPersonChecksAndMarkedPicturesStay() {
        XCTAssertTrue(SyncText.footer.contains("Pictures upload only after you approve them on the room's screen. Any you mark to keep stay on the iPad."), SyncText.footer)
    }

    /// Pause leaves what's under way going; only Send to the lab stops everything.
    func testTheFooterSaysWhatPauseLeavesGoing() {
        XCTAssertFalse(SyncText.footer.contains("nothing left the iPad"), SyncText.footer)
        XCTAssertTrue(SyncText.footer.contains("What's already under way still finishes"), SyncText.footer)
        XCTAssertTrue(SyncText.footer.contains("To stop everything, turn off Send to the lab."), SyncText.footer)
    }

    /// Polish pass 2026-11-16: "Everything sent" over "Nothing sent yet" read as a contradiction. With nothing
    /// waiting and nothing sent yet, the status says all there is; the small line is left out. Every other status
    /// keeps it.
    func testEverythingSentHasNoNothingSentYetLineUnderIt() {
        let sentAt = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(SyncText.detailLine(for: .everythingSent, lastSentAt: nil))
        XCTAssertEqual(SyncText.detailLine(for: .everythingSent, lastSentAt: sentAt), SyncText.lastSentLine(sentAt))
        XCTAssertEqual(SyncText.detailLine(for: .notSending, lastSentAt: nil), "Nothing sent yet")
        XCTAssertEqual(SyncText.detailLine(for: .sending(filesLeft: 3), lastSentAt: nil), "Nothing sent yet")
        XCTAssertEqual(SyncText.detailLine(for: .paused, lastSentAt: sentAt), SyncText.lastSentLine(sentAt))
    }

    func testTheTableReadsTheSyncTexts() {
        XCTAssertEqual(AppMessage.settingsSync.texts, SyncText.allTexts)
        XCTAssertEqual(AppMessage.settingsSync.place, .settings)
        XCTAssertEqual(AppMessage.settingsSync.kind, .information)
    }
}
