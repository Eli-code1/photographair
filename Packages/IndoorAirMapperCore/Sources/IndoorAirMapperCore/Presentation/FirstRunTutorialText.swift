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

    static let allTexts = [
        title, scanTitle, scanPrompt, scanComplete, ventTitle, ventPrompt, supplyFeedback,
        returnFeedback, unknownFeedback, rejectedFeedback, picturesTitle, picturesPrompt, picturesComplete
    ]
}
