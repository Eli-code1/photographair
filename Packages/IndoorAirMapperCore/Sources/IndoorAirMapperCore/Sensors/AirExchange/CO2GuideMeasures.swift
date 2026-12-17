import Foundation
import simd

/// Task 127 (A2, the AR testing plan section 4): the numbers the flight recorder writes on a visit of the CO2 guide, so
/// a visit can be scored. The owner on build 102: "It looked like the green thing was way. way off the table", and
/// nothing in the log could say how far. Numbers only, no pictures; nothing here is ever shown on a placing screen.
public enum CO2GuideMeasureConstants {
    /// The new probes (the green's grid, the chevrons) run at most this often, beside the live tops' own raycasts.
    public static let probeEverySeconds: TimeInterval = 1
    /// Review 1 of task 127, Minor 7: the green's rays and the chevrons' rays at least this far apart, so one look never
    /// carries both.
    public static let probesApartSeconds: TimeInterval = 0.5

    /// A probe is due once a second, and at least `probesApartSeconds` after the other kind.
    public static func probeIsDue(now: TimeInterval, lastOwn: TimeInterval, lastOther: TimeInterval) -> Bool {
        now - lastOwn >= probeEverySeconds - 1e-9 && now - lastOther >= probesApartSeconds - 1e-9
    }
    /// The green is probed only while it is on the screen and this near, seen from above (the LiDAR reads well to
    /// about there).
    public static let greenProbeMeters: Float = 2.5
    /// Each probe of the green is a ray straight down from this far over it.
    public static let probeFromAboveMeters: Float = 0.3
    /// A hit this close to the green's height holds the green there.
    public static let supportMeters: Float = 0.03
    /// The grid over the drawn green is this many points along and across.
    public static let gridSide = 3
    /// At most this many drawn chevrons are probed straight down each time.
    public static let chevronProbes = 8
    /// A chevron whose probe hits more than this over the floor reading lies on something.
    public static let onSomethingMeters: Float = 0.05
    /// The ghost stood still while it stayed within this of where the stretch began.
    public static let stillMeters: Float = 0.02
    /// The ghost's base is off its top when it lies more than this over or under the surface under it.
    public static let offTheTopMeters: Float = 0.02
    /// The ghost's moves are counted per this many seconds.
    public static let windowSeconds: TimeInterval = 10
    /// The time between two looks counted at most this much, so a pause in the looks never counts as time on screen.
    public static let longestLookSeconds: TimeInterval = 0.25
    /// A plane anchor counts for the green when it lies this close to its height.
    public static let planeHeightMeters: Float = MonitorPlacementSpots.heightToleranceMeters
}

// MARK: - 4a. The error left at the spot

/// Task 127 (4a): how far the spot can be off after the position check, from what the check measured at its end:
/// its shift, plus the distance from the middle of its wall samples to the spot times the tangent of the turn it
/// measured, also when that turn was left out as untrusted (task 118). A turn swings far points the most: build 102's
/// visit had 2.26 degrees left out, 2.9 m from the check's middle.
public struct SpotErrorAtTheSpot: Equatable, Sendable {
    public var shiftMeters: Float
    public var turnDegrees: Float
    public var turnWasLeftOut: Bool
    /// From the check's middle to the spot, seen from above (the turn is about the vertical).
    public var leverMeters: Float
    /// From the scan's origin to the spot, seen from above (the scan's own accuracy falls with it).
    public var fromOriginMeters: Float
    /// The check found the frame within its smallest shift and turn (`notNeeded`): the number is that bound.
    public var isABound: Bool

    public init(shiftMeters: Float, turnDegrees: Float, turnWasLeftOut: Bool, leverMeters: Float, fromOriginMeters: Float, isABound: Bool = false) {
        self.shiftMeters = shiftMeters
        self.turnDegrees = turnDegrees
        self.turnWasLeftOut = turnWasLeftOut
        self.leverMeters = leverMeters
        self.fromOriginMeters = fromOriginMeters
        self.isABound = isABound
    }

