import Foundation
import simd

/// Task 133: every stored position is in the scan's own frame. The camera's always were (raycasts in the scan's
/// session). Review in 3D now places on the room model moved into that frame (`CameraRoomModel`), so what it places is
/// too. Before, it placed on the saved model's own numbers, which differ from the scan's frame by the room's
/// `scanFrameOffset`.
///
/// So a file of a room with an offset can hold older positions placed on the model in the model's numbers. Those are
/// moved into the scan's frame once, each marked (`AnnotationProvenance.inTheScansFrame`), and the file marked
/// (`RoomAnnotations.handPlacedInTheScansFrame`). A marked position is never moved again, also when the file's own mark
/// was lost, and a position placed with the camera never moves. A room without an offset is left exactly as it is. A
/// room doesn't get an offset later while it holds what was placed: the offset is measured at the end of a scan, and a
/// room with annotations is never scanned again in place (rule 10 of AR-SESSION-RULES.md).
public enum HandPlacedFrame {
    /// Surely placed on the saved model: a tap or a move in Review in 3D (`roomModelTap`), or a suggestion used there
    /// (`manualEntry` with its `suggestion`, worked out on the model). A plain typed position (`manualEntry` without a
    /// suggestion) is in the numbers it was typed from, which the file doesn't keep: the edit sheet shows the stored
    /// numbers, also for a position from the camera, so it is never moved.
    public static func isPlacedOnTheModel(_ provenance: AnnotationProvenance) -> Bool {
        provenance.placementMethod == .roomModelTap || (provenance.placementMethod == .manualEntry && provenance.suggestion != nil)
    }

    /// Placed on the model and not yet known to be in the scan's frame.
    public static func needsMoving(_ provenance: AnnotationProvenance) -> Bool {
        isPlacedOnTheModel(provenance) && provenance.inTheScansFrame != true
    }

    public enum Outcome: Equatable, Sendable {
        /// Nothing to do: no offset, or nothing placed on the model left unmarked and the file already marked.
        case unchanged
        /// The file in the scan's frame and marked; `movedPositions` says whether a position moved or only marks changed.
        case inTheScansFrame(RoomAnnotations, movedPositions: Bool)
        /// A position couldn't be carried (its matrix refused): nothing is moved and nothing is marked.
        case couldNotMove(id: UUID)
    }

    /// The file with every unmarked position placed on the model moved into the scan's frame and marked, and the file
    /// marked, in a room with an offset. All or nothing.
    public static func moving(_ annotations: RoomAnnotations, offset: ScanFrameOffset?) -> Outcome {
        guard let offset else { return .unchanged }
        let scanFromModel = offset.modelFromScan.inverse
        var moved = annotations
        var movedPositions = false
        for index in moved.samplers.indices where needsMoving(moved.samplers[index].provenance) {
            let sampler = moved.samplers[index]
            guard let transform = carried(sampler.transform, by: scanFromModel) else { return .couldNotMove(id: sampler.id) }
            moved.samplers[index].transform = transform
            moved.samplers[index].surfaceNormal = sampler.surfaceNormal.map { turned($0, by: scanFromModel) }
            moved.samplers[index].provenance.suggestion?.offsetFromSuggestedSpot = sampler.provenance.suggestion?.offsetFromSuggestedSpot.map { turned($0, by: scanFromModel) }
            moved.samplers[index].provenance.inTheScansFrame = true
            movedPositions = true
        }
        for index in moved.hvac.indices where needsMoving(moved.hvac[index].provenance) {
            let vent = moved.hvac[index]
            guard let transform = carried(vent.transform, by: scanFromModel) else { return .couldNotMove(id: vent.id) }
            moved.hvac[index].transform = transform
            moved.hvac[index].surfaceNormal = vent.surfaceNormal.map { turned($0, by: scanFromModel) }
            moved.hvac[index].direction = vent.direction.map { turned($0, by: scanFromModel) }
            moved.hvac[index].provenance.inTheScansFrame = true
            movedPositions = true
        }
        guard movedPositions || annotations.handPlacedInTheScansFrame != true else { return .unchanged }
        moved.handPlacedInTheScansFrame = true
        return .inTheScansFrame(moved, movedPositions: movedPositions)
    }

    /// The file as every reader that puts it with the moved model takes it: in the scan's frame, in memory. Unchanged
    /// without an offset, and when a position couldn't be carried (the recorder says so).
    public static func inTheScansFrame(_ annotations: RoomAnnotations, offset: ScanFrameOffset?) -> RoomAnnotations {
        switch moving(annotations, offset: offset) {
        case .unchanged: return annotations
        case .inTheScansFrame(let moved, _): return moved
        case .couldNotMove(let id):
            AppLog.record("annotate", "hand placed positions not moved into the scan's frame room=\(annotations.roomID.uuidString): the position of \(id.uuidString) can't be carried")
            return annotations
        }
    }

    /// For a save in a room with an offset, after the file was moved: what was placed on the model since (on the moved
    /// model, so in the scan's frame) gets its mark, and so does the file.
    public static func markingNewPlacements(_ annotations: RoomAnnotations) -> RoomAnnotations {
        var marked = annotations
        for index in marked.samplers.indices where needsMoving(marked.samplers[index].provenance) {
            marked.samplers[index].provenance.inTheScansFrame = true
        }
        for index in marked.hvac.indices where needsMoving(marked.hvac[index].provenance) {
            marked.hvac[index].provenance.inTheScansFrame = true
        }
        marked.handPlacedInTheScansFrame = true
        return marked
    }

    /// Whether a position placed on the model was added or changed between the two (for a save that can't tell frames).
    public static func changesWhatWasPlacedOnTheModel(from before: RoomAnnotations?, to after: RoomAnnotations) -> Bool {
        let samplersBefore = Dictionary((before?.samplers ?? []).map { ($0.id, $0.transform) }, uniquingKeysWith: { a, _ in a })
        let ventsBefore = Dictionary((before?.hvac ?? []).map { ($0.id, $0.transform) }, uniquingKeysWith: { a, _ in a })
        return after.samplers.contains { isPlacedOnTheModel($0.provenance) && samplersBefore[$0.id] != $0.transform }
            || after.hvac.contains { isPlacedOnTheModel($0.provenance) && ventsBefore[$0.id] != $0.transform }
    }

    private static func carried(_ transform: SpatialTransform, by matrix: simd_float4x4) -> SpatialTransform? {
        try? SpatialTransform(validating: matrix * transform.simdMatrix)
    }

    private static func turned(_ vector: CodableVector3, by matrix: simd_float4x4) -> CodableVector3 {
        let turned = matrix * SIMD4<Float>(vector.simd, 0)
        return CodableVector3(SIMD3(turned.x, turned.y, turned.z))
    }
}
