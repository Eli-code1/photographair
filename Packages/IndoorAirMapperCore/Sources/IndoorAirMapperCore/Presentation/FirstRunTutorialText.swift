public enum FirstRunTutorialText {
    public static let title = "Try a Sample Room"
    public static let scanTitle = "Let's practice a scan"
    public static let scanPrompt = "Move slowly and point your iPad at the walls, floor and ceiling. Here, just tap each one."
    public static let scanComplete = "You covered the room. Tap Finish Room."
    public static let ventTitle = "Not sure which way the air goes?"
    public static let ventPrompt = "That's fine. Tap Not Sure to keep the vent. You can set the airflow later in Review in 3D."
    public static let supplyFeedback = "Use Air comes out when the vent blows air into the room."
    public static let returnFeedback = "Use Air goes in when the vent pulls air out of the room."
    public static let unknownFeedback = "Vent kept. You can set the airflow later in Review in 3D."
    public static let rejectedFeedback = "Not a Vent marks the picture with an X. If it's a vent and you're unsure about the air, tap Not Sure."
    public static let picturesTitle = "Review pictures before uploading to LabKey"
    public static let picturesPrompt = "Look through the pictures. Tap the one with the name badge to keep it on your iPad."
    public static let picturesComplete = "The badge stays on this iPad. In Review Pictures, Done approves any pictures marked for upload to LabKey."

    /// Audit CO2UI-17: the buttons, rows and VoiceOver words that were typed in the view.
    public static let finishRoomButton = "Finish Room"
    public static let continueButton = "Continue"
    public static let doneButton = "Done"
    public static let skipButton = "Skip"
    public static let backButton = "Back"
    public static let walls = "Walls"
    public static let floor = "Floor"
    public static let ceiling = "Ceiling"
    public static let airComesOut = "Air comes out"
    public static let airGoesIn = "Air goes in"
    public static let notSure = "Not Sure"
    public static let notAVent = "Not a Vent"
    public static let emptyWall = "Empty wall"
    public static let nameBadge = "Name badge"
    public static let progressLabel = "Practice progress"

    /// The practice's three rows of the scan lesson, the vent lesson's four answers, the two sample pictures, in order.
    public static let surfaces = [walls, floor, ceiling]
    public static let ventAnswers = [airComesOut, airGoesIn, notSure, notAVent]
    public static let samplePictures = [emptyWall, nameBadge]

    /// VoiceOver's value of the progress bar: "2 of 3".
    public static func progressValue(step: Int, of count: Int) -> String {
        "\(step) of \(count)"
    }

    static let allTexts = [
        title, scanTitle, scanPrompt, scanComplete, ventTitle, ventPrompt, supplyFeedback,
        returnFeedback, unknownFeedback, rejectedFeedback, picturesTitle, picturesPrompt, picturesComplete,
        finishRoomButton, continueButton, doneButton, skipButton, backButton, progressLabel, progressValue(step: 1, of: 3)
    ] + surfaces + ventAnswers + samplePictures
}
