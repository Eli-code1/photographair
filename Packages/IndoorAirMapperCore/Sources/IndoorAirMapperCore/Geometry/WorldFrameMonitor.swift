import Foundation
import simd

// The pure part of keeping the coordinate frame of a room scan: no ARKit types, so it is unit tested.
// The app feeds it what it reads from ARFrames (`ARSessionManager`).
//
// How the frame is watched: when a scan ends, the app places a marker anchor exactly on the world
// origin. ARKit keeps anchors in their real place. So whenever the world origin moves, the marker
// no longer reads identity, and its transform is the pose of the old origin in the new frame.

/// Limits of the world frame monitor (spec §145).
public enum WorldFrameConstants {
    // Three different things move the marker, and each is treated in its own way.
    //
    // 1. When the session is run with another configuration, the world origin moves. Measured on
    //    the device: the marker is then found away from the origin by the distance the camera
    //    had from the origin (2 to 14 mm on an iPad standing still, meters when the iPad was
    //    carried). That move is systematic. So the first reading after a configuration change
    //    is always corrected in full, whatever its size. This one correction is expected and
    //    does not count toward the oscillation guard.
    //
    // 2. After that correction, and after the app came back to the foreground, the frame counts
    //    as restored when the marker stays within the stable tolerance. Measured on the device
    //    across the configuration change with the iPad standing still: the marker moves by
    //    0.3 to 3.6 mm (median about 1.6 mm, 16 runs). The tolerance is just above the largest
    //    value, so this jitter does not restart the count, and anything larger is corrected.
    //    The yaw jitter has not been measured yet. The device self test prints it.
    public static let stablePositionToleranceMeters: Float = 0.004
    public static let stableYawToleranceDegrees: Float = 0.15

    //    Measured later on the device, 16 scans, iPad standing still: the offset right after the
    //    change was 1.3 to 9.4 mm and 0.0000 degrees (a pure shift, equal to the distance of the
    //    camera from the origin). After the correction the marker read 0.00 mm and 0.0000
    //    degrees in every reading, while restoring and while held. So the marker has no jitter
    //    that can be seen at this resolution, and the tolerance has ample margin.
    //
    //    In 1 of the 16 scans the first frame after the change still showed the marker on the
    //    origin, and the move appeared one frame later. A reading without any offset therefore
    //    does not use up the expected correction.
    /// Below this the marker shows no offset at all.
    public static let smallestOffsetPositionMeters: Float = 0.0001
    public static let smallestOffsetYawDegrees: Float = 0.005

    // 3. While the frame is held, ARKit keeps refining where its anchors are. Following every
    //    such change would make all positions jitter. So while held, the frame is only restored
    //    again when the marker is off by more than the trigger.
    //
    //    What the trigger costs: a point at distance r from the scan origin can be off by up to
    //        heldTriggerPositionMeters + r * tan(heldTriggerYawDegrees)
    //    before anything is corrected: 3 cm at the origin, about 6 cm at 4 m, about 10 cm at 8 m.
    //    The yaw part grows with the distance, which is why the yaw trigger is tight. Right
    //    after a correction the frame is much better than that (within the stable tolerance).
    //    `worstCasePositionErrorMeters` computes the bound, and `ScanAccuracyNotes` tells the
    //    readers of an export.
    public static let heldTriggerPositionMeters: Float = 0.03
    public static let heldTriggerYawDegrees: Float = 0.5

    /// Readings in a row that must show the marker within the stable tolerance before the
    /// frame counts as restored.
    public static let requiredStableReadings = 15
    /// The camera pose shows a new world origin in the next frame (measured, `cameraJumpQuietSecondsAfterOriginMove`);
    /// this is a margin on that, so a second correction is never tried on a frame from before the first. The keeper
    /// also skips frames up to `AppOriginMove.settleSeconds` after any move of the app's.
    public static let secondsBetweenCorrections: TimeInterval = 0.25
    /// If the origin has to be corrected more often than this within the window, something keeps
    /// moving it. The frame then counts as lost instead of being chased forever. The one expected
    /// correction after a configuration change is not counted, and running the configuration
    /// again starts a new count, so a new attempt is not lost by the corrections of the last one.
    public static let maximumCorrectionsInWindow = 5
    public static let correctionWindowSeconds: TimeInterval = 10
    /// Normally the frame is back within half a second. When tracking stays poor the marker cannot
    /// be read, and after this long the frame counts as lost.
    public static let restoreTimeLimitSeconds: TimeInterval = 10

