import Foundation
import simd

/// Task 119 (the owner, build 100: "why do the arrows seem to get cut off and stopped??", "as if the arrows are
/// animated within a box and that box has a certain width that means that the arrows do max out of it and appear to be
/// cut off as they move and hit the edge"). Build 100 drew the chevrons as a picture scrolling along one strip, so a
/// chevron sliding into the strip's end, out of its start, or past the end of its faint copy was sliced. Now each
/// chevron is drawn whole, on its own, along the rounded way: only chevrons that lie wholly between the strip's start
/// and end are drawn, and they fade in and out as a whole near the ends.
public struct GuideChevronTrail: Equatable, Sendable {
    /// One chevron as drawn: its middle on the floor (lifted), the level way it points, where it lies along the rounded
    /// way, and how strongly it is drawn (0 to 1, before the strip's own opacity).
    public struct Chevron: Equatable, Sendable {
        public var center: SIMD3<Float>
        public var heading: SIMD3<Float>
        public var alongMeters: Float
        /// The part of it drawn, along the way: its back and its tip.
        public var fromMeters: Float
        public var toMeters: Float
        public var opacity: Float
    }

    /// One chevron's picture, its length along the way and its width across (inside the strip's width).
    public static let lengthMeters: Float = GuideRibbon.chevronMeters
    public static let widthMeters: Float = GuideRibbon.widthMeters
    /// A chevron fades in over this much after the strip's start and out over this much before its end (a third of a
    /// period, so about a third of a second at the strip's speed, and the last chevrons by the table stay strong; low:
    /// tune by eye).
    public static let fadeMeters: Float = 0.1
    /// The strip's drawn start follows the person at most this fast, so chevrons at the start fade rather than pop
    /// when a look moves it on (a brisk walk).
    public static let startFollowMetersPerSecond: Float = 2

    /// The rounded way on the real floor and how far along it each point lies.
    public let points: [SIMD3<Float>]
    public let distances: [Float]
    public var totalMeters: Float { distances.last ?? 0 }

    /// `points` is the way the strip is drawn along (corners only, the person's end first); `floorY` the real floor
    /// (`GuideFloor.y`).
    /// Task 122: where along the rounded way a chevron's middle may not lie, because its piece would lie on a wall or
    /// a piece of furniture (`SensorSpotGuide.chevronBlockedMeters`). Chevrons fade out before such a part and in after
    /// it, as at the strip's ends, so none is ever cut.
    public let blocked: [ClosedRange<Float>]

    public init(points: [SIMD3<Float>], floorY: Float? = nil, blocked: [ClosedRange<Float>] = []) {
        self.blocked = blocked
        let realFloor = floorY.flatMap { $0.isFinite ? $0 : nil }
        let path = GuideRibbon.rounded(points.filter(SpatialMath.isFinite).map { point in realFloor.map { SIMD3(point.x, $0, point.z) } ?? point })
        var distances: [Float] = path.isEmpty ? [] : [0]
        for (a, b) in zip(path, path.dropFirst()) { distances.append(distances[distances.count - 1] + simd_distance(a, b)) }
        self.points = path
        self.distances = distances
    }

    /// The point `meters` along the rounded way and the level way it heads there.
    public func place(at meters: Float) -> (point: SIMD3<Float>, heading: SIMD3<Float>)? {
        guard points.count >= 2, meters.isFinite else { return nil }
        let clamped = min(max(meters, 0), totalMeters)
        var index = 1
        while index < distances.count - 1, distances[index] < clamped { index += 1 }
        let a = points[index - 1], b = points[index]
        let length = max(distances[index] - distances[index - 1], 1e-6)
        let t = (clamped - distances[index - 1]) / length
        let flat = SIMD3<Float>(b.x - a.x, 0, b.z - a.z)
        let heading = simd_length(flat) > 1e-9 ? simd_normalize(flat) : SIMD3<Float>(1, 0, 0)
        return (a + (b - a) * t, heading)
    }

