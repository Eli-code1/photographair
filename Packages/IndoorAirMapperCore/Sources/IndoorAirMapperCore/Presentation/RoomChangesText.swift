import Foundation

/// Audit CO2UI-17: the words of a room's History page (door, window and heating changes), from the package so the word
/// checks read them. The two errors name what failed instead of pasting the system's own text (which can say anything)
/// into the sentence; that text goes to the flight recorder.
public enum RoomChangesText {
    public static let notLoaded = "Leave this page and come back to see this room's changes: the iPad couldn't read them just now."
    public static let notSaved = "Try again to save this change: the iPad couldn't save it just now, and the list is still as it was."
    public static let correctSection = "Correct this entry"
    public static let correctFooter = "The wrong entry stays in the list, marked as corrected. The correction is a new entry at the same time."

    /// The Add a Change sheet.
    public static let addChangeTitle = "Add a Change"
    public static let whatChangedLabel = "What changed"
    public static let newStateLabel = "New state"
    public static let whenLabel = "When"
    public static let noteHeader = "Note"
    public static let optionalPlaceholder = "Optional"
    public static let cancelButton = "Cancel"
    public static let saveButton = "Save"
    /// One entry's sheet.
    public static let entryTitle = "Change"
    public static let closeButton = "Close"
    public static let notePlaceholder = "Note"
    public static let addNoteButton = "Add Note"
    public static let addNoteSection = "Add a note"
    public static let reallyWasLabel = "It was really"
    public static let whyPlaceholder = "Why (optional)"
    public static let saveCorrectionButton = "Save Correction"
    public static let okButton = "OK"

    /// The two errors (`AppMessage.roomChangesNotSaved`, should know).
    public static var errorTexts: [String] { [notLoaded, notSaved] }
    /// The page's labels, headers and buttons (`AppMessage.roomScreenLines`, information).
    public static var pageTexts: [String] {
        [correctSection, correctFooter, addChangeTitle, whatChangedLabel, newStateLabel, whenLabel, noteHeader, optionalPlaceholder,
         cancelButton, saveButton, entryTitle, closeButton, addNoteButton, addNoteSection, reallyWasLabel, whyPlaceholder,
         saveCorrectionButton, okButton]
    }

    public static var allTexts: [String] { errorTexts + pageTexts }
}
