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
    public static let cameraNotAvailable = "Placing with the camera is available right after scanning this room. "
        + "To change samplers and vents later, use Review in 3D."
    public static func placedNotReadable(_ reason: String) -> String {
        "The saved samplers and vents could not be read: \(reason) Close and try again."
    }
    /// I15: the type the person cannot tell.
    public static let notSure = "Not sure"

    // The 3D review.
    public static let ventsTab = "Vents"
    public static let ventsCountLabel = "Vents"
    public static let placedGroup = "Samplers and vents"
    public static let noVentsYet = "No vents in this room yet."
    public static let placeVentTitle = "Place a Vent"
    public static let ventMarkerLabel = "VENT"
    public static let ventPhotoCategory = "Vent"
    public static let ventsLayer = "Vents"

    // The vents found, shown in the room.
    public static let centerOnVent = "Center"
    public static let roomModelLabel = "3D room model with the vents found"
    public static let ventsDrawn = "Vents drawn"
    public static let chooseInRoomHint = "Tap a numbered outline to choose a vent."
    public static func pictureLabel(_ number: Int) -> String { "Picture of vent \(number)" }

    // Settings.
    public static let findVentsSwitch = "Find vents during the scan"
    public static let saveVentPicturesSwitch = "Save vent training pictures"
    public static let partsSection = "Parts of the app"
    public static let partsFooter = "Turn one off if it gets in the way. The rest of the app keeps working. Training pictures are kept on this iPad."
}
