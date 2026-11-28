import ARKit
import Foundation
import IndoorAirMapperCore
import simd
import UIKit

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
    /// The camera pose in the scan's numbers, nil while the frame is not verified or tracking is not usable.
    func verifiedCameraTransform(for roomID: UUID) -> simd_float4x4?
    var frameMessage: String? { get }
    var offersTryAgainForFrame: Bool { get }
    /// True while the position is being confirmed. Task 80: also between the checks of the
    /// sequence (`ARSessionManager.isConfirmingPosition`), so the screen shows the one line of
    /// status and no Try again meanwhile.
    var isVerifyingFrame: Bool { get }
    var hasGivenUpOnFrame: Bool { get }
    /// How the last position check ended, nil when none ran in this session.
    var lastPositionCheckOutcome: FrameVerificationOutcome? { get }
    /// Build 75: where the saved map of the room came from.
    func savedMapOrigin(projectID: UUID, roomID: UUID) async -> SavedMapOrigin
    /// Opening the screen and "Try Again". Returns the text to show, nil when placing is possible.
    func prepareForPlacing(projectID: UUID, roomID: UUID) async -> String?
    /// The alignment lock and usable tracking (`ARSessionManager.isPlacementAllowed`).
    func isPlacementAllowed(for roomID: UUID) -> Bool
    /// The session's frame generation (`ARSessionManager.frameGeneration`): the room, the scan,
    /// and how often the frame was confirmed. Every read of `isFrameVerified(for:)` keeps it current.
    var frameGeneration: FrameGenerationState { get }
    /// The camera image and its pose from ONE frame; the pose is nil while not verified. The pose is in the scan's
    /// numbers (the true floor shift taken out), like `verifiedCameraTransform(for:)`.
    func captureFrame(for roomID: UUID) -> AnnotateFrameCapture?

    // Task 53: coming back to a room with the map saved with its scan.
    /// Starts the session from the saved map. False when the room has no map that can be read.
    func startComingBack(projectID: UUID, roomID: UUID) async -> Bool
    /// How the search for the room stands, nil when the session was not started from the map.
    func roomFindingReading(for roomID: UUID) -> RoomFindingReading?
    /// The screen closed before ARKit found the room: the visit ends.
    func endVisitBeforeTheRoomWasFound(roomID: UUID)
    /// True when the session of `roomID` was started from its saved map on this visit.
    func cameBackFromTheSavedMap(for roomID: UUID) -> Bool

    // Build 78: the check that starts without a tap (`PositionCheckAuto`).
    /// The frame of `roomID` is unverified, no check runs, and placing hasn't ended for this visit.
    func waitsForPositionCheck(for roomID: UUID) -> Bool
    var isTrackingNormal: Bool { get }
    /// Attempts that failed since the frame became unverified.
    var failedPositionChecks: Int { get }
    /// For the offer to scan. A file that can't be read counts as nothing here: the scan flow itself
    /// refuses then.
    func co2Sessions(projectID: UUID, roomID: UUID) async -> [CO2Session]

    // Task 110: lining the room up by two corners when the saved map hasn't found it.
    /// Starts the camera afresh without the map (`ARSessionManager.beginLineUpByCorners`). False when it can't.
    func beginLineUpByCorners(roomID: UUID) -> Bool
    /// Find the Room after Line Up by Corners: the same visit starts from the saved map once more. False when it can't.
    func findTheRoomAgain(projectID: UUID, roomID: UUID) async -> Bool
    var isLiningUpByCorners: Bool { get }
    /// Depth samples of what the camera sees now, in the numbers of the session without the map.
    func lineUpSamples() -> DepthSampleBatch
    func cornerTap(viewPoint: CGPoint, viewportSize: CGSize, orientation: UIInterfaceOrientation) -> CornerTap?
    /// Moves the origin by `correction` and sets the marker on it; from there it is a come back whose room was found.
    func applyCornerLineUp(_ correction: FrameCorrection, roomID: UUID) -> Bool
    /// What the come back measured so far (the self test, the drive, the recorder).
    var comeBackMeasures: ComeBackMeasures { get }
    func noteCornerUse(_ use: ComeBackMeasures.CornerUse)
    /// Task 120 (audit S1): what the position check needs to see now, while one runs.
    var positionCheckRequest: WorldFrameTexts.Request? { get }
    /// Task 118: the number of the newest ask to look at the wall on the other side (a new one shows at once).
    var positionCheckAskNumber: Int { get }
    /// Task 120 (audit S7): the light estimate of the newest camera picture, nil without one.
    var lightLumens: Float? { get }
    /// Task 127 (A2): what the newest position check of the visit measured at its end, for the recorder.
    var lastPositionCheckMeasured: PositionCheckMeasured? { get }
    /// Task 127 (A2, 4b): ARKit's horizontal plane anchors now, in the scan's numbers, for the recorder only.
    func levelPlanes() -> [LevelPlane]
}

