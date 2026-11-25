import Foundation
import simd

/// Task 95's review, Low 2: the vent search on a visit where the floor reads higher or lower than at the scan. Hand
/// placed positions are taken into the scan's numbers since task 95 (audit ANNO-2); the vent search's sightings are
/// too, so a candidate confirmed on such a visit is stored where the scan's positions are, and a tap compared with it
/// is in the same numbers. Its camera, its raycast hits and the camera that draws its outlines are all moved by the
/// shift; nothing else (rotations, sizes, the picture) changes.
public extension TrueFloorShift {
    /// A position the session reads, in the scan's numbers: the shift taken out of its height.
    static func ventSearch(position: SIMD3<Float>, shiftMeters: Double) -> SIMD3<Float> {
        guard shiftMeters != 0, shiftMeters.isFinite else { return position }
        return SIMD3(position.x, position.y - Float(shiftMeters), position.z)
    }

    /// The analyzed picture's camera in the scan's numbers, so the depth and the rays of its boxes are too.
    static func ventSearch(camera: CapturedCamera, shiftMeters: Double) -> CapturedCamera {
        var moved = camera
        moved.cameraToWorld = lowered(camera.cameraToWorld, shiftMeters)
        return moved
    }

    /// The camera of the view on screen in the scan's numbers, for outlines of candidates in those numbers.
    static func ventSearch(camera: ViewCamera, shiftMeters: Double) -> ViewCamera {
        var moved = camera
        moved.cameraToWorld = lowered(camera.cameraToWorld, shiftMeters)
        return moved
    }

    private static func lowered(_ pose: simd_float4x4, _ shiftMeters: Double) -> simd_float4x4 {
        guard shiftMeters != 0, shiftMeters.isFinite else { return pose }
        var moved = pose
        moved.columns.3.y -= Float(shiftMeters)
        return moved
    }
}