    // 4. The marker is an anchor, and an anchor is only a set of numbers in ARKit's own map. It
    //    can show that the ORIGIN moved inside that map. It cannot show that the MAP moved
    //    against the real room, because it moves with the map. Seen in the field: after the
    //    session was paused and run again, tracking was "normal", the marker read "on the
    //    origin", and a position was stored 1.247 m from where it really was.
    //    The same happens, more slowly, whenever ARKit tracks without the camera image for a
    //    while: the pose drifts, and every anchor drifts with it.
    //    So after a pause, after the app was in the background, after relocalizing, after
    //    tracking was not available, and after tracking was limited for longer than the limit
    //    below, the frame is unverified until live samples of the real walls and the real
    //    floor agree with the saved room model.
    /// Limited tracking for up to this long keeps the frame. A short moment of few features or
    /// fast motion happens all the time and moves the pose by millimeters. The value is a
    /// judgment, not a measurement.
    public static let trackingLossLimitSeconds: TimeInterval = 2
    /// After this many failed attempts to confirm the position, placing in AR ends for the room.
    public static let maximumVerificationAttempts = 3

    // 5. A coordinate frame that changes under the camera shows as a break in the camera
    //    pose between two frames that follow each other (`CameraJumpDetector`). The limits
    //    are what the fastest hand can do in the time between the two frames, so movement is
    //    never taken for a break. They are judgments, not measurements: change them here.
    //    At 60 frames a second they allow 0.13 m and 17 degrees from one frame to the next.
    /// A break smaller than this is not counted, whatever the time between the frames.
    public static let cameraJumpAllowanceMeters: Float = 0.05
    /// An iPad swung at arm's length passes 2 m/s. No hand reaches 5 m/s.
    public static let fastestPlausibleSpeedMetersPerSecond: Float = 5
    public static let cameraTurnAllowanceDegrees: Float = 5
    /// A quick turn of the wrist passes 180 degrees per second. Two turns a second is out of reach.
    public static let fastestPlausibleTurnDegreesPerSecond: Float = 720
    /// Frames farther apart than this are not compared: too much can happen in between.
    public static let cameraJumpLongestIntervalSeconds: TimeInterval = 0.1
    /// After the app changed the frame itself, breaks are not counted for some time, and not
    /// before some frames arrived. A real break inside that window goes unseen by the jump
    /// detector. That is why the detector is the second line only, behind the position check.
    /// After a run of the session. Recorded: the first frame after a run came 0.42 s after
    /// it, already in the moved frame. A session that needs longer delivers nothing
    /// meanwhile, which is what the count of frames is for.
    public static let cameraJumpQuietSecondsAfterRun: TimeInterval = 1.0
    public static let cameraJumpQuietFramesAfterRun = 5
    /// After the origin was put back. Recorded: the pose showed it in the next frame.
    public static let cameraJumpQuietSecondsAfterOriginMove: TimeInterval = 0.3
    public static let cameraJumpQuietFramesAfterOriginMove = 3

    /// Largest error of a position at `distance` meters from the scan origin that the monitor
    /// leaves uncorrected while the frame is held.
    public static func worstCasePositionErrorMeters(atDistanceFromOrigin distance: Float) -> Float {
        let reach = distance.isFinite ? max(distance, 0) : 0
        return heldTriggerPositionMeters + reach * tan(heldTriggerYawDegrees * .pi / 180)
    }
}

/// Whether positions from the session can be trusted to be in the coordinate frame of the room scan.
public enum WorldFrameState: String, Sendable, CaseIterable {
    /// No room scan owns the session. Nothing may be placed.
    case notEstablished
    /// The session is in the coordinate frame of the scan.
    case held
    /// The frame is being verified or put back. Nothing may be placed meanwhile.
    case restoring
    /// Something happened that can move ARKit's map against the real room. The marker cannot
    /// see that. Nothing may be placed, and no marker may be drawn, until live samples of the
    /// room agree with the saved room model.
    case unverified
    /// The frame of the scan could not be put back. Positions would not line up with the room.
    case lost

