import XCTest
@testable import IndoorAirMapperCore

/// Design batch E, point 3 (review D, rank 14): the projects and project screens.
final class ProjectScreenTextTests: XCTestCase {
    func testARoomRowIsTheNameAndOneLine() {
        XCTAssertEqual(RoomCardFormatter.rowLine(scanStatus: .complete, samplerCount: 2, ventCount: 3), "Scanned, 2 samplers, 3 vents")
        XCTAssertEqual(RoomCardFormatter.rowLine(scanStatus: .complete, samplerCount: 1, ventCount: 0), "Scanned, 1 sampler, 0 vents")
        XCTAssertEqual(RoomCardFormatter.rowLine(scanStatus: .notScanned, samplerCount: 0, ventCount: 0), "Not scanned yet")
        XCTAssertFalse(RoomCardFormatter.rowLine(scanStatus: .complete, samplerCount: 0, ventCount: 0).contains("\u{2713}"), "no check mark standing in for words")
    }

    func testOnlyARoomNotScannedYetHasAnActionOnItsRow() {
        XCTAssertEqual(RoomFirstButtonRule.projectRowAction(scanStatus: .notScanned), "Scan Room")
        XCTAssertNil(RoomFirstButtonRule.projectRowAction(scanStatus: .complete), "View Room is cut: the row is the link (D4)")
    }

    func testTheProjectScreenWords() {
        XCTAssertEqual(ProjectScreenText.roomsHeader, "Rooms")
        XCTAssertEqual(ProjectScreenText.addRoom, "Add Room")
        XCTAssertEqual(ProjectScreenText.export, "Export")
        XCTAssertEqual(ProjectScreenText.newRoomPlaceholder, "Room 214")
    }

    /// Review of task 101 (minor 5): the projects list's last typed words, the same words, now in the table.
    func testTheProjectsListWords() {
        XCTAssertEqual(ProjectScreenText.swipeDelete, "Delete")
        XCTAssertEqual(ProjectScreenText.newProject, "New Project")
        XCTAssertEqual(ProjectScreenText.settings, "Settings")
        XCTAssertEqual(ProjectScreenText.cancel, "Cancel")
        XCTAssertEqual(ProjectScreenText.ok, "OK")
        for text in [ProjectScreenText.swipeDelete, ProjectScreenText.newProject, ProjectScreenText.settings, ProjectScreenText.cancel, ProjectScreenText.ok] {
            XCTAssertTrue(ProjectScreenText.allTexts.contains(text), text)
        }
    }

    func testAnIPadWithoutTheScannerGetsOneQuietLine() throws {
        let notice = try XCTUnwrap(DeviceSupportNotice.notice(scannerAvailable: false))
        XCTAssertEqual(notice.quietLine, "This iPad can't scan rooms, but you can still review rooms in 3D and export.")
        XCTAssertEqual(notice.detailsTitle, "Which iPad and iPhone Models Work?")
        XCTAssertEqual(AppMessage.deviceCannotScan.kind, .information, "nothing to do now, so not a warning (A3)")
        XCTAssertEqual(AppMessage.deviceCannotScan.texts, [notice.quietLine, notice.detailsTitle])
    }

    func testTheTableReadsTheProjectScreenWords() {
        for text in ProjectScreenText.allTexts {
            XCTAssertTrue(AppMessage.projectsWords.texts.contains(text), text)
        }
        XCTAssertTrue(AppMessage.projectsWords.texts.contains(RoomCardFormatter.rowLine(scanStatus: .complete, samplerCount: 2, ventCount: 3)))
    }
    /// Build 79 (status audit row 12): the project's typed details as a summary at the top, like a
    /// Calendar event: the site on its own line, then the investigator and the date on one line. No labels.
    func testTheSummaryIsTheSiteThenTheInvestigatorAndTheDate() {
        XCTAssertEqual(ProjectScreenText.summaryLines(site: "Demo Building", investigator: "Demo Investigator", date: "November 1, 2026"),
                       ["Demo Building", "Demo Investigator, November 1, 2026"])
        XCTAssertEqual(ProjectScreenText.summaryLines(site: nil, investigator: "Demo Investigator", date: "November 1, 2026"),
                       ["Demo Investigator, November 1, 2026"])
        XCTAssertEqual(ProjectScreenText.summaryLines(site: "Demo Building", investigator: nil, date: "November 1, 2026"),
                       ["Demo Building", "November 1, 2026"])
        XCTAssertEqual(ProjectScreenText.summaryLines(site: "  ", investigator: " ", date: "November 1, 2026"),
                       ["November 1, 2026"], "a blank typed value is left out")
    }

    /// Build 79: the storage line on the projects screen is calm, a line and not a red bar.
    func testTheStorageLineIsCalm() {
        XCTAssertEqual(AppMessage.projectsStorageNotOpened.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.projectsStorageNotOpened.kind.look, .calmLine)
        XCTAssertEqual(AppMessage.projectsStorageNotOpened.place, .firstScreen)
        XCTAssertEqual(AppMessage.projectsStorageNotOpened.texts, [ProjectScreenText.storageNotOpened])
        XCTAssertEqual(ProjectScreenText.storageNotOpened,
                       "Free up storage space on the iPad, then restart the app. The app couldn't open its storage, so what you make now won't be kept.")
        XCTAssertFalse(ProjectScreenText.storageNotOpened.contains(":"), "two sentences, no colon (polish pass 2026-11-16)")
    }

    /// Polish pass 2026-11-16: the delete question comes from the package and calls them pictures, the app's one word.
    func testTheDeleteQuestionSaysPicturesAndIsInTheTable() {
        XCTAssertEqual(ProjectScreenText.deleteQuestion(projectName: "Demo Classroom"), "Delete Demo Classroom?")
        XCTAssertEqual(ProjectScreenText.deleteQuestion(projectName: nil), "Delete this project?")
        XCTAssertEqual(ProjectScreenText.deleteButton, "Delete Project")
        XCTAssertEqual(ProjectScreenText.deleteMessage, "This removes the project, its rooms, and their pictures from this iPad. You can't undo it.")
        XCTAssertFalse(ProjectScreenText.deleteMessage.contains("photos"))
        XCTAssertTrue(AppMessage.projectsWords.texts.contains(ProjectScreenText.deleteMessage))
    }
}
