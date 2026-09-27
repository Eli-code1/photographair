import Foundation
import IndoorAirMapperCore
import Observation

/// State of the HVAC candidate review screen (spec §34 to §36). The decisions (which candidates,
/// in which section, with which texts) are made by `HVACCandidateListBuilder` in the package.
@MainActor
@Observable
final class HVACCandidateReviewModel {
    static let saveFailedMessage = "Couldn't save that change.\n\nYour project is still saved.\n\nTry again."
    static let loadFailedMessage = "Couldn't load the HVAC candidates.\n\nYour project is still saved.\n\nYou can still add HVAC features by hand."

    enum LoadState: Equatable {
        case loading, loaded, failed
    }

    let projectID: UUID
    let roomID: UUID
    private(set) var state: LoadState = .loading
    private(set) var list = HVACCandidateList(likely: [], lessLikely: [])
    /// The alignment check of the scan said the room model may not line up with the camera view.
    private(set) var alignmentIsSuspect = false
    /// True while that verdict stands and the user has not chosen "Continue Anyway" for the scan.
    private(set) var confirmIsBlocked = false
    /// The candidate whose confirm or reject is being saved, so its buttons cannot be tapped twice.
    private(set) var savingCandidateID: UUID?
    var errorMessage: String?

    @ObservationIgnored private var spatialContext = RoomSpatialContext()
    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let pipeline: HVACDetectionPipeline
    @ObservationIgnored private let diagnostics: DiagnosticsModel
    @ObservationIgnored private let editor: AnnotationEditor

    /// Pass the editor of a screen that is open for the same room at the same time (AnnotateView).
    /// Two editors for one room would each keep their own copy of the annotations, and the next
    /// save of one would drop what the other added (spec §94: one editor per open room).
    init(projectID: UUID, roomID: UUID, environment: AppEnvironment, editor: AnnotationEditor? = nil) {
        self.projectID = projectID
        self.roomID = roomID
        store = environment.projectStore
        pipeline = environment.hvacPipeline
        diagnostics = environment.diagnostics
        self.editor = editor ?? AnnotationEditor(store: environment.projectStore, projectID: projectID, roomID: roomID)
    }

    /// Set when detection stopped after an error in this room during this session.
    var detectionError: String? {
        pipeline.currentRoom?.roomID == roomID ? pipeline.lastError : nil
    }

    func load() async {
        do {
            let candidates = try await pipeline.loadCandidates(projectID: projectID, roomID: roomID)
            // Without geometry every location reads "Location unknown", which is honest.
            let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
            let alignment = await loadAlignment()
            spatialContext = geometry?.spatialContext ?? RoomSpatialContext()
            list = HVACCandidateListBuilder.build(candidates: candidates, context: spatialContext)
            alignmentIsSuspect = alignment?.result.verdict == .suspect
            confirmIsBlocked = alignment?.blocksPlacement ?? false
            state = .loaded
        } catch {
            AppLog.hvac.error("HVAC candidates could not be loaded: \(String(describing: error), privacy: .public)")
            state = .failed
        }
    }

    /// Returns true when the HVAC feature was saved.
    func confirm(_ row: HVACCandidateRow, type: HVACType, dischargePattern: DischargePattern) async -> Bool {
        guard !confirmIsBlocked, savingCandidateID == nil else { return false }
        savingCandidateID = row.id
        defer { savingCandidateID = nil }
        let now = Date()
        do {
            let annotation = try await editor.confirmCandidate(row.candidate, score: row.score, type: type, now: now)
            // Spec §41: the discharge pattern is asked only for supplies.
            if type == .supply, dischargePattern != annotation.dischargePattern {
                var updated = annotation
                updated.dischargePattern = dischargePattern
                try await editor.updateHVAC(updated, now: now)
            }
            diagnostics.recordSave(succeeded: true, what: "HVAC feature")
        } catch {
            AppLog.hvac.error("Confirming an HVAC candidate failed: \(String(describing: error), privacy: .public)")
            diagnostics.recordSave(succeeded: false, what: "HVAC feature")
            errorMessage = Self.saveFailedMessage
            return false
        }
        await pipeline.resolve(row, as: .confirmed(type), projectID: projectID, roomID: roomID, at: now)
        removeFromList(row.id)
        return true
    }

    func reject(_ row: HVACCandidateRow) async {
        guard savingCandidateID == nil else { return }
        savingCandidateID = row.id
        defer { savingCandidateID = nil }
        let now = Date()
        do {
            try await editor.rejectCandidate(row.candidate, now: now)
            diagnostics.recordSave(succeeded: true, what: "rejected HVAC candidate")
        } catch {
            AppLog.hvac.error("Rejecting an HVAC candidate failed: \(String(describing: error), privacy: .public)")
            diagnostics.recordSave(succeeded: false, what: "rejected HVAC candidate")
            errorMessage = Self.saveFailedMessage
            return
        }
        await pipeline.resolve(row, as: .rejected, projectID: projectID, roomID: roomID, at: now)
        removeFromList(row.id)
    }

    /// Only the resolved candidate changes, so the list is rebuilt without it instead of read again.
    private func removeFromList(_ candidateID: UUID) {
        let remaining = (list.likely + list.lessLikely).map(\.candidate).filter { $0.id != candidateID }
        list = HVACCandidateListBuilder.build(candidates: remaining, context: spatialContext)
    }

    private func loadAlignment() async -> ScanAlignmentDocument? {
        guard let url = await store.artifactURL(.scanAlignment, projectID: projectID, roomID: roomID),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data)
    }
}
