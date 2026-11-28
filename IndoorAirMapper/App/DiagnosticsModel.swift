import Foundation
import IndoorAirMapperCore
import Observation

/// Live app state for the development diagnostics panel (spec §91). Every field starts at a plain
/// default so a screen not built yet, or not reached this session, never blocks this panel from
/// showing something sensible.
@MainActor
@Observable
final class DiagnosticsModel {
    static let notStarted = "Not started"

    // Task 138 (store recheck): the AR position, world mapping, RoomPlan and mesh rows went. Nothing ever wrote them,
    // so every Release build showed "Not started" and 0 there, also during and after a scan.
    var hvacCandidateCount = 0
    /// Task 33: the last answer about a vent kept for learning, or why it could not be kept.
    var lastAnswerStatus = DiagnosticsModel.notStarted
    var failedAnswerCount = 0
    var currentProjectID: UUID?
    var currentRoomID: UUID?
    var lastSaveStatus = DiagnosticsModel.notStarted
    var lastSaveAt: Date?
    var lastExportStatus = DiagnosticsModel.notStarted
    var lastExportAt: Date?

    init() {}

    /// `what` is a fixed category such as "annotations" or "room", never user-entered text
    /// (spec §90): this panel and its backing state are shown on screen and must never leak a note.
    /// No user text: only the kind of answer.
    func recordAnswer(succeeded: Bool, outcome: HVACAnswerOutcome) {
        lastAnswerStatus = succeeded ? "Kept answer (\(outcome.rawValue))" : "Failed to keep answer (\(outcome.rawValue))"
        if !succeeded { failedAnswerCount += 1 }
    }

    func recordSave(succeeded: Bool, what: String) {
        lastSaveStatus = succeeded ? "Saved \(what)" : "Failed to save \(what)"
        lastSaveAt = Date()
    }

    /// Fix round 1 of task 138 (review M5): only whether an export worked, never a file's name, which holds the project's
    /// name (spec §90). Every export writes it: the project, the 3D models and Share Pictures for Research.
    func recordExport(succeeded: Bool) {
        lastExportStatus = succeeded ? "Export succeeded" : "Export failed"
        lastExportAt = Date()
    }
}