    public var meters: Float { Self.meters(shiftMeters: shiftMeters, turnDegrees: turnDegrees, leverMeters: leverMeters) }

    public static func meters(shiftMeters: Float, turnDegrees: Float, leverMeters: Float) -> Float {
        abs(shiftMeters) + abs(leverMeters) * tan(abs(turnDegrees) * .pi / 180)
    }

    /// From the check's estimate at its end. `samplesMiddle` is the middle of its wall samples, for an estimate that
    /// carries none (`notNeeded`). Nil when the check couldn't measure.
    public static func at(_ spot: SIMD3<Float>, estimate: FrameCorrectionEstimate, samplesMiddle: SIMD3<Float>?) -> SpotErrorAtTheSpot? {
        guard SpatialMath.isFinite(spot) else { return nil }
        func flat(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { simd_distance(SIMD2(a.x, a.z), SIMD2(b.x, b.z)) }
        let fromOrigin = simd_length(SIMD2(spot.x, spot.z))
        switch estimate {
        case .correction(let correction):
            guard let middle = correction.middle ?? samplesMiddle else { return nil }
            let turn = correction.turnLeftOut ? (correction.measuredTurnDegrees ?? 0) : correction.yawDegrees
            return SpotErrorAtTheSpot(shiftMeters: simd_length(correction.shift), turnDegrees: turn, turnWasLeftOut: correction.turnLeftOut,
                                      leverMeters: flat(middle, spot), fromOriginMeters: fromOrigin)
        case .notNeeded:
            guard let samplesMiddle else { return nil }
            return SpotErrorAtTheSpot(shiftMeters: FrameCorrectionConstants.smallestShiftMeters,
                                      turnDegrees: FrameCorrectionConstants.smallestTurnDegrees, turnWasLeftOut: false,
                                      leverMeters: flat(samplesMiddle, spot), fromOriginMeters: fromOrigin, isABound: true)
        case .cannotTell:
            return nil
        }
    }

    public var recordLine: String {
        let n = CO2GuideMeasureFormat.self
        return "co2 guide spot error at the spot=\(n.number(meters, 3)) m shift=\(n.number(shiftMeters, 3)) m turn=\(n.number(turnDegrees, 2)) degrees "
            + "turnLeftOut=\(turnWasLeftOut) fromCheckMiddle=\(n.number(leverMeters, 2)) m fromScanOrigin=\(n.number(fromOriginMeters, 2)) m bound=\(isABound)"
    }
}

// MARK: - 4b. The green on the top

/// Task 127 (4b): a grid of rays straight down over the drawn green, and how much of the green has a real surface
/// under it at its height. Needs no plane anchor, so it works on a top ARKit made no plane for.
public enum GreenSupport {
    /// The grid's points on the drawn green, at its height (the level it stands for, not the lifted drawing): up to
    /// `gridSide` by `gridSide` over the rectangles' extent along the top's own axes, the ones off the green left out.
    public static func gridPoints(of rectangles: [MonitorPlacementPatch.Rectangle]) -> [SIMD3<Float>] {
        guard let first = rectangles.first else { return [] }
        let matrix = first.transform.simdMatrix
        guard abs(matrix.determinant) > 1e-9 else { return [] }
        let inverse = matrix.inverse
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
        for rectangle in rectangles {
            let m = rectangle.transform.simdMatrix
            for a: Float in [-1, 1] {
                for b: Float in [-1, 1] {
                    let world = m * SIMD4<Float>(a * rectangle.width / 2, 0, b * rectangle.depth / 2, 1)
                    let local = inverse * world
                    low = simd_min(low, SIMD2(local.x, local.z))
                    high = simd_max(high, SIMD2(local.x, local.z))
                }
            }
        }
        guard low.x.isFinite, high.x.isFinite else { return [] }
        let side = CO2GuideMeasureConstants.gridSide
        var points: [SIMD3<Float>] = []
        for row in 0..<side {
            for column in 0..<side {
                let share = SIMD2(Float(2 * column + 1), Float(2 * row + 1)) / Float(2 * side)
                let local = low + (high - low) * share
                let world4 = matrix * SIMD4<Float>(local.x, 0, local.y, 1)
                let world = SIMD3(world4.x, world4.y, world4.z)
                guard let under = rectangles.first(where: { $0.contains(world, heightToleranceMeters: .greatestFiniteMagnitude) }) else { continue }
                points.append(SIMD3(world.x, under.transform.position.y, world.z))
            }
        }
        return points
    }

