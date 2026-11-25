import Foundation
import simd

/// Task 80: the true floor. What the camera view draws is shifted up or down so that it sits
/// where the depth sensor finds the floor now.
///
/// A position check compares the floor the depth sensor finds now with the floor the check of
/// the scan found (`ScanAlignmentResult.floorChangeSinceScanMeters`). When that check passes
/// (the walls agree) and the floor reads higher or lower than at the scan, the frame of the
/// session reads everything that was placed at the scan too low or too high by that much. The
/// markers of samplers and vents in the camera view are drawn shifted by it for the visit.
/// Nothing is written to the files of the room, and the export is untouched: the stored
/// positions stay in the frame of the scan.
///
/// Not `floorOffsetMeters`: that is the distance between the floor of the room model and the
/// floor the depth sensor finds, and it is there at the scan already (0.038 m in the room of the
/// field finding, 0.055 m on the come back). Positions placed with the camera lie on the real
/// floor, not on the floor of the room model, so that distance is not theirs. Right after a
/// scan the frame is the frame of the scan, and nothing is shifted.
public enum TrueFloorShift {
    /// Below this the floor agrees, give or take the noise of the depth sensor.
    public static let smallestMeters: Double = 0.01
    /// Above this the change is not trusted: a passed check with such a change says that the
    /// floor of the scan read badly (`positionCheckFloorLimitWhereTheFloorReadsBadlyMeters`).
    public static let largestMeters: Double = 0.10

    /// The vertical shift for what is drawn, in meters, up when positive. Nil when the check
    /// says nothing about the height: it did not pass, the floor was not judged, or the floor
    /// was not compared with the scan. Zero when the floor agrees or the change is too large.
    public static func shift(after result: ScanAlignmentResult) -> Double? {
        guard result.passes, result.floorWasJudged, let change = result.floorChangeSinceScanMeters, change.isFinite else {
            return nil
        }
        let size = abs(change)
        guard size >= smallestMeters, size <= largestMeters else { return 0 }
        return change
    }

    /// Audit ANNO-2: a position the camera finds on such a visit, in the numbers of the scan: the shift taken out, so
    /// it is stored where the scan's positions are, and the shifted drawing puts it back where the person aimed.
    public static func inTheScan(_ position: SIMD3<Float>, shiftMeters: Double) -> SIMD3<Float> {
        guard shiftMeters != 0, shiftMeters.isFinite else { return position }
        return SIMD3(position.x, position.y - Float(shiftMeters), position.z)
    }

    /// The same for a pose: only its height changes.
    public static func inTheScan(_ transform: SpatialTransform, shiftMeters: Double) throws -> SpatialTransform {
        guard shiftMeters != 0, shiftMeters.isFinite else { return transform }
        var matrix = transform.simdMatrix
        matrix.columns.3.y -= Float(shiftMeters)
        return try SpatialTransform(validating: matrix)
    }

    /// A camera pose (the photo's, the one the outline search casts from) in the numbers of the scan: only its height
    /// changes, by the shift taken out.
    public static func inTheScan(pose: simd_float4x4, shiftMeters: Double) -> simd_float4x4 {
        guard shiftMeters != 0, shiftMeters.isFinite else { return pose }
        var moved = pose
        moved.columns.3.y -= Float(shiftMeters)
        return moved
    }

    /// The view's camera in the numbers of the scan, to draw and drag what is in them (the outline under review) where
    /// the person sees it.
    public static func inTheScan(_ camera: ViewCamera, shiftMeters: Double) -> ViewCamera {
        var moved = camera
        moved.cameraToWorld = inTheScan(pose: camera.cameraToWorld, shiftMeters: shiftMeters)
        return moved
    }

    /// A point given in the scan's numbers, back in the session's (the shift added again): the origin of a ray the
    /// session is asked to cast.
    public static func inTheSession(_ position: SIMD3<Float>, shiftMeters: Double) -> SIMD3<Float> {
        guard shiftMeters != 0, shiftMeters.isFinite else { return position }
        return SIMD3(position.x, position.y + Float(shiftMeters), position.z)
    }

    /// The shift after `result`, with `inForce` the shift of the visit so far: a check that says
    /// nothing about the height leaves it as it is.
    public static func shift(after result: ScanAlignmentResult, inForce: Double) -> Double {
        shift(after: result) ?? inForce
    }
}
