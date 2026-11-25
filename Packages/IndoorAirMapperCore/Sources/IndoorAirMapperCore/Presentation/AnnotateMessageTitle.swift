import Foundation

/// Audit ANNO-8: the titles of the camera screen's message. Every message showed under "Not Placed", also over a move
/// that was saved, a photo that wasn't taken, and a file that couldn't be read.
public enum AnnotateMessageTitle {
    public static let ventMoved = "Vent Moved"
    public static let couldNotRead = "Couldn't Read"
    public static let notSaved = "Not Saved"
    public static let noPhoto = "No Picture Taken"
}

/// The camera screen's message with its title. Review of task 95, Low 4: the title is chosen where the message is set,
/// never from the message's words (any text with "photo" in it read "No Photo Taken").
public struct AnnotateAlert: Equatable, Sendable {
    public var title: String
    public var text: String

    public init(title: String, text: String) {
        self.title = title
        self.text = text
    }

    public static func notPlaced(_ text: String) -> AnnotateAlert { AnnotateAlert(title: AppWords.notPlacedTitle, text: text) }
    public static func ventMoved(_ text: String) -> AnnotateAlert { AnnotateAlert(title: AnnotateMessageTitle.ventMoved, text: text) }
    public static func couldNotRead(_ text: String) -> AnnotateAlert { AnnotateAlert(title: AnnotateMessageTitle.couldNotRead, text: text) }
    public static func notSaved(_ text: String) -> AnnotateAlert { AnnotateAlert(title: AnnotateMessageTitle.notSaved, text: text) }
    public static func noPhoto(_ text: String) -> AnnotateAlert { AnnotateAlert(title: AnnotateMessageTitle.noPhoto, text: text) }
}

/// Audit ANNO-8: what the camera screen says when a save failed. A `PersistenceError` already says that the change
/// couldn't be saved and to try again; it was wrapped in the same words once more ("... then try again. Try again (the
/// room is still saved as it was).").
public enum AnnotateSaveFailure {
    static let lead = "The change couldn't be saved"

    public static func message(for error: any Error) -> String {
        if let persistence = error as? PersistenceError, let text = persistence.errorDescription {
            switch persistence {
            // Without the file's name, which is a word of the machinery ("annotations.json").
            case .invalidData, .itemGone:
                return text
            case .writeFailed(_, let reason):
                return lead + " (" + reason + "): the room is still saved as it was. Check that the iPad has free storage, then try again."
            case .corruptFile:
                return lead + ": this room's saved data is damaged, so nothing was changed. An export of this project, if you have one, holds the data."
            case .unsupportedSchemaVersion:
                return lead + ": a newer version of " + AppIdentity.screenName + " saved this room, so nothing was changed. Update the app, then try again."
            case .projectNotFound, .roomNotFound:
                return lead + ": " + text
            }
        }
        return lead + ": " + error.localizedDescription + " Try again (the room is still saved as it was)."
    }
}
