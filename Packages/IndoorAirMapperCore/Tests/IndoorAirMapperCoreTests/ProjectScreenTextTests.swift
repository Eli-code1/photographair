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

    func testAnIPadWithoutTheScannerGetsOneQuietLine() throws {
        let notice = try XCTUnwrap(DeviceSupportNotice.notice(scannerAvailable: false))
        XCTAssertEqual(notice.quietLine, "This iPad can't scan rooms, but you can still review rooms in 3D and export.")
        XCTAssertEqual(notice.detailsTitle, "Which iPads work?")
        XCTAssertEqual(AppMessage.deviceCannotScan.kind, .information, "nothing to do now, so not a warning (A3)")
        XCTAssertEqual(AppMessage.deviceCannotScan.texts, [notice.quietLine, notice.detailsTitle])
    }

    func testTheTableReadsTheProjectScreenWords() {
        for text in ProjectScreenText.allTexts {
            XCTAssertTrue(AppMessage.projectsWords.texts.contains(text), text)
        }
        XCTAssertTrue(AppMessage.projectsWords.texts.contains(RoomCardFormatter.rowLine(scanStatus: .complete, samplerCount: 2, ventCount: 3)))
    }
}
