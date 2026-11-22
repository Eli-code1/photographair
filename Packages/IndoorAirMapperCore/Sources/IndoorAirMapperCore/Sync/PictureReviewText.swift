import Foundation

/// The owner, 2026-10-27: the room's Check pictures card and screen. A picture goes to the lab only
/// after someone looked at it here (`PictureReview`).
public enum PictureReviewText {
    public static let cardTitle = "Check the pictures before they're uploaded"
    public static let cardButton = "Check Pictures"
    public static let screenTitle = "Check pictures"
    public static let screenHint = "Open each picture before allowing it to go. Keep it on this iPad if it shows a person, papers, a screen, a whiteboard, a badge, or anything else with someone's information."
    public static let looking = "Looking through the pictures"
    public static let staysBadge = "Stays on this iPad"
    /// The owner, 2026-11-20: "instead of 'can go' say 'will be uploaded'". With sending off nothing is uploaded (a
    /// picture left as it is can only go in a file the person shares), so the words stay "can go" there.
    static let goesToLabLabel = "Will be uploaded"
    static let goesLabel = "Can go"
    public static let doneButton = "Done"
    public static let laterButton = "Not Now"
    public static let waitingLabel = "Waiting for review"
    public static let suggestedHold = "Suggested to keep here"
    public static let previewTitle = "Check this picture"
    public static let closePreview = "Close"
    public static let keepPicture = "Keep on This iPad"
    public static let approveUpload = "Allow Upload"
    public static let approveShare = "Allow Sharing"
    public static let previewFailed = "This picture couldn't be opened. Keep it on this iPad or try again later."
    public static let saveFailed = "The picture decisions couldn't be saved. Try again."

    /// What VoiceOver says for a picture on the grid. It names the lab only when this iPad really
    /// sends there. With sending off a picture left as it is can still go in a shared file, so the
    /// words are the same as the line over the grid.
    public static func tileLabel(stays: Bool, sendingToLab: Bool) -> String {
        if stays { return staysBadge }
        return sendingToLab ? goesToLabLabel : goesLabel
    }

    /// "36 pictures wait. Mark any that show someone or their information, so they stay on this iPad."
    public static func cardDetail(waiting: Int) -> String {
        "\(waiting) \(waiting == 1 ? "picture waits" : "pictures wait"). Mark any that show someone or their information, so they stay on this iPad."
    }

    /// The line over the grid: "4 stay on this iPad, 32 will be uploaded." With sending off, "32 can go."
    public static func tally(stays: Int, goes: Int, waiting: Int = 0, sendingToLab: Bool) -> String {
        let decided = "\(stays) \(stays == 1 ? "stays" : "stay") on this iPad, \(goes) \(sendingToLab ? "will be uploaded" : "can go")."
        guard waiting > 0 else { return decided }
        return "\(waiting) \(waiting == 1 ? "waits" : "wait") for review. " + decided
    }

    public static var allTexts: [String] {
        [cardTitle, cardButton, screenTitle, screenHint, looking, staysBadge, goesToLabLabel, goesLabel, doneButton, laterButton,
         cardDetail(waiting: 1), cardDetail(waiting: 36), tally(stays: 1, goes: 1, sendingToLab: true), tally(stays: 4, goes: 32, sendingToLab: true),
         tally(stays: 4, goes: 32, sendingToLab: false), tally(stays: 0, goes: 0, waiting: 3, sendingToLab: true),
         waitingLabel, suggestedHold, previewTitle, closePreview, keepPicture, approveUpload, approveShare, previewFailed, saveFailed]
    }
}