    /// Second review of task 108, m-new-5: the passed position check no longer stands once the position isn't
    /// confirmed any more, so the recorder's "origin put back N s after the pass" doesn't name an old pass. The marker
    /// putting the origin back (`restoring`) is what that line reports, so it keeps the pass.
    public var forgetsThePassedCheck: Bool {
        switch self {
        case .notEstablished, .unverified, .lost: return true
        case .held, .restoring: return false
        }
    }
}

/// How far an observed pose is from the expected one.
public struct WorldFrameDeviation: Equatable, Sendable {
    public var positionMeters: Float
    /// Turn about the vertical axis, always positive.
    public var yawDegrees: Float

    public init(positionMeters: Float, yawDegrees: Float) {
        self.positionMeters = positionMeters
        self.yawDegrees = yawDegrees
    }

    /// True when the marker is on the origin, give or take its own jitter.
    public var isWithinStableTolerance: Bool {
        positionMeters <= WorldFrameConstants.stablePositionToleranceMeters
            && yawDegrees <= WorldFrameConstants.stableYawToleranceDegrees
    }

    /// True when the marker shows any offset that can be told from none.
    public var showsAnOffset: Bool {
        positionMeters > WorldFrameConstants.smallestOffsetPositionMeters
            || yawDegrees > WorldFrameConstants.smallestOffsetYawDegrees
    }

    /// True when the marker is so far off that a held frame must be restored.
    public var isAboveHeldTrigger: Bool {
        positionMeters > WorldFrameConstants.heldTriggerPositionMeters
            || yawDegrees > WorldFrameConstants.heldTriggerYawDegrees
    }

    /// Nil when a pose contains a value that is not a number.
    public static func between(expected: simd_float4x4, observed: simd_float4x4) -> WorldFrameDeviation? {
        guard isFinite(expected), isFinite(observed) else { return nil }
        let position = simd_distance(translation(of: expected), translation(of: observed))
        let yaw = yawDegrees(from: expected, to: observed)
        guard position.isFinite, yaw.isFinite else { return nil }
        return WorldFrameDeviation(positionMeters: position, yawDegrees: yaw)
    }

    static func translation(of pose: simd_float4x4) -> SIMD3<Float> {
        SIMD3(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z)
    }

    /// The part of the rotation between the two poses that turns about the vertical (world Y) axis.
    /// Tilting up or down is left out on purpose: a coordinate frame that was set up again keeps
    /// gravity, so only the heading can differ.
    static func yawDegrees(from expected: simd_float4x4, to observed: simd_float4x4) -> Float {
        let relative = rotation(of: observed) * rotation(of: expected).transpose
        let quaternion = simd_quatf(relative)
        let angle = 2 * atan2(quaternion.imag.y, quaternion.real) * 180 / .pi
        let wrapped = abs(angle.truncatingRemainder(dividingBy: 360))
        return wrapped > 180 ? 360 - wrapped : wrapped
    }

    static func rotation(of pose: simd_float4x4) -> simd_float3x3 {
        simd_float3x3(
            SIMD3(pose.columns.0.x, pose.columns.0.y, pose.columns.0.z),
            SIMD3(pose.columns.1.x, pose.columns.1.y, pose.columns.1.z),
            SIMD3(pose.columns.2.x, pose.columns.2.y, pose.columns.2.z)
        )
    }

    static func isFinite(_ pose: simd_float4x4) -> Bool {
        [pose.columns.0, pose.columns.1, pose.columns.2, pose.columns.3].allSatisfy {
            $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite
        }
    }
}

/// The limits for a break in the camera pose, and the measure of the break.
public enum CameraJumpCheck {
    /// How far and how much the camera can have been moved and turned in `seconds`.
    public static func limits(seconds: TimeInterval) -> (meters: Float, degrees: Float) {
        let elapsed = Float(max(seconds, 0))
        return (
            WorldFrameConstants.cameraJumpAllowanceMeters + WorldFrameConstants.fastestPlausibleSpeedMetersPerSecond * elapsed,
            WorldFrameConstants.cameraTurnAllowanceDegrees + WorldFrameConstants.fastestPlausibleTurnDegreesPerSecond * elapsed
        )
    }

