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
            return "This iPad cannot scan rooms."
        case .cameraPermissionDenied:
            return "\(AppIdentity.screenName) needs camera access to scan the room. Your project is still saved. Allow camera access for \(AppIdentity.screenName) in Settings, then try again."
        case .trackingFailed:
            return "The iPad lost track of the room during the scan. Your project is still saved. Move the iPad slowly, point it toward well lit surfaces, and scan again."
        case .roomProcessingFailed(let reason):
            return "The room scan could not be processed (\(reason)). Your project is still saved. Try scanning the room again."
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
            return "Couldn't determine that 3D position. Move closer or aim at a visible surface near the sampler and try again."
        case .trackingTooPoor:
            // Not the text of spec §137: the owner ruled that "tracking" never appears on screen.
            return PositionSensingAdvice.placementRefused
        case .invalidTransform:
            return "That position could not be used because its 3D data was invalid. Nothing was saved. Aim at a visible surface and try again."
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

    public var errorDescription: String? {
        switch self {
        case .projectNotFound:
            return "This project could not be found. It may have been deleted. Return to the project list and choose it again."
        case .roomNotFound:
            return "This room could not be found. It may have been deleted. Return to the project and choose the room again."
        case .unsupportedSchemaVersion(let found, let file):
            return "\(file) was saved by a newer version of \(AppIdentity.screenName) (schema version \(found)). It was not changed. Update the app to open it."
        case .corruptFile(let file):
            return "\(file) could not be read because it is damaged. Other projects are not affected. If you have an export of this project, use it to recover the data."
        case .writeFailed(let file, let reason):
            return "\(file) could not be saved (\(reason)). The last saved version was kept. Check that the iPad has free storage space, then try again."
        case .invalidData(let reason):
            return "The change could not be saved: \(Self.sentence(reason)) Nothing was changed. Correct the value and try again."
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
    case validationFailed(details: [String])

    private static let stillSavedAndRetry = "Your project is still saved. Try exporting again."

    public var errorDescription: String? {
        switch self {
        case .failedToEncodeMetadata(let file):
            return "\(file) could not be written to the export package. \(Self.stillSavedAndRetry)"
        case .failedToExportRoom(let roomName):
            return "The room model of \(roomName) could not be added to the export package. \(Self.stillSavedAndRetry)"
        case .failedToCreateArchive(let reason):
            return "The export package could not be created (\(reason)). \(Self.stillSavedAndRetry)"
        case .validationFailed(let details):
            let listed = details.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
            return listed.isEmpty
                ? "Export could not be completed. \(Self.stillSavedAndRetry)"
                : "Export could not be completed. \(listed) \(Self.stillSavedAndRetry)"
        }
    }
}
