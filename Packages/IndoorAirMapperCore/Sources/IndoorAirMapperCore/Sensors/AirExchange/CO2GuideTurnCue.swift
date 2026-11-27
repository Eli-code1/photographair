import Foundation
import simd

/// Task 116 (the owner, build 99: "if you're not looking for the arrows or the spot, it is a little confusing on the
/// placement ... something bigger that really clues someone in, like this is, you need to look this way, look at where
/// these arrows are going, and go place it there"). When neither the floor arrows nor the spot are on the screen, one
/// big arrow sits at the screen's edge on the side to turn to, with one calm line under it: "The arrows are this way"
/// while the arrows are out of view, "The spot is this way" when no arrows are needed (no way to walk, or up close).
/// It waits a moment before showing, so a sweep of the iPad past the arrows shows nothing, and goes as soon as the
/// arrows or the spot come into view. The small edge arrow gives way to it. Quiet: no flashing, no timer that nags.
public enum CO2GuideTurnCue {
    public enum Kind: String, Equatable, Sendable {
        /// The floor arrows are out of view: turn toward them.
        case toTheArrows
        /// No arrows to follow (no way, or the spot is near): turn toward the spot.
        case toTheSpot
    }

    public struct Cue: Equatable, Sendable {
        public var kind: Kind
        public var pointer: EdgePointer.Pointer
        /// Review S1: a target behind the person: the arrow points to the shorter turn, `.left` or `.right`, at that
        /// side's edge (never the down arrow, which means "tilt down"). Nil for a target in front or to a side.
        public var behindTurn: EdgePointer.Side?

        public init(kind: Kind, pointer: EdgePointer.Pointer, behindTurn: EdgePointer.Side? = nil) {
            self.kind = kind
            self.pointer = pointer
            self.behindTurn = behindTurn
        }
    }

    /// The big arrow's disc, in points: twice the edge arrow's, so it can't be missed (low: tune by eye).
    public static let diameterPoints: Float = 2 * CO2GuideConstants.arrowDiameterPoints
    /// Room for its line under the disc, in points.
    public static let lineHeightPoints: Float = 40
    /// About half its line's width at the standard text size: the line stays this far in from the screen's sides.
    public static let lineHalfWidthPoints: Float = 120
    /// The disc's middle stays this far in from the screen's sides.
    public static let sideInsetPoints: Float = diameterPoints / 2 + 28
    /// Below Done and the status line at the top.
    public static let topInsetPoints: Float = CO2GuideConstants.topClearancePoints + diameterPoints / 2
    /// Above the panel at the bottom, with its line under it.
    public static let bottomInsetPoints: Float = CO2GuideConstants.panelClearancePoints + diameterPoints / 2 + lineHeightPoints
    /// It shows once the arrows and the spot have been out of view this long (medium).
    public static let appearAfterSeconds: Double = 0.6
    /// The arrows count as in view when a point of them every this far along lies on the screen.
    public static let sampleMeters: Float = 0.15
    /// A point this close to the screen's edge, as a share of its size, is not in view yet.
    public static let edgeShare: Float = 0.04
    /// Toward the arrows means toward this far along them from where they start (just ahead of the feet), where a
    /// person turning that way sees them.
    public static let lookAlongMeters: Float = 1.0
    /// Review S1: a target behind keeps the turn last shown until it lies this far past straight behind (medium).
    public static let turnHysteresisRadians: Float = 15 * .pi / 180
    /// Task 119 (build 100's log: "toTheSpot" then "toTheArrows" 70 ms apart): what the big arrow shows (which kind, or
    /// nothing) changes at most once in this long, so it never flicks between them.
    public static let holdSeconds: TimeInterval = 1
    /// Task 119: with at least this much of the strip drawn the big arrow leads to the arrows, with less to the spot
    /// (the guide's phase no longer decides it, so it doesn't flip with the phase near 1.6 to 2 m).
    public static let arrowsLeadMeters: Float = 0.6