    /// Where each probe starts: straight over its point.
    public static func origin(over point: SIMD3<Float>) -> SIMD3<Float> {
        point + SIMD3(0, CO2GuideMeasureConstants.probeFromAboveMeters, 0)
    }

    public struct Result: Equatable, Sendable {
        public var probed: Int
        public var supported: Int
        /// For each unsupported point, the distance to the nearest supported one, seen from above; the largest. When
        /// no point is held (the whole green hangs off), the green's largest grid distance (review 1, Minor 1). Nil when
        /// nothing was probed.
        public var overhangMeters: Float?
        public var share: Float { probed == 0 ? 0 : Float(supported) / Float(probed) }
        /// Task 135: of the points not held, those whose ray met a level surface more than `supportMeters` over the
        /// green (a thing on the top, a hand), and those whose ray met nothing level. The rest met something under it.
        public var over = 0
        public var missed = 0
    }

    /// Task 135, for the recorder: what each ray met, over (+) or under (-) its point in metres, or `none`, so a line
    /// with little support says whether the green hangs off (far under), lies under something (over) or the rays met
    /// nothing.
    public static func heightsLine(points: [SIMD3<Float>], hits: [SIMD3<Float>?]) -> String {
        zip(points, hits).map { point, hit in
            hit.map { String(format: "%+.2f", locale: Locale(identifier: "en_US_POSIX"), $0.y - point.y) } ?? "none"
        }.joined(separator: ",")
    }

    /// `hits` are the level surfaces each probe met (nil: none, or not level), in the order of `points`.
    public static func judge(points: [SIMD3<Float>], hits: [SIMD3<Float>?]) -> Result {
        let pairs = zip(points, hits).map { point, hit -> (SIMD3<Float>, Bool) in
            (point, hit.map { abs($0.y - point.y) <= CO2GuideMeasureConstants.supportMeters + 1e-6 } ?? false)
        }
        let held = pairs.filter(\.1).map(\.0)
        let loose = pairs.filter { !$0.1 }.map(\.0)
        func flat(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { simd_distance(SIMD2(a.x, a.z), SIMD2(b.x, b.z)) }
        let overhang: Float?
        if pairs.isEmpty {
            overhang = nil
        } else if held.isEmpty {
            overhang = loose.flatMap { a in loose.map { flat(a, $0) } }.max() ?? 0
        } else {
            overhang = loose.map { point in held.map { flat(point, $0) }.min() ?? 0 }.max() ?? 0
        }
        let over = zip(points, hits).filter { point, hit in hit.map { $0.y - point.y > CO2GuideMeasureConstants.supportMeters + 1e-6 } ?? false }.count
        return Result(probed: pairs.count, supported: held.count, overhangMeters: overhang, over: over,
                      missed: zip(points, hits).filter { $0.1 == nil }.count)
    }
}

/// Task 127 (4b): a horizontal plane anchor of ARKit, in the scan's numbers, as the recorder compares it with the
/// green. Its rectangle: `width` along `alongX` (laid level), `depth` square to it.
public struct LevelPlane: Equatable, Sendable {
    public var center: SIMD3<Float>
    public var alongX: SIMD3<Float>
    public var width: Float
    public var depth: Float
    /// ARKit's word for it (table, floor, seat, none), for the recorder only.
    public var kind: String

    /// Task 135, fix round 2 (F2): ARKit's anchor of this plane, so each plane is held by its own rectangle. Nil when
    /// unknown.
    public var anchorID: UUID?

