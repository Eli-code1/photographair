import ARKit
import CoreGraphics
import UIKit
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

/// The entry point of the HVAC detection pipeline (Task 13), and of nothing else.
///
/// It works during a capture and while placing is locked, because what the pipeline gathers are
/// only candidates: they are reviewed later, and the review screen is gated by the alignment
/// document of the room. NOTHING obtained through this protocol may be stored as the position
/// of an annotation. Positions of annotations come from `Raycasting`.
/// Task 110: a corner the person tapped while lining the room up by two corners, in the numbers of the session
/// that runs without the map. A type of its own, so that the compiler refuses to store it as the position of an
/// annotation (which takes a `RaycastHit`). `floorHeight` is the floor read live at the corner (a horizontal raycast
/// at the same point), nil when none was found.
struct CornerTap {
    let position: SIMD3<Float>
    let floorHeight: Float?
}

protocol CandidateRaycasting {
    /// Needs a running session, a verified frame, and usable tracking. Does not need the
    /// alignment check to have passed.
    @MainActor func candidateRaycast(normalizedImagePoint: CGPoint) -> Result<CandidateHit, PlacementError>
    /// Audit PIPE-3: along the ray of the picture the point was found in (`CapturedCamera.ray`), with the same rule,
    /// so a point is never cast from a later pose of the iPad.
    @MainActor func candidateRaycast(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Result<CandidateHit, PlacementError>
}

protocol Raycasting {
    /// `normalizedImagePoint` is in the captured camera image: (0,0) is the upper left corner and
    /// (1,1) is the lower right corner, the same convention as `ARFrame.raycastQuery`.
    @MainActor func raycast(normalizedImagePoint: CGPoint) -> Result<RaycastHit, PlacementError>
    @MainActor func raycastFromScreenCenter() -> Result<RaycastHit, PlacementError>
    /// Along a ray in the room, for a point of an image taken earlier: the ray of the camera that
    /// took that image (`CapturedCamera.ray`), so the point is not cast from a later pose.
    /// `origin` and the hit are in the scan's numbers, as the pose of `AnnotateFrameSource.captureFrame` is.
    @MainActor func raycast(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Result<RaycastHit, PlacementError>
    /// Build 78: whether the middle of the screen has a surface to measure now, for the line that
    /// says so. Nothing is kept. True when it can't be told, so no line shows for another reason.
    @MainActor func hasSurfaceInAim() -> Bool
    /// Task b89: the point in the middle of the screen, only looked at for the aim marker while the CO2 sensor
    /// is placed. Never stored: a position comes from `raycastFromScreenCenter` in `place()`. Nil when the iPad
    /// can't measure it or placing isn't allowed now.
    @MainActor func aimedPoint() -> SIMD3<Float>?
}

extension Raycasting {
    /// The form harness has fake hits in turn, and a look must not use one up.
    @MainActor func hasSurfaceInAim() -> Bool { true }
    @MainActor func aimedPoint() -> SIMD3<Float>? { nil }
}

@MainActor
final class RaycastService: Raycasting, CandidateRaycasting {
    private let sessionManager: ARSessionManager

    init(sessionManager: ARSessionManager) {
        self.sessionManager = sessionManager
    }

    func raycast(normalizedImagePoint: CGPoint) -> Result<RaycastHit, PlacementError> {
        raycast(normalizedImagePoint: normalizedImagePoint) { sessionManager.isPlacementAllowed(tracking: $0) }
            .flatMap(inTheScan)
    }

    /// Audit ANNO-2: on a visit where the floor reads higher or lower than at the scan (`TrueFloorShift`), the session
    /// reads every position off by that much. A position for placing is taken back into the scan's numbers here, the
    /// one place every placing raycast passes, so it is stored where the scan's positions are, and the shifted drawing
    /// puts it where the person aimed. The vent search's candidate raycasts are left as they are.
    private func inTheScan(_ hit: RaycastHit) -> Result<RaycastHit, PlacementError> {
        let shift = sessionManager.trueFloorShiftMeters
        guard shift != 0 else { return .success(hit) }
        guard let transform = try? TrueFloorShift.inTheScan(hit.transform, shiftMeters: shift) else { return .failure(.invalidTransform) }
        return .success(RaycastHit(transform: transform, position: transform.position, normal: hit.normal, trackingQuality: hit.trackingQuality))
    }

    func candidateRaycast(normalizedImagePoint: CGPoint) -> Result<CandidateHit, PlacementError> {
        raycast(normalizedImagePoint: normalizedImagePoint) { sessionManager.isSamplingAllowed(tracking: $0) }
            .map(CandidateHit.init)
    }

