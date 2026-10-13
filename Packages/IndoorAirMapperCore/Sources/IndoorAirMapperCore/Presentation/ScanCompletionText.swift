import Foundation

/// Design batch B, point 1 (review D, rank 6): the words of the scan complete screen besides
/// the notices. Three lines: the title, the line while the vents are looked for, and the one
/// big button with a plain "Later" under it.
public enum ScanCompletionText {
    /// Shown with a small spinner while the vent search runs (it runs until the room is left).
    public static let lookingForVents = "Looking for vents"
    /// The one big button: the same words as the room screen's next step.
    public static let placeButton = "Place Samplers and Vents"
    /// Closes the screen. The room can be placed later.
    public static let laterButton = "Later"

    /// The title of the folded notices: "1 note", "2 notes".
    public static func notesTitle(count: Int) -> String {
        count == 1 ? "1 note" : "\(count) notes"
    }
}