    public init(center: SIMD3<Float>, alongX: SIMD3<Float>, width: Float, depth: Float, kind: String, anchorID: UUID? = nil) {
        self.anchorID = anchorID
        self.center = center
        self.alongX = alongX
        self.width = width
        self.depth = depth
        self.kind = kind
    }

    /// Task 135: seen from above, how far `place` (x and z) lies in from the rectangle's nearest edge, measured square
    /// to it; negative outside.
    public func inside(_ place: SIMD2<Float>) -> Float {
        let x = MonitorPlacementTarget.level(alongX)
        let z = SIMD3<Float>(-x.z, 0, x.x)
        let offset = SIMD3<Float>(place.x - center.x, 0, place.y - center.z)
        return min(width / 2 - abs(simd_dot(offset, x)), depth / 2 - abs(simd_dot(offset, z)))
    }

    /// Fix round 1 of task 135: its four corners, seen from above, at its height.
    public var corners: [SIMD3<Float>] {
        let x = MonitorPlacementTarget.level(alongX)
        let z = SIMD3<Float>(-x.z, 0, x.x)
        return [(-1, -1), (-1, 1), (1, -1), (1, 1)].map { a, b in center + Float(a) * width / 2 * x + Float(b) * depth / 2 * z }
    }

    /// Fix round 1 of task 135 (I2): `other` lies within this rectangle, its edges no more than `slackMeters` past this
    /// one's and its height within `slackMeters`.
    public func covers(_ other: LevelPlane, slackMeters: Float) -> Bool {
        abs(other.center.y - center.y) <= slackMeters + 1e-5
            && other.corners.allSatisfy { inside(SIMD2($0.x, $0.z)) >= -slackMeters - 1e-5 }
    }

    /// Fix round 2 of task 135 (F2): how far the edges of `other` lie from this one's, measured along this one's sides
    /// (the farthest of the four), or the heights apart when that is more.
    public func edgesMoved(to other: LevelPlane) -> Float {
        let x = MonitorPlacementTarget.level(alongX)
        let z = SIMD3<Float>(-x.z, 0, x.x)
        let alongX = other.corners.map { simd_dot($0 - center, x) }
        let alongZ = other.corners.map { simd_dot($0 - center, z) }
        guard let lowX = alongX.min(), let highX = alongX.max(), let lowZ = alongZ.min(), let highZ = alongZ.max() else { return .infinity }
        return max(abs(lowX + width / 2), abs(highX - width / 2), abs(lowZ + depth / 2), abs(highZ - depth / 2), abs(other.center.y - center.y))
    }

    /// Fix round 2 of task 135 (F2): the share of the smaller of the two that lies over the other, seen from above
    /// (from a 5 by 5 grid over it).
    public func overlapShare(with other: LevelPlane) -> Float {
        let (small, large) = width * depth <= other.width * other.depth ? (self, other) : (other, self)
        let x = MonitorPlacementTarget.level(small.alongX)
        let z = SIMD3<Float>(-x.z, 0, x.x)
        var inside = 0
        for a in 0..<5 {
            for b in 0..<5 {
                let point = small.center + (Float(a) - 2) / 5 * small.width * x + (Float(b) - 2) / 5 * small.depth * z
                if large.holds(point) { inside += 1 }
            }
        }
        return Float(inside) / 25
    }

    /// Over the plane's rectangle, seen from above.
    public func holds(_ point: SIMD3<Float>) -> Bool {
        let x = MonitorPlacementTarget.level(alongX)
        let z = SIMD3<Float>(-x.z, 0, x.x)
        let offset = point - center
        return abs(simd_dot(offset, x)) <= width / 2 + 1e-5 && abs(simd_dot(offset, z)) <= depth / 2 + 1e-5
    }
}

public enum GreenAgainstThePlane {
    public struct Result: Equatable, Sendable {
        public var plane: LevelPlane
        /// The share of the green's area over the plane, seen from above.
        public var insideShare: Float
        /// From the green's middle to the plane's, along the top's width (its x) and its depth (its z).
        public var alongWidthMeters: Float
        public var alongDepthMeters: Float
        /// The plane's height minus the green's level.
        public var dyMeters: Float
    }

