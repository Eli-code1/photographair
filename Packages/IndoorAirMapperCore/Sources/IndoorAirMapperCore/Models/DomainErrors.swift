import Foundation

// Every message says what happened, whether the project is still saved (only when that is true),
// and what to do next (spec §140). Paragraphs are separated by a blank line. Text quoted in the spec
// (§8, §81, §138, §140) is used verbatim, with the spec's line wrapping joined into sentences.

public enum ScanError: Error, Equatable, LocalizedError {
    case unsupportedDevice
    case cameraPermissionDenied
    case trackingFailed
    case roomProcessingFailed(reason: String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedDevice:
            return "\(AppIdentity.name) requires a LiDAR-equipped iPad for spatial room scanning."
        case .cameraPermissionDenied:
            return "\(AppIdentity.name) needs camera access to scan the room.\n\nYour project is still saved.\n\nAllow camera access for \(AppIdentity.name) in Settings, then try again."
        case .trackingFailed:
            return "The iPad lost track of the room during the scan.\n\nYour project is still saved.\n\nMove the iPad slowly, point it toward well lit surfaces, and scan again."
        case .roomProcessingFailed(let reason):
            return "The room scan could not be processed (\(reason)).\n\nYour project is still saved.\n\nTry scanning the room again."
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
            return "Couldn't determine that 3D position.\n\nMove closer or aim at a visible surface near the sampler and try again."
        case .trackingTooPoor:
            // Not the text of spec §137: the owner ruled that "tracking" never appears on screen.
            return PositionSensingAdvice.placementRefused
        case .invalidTransform:
            return "That position could not be used because its 3D data was invalid. Nothing was saved.\n\nAim at a visible surface and try again."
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
            return "This project could not be found. It may have been deleted.\n\nReturn to the project list and choose it again."
        case .roomNotFound:
            return "This room could not be found. It may have been deleted.\n\nReturn to the project and choose the room again."
        case .unsupportedSchemaVersion(let found, let file):
            return "\(file) was saved by a newer version of \(AppIdentity.name) (schema version \(found)). It was not changed.\n\nUpdate the app to open it."
        case .corruptFile(let file):
            return "\(file) could not be read because it is damaged. Other projects are not affected.\n\nIf you have an export of this project, use it to recover the data."
        case .writeFailed(let file, let reason):
            return "\(file) could not be saved (\(reason)). The last saved version was kept.\n\nCheck that the iPad has free storage space, then try again."
        case .invalidData(let reason):
            return "The change could not be saved: \(Self.sentence(reason)) Nothing was changed.\n\nCorrect the value and try again."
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

    private static let stillSavedAndRetry = "Your project is still saved.\n\nTry exporting again."

    public var errorDescription: String? {
        switch self {
        case .failedToEncodeMetadata(let file):
            return "\(file) could not be written to the export package.\n\n\(Self.stillSavedAndRetry)"
        case .failedToExportRoom(let roomName):
            // The room comes first, on a line of its own, so the two paragraphs of the spec stay together.
            return "Room: \(roomName)\n\nThe room model could not be added to the export package.\n\n\(Self.stillSavedAndRetry)"
        case .failedToCreateArchive(let reason):
            return "The export package could not be created (\(reason)).\n\n\(Self.stillSavedAndRetry)"
        case .validationFailed(let details):
            let listed = details.joined(separator: "\n")
            return "Export could not be completed.\n\nDetails:\n\(listed)\n\n\(Self.stillSavedAndRetry)"
        }
    }
}
