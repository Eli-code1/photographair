import XCTest
@testable import IndoorAirMapperCore

/// When the AR session of a room ends. Task 73: the camera runs only while a camera screen shows
/// (the scan flow, placing with the camera). Closing such a screen ends the session, and the map
/// saved with the scan brings the iPad back when a camera screen opens again.
final class SessionLifetimeRulesTests: XCTestCase {
    private func decision(_ event: SessionLifetimeEvent, sessionHoldsThisRoom: Bool = true) -> SessionLifetimeDecision {
        SessionLifetimeRules.decision(for: event, sessionHoldsThisRoom: sessionHoldsThisRoom)
    }

    func testClosingTheScanCompletionScreenEndsTheSession() {
        // "Later" on the scan complete screen: no camera screen shows afterwards.
        XCTAssertEqual(decision(.scanCompletionClosed), .end)
    }

    func testClosingTheAnnotationScreenEndsTheSession() {
        // "Done" on the camera screen: the camera stops with the screen.
        XCTAssertEqual(decision(.annotationClosed), .end)
    }

    func testTheCameraStopsWheneverACameraScreenCloses() {
        // The one rule in one place: every way of leaving a camera screen ends the session.
        for event in [SessionLifetimeEvent.scanCompletionClosed, .annotationClosed, .annotationClosedBeforeTheRoomWasFound] {
            XCTAssertEqual(decision(event), .end, "\(event)")
        }
    }

    func testPlacingTheCO2SensorFromTheRoomScannedScreenKeepsTheScansSession() {
        // Task 111: the Room Scanned screen shows again, a camera screen of the same session.
        XCTAssertEqual(decision(.co2PlacingClosedBackToTheScan), .keep)
        XCTAssertEqual(decision(.co2PlacingClosedBackToTheScan, sessionHoldsThisRoom: false), .keep)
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

    func testTheAppGoingToTheBackgroundKeepsTheSessionAndVerifiesTheFrameAgain() {
        XCTAssertEqual(decision(.appBackgrounded), .keepAndVerifyFrameAgain)
    }

    func testEventsOfARoomThatTheSessionDoesNotHoldChangeNothing() {
        let events: [SessionLifetimeEvent] = [
            .scanCompletionClosed, .annotationClosed,
            .roomScreenDisappeared(roomIsStillOnNavigationPath: false),
            .roomScreenDisappeared(roomIsStillOnNavigationPath: true),
            .appBackgrounded,
        ]
        for event in events {
            XCTAssertEqual(decision(event, sessionHoldsThisRoom: false), .keep, "\(event)")
        }
    }

    func testAScanOfAnotherRoomEndsWhateverTheSessionHolds() {
        XCTAssertEqual(decision(.scanOfAnotherRoomBegan, sessionHoldsThisRoom: false), .end)
    }

    // MARK: - What the room screen says

    func testNoNoteWhileTheSessionIsHeld() {
        // Task 73: the room screen says nothing about the iPad's place. The button is there.
        XCTAssertNil(SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: true))
    }

    func testNoNoteForARoomThatCanComeBack() {
        // The camera screen itself says to look around; the room screen does not repeat it.
        XCTAssertNil(SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: false, canComeBack: true))
    }

    func testNoteForAScannedRoomWithoutASession() {
        XCTAssertEqual(
            SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: false),
            "Use Review in 3D to add or move things. To place with the camera again, scan it as a new room."
        )
    }

    func testNoNoteForARoomThatWasNeverScanned() {
        XCTAssertNil(SessionLifetimeRules.roomNote(scanStatus: .notScanned, geometrySource: nil, sessionHoldsThisRoom: false))
    }

    func testNoNoteForDemonstrationData() {
        XCTAssertNil(SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .fixture, sessionHoldsThisRoom: false))
    }

    func testNoNoteForARoomThatIsBeingScanned() {
        // The capture runs, the room record still says "not scanned".
        XCTAssertNil(SessionLifetimeRules.roomNote(scanStatus: .notScanned, geometrySource: nil, sessionHoldsThisRoom: true))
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
        XCTAssertEqual(SessionLifetimeRules.tryAgainButtonTitle, "Try Again")
    }
}