    /// Task 119: the big arrow leads to the spot rather than the arrows (the `isClose` of `cue`).
    public static func leadsToTheSpot(stripMeters: Float) -> Bool {
        !(stripMeters >= arrowsLeadMeters)
    }

    /// Second review S3: with a turn shown, "behind" reaches this much past the 30 degree cone.
    public static let coneHysteresisRadians: Float = 10 * .pi / 180

    /// `strip` is the drawn strip of chevrons along its middle, from where it starts to the spot (`GuideRibbonDrawing
    /// .middleLine`); empty with no strip. `isClose` is the guide's close phase. Nil while the arrows or the spot are on
    /// the screen, or with no spot. Review S5: `spotIsBehindAWall` (a wall of the scan between the person and the spot)
    /// counts the spot as out of view even where it projects on the screen. Review S1: `lastBehindTurn` is the turn
    /// last shown for a target behind, kept until the target is `turnHysteresisRadians` past straight behind.
    /// Review of task 122: `blocked`, the parts of `strip` (distances along it from its first point) with no chevron
    /// drawn (`SensorSpotGuide.chevronBlockedMeters`): only the chevrons drawn count as in view, and the big arrow
    /// points at one of them.
    public static func cue(camera: ViewCamera, strip: [SIMD3<Float>], spot: SIMD3<Float>?, isClose: Bool,
                           spotIsBehindAWall: Bool = false, lastBehindTurn: EdgePointer.Side? = nil,
                           stripIsInSight: (SIMD3<Float>) -> Bool = { _ in true },
                           bottomInset: Float = bottomInsetPoints,
                           coveredTopPoints: Float = 0, coveredBottomPoints: Float = 0, kind forcedKind: Kind? = nil,
                           blocked: [ClosedRange<Float>] = []) -> Cue? {
        // Task 119 (audit S10): the hint card at the bottom and Done at the top cover what lies under them.
        let covered = (top: max(coveredTopPoints, 0), bottom: max(coveredBottomPoints, 0))
        guard let spot, SpatialMath.isFinite(spot), spotIsBehindAWall || !isInView(spot, camera: camera, covered: covered) else { return nil }
        let line = strip.filter(SpatialMath.isFinite)
        let drawn = drawnSamples(line, blocked: blocked)
        let kind: Kind
        let aim: SIMD3<Float>
        // Second review m1 of task 119: a given kind (the one the big arrow holds) is worked out as asked.
        if forcedKind == .toTheArrows, drawn.isEmpty { return nil }
        if forcedKind != .toTheSpot, !isClose || forcedKind == .toTheArrows, !drawn.isEmpty {
            // Second review S1: a part of the strip behind a wall of the scan isn't in view either.
            guard !drawn.contains(where: { isInView($0.point, camera: camera, covered: covered) && stripIsInSight($0.point) }) else { return nil }
            kind = .toTheArrows
            // Review of task 122: at a chevron drawn, the first from `lookAlongMeters` on, else the last before it.
            aim = (drawn.first { $0.along >= lookAlongMeters - 1e-4 } ?? drawn[drawn.count - 1]).point
        } else {
            kind = .toTheSpot
            aim = spot
        }
        let bottom = max(bottomInset, bottomInsetPoints)
        // Review S1: straight behind, turn to a side.
        let local = camera.cameraToWorld.inverse * SIMD4<Float>(aim, 1)
        // Second review S3: a turn already shown holds the cone a little wider, so the arrow doesn't hop at its edge.
        let cone = CO2GuideConstants.behindHalfAngleRadians + (lastBehindTurn == nil ? 0 : coneHysteresisRadians)
        if local.z > 0, atan2(abs(local.x), local.z) < cone {
            let pastBehind = atan2(local.x, local.z)
            let turn: EdgePointer.Side
            switch lastBehindTurn {
            case .right?: turn = pastBehind < -turnHysteresisRadians ? .left : .right
            case .left?: turn = pastBehind > turnHysteresisRadians ? .right : .left
            default: turn = local.x < 0 ? .left : .right
            }
            let size = camera.viewportSize
            // Second review S3: at the middle height, where the side arrow just outside the cone sits too.
            let y = min(max(size.y / 2, topInsetPoints), max(size.y - bottom, topInsetPoints))
            let x = turn == .right ? size.x - sideInsetPoints : sideInsetPoints
            let pointer = EdgePointer.Pointer(position: SIMD2(x, y), angle: turn == .right ? 0 : .pi, side: .behind)
            return Cue(kind: kind, pointer: pointer, behindTurn: turn)
        }
        guard let pointer = EdgePointer.pointer(camera: camera, target: aim, inset: sideInsetPoints,
                                                bottomInset: bottom, topInset: topInsetPoints) else {
            // Task 119 (audit S10): the aim is on the screen but under the hint card or Done: point down (or up) to it.
            guard let projected = camera.project(aim) else { return nil }
            let size = camera.viewportSize
            let x = min(max(projected.x, sideInsetPoints), size.x - sideInsetPoints)
            let isLow = projected.y > size.y / 2
            let y = isLow ? max(size.y - bottom, topInsetPoints) : topInsetPoints
            return Cue(kind: kind, pointer: EdgePointer.Pointer(position: SIMD2(x, y), angle: isLow ? .pi / 2 : -.pi / 2, side: .ahead))
        }
        return Cue(kind: kind, pointer: pointer)
    }

