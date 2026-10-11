import Foundation

/// Which actions the room screen offers.
public enum RoomActionsPolicy {
    /// Live AR annotation needs the session to hold this room's position in the room (after a
    /// restart, another scan, or the end of the session it does not). Without it the action is
    /// not shown at all: a button that only leads to "not available" is noise. The one note about
    /// that is `SessionLifetimeRules.sessionEndedNote` in the session rows.
    /// Task 53: a room that can come back (`SessionLifetimeRules.canComeBack`) offers it again:
    /// the annotation screen then finds the room with the map saved with its scan.
    public static func showsAnnotateInAR(activeRoomID: UUID?, roomID: UUID, canComeBack: Bool = false) -> Bool {
        activeRoomID == roomID || canComeBack
    }
}
