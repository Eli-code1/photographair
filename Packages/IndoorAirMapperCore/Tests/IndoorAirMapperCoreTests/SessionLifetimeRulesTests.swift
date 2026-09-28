import XCTest
@testable import IndoorAirMapperCore

/// When the AR session of a room ends. The app must not depend on ARKit finding its place again
/// after the camera was off, so the session is kept for as long as the user stays in the room.
final class SessionLifetimeRulesTests: XCTestCase {
    private func decision(_ event: SessionLifetimeEvent, sessionHoldsThisRoom: Bool = true) -> SessionLifetimeDecision {
        SessionLifetimeRules.decision(for: event, sessionHoldsThisRoom: sessionHoldsThisRoom)
    }

    func testClosingTheScanCompletionScreenKeepsTheSession() {
        XCTAssertEqual(decision(.scanCompletionClosed), .keep)
    }

    func testClosingTheAnnotationScreenKeepsTheSession() {
        XCTAssertEqual(decision(.annotationClosed), .keep)
    }

    func testLeavingTheRoomScreenEndsTheSession() {
        XCTAssertEqual(decision(.roomScreenDisappeared(roomIsStillOnNavigationPath: false)), .end)
    }

    func testCoveringTheRoomScreenKeepsTheSession() {
        // A screen was pushed or presented on top of the room screen, for example Review in 3D.
        XCTAssertEqual(decision(.roomScreenDisappeared(roomIsStillOnNavigationPath: true)), .keep)
    }

    func testAScanOfAnotherRoomEndsTheSession() {
        XCTAssertEqual(decision(.scanOfAnotherRoomBegan), .end)
    }

    func testEndARSessionEndsTheSession() {
        XCTAssertEqual(decision(.endSessionTapped), .end)
    }

    func testTheAppGoingToTheBackgroundKeepsTheSessionAndVerifiesTheFrameAgain() {
        XCTAssertEqual(decision(.appBackgrounded), .keepAndVerifyFrameAgain)
    }

    func testEventsOfARoomThatTheSessionDoesNotHoldChangeNothing() {
        let events: [SessionLifetimeEvent] = [
            .scanCompletionClosed, .annotationClosed,
            .roomScreenDisappeared(roomIsStillOnNavigationPath: false),
            .roomScreenDisappeared(roomIsStillOnNavigationPath: true),
            .endSessionTapped, .appBackgrounded,
        ]
        for event in events {
            XCTAssertEqual(decision(event, sessionHoldsThisRoom: false), .keep, "\(event)")
        }
    }

    func testAScanOfAnotherRoomEndsWhateverTheSessionHolds() {
        XCTAssertEqual(decision(.scanOfAnotherRoomBegan, sessionHoldsThisRoom: false), .end)
    }

    // MARK: - What the room screen says

    func testNoteWhileTheSessionIsHeld() {
        XCTAssertEqual(
            SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: true),
            "AR session active for this room. You can place samplers and vents in AR until you leave this room."
        )
    }

    func testNoteForAScannedRoomWithoutASession() {
        XCTAssertEqual(
            SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: false),
            "To add or move things, use Review in 3D. To place with the camera again, scan the room as a new room."
        )
    }

    func testNoNoteForARoomThatWasNeverScanned() {
        XCTAssertNil(SessionLifetimeRules.roomNote(scanStatus: .notScanned, geometrySource: nil, sessionHoldsThisRoom: false))
    }

    func testNoNoteForDemonstrationData() {
        XCTAssertNil(SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .fixture, sessionHoldsThisRoom: false))
    }

    func testARoomThatIsBeingScannedHasTheActiveNote() {
        // The capture runs, the room record still says "not scanned".
        XCTAssertEqual(
            SessionLifetimeRules.roomNote(scanStatus: .notScanned, geometrySource: nil, sessionHoldsThisRoom: true),
            SessionLifetimeRules.sessionActiveNote
        )
    }

    /// The room screen shows ONE note about a room whose session ended (Task 12b), and the
    /// owner's rule: what is not available is not offered.
    func testTheRoomScreenHasOneEndedNoteWithoutTechnicalWords() {
        let note = SessionLifetimeRules.sessionEndedNote
        for word in ["tracking", "limited", "frame", "\u{2014}"] {
            XCTAssertFalse(note.lowercased().contains(word), word)
        }
    }

    func testTexts() {
        XCTAssertEqual(SessionLifetimeRules.endSessionButtonTitle, "End AR Session")
        XCTAssertEqual(SessionLifetimeRules.doneButtonTitle, "Done")
        XCTAssertEqual(SessionLifetimeRules.tryAgainButtonTitle, "Try Again")
        XCTAssertEqual(
            SessionLifetimeRules.placeNowNote,
            "Place samplers and vents now, while the AR session for this room is active."
        )
    }
}
