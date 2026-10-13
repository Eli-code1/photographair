import XCTest
@testable import IndoorAirMapperCore

final class RoomActionsPolicyTests: XCTestCase {
    /// "Place Samplers and Vents" is offered only while the session holds this room. Otherwise the action
    /// is not shown at all, and the room screen points to the 3D review instead.
    func testAnnotateInAROnlyWhileTheSessionHoldsTheRoom() {
        let room = UUID()
        XCTAssertTrue(RoomActionsPolicy.showsAnnotateInAR(activeRoomID: room, roomID: room))
        XCTAssertFalse(RoomActionsPolicy.showsAnnotateInAR(activeRoomID: nil, roomID: room))
        XCTAssertFalse(RoomActionsPolicy.showsAnnotateInAR(activeRoomID: UUID(), roomID: room))
        // The note for a room whose session ended is `SessionLifetimeRules.sessionEndedNote`;
        // RoomActionsPolicy has no second one.
    }
}