    /// Where along the way the first chevron's middle lies `seconds` after the strip was first drawn (nil: still,
    /// with Reduce Motion): they move toward the spot at `GuideRibbon.speedMetersPerSecond`, one every
    /// `GuideRibbon.periodMeters`.
    public static func phaseMeters(atSeconds seconds: Double?) -> Float {
        guard let seconds, seconds.isFinite, seconds > 0 else { return 0 }
        let period = Double(GuideRibbon.periodMeters)
        let moved = seconds * Double(GuideRibbon.speedMetersPerSecond)
        let wrapped = moved - (moved / period).rounded(.down) * period
        return Float(min(max(wrapped, 0), period))
    }

    /// The chevrons between `fromMeters` and `toMeters` along the rounded way at `seconds` (nil: still).
    public func chevrons(fromMeters: Float, toMeters: Float, atSeconds seconds: Double?) -> [Chevron] {
        guard points.count >= 2, fromMeters.isFinite, toMeters.isFinite else { return [] }
        let start = max(0, fromMeters), end = min(totalMeters, toMeters)
        guard end > start else { return [] }
        let period = GuideRibbon.periodMeters, half = Self.lengthMeters / 2
        let phase = Self.phaseMeters(atSeconds: seconds)
        // Only chevrons that lie wholly between the start and the end, each faded as a whole near them (build 100
        // scrolled one picture along the strip, so a chevron sliding past an end was sliced).
        var made: [Chevron] = []
        var k = ((start - phase) / period).rounded(.down)
        while true {
            let middle = phase + k * period + half
            k += 1
            let from = middle - half, to = middle + half
            if to > end + 1e-5 { break }
            guard from >= start - 1e-5, let place = place(at: middle) else { continue }
            // Task 122: none on a part over a wall or furniture, and each fades out before it and in after it.
            guard !blocked.contains(where: { $0.contains(middle) }) else { continue }
            let clearOfTheBlocked = blocked.map { middle < $0.lowerBound ? $0.lowerBound - middle : middle - $0.upperBound }.min() ?? .infinity
            let room = min(from - start, end - to, clearOfTheBlocked)
            let share = min(max(room / Self.fadeMeters, 0), 1)
            // Smooth at both ends of the fade.
            let opacity = share * share * (3 - 2 * share)
            guard opacity > 0.001 else { continue }
            made.append(Chevron(center: place.point + SIMD3(0, GuideRibbon.liftMeters, 0), heading: place.heading,
                                alongMeters: middle, fromMeters: from, toMeters: to, opacity: opacity))
        }
        return made
    }

    /// The drawn start after `elapsed` seconds, following `target` from `shown` at most `startFollowMetersPerSecond`
    /// (back toward the person at once: a new way, or a step back).
    /// Second review S2 of task 119: the faint copy's end (drawn over real things) glides forward and goes back at once,
    /// so it is never drawn past a wall that has just come between.
    public static func followedFaintEnd(shown: Float?, target: Float, elapsed: TimeInterval) -> Float {
        guard let shown, shown.isFinite, target > shown else { return target }
        return followedStart(shown: shown, target: target, elapsed: elapsed)
    }

    /// Review m1 of task 119: back toward the person at the same glide (at once popped whole chevrons in near the feet).
    public static func followedStart(shown: Float?, target: Float, elapsed: TimeInterval) -> Float {
        guard let shown, shown.isFinite, target.isFinite, elapsed.isFinite, elapsed >= 0 else { return target }
        let step = startFollowMetersPerSecond * Float(elapsed)
        return target > shown ? min(target, shown + step) : max(target, shown - step)
    }
}

/// Task 119: what the strip draws for one look, decided once for the camera screen, the big arrow and the recorder.
public struct GuideStrip: Equatable, Sendable {
    /// Why nothing is drawn.
    public enum Hidden: String, Equatable, Sendable {
        /// No spot to lead to.
        case noSpot
        /// The sensor was placed.
        case placed
        /// No route yet, or none found.
        case noRoute
        /// The person has reached the route's end: not one whole chevron is left ahead.
        case reachedTheEnd
        /// The iPad's place isn't confirmed, so everything drawn in the room is hidden (the camera screen's anchor).
        case placeNotConfirmed
    }