    /// Distance and the whole rotation between two poses. The rotation is not only the turn
    /// about the vertical axis: for a camera that points at the floor, a twist of the wrist
    /// is such a turn, and it is movement like any other.
    /// Nil when a pose contains a value that is not a number.
    public static func change(before: simd_float4x4, after: simd_float4x4) -> (meters: Float, degrees: Float)? {
        guard WorldFrameDeviation.isFinite(before), WorldFrameDeviation.isFinite(after) else { return nil }
        let meters = simd_distance(WorldFrameDeviation.translation(of: before), WorldFrameDeviation.translation(of: after))
        let relative = simd_quatf(WorldFrameDeviation.rotation(of: after) * WorldFrameDeviation.rotation(of: before).transpose)
        let halfAngle: Float = atan2(simd_length(relative.imag), abs(relative.real))
        let degrees: Float = 2 * halfAngle * 180 / Float.pi
        guard meters.isFinite, degrees.isFinite else { return nil }
        return (meters, degrees)
    }

    /// The jump between two poses `seconds` apart, nil when a person can have done it.
    /// Input that is not a number counts as a jump.
    public static func jump(before: simd_float4x4, after: simd_float4x4, seconds: TimeInterval) -> CameraJump? {
        guard seconds.isFinite, seconds >= 0, let change = change(before: before, after: after) else {
            return CameraJump(movedMeters: .infinity, turnedDegrees: .infinity, seconds: seconds.isFinite ? seconds : 0, exceeded: .position)
        }
        let limits = limits(seconds: seconds)
        if change.meters > limits.meters {
            return CameraJump(movedMeters: change.meters, turnedDegrees: change.degrees, seconds: seconds, exceeded: .position)
        }
        if change.degrees > limits.degrees {
            return CameraJump(movedMeters: change.meters, turnedDegrees: change.degrees, seconds: seconds, exceeded: .rotation)
        }
        return nil
    }

    public static func isJump(before: simd_float4x4, after: simd_float4x4, seconds: TimeInterval) -> Bool {
        jump(before: before, after: after, seconds: seconds) != nil
    }
}

public enum WorldFrameEvent: Equatable, Sendable {
    /// A room scan starts. The session is in the frame of that scan by definition.
    case roomBegan
    case roomEnded
    /// The session was run with a configuration. Without a marker the frame cannot be verified.
    case configurationChanged(hasMarker: Bool)
    /// The app left the foreground or the session was interrupted (screen lock, app switch, Control Center).
    case interrupted
    case resumed
    /// The marker was read from a frame with normal tracking. `cameraJumped` says whether the
    /// camera pose broke between two frames since the reading before (`CameraJumpDetector`).
    case markerRead(deviation: WorldFrameDeviation, cameraJumped: Bool)
    /// A frame with normal tracking did not contain the marker.
    case markerMissing
    /// Nothing was read. Lets the time limit run out while tracking is poor.
    case timePassed
    /// What the newest frame says about tracking. Sent on every poll.
    case trackingObserved(TrackingCondition)
    /// Live samples of the walls and the floor were compared with the saved room model.
    /// `disturbance` is the value of `disturbances` that the samples were measured under. A
    /// result for a frame that has changed since is not taken. Nil skips that comparison.
    case physicalVerification(passed: Bool, disturbance: Int? = nil)
    /// The scan of the room was called aligned by a rule that is no longer trusted. Before
    /// anything is placed, the position has to be confirmed against the real room.
    case positionCheckRequired
    /// The app moved the frame onto the room model, by what the live samples showed
    /// (`FrameCorrectionEstimator`). That is a proposal: the frame stays unverified until a
    /// check with fresh samples passes.
    case framePutBack
    /// Task 53: the session was started from the map saved with the scan, ARKit found the
    /// room, and the marker on the origin of the scan came back with the map. The origin is
    /// put onto the marker as after a run of the configuration. The marker moves with the
    /// map, so the frame is unverified afterwards until the real room confirms it.
    case cameBackFromTheSavedMap
}

