import Foundation

/// Plain texts of the live annotation screen. None of them uses "tracking", "limited", or
/// "frame" (owner: people will not know what that means). Whether a waiting position may be
/// stored is decided by `PendingPositionRule`, whose messages are used as they are.
public enum AnnotateMarkingTexts {
    /// When aiming is refused and the session has no message of its own.
    public static let cannotPlaceNowMessage = "Marking has to wait a moment: move the iPad slowly and look around the room."
    /// In a placement form when the position was found while the iPad was unsure of it.
    public static let uncertainPositionNote = "The iPad wasn't sure of its position when you marked this, so mark it again if the spot looks off."
    /// Under a refusal in a placement form: keeps what was typed and aims again.
    public static let aimAgainTitle = "Aim Again"

    // Audit ANNO-12: the texts below were written in the app, where the word tests didn't read them.
    /// Photo with the camera not running.
    public static let noPhotoCameraOff = "The camera isn't running, so no picture was taken. Wait until the camera view shows, then try again."
    /// The camera's picture couldn't be made into a photo file.
    public static let photoNotMade = "The iPad couldn't make the picture, so nothing was saved. The room is still saved, so try again."
    /// The aim hint while placing a vent of a type.
    public static func aimAtVentCenter(_ type: HVACType) -> String {
        "Aim at the center of the \(ReviewInspectorFormatter.title(for: type).lowercased()) vent"
    }
    public static let aimAtFirstPoint = "Aim at the first point"
    public static let aimAtNewPosition = "Aim at the new position"
    /// Added under a refusal to place, on a line of its own.
    public static let nothingSavedLine = "Nothing was saved."
}
