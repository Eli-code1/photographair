import Foundation
import simd

/// Task 133 (the coordinator's follow-up): every stored position is in the scan's own frame. The camera's always were
/// (raycasts in the scan's session). Review in 3D now places on the room model moved into that frame
/// (`CameraRoomModel`), so what it places is too. Before, it placed on the saved model's own numbers, which differ from
/// the scan's frame by the room's `scanFrameOffset`.
///
/// So a file written before in a room with an offset can hold hand-placed positions in the model's frame. Such a file
/// has no `handPlacedInTheScansFrame`. When it is read with the room's offset, its hand-placed samplers and vents are
/// moved into the scan's frame once and the file is marked; a marked file, and every file of a room without an offset,
/// is left exactly as it is. A room doesn't get an offset later while it holds what was placed: the offset is measured
/// at the end of a scan, and a room with annotations is never scanned again in place (rule 10 of AR-SESSION-RULES.md).
public enum HandPlacedFrame {
    /// Placed on the saved model, not with the camera: a tap or a move in Review in 3D, a typed position, or a
    /// suggestion used there.
    public static func isPlacedOnTheModel(_ method: PlacementMethod) -> Bool {
        method == .roomModelTap || method == .manualEntry
    }

    /// The annotations with every hand-placed position in the scan's frame, and the file marked, in a room with an
    /// offset whose file isn't marked yet. Anything else comes back unchanged.
    public static func inTheScansFrame(_ annotations: RoomAnnotations, offset: ScanFrameOffset?) -> RoomAnnotations {
        guard let offset, annotations.handPlacedInTheScansFrame != true else { return annotations }
        let scanFromModel = offset.modelFromScan.inverse
        var moved = annotations
        moved.samplers = annotations.samplers.map { sampler in
            guard isPlacedOnTheModel(sampler.provenance.placementMethod) else { return sampler }
            var copy = sampler
            copy.transform = carried(sampler.transform, by: scanFromModel)
            copy.surfaceNormal = sampler.surfaceNormal.map { turned($0, by: scanFromModel) }
            copy.provenance.suggestion?.offsetFromSuggestedSpot = sampler.provenance.suggestion?.offsetFromSuggestedSpot.map { turned($0, by: scanFromModel) }
            return copy
        }
        moved.hvac = annotations.hvac.map { vent in
            guard isPlacedOnTheModel(vent.provenance.placementMethod) else { return vent }
            var copy = vent
            copy.transform = carried(vent.transform, by: scanFromModel)
            copy.surfaceNormal = vent.surfaceNormal.map { turned($0, by: scanFromModel) }
            copy.direction = vent.direction.map { turned($0, by: scanFromModel) }
            return copy
        }
        moved.handPlacedInTheScansFrame = true
        return moved
    }

    /// Whether `inTheScansFrame` moved a position (not only marked the file).
    public static func movedAPosition(from before: RoomAnnotations, to after: RoomAnnotations) -> Bool {
        before.samplers != after.samplers || before.hvac != after.hvac
    }

    private static func carried(_ transform: SpatialTransform, by matrix: simd_float4x4) -> SpatialTransform {
        (try? SpatialTransform(validating: matrix * transform.simdMatrix)) ?? transform
    }

    private static func turned(_ vector: CodableVector3, by matrix: simd_float4x4) -> CodableVector3 {
        let turned = matrix * SIMD4<Float>(vector.simd, 0)
        return CodableVector3(SIMD3(turned.x, turned.y, turned.z))
    }
}
