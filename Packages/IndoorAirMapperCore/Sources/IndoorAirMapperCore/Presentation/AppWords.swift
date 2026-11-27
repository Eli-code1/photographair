import Foundation

/// Design batch A, point 1 (review D, rank 3): the words of the screens that were written in the
/// views. One vocabulary: the app is PhotographAir, a vent is a vent, and placing is done "with
/// the camera". Read by the views and listed in `AppMessage`, so one test sees every word.
public enum AppWords {
    // The first screen (A1): the title names the place, not the app.
    public static let projectsTitle = "Projects"

    // The annotation screen (camera).
    public static let cameraScreenTitle = "Place with the Camera"
    public static let ventTool = "Vent"
    public static let ventsFoundTool = RoomFirstButtonRule.candidatesTitle
    /// G13: the title of the alert when something could not be placed.
    public static let notPlacedTitle = "Not Placed"
    /// G14: the type choice before a vent is placed.
    public static let addVentTitle = "Add a Vent"
    /// H5: the form of a vent.
    public static let ventFormTitle = "Vent"
    public static let ventSection = "Vent"
    public static let editVentTitle = "Edit Vent"
    public static let deleteVent = "Delete Vent"
    /// Task 120 (audit m8): placing with the camera works on later visits too (task 53), so this says the true reason.
    /// Review m7: a room with no saved map for the camera, and one whose saved map couldn't be opened, are told apart.
    public static let cameraNotAvailable = cameraNotAvailable(triedTheSavedMap: false)
    public static func cameraNotAvailable(triedTheSavedMap: Bool) -> String {
        triedTheSavedMap
            ? "Use Review in 3D to change samplers and vents, since the iPad couldn't open this room's saved scan for the camera."
            : "Use Review in 3D to change samplers and vents, since the camera can't find this room again from its scan."
    }
    public static func placedNotReadable(_ reason: String) -> String {
        "The saved samplers and vents couldn't be read: \(reason) Close and try again."
    }
    /// I15: the type the person cannot tell.
    public static let notSure = "Not sure"
    /// Task b102, fix round: the same answer as a choice among Title Case choices (the vent type picker,
    /// the room form's doors and windows).
    public static let notSureChoice = "Not Sure"

    // The 3D review.
    public static let ventsTab = "Vents"
    public static let ventsCountLabel = "Vents"
    public static let placedGroup = "Samplers and vents"
    public static let noVentsYet = "No vents in this room yet."
    public static let placeVentTitle = "Place a Vent"
    public static let ventMarkerLabel = "VENT"
    public static let ventPhotoCategory = "Vent"
    public static let ventsLayer = "Vents"

    // The possible vents, shown in the room.
    public static let centerOnVent = "Center"
    public static let roomModelLabel = "3D room model with the possible vents"
    public static let ventsDrawn = "Vents drawn"
    public static let chooseInRoomHint = "Tap a numbered outline to choose a vent."
    public static func pictureLabel(_ number: Int) -> String { "Picture of vent \(number)" }

    // Settings, Diagnostics, Trying out (design E; the other Settings words are `SettingsText`).
    public static let findVentsSwitch = "Find vents during the scan"
}