    /// The main strip's opacity (real things hide it) and its faint copy's (real things don't).
    public static let opacity: Float = 0.9
    /// Task 119 (audit S2): 0.35, in every phase in the person's own space, so a rug or a table's edge never leaves a hole.
    public static let faintOpacity: Float = 0.35

    /// Along the rounded way the strip is drawn on (`GuideChevronTrail`).
    public var startMeters: Float
    public var endMeters: Float
    /// The faint copy runs from `startMeters` to here (the person's own space).
    public var faintEndMeters: Float
    /// The rounded way's whole length, with the step in to the table's edge.
    public var routeMeters: Float
    public var opacity: Float
    public var faintOpacity: Float
    public var hiddenBecause: Hidden?

    public init(startMeters: Float, endMeters: Float, faintEndMeters: Float, routeMeters: Float, opacity: Float,
                faintOpacity: Float, hiddenBecause: Hidden?) {
        self.startMeters = startMeters
        self.endMeters = endMeters
        self.faintEndMeters = faintEndMeters
        self.routeMeters = routeMeters
        self.opacity = opacity
        self.faintOpacity = faintOpacity
        self.hiddenBecause = hiddenBecause
    }

    public static let hidden = GuideStrip(startMeters: 0, endMeters: 0, faintEndMeters: 0, routeMeters: 0, opacity: 0, faintOpacity: 0, hiddenBecause: .noRoute)

    /// `routeMeters` is the rounded way's length (nil: no route), `progressMeters` the person's place on it,
    /// `ownSpaceEndMeters` how far the faint copy may go (`SensorSpotGuide.ownSpaceMeters`).
    /// Review S3 of task 119: once hidden at the end, it shows again only this much before the line it hid at.
    public static let showAgainMeters: Float = 0.1

    /// Review S3 of task 119: `last` is the state of the look before, for the hysteresis at the strip's end.
    public static func state(routeMeters: Float?, progressMeters: Float, ownSpaceEndMeters: Float, stage: CO2GuidePhase.Stage,
                             hasSpot: Bool, isPlaced: Bool, last: GuideStrip? = nil) -> GuideStrip {
        func hidden(_ reason: Hidden) -> GuideStrip {
            var made = Self.hidden
            made.routeMeters = routeMeters ?? 0
            made.hiddenBecause = reason
            return made
        }
        guard hasSpot else { return hidden(.noSpot) }
        guard !isPlaced else { return hidden(.placed) }
        guard let total = routeMeters, total.isFinite, total > 0 else { return hidden(.noRoute) }
        let start = GuideRibbon.startMeters(progressMeters: progressMeters, totalMeters: total)
        // Task 119: hidden only once not one whole chevron is left ahead (build 100 kept a sliver of one). Review S3:
        // once hidden there, shown again only `showAgainMeters` back, so it doesn't flicker as the iPad moves a little.
        let needed = GuideChevronTrail.lengthMeters + (last?.hiddenBecause == .reachedTheEnd ? showAgainMeters : 0)
        guard total - start >= needed - 1e-5 else {
            var made = hidden(.reachedTheEnd)
            made.startMeters = start
            made.endMeters = total
            return made
        }
        // Task 119: the same in every phase (build 100 faded it to a quarter and dropped the faint copy from 1.6 m, so
        // the arrows near the table all but went). `stage`, the guide's phase, changes nothing drawn.
        _ = stage
        let faintEnd = min(max(ownSpaceEndMeters, start), total)
        return GuideStrip(startMeters: start, endMeters: total, faintEndMeters: faintEnd, routeMeters: total,
                          opacity: opacity, faintOpacity: faintOpacity, hiddenBecause: nil)
    }

    /// Second review M1 of task 119: the last step past where to stand is drawn over real things only when the person
    /// can see it: it lies in their own space (the faint copy reaches the strip's end) and they are within
    /// `stepOverRealThingsMeters` of where to stand. Otherwise real things hide it like the rest.
    public static let stepOverRealThingsMeters: Float = 2
    public static func drawsTheStepOverRealThings(_ strip: GuideStrip, personToStandMeters: Float?) -> Bool {
        guard strip.hiddenBecause == nil, let distance = personToStandMeters, distance.isFinite else { return false }
        return strip.faintEndMeters >= strip.endMeters - 0.01 && distance <= stepOverRealThingsMeters
    }

