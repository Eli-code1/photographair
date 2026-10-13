import XCTest
@testable import IndoorAirMapperCore

/// Task 53: the session rules of a visit that came back to a room with its saved map.
final class ComeBackSessionRulesTests: XCTestCase {
    func testClosingTheScreenBeforeTheRoomWasFoundEndsTheVisit() {
        // Nothing about the frame is known then, so nothing is kept: the room screen must not
        // say that the session is active.
        XCTAssertEqual(SessionLifetimeRules.decision(for: .annotationClosedBeforeTheRoomWasFound, sessionHoldsThisRoom: true), .end)
        XCTAssertEqual(SessionLifetimeRules.decision(for: .annotationClosedBeforeTheRoomWasFound, sessionHoldsThisRoom: false), .keep)
    }

    func testClosingTheScreenAfterTheRoomWasFoundEndsTheSessionAsAfterAScan() {
        // Task 73: the camera runs only while a camera screen shows. The saved map brings the
        // iPad back the next time one opens.
        XCTAssertEqual(SessionLifetimeRules.decision(for: .annotationClosed, sessionHoldsThisRoom: true), .end)
    }

    // MARK: - Point 3: a room with a world map can come back

    func testAScannedRoomWithAMapCanComeBack() {
        XCTAssertTrue(SessionLifetimeRules.canComeBack(scanStatus: .complete, geometrySource: .roomPlan, hasWorldMap: true))
        XCTAssertFalse(SessionLifetimeRules.canComeBack(scanStatus: .complete, geometrySource: .roomPlan, hasWorldMap: false), "rooms scanned before keep today's rule")
        XCTAssertFalse(SessionLifetimeRules.canComeBack(scanStatus: .notScanned, geometrySource: nil, hasWorldMap: true))
        XCTAssertFalse(SessionLifetimeRules.canComeBack(scanStatus: .complete, geometrySource: .fixture, hasWorldMap: true))
    }

    func testTheRoomScreenSaysNothingAboutComingBack() {
        // Task 73: "Place Samplers and Vents" is offered, and the camera screen says to look
        // around. The room screen has no line about the iPad's place.
        XCTAssertNil(SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: false, canComeBack: true))
    }

    func testARoomWithoutAMapKeepsTodaysNote() {
        XCTAssertEqual(
            SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: false, canComeBack: false),
            SessionLifetimeRules.sessionEndedNote
        )
        XCTAssertEqual(
            SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: false),
            SessionLifetimeRules.sessionEndedNote
        )
    }

    func testWhileTheSessionHoldsTheRoomThereIsNoNoteEither() {
        XCTAssertNil(SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: true, canComeBack: true))
    }

    func testAnnotateInARIsOfferedAgainForARoomThatCanComeBack() {
        let room = UUID()
        XCTAssertTrue(RoomActionsPolicy.showsAnnotateInAR(activeRoomID: nil, roomID: room, canComeBack: true))
        XCTAssertTrue(RoomActionsPolicy.showsAnnotateInAR(activeRoomID: UUID(), roomID: room, canComeBack: true))
        XCTAssertFalse(RoomActionsPolicy.showsAnnotateInAR(activeRoomID: nil, roomID: room, canComeBack: false))
        XCTAssertTrue(RoomActionsPolicy.showsAnnotateInAR(activeRoomID: room, roomID: room, canComeBack: false))
    }

    func testTheNoteIsPlain() {
        for word in ["tracking", "frame", "coordinate", "relocaliz", "features", "\u{2014}"] {
            XCTAssertFalse(SessionLifetimeRules.comeBackNote.lowercased().contains(word), word)
        }
    }
}