/// One look at the search for the room (task 53).
struct RoomFindingReading: Equatable {
    /// Task 120 (audit M3): seconds of searching with the app open and the camera running (`RoomFindingClock`).
    var secondsSinceStart: TimeInterval
    /// ARKit knows its place again and the marker of the map is back (`RoomFinding.isMatched`).
    var isFound: Bool
    /// Task 120: the session's own seconds since the search started, time away included, for the recorder.
    var sessionSeconds: TimeInterval? = nil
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
    /// The form harness drives its checks by hand.
    func waitsForPositionCheck(for roomID: UUID) -> Bool { false }
    var isTrackingNormal: Bool { false }
    var failedPositionChecks: Int { 0 }
    func co2Sessions(projectID: UUID, roomID: UUID) async -> [CO2Session] { [] }
    func beginLineUpByCorners(roomID: UUID) -> Bool { false }
    func findTheRoomAgain(projectID: UUID, roomID: UUID) async -> Bool { false }
    var isLiningUpByCorners: Bool { false }
    func lineUpSamples() -> DepthSampleBatch { DepthSampleBatch(status: .notAllowed, samples: []) }
    func cornerTap(viewPoint: CGPoint, viewportSize: CGSize, orientation: UIInterfaceOrientation) -> CornerTap? { nil }
    func applyCornerLineUp(_ correction: FrameCorrection, roomID: UUID) -> Bool { false }
    var comeBackMeasures: ComeBackMeasures { ComeBackMeasures() }
    func noteCornerUse(_ use: ComeBackMeasures.CornerUse) {}
    var positionCheckRequest: WorldFrameTexts.Request? { nil }
    var positionCheckAskNumber: Int { 0 }
    var lightLumens: Float? { nil }
    var lastPositionCheckMeasured: PositionCheckMeasured? { nil }
    func levelPlanes() -> [LevelPlane] { [] }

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

