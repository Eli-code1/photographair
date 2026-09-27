import Foundation
import Observation
import IndoorAirMapperCore

/// Drives the Export screen (spec §77, §80, §81, §140). The view reads `phase`, which only ever
/// changes on the main actor; the export itself is handed to a detached task so a large archive
/// never blocks the UI (spec §88).
@MainActor
@Observable
final class ExportViewModel {
    #if DEBUG
    /// Skips the real export and goes straight to the failure screen, so the failure path (which
    /// needs a genuinely broken export to trigger for real) can still be exercised in a UI test.
    static let forceExportFailureArgument = "-forceExportFailure"
    #endif

    enum Phase: Equatable {
        case idle
        case exporting
        case success(ExportResult, archiveSizeBytes: Int)
        case failure(ExportError)
    }

    private(set) var phase: Phase = .idle

    private let exportService: any ProjectExporting
    private let projectID: UUID
    private let forcedFailure: ExportError?

    init(exportService: any ProjectExporting, projectID: UUID, forcedFailure: ExportError? = nil) {
        self.exportService = exportService
        self.projectID = projectID
        self.forcedFailure = forcedFailure
    }

    func startExport() async {
        phase = .exporting
        if let forcedFailure {
            phase = .failure(forcedFailure)
            return
        }

        let exportService = self.exportService
        let projectID = self.projectID
        do {
            let outcome = try await Task.detached(priority: .userInitiated) {
                let result = try await exportService.exportProject(id: projectID)
                let size = (try? FileManager.default.attributesOfItem(atPath: result.archiveURL.path)[.size] as? Int) ?? 0
                return ExportOutcome(result: result, archiveSizeBytes: size)
            }.value
            phase = .success(outcome.result, archiveSizeBytes: outcome.archiveSizeBytes)
        } catch let error as ExportError {
            phase = .failure(error)
        } catch {
            // The protocol only documents ExportError, but nothing stops a future conformer from
            // throwing something else. Wrap it rather than crash or show a bare "Error 17".
            phase = .failure(.failedToCreateArchive(reason: error.localizedDescription))
        }
    }

    /// Returns to the pre-export screen so the researcher can try again without losing their place.
    func retry() {
        phase = .idle
    }
}

/// Carried out of the detached export task as one Sendable value.
private struct ExportOutcome: Sendable {
    var result: ExportResult
    var archiveSizeBytes: Int
}
