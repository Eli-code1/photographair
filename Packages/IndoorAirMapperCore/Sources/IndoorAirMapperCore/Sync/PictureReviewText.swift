import Foundation

/// The owner, 2026-10-27: the room's Check pictures card and screen. A picture goes to the lab only
/// after someone looked at it here (`PictureReview`).
public enum PictureReviewText {
    public static let cardTitle = "Check the pictures before they're uploaded"
    public static let cardButton = "Check Pictures"
    public static let screenTitle = "Check pictures"
    public static let screenHint = "Tap any picture that shows a person, papers, a screen, a whiteboard, a badge, or anything else with someone's information, so it stays on this iPad. The iPad has already marked some, but it can miss things, so look at each one."
    public static let looking = "Looking through the pictures"
    public static let staysBadge = "Stays on this iPad"
    static let goesToLabLabel = "Can go to the lab"
    static let goesLabel = "Can go"
    public static let doneButton = "Done"
    public static let laterButton = "Not Now"

    /// What VoiceOver says for a picture on the grid. It names the lab only when this iPad really
    /// sends there. With sending off a picture left as it is can still go in a shared file, so the
    /// words are the same "can go" as the line over the grid.
    public static func tileLabel(stays: Bool, sendingToLab: Bool) -> String {
        if stays { return staysBadge }
        return sendingToLab ? goesToLabLabel : goesLabel
    }

    /// "36 pictures wait. Mark any that show someone or their information, so they stay on this iPad."
    public static func cardDetail(waiting: Int) -> String {
        "\(waiting) \(waiting == 1 ? "picture waits" : "pictures wait"). Mark any that show someone or their information, so they stay on this iPad."
    }

    /// The line over the grid: "4 stay on this iPad, 32 can go."
    public static func tally(stays: Int, goes: Int) -> String {
        "\(stays) \(stays == 1 ? "stays" : "stay") on this iPad, \(goes) can go."
    }

    public static var allTexts: [String] {
        [cardTitle, cardButton, screenTitle, screenHint, looking, staysBadge, goesToLabLabel, goesLabel, doneButton, laterButton,
         cardDetail(waiting: 1), cardDetail(waiting: 36), tally(stays: 1, goes: 1), tally(stays: 4, goes: 32)]
    }
}
