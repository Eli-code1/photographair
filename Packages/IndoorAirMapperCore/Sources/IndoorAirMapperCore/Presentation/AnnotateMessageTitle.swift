import Foundation

/// Audit ANNO-8: the title of the camera screen's message. Every message showed under "Not Placed", also over a move
/// that was saved, a photo that wasn't taken, and a file that couldn't be read.
public enum AnnotateMessageTitle {
    public static let ventMoved = "Vent Moved"
    public static let couldNotRead = "Couldn't Read"
    public static let notSaved = "Not Saved"
    public static let noPhoto = "No Photo Taken"

    public static func title(for message: String) -> String {
        if message == VentRelocation.movedToDifferentSurfaceMessage { return ventMoved }
        if message.hasPrefix(AppWords.placedNotReadable("").prefix(24)) { return couldNotRead }
        if AnnotateSaveFailure.isSaveFailure(message) { return notSaved }
        if message.localizedCaseInsensitiveContains("photo") { return noPhoto }
        return AppWords.notPlacedTitle
    }
}

/// Audit ANNO-8: what the camera screen says when a save failed. A `PersistenceError` already says that the change
/// couldn't be saved and to try again; it was wrapped in the same words once more ("... then try again. Try again (the
/// room is still saved as it was).").
public enum AnnotateSaveFailure {
    static let lead = "The change couldn't be saved"

    public static func message(for error: any Error) -> String {
        if let persistence = error as? PersistenceError, let text = persistence.errorDescription {
            switch persistence {
            case .invalidData:
                return text
            case .writeFailed(_, let reason):
                // Without the file's name, which is a word of the machinery ("annotations.json").
                return lead + " (" + reason + "): the room is still saved as it was. Check that the iPad has free storage, then try again."
            default:
                return lead + ": " + text
            }
        }
        return lead + ": " + error.localizedDescription + " Try again (the room is still saved as it was)."
    }

    static func isSaveFailure(_ message: String) -> Bool {
        message.hasPrefix(lead)
    }
}
