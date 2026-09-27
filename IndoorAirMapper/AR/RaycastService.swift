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

/// A position found for the HVAC detection pipeline. A type of its own, so that it cannot be
/// handed to code that stores the position of an annotation, which takes a `RaycastHit`.
struct CandidateHit {
    let transform: SpatialTransform
    let position: SIMD3<Float>
    /// Unit normal of the surface that was hit, nil when ARKit did not give a usable one.
    let normal: SIMD3<Float>?
    let trackingQuality: TrackingQuality

    init(_ hit: RaycastHit) {
        transform = hit.transform
        position = hit.position
        normal = hit.normal
        trackingQuality = hit.trackingQuality
    }
}

/// Positions for the scan alignment check. Separate from `Raycasting`, because the check must
/// be able to determine positions while placing is still locked.
protocol ScanSampling {
    /// A hit on whatever surface is there, from depth data. Nil when nothing was hit or when no
    /// position can be trusted right now.
    @MainActor func alignmentSample(normalizedImagePoint: CGPoint) -> ScanAlignmentSample?
    /// A hit on a vertical plane that plane detection has already outlined. Its normal is the
    /// normal of the detected plane, which is more reliable than the one estimated from depth.
    /// Nil when there is no such plane at this point. Only useful after the configuration
    /// switch, because RoomPlan captures without plane detection.
    @MainActor func verticalPlaneSample(normalizedImagePoint: CGPoint) -> ScanAlignmentSample?
}

/// The entry point of the HVAC detection pipeline (Task 13), and of nothing else.
///
/// It works during a capture and while placing is locked, because what the pipeline gathers are
/// only candidates: they are reviewed later, and the review screen is gated by the alignment
/// document of the room. NOTHING obtained through this protocol may be stored as the position
/// of an annotation. Positions of annotations come from `Raycasting`.
protocol CandidateRaycasting {
    /// Needs a running session, a verified frame, and usable tracking. Does not need the
    /// alignment check to have passed.
    @MainActor func candidateRaycast(normalizedImagePoint: CGPoint) -> Result<CandidateHit, PlacementError>
}

protocol Raycasting {
    /// `normalizedImagePoint` is in the captured camera image: (0,0) is the upper left corner and
    /// (1,1) is the lower right corner, the same convention as `ARFrame.raycastQuery`.
    @MainActor func raycast(normalizedImagePoint: CGPoint) -> Result<RaycastHit, PlacementError>
    @MainActor func raycastFromScreenCenter() -> Result<RaycastHit, PlacementError>
}

@MainActor
final class RaycastService: Raycasting, ScanSampling, CandidateRaycasting {
    private let sessionManager: ARSessionManager

    init(sessionManager: ARSessionManager) {
        self.sessionManager = sessionManager
    }

    func raycast(normalizedImagePoint: CGPoint) -> Result<RaycastHit, PlacementError> {
        raycast(normalizedImagePoint: normalizedImagePoint) { sessionManager.isPlacementAllowed(tracking: $0) }
    }

    func candidateRaycast(normalizedImagePoint: CGPoint) -> Result<CandidateHit, PlacementError> {
        raycast(normalizedImagePoint: normalizedImagePoint) { sessionManager.isSamplingAllowed(tracking: $0) }
            .map(CandidateHit.init)
    }

    /// Samples are also taken while the frame is unverified: they are what the frame is
    /// verified with. They are compared with the room model and never stored.
    func alignmentSample(normalizedImagePoint: CGPoint) -> ScanAlignmentSample? {
        let result = raycast(normalizedImagePoint: normalizedImagePoint) {
            sessionManager.isVerificationSamplingAllowed(tracking: $0)
        }
        guard case .success(let hit) = result else { return nil }
        return ScanAlignmentSample(position: hit.position, normal: hit.normal)
    }

    func verticalPlaneSample(normalizedImagePoint: CGPoint) -> ScanAlignmentSample? {
        let result = raycast(
            normalizedImagePoint: normalizedImagePoint,
            target: .existingPlaneGeometry,
            alignment: .vertical
        ) { sessionManager.isVerificationSamplingAllowed(tracking: $0) }
        guard case .success(let hit) = result else { return nil }
        return ScanAlignmentSample(position: hit.position, normal: hit.normal)
    }

    /// The frame is read once. The tracking condition of that frame decides whether a position
    /// may be determined, the raycast starts from that frame, and the quality recorded in the
    /// hit is the one of that frame. The frame is released on return (spec §150).
    private func raycast(
        normalizedImagePoint: CGPoint,
        target: ARRaycastQuery.Target = .estimatedPlane,
        alignment: ARRaycastQuery.TargetAlignment = .any,
        isAllowed: (TrackingCondition) -> Bool
    ) -> Result<RaycastHit, PlacementError> {
        guard let frame = sessionManager.currentFrameWhileRunning else {
            return .failure(.trackingTooPoor)
        }
        let tracking = ARSessionStatus.condition(of: frame.camera.trackingState)
        guard isAllowed(tracking) else {
            return .failure(.trackingTooPoor)
        }
        // On a LiDAR iPad `.estimatedPlane` is answered from the depth data, so it also hits
        // surfaces that plane detection has not outlined yet, such as a ceiling vent or a shelf.
        let query = frame.raycastQuery(from: normalizedImagePoint, allowing: target, alignment: alignment)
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
