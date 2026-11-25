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

    /// Audit STORE-7: a project or room whose file couldn't be read is left out of its list; one calm line under the
    /// list says so (`AppMessage.listsLeaveOutUnreadable`, should know). Nil when nothing was left out.
    public static func unreadableProjectsLine(count: Int) -> String? {
        unreadableLine(count: count, one: "project", many: "projects")
    }

    public static func unreadableRoomsLine(count: Int) -> String? {
        unreadableLine(count: count, one: "room", many: "rooms")
    }

    private static func unreadableLine(count: Int, one: String, many: String) -> String? {
        guard count > 0 else { return nil }
        return count == 1
            ? "1 \(one) couldn't be opened, so it isn't listed here. Its files are still on the iPad."
            : "\(count) \(many) couldn't be opened, so they aren't listed here. Their files are still on the iPad."
    }

    /// Polish pass 2026-11-16: the question before a project is deleted, from the package like every other text.
    /// "Pictures", the app's one word for them (it said "photos").
    public static func deleteQuestion(projectName: String?) -> String {
        "Delete \(projectName ?? "this project")?"
    }
    public static let deleteButton = "Delete Project"
    public static let deleteMessage = "This removes the project, its rooms, and their pictures from this iPad. You can't undo it."

    /// Review of task 101 (minor 5): the projects list's last typed words, unchanged. The swipe button on a project's
    /// row, the New Project button (toolbar and empty list), the Settings button, and the buttons that close the delete
    /// question and an error.
    public static let swipeDelete = "Delete"
    public static let newProject = "New Project"
    public static let settings = "Settings"
    public static let cancel = "Cancel"
    public static let ok = "OK"

    public static var allTexts: [String] {
        [roomsHeader, addRoom, export, newRoomPlaceholder, noRoomsYet, noProjectsTitle, noProjectsLine,
         deleteQuestion(projectName: "Demo Classroom"), deleteButton, deleteMessage,
         swipeDelete, newProject, settings, cancel, ok]
    }
}