    /// Points spread over the green's rectangles, each standing for the same area, for the inside share.
    static func samples(of rectangles: [MonitorPlacementPatch.Rectangle], step: Float = 0.02) -> [SIMD3<Float>] {
        rectangles.flatMap { rectangle -> [SIMD3<Float>] in
            let m = rectangle.transform.simdMatrix
            let columns = max(1, Int((rectangle.width / step).rounded(.up))), rows = max(1, Int((rectangle.depth / step).rounded(.up)))
            return (0..<rows).flatMap { row in (0..<columns).map { column in
                let x = (Float(column) + 0.5) / Float(columns) - 0.5, z = (Float(row) + 0.5) / Float(rows) - 0.5
                let world = m * SIMD4<Float>(x * rectangle.width, 0, z * rectangle.depth, 1)
                return SIMD3(world.x, world.y, world.z)
            } }
        }
    }

    /// The horizontal plane nearest the green's height under it: of the planes within `planeHeightMeters` of its
    /// level, the one under the most of it, then the nearest in height; with none under it, the nearest seen from
    /// above within 1.5 m. Nil without one.
    public static func compare(_ rectangles: [MonitorPlacementPatch.Rectangle], planes: [LevelPlane]) -> Result? {
        guard let first = rectangles.first else { return nil }
        let points = samples(of: rectangles)
        guard !points.isEmpty else { return nil }
        let area = rectangles.map { $0.width * $0.depth }
        let total = area.reduce(0, +)
        let level = total > 0 ? zip(rectangles, area).map { $0.transform.position.y * $1 }.reduce(0, +) / total : first.transform.position.y
        let middle = total > 0 ? zip(rectangles, area).map { $0.transform.position * $1 }.reduce(SIMD3<Float>(repeating: 0), +) / total : first.transform.position
        let near = planes.filter { abs($0.center.y - level) <= CO2GuideMeasureConstants.planeHeightMeters + 1e-6 }
        func share(_ plane: LevelPlane) -> Float { Float(points.filter(plane.holds).count) / Float(points.count) }
        let shares = near.map { ($0, share($0)) }
        let chosen = shares.filter { $0.1 > 0 }.max { a, b in
            a.1 != b.1 ? a.1 < b.1 : abs(a.0.center.y - level) > abs(b.0.center.y - level)
        } ?? shares.filter { simd_distance(SIMD2($0.0.center.x, $0.0.center.z), SIMD2(middle.x, middle.z)) <= 1.5 }
            .min { simd_distance(SIMD2($0.0.center.x, $0.0.center.z), SIMD2(middle.x, middle.z)) < simd_distance(SIMD2($1.0.center.x, $1.0.center.z), SIMD2(middle.x, middle.z)) }
        guard let (plane, inside) = chosen else { return nil }
        let m = first.transform.simdMatrix
        let x = MonitorPlacementTarget.level(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z))
        let z = SIMD3<Float>(-x.z, 0, x.x)
        // The rectangle's own z may point either way square to x; take the one it uses.
        let ownZ = MonitorPlacementTarget.level(SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        let depthAxis = simd_dot(ownZ, z) < 0 ? -z : z
        let offset = plane.center - middle
        return Result(plane: plane, insideShare: inside, alongWidthMeters: simd_dot(offset, x), alongDepthMeters: simd_dot(offset, depthAxis),
                      dyMeters: plane.center.y - level)
    }
}

// MARK: - 4c. The white sensor

/// Task 127 (4c): how the ghost moved during a visit, written as one summary line when the camera screen closes, not
/// a line per look.
public struct GhostMotion: Equatable, Sendable {
    public private(set) var moves = 0
    public private(set) var farthestMoveMeters: Float = 0
    public private(set) var busiestWindowMoves = 0
    public private(set) var longestStillSeconds: TimeInterval = 0
    public private(set) var offItsTopSeconds: TimeInterval = 0
    public private(set) var shownSeconds: TimeInterval = 0
    private var moveTimes: [TimeInterval] = []
    private var lastAt: TimeInterval?
    private var lastPosition: SIMD3<Float>?
    private var stillFrom: SIMD3<Float>?
    /// Review 1, Minor 5: the still stretch's time from capped steps, so a pause in the looks never counts.
    private var stillSeconds: TimeInterval = 0

