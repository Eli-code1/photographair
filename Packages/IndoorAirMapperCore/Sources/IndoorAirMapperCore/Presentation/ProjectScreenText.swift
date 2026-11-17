import Foundation

/// Design batch E, point 3 (review D, rank 14): the words of the project screen.
public enum ProjectScreenText {
    /// D2: a normal section header.
    public static let roomsHeader = "Rooms"
    /// D6: "Another" was wrong for the first room.
    public static let addRoom = "Add Room"
    /// D8: in the toolbar.
    public static let export = "Export"
    /// D7: the example is the placeholder of the name field; no sentence under the title.
    public static let newRoomPlaceholder = "Room 214"
    public static let noRoomsYet = "No rooms yet."
    /// A9: the empty projects screen, without the privacy sentence (it is in Settings, About).
    public static let noProjectsTitle = "No Projects Yet"
    public static let noProjectsLine = "Create a project for each site you document, then scan its rooms."

    /// Build 79 (status audit row 12): the project's typed details at the top of its screen, like a
    /// Calendar event's header: the site on its own line, then the investigator and the date on one
    /// line. No labels, no values pushed to the right. A blank typed value is left out.
    public static func summaryLines(site: String?, investigator: String?, date: String) -> [String] {
        func typed(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        let byline = [typed(investigator), date].compactMap { $0 }.joined(separator: ", ")
        return [typed(site), byline].compactMap { $0 }
    }

    /// Build 79: when the project storage can't be opened, a calm line at the top of the projects
    /// screen (`AppMessage.projectsStorageNotOpened`, should know), not white words on a red bar. Also
    /// the detail of System Status's storage row. Not in `allTexts`: that list is information.
    /// Polish pass 2026-11-16: two sentences in place of the colon.
    public static let storageNotOpened = "Free up storage space on the iPad, then restart the app. The app couldn't open its storage, so what you make now won't be kept."

    /// Polish pass 2026-11-16: the question before a project is deleted, from the package like every other text.
    /// "Pictures", the app's one word for them (it said "photos").
    public static func deleteQuestion(projectName: String?) -> String {
        "Delete \(projectName ?? "this project")?"
    }
    public static let deleteButton = "Delete Project"
    public static let deleteMessage = "This removes the project, its rooms, and their pictures from this iPad. You can't undo it."

    public static var allTexts: [String] {
        [roomsHeader, addRoom, export, newRoomPlaceholder, noRoomsYet, noProjectsTitle, noProjectsLine,
         deleteQuestion(projectName: "Demo Classroom"), deleteButton, deleteMessage]
    }
}
