import Foundation

/// Plain texts of the live annotation screen. None of them uses "tracking", "limited", or
/// "frame" (owner: people will not know what that means). Whether a waiting position may be
/// stored is decided by `PendingPositionRule`, whose messages are used as they are.
public enum AnnotateMarkingTexts {
    /// When aiming is refused and the session has no message of its own.
    public static let cannotPlaceNowMessage = "Marking is not possible right now. Move the iPad slowly and look around the room."
    /// In a placement form when the position was found while the iPad was unsure of it.
    public static let uncertainPositionNote = "The iPad was not sure of its position when you marked this. Mark it again if the spot looks off."
    /// Under a refusal in a placement form: keeps what was typed and aims again.
    public static let aimAgainTitle = "Aim Again"
}