public enum WorldFrameAction: Equatable, Sendable {
    case none
    /// Set the world origin to the marker's transform.
    case correctOrigin
}

public struct WorldFrameStateMachine: Sendable {
    public private(set) var state: WorldFrameState = .notEstablished
    private var stableReadings = 0
    /// Nil while the app is interrupted: time in the background does not count against the limit.
    private var restoringSince: TimeInterval?
    /// Times of the counted corrections inside the current window, oldest first.
    private var corrections: [TimeInterval] = []
    /// Time of the last correction of any kind, for the pause between two corrections.
    private var lastCorrection: TimeInterval?
    /// True from a configuration change until the first reading after it.
    private var owesSystematicCorrection = false
    private var isInterrupted = false
    /// True from the start of a room scan until the configuration is changed at its end. While
    /// RoomPlan captures, the frame is the one of the capture, whatever tracking does. The
    /// alignment check at the end of the scan is what verifies it.
    private var isCapturing = false
    /// True once something happened that the marker cannot vouch for.
    private var needsPhysicalVerification = false
    private var trackingNotNormalSince: TimeInterval?
    /// Goes up with everything that can change the frame under samples that are being taken:
    /// an interruption, a run of the configuration, a loss of the iPad's place, a jump of
    /// the camera, the origin being put back. Samples taken under one value say nothing
    /// about the frame under another.
    public private(set) var disturbances = 0
    /// True while limited tracking that lasted has been counted as one disturbance.
    private var limitedTrackingWasCounted = false
    /// Attempts to confirm the position that failed since the frame became unverified.
    public private(set) var failedVerifications = 0
    /// True when placing in AR has ended for this room for good.
    public private(set) var hasGivenUp = false

    public init() {}

    @discardableResult
    public mutating func handle(_ event: WorldFrameEvent, at time: TimeInterval) -> WorldFrameAction {
        switch event {
        case .roomBegan:
            self = WorldFrameStateMachine()
            state = .held
            isCapturing = true
        case .roomEnded:
            self = WorldFrameStateMachine()
        case .cameBackFromTheSavedMap:
            self = WorldFrameStateMachine()
            disturbances = 1
            needsPhysicalVerification = true
            beginRestoring(at: time)
            owesSystematicCorrection = true
        case .configurationChanged(let hasMarker):
            guard state != .notEstablished, !hasGivenUp else { break }
            disturbances += 1
            if state == .lost {
                // A marker that was missing or jumping cannot vouch for what comes back.
                needsPhysicalVerification = true
            }
            isCapturing = false
            trackingNotNormalSince = nil
            if hasMarker {
                beginRestoring(at: time)
                owesSystematicCorrection = true
                corrections = []
                lastCorrection = nil
            } else {
                state = .lost
            }
        case .interrupted:
            guard state == .held || state == .restoring || state == .unverified else { break }
            // Whatever comes back after this, the marker cannot vouch for it.
            needsPhysicalVerification = true
            disturbances += 1
            beginRestoring(at: time)
            isInterrupted = true
            restoringSince = nil
        case .resumed:
            guard isInterrupted else { break }
            isInterrupted = false
            if state == .restoring {
                restoringSince = time
            }
        case .timePassed:
            loseFrameIfOutOfTime(at: time)
        case .markerMissing:
            guard canRead else { break }
            if state == .held {
                beginRestoring(at: time)
            }
            stableReadings = 0
            loseFrameIfOutOfTime(at: time)
        case .markerRead(let deviation, let cameraJumped):
            return handleReading(deviation, cameraJumped: cameraJumped, at: time)
        case .trackingObserved(let condition):
            handleTracking(condition, at: time)
        case .positionCheckRequired:
            guard state == .held || state == .restoring else { break }
            markUnverified()
        case .framePutBack:
            guard state == .unverified, !isInterrupted else { break }
            disturbances += 1
        case .physicalVerification(let passed, let disturbance):
            if let disturbance, disturbance != disturbances {
                // The frame changed after the samples were taken.
                break
            }
            handleVerification(passed: passed)
        }
        return .none
    }

