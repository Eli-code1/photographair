import Foundation

/// The owner, 2026-10-27: the room's Check pictures card and screen. A picture goes to the lab only
/// after someone looked at it here (`PictureReview`).
public enum PictureReviewText {
    public static let cardTitle = "Check the pictures before they're sent"
    public static let cardButton = "Check pictures"
    public static let screenTitle = "Check pictures"
    public static let screenHint = "Tap any picture that shows a person, papers, a screen, a whiteboard, a badge or anything else with someone's information, so it stays on this iPad. The iPad has already marked some, but it can miss things, so please look at each one."
    public static let looking = "Looking through the pictures"
    public static let staysBadge = "Stays on this iPad"
    /// What VoiceOver says for a picture that can go.
    public static let goesLabel = "Can go to the lab"
    public static let doneButton = "Done"
    public static let laterButton = "Not now"

    /// "36 pictures wait. Mark any that show someone or their information, so they stay on this iPad."
    public static func cardDetail(waiting: Int) -> String {
        "\(waiting) \(waiting == 1 ? "picture waits" : "pictures wait"). Mark any that show someone or their information, so they stay on this iPad."
    }

    /// The line over the grid: "4 stay on this iPad, 32 can go."
    public static func tally(stays: Int, goes: Int) -> String {
        "\(stays) \(stays == 1 ? "stays" : "stay") on this iPad, \(goes) can go."
    }

    public static var allTexts: [String] {
        [cardTitle, cardButton, screenTitle, screenHint, looking, staysBadge, goesLabel, doneButton, laterButton,
         cardDetail(waiting: 1), cardDetail(waiting: 36), tally(stays: 1, goes: 1), tally(stays: 4, goes: 32)]
    }
}
