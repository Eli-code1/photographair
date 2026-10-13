import Foundation
import simd

/// Design batch E, point 4 (review D, I12): "Show in Room" opens on the whole room, with every vent
/// found drawn in view, so the person sees where the vent is before Center goes close to it
/// (`HVACCandidateCameraPose`). The shots report found the close first view showed a white wall.
public enum HVACCandidateRoomFraming {
    public static func roomCamera(
        geometry: RoomGeometry?,
        annotations: RoomAnnotations,
        candidates: [HVACCandidate],
        viewportAspect: Float,
        verticalFOVRadians: Float
    ) -> OrbitCamera {
        let centers = candidates.map(\.center.simd).filter(SpatialMath.isFinite)
        guard let bounds = ReviewSceneBounds.bounds(geometry: geometry, annotations: annotations) else {
            return ReviewCameraFraming.defaultCamera
        }
        let low = centers.reduce(bounds.min) { simd_min($0, $1) }
        let high = centers.reduce(bounds.max) { simd_max($0, $1) }
        let corners = ReviewSceneBounds.framingPoints(geometry: geometry, annotations: annotations)
        return ReviewCameraFraming.camera(
            boundsMin: low,
            boundsMax: high,
            fitting: corners.isEmpty ? [] : corners + centers,
            viewportAspect: viewportAspect,
            verticalFOVRadians: verticalFOVRadians,
            topView: false
        )
    }
}
