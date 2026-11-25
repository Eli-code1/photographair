import Foundation

/// Text of the two 3D model export screens. Audit CO2UI-17: moved here from the export service with the titles and
/// labels that were typed in the view, so the word checks read them.
public enum RoomModelExportText {
    public static let buttonTitle = "Export 3D Models Only"
    public static let explanation = "One .usdz file per room with the shape of the room only, "
        + "without samplers, vents, pictures, notes, or data files."

    public static let annotatedButtonTitle = "Export 3D Models With Samplers and Vents"
    public static let annotatedExplanation = "One .usdz file per room with the room and its samplers, vents, "
        + "reference points, and measurements at their recorded positions; "
        + "the shapes of samplers and furniture are illustrations."

    /// The screens' titles.
    public static let roomOnlyTitle = "3D Models"
    public static let annotatedTitle = "3D Models With Samplers"
    /// Beside the spinner while the files are made.
    public static let preparing = "Getting the 3D models ready"
    public static let tryAgain = "Try Again"
    public static let filesHeader = "Files"
    /// The header over the rooms that have no model to share.
    public static let noModelHeader = "No 3D model yet"

    /// The one big button: "Share 3D Model" for one file, "Share All 3D Models" for more.
    public static func shareButton(fileCount: Int) -> String {
        fileCount == 1 ? "Share 3D Model" : "Share All 3D Models"
    }

    /// The line under a file's name: "Lab B, 2 KB".
    public static func fileLine(roomName: String, size: String) -> String {
        "\(roomName), \(size)"
    }

    /// VoiceOver's label of a file's own share button.
    public static func shareFileLabel(fileName: String) -> String {
        "Share \(fileName)"
    }

    /// "2 room models. No model yet: Hallway, Office"
    public static func summary(fileCount: Int, roomsWithoutModel: [String]) -> String {
        let count = ProjectCardFormatter.counted(fileCount, "room model", "room models")
        guard !roomsWithoutModel.isEmpty else { return count }
        return "\(count). No model yet: \(roomsWithoutModel.joined(separator: ", "))"
    }

    public static var allTexts: [String] {
        [buttonTitle, explanation, annotatedButtonTitle, annotatedExplanation, roomOnlyTitle, annotatedTitle, preparing,
         tryAgain, filesHeader, noModelHeader, shareButton(fileCount: 1), shareButton(fileCount: 2),
         fileLine(roomName: "Lab B", size: "2 KB"), shareFileLabel(fileName: "Lab-B.usdz"),
         summary(fileCount: 2, roomsWithoutModel: ["Hallway"])]
    }
}
