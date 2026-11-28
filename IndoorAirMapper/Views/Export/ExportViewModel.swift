import Foundation
import Observation
import IndoorAirMapperCore

/// Drives the Export screen (spec §77, §80, §81, §140). The view reads `flowState`, which only ever
/// changes on the main actor; the export itself is handed to a detached task so a large archive
/// never blocks the UI (spec §88).
///
/// `ExportFlowState` (package) is the source of truth for what is allowed to happen next: this class
/// only generates a run ID per export attempt and feeds the service's outcome back into it. That
/// keeps the double-export guard and the stale-result guard testable without SwiftUI.
@MainActor
@Observable
final class ExportViewModel {
    #if DEBUG
    /// Skips the real export and goes straight to the failure screen, so the failure path (which
    /// needs a genuinely broken export to trigger for real) can still be exercised in a UI test.
    static let forceExportFailureArgument = "-forceExportFailure"
    #endif

    private(set) var flowState: ExportFlowState = .idle
    /// Set only when `flowState` actually becomes `.succeeded` for this instance's own result, so a
    /// superseded run's size never gets attached to whatever the flow is now showing.
    private(set) var archiveSizeBytes: Int = 0
    #if DEBUG
    /// Audit TEST-11: how many exports this screen started, so the double tap test reads that one did.
    private(set) var debugExportsStarted = 0
    #endif

    private let exportService: any ProjectExporting
    private let projectID: UUID
    private let forcedFailure: ExportError?
    /// Task 138 (store recheck): how this screen's own export ended, for the Last export status row of Settings >
    /// Diagnostics, which nothing wrote before. Never the file's name: it holds the project's name (spec §90).
    private let finished: @MainActor (_ succeeded: Bool) -> Void

    init(exportService: any ProjectExporting, projectID: UUID, forcedFailure: ExportError? = nil,
         finished: @escaping @MainActor (_ succeeded: Bool) -> Void = { _ in }) {
        self.exportService = exportService
        self.projectID = projectID
        self.forcedFailure = forcedFailure
        self.finished = finished
    }

    /// Returns immediately, without starting anything, if an export is already running (a fast
    /// double tap of the start button lands two calls here; only the first may proceed).
    func startExport() async {
        let runID = UUID()
        guard let exporting = flowState.startingExport(runID: runID) else { return }
        flowState = exporting
        #if DEBUG
        debugExportsStarted += 1
        #endif

        if let forcedFailure {
            flowState = flowState.applyingFailure(message: forcedFailure.localizedDescription, details: failureDetails(of: forcedFailure), runID: runID)
            // Fix round 1 of task 138 (review M6): the failure screen's test sees the status too.
            finished(false)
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
            let next = flowState.applyingResult(outcome.result, runID: runID)
            if next == .succeeded(outcome.result) {
                archiveSizeBytes = outcome.archiveSizeBytes
            }
            flowState = next
            if case .succeeded = next { finished(true) }
        } catch let error as ExportError {
            flowState = flowState.applyingFailure(message: error.localizedDescription, details: failureDetails(of: error), runID: runID)
            if case .failed = flowState { finished(false) }
        } catch {
            // The protocol only documents ExportError, but nothing stops a future conformer from
            // throwing something else. Wrap it rather than crash or show a bare "Error 17".
            let wrapped = ExportError.failedToCreateArchive(reason: error.localizedDescription)
            flowState = flowState.applyingFailure(message: wrapped.localizedDescription, details: [], runID: runID)
            if case .failed = flowState { finished(false) }
        }
    }

    /// Returns to the pre-export screen so the researcher can try again without losing their place.
    func retry() {
        flowState = .idle
    }

    private func failureDetails(of error: ExportError) -> [String] {
        if case .validationFailed(let details) = error { return details }
        return []
    }
}

/// Carried out of the detached export task as one Sendable value.
private struct ExportOutcome: Sendable {
    var result: ExportResult
    var archiveSizeBytes: Int
}
