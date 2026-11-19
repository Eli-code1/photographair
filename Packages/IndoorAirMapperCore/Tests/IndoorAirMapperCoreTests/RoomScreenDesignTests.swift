import XCTest
@testable import IndoorAirMapperCore

/// Design batch B, point 2 (review D, rank 7): the room screen. The big button alone at the
/// top, the rows under it, labelled Name and Number, no explanatory footers, one History row,
/// no "End AR Session", no dataset counts, the line about an iPad that cannot scan once.
final class RoomScreenDesignTests: XCTestCase {
    private func layout(scanned: Bool, offers: Bool = false, lists: Bool = true) -> RoomActionsLayout {
        RoomFirstButtonRule.layout(isScanned: scanned, offersAnnotateInAR: offers, listsCandidates: lists)
    }

    func testTheRowsUnderTheBigButtonInTheOrderOfTheWork() {
        XCTAssertEqual(RoomScreenRules.rows(of: layout(scanned: false)), [])
        XCTAssertEqual(RoomScreenRules.rows(of: layout(scanned: true)), [.reviewIn3D, .vents, .scanAgain])
        XCTAssertEqual(RoomScreenRules.rows(of: layout(scanned: true, offers: true)), [.reviewIn3D, .vents, .placeSamplersAndVents, .scanAgain])
        XCTAssertEqual(RoomScreenRules.rows(of: layout(scanned: true, offers: true, lists: false)), [.reviewIn3D, .placeSamplersAndVents, .scanAgain])
    }

    func testTheCannotScanLineIsShownOnceAndOnlyWithoutAScanner() {
        for scanned in [false, true] {
            XCTAssertTrue(RoomScreenRules.showsCannotScanLine(isLiDARSupported: false, layout: layout(scanned: scanned)))
            XCTAssertFalse(RoomScreenRules.showsCannotScanLine(isLiDARSupported: true, layout: layout(scanned: scanned)))
        }
    }

    func testTheFormLabels() {
        XCTAssertEqual(RoomScreenText.nameLabel, "Name")
        XCTAssertEqual(RoomScreenText.numberLabel, "Number")
        XCTAssertEqual(RoomScreenText.historyTitle, "History")
    }

    func testTheHistoryRowSaysHowManyChanges() {
        XCTAssertEqual(RoomScreenText.historyValue(count: 0), "No changes")
        XCTAssertEqual(RoomScreenText.historyValue(count: 1), "1 change")
        XCTAssertEqual(RoomScreenText.historyValue(count: 3), "3 changes")
    }

    func testTheSessionLinesInPlainWords() {
        XCTAssertEqual(SessionLifetimeRules.sessionActiveNote, "You can place with the camera until you leave this room.")
        XCTAssertEqual(SessionLifetimeRules.comeBackNote, "Place with the camera again: open it and look around the room.")
    }

    func testLeavingTheRoomStillEndsTheSession() {
        // E5: no button ends the session by hand; leaving does it (task 10's rule, unchanged).
        XCTAssertEqual(SessionLifetimeRules.decision(for: .roomScreenDisappeared(roomIsStillOnNavigationPath: false), sessionHoldsThisRoom: true), .end)
        XCTAssertEqual(SessionLifetimeRules.decision(for: .roomScreenDisappeared(roomIsStillOnNavigationPath: true), sessionHoldsThisRoom: true), .keep)
    }

    func testTheLinesAreInTheTable() {
        XCTAssertEqual(AppMessage.roomScreenLines.kind, .information)
        XCTAssertEqual(AppMessage.roomScreenLines.place, .roomScreen)
        XCTAssertEqual(AppMessage.roomScreenLines.texts, ["Name", "Number", RoomScreenText.scanFirstLine, "History", "No changes", "3 changes", RoomScreenText.historyFooter])
        // Polish pass 2026-11-16: the History page's footer says what a person can do, with contractions or none needed.
        XCTAssertEqual(RoomScreenText.historyFooter, "Every change of a door, a window, or the heating answer is kept for good. To correct a wrong entry, open it.")
        XCTAssertFalse(RoomScreenText.historyFooter.contains("cannot"))
        for message in [AppMessage.roomScreenLines, .roomSessionActive, .roomComeBack] {
            for text in message.texts {
                for word in ["ar session", "annotat", "ar placing", "feature", "\u{2014}", "!"] {
                    XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
                }
            }
        }
    }
}
