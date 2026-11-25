import Foundation

/// Audit CO2UI-17: the words of a room's door, window and heating changes, from the package so the word checks read
/// them. The error names what failed instead of pasting the system's own text (which can say anything) into the
/// sentence; that text goes to the flight recorder. Task 103 (the owner): the History page and its sheets are gone
/// from the screens, so only the error of the answer for all doors or windows and its OK are left.
public enum RoomChangesText {
    public static let notSaved = "Try again to save this change: the iPad couldn't save it just now."
    public static let okButton = "OK"

    /// The error (`AppMessage.roomChangesNotSaved`, should know).
    public static var errorTexts: [String] { [notSaved] }
    /// The alert's button (`AppMessage.roomScreenLines`, information).
    public static var pageTexts: [String] { [okButton] }

    public static var allTexts: [String] { errorTexts + pageTexts }
}
