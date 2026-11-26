import XCTest
@testable import IndoorAirMapperCore

/// Design batch B, point 2 (review D, rank 7): the room screen. The big button alone at the
/// top, the rows under it, labelled Name and Number, no explanatory footers, no History row
/// (task 103), no "End AR Session", no dataset counts, the line about an iPad that cannot scan once.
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
    }

    func testTheSessionLinesInPlainWords() {
        // Audit PRES-12: the two notes no screen showed since task 73 are gone with their messages.
        XCTAssertEqual(SessionLifetimeRules.sessionEndedNote, "Use Review in 3D to add or move things. To place with the camera again, scan it as a new room.")
    }

    func testLeavingTheRoomStillEndsTheSession() {
        // E5: no button ends the session by hand; leaving does it (task 10's rule, unchanged).
        XCTAssertEqual(SessionLifetimeRules.decision(for: .roomScreenDisappeared(roomIsStillOnNavigationPath: false), sessionHoldsThisRoom: true), .end)
        XCTAssertEqual(SessionLifetimeRules.decision(for: .roomScreenDisappeared(roomIsStillOnNavigationPath: true), sessionHoldsThisRoom: true), .keep)
    }

    func testTheLinesAreInTheTable() {
        XCTAssertEqual(AppMessage.roomScreenLines.kind, .information)
        XCTAssertEqual(AppMessage.roomScreenLines.place, .roomScreen)
        // Task 103 (the owner: "hide the history from the public view"): no History row, page or footer. Audit CO2UI-17: then
        // the form's headers and the OK of the changes' alert.
        XCTAssertEqual(Array(AppMessage.roomScreenLines.texts.prefix(3)), ["Name", "Number", RoomScreenText.scanFirstLine])
        XCTAssertEqual(AppMessage.roomScreenLines.texts, RoomScreenText.allTexts + RoomChangesText.pageTexts)
        XCTAssertFalse(AppMessage.roomScreenLines.texts.contains("History"))
        for message in [AppMessage.roomScreenLines, .roomSessionEnded] {
            for text in message.texts {
                for word in ["ar session", "annotat", "ar placing", "feature", "\u{2014}", "!"] {
                    XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
                }
            }
        }
    }
}