    public init() {}

    /// One look: where the ghost stands (nil: none), whether it moved to another place this look (`SensorGhostHold`),
    /// and the surface straight under its base when known (the aim's reading, or the live top under the spot).
    public mutating func look(at now: TimeInterval, position: SIMD3<Float>?, moved: Bool, surfaceY: Float?) {
        defer { lastAt = now }
        let step = lastAt.map { min(max(now - $0, 0), CO2GuideMeasureConstants.longestLookSeconds) } ?? 0
        guard let position else {
            lastPosition = nil
            stillFrom = nil
            return
        }
        if lastPosition != nil {
            shownSeconds += step
            if let surfaceY, abs(position.y - surfaceY) > CO2GuideMeasureConstants.offTheTopMeters + 1e-6 { offItsTopSeconds += step }
        }
        if moved {
            moves += 1
            moveTimes.append(now)
            if let lastPosition { farthestMoveMeters = max(farthestMoveMeters, simd_distance(lastPosition, position)) }
            let window = CO2GuideMeasureConstants.windowSeconds
            busiestWindowMoves = max(busiestWindowMoves, moveTimes.filter { $0 > now - window - 1e-9 }.count)
        }
        if let from = stillFrom, simd_distance(from, position) <= CO2GuideMeasureConstants.stillMeters + 1e-6 {
            stillSeconds += step
            longestStillSeconds = max(longestStillSeconds, stillSeconds)
        } else {
            stillFrom = position
            stillSeconds = 0
        }
        lastPosition = position
    }

    public var movesPerWindow: Double {
        shownSeconds > 0 ? Double(moves) / shownSeconds * CO2GuideMeasureConstants.windowSeconds : 0
    }

    public var summaryLine: String {
        let n = CO2GuideMeasureFormat.self
        return "co2 guide ghost summary shown=\(n.number(shownSeconds, 1)) s moves=\(moves) per10s=\(n.number(movesPerWindow, 1)) "
            + "busiest10s=\(busiestWindowMoves) farthestMove=\(n.number(farthestMoveMeters, 2)) m "
            + "longestStill=\(n.number(longestStillSeconds, 1)) s offItsTop=\(n.number(offItsTopSeconds, 1)) s"
    }
}

// MARK: - 4d. The arrows

/// Task 127 (4d): the chevrons drawn now, by the room model and by a live reading straight down.
public enum GuideArrowMeasures {
    /// A probe straight down at a drawn chevron met something more than `onSomethingMeters` over the floor reading.
    public static func liesOnSomething(hitY: Float?, floorY: Float) -> Bool {
        guard let hitY, hitY.isFinite, floorY.isFinite else { return false }
        return hitY - floorY > CO2GuideMeasureConstants.onSomethingMeters
    }

    /// Which drawn chevrons are probed: the `chevronProbes` nearest the person, ahead first (nearest along the way).
    public static func probed(_ chevrons: [GuideChevronTrail.Chevron], progressMeters: Float) -> [GuideChevronTrail.Chevron] {
        let ahead = chevrons.filter { $0.alongMeters >= progressMeters - 1e-5 }.sorted { $0.alongMeters < $1.alongMeters }
        let behind = chevrons.filter { $0.alongMeters < progressMeters - 1e-5 }.sorted { $0.alongMeters > $1.alongMeters }
        return Array((ahead + behind).prefix(CO2GuideMeasureConstants.chevronProbes))
    }

