import ARKit
import CoreGraphics
import IndoorAirMapperCore

/// A 3D position that was actually determined by a raycast against the scanned environment.
struct RaycastHit {
    let transform: SpatialTransform
    let position: SIMD3<Float>
    /// Unit normal of the surface that was hit, nil when ARKit did not give a usable one.
    let normal: SIMD3<Float>?
    /// Tracking at the moment of the raycast. Goes into the provenance of what is placed there.
    let trackingQuality: TrackingQuality
}

protocol Raycasting {
    /// `normalizedImagePoint` is in the captured camera image: (0,0) is the upper left corner and
    /// (1,1) is the lower right corner, the same convention as `ARFrame.raycastQuery`.
    @MainActor func raycast(normalizedImagePoint: CGPoint) -> Result<RaycastHit, PlacementError>
    @MainActor func raycastFromScreenCenter() -> Result<RaycastHit, PlacementError>
}

@MainActor
final class RaycastService: Raycasting {
    private let sessionManager: ARSessionManager

    init(sessionManager: ARSessionManager) {
        self.sessionManager = sessionManager
    }

    func raycast(normalizedImagePoint: CGPoint) -> Result<RaycastHit, PlacementError> {
        // Read once, so the quality that is recorded is the one the decision was made with.
        let tracking = sessionManager.trackingCondition
        guard sessionManager.isPlacementAllowed else {
            return .failure(.trackingTooPoor)
        }
        // The frame is used only inside this function and released on return (spec §150).
        guard let frame = sessionManager.currentFrame else {
            return .failure(.raycastMissed)
        }
        // On a LiDAR iPad `.estimatedPlane` is answered from the depth data, so it also hits
        // surfaces that plane detection has not outlined yet, such as a ceiling vent or a shelf.
        let query = frame.raycastQuery(from: normalizedImagePoint, allowing: .estimatedPlane, alignment: .any)
        guard let nearest = sessionManager.session.raycast(query).first else {
            return .failure(.raycastMissed)
        }
        return Self.hit(from: nearest.worldTransform, trackingQuality: tracking.quality)
    }

    func raycastFromScreenCenter() -> Result<RaycastHit, PlacementError> {
        // The camera image is shown aspect filled and centered, so the middle of the screen is the
        // middle of the image in every interface orientation.
        raycast(normalizedImagePoint: CGPoint(x: 0.5, y: 0.5))
    }

    /// A miss or a non-finite result is a handled failure. Nothing is ever substituted for a
    /// position that could not be determined (spec §138).
    static func hit(from worldTransform: simd_float4x4, trackingQuality: TrackingQuality) -> Result<RaycastHit, PlacementError> {
        guard let transform = try? SpatialTransform(validating: worldTransform) else {
            return .failure(.invalidTransform)
        }
        return .success(RaycastHit(
            transform: transform,
            position: transform.position,
            normal: surfaceNormal(of: worldTransform),
            trackingQuality: trackingQuality
        ))
    }

    /// ARKit raycast results use the same convention as plane anchors: the local Y axis of the
    /// result transform is perpendicular to the surface that was hit.
    private static func surfaceNormal(of worldTransform: simd_float4x4) -> SIMD3<Float>? {
        let column = worldTransform.columns.1
        let axis = SIMD3<Float>(column.x, column.y, column.z)
        let length = simd_length(axis)
        guard length.isFinite, length > 0 else { return nil }
        return axis / length
    }
}
