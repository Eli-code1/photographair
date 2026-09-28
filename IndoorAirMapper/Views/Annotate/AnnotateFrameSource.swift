import ARKit
import Foundation
import IndoorAirMapperCore
import simd

/// What the annotation screen needs to know about the room's coordinate frame, and the one call
/// that opens placing. `SessionManagerFrameSource` answers from the session manager and the
/// room session controller. The form harness uses a fake.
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

/// Answers from the session manager and the room session controller (Task 10).
@MainActor
final class SessionManagerFrameSource: AnnotateFrameSource {
    static let checkingMessage = "Checking the iPad's position in the room. Look around slowly at the walls and the floor."

    private let environment: AppEnvironment
    private var sessionManager: ARSessionManager { environment.arSessionManager }
    private let counter = FrameVerificationCounter()

    var verifiedChanges: Int { counter.changes }

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func isPlacementAllowed(for roomID: UUID) -> Bool {
        holdsRoom(roomID) && sessionManager.isPlacementAllowed
    }

    func captureFrame(for roomID: UUID) -> AnnotateFrameCapture? {
        guard let frame = sessionManager.currentFrameWhileRunning else { return nil }
        return AnnotateFrameCapture(pixelBuffer: frame.capturedImage, pose: verifiedCameraTransform(for: roomID))
    }

    func holdsRoom(_ roomID: UUID) -> Bool {
        sessionManager.activeRoomID == roomID
    }

    func isFrameVerified(for roomID: UUID) -> Bool {
        counter.observe(sessionManager.isFrameVerified(for: roomID))
    }

    func verifiedCameraTransform(for roomID: UUID) -> simd_float4x4? {
        guard isFrameVerified(for: roomID) else { return nil }
        return sessionManager.verifiedCameraTransform(for: roomID)
    }

    var frameMessage: String? { sessionManager.frameMessage }
    var offersTryAgainForFrame: Bool { sessionManager.offersTryAgainForFrame }
    var isVerifyingFrame: Bool { sessionManager.isVerifyingFrame }
    var hasGivenUpOnFrame: Bool { sessionManager.hasGivenUpOnFrame }

    func prepareForPlacing(projectID: UUID, roomID: UUID) async -> String? {
        await RoomSessionController(environment: environment).prepareForPlacing(projectID: projectID, roomID: roomID)
    }
}