    private var canRead: Bool {
        !isInterrupted && (state == .held || state == .restoring || state == .unverified)
    }

    private mutating func handleTracking(_ condition: TrackingCondition, at time: TimeInterval) {
        guard !isCapturing, canRead else { return }
        switch condition {
        case .normal:
            trackingNotNormalSince = nil
            limitedTrackingWasCounted = false
        case .relocalizing, .notAvailable:
            // ARKit lost its place. Where it finds itself again is not known.
            markUnverified()
        case .initializing, .excessiveMotion, .insufficientFeatures, .limitedForUnknownReason, .noFrame:
            guard let since = trackingNotNormalSince else {
                trackingNotNormalSince = time
                return
            }
            if time - since > WorldFrameConstants.trackingLossLimitSeconds {
                // Counted once for as long as it lasts. A plain wall shows little detail for
                // as long as it is in view, and the user is asked to look at the walls.
                let countsAsDisturbance = !limitedTrackingWasCounted
                limitedTrackingWasCounted = true
                markUnverified(countsAsDisturbance: countsAsDisturbance)
            }
        }
    }

    private mutating func markUnverified(countsAsDisturbance: Bool = true) {
        if countsAsDisturbance {
            disturbances += 1
        }
        needsPhysicalVerification = true
        if state == .held {
            state = .unverified
        }
    }

    private mutating func handleVerification(passed: Bool) {
        guard state == .unverified, !isInterrupted else { return }
        if passed {
            state = .held
            needsPhysicalVerification = false
            failedVerifications = 0
            trackingNotNormalSince = nil
            return
        }
        failedVerifications += 1
        if failedVerifications >= WorldFrameConstants.maximumVerificationAttempts {
            state = .lost
            hasGivenUp = true
        }
    }

    private mutating func handleReading(_ deviation: WorldFrameDeviation, cameraJumped: Bool, at time: TimeInterval) -> WorldFrameAction {
        guard canRead else { return .none }
        loseFrameIfOutOfTime(at: time)
        guard state != .lost else { return .none }

        if cameraJumped {
            // The camera pose broke between two frames, and it was not the app that moved the
            // origin (the detector leaves those breaks out). So ARKit changed something at
            // once, and whatever the marker says now, it cannot vouch for the frame. The frame
            // is not given up for that: the check against the real room decides.
            markUnverified()
        }
        if state == .unverified {
            // The origin is still kept on the marker, so that the physical verification looks
            // at the best frame there is. The state does not change by that.
            return deviation.isAboveHeldTrigger ? correct(at: time) : .none
        }
        if owesSystematicCorrection, deviation.showsAnOffset {
            owesSystematicCorrection = false
            stableReadings = 0
            lastCorrection = time
            disturbances += 1
            return .correctOrigin
        }

        // While held only the trigger counts, while restoring the stable tolerance.
        let needsCorrection = state == .held ? deviation.isAboveHeldTrigger : !deviation.isWithinStableTolerance
        if needsCorrection {
            if state == .held {
                beginRestoring(at: time)
            }
            stableReadings = 0
            return correct(at: time)
        }

        if state == .restoring {
            stableReadings += 1
            if stableReadings >= WorldFrameConstants.requiredStableReadings {
                // After an interruption the marker says only that the origin is where the
                // marker is. Whether both are still where they were in the room is not known.
                state = needsPhysicalVerification ? .unverified : .held
                restoringSince = nil
            }
        }
        return .none
    }

    private mutating func correct(at time: TimeInterval) -> WorldFrameAction {
        if let lastCorrection, time - lastCorrection <= WorldFrameConstants.secondsBetweenCorrections {
            return .none
        }
        corrections.removeAll { time - $0 > WorldFrameConstants.correctionWindowSeconds }
        guard corrections.count < WorldFrameConstants.maximumCorrectionsInWindow else {
            state = .lost
            return .none
        }
        corrections.append(time)
        lastCorrection = time
        disturbances += 1
        return .correctOrigin
    }

    private mutating func beginRestoring(at time: TimeInterval) {
        state = .restoring
        isInterrupted = false
        owesSystematicCorrection = false
        stableReadings = 0
        restoringSince = time
    }

