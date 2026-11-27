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
        guard current.isFinite, target.isFinite, elapsed.isFinite, elapsed > 0 else { return current.isFinite ? current : target }
        let step = Float(elapsed / (reduceMotion ? reduceMotionFadeSeconds : fadeSeconds))
        return current < target ? min(target, current + step) : max(target, current - step)
    }

    /// `current` moved toward `target` by `elapsed` with the given time constant (most of the way in that long).
    public static func toward(_ current: Float, _ target: Float, elapsed: Double, seconds: Double) -> Float {
        guard current.isFinite, target.isFinite, elapsed.isFinite, elapsed > 0, seconds > 0 else { return current.isFinite ? current : target }
        return target + (current - target) * Float(exp(-elapsed / seconds))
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
    /// After a jump it fades in over this long.
    public static let jumpFadeSeconds: Double = 0.15

    public private(set) var position: SIMD3<Float>?
    public private(set) var angle: Float = 0
    public private(set) var opacity: Float = 1
    /// The place it glides to: the newest target that moved 3 mm or more.
    private var aim: SIMD3<Float>?

    public init() {}

    /// Where it is drawn after `elapsed` seconds toward `target` turned to `targetAngle` (radians about the up axis).
    public mutating func update(target: SIMD3<Float>, targetAngle: Float, elapsed: Double, reduceMotion: Bool) {
        guard SpatialMath.isFinite(target), targetAngle.isFinite else { return }
        let step = elapsed.isFinite ? max(elapsed, 0) : 0
        guard let shown = position, let kept = aim else {
            position = target
            aim = target
            angle = targetAngle
            opacity = 1
            return
        }
        if simd_distance(target, kept) >= Self.stillMeters { aim = target }
        let goal = aim ?? target
        if simd_distance(goal, shown) > Self.jumpMeters {
            // From the aim to the spot, or across a gap: drawn there, faded in.
            position = goal
            angle = targetAngle
            opacity = 0
        } else if reduceMotion {
            position = goal
        } else {
            let share = Float(1 - exp(-step / Self.positionSeconds))
            position = shown + (goal - shown) * share
        }
        // The short way round.
        var turn = (targetAngle - angle).truncatingRemainder(dividingBy: 2 * .pi)
        if turn > .pi { turn -= 2 * .pi }
        if turn < -.pi { turn += 2 * .pi }
        angle += reduceMotion ? turn : turn * Float(1 - exp(-step / Self.turnSeconds))
        if angle > .pi { angle -= 2 * .pi }
        if angle < -.pi { angle += 2 * .pi }
        opacity = min(1, opacity + Float(step / Self.jumpFadeSeconds))
    }

    /// Gone: the next place is drawn at once.
    public mutating func reset() {
        position = nil
        aim = nil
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
        let scanY = GuideFloor.scanFloorY(modelFloorY: modelFloorY, scan: scan)
        if reading.isFinite, abs(reading - scanY) <= Self.agreementMeters + 1e-6 {
            readings.append(reading)
            if readings.count > Self.count { readings.removeFirst(readings.count - Self.count) }
        }
        return median
    }

    /// The middle of the kept readings (of the middle two for an even count).
    public var median: Float? {
        guard !readings.isEmpty else { return nil }
        let sorted = readings.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}

/// Review m6 of task 119: VoiceOver hears "Good spot" each time the aim lands on the green again, at most once every
/// `minimumSeconds` (the phase can flip between on the green and close about once a second).
public struct GuideGoodSpotLine: Equatable, Sendable {
    public static let minimumSeconds: Double = 3
    private var wasOnGreen = false
    private var saidAt: Double?

    public init() {}

    /// True when the line should be said now.
    public mutating func update(onGreen: Bool, now: Double) -> Bool {
        defer { wasOnGreen = onGreen }
        guard onGreen, !wasOnGreen, saidAt.map({ now - $0 >= Self.minimumSeconds - 1e-9 }) ?? true else { return false }
        saidAt = now
        return true
    }
}

/// Task 119 (audit S1): a small soft mark on the floor where the route ends, where to stand to reach the spot; the
/// strip goes on past it to the table's edge.
public enum GuideStandMark {
    /// Small and faint, so it reads as a place on the floor, not another thing to aim at (low: tune by eye).
    public static let diameterMeters: Float = 0.24
    public static let opacity: Float = 0.55
}