    /// Review S6: what VoiceOver says for the big arrow: what it points at and on which side ("Arrows to your
    /// right", "Green spot behind you").
    public static func label(for cue: Cue) -> String {
        switch cue.kind {
        case .toTheArrows: return CO2GuideText.arrowsDirection(cue.pointer.side)
        case .toTheSpot: return CO2GuideText.direction(cue.pointer.side)
        }
    }

    /// Second review S3: the line goes under the disc unless the disc sits low on the screen (then above it, clear of
    /// the panel); the disc at the middle height keeps it under, inside the cone and just outside it alike.
    public static func lineIsBelow(pointerY: Float, height: Float) -> Bool { pointerY <= height / 2 + 2 }

    /// The line under the big arrow.
    public static func line(for kind: Kind) -> String {
        switch kind {
        case .toTheArrows: return CO2GuideText.arrowsThisWay
        case .toTheSpot: return CO2GuideText.spotThisWay
        }
    }

    /// In front of the camera and inside the screen, a little in from its edges.
    /// Task 119 (audit S10): and not under what covers the screen's top and bottom.
    static func isInView(_ point: SIMD3<Float>, camera: ViewCamera, covered: (top: Float, bottom: Float) = (0, 0)) -> Bool {
        guard let projected = camera.project(point) else { return false }
        let margin = camera.viewportSize * edgeShare
        return projected.x >= margin.x && projected.y >= max(margin.y, covered.top)
            && projected.x <= camera.viewportSize.x - margin.x && projected.y <= camera.viewportSize.y - max(margin.y, covered.bottom)
    }

    /// The line's corners and a point every `sampleMeters` between them.
    static func resampled(_ line: [SIMD3<Float>]) -> [SIMD3<Float>] {
        guard let first = line.first else { return [] }
        var points = [first]
        for (a, b) in zip(line, line.dropFirst()) {
            let count = max(1, Int((simd_distance(a, b) / sampleMeters).rounded(.up)))
            points += (1...count).map { a + (b - a) * (Float($0) / Float(count)) }
        }
        return points
    }

    /// Review of task 122: the line's samples (`resampled`) with how far along it each lies, those on a `blocked` part
    /// left out. Empty for a line of fewer than two points.
    static func drawnSamples(_ line: [SIMD3<Float>], blocked: [ClosedRange<Float>]) -> [(point: SIMD3<Float>, along: Float)] {
        guard line.count >= 2 else { return [] }
        var samples: [(point: SIMD3<Float>, along: Float)] = [(line[0], 0)]
        var walked: Float = 0
        for (a, b) in zip(line, line.dropFirst()) {
            let length = simd_distance(a, b)
            let count = max(1, Int((length / sampleMeters).rounded(.up)))
            samples += (1...count).map { (a + (b - a) * (Float($0) / Float(count)), walked + length * Float($0) / Float(count)) }
            walked += length
        }
        return samples.filter { sample in !blocked.contains { $0.contains(sample.along) } }
    }

