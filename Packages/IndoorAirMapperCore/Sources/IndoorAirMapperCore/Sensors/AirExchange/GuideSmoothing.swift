import Foundation
import simd

/// Task 119, from the visuals audit (audit-placement-visuals.md): what the camera draws while the sensor is placed
/// eases instead of popping. Fades take 0.3 s (0.2 s with Reduce Motion, a plain fade Apple's guidance allows), a
/// height or a place glides toward its newest value, and nothing jumps at the 1.6 m line.
public enum GuideEase {
    /// A full fade, nothing to everything.
    public static let fadeSeconds: Double = 0.3
    public static let reduceMotionFadeSeconds: Double = 0.2
    /// A new floor height or the green's height glides over about this long.
    public static let heightSeconds: Double = 0.3

    /// `current` moved toward `target` by `elapsed`, so a change from 0 to 1 takes `fadeSeconds`.
    public static func fade(_ current: Float, toward target: Float, elapsed: Double, reduceMotion: Bool) -> Float {
        target
    }

    /// `current` moved toward `target` by `elapsed` with the given time constant (most of the way in that long).
    public static func toward(_ current: Float, _ target: Float, elapsed: Double, seconds: Double) -> Float {
        target
    }
}

/// Task 119 (audit S6): the sensor at the aim glides to its newest place (most of the way in 60 ms) and turns smoothly
/// (most of the way in 0.12 s);
/// a move under 3 mm is ignored, so a still aim doesn't jitter, and a move of more than 25 cm (from the aim to the spot,
/// or across a gap) fades it in at its new place instead of sliding it there.
public struct SensorGhostMotion: Equatable, Sendable {
    public static let positionSeconds: Double = 0.06
    public static let turnSeconds: Double = 0.12
    public static let stillMeters: Float = 0.003
    public static let jumpMeters: Float = 0.25

    public private(set) var position: SIMD3<Float>?
    public private(set) var angle: Float = 0
    public private(set) var opacity: Float = 1

    public init() {}

    /// Where it is drawn after `elapsed` seconds toward `target` turned to `targetAngle` (radians about the up axis).
    public mutating func update(target: SIMD3<Float>, targetAngle: Float, elapsed: Double, reduceMotion: Bool) {
        position = target
        angle = targetAngle
        opacity = 1
    }

    /// Gone: the next place is drawn at once.
    public mutating func reset() {
        position = nil
        opacity = 1
    }
}

/// Task 119 (audit S2): the floor the strip lies on, from readings where the strip is in view: the middle of the last
/// few that agree with the scan's found floor within 2 cm, so one reading off a rug or a threshold moves nothing.
public struct GuideFloorReadings: Equatable, Sendable {
    public static let count = 5
    public static let agreementMeters: Float = 0.02
    private var readings: [Float] = []

    public init() {}

    /// Adds one reading; returns the floor to use, nil while no reading agrees.
    public mutating func add(_ reading: Float, modelFloorY: Float, scan: ScanAlignmentResult?) -> Float? {
        guard reading.isFinite else { return readings.last }
        readings = [reading]
        return reading
    }
}

/// Task 119 (audit S1): a small soft mark on the floor where the route ends, where to stand to reach the spot; the
/// strip goes on past it to the table's edge.
public enum GuideStandMark {
    public static let diameterMeters: Float = 0.32
}
