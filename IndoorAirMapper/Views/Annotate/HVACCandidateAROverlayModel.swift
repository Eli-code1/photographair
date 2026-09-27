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
@MainActor
@Observable
final class HVACCandidateAROverlayModel {
    static let rootName = "hvacCandidateOverlay"

    let review: HVACCandidateReviewModel
    private(set) var highlightedID: UUID?
    /// Children are one outline per listed candidate, rebuilt after every change.
    @ObservationIgnored let root: Entity

    init(projectID: UUID, roomID: UUID, environment: AppEnvironment, editor: AnnotationEditor?) {
        review = HVACCandidateReviewModel(projectID: projectID, roomID: roomID, environment: environment, editor: editor)
        root = Entity()
        root.name = Self.rootName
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
        root.children.removeAll()
        for row in review.rows {
            root.addChild(HVACCandidateMarkerFactory.outline(for: row.candidate, number: row.number, highlighted: row.id == highlightedID))
        }
    }
}
