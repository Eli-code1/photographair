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

/// Answers from the session manager and the room session controller (Task 10).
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
