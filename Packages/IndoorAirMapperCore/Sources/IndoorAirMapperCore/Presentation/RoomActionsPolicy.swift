import Foundation

/// Which actions the room screen offers.
public enum RoomActionsPolicy {
    /// Shown in place of "Annotate in AR" when it is not available.
    public static let useReviewNote = "To add or move things, use Review in 3D."

    /// Live AR annotation needs the session to hold this room's position in the room (after a
    /// restart, another scan, or the end of the session it does not). Without it the action is
    /// not shown at all: a button that only leads to "not available" is noise.
    public static func showsAnnotateInAR(activeRoomID: UUID?, roomID: UUID) -> Bool {
        activeRoomID == roomID
    }
}
