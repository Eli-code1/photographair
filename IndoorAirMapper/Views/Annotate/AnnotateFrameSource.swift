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
    /// How often the verified state changed so far. Every read of `isFrameVerified(for:)` updates it.
    var verifiedChanges: Int { get }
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
    func positionToken(for roomID: UUID) -> Int? {
        isFrameVerified(for: roomID) ? verifiedChanges : nil
    }

    /// The ONE check before a position or a camera pose taken at `token` is stored. Returns the
    /// text to show, nil when storing is allowed. After the frame generation follow-up is
    /// merged this becomes a call to `PendingPositionRule.decision(for:now:)`.
    func mayStore(positionTakenAt token: Int?, roomID: UUID) -> String? {
        let verified = isFrameVerified(for: roomID)
        return FrameStoreRule.refusal(takenAt: token, verifiedChanges: verifiedChanges, isVerifiedNow: verified, frameMessage: frameMessage)
    }
}

/// Counts changes of the verified state. The count only moves when someone reads the state, so
/// a flip shorter than the reading interval (250 ms on the annotation screen) can be missed;
/// the frame generation token that replaces this closes that gap.
@MainActor
final class FrameVerificationCounter {
    private(set) var changes = 0
    private var last: Bool?

    @discardableResult
    func observe(_ verified: Bool) -> Bool {
        if let last, last != verified { changes += 1 }
        last = verified
        return verified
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
/// - `isFrameVerified(for:)` keeps its `counter.observe(...)` wrapper around the real call.
@MainActor
final class SessionManagerFrameSource: AnnotateFrameSource {
    static let checkingMessage = "Checking the iPad's position in the room. Look around slowly at the walls and the floor."

    private let environment: AppEnvironment
    private var sessionManager: ARSessionManager { environment.arSessionManager }
    private let counter = FrameVerificationCounter()

    var verifiedChanges: Int { counter.changes }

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
        counter.observe(sessionManager.activeRoomID == roomID && sessionManager.worldFrameState == .held && sessionManager.currentFrameWhileRunning != nil)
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
