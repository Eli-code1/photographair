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
}

/// AFTER TASK 10 IS MERGED, replace each body below with the real call (one line each):
/// - `isFrameVerified(for:)`: `sessionManager.isFrameVerified(for: roomID)`
/// - `verifiedCameraTransform(for:)`: `sessionManager.verifiedCameraTransform(for: roomID)`
/// - `frameMessage`: `sessionManager.frameMessage`
/// - `offersTryAgainForFrame`: `sessionManager.offersTryAgainForFrame`
/// - `isVerifyingFrame`: `sessionManager.isVerifyingFrame`
/// - `hasGivenUpOnFrame`: `sessionManager.hasGivenUpOnFrame`
/// - `prepareForPlacing`: `await RoomSessionController(environment: environment).prepareForPlacing(projectID: projectID, roomID: roomID)`
@MainActor
final class SessionManagerFrameSource: AnnotateFrameSource {
    static let checkingMessage = "Checking the iPad's position in the room. Look around slowly at the walls and the floor."

    private let environment: AppEnvironment
    private var sessionManager: ARSessionManager { environment.arSessionManager }

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func holdsRoom(_ roomID: UUID) -> Bool {
        sessionManager.activeRoomID == roomID
    }

    func isFrameVerified(for roomID: UUID) -> Bool {
        sessionManager.activeRoomID == roomID && sessionManager.worldFrameState == .held && sessionManager.currentFrameWhileRunning != nil
    }

    func verifiedCameraTransform(for roomID: UUID) -> simd_float4x4? {
        guard isFrameVerified(for: roomID), let frame = sessionManager.currentFrameWhileRunning else { return nil }
        // Usable tracking as in rule 6: normal, or limited only for lack of visual features.
        switch ARSessionStatus.condition(of: frame.camera.trackingState) {
        case .normal, .insufficientFeatures: return frame.camera.transform
        case .initializing, .relocalizing, .excessiveMotion, .limitedForUnknownReason, .notAvailable, .noFrame: return nil
        }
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
