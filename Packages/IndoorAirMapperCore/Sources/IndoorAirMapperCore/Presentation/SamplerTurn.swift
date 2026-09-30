import Foundation
import simd

/// Two fingers turned on the screen turn a sampler about the vertical (task 45). Yaw grows
/// counterclockwise seen from above, as "Turn left" does; UIKit counts a clockwise turn on the
/// screen as positive, and the cameras of the review all look down on the room, so the sign flips.
public enum SamplerTurnGesture {
    /// Fine enough to aim at a door, coarse enough that a turning hand lands on round numbers.
    public static let stepRadians: Float = 5 * .pi / 180

    /// The turn for a gesture that has turned `screenRotationRadians` so far, in whole steps.
    public static func turn(screenRotationRadians: Float) -> Float {
        guard screenRotationRadians.isFinite else { return 0 }
        return -(screenRotationRadians / stepRadians).rounded() * stepRadians
    }

    public static func yaw(start: Float, screenRotationRadians: Float) -> Float {
        start + turn(screenRotationRadians: screenRotationRadians)
    }
}

/// The dial next to the turn buttons: the sampler's facing as seen from above, drawn the way the
/// screen shows the room. A sampler that faces the camera points to the bottom of the dial.
public enum SamplerFacingDial {
    /// A finger nearer the middle than this has no direction worth reading.
    public static let deadZonePoints: Float = 6

    /// Unit vector on the dial in screen points (x right, y down).
    public static func dialDirection(yawRadians: Float, cameraAzimuthRadians: Float) -> SIMD2<Float> {
        let relative = yawRadians - cameraAzimuthRadians
        return SIMD2(sin(relative), cos(relative))
    }

    /// The facing for a finger at `dialVector` from the dial's middle (screen points), in steps of
    /// 5 degrees of yaw. Nil in the dead zone.
    public static func yaw(dialVector: SIMD2<Float>, cameraAzimuthRadians: Float) -> Float? {
        guard dialVector.x.isFinite, dialVector.y.isFinite, simd_length(dialVector) >= deadZonePoints else { return nil }
        let yaw = cameraAzimuthRadians + atan2(dialVector.x, dialVector.y)
        return (yaw / SamplerTurnGesture.stepRadians).rounded() * SamplerTurnGesture.stepRadians
    }

    /// What VoiceOver reads: where the front points on the screen, in eight directions.
    public static func accessibilityValue(yawRadians: Float, cameraAzimuthRadians: Float) -> String {
        let direction = dialDirection(yawRadians: yawRadians, cameraAzimuthRadians: cameraAzimuthRadians)
        // Clockwise from the top of the screen, in eighths.
        var angle = atan2(direction.x, -direction.y)
        if angle < 0 { angle += 2 * .pi }
        let names = ["top", "top right", "right", "bottom right", "bottom", "bottom left", "left", "top left"]
        let index = Int((angle / (.pi / 4)).rounded()) % names.count
        return "Front toward the \(names[index]) of the screen"
    }
}
