import XCTest
@testable import IndoorAirMapperCore

/// Design batch B, point 1 (review D, rank 6): the scan complete screen in three lines. "Room
/// Scanned", "Looking for vents" while the search runs, one big "Place Samplers and Vents" and
/// a plain "Later". The other notices fold under a left-aligned "N notes".
final class ScanCompleteThreeLinesTests: XCTestCase {
    private func screen(
        verdict: ScanAlignmentVerdict?, warnings: [String] = [], positionIsConfirmed: Bool = true
    ) -> ScanCompletionScreen {
        ScanCompletionScreen.of(
            choiceError: nil, verdict: verdict, notChecked: nil, result: nil,
            positionIsConfirmed: positionIsConfirmed, canCheckPosition: true, warnings: warnings
        )
    }

    func testTheThreeLines() {
        XCTAssertEqual(ScanRules.completionTitle, "Room Scanned")
        XCTAssertEqual(ScanCompletionText.lookingForVents, "Looking for vents")
        XCTAssertEqual(ScanCompletionAction.continueToAnnotation.title, "Place Samplers and Vents")
        XCTAssertEqual(ScanCompletionAction.done.title, "Later")
    }

    func testOneTitleForEveryScanTheSignSaysTheRest() {
        for verdict in [ScanAlignmentVerdict?.none, .aligned, .suspect, .insufficientData] {
            XCTAssertEqual(screen(verdict: verdict).title, "Room Scanned", "\(String(describing: verdict))")
        }
        XCTAssertEqual(screen(verdict: .aligned).sign, .done)
        XCTAssertEqual(screen(verdict: .suspect).sign, .again)
        XCTAssertEqual(screen(verdict: .insufficientData).sign, .information)
    }

    func testTheNotesSayHowManyThereAre() {
        XCTAssertEqual(ScanCompletionText.notesTitle(count: 1), "1 note")
        XCTAssertEqual(ScanCompletionText.notesTitle(count: 2), "2 notes")
        XCTAssertNil(screen(verdict: .aligned).notesTitle, "a scan that is fine has no notes")
        let shown = screen(verdict: .suspect, warnings: [ScanRules.emptyScanWarning, ScanRules.modelFileWarning])
        XCTAssertEqual(shown.notices.more.count, 2)
        XCTAssertEqual(shown.notesTitle, "2 notes")
        let one = screen(verdict: .aligned, warnings: [ScanRules.modelFileWarning])
        XCTAssertEqual(one.notesTitle, "1 note")
    }

    func testTheInvitationLineIsGone() {
        // F15: the button says it. The room screen's note stays one line.
        XCTAssertEqual(AppMessage.roomSessionActive.texts, [SessionLifetimeRules.sessionActiveNote])
        for message in AppMessage.allCases {
            for text in message.texts {
                XCTAssertFalse(text.contains("Place samplers and vents now"), message.rawValue)
            }
        }
    }

    func testTheLinesAreInTheTable() {
        XCTAssertEqual(AppMessage.scanCompleteLines.kind, .information)
        XCTAssertEqual(AppMessage.scanCompleteLines.place, .scanCompletion)
        XCTAssertEqual(
            AppMessage.scanCompleteLines.texts,
            ["Room Scanned", "Looking for vents", "2 notes", "Place Samplers and Vents", "Later"]
        )
    }

    func testNoLineUsesAWordOfTheMachinery() {
        for text in AppMessage.scanCompleteLines.texts {
            for word in ["feature", "candidate", "ar session", "annotat", "geometry", "tracking", "frame", "\u{2014}", "!"] {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
    }
}
