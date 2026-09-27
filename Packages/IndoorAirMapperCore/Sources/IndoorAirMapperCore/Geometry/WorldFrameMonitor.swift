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
    /// ARKit needs a few frames to apply a new world origin. A second correction is not tried before that.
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

    /// The camera cannot really have moved farther than the allowance plus this speed times the
    /// time between two readings. 1.5 m/s is a fast walk.
    public static let cameraJumpAllowanceMeters: Float = 0.05
    public static let fastestPlausibleSpeedMetersPerSecond: Float = 1.5
    /// A hand can turn an iPad quickly, so the yaw limit is generous. It still catches a frame
    /// that is turned by tens of degrees from one reading to the next.
    public static let cameraYawAllowanceDegrees: Float = 5
    public static let fastestPlausibleTurnDegreesPerSecond: Float = 120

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
    /// The frame of the scan could not be put back. Positions would not line up with the room.
    case lost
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

    private static func rotation(of pose: simd_float4x4) -> simd_float3x3 {
        simd_float3x3(
            SIMD3(pose.columns.0.x, pose.columns.0.y, pose.columns.0.z),
            SIMD3(pose.columns.1.x, pose.columns.1.y, pose.columns.1.z),
            SIMD3(pose.columns.2.x, pose.columns.2.y, pose.columns.2.z)
        )
    }

    private static func isFinite(_ pose: simd_float4x4) -> Bool {
        [pose.columns.0, pose.columns.1, pose.columns.2, pose.columns.3].allSatisfy {
            $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite
        }
    }
}

/// Tells a camera that was carried from a camera whose coordinate frame changed under it.
public enum CameraJumpCheck {
    /// True when the camera pose changed more, in position or in heading, than a person could
    /// have moved the iPad in `seconds`. Input that is not a number counts as a jump.
    public static func isJump(before: simd_float4x4, after: simd_float4x4, seconds: TimeInterval) -> Bool {
        guard seconds.isFinite, seconds >= 0,
              let change = WorldFrameDeviation.between(expected: before, observed: after) else {
            return true
        }
        let elapsed = Float(seconds)
        let farthest = WorldFrameConstants.cameraJumpAllowanceMeters
            + WorldFrameConstants.fastestPlausibleSpeedMetersPerSecond * elapsed
        let widestTurn = WorldFrameConstants.cameraYawAllowanceDegrees
            + WorldFrameConstants.fastestPlausibleTurnDegreesPerSecond * elapsed
        return change.positionMeters > farthest || change.yawDegrees > widestTurn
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
    /// The marker was read from a frame with normal tracking. `cameraJumped` compares the camera
    /// pose with the one of the previous reading (`CameraJumpCheck`).
    case markerRead(deviation: WorldFrameDeviation, cameraJumped: Bool)
    /// A frame with normal tracking did not contain the marker.
    case markerMissing
    /// Nothing was read. Lets the time limit run out while tracking is poor.
    case timePassed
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

    public init() {}

    @discardableResult
    public mutating func handle(_ event: WorldFrameEvent, at time: TimeInterval) -> WorldFrameAction {
        switch event {
        case .roomBegan:
            self = WorldFrameStateMachine()
            state = .held
        case .roomEnded:
            self = WorldFrameStateMachine()
        case .configurationChanged(let hasMarker):
            guard state != .notEstablished else { break }
            if hasMarker {
                beginRestoring(at: time)
                owesSystematicCorrection = true
                corrections = []
                lastCorrection = nil
            } else {
                state = .lost
            }
        case .interrupted:
            guard state == .held || state == .restoring else { break }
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
        }
        return .none
    }

    private var canRead: Bool {
        !isInterrupted && (state == .held || state == .restoring)
    }

    private mutating func handleReading(_ deviation: WorldFrameDeviation, cameraJumped: Bool, at time: TimeInterval) -> WorldFrameAction {
        guard canRead else { return .none }
        loseFrameIfOutOfTime(at: time)
        guard state != .lost else { return .none }

        if cameraJumped, deviation.isWithinStableTolerance {
            // The marker says nothing moved, the camera says the frame changed. So the marker was
            // not carried along and cannot say where the frame of the scan is.
            state = .lost
            return .none
        }
        if owesSystematicCorrection, deviation.showsAnOffset {
            owesSystematicCorrection = false
            stableReadings = 0
            lastCorrection = time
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
                state = .held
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

    /// What the user is told about tracking, nil when there is nothing to tell.
    public var userMessage: String? {
        switch self {
        case .normal, .noFrame:
            return nil
        case .insufficientFeatures:
            // Placing is allowed in this state, so the text must not say that it is not.
            return "Tracking is limited. Positions placed now are recorded as limited quality."
        case .initializing, .relocalizing, .excessiveMotion, .limitedForUnknownReason, .notAvailable:
            return PlacementError.trackingTooPoor.errorDescription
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
        guard isSessionRunning, frameState == .held else { return false }
        switch tracking {
        case .normal, .insufficientFeatures:
            return true
        case .initializing, .relocalizing, .excessiveMotion, .limitedForUnknownReason, .notAvailable, .noFrame:
            return false
        }
    }
}
