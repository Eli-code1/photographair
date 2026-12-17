import Foundation

/// File and folder names inside an export. Names come from free text typed in the field, so they
/// are reduced to ASCII letters, digits, and hyphens: that survives every file system, ZIP tool,
/// and email gateway a colleague might use, and can never form a path such as "../".
public enum ExportNaming {
    static let archivePrefix = AppIdentity.nameForFiles + "-"
    static let fallbackProjectName = "Project"
    static let fallbackRoomFolder = "room"
    /// Keeps the full path inside an unzipped folder well under common 255 character limits.
    static let maximumProjectPartLength = 64
    static let maximumRoomFolderLength = 48
    private static let windowsDeviceNames = Set(["con", "prn", "aux", "nul"]
        + (1...9).flatMap { ["com\($0)", "lpt\($0)"] })

    /// "Engineering 214" gives "PhotographAir-Engineering214" (the app's name for files, `AppIdentity`; the test app
    /// and the package tests write "IndoorAirMapper-"). Spaces and symbols are dropped
    /// (as in the spec §77 example), hyphens the user typed are kept.
    public static func archiveBaseName(projectName: String) -> String {
        let kept = asciiFolded(projectName).unicodeScalars.filter { isASCIIAlphanumeric($0) || $0 == "-" }
        let collapsed = collapseHyphens(String(String.UnicodeScalarView(kept)))
        let bounded = trimHyphens(String(collapsed.prefix(maximumProjectPartLength)))
        return archivePrefix + (bounded.isEmpty ? fallbackProjectName : bounded)
    }

    /// "Room 214" gives "room-214". Rooms are numbered in the given (display) order, so a second
    /// "Room 214" becomes "room-214-2", a third "room-214-3", skipping any name already taken.
    public static func roomFolderNames(for rooms: [RoomRecord]) -> [UUID: String] {
        var used = Set<String>()
        var names: [UUID: String] = [:]
        for room in rooms {
            let base = roomFolderBase(room.name)
            var candidate = base
            var number = 2
            while used.contains(candidate) {
                candidate = "\(base)-\(number)"
                number += 1
            }
            used.insert(candidate)
            names[room.id] = candidate
        }
        return names
    }

    private static func roomFolderBase(_ name: String) -> String {
        let replaced = asciiFolded(name).lowercased().unicodeScalars.map { isASCIIAlphanumeric($0) ? Character($0) : "-" }
        let slug = trimHyphens(String(collapseHyphens(String(replaced)).prefix(maximumRoomFolderLength)))
        if windowsDeviceNames.contains(slug) { return "room-\(slug)" }
        return slug.isEmpty ? fallbackRoomFolder : slug
    }

    /// "Café" becomes "Cafe" instead of losing the letter.
    private static func asciiFolded(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func isASCIIAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)
    }

    private static func collapseHyphens(_ text: String) -> String {
        var result = ""
        for character in text where !(character == "-" && result.last == "-") {
            result.append(character)
        }
        return result
    }

    private static func trimHyphens(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