    private mutating func loseFrameIfOutOfTime(at time: TimeInterval) {
        guard state == .restoring, let restoringSince else { return }
        if time - restoringSince > WorldFrameConstants.restoreTimeLimitSeconds {
            state = .lost
        }
    }
}

/// What the camera says about tracking, without ARKit types.
public enum TrackingCondition: String, Sendable, CaseIterable {
    case normal
    case initializing
    case relocalizing
    case excessiveMotion
    case insufficientFeatures
    case limitedForUnknownReason
    case notAvailable
    /// The session has not delivered a frame.
    case noFrame

    /// The value recorded in the provenance of an annotation.
    public var quality: TrackingQuality {
        switch self {
        case .normal:
            return .normal
        case .initializing, .relocalizing, .excessiveMotion, .insufficientFeatures, .limitedForUnknownReason:
            return .limited
        case .notAvailable:
            return .notAvailable
        case .noFrame:
            return .unknown
        }
    }

    /// Anchors are only trusted while tracking is normal.
    public var allowsReadingAnchors: Bool {
        self == .normal
    }
}

public enum PlacementPolicy {
    /// Whether a position may be determined and stored right now.
    ///
    /// By tracking condition:
    /// - normal: allowed.
    /// - insufficientFeatures: allowed, and recorded as limited. Vents sit on plain ceilings and
    ///   walls, so the camera often sees few features exactly when a vent is marked. ARKit keeps
    ///   tracking with motion sensors and LiDAR depth in that state.
    /// - excessiveMotion: not allowed. The pose is unreliable while the iPad moves too fast, and
    ///   holding still for a moment fixes it.
    /// - initializing, relocalizing: not allowed. The camera pose is not in the frame of the map yet.
    /// - everything else: not allowed.
    public static func isAllowed(
        tracking: TrackingCondition,
        frameState: WorldFrameState,
        isSessionRunning: Bool,
        isBlocked: Bool
    ) -> Bool {
        !isBlocked && isSamplingAllowed(tracking: tracking, frameState: frameState, isSessionRunning: isSessionRunning)
    }

    /// Whether a position may be determined for something that is NOT stored as the position of
    /// an annotation: the samples of the alignment check, and the observations of the HVAC
    /// pipeline, which are only candidates. The same conditions as for placing (running session,
    /// held frame, usable tracking), except that a placement lock does not count. Placing is
    /// locked during a capture and until the alignment check has passed, and both of these
    /// must work exactly then.
    public static func isSamplingAllowed(tracking: TrackingCondition, frameState: WorldFrameState, isSessionRunning: Bool) -> Bool {
        guard frameState == .held else { return false }
        return isTrackingUsable(tracking, isSessionRunning: isSessionRunning)
    }

    /// Whether a position may be determined for the physical verification of the frame itself:
    /// the samples that are compared with the saved room model. They are needed exactly while
    /// the frame is unverified, and they are never stored.
    public static func isVerificationSamplingAllowed(tracking: TrackingCondition, frameState: WorldFrameState, isSessionRunning: Bool) -> Bool {
        guard frameState == .held || frameState == .unverified else { return false }
        return isTrackingUsable(tracking, isSessionRunning: isSessionRunning)
    }

    /// The one condition for drawing markers of annotations in AR and for storing a camera pose
    /// (for example with a photo): the session runs, it holds the frame of this room, and that
    /// frame is verified. While this is false, markers would be drawn at wrong places, and a
    /// stored pose would be in an unknown frame.
    public static func isFrameVerified(frameState: WorldFrameState, isSessionRunning: Bool, sessionHoldsThisRoom: Bool) -> Bool {
        isSessionRunning && sessionHoldsThisRoom && frameState == .held
    }

    private static func isTrackingUsable(_ tracking: TrackingCondition, isSessionRunning: Bool) -> Bool {
        guard isSessionRunning else { return false }
        switch tracking {
        case .normal, .insufficientFeatures:
            return true
        case .initializing, .relocalizing, .excessiveMotion, .limitedForUnknownReason, .notAvailable, .noFrame:
            return false
        }
    }
}

