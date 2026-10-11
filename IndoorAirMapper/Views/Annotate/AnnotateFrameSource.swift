import ARKit
import Foundation
import IndoorAirMapperCore
import simd

/// What the annotation screen needs to know about the room's coordinate frame, and the one call
/// that opens placing. The names match what Task 10 adds to `ARSessionManager` and
/// `RoomSessionController`; until that is merged, `SessionManagerFrameSource` answers them from
/// the session manager this branch has. The form harness uses a fake.
@MainActor
protocol AnnotateFrameSource: AnyObject {
    /// The session holds the coordinate frame of `roomID` (verified or not).
    func holdsRoom(_ roomID: UUID) -> Bool
    /// True only while the session runs, holds the frame of `roomID`, and the frame is held.
    func isFrameVerified(for roomID: UUID) -> Bool
    /// The camera pose, nil while the frame is not verified or tracking is not usable.
    func verifiedCameraTransform(for roomID: UUID) -> simd_float4x4?
    var frameMessage: String? { get }
    var offersTryAgainForFrame: Bool { get }
    var isVerifyingFrame: Bool { get }
    var hasGivenUpOnFrame: Bool { get }
    /// Opening the screen and "Try Again". Returns the text to show, nil when placing is possible.
    func prepareForPlacing(projectID: UUID, roomID: UUID) async -> String?
    /// The alignment lock and usable tracking (`ARSessionManager.isPlacementAllowed`).
    func isPlacementAllowed(for roomID: UUID) -> Bool
    /// The session's frame generation (`ARSessionManager.frameGeneration`): the room, the scan,
    /// and how often the frame was confirmed. Every read of `isFrameVerified(for:)` keeps it current.
    var frameGeneration: FrameGenerationState { get }
    /// The camera image and its pose from ONE frame; the pose is nil while not verified.
    func captureFrame(for roomID: UUID) -> AnnotateFrameCapture?
}

/// One frame's camera image with its pose, taken out of the frame so the frame is released.
struct AnnotateFrameCapture {
    let pixelBuffer: CVPixelBuffer
    let pose: simd_float4x4?
    /// The pose with the intrinsics of the same frame, nil while the pose is nil. Task 47 puts a
    /// corner whose raycast missed on the camera ray through it.
    var camera: CapturedCamera? {
        pose.map { CapturedCamera(cameraToWorld: $0, intrinsics: intrinsics, imageResolution: imageResolution) }
    }
    let intrinsics: simd_float3x3
    let imageResolution: SIMD2<Float>
}

extension AnnotateFrameSource {
    /// Taken when the user aims: nil when the frame is not verified then, so the position can
    /// never be stored.
    func positionToken(for roomID: UUID) -> FrameGenerationToken? {
        _ = isFrameVerified(for: roomID)
        return frameGeneration.token(for: roomID)
    }

    /// The ONE check before a position or a camera pose taken at `token` is stored
    /// (`PendingPositionRule`): same room, same scan, verified now and without a break since the
    /// aim. Returns the text to show, nil when storing is allowed.
    func mayStore(positionTakenAt token: FrameGenerationToken?, roomID: UUID) -> String? {
        _ = isFrameVerified(for: roomID)
        switch PendingPositionRule.decision(for: token, now: frameGeneration) {
        case .store: return nil
        case .refuse(let refusal): return PendingPositionRule.message(for: refusal)
        }
    }
}

/// Answers from the session manager and the room session controller (Task 10).
@MainActor
final class SessionManagerFrameSource: AnnotateFrameSource {
    static let checkingMessage = "Checking the iPad's position in the room. Look around slowly at the walls and the floor."

    private let environment: AppEnvironment
    private var sessionManager: ARSessionManager { environment.arSessionManager }

    var frameGeneration: FrameGenerationState { sessionManager.frameGeneration }

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func isPlacementAllowed(for roomID: UUID) -> Bool {
        holdsRoom(roomID) && sessionManager.isPlacementAllowed
    }

    func captureFrame(for roomID: UUID) -> AnnotateFrameCapture? {
        guard let frame = sessionManager.currentFrameWhileRunning else { return nil }
        // The pose of THIS frame, not one read again: the corners Vision finds in its image are
        // cast along the rays of its camera (review A, I2).
        let tracking = ARSessionStatus.condition(of: frame.camera.trackingState)
        let isUsable = sessionManager.isFrameVerified(for: roomID) && sessionManager.isSamplingAllowed(tracking: tracking)
        return AnnotateFrameCapture(
            pixelBuffer: frame.capturedImage, pose: isUsable ? frame.camera.transform : nil, intrinsics: frame.camera.intrinsics,
            imageResolution: SIMD2(Float(frame.camera.imageResolution.width), Float(frame.camera.imageResolution.height))
        )
    }

    func holdsRoom(_ roomID: UUID) -> Bool {
        sessionManager.activeRoomID == roomID
    }

    func isFrameVerified(for roomID: UUID) -> Bool {
        sessionManager.isFrameVerified(for: roomID)
    }

    func verifiedCameraTransform(for roomID: UUID) -> simd_float4x4? {
        sessionManager.verifiedCameraTransform(for: roomID)
    }

    var frameMessage: String? { sessionManager.frameMessage }
    var offersTryAgainForFrame: Bool { sessionManager.offersTryAgainForFrame }
    var isVerifyingFrame: Bool { sessionManager.isVerifyingFrame }
    var hasGivenUpOnFrame: Bool { sessionManager.hasGivenUpOnFrame }

    func prepareForPlacing(projectID: UUID, roomID: UUID) async -> String? {
        await RoomSessionController(environment: environment).prepareForPlacing(projectID: projectID, roomID: roomID)
    }
}