    /// The point `meters` along the line, held at its end.
    static func point(along line: [SIMD3<Float>], meters: Float) -> SIMD3<Float> {
        var remaining = meters
        for (a, b) in zip(line, line.dropFirst()) {
            let length = simd_distance(a, b)
            if remaining <= length, length > 1e-6 { return a + (b - a) * (remaining / length) }
            remaining -= length
        }
        return line[line.count - 1]
    }
}

/// When the big arrow shows: after `appearAfterSeconds` with a cue every look; while shown it follows the iPad's turn
/// at once. Task 119: what it shows (which kind, or nothing) changes at most once every `holdSeconds`, so it never
/// flicks between "the arrows" and "the spot" or on and off as the iPad sweeps past the arrows' edge; held, it stays
/// as last shown.
public struct CO2GuideTurnCueTiming: Equatable, Sendable {
    private var since: TimeInterval?
    private var shown: CO2GuideTurnCue.Cue?
    private var changedAt: TimeInterval = -.infinity

    public init() {}

    /// Second review m1 of task 119: `heldKind` works out the cue for a kind, for the one held during the hold.
    public mutating func update(_ cue: CO2GuideTurnCue.Cue?, now: TimeInterval,
                                heldKind: ((CO2GuideTurnCue.Kind) -> CO2GuideTurnCue.Cue?)? = nil) -> CO2GuideTurnCue.Cue? {
        let canChange = now - changedAt >= CO2GuideTurnCue.holdSeconds - 1e-9
        if let current = shown {
            // Second review m1 of task 119: what it points at came into view (the arrows or the spot): gone at once, so
            // it never points the old way; it shows again only after the usual wait and a second since it changed.
            guard let cue else {
                shown = nil
                since = nil
                changedAt = now
                return nil
            }
            // Held, it keeps its kind, worked out afresh for this look so its words and its direction agree; gone at
            // once when that kind's target is in view.
            guard cue.kind == current.kind || canChange else {
                guard let held = heldKind?(current.kind), held.kind == current.kind else {
                    shown = nil
                    since = nil
                    changedAt = now
                    return nil
                }
                shown = held
                return held
            }
            if cue.kind != current.kind { changedAt = now }
            shown = cue
            return cue
        }
        guard let cue else {
            since = nil
            return nil
        }
        let start = since ?? now
        since = start
        guard now - start >= CO2GuideTurnCue.appearAfterSeconds - 1e-9, canChange else { return nil }
        shown = cue
        changedAt = now
        return cue
    }
}

/// Second review S2 of task 116: a spot whose drawn green has no room for the sensor is given up after this long with
/// its top in view, whatever is still to be read, so the guide never waits on it for good.
public struct GuideNoRoomWait: Equatable, Sendable {
    public static let seconds: TimeInterval = 4
    private var elapsed: TimeInterval = 0
    private var last: (now: TimeInterval, inView: Bool)?

    public init() {}

    public static func == (lhs: GuideNoRoomWait, rhs: GuideNoRoomWait) -> Bool {
        lhs.elapsed == rhs.elapsed && lhs.last?.now == rhs.last?.now && lhs.last?.inView == rhs.last?.inView
    }

    /// True once the spot has had no room for `seconds` of time with its top on the screen (both ends of each step in
    /// view); room again starts it over.
    public mutating func update(noRoom: Bool, topInView: Bool, now: TimeInterval) -> Bool {
        guard noRoom, now.isFinite else {
            elapsed = 0
            last = nil
            return false
        }
        if let last, last.inView, topInView, now >= last.now { elapsed += now - last.now }
        last = (now, topInView)
        return elapsed >= Self.seconds - 1e-9
    }
}