/// What the user is told about the coordinate frame.
public enum WorldFrameTexts {
    public static let unverifiedMessage = "Look around slowly at the walls and the floor so the iPad can confirm its place in the room."

    public static let givenUpMessage = "The iPad couldn't confirm its place on this visit. "
        + "Close this screen and open the camera again, or place in Review in 3D."

    /// Shown with the one button "Try Again".
    public static let lostMessage = "The iPad lost its place in the room. Tap Try Again, then look around slowly at the walls and the floor "
        + "(your scan and everything you placed are saved)."

    public static let tryAgainButtonTitle = "Try Again"

    // Task 80: one calm line of status over the camera while the app comes back to a room,
    // one at a time: finding the room, checking the walls, look around slowly when the check
    // asks for it, then nothing when placing is allowed. No numbers, none of the banned words.
    /// Until ARKit has found the room in its saved map (`RoomFindingTexts.lookAround` begins with it).
    public static let findingTheRoom = "Finding the room"
    /// While the pose settles and the position check runs.
    public static let checkingTheWalls = "Checking the walls"
    /// Only when the check asks for walls on another side of the room.
    public static let lookAroundSlowly = "Look around slowly"
    /// Only when the check asks for the floor.
    public static let pointAtTheFloor = "Point the iPad at the floor"
    /// Task 118 second review S2: once the camera looks at the wall asked for, to hold it there.
    public static let holdOnThisWall = "Hold the iPad on this wall for a moment"

    /// Task 118: once per visit, when the walls seen so far hold the room on one side only along a way it seems off.
    public static func lookAtTheWall(_ place: String) -> String {
        "Look at the wall \(place) for a moment so the iPad can line the room up"
    }

    /// The one text while the app confirms the position or puts the frame back.
    public static let verifyingMessage = checkingTheWalls

    /// What the app needs to see next.
    public enum Request: String, Equatable, Sendable {
        case forTheFloor
        /// Walls on another side of the room.
        case toLookAround
        /// Task 118: the one wall on the other side of an axis the estimate rests on one wall of, the way to look from
        /// the person (`ComeBackCorrection.askForTheOtherWall`).
        case toSeeTheWallBehind, toSeeTheWallOnTheLeft, toSeeTheWallOnTheRight, toSeeTheWallAcross
        /// Second review S2: the camera looks at the wall asked for: a steady line to hold it there.
        case toHoldOnThatWall

        /// The ask for the wall on the other side, in any of its ways.
        public var isTheAskForTheOtherWall: Bool {
            switch self {
            case .toSeeTheWallBehind, .toSeeTheWallOnTheLeft, .toSeeTheWallOnTheRight, .toSeeTheWallAcross, .toHoldOnThatWall: return true
            case .forTheFloor, .toLookAround: return false
            }
        }
    }

    /// The text while the app confirms the position, with what it needs to see next.
    public static func verifyingMessage(asking request: Request?) -> String {
        switch request {
        case .forTheFloor:
            return pointAtTheFloor
        case .toLookAround:
            return lookAroundSlowly
        case .toSeeTheWallBehind:
            return lookAtTheWall("behind you")
        case .toSeeTheWallOnTheLeft:
            return lookAtTheWall("on your left")
        case .toSeeTheWallOnTheRight:
            return lookAtTheWall("on your right")
        case .toHoldOnThatWall:
            return holdOnThisWall
        case .toSeeTheWallAcross:
            return lookAtTheWall("across the room")
        case nil:
            return verifyingMessage
        }
    }

    /// Nil when there is nothing to tell.
    public static func message(for state: WorldFrameState, hasGivenUp: Bool) -> String? {
        switch state {
        case .held, .restoring, .notEstablished:
            return nil
        case .unverified:
            return unverifiedMessage
        case .lost:
            return hasGivenUp ? givenUpMessage : lostMessage
        }
    }

    public static func offersTryAgain(for state: WorldFrameState, hasGivenUp: Bool) -> Bool {
        switch state {
        case .unverified:
            return true
        case .lost:
            return !hasGivenUp
        case .held, .restoring, .notEstablished:
            return false
        }
    }
}
