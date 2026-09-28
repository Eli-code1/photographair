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

/// AFTER TASK 10 IS MERGED, replace each body below with the real call (one line each):
/// - `isFrameVerified(for:)`: `sessionManager.isFrameVerified(for: roomID)`
/// - `verifiedCameraTransform(for:)`: `sessionManager.verifiedCameraTransform(for: roomID)`
/// - `frameMessage`: `sessionManager.frameMessage`
/// - `offersTryAgainForFrame`: `sessionManager.offersTryAgainForFrame`
/// - `isVerifyingFrame`: `sessionManager.isVerifyingFrame`
/// - `hasGivenUpOnFrame`: `sessionManager.hasGivenUpOnFrame`
/// - `prepareForPlacing`: `await RoomSessionController(environment: environment).prepareForPlacing(projectID: projectID, roomID: roomID)`
/// - `frameGeneration`: `sessionManager.frameGeneration` (then drop `localGeneration`, and
///   `isFrameVerified(for:)` no longer needs to call `observe`).
@MainActor
final class SessionManagerFrameSource: AnnotateFrameSource {
    static let checkingMessage = "Checking the iPad's position in the room. Look around slowly at the walls and the floor."

    private let environment: AppEnvironment
    private var sessionManager: ARSessionManager { environment.arSessionManager }
    /// Stand-in until the session manager's own generation is forwarded: kept current on every
    /// read, so a flip shorter than the 250 ms reading interval can be missed. The session
    /// manager's generation (Task 10) is updated by the session itself and misses nothing.
    private var localGeneration = FrameGenerationState()

    var frameGeneration: FrameGenerationState { localGeneration }

    func isPlacementAllowed(for roomID: UUID) -> Bool {
        holdsRoom(roomID) && sessionManager.isPlacementAllowed
    }

    func captureFrame(for roomID: UUID) -> AnnotateFrameCapture? {
        guard let frame = sessionManager.currentFrameWhileRunning else { return nil }
        let verified = isFrameVerified(for: roomID)
        return AnnotateFrameCapture(pixelBuffer: frame.capturedImage, pose: verified ? Self.usablePose(of: frame) : nil)
    }

    private static func usablePose(of frame: ARFrame) -> simd_float4x4? {
        // Usable tracking as in rule 6: normal, or limited only for lack of visual features.
        switch ARSessionStatus.condition(of: frame.camera.trackingState) {
        case .normal, .insufficientFeatures: return frame.camera.transform
        case .initializing, .relocalizing, .excessiveMotion, .limitedForUnknownReason, .notAvailable, .noFrame: return nil
        }
    }

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func holdsRoom(_ roomID: UUID) -> Bool {
        sessionManager.activeRoomID == roomID
    }

    func isFrameVerified(for roomID: UUID) -> Bool {
        let verified = sessionManager.activeRoomID == roomID && sessionManager.worldFrameState == .held && sessionManager.currentFrameWhileRunning != nil
        localGeneration.observe(roomID: sessionManager.activeRoomID, scanGeneration: 0, isFrameVerified: verified)
        return verified
    }

    func verifiedCameraTransform(for roomID: UUID) -> simd_float4x4? {
        guard isFrameVerified(for: roomID), let frame = sessionManager.currentFrameWhileRunning else { return nil }
        return Self.usablePose(of: frame)
    }

    var frameMessage: String? {
        switch sessionManager.worldFrameState {
        case .restoring: return Self.checkingMessage
        case .lost: return ARSessionManager.worldFrameLostMessage
        case .held, .notEstablished: return nil
        }
    }

    var offersTryAgainForFrame: Bool { sessionManager.worldFrameState == .lost }
    var isVerifyingFrame: Bool { sessionManager.worldFrameState == .restoring }
    var hasGivenUpOnFrame: Bool { false }

    func prepareForPlacing(projectID: UUID, roomID: UUID) async -> String? {
        guard sessionManager.activeRoomID == roomID else { return nil }
        if sessionManager.trackingCondition == .noFrame || sessionManager.worldFrameState == .lost {
            sessionManager.runAnnotationConfiguration()
        }
        guard await sessionManager.waitForWorldFrame() else { return frameMessage }
        let gate = ScanAlignmentGate(store: environment.projectStore, sessionManager: sessionManager, sampler: RaycastService(sessionManager: sessionManager))
        return await gate.prepareForPlacement(projectID: projectID, roomID: roomID)
    }
}
