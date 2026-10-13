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

    public static var allTexts: [String] {
        [roomsHeader, addRoom, export, newRoomPlaceholder, noRoomsYet, noProjectsTitle, noProjectsLine]
    }
}