    let environment: AppEnvironment
    private var sessionManager: ARSessionManager { environment.arSessionManager }
    /// Task 120 (audit M3): the search's own clock, only time with the app open and the camera running.
    private var findingClock = RoomFindingClock()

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
        // Review of task 95, must-fix 3: the pose in the scan's numbers, as every position placed on the visit (the
        // photo's camera, and the rays the outline search casts through `Raycasting.raycast(origin:direction:)`).
        let pose = TrueFloorShift.inTheScan(pose: frame.camera.transform, shiftMeters: sessionManager.trueFloorShiftMeters)
        return AnnotateFrameCapture(
            pixelBuffer: frame.capturedImage, pose: isUsable ? pose : nil, intrinsics: frame.camera.intrinsics,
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
    var isVerifyingFrame: Bool { sessionManager.isConfirmingPosition }
    var hasGivenUpOnFrame: Bool { sessionManager.hasGivenUpOnFrame }
    var lastPositionCheckOutcome: FrameVerificationOutcome? { sessionManager.lastFrameVerificationOutcome }

    func savedMapOrigin(projectID: UUID, roomID: UUID) async -> SavedMapOrigin {
        SavedMapOrigin(onDisk: await WorldMapFiles.read(store: environment.projectStore, projectID: projectID, roomID: roomID))
    }

    func prepareForPlacing(projectID: UUID, roomID: UUID) async -> String? {
        await RoomSessionController(environment: environment).prepareForPlacing(projectID: projectID, roomID: roomID)
    }

    func startComingBack(projectID: UUID, roomID: UUID) async -> Bool {
        await RoomSessionController(environment: environment).beginComeBack(projectID: projectID, roomID: roomID)
    }

    /// Called on every look of the screen (four a second), so the clock sees every step.
    func roomFindingReading(for roomID: UUID) -> RoomFindingReading? {
        guard sessionManager.cameBackFromTheSavedMap(for: roomID), let seconds = sessionManager.comeBackSeconds else { return nil }
        let searched = findingClock.look(
            sessionSeconds: seconds, cameraRuns: sessionManager.currentFrameWhileRunning != nil,
            appIsActive: UIApplication.shared.applicationState == .active
        )
        return RoomFindingReading(secondsSinceStart: searched, isFound: !sessionManager.isFindingRoom(roomID), sessionSeconds: seconds)
    }

    var positionCheckRequest: WorldFrameTexts.Request? {
        sessionManager.isVerifyingFrame ? sessionManager.verificationRequest : nil
    }

    var positionCheckAskNumber: Int {
        sessionManager.verificationAskNumber
    }

    var lightLumens: Float? {
        sessionManager.currentFrameWhileRunning?.lightEstimate.map { Float($0.ambientIntensity) }
    }

    var lastPositionCheckMeasured: PositionCheckMeasured? { sessionManager.lastPositionCheckMeasured }

    /// Task 127 (A2, 4b): the horizontal plane anchors of the newest frame (the annotation configuration finds them),
    /// as rectangles in the scan's numbers (the true floor shift taken off, as every raycast). Only read here, for the
    /// recorder and (task 135) for the live tops, which draw a found top's green only on its plane; the frame is let
    /// go on return.
    func levelPlanes() -> [LevelPlane] {
        guard let frame = sessionManager.currentFrameWhileRunning else { return [] }
        let shift = Float(sessionManager.trueFloorShiftMeters)
        return frame.anchors.compactMap { anchor -> LevelPlane? in
            guard let plane = anchor as? ARPlaneAnchor, plane.alignment == .horizontal else { return nil }
            let matrix = plane.transform
            let center = matrix * SIMD4<Float>(plane.center, 1)
            let turn = plane.planeExtent.rotationOnYAxis
            let alongX = matrix * SIMD4<Float>(cos(turn), 0, -sin(turn), 0)
            guard center.x.isFinite, center.y.isFinite, center.z.isFinite else { return nil }
            return LevelPlane(center: SIMD3(center.x, center.y - shift, center.z), alongX: SIMD3(alongX.x, alongX.y, alongX.z),
                              width: plane.planeExtent.width, depth: plane.planeExtent.height, kind: String(describing: plane.classification),
                              anchorID: plane.identifier)
        }
    }

    func endVisitBeforeTheRoomWasFound(roomID: UUID) {
        guard sessionManager.isFindingRoom(roomID) else { return }
        RoomSessionController(environment: environment).handle(.annotationClosedBeforeTheRoomWasFound, roomID: roomID)
    }

    func cameBackFromTheSavedMap(for roomID: UUID) -> Bool {
        sessionManager.cameBackFromTheSavedMap(for: roomID)
    }

    func waitsForPositionCheck(for roomID: UUID) -> Bool {
        holdsRoom(roomID) && sessionManager.worldFrameState == .unverified
            && !sessionManager.isConfirmingPosition && !sessionManager.hasGivenUpOnFrame
    }

    var isTrackingNormal: Bool { sessionManager.trackingCondition == .normal }
    var failedPositionChecks: Int { sessionManager.failedPositionChecks }

    func co2Sessions(projectID: UUID, roomID: UUID) async -> [CO2Session] {
        guard let directory = await environment.projectStore.roomDirectoryURL(projectID: projectID, roomID: roomID) else { return [] }
        return (try? CO2SessionsFile.load(from: directory)) ?? []
    }
}
