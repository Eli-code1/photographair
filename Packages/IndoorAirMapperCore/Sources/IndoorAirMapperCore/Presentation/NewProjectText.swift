import Foundation

/// Audit CO2UI-17: the words of the New Project form, from the package so the word checks read them (they were typed
/// in the view).
public enum NewProjectText {
    public static let title = "New Project"
    public static let nameHeader = "Name"
    public static let namePlaceholder = "Project name"
    public static let nameFooter = "Required."
    public static let detailsHeader = "Details"
    public static let sitePlaceholder = "Building or site"
    public static let dateHeader = "Date"
    /// VoiceOver's hint on the date row.
    public static let dateHint = "Shows the calendar"
    public static let notesHeader = "Notes"
    public static let cancelButton = "Cancel"
    public static let createButton = "Create"
    public static let okButton = "OK"

    public static var allTexts: [String] {
        [title, nameHeader, namePlaceholder, nameFooter, detailsHeader, sitePlaceholder, dateHeader, dateHint, notesHeader,
         cancelButton, createButton, okButton]
    }
}
