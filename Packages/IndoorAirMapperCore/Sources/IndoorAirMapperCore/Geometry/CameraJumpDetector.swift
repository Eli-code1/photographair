import Foundation
import simd

/// A break in the pose of the camera between two frames that follow each other.
public struct CameraJump: Equatable, Sendable {
    public enum Limit: String, Sendable {
        case position
        case rotation
    }

    /// Infinite when a pose was not a number.
    public var movedMeters: Float
    public var turnedDegrees: Float
    /// Time between the two frames.
    public var seconds: TimeInterval
    /// The limit that was passed. Position is named when both were.
    public var exceeded: Limit

    public init(movedMeters: Float, turnedDegrees: Float, seconds: TimeInterval, exceeded: Limit) {
        self.movedMeters = movedMeters
        self.turnedDegrees = turnedDegrees
        self.seconds = seconds
        self.exceeded = exceeded
    }
}

/// Tells a coordinate frame that changed under the camera from a camera that was moved.
///
/// A frame that changes does so from one frame to the next, about 1/60 s apart. In that time a
/// person moves the iPad by centimeters, whatever the person does. So every new frame is
/// compared with the one before it, and the limits are what the fastest hand can do in the
/// time between the two.
///
/// Before, poses half a second apart were compared, with limits for a fast walk (0.8 m and 65
/// degrees in that time). In the field that called ordinary movement a jump twice in a minute.
/// Half a second apart nothing can be told, so such poses are not compared at all.
public struct CameraJumpDetector: Sendable {
    private var previous: (time: TimeInterval, pose: simd_float4x4)?
    private var quietUntil: TimeInterval = -.infinity
    private var quietFramesLeft = 0

    public init() {}

    /// Forgets the frame before. Call when the camera was off.
    public mutating func reset() {
        previous = nil
    }

    /// What the app did to the frame.
    public enum OwnChange: Sendable {
        /// `session.run`. It moves the world origin to the camera (measured up to 2.30 m with
        /// a carried iPad), and the first frame afterwards can take half a second.
        case runningTheSession
        /// `setWorldOrigin`. The pose shows it in the next frame.
        case movingTheOrigin
    }

    /// The app changed the frame itself. The break that follows in the camera pose is the
    /// app's own doing and no jump. No pose from before the call is compared with a pose
    /// after it, and breaks are not counted for a short time and a few frames, because the
    /// change can show some frames after the call. A quiet that is already running is never
    /// cut short.
    public mutating func appChangedTheFrame(atFrameTime time: TimeInterval, by change: OwnChange) {
        previous = nil
        let seconds: TimeInterval
        let frames: Int
        switch change {
        case .runningTheSession:
            seconds = WorldFrameConstants.cameraJumpQuietSecondsAfterRun
            frames = WorldFrameConstants.cameraJumpQuietFramesAfterRun
        case .movingTheOrigin:
            seconds = WorldFrameConstants.cameraJumpQuietSecondsAfterOriginMove
            frames = WorldFrameConstants.cameraJumpQuietFramesAfterOriginMove
        }
        quietUntil = max(quietUntil, time + seconds)
        quietFramesLeft = max(quietFramesLeft, frames)
    }

    /// Call with every new frame. Returns the jump when the pose broke since the frame before.
    public mutating func observe(pose: simd_float4x4, frameTime: TimeInterval) -> CameraJump? {
        guard frameTime.isFinite else { return nil }
        guard let before = previous else {
            previous = (frameTime, pose)
            countQuietFrame()
            return nil
        }
        // The same frame again, or an older one.
        guard frameTime > before.time else { return nil }
        previous = (frameTime, pose)

        let isQuiet = quietFramesLeft > 0 || frameTime <= quietUntil
        countQuietFrame()
        let seconds = frameTime - before.time
        guard !isQuiet, seconds <= WorldFrameConstants.cameraJumpLongestIntervalSeconds else {
            return nil
        }
        return CameraJumpCheck.jump(before: before.pose, after: pose, seconds: seconds)
    }

    private mutating func countQuietFrame() {
        if quietFramesLeft > 0 {
            quietFramesLeft -= 1
        }
    }
}