    func candidateRaycast(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Result<CandidateHit, PlacementError> {
        guard let frame = sessionManager.currentFrameWhileRunning else {
            return .failure(.trackingTooPoor)
        }
        let tracking = ARSessionStatus.condition(of: frame.camera.trackingState)
        guard sessionManager.isSamplingAllowed(tracking: tracking) else {
            return .failure(.trackingTooPoor)
        }
        let query = ARRaycastQuery(origin: origin, direction: direction, allowing: .estimatedPlane, alignment: .any)
        guard let nearest = sessionManager.session.raycast(query).first else {
            return .failure(.raycastMissed)
        }
        return Self.hit(from: nearest.worldTransform, trackingQuality: tracking.quality).map(CandidateHit.init)
    }

    /// The frame is read once. The tracking condition of that frame decides whether a position
    /// may be determined, the raycast starts from that frame, and the quality recorded in the
    /// hit is the one of that frame. The frame is released on return (spec §150).
    private func raycast(
        normalizedImagePoint: CGPoint,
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
        let query = frame.raycastQuery(from: normalizedImagePoint, allowing: .estimatedPlane, alignment: .any)
        guard let nearest = sessionManager.session.raycast(query).first else {
            return .failure(.raycastMissed)
        }
        return Self.hit(from: nearest.worldTransform, trackingQuality: tracking.quality)
    }

    /// The tracking of the newest frame decides, as for a point of the image; the ray itself
    /// comes from the frame the caller looked at. Review of task 95, must-fix 3 and Low 1: `origin` is in the scan's
    /// numbers, so the shift is added back for ARKit's query and taken out of the hit again.
    func raycast(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Result<RaycastHit, PlacementError> {
        guard let frame = sessionManager.currentFrameWhileRunning else {
            return .failure(.trackingTooPoor)
        }
        let tracking = ARSessionStatus.condition(of: frame.camera.trackingState)
        guard sessionManager.isPlacementAllowed(tracking: tracking) else {
            return .failure(.trackingTooPoor)
        }
        let inTheSession = TrueFloorShift.inTheSession(origin, shiftMeters: sessionManager.trueFloorShiftMeters)
        let query = ARRaycastQuery(origin: inTheSession, direction: direction, allowing: .estimatedPlane, alignment: .any)
        guard let nearest = sessionManager.session.raycast(query).first else {
            return .failure(.raycastMissed)
        }
        return Self.hit(from: nearest.worldTransform, trackingQuality: tracking.quality).flatMap(inTheScan)
    }

    /// Task 110: the corner at a point of the camera view while the room is lined up by two corners
    /// (`ARSessionManager.isLiningUpByCorners`), with tracking normal. `viewPoint` is in the view's own points; the
    /// newest frame is read once and turns it into a point of its image. Nothing else may use this.
    func cornerTap(viewPoint: CGPoint, viewportSize: CGSize, orientation: UIInterfaceOrientation) -> CornerTap? {
        guard sessionManager.isLiningUpByCorners, let frame = sessionManager.currentFrameWhileRunning,
              ARSessionStatus.condition(of: frame.camera.trackingState) == .normal,
              viewportSize.width > 0, viewportSize.height > 0 else { return nil }
        let normalizedView = CGPoint(x: viewPoint.x / viewportSize.width, y: viewPoint.y / viewportSize.height)
        let imagePoint = normalizedView.applying(frame.displayTransform(for: orientation, viewportSize: viewportSize).inverted())
        let any = frame.raycastQuery(from: imagePoint, allowing: .estimatedPlane, alignment: .any)
        guard let nearest = sessionManager.session.raycast(any).first else { return nil }
        let column = nearest.worldTransform.columns.3
        let position = SIMD3<Float>(column.x, column.y, column.z)
        guard position.x.isFinite, position.y.isFinite, position.z.isFinite else { return nil }
        let level = frame.raycastQuery(from: imagePoint, allowing: .estimatedPlane, alignment: .horizontal)
        let floor = sessionManager.session.raycast(level).first.map { $0.worldTransform.columns.3.y }
        // The floor is under the corner: a level found higher than the tapped point is a table top in front of it.
        let floorHeight = floor.flatMap { $0.isFinite && $0 <= position.y + 0.05 ? $0 : nil }
        return CornerTap(position: position, floorHeight: floorHeight)
    }

    func hasSurfaceInAim() -> Bool {
        guard let frame = sessionManager.currentFrameWhileRunning else { return true }
        let query = frame.raycastQuery(from: CGPoint(x: 0.5, y: 0.5), allowing: .estimatedPlane, alignment: .any)
        return !sessionManager.session.raycast(query).isEmpty
    }

    /// The same raycast as the Place button's, with the same rule for when it may run.
    func aimedPoint() -> SIMD3<Float>? {
        guard case .success(let hit) = raycastFromScreenCenter() else { return nil }
        return hit.position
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

/// Screens written before the checks measured with depth hand a `RaycastService` to
/// `ScanAlignmentGate` as its sampler. They keep compiling, and they get depth samples: no
/// raycast feeds a check any more (see `DepthSampler`).
extension RaycastService: ScanSampling {
    func depthSamples() -> DepthSampleBatch {
        DepthSampler(sessionManager: sessionManager).depthSamples()
    }
}