    /// Task 127 (check 4 of the build 102 list): more than an arm's length from the spot, and nothing on the screen
    /// shows the way (no chevron, no edge arrow, no big arrow, and the spot not in clear view).
    public static func showsNoWay(spotMeters: Float?, chevronOnScreen: Bool, edgeArrow: Bool, bigArrow: Bool, spotInView: Bool) -> Bool {
        guard let spotMeters, spotMeters.isFinite, spotMeters > SensorSpotGuideConstants.reachMeters else { return false }
        return !chevronOnScreen && !edgeArrow && !bigArrow && !spotInView
    }
}

// MARK: - 4f. The visit

/// Task 127 (4f): what one visit of the CO2 guide measured, gathered while the camera screen is open, and its summary
/// line when it closes. A parallel scorer (task 126) parses that line.
public struct CO2GuideVisitMeasures: Equatable, Sendable {
    public var spotError: SpotErrorAtTheSpot?
    public private(set) var supportShares: [Float] = []
    public private(set) var overhangs: [Float] = []
    public var ghost = GhostMotion()
    /// The most chevrons lying on something at one probe, and past or on a wall by the room model at one look.
    public private(set) var arrowsOnFurniture: Int?
    public private(set) var arrowsPastWalls: Int?
    public private(set) var leastWallClearanceMeters: Float?
    public private(set) var leastFurnitureClearanceMeters: Float?
    public private(set) var noWayShownSeconds: TimeInterval = 0
    public private(set) var lights: [Float] = []
    private var lastWayLookAt: TimeInterval?

    public init() {}

    public mutating func greenProbed(_ result: GreenSupport.Result) {
        guard result.probed > 0 else { return }
        supportShares.append(result.share)
        if let overhang = result.overhangMeters { overhangs.append(overhang) }
    }

    public mutating func chevronsProbed(onSomething: Int) {
        arrowsOnFurniture = max(arrowsOnFurniture ?? 0, onSomething)
    }

    public mutating func chevronsMeasured(_ clearance: GuideArrowClearance) {
        arrowsPastWalls = max(arrowsPastWalls ?? 0, clearance.pastWalls)
        if let wall = clearance.wallMeters { leastWallClearanceMeters = min(leastWallClearanceMeters ?? .infinity, wall) }
        if let furniture = clearance.furnitureMeters { leastFurnitureClearanceMeters = min(leastFurnitureClearanceMeters ?? .infinity, furniture) }
    }

    public mutating func wayLook(at now: TimeInterval, showsNoWay: Bool) {
        defer { lastWayLookAt = now }
        guard showsNoWay, let lastWayLookAt else { return }
        noWayShownSeconds += min(max(now - lastWayLookAt, 0), CO2GuideMeasureConstants.longestLookSeconds)
    }

    public mutating func light(_ lumens: Float?) {
        if let lumens, lumens.isFinite { lights.append(lumens) }
    }

    static func median(_ values: [Float]) -> Float? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// The build the visit ran on: the archive's own number, or for a dev copy (which says build 1) the newest
    /// release notes entry's, so a log can always be tied to a build (the task 126 scorer).
    public static func buildNumber(bundleBuild: String?, newestNotesBuild: Int?) -> Int? {
        let own = bundleBuild.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        if let own, own > 1 { return own }
        return newestNotesBuild ?? own
    }

    /// Review 1 of task 127, I4 (the controller's decision): which copy the visit ran on. A dev copy is installed from
    /// the same code right after a build is archived, so it belongs to that build, marked `copy=dev` so the scorer can
    /// tell it apart from the archive (`copy=release`).
    public enum Copy: String, Equatable, Sendable { case dev, release }

    /// Review 2 of task 131, m1 (the coordinator's decision): by the build's configuration, so a Debug build stamped
    /// with a build number (`Scripts/build-photographair.sh device <n>`) still says dev; only a Release build says
    /// release.
    public static func copy(isDebugBuild: Bool) -> Copy {
        isDebugBuild ? .dev : .release
    }

