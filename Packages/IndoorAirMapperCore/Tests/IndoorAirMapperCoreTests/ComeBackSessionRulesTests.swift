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

    func testClosingTheScreenAfterTheRoomWasFoundKeepsTheSessionAsAfterAScan() {
        XCTAssertEqual(SessionLifetimeRules.decision(for: .annotationClosed, sessionHoldsThisRoom: true), .keep)
    }

    // MARK: - Point 3: a room with a world map can come back

    func testAScannedRoomWithAMapCanComeBack() {
        XCTAssertTrue(SessionLifetimeRules.canComeBack(scanStatus: .complete, geometrySource: .roomPlan, hasWorldMap: true))
        XCTAssertFalse(SessionLifetimeRules.canComeBack(scanStatus: .complete, geometrySource: .roomPlan, hasWorldMap: false), "rooms scanned before keep today's rule")
        XCTAssertFalse(SessionLifetimeRules.canComeBack(scanStatus: .notScanned, geometrySource: nil, hasWorldMap: true))
        XCTAssertFalse(SessionLifetimeRules.canComeBack(scanStatus: .complete, geometrySource: .fixture, hasWorldMap: true))
    }

    func testTheRoomScreenSaysHowToComeBack() {
        XCTAssertEqual(
            SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: false, canComeBack: true),
            "AR placing opens again when the app finds the room. Open Annotate in AR and look around."
        )
        XCTAssertEqual(SessionLifetimeRules.comeBackNote, AppMessage.roomComeBack.texts.first)
        XCTAssertEqual(AppMessage.roomComeBack.kind, .information)
        XCTAssertEqual(AppMessage.roomComeBack.place, .roomScreen)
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

    func testWhileTheSessionHoldsTheRoomTheActiveNoteStays() {
        XCTAssertEqual(
            SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: true, canComeBack: true),
            SessionLifetimeRules.sessionActiveNote
        )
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
