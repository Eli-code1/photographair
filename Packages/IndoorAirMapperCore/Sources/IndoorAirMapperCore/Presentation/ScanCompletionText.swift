import Foundation

/// Design batch B, point 1 (review D, rank 6): the words of the scan complete screen besides
/// the notices: the title, and the one big button with a plain "Later" under it. Task b85: the
/// line "Looking for vents" with its spinner is gone; the candidates are listed instead
/// (`ScanCompletionVents`), under the words of the Possible Vents list.
public enum ScanCompletionText {
    /// The one big button: the same words as the room screen's next step.
    public static let placeButton = "Place Samplers and Vents"
    /// Closes the screen. The room can be placed later.
    public static let laterButton = "Later"

    /// The title of the folded notices: "1 note", "2 notes".
    public static func notesTitle(count: Int) -> String {
        count == 1 ? "1 note" : "\(count) notes"
    }
}
