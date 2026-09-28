import Foundation
import IndoorAirMapperCore
import Observation

/// State of the HVAC candidate review screen (spec §34 to §36). The decisions (which candidates,
/// in which section, with which texts) are made by `HVACCandidateListBuilder` in the package.
@MainActor
@Observable
final class HVACCandidateReviewModel {
    enum LoadState: Equatable {
        case loading, loaded, failed
    }

    let projectID: UUID
    let roomID: UUID
    private(set) var state: LoadState = .loading
    private(set) var list = HVACCandidateList(likely: [], lessLikely: [])
    /// The room's scan-alignment.json does not allow placing: the room model may not line up with
    /// the camera view, or it could not be checked, and the user has not chosen to continue.
    private(set) var alignmentWarningIsShown = false
    /// Confirm is enabled exactly when the room's alignment document allows placing.
    private(set) var confirmIsBlocked = true
    /// The candidate whose confirm or reject is being saved, so its buttons cannot be tapped twice.
    private(set) var savingCandidateID: UUID?
    var errorMessage: String?

    @ObservationIgnored private var spatialContext = RoomSpatialContext()
    @ObservationIgnored private var annotations: RoomAnnotations
    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let pipeline: HVACDetectionPipeline
    @ObservationIgnored private let diagnostics: DiagnosticsModel
    @ObservationIgnored private let editor: AnnotationEditor
    @ObservationIgnored private let gate: ScanAlignmentGate

    /// Pass the editor of a screen that is open for the same room at the same time (AnnotateView).
    /// Two editors for one room would each keep their own copy of the annotations, and the next
    /// save of one would drop what the other added (spec §94: one editor per open room).
    @ObservationIgnored private let confirmGate: (@MainActor () -> String?)?

    /// `confirmGate`: from the live AR screen, refuses a confirm while the iPad's position in the
    /// room is not verified at that moment. Opened elsewhere it is nil and the stored alignment
    /// document decides, as the candidate positions were measured during detection.
    init(projectID: UUID, roomID: UUID, environment: AppEnvironment, editor: AnnotationEditor? = nil, confirmGate: (@MainActor () -> String?)? = nil) {
        self.confirmGate = confirmGate
        self.projectID = projectID
        self.roomID = roomID
        store = environment.projectStore
        pipeline = environment.hvacPipeline
        diagnostics = environment.diagnostics
        annotations = RoomAnnotations(roomID: roomID)
        self.editor = editor ?? AnnotationEditor(store: environment.projectStore, projectID: projectID, roomID: roomID)
        gate = ScanAlignmentGate(
            store: environment.projectStore,
            sessionManager: environment.arSessionManager,
            sampler: RaycastService(sessionManager: environment.arSessionManager)
        )
    }

    /// Set when detection stopped after an error in this room during this session.
    var detectionError: String? {
        pipeline.currentRoom?.roomID == roomID ? pipeline.lastError : nil
    }

    func load() async {
        do {
            let candidates = try await pipeline.loadCandidates(projectID: projectID, roomID: roomID)
            // What the room already resolved, so no candidate there is offered again.
            annotations = try await editor.load()
            // Without geometry every location reads "Location unknown", which is honest.
            let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
            let alignment = await loadAlignment()
            spatialContext = geometry?.spatialContext ?? RoomSpatialContext()
            list = HVACCandidateListBuilder.build(candidates: candidates, context: spatialContext, annotations: annotations)
            // A room without scan-alignment.json never allows placing (docs/AR-SESSION-RULES.md
            // rule 5), and a confirmed candidate is a placed annotation.
            let allowsPlacement = alignment?.allowsPlacement ?? false
            alignmentWarningIsShown = !allowsPlacement && !candidates.isEmpty
            confirmIsBlocked = !allowsPlacement
            state = .loaded
        } catch {
            AppLog.hvac.error("HVAC candidates could not be loaded: \(String(describing: error), privacy: .public)")
            state = .failed
        }
    }

    /// Returns true when the HVAC feature was saved.
    func confirm(_ row: HVACCandidateRow, type: HVACType, dischargePattern: DischargePattern) async -> Bool {
        guard !confirmIsBlocked, savingCandidateID == nil else { return false }
        if let refusal = confirmGate?() {
            errorMessage = refusal
            return false
        }
        savingCandidateID = row.id
        defer { savingCandidateID = nil }
        let now = Date()
        do {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains(HVACCandidateSeeder.forceConfirmFailureArgument) {
                throw PersistenceError.writeFailed(file: "annotations.json", reason: "forced for a UI test")
            }
            #endif
            // One save: the discharge pattern is part of the confirm (spec §41 applies it to supplies only).
            _ = try await editor.confirmCandidate(
                row.candidate,
                score: row.score,
                type: type,
                dischargePattern: HVACCandidateText.dischargePattern(for: type, chosen: dischargePattern),
                now: now
            )
            diagnostics.recordSave(succeeded: true, what: "HVAC feature")
        } catch {
            AppLog.hvac.error("Confirming an HVAC candidate failed: \(String(describing: error), privacy: .public)")
            diagnostics.recordSave(succeeded: false, what: "HVAC feature")
            errorMessage = HVACCandidateText.saveFailedMessage
            return false
        }
        await pipeline.resolve(row, as: .confirmed(type), projectID: projectID, roomID: roomID, at: now)
        await removeFromList(row.id)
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
            errorMessage = HVACCandidateText.saveFailedMessage
            return
        }
        await pipeline.resolve(row, as: .rejected, projectID: projectID, roomID: roomID, at: now)
        await removeFromList(row.id)
    }

    /// Only the resolved candidate changes, so the list is rebuilt without it instead of read again.
    private func removeFromList(_ candidateID: UUID) async {
        let remaining = (list.likely + list.lessLikely).map(\.candidate).filter { $0.id != candidateID }
        annotations = await editor.current
        list = HVACCandidateListBuilder.build(candidates: remaining, context: spatialContext, annotations: annotations)
    }

    /// Rule 5 of docs/AR-SESSION-RULES.md: `prepareForPlacement` runs a pending alignment check
    /// if this session can, and sets the session's placement lock. The stored document then
    /// decides Confirm. Nil when there is no readable document for this room, which never allows placing.
    private func loadAlignment() async -> ScanAlignmentDocument? {
        #if DEBUG
        if let seeded = HVACCandidateSeeder.alignmentDocuments[roomID] { return seeded }
        #endif
        await gate.prepareForPlacement(projectID: projectID, roomID: roomID)
        return await gate.storedDocument(projectID: projectID, roomID: roomID)
    }
}
