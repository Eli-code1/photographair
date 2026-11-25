import Foundation

/// Audit CO2UI-17: the words of a room's History page (door, window and heating changes), from the package so the word
/// checks read them. The two errors name what failed instead of pasting the system's own text (which can say anything)
/// into the sentence; that text goes to the flight recorder.
public enum RoomChangesText {
    public static let notLoaded = "Leave this page and come back to see this room's changes: the iPad couldn't read them just now."
    public static let notSaved = "Try again to save this change: the iPad couldn't save it just now, and the list is still as it was."
    public static let correctSection = "Correct this entry"
    public static let correctFooter = "The wrong entry stays in the list, marked as corrected. The correction is a new entry at the same time."

    public static var allTexts: [String] { [notLoaded, notSaved, correctSection, correctFooter] }
}