    /// Second review S4 of task 119: the strength to draw: the strip's own while it shows; while it fades out after
    /// hiding, the strength last shown (a hidden state has none), so it fades instead of blinking out.
    public static func drawnStrength(_ strip: GuideStrip, lastShown: (opacity: Float, faint: Float)?) -> (opacity: Float, faint: Float) {
        guard strip.hiddenBecause != nil, let lastShown else { return (strip.opacity, strip.faintOpacity) }
        return lastShown
    }

    /// Review of task 122: how much of the strip from `fromMeters` to `toMeters` has chevrons drawn, the `blocked` parts
    /// (`SensorSpotGuide.chevronBlockedMeters`) left out, for the big arrow (`CO2GuideTurnCue.leadsToTheSpot`).
    public static func visibleMeters(fromMeters: Float, toMeters: Float, blocked: [ClosedRange<Float>]) -> Float {
        guard toMeters > fromMeters else { return 0 }
        var covered: Float = 0
        var reached = fromMeters
        for range in blocked.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let low = max(range.lowerBound, reached), high = min(range.upperBound, toMeters)
            guard high > low else { continue }
            covered += high - low
            reached = high
        }
        return max(0, toMeters - fromMeters - covered)
    }

    /// The length drawn.
    public var drawnMeters: Float { hiddenBecause == nil ? max(0, endMeters - startMeters) : 0 }

    /// The recorder's line.
    public var line: String {
        "co2 guide strip drawn start=\(Self.format(startMeters)) end=\(Self.format(endMeters)) ofRoute=\(Self.format(routeMeters)) "
            + "faintTo=\(Self.format(faintEndMeters)) opacity=\(Self.format(opacity)) hiddenBecause=\(hiddenBecause?.rawValue ?? "none")"
    }

    static func format(_ value: Float) -> String { String(format: "%.2f", value.isFinite ? value : 0) }
}

/// Task 119: the recorder's lines for the drawn strip, only when it changes: at once when it shows or hides, its
/// reason or opacity changes, or a new route is drawn; else when its start, end or faint end moved by
/// `moveMeters` and `quietSeconds` have passed since the last line.
public struct GuideStripLog: Equatable, Sendable {
    public static let moveMeters: Float = 0.25
    public static let quietSeconds: TimeInterval = 1
    private var last: GuideStrip?
    private var lastAt: TimeInterval = -.infinity
    /// The reason written before the last one.
    private var before: GuideStrip.Hidden??

    public init() {}

    public mutating func line(for strip: GuideStrip, now: TimeInterval) -> String? {
        guard let last else {
            self.last = strip
            lastAt = now
            return strip.line
        }
        // Review S3 of task 119: a flip back to the reason it just left is written at most once a second (still at once
        // for placed, no spot and no route).
        let firm: Set<GuideStrip.Hidden> = [.placed, .noSpot, .noRoute]
        // A new route is always written at once.
        if last.hiddenBecause != strip.hiddenBecause, strip.hiddenBecause == before, now - lastAt < Self.quietSeconds - 1e-9,
           abs(last.routeMeters - strip.routeMeters) <= 0.02, !(strip.hiddenBecause.map(firm.contains) ?? false) {
            return nil
        }
        let changed = last.hiddenBecause != strip.hiddenBecause || abs(last.opacity - strip.opacity) > 1e-3
            || abs(last.faintOpacity - strip.faintOpacity) > 1e-3 || abs(last.routeMeters - strip.routeMeters) > 0.02
        let moved = abs(last.startMeters - strip.startMeters) >= Self.moveMeters || abs(last.endMeters - strip.endMeters) >= Self.moveMeters
            || abs(last.faintEndMeters - strip.faintEndMeters) >= Self.moveMeters
        guard changed || (moved && now - lastAt >= Self.quietSeconds - 1e-9) else { return nil }
        if last.hiddenBecause != strip.hiddenBecause { before = last.hiddenBecause }
        self.last = strip
        lastAt = now
        return strip.line
    }
}
