import Foundation

/// The owner, 2026-10-27: the room's Review pictures card and screen. A picture goes to the lab only
/// after someone looked at it here (`PictureReview`).
public enum PictureReviewText {
    public static func cardTitle(sendingToLab: Bool) -> String {
        sendingToLab ? "Review pictures before uploading to LabKey" : "Review pictures before sharing"
    }
    public static let cardButton = "Review Pictures"
    public static let screenTitle = cardButton
    public static let screenHint = "Look through the grid. Tap a picture to keep it on this iPad if it shows a person, papers, a screen, a whiteboard, a badge, or anything else with someone's information."
    public static let looking = "Looking through the pictures"
    public static let loadingPictures = "Loading pictures"
    /// Task 88: the notice over the grid when the iPad didn't finish checking. Task 107: those pictures are marked to
    /// upload (`PictureReview.markWithoutAnAnswer`), so it says so and how to keep one on this iPad.
    public static func incompleteChecks(sendingToLab: Bool) -> String {
        sendingToLab
            ? "The iPad didn't finish checking some pictures for people or text, so they're marked for upload to LabKey. Tap any that show someone or their information to keep them on this iPad."
            : "The iPad didn't finish checking some pictures for people or text, so they're allowed to share. Tap any that show someone or their information to keep them on this iPad."
    }
    static var incompleteChecksTexts: [String] { [incompleteChecks(sendingToLab: true), incompleteChecks(sendingToLab: false)] }
    public static let confirmUpload = "Done approves every picture marked for upload to LabKey."
    /// Task 94 (code audit SYNC-11): the same approval lets a picture upload to LabKey once uploads are on, so it says so.
    /// Task 102 (the owner): "is uploaded to the lab later", never "goes to the lab later".
    public static let confirmSharing = "LabKey uploads are off. Done saves which pictures you approve for sharing, and they upload to LabKey too if this room is uploaded to the lab later."
    public static let automaticCheckLimit: Duration = .seconds(5)
    /// Task 102: the one button over the grid (`PictureReview.allButton`). Labels stay labels; the hint says what a tap does.
    public static func allButtonTitle(_ button: PictureReview.AllButton) -> String {
        switch button {
        case .selectAll: return "Select All"
        case .deselectAll: return "Deselect All"
        }
    }
    public static func allButtonHint(_ button: PictureReview.AllButton, sendingToLab: Bool) -> String {
        switch button {
        case .selectAll: return "Keeps every picture on this iPad."
        case .deselectAll: return sendingToLab ? "Marks every picture for upload to LabKey." : "Allows every picture to be shared."
        }
    }
    public static let staysBadge = "Stays on this iPad"
    public static let uploadLabel = "Will upload to LabKey"
    static let shareLabel = "Allowed to share"
    public static let doneButton = "Done"
    public static let laterButton = "Not Now"
    public static let openPreview = "Open larger preview"
    public static let previewTitle = "Review this picture"
    public static let closePreview = "Close"
    public static let keepPicture = "Keep on This iPad"
    public static let approveUpload = "Allow Upload to LabKey"
    public static let approveShare = "Allow Sharing"
    public static let previewFailed = "This picture couldn't be opened. Keep it on this iPad or try again later."
    public static let saveFailed = "The picture decisions couldn't be saved. Try again."

    /// What VoiceOver says for a picture on the grid. It names the lab only when this iPad really
    /// sends there. With sending off a picture left as it is can still go in a shared file, so the
    /// words are the same as the line over the grid.
    public static func tileLabel(stays: Bool, sendingToLab: Bool) -> String {
        if stays { return staysBadge }
        return sendingToLab ? uploadLabel : shareLabel
    }

    /// "36 pictures wait. Mark any that show someone or their information, so they stay on this iPad."
    public static func cardDetail(waiting: Int) -> String {
        "\(waiting) \(waiting == 1 ? "picture waits" : "pictures wait"). Mark any that show someone or their information, so they stay on this iPad."
    }

    /// The line over the grid: "4 stay on this iPad, 32 will upload to LabKey."
    public static func tally(stays: Int, approved: Int, sendingToLab: Bool) -> String {
        "\(stays) \(stays == 1 ? "stays" : "stay") on this iPad, \(approved) \(sendingToLab ? "will upload to LabKey" : "allowed to share")."
    }

    public static var allTexts: [String] {
        [cardTitle(sendingToLab: true), cardTitle(sendingToLab: false), cardButton, screenTitle, screenHint,
         looking, loadingPictures] + incompleteChecksTexts + [confirmUpload, confirmSharing,
         staysBadge, uploadLabel, shareLabel, doneButton, laterButton,
         cardDetail(waiting: 1), cardDetail(waiting: 36), tally(stays: 1, approved: 1, sendingToLab: true), tally(stays: 4, approved: 32, sendingToLab: true),
         tally(stays: 4, approved: 32, sendingToLab: false), openPreview, previewTitle, closePreview, keepPicture,
         approveUpload, approveShare, previewFailed, saveFailed,
         allButtonTitle(.selectAll), allButtonTitle(.deselectAll),
         allButtonHint(.selectAll, sendingToLab: true), allButtonHint(.deselectAll, sendingToLab: true), allButtonHint(.deselectAll, sendingToLab: false)]
    }
}
