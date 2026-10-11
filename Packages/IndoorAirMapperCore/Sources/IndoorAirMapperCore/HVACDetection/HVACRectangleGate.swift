import CoreGraphics
import Foundation
import simd

/// Task 57: what is dropped before the tracker. The rectangle search reports at most
/// `maximumObservations` rectangles per frame, and windows, door frames, and doors used to take
/// those slots and the pictures of the frame first (spike-mobileclip-dataset-report.md: 24 of 63
/// vents found). They are set aside later anyway, so they are dropped as early as can be known.
public enum HVACRectangleGate {
    /// Rectangles whose image center, projected into the room model, lies on a window, a door, or
    /// an opening (`HVACCandidateRoomRules.isOnAnOpening`). Done before the pictures of the frame
    /// are chosen. Without a room model (during the scan) or a usable camera, nothing is dropped:
    /// the rules of the list set them aside later, as before.
    public static func droppingOpenings(
        _ candidates: [HVACImageCandidate],
        camera: CapturedCamera?,
        rules: HVACCandidateRoomRules?
    ) -> (kept: [HVACImageCandidate], droppedOnOpenings: Int) {
        guard let camera, let rules else { return (candidates, 0) }
        let kept = candidates.filter { candidate in
            guard let center = ImageCornerConversion.center(of: candidate),
                  let ray = camera.ray(throughNormalizedImagePoint: SIMD2(Float(center.x), Float(center.y))) else { return true }
            return !rules.isOnAnOpening(alongRayFrom: ray.origin, direction: ray.direction)
        }
        return (kept, candidates.count - kept.count)
    }

    /// Task 40's rule, now before the tracker: a side longer than `maximumPlausibleSideMeters` is a
    /// window or door frame, a baseboard, or the edge of a board, never one vent.
    public static func isWindowOrDoorFrameBySize(_ observation: HVACWorldObservation) -> Bool {
        max(observation.widthMeters, observation.heightMeters) > HVACDetectionConstants.maximumPlausibleSideMeters
    }
}
