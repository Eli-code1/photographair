import Foundation

/// The Export screen's state machine (spec §77, §81, §140), kept here so it can be tested without
/// SwiftUI and so its rules do not live only in a view model.
///
/// Every export run carries its own ID. A fast double tap of the start button, or the screen being
/// left and returned to while a detached export is still finishing, must never let a second export
/// start, and must never let a superseded run's outcome overwrite whatever the flow moved on to.
public enum ExportFlowState: Equatable, Sendable {
    case idle
    case exporting(runID: UUID)
    case succeeded(ExportResult)
    case failed(message: String, details: [String])

    /// Nil unless starting a new export is allowed from this state. Only `.exporting` refuses: an
    /// export already in flight must run to completion (or be superseded) before another can start.
    public func startingExport(runID: UUID) -> ExportFlowState? {
        if case .exporting = self { return nil }
        return .exporting(runID: runID)
    }

    /// Moves to `.succeeded` only when `runID` matches the run this state is currently tracking.
    /// A result from a run that was superseded (a new export started, or the flow was reset to
    /// `.idle`) is silently ignored, leaving whatever the flow already moved on to untouched.
    public func applyingResult(_ result: ExportResult, runID: UUID) -> ExportFlowState {
        guard case .exporting(let currentRunID) = self, currentRunID == runID else { return self }
        return .succeeded(result)
    }

    /// The failure counterpart of `applyingResult(_:runID:)`, with the same stale-run protection.
    public func applyingFailure(message: String, details: [String], runID: UUID) -> ExportFlowState {
        guard case .exporting(let currentRunID) = self, currentRunID == runID else { return self }
        return .failed(message: message, details: details)
    }
}
