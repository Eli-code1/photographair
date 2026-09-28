import Foundation
import IndoorAirMapperCore
import Observation
import RealityKit

/// What the live AR annotation screen needs to show HVAC candidates as numbered outlines in the
/// real world, with Confirm and Reject (Task 18). Ready to wire in; the AR screen owns one.
///
/// Wiring, in the AR screen (see the Task 18 report for the full steps):
/// 1. Create it with the screen's own `AnnotationEditor`, call `load()` once the room is open.
/// 2. Add `root` to an `AnchorEntity(world: .zero)` of the ARView's scene: candidate positions are
///    in the world frame of the scan, which the session holds while placing is allowed.
/// 3. On a tap, pass the hit entity to `select(tapped:)`; show the bar for `highlightedRow`.
/// 4. Confirm with `confirm(type:dischargePattern:)`, reject with `reject()`.
/// 5. Call `load()` again when `environment.hvacPipeline.stableCandidates` changes.
/// 6. Call `refreshVisibility()` whenever the session's frame state may have changed (the AR
///    screen already polls it); the outlines are hidden while `showsWorldAnchoredContent` is false.
@MainActor
@Observable
final class HVACCandidateAROverlayModel {
    static let rootName = "hvacCandidateOverlay"

    /// Owns its own review model and therefore its own numbering. The numbers agree with the list
    /// screen because both number the same candidate list in the same order (list order, from
    /// `HVACCandidateListBuilder`). They can differ only if the candidates changed between the
    /// moment the list was opened and the moment this model loaded; `load()` then renumbers.
    let review: HVACCandidateReviewModel
    let roomID: UUID
    private(set) var highlightedID: UUID?
    @ObservationIgnored private let sessionManager: ARSessionManager
    /// Children are one outline per listed candidate, rebuilt after every change.
    @ObservationIgnored let root: Entity

    init(projectID: UUID, roomID: UUID, environment: AppEnvironment, editor: AnnotationEditor?) {
        review = HVACCandidateReviewModel(projectID: projectID, roomID: roomID, environment: environment, editor: editor)
        self.roomID = roomID
        sessionManager = environment.arSessionManager
        root = Entity()
        root.name = Self.rootName
        root.isEnabled = false
    }

    /// True only while the session holds the coordinate frame of this room's scan, so an outline
    /// is drawn at its real place and never in a frame that is being restored or was lost.
    /// This is the one place to change at the merge with task-10 and task-12: point it at
    /// `sessionManager.isFrameVerified(for: roomID)` there.
    var showsWorldAnchoredContent: Bool {
        sessionManager.worldFrameState == .held && sessionManager.activeRoomID == roomID
    }

    func refreshVisibility() {
        let shows = showsWorldAnchoredContent
        if root.isEnabled != shows { root.isEnabled = shows }
    }

    var highlightedRow: HVACCandidateRow? {
        review.rows.first { $0.id == highlightedID }
    }

    func load() async {
        await review.load()
        if highlightedRow == nil { highlightedID = nil }
        rebuild()
    }

    /// Returns true when the tap was on a candidate.
    @discardableResult
    func select(tapped entity: Entity?) -> Bool {
        guard let id = HVACCandidateMarkerFactory.candidateID(of: entity, among: Set(review.rows.map(\.id))) else { return false }
        highlightedID = id
        rebuild()
        return true
    }

    func confirm(type: HVACType, dischargePattern: DischargePattern) async -> Bool {
        guard let row = highlightedRow else { return false }
        let saved = await review.confirm(row, type: type, dischargePattern: dischargePattern)
        if saved { highlightedID = nil }
        rebuild()
        return saved
    }

    func reject() async {
        guard let row = highlightedRow else { return }
        await review.reject(row)
        if review.errorMessage == nil { highlightedID = nil }
        rebuild()
    }

    private func rebuild() {
        refreshVisibility()
        root.children.removeAll()
        for row in review.rows {
            root.addChild(HVACCandidateMarkerFactory.outline(for: row.candidate, number: row.number, highlighted: row.id == highlightedID))
        }
    }
}
