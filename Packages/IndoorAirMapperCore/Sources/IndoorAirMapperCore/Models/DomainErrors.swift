import Foundation

// Every message says what happened, whether the project is still saved (only when that is true),
// and what to do next (spec §140). Design E (review D, N2): one short paragraph, no blank lines. Text quoted in the spec
// (§8, §81, §138, §140) is used verbatim, with the spec's line wrapping joined into sentences.

public enum ScanError: Error, Equatable, LocalizedError {
    case unsupportedDevice
    case cameraPermissionDenied
    case trackingFailed
    case roomProcessingFailed(reason: String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedDevice:
            return "This iPad can't scan rooms."
        case .cameraPermissionDenied:
            return "\(AppIdentity.screenName) needs the camera to scan a room. Allow camera access for \(AppIdentity.screenName) in Settings, then try again (your project is still saved)."
        case .trackingFailed:
            return "The iPad lost its place in the room during the scan. Scan again, moving slowly and pointing at well lit surfaces (your project is still saved)."
        case .roomProcessingFailed(let reason):
            return "The room scan couldn't be processed (\(reason)). Try scanning the room again; your project is still saved."
        }
    }
}

public enum PlacementError: Error, Equatable, LocalizedError {
    case raycastMissed
    case trackingTooPoor
    case invalidTransform

    public var errorDescription: String? {
        switch self {
        case .raycastMissed:
            return "The iPad couldn't measure that spot, so nothing was placed. Step back to about arm's length and aim at something solid next to it (glass and dark screens read poorly)."
        case .trackingTooPoor:
            // Not the text of spec §137: the owner ruled that "tracking" never appears on screen.
            return PositionSensingAdvice.placementRefused
        case .invalidTransform:
            return "That position couldn't be used (its 3D data was invalid), so nothing was saved. Aim at a visible surface and try again."
        }
    }
}

public enum PersistenceError: Error, Equatable, LocalizedError {
    case projectNotFound(UUID)
    case roomNotFound(UUID)
    case unsupportedSchemaVersion(found: Int, file: String)
    case corruptFile(file: String)
    case writeFailed(file: String, reason: String)
    case invalidData(reason: String)
    /// Second review of task 99 (M6): a thing of the room that is no longer there (removed on another screen, or never
    /// saved). There is no value to correct, so the message says nothing was changed and stops there.
    case itemGone(String)

    public var errorDescription: String? {
        switch self {
        case .projectNotFound:
            return "This project couldn't be found; it may have been deleted. Go back to the project list and choose it again."
        case .roomNotFound:
            return "This room couldn't be found; it may have been deleted. Go back to the project and choose the room again."
        case .unsupportedSchemaVersion(let found, let file):
            return "\(file) was saved by a newer version of \(AppIdentity.screenName) (schema version \(found)) and wasn't changed. Update the app to open it."
        case .corruptFile(let file):
            return "\(file) couldn't be read because it's damaged. Other projects aren't affected, and an export of this project, if you have one, holds the data."
        case .writeFailed(let file, let reason):
            return "\(file) couldn't be saved (\(reason)); the last saved version was kept. Check that the iPad has free storage, then try again."
        case .invalidData(let reason):
            return "The change couldn't be saved: \(Self.sentence(reason)) Nothing was changed, so correct the value and try again."
        case .itemGone(let item):
            return "The change couldn't be saved: the \(item) could not be found. It may have been removed already, so nothing was changed."
        }
    }

    /// `text` with a period at its end when it has no closing mark of its own, so the sentence
    /// after it does not run into it.
    private static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, !".!?".contains(last) else { return trimmed }
        return trimmed + "."
    }
}

public enum ExportError: Error, Equatable, LocalizedError {
    case failedToEncodeMetadata(file: String)
    case failedToExportRoom(roomName: String)
    case failedToCreateArchive(reason: String)
    /// Audit STORE-4: the project is past what one ZIP file holds.
    case projectTooLarge
    /// Audit STORE-5: a file of a room couldn't be read; it stays as it is however often the export is tried.
    case roomFileUnreadable(roomName: String, file: String)
    case validationFailed(details: [String])

    private static let stillSavedAndRetry = "Your project is still saved. Try exporting again."

    public var errorDescription: String? {
        switch self {
        case .failedToEncodeMetadata(let file):
            return "\(file) couldn't be written to the export package. \(Self.stillSavedAndRetry)"
        case .failedToExportRoom(let roomName):
            return "The room model of \(roomName) couldn't be added to the export package. \(Self.stillSavedAndRetry)"
        case .failedToCreateArchive(let reason):
            return "The export package couldn't be created (\(reason)). \(Self.stillSavedAndRetry)"
        case .roomFileUnreadable(let roomName, let file):
            return "The export stopped because \(file) of \(roomName) couldn't be read. Your project is still saved, and that file is still on the iPad."
        case .projectTooLarge:
            return "This project is too large for one export file (a ZIP file holds at most 4 GB and 65,534 files). Your project is still saved, and Export 3D Models Only still works."
        case .validationFailed(let details):
            let listed = details.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
            return listed.isEmpty
                ? "The export couldn't be completed. \(Self.stillSavedAndRetry)"
                : "The export couldn't be completed. \(listed) \(Self.stillSavedAndRetry)"
        }
    }
}