    /// The visit's summary line, keys in this order where known (units fixed, the scorer compares builds by them:
    /// metres with "m", seconds with "s", shares as plain numbers from 0 to 1):
    /// `visit score: build=103 copy=release found=13.5s placingOpen=16.0s spotError=0.13m greenSupport=0.44 overhang=0.12m ghostMoves=41
    /// arrowsOnFurniture=0 arrowsPastWalls=0 noWayShown=0.0s light=930`. The green's numbers are the medians of the
    /// once a second probes; the arrows' the worst look.
    public func visitScoreLine(build: Int?, copy: Copy? = nil, foundSeconds: TimeInterval?, placingOpenSeconds: TimeInterval?) -> String {
        let n = CO2GuideMeasureFormat.self
        var fields: [String] = []
        if let build { fields.append("build=\(build)") }
        if let copy { fields.append("copy=\(copy.rawValue)") }
        if let foundSeconds { fields.append("found=\(n.number(foundSeconds, 1))s") }
        if let placingOpenSeconds { fields.append("placingOpen=\(n.number(placingOpenSeconds, 1))s") }
        if let spotError { fields.append("spotError=\(n.number(spotError.meters, 2))m") }
        if let support = Self.median(supportShares) { fields.append("greenSupport=\(n.number(support, 2))") }
        if let overhang = Self.median(overhangs) { fields.append("overhang=\(n.number(overhang, 2))m") }
        fields.append("ghostMoves=\(ghost.moves)")
        if let arrowsOnFurniture { fields.append("arrowsOnFurniture=\(arrowsOnFurniture)") }
        if let arrowsPastWalls { fields.append("arrowsPastWalls=\(arrowsPastWalls)") }
        fields.append("noWayShown=\(n.number(noWayShownSeconds, 1))s")
        if let light = Self.median(lights) { fields.append("light=\(Int(light.rounded()))") }
        return "visit score: " + fields.joined(separator: " ")
    }
}

/// Task 127 (4d): the drawn chevrons against the room model.
public struct GuideArrowClearance: Equatable, Sendable {
    /// The least distance from a drawn chevron's middle to a wall piece, and to a piece of furniture, seen from above.
    public var wallMeters: Float?
    public var furnitureMeters: Float?
    /// Chevrons drawn past a wall (the strip crossed one before them) or on one (within `chevronClearMeters`).
    public var pastWalls: Int

    public init(wallMeters: Float?, furnitureMeters: Float?, pastWalls: Int) {
        self.wallMeters = wallMeters
        self.furnitureMeters = furnitureMeters
        self.pastWalls = pastWalls
    }

    public var recordLine: String {
        let n = CO2GuideMeasureFormat.self
        return "co2 guide arrows by the room wallClearance=\(wallMeters.map { n.number($0, 2) } ?? "none") m "
            + "furnitureClearance=\(furnitureMeters.map { n.number($0, 2) } ?? "none") m pastWalls=\(pastWalls)"
    }
}

/// Numbers in the recorder's lines, the same in every locale.
enum CO2GuideMeasureFormat {
    static func number(_ value: Float, _ digits: Int) -> String { number(Double(value), digits) }
    static func number(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value.isFinite ? value : 0)
    }
}

/// Task 127 (4a): what a position check measured at its end, kept by the session manager for the recorder's error
/// at the spot. `number` goes up with each check, so a visit takes each one once.
public struct PositionCheckMeasured: Equatable, Sendable {
    public var estimate: FrameCorrectionEstimate
    /// The middle of the check's wall samples from the depth (where the estimate measures its shift).
    public var samplesMiddle: SIMD3<Float>?
    public var number: Int

    public init(estimate: FrameCorrectionEstimate, samplesMiddle: SIMD3<Float>?, number: Int) {
        self.estimate = estimate
        self.samplesMiddle = samplesMiddle
        self.number = number
    }

    /// The middle of the depth samples on walls, as `FrameCorrectionEstimator` takes it. Nil without one.
    public static func samplesMiddle(_ samples: [ScanAlignmentSample]) -> SIMD3<Float>? {
        let walls = samples.filter { $0.source == .depth && $0.isOnVerticalSurface == true }.map(\.position).filter(SpatialMath.isFinite)
        guard !walls.isEmpty else { return nil }
        return walls.reduce(SIMD3<Float>(repeating: 0), +) / Float(walls.count)
    }
}
