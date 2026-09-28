import Foundation

/// Which actions the room screen offers.
public enum RoomActionsPolicy {
    /// Live AR annotation needs the session to hold this room's position in the room (after a
    /// restart, another scan, or the end of the session it does not). Without it the action is
    /// not shown at all: a button that only leads to "not available" is noise. The one note about
    /// that is `SessionLifetimeRules.sessionEndedNote` in the session rows.
    public static func showsAnnotateInAR(activeRoomID: UUID?, roomID: UUID) -> Bool {
        activeRoomID == roomID
    }
}
