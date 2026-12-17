import Foundation
import simd

/// Task 108 (build 98, the owner: "the green box was way above the table"): the green for the CO2 sensor lies on the
/// real top the LiDAR measures now, not on the scan's furniture box. RoomPlan draws every table and cabinet as a rough
/// box: in the owner's bathroom the vanity's box top was 9 cm under the real counter, and a box that holds what stands
/// on a table, or two pieces joined, puts its top above the real one. Before this the patches were drawn 2 cm over
/// the box top while the guide's ring and see-through sensor stood on the live top, so the two could be far apart.
///
/// The scan still says where a top is and which parts of it pass the rules (`MonitorPlacementSpots`). Its height comes
/// from live readings: level surfaces the session's raycasts meet over the top's own green (its patches' rectangles
/// seen from above, so never over a sink or a stove cut out of it), within `searchMeters` of the box top.
///
/// The review of task 108 (M1): things stand on tops, nothing real lies under a top inside its own green. So a height
/// counts only when readings agree within `agreeMeters` at `placesToAgree` places at least `apartMeters` apart by
/// distance, at least one of them a look of this type's own (the aim alone can rest on anything). A group that lies by
/// a sink or a stove (`cutOutMarginMeters`) is its basin and is left out once anything higher is read on the top (the
/// counter round it), or, with nothing higher yet, when it lies under the box top and some of the green lies away
/// from the sink (second review m-new-1: so a counter under a box drawn too tall, all of whose green lies by the sink,
/// is still the counter). A lower level that a higher one lies round on two opposite sides, and also beside it on a
/// third side or reaching well past it (`holeShare`, fourth round SF-B), is a hole in the top, the basin of a sink
/// the scan didn't find, and is left out too; holes are decided before anything else (third round SF-1), so a box
/// drawn low never makes the counter "stand on" its basin. A glass table over a shelf (second review m-new-3, third
/// round SF-4): the LiDAR reads through the glass, so on a table whose every level lies `glassMeters` or more under
/// the box top while the looks straight down at half its points (`seenThroughShare`) went through to well under the
/// green at heights that agree, with the level beside them on one side at most (as round a shelf under part of the
/// glass), the green is drawn on the box; the levels are kept, so a later look that reads the top undoes it (and the
/// top is read again, fourth round SF-A). Only a look whose hit lies in its point's own column (`columnMeters`) says
/// what lies under that point. The floor seen past a desk's back edge or through a gap between two desks under one
/// box lies under fewer points, and the empty corner of an L-shaped desk has the desk beside it on two sides, so a
/// box drawn too tall over them still goes down onto the desks, and the green nearest those points isn't drawn
/// (fourth round SF-C): nothing floats over the floor. A glass top over a shelf under more than about half of its
/// points reads like a
/// box drawn too tall over a desk (one level under the box, little through to the floor), so it is taken as the
/// desk: the green lies on the shelf, a real surface seen through the glass, never floating. A known limit.
///
/// The second review of task 108 (S-new-1): one box can hold two real levels (a kitchen island with a raised bar, a
/// desk with a lower return), so the height is judged per part of the green, not per top. Each agreeing group is a
/// level of its own, unless it is a thing standing on a lower level: the lower level's readings lie round it on two
/// opposite sides, or it is small (under `smallThingMeters`, third round SF-1) and the lower level lies nearer the
/// box top (RoomPlan makes its box round the furniture, not round what stands on it). So a monitor riser, a stack of
/// books or the sensor itself never sets the height once the table round it is read, and the bar and the counter of
/// one island each keep their own wherever the box top lies between them. Every part of the green
/// takes the level read nearest to it. Until a top is found it isn't drawn; a top found too low or too high for a
/// sensor (`MonitorPlacementCheck.headHeightMeters.lowerBound` to `highestTopMeters` above the floor) is never drawn
/// and is no green waiting to show (review S2). A top whose real surface can't be found (a glass top) is drawn on its
/// box after `giveUpSeconds` with its green in view (review S5) and the person within `closeMeters` of the nearest part
/// of its green (second review S-new-3: from the doorway the rays meet a desk at a grazing angle and read nothing,
/// which says nothing about it; third round SF-3: the nearest part, so a long table seen from one end still falls
/// back), or on the lowest level surface over the green above the box that two places agree on (third round m-1);
/// such a top is still looked at up close, once every `boxLookSeconds`, and a live reading replaces the box. The marked
/// spot on the floor of a room with no tops stays where it is: it lies on the floor the position check measured.
///
/// The readings come from the camera screen through `Raycasting` (the Place button's raycasts): a ray from the camera
/// to a point of the green in view, else one straight down over it, and the aim itself. A top is looked at until
/// it is found (or refused) and each of its points was looked at `probeRounds` times, then no more (review S5; third
/// round SF-2: counted per point, so a part of the green that comes into view later is still read and gets its own
/// level). The second review (S-new-2): only points in view are looked at, so a top never on the screen waits without
/// costing a raycast and never holds up the others; tops still looked for and found tops read a second time take
/// turns, and once every top in view is done the looks stop. A top seen only from farther than `closeMeters` is
/// looked at for `farLookSeconds` at most, then waits for the person to come closer (third round m-3). Nothing here
/// touches the session, and nothing it reads is stored.
public struct MonitorSpotLiveTops: Equatable, Sendable {
    /// What is known of one top.
    public enum State: Equatable, Sendable {
        /// No agreeing readings yet: not drawn.
        case looking
        /// Drawn at this height, in the scan's numbers.
        case found(y: Float)
        /// The real top is lower than a sensor should sit (under 0.5 m): never drawn.
        case tooLow(y: Float)
        /// The real top is higher than a person can see and reach (over 1.5 m): never drawn.
        case tooHigh(y: Float)
        /// Review S5: no real surface was found with the green in view for `giveUpSeconds`: drawn on the scan's box
        /// top, as before task 108. Second review S-new-4: or, when the looks saw a level surface over the green above
        /// the box, on the lowest such, so the green is never drawn hidden under its real top.
        case onTheBox(y: Float)

        /// The height the green is drawn at, nil while it isn't drawn.
        public var drawnY: Float? {
            switch self {
            case .found(let y), .onTheBox(let y): return y
            case .looking, .tooLow, .tooHigh: return nil
            }
        }

        public var isRefused: Bool {
            switch self {
            case .tooLow, .tooHigh: return true
            case .looking, .found, .onTheBox: return false
            }
        }

        /// For the flight recorder only.
        public var name: String {
            switch self {
            case .looking: return "looking"
            case .found: return "found"
            case .tooLow: return "tooLow"
            case .tooHigh: return "tooHigh"
            case .onTheBox: return "onTheBox"
            }
        }
    }

    /// Where a reading came from.
    public enum Source: Equatable, Sendable {
        /// A look this type asked for (`nextProbe`), or the guide's own ray straight down under its spot.
        case probe
        /// The aim in the middle of the screen: it can rest on anything the person looks at.
        case aim
    }

    /// One look the camera screen should take for a top.
    public struct Probe: Equatable, Sendable {
        public var objectID: UUID
        /// A point of the green on the scan's top, in the scan's numbers. A ray from the camera may aim at it.
        public var point: SIMD3<Float>
        /// The start of a ray straight down through `point`, above the highest real top that still counts.
        public var downOrigin: SIMD3<Float>
        /// Seen from above, from the camera to `point`; nil when the camera screen didn't say where it is.
        public var distanceMeters: Float?
        /// Third round SF-3: seen from above, from the camera to the nearest part of the top's green; nil when the
        /// camera screen didn't say where it is.
        public var greenDistanceMeters: Float?
        /// Third round SF-2 and SF-4: which of the top's probe points this is.
        var pointIndex: Int?
    }

    /// Where a raycast met a surface, and the surface's normal.
    public struct Hit: Equatable, Sendable {
        public var position: SIMD3<Float>
        public var normal: SIMD3<Float>?

        public init(position: SIMD3<Float>, normal: SIMD3<Float>?) {
            self.position = position
            self.normal = normal
        }
    }

    /// One raycast a probe asks the camera screen for (`reading(for:inView:cast:)`).
    public enum ProbeRay: Equatable, Sendable {
        /// From the camera through the image point of this point.
        case fromTheCamera(SIMD3<Float>)
        /// Straight down from this point.
        case straightDown(SIMD3<Float>)
    }

    /// Review S3: what the readings were taken in. When any of it changes during the visit, or the room's position
    /// is checked and passes again, the readings start again (`startAgain`): readings of the old position would hold
    /// the green off by the change.
    public struct Frame: Equatable, Sendable {
        public var stamp: FrameStamp
        public var trueFloorShiftMeters: Double
        /// How often the origin was moved by more than the quiet limits (the marker putting it back, a correction).
        public var originMoves: Int

        public init(stamp: FrameStamp, trueFloorShiftMeters: Double, originMoves: Int) {
            self.stamp = stamp
            self.trueFloorShiftMeters = trueFloorShiftMeters
            self.originMoves = originMoves
        }

        public static func startsAgain(from old: Frame?, to new: Frame, verifiedAgain: Bool) -> Bool {
            if verifiedAgain { return true }
            guard let old else { return false }
            return old != new
        }
    }

    /// A live surface counts for a top when it lies this far above or below the box top at most. The review of
    /// 2026-11-25 (the relocation rethink, option F) asked for about 20 cm; the owner's counter was 9 cm off. A guess
    /// about RoomPlan's boxes, not tuned to a room.
    public static let searchMeters: Float = 0.2
    /// A level surface: its normal is this close to straight up.
    public static let levelNormalY: Float = 0.9
    /// Readings at different places agree within this. A level table reads within a few millimetres; a book on it
    /// doesn't agree with the table round it.
    public static let agreeMeters: Float = 0.02
    /// Review M1: agreeing places must lie this far apart by distance, seen from above, so a book, a riser's corner or
    /// the sensor (about 10 cm across) can't make a top. On a green too small for it, a little less than its points
    /// allow (`apartMeters(for:)`).
    public static let apartMeters: Float = 0.15
    /// Review M1: a top is found once this many places that far apart agree.
    public static let placesToAgree = 3
    /// A new reading this close to a kept one of the same kind, seen from above, takes its place: the aim resting on
    /// one spot is one place.
    public static let sameSpotMeters: Float = 0.03
    /// Review m-new-6: a reading that takes the place of one this close in height changes nothing to judge.
    public static let sameHeightMeters: Float = 0.002
    /// The newest readings of a top kept: its own looks, and the aim's (fewer, so the aim can't push its looks out).
    public static let keptProbeReadings = 18
    public static let keptAimReadings = 6
    /// Probe points per top, spread over its green.
    public static let probePointsPerTop = 8
    /// Review S5: a top is looked at until it is found and each of its points was looked at this many times (third
    /// round SF-2: counted per point, so a part of the green that comes into view later is still read).
    public static let probeRounds = 2
    /// The camera screen takes a probe at most this often.
    public static let secondsBetweenProbes: TimeInterval = 0.1
    /// Review S5: a top not found after this long with its green in view is drawn on its box.
    public static let giveUpSeconds: TimeInterval = 8
    /// Review S-new-3: the wait counts only while the person is this close to the green, seen from above: the guide's
    /// close range, where the person stands to place the sensor and the LiDAR reads a top well.
    public static let closeMeters: Float = CO2GuideConstants.closeLeaveMeters
    /// Review S-new-3: a top drawn on its box is still looked at up close, once in this long.
    public static let boxLookSeconds: TimeInterval = 1
    /// The drawn height moves only when the readings move this much, so the green doesn't shimmer.
    public static let redrawMeters: Float = 0.01
    /// Task 122: readings within this of a level are that level read a little apart (two groups this close are one
    /// level, `judged`): the LiDAR's reading of one top wanders this much from one look to the next (two to four
    /// centimetres on the owner's iPad, the floor's readings as much). The level's height is made from the readings
    /// within it (`levelHeight`).
    public static var sameLevelMeters: Float { 2 * agreeMeters }
    /// Task 122: the heights of this many of a top's newest probe readings make each level's height (`judged`).
    public static let keptHeights = 40
    /// Second review of task 122: a level's drawn height (the green and the sensor on it) is held; it moves only when
    /// the median of its readings lies more than this from it for `holdSeconds` of readings on end (with no clock, at
    /// once). The LiDAR's two readings of one top lie 2 to 4 cm apart, so the median can sit by either; held, it
    /// never hops between them.
    public static let holdMeters: Float = 0.015
    public static let holdSeconds: TimeInterval = 2
    /// Review of task 122: a reading up to this over a found top is the top, for the sensor drawn there
    /// (`SensorGhost.snapToGreenAboveMeters`) and for Place Here alike; higher is a thing on it (a book, a board 3 to
    /// 4 cm thick, a laptop), where the sensor stands.
    public static let onTheTopMeters: Float = 0.03
    /// Review M1: readings this close to a sink or a stove set into the top, seen from above, and under the box top
    /// are its basin or its burners. The scan's sink box is as rough as any box.
    public static let cutOutMarginMeters: Float = 0.1
    /// Review m-new-3: a table whose live levels all lie this far under its box top, and whose looks went through to
    /// well under its green at enough of its points, has a glass top.
    public static let glassMeters: Float = 0.08
    /// Third round SF-4: looks through to well under the green, straight under it and agreeing with each other (the
    /// floor or a low shelf), at this share of the top's points and at least `seenThroughLooks` of them. The floor
    /// seen past a desk's back edge or through a gap between two desks lies under a few points only, and (fourth
    /// round SF-C) the level must lie beside those points on one side at most (`sidesBeside`), so the empty corner of
    /// an L-shaped desk under one box doesn't put the whole L on its box.
    public static let seenThroughShare: Float = 0.5
    public static let seenThroughLooks = 3
    /// Third round m-3: a top still looked for that is seen only from farther than `closeMeters` is looked at this
    /// long at most (counted per position check); then it waits without costing a raycast until the person comes
    /// closer.
    public static let farLookSeconds: TimeInterval = 8
    /// Third round m-4: the camera screen asks for the next look 15 times a second; when two asks lie further apart
    /// than this, it stopped looking in between (the position wasn't confirmed), and that time doesn't count.
    public static let watchGapSeconds: TimeInterval = 0.5
    /// Review S-new-1: how far beside a group, across it, a lower reading still counts as lying round it.
    public static let roundMarginMeters: Float = 0.05
    /// Third round SF-1: a group whose places reach less than this along the top's x and z is small enough to be a
    /// thing standing on a lower level (a monitor riser, a stack of books, a speaker, the sensor), so only then does
    /// the box top break the tie. The review named about 40 cm; a riser read from end to end reaches that. A guess
    /// about furniture, not tuned to a room.
    public static let smallThingMeters: Float = 0.45
    /// Fourth round SF-B: a lower group a higher one lies round on two opposite sides is a hole (a basin the scan
    /// missed) when the higher one also lies beside it on a third side (the counter in front of or behind a sink,
    /// which two risers at a desk's ends never are), or when along that line it reaches less than this share of the
    /// higher one's reach (a 25 cm basin in an 82 cm counter is 0.3; a desk read across 50 cm between risers 103 cm
    /// apart is 0.49). Judged against the level round it, never a fixed size, so a big kitchen sink or a washroom
    /// trough is a hole too.
    public static let holeShare: Float = 0.4
    /// Fourth round SF-A: a look says what lies under a probe point only when its hit lies this close to the point,
    /// seen from above (the ray straight down, or a camera ray that landed on its point).
    public static let columnMeters: Float = 0.05
    /// Fourth round m-C: a part of the green takes a higher level only when a reading of it lies nearer than every
    /// lower level's reading by this much (one 5 cm cell); otherwise the lower level, so no strip floats in front of a
    /// riser.
    public static let levelMarginMeters: Float = 0.05
    /// Task 116: twice the green's margin from a top's edge (`MonitorPlacementSpots.edgeMarginMeters`), so with the
    /// real edge half way between a reading on the top and a look that saw through, the green stops that margin
    /// before it.
    public static let realEdgeMarginMeters: Float = 2 * MonitorPlacementSpots.edgeMarginMeters
    /// Task 135 (the owner's Tester room, build 103: the green 13 cm past the real shelf for 12 seconds, ARKit's plane of
    /// the real top known the whole time): a part of a found top's green is drawn only this far in from the edge of
    /// ARKit's plane of its level (the green's own margin from a top's edge, `MonitorPlacementSpots.edgeMarginMeters`),
    /// so the cells round it and the sensor on it lie on the plane.
    public static let planeEdgeMarginMeters: Float = MonitorPlacementSpots.edgeMarginMeters
    /// Task 135: a plane belongs to a level of the top when its height lies this close to the level's (the LiDAR's
    /// readings of one top wander this much, `sameLevelMeters`).
    public static var planeLevelMeters: Float { sameLevelMeters }
    /// Task 135, fix round 1 (I2): ARKit keeps refining a plane's edges by a centimetre or two (the owner's Tester shelf,
    /// settled: 0.86 x 0.38 m, then 0.41, then 0.38 within seconds). A top keeps the planes it has seen since its
    /// readings started; a new plane counts only where it reaches more than this past them, so a wobble never
    /// redraws the green, judges the spots again or moves the spot. Planes only grow until the readings start again.
    public static let planeHoldMeters: Float = 0.02
    /// Task 135, fix round 1: at most this many held planes per top (the smallest goes first).
    public static let keptPlanes = 12

    /// Task 135, fix round 1 (m5): for the recorder, a top whose drawn green a change of the planes changed, and how
    /// many of its green's points the planes leave out before and after.
    public struct PlaneCut: Equatable, Sendable {
        public var objectID: UUID
        public var leftOutBefore: Int
        public var leftOut: Int
    }

    private struct Reading: Equatable, Sendable {
        var place: SIMD2<Float>
        var y: Float
        var source: Source
        /// Fourth round m-D: the probe point whose look read it, if any.
        var point: Int? = nil
    }

    /// Review S-new-1: one real level of a top, and the places it was read at. The parts of the green nearest to
    /// those places lie on it.
    struct Level: Equatable, Sendable {
        var y: Float
        var places: [SIMD2<Float>]
        /// Task 122: the places of the probes' readings among them (never the aim's), which say where the top is.
        var probePlaces: [SIMD2<Float>] = []
        /// Too low or too high for a sensor: the parts of the green on it aren't drawn.
        var refusal: State?
        /// Second review of task 122: since when its readings' median has lain more than `holdMeters` from its held
        /// height.
        var movingSince: TimeInterval?

        /// Task 122: where this level was read by the probes, or by anything when no probe read it.
        var whereRead: [SIMD2<Float>] { probePlaces.isEmpty ? places : probePlaces }
    }

    private struct CutOut: Equatable, Sendable {
        var inverse: simd_float4x4
        var halfSize: SIMD2<Float>

        /// Seen from above, the point lies within `margin` of this box.
        func isNear(_ place: SIMD2<Float>, margin: Float) -> Bool {
            let local = inverse * SIMD4<Float>(place.x, 0, place.y, 1)
            return abs(local.x) <= halfSize.x + margin && abs(local.z) <= halfSize.y + margin
        }
    }

    private struct Top: Equatable, Sendable {
        var objectID: UUID
        /// The box top, in the scan's numbers.
        var scanTopY: Float
        /// The green of this top, on its box top.
        var rectangles: [MonitorPlacementPatch.Rectangle]
        var cutOuts: [CutOut]
        /// Review m-new-1: every part of this top's green lies by a sink or a stove.
        var greenIsAllByACutOut: Bool
        /// Review m-new-3: the scan calls it a table, so its top may be glass.
        var looksLikeATable = false
        /// Third round SF-4: per probe point, the height of its last look that went through to well under the green,
        /// straight under it. A look of that point that reads the top takes it out again.
        var seenThrough: [Int: Float] = [:]
        var probePoints: [SIMD3<Float>]
        var apartMeters: Float
        /// The top's own x and z laid level, seen from above: "round it" is judged along these.
        var axes: [SIMD2<Float>]
        var nextPoint = 0
        /// Third round SF-2: the looks each probe point had.
        var pointLooks: [Int]
        /// Task 135, fix round 2 (F1): the probe points whose look says something about the top there, for the plane
        /// cut: it met something in the point's own column (`columnMeters`, fourth round SF-A), or it was taken with
        /// the person within `closeMeters` (fourth round m-E: only then does reading nothing say something).
        var judgedLooks: Set<Int> = []
        /// Second review S2 of task 116: the probe points that have been on the screen since the looks last started.
        var seenInView: Set<Int> = []
        /// Third round m-3: how long it was in view, still looked for, with the person farther than `closeMeters`.
        var farSeconds: TimeInterval = 0
        var readings: [Reading] = []
        /// Task 122: the heights of the newest readings, wherever they were read, for each level's height.
        var heights: [Float] = []
        var state: State = .looking
        /// Review S-new-1: the real levels of a found top, lowest first.
        var levels: [Level] = []
        /// Review S-new-1 and S3: the levels of the position before the readings started again. Each one stays drawn
        /// until a new level is read near it.
        var stale: [Level] = []
        var inViewSeconds: TimeInterval = 0
        var lastInViewAt: TimeInterval?
        /// Review S-new-3: how far the person was at the last look in view, for the recorder.
        var lookMeters: Float?
        var lastBoxLookAt: TimeInterval = -.infinity
        /// Task 135: every point of this top's green (its patches' points), to tell what a plane leaves out.
        var greenPoints: [SIMD3<Float>] = []
        /// Task 135: ARKit's level planes over this top's green, near its box top, held since the readings started
        /// (fix round 1, I2: `holdPlanes`).
        var planes: [LevelPlane] = []
        /// Fix round 3 (R2, R5): per held plane (same order), the change waiting to land: its new rectangle, or that
        /// ARKit no longer has its anchor, and since when.
        var pendingPlanes: [PendingPlane?] = []

        static func == (lhs: Top, rhs: Top) -> Bool {
            lhs.objectID == rhs.objectID && lhs.state == rhs.state && lhs.readings == rhs.readings
                && lhs.levels == rhs.levels && lhs.stale == rhs.stale && lhs.planes == rhs.planes
        }

        /// Review S-new-1: the height the green is drawn at over `place`, seen from above: the level read nearest to
        /// it once found, else the state's. `refused` when that part is too low or too high for a sensor.
        func height(at place: SIMD2<Float>) -> (y: Float, refused: Bool)? {
            switch state {
            case .looking: return nil
            case .onTheBox(let y): return (y, false)
            case .tooLow(let y), .tooHigh(let y):
                guard let level = nearestLevel(to: place) else { return (y, true) }
                return (level.y, level.refusal != nil)
            case .found(let y):
                guard let level = nearestLevel(to: place) else { return (y, false) }
                return (level.y, level.refusal != nil || liesOverTheFloor(place) || liesOffItsPlanes(place, level: level))
            }
        }

        /// Task 135: ARKit has a plane of this level, and `place` lies less than `planeEdgeMarginMeters` in from the
        /// edge of every such plane: no real top is known there, so that part isn't drawn. A plane says so only when it
        /// agrees with the readings: its height is the level's (`planeLevelMeters`) and the planes of the level hold
        /// every place the probes read the level at (fix round 1, m2; fix round 3, R2: none more than `planeHoldMeters`
        /// outside them, so a wobble across a reading never switches the cut off and on), so a plane still
        /// growing over a top the looks have read farther along cuts nothing, and neither does a shelf's plane at
        /// another height. Fix round 1 (I1, as review S4 of task 116 for the parts seen through): only where the camera
        /// has looked, that is once the probe point nearest to `place` had a look since the readings started that says
        /// something there (fix round 2, F1: `judgedLooks`), so a young plane over the part the person has looked at
        /// never takes the green of the rest away, nor do far looks that read nothing.
        func liesOffItsPlanes(_ place: SIMD2<Float>, level: Level) -> Bool {
            guard !planes.isEmpty, let nearest = nearestProbePoint(to: place), judgedLooks.contains(nearest) else { return false }
            let own = planes.filter { abs($0.center.y - level.y) <= MonitorSpotLiveTops.planeLevelMeters + 1e-6 }
            guard !own.isEmpty else { return false }
            let read = level.whereRead
            guard !read.isEmpty, read.allSatisfy({ readPlace in own.contains { $0.inside(readPlace) >= -MonitorSpotLiveTops.planeHoldMeters - 1e-5 } }) else { return false }
            return !own.contains { $0.inside(place) >= MonitorSpotLiveTops.planeEdgeMarginMeters - 1e-4 }
        }

        /// Fix round 1 (I1): the probe point nearest to `place`, seen from above.
        func nearestProbePoint(to place: SIMD2<Float>) -> Int? {
            probePoints.indices.min { simd_distance(SIMD2(probePoints[$0].x, probePoints[$0].z), place)
                < simd_distance(SIMD2(probePoints[$1].x, probePoints[$1].z), place) }
        }

        /// Task 135: the part of this found top's green at `point` is left out by its planes.
        private func isOffItsPlanes(_ point: SIMD3<Float>) -> Bool {
            let place = SIMD2(point.x, point.z)
            return nearestLevel(to: place).map { liesOffItsPlanes(place, level: $0) } ?? false
        }

        /// Task 135: the parts of this found top's green its planes leave out (`liesOffItsPlanes`).
        var partsOffItsPlanes: Int {
            guard case .found = state, !planes.isEmpty else { return 0 }
            return greenPoints.filter(isOffItsPlanes).count
        }

        /// Fix round 1 (m5): any part left out, stopping at the first.
        var hasPartsOffItsPlanes: Bool {
            guard case .found = state, !planes.isEmpty else { return false }
            return greenPoints.contains(where: isOffItsPlanes)
        }

        /// Fix round 1 (I1): a part whose nearest probe point is `point` is left out by its planes (after that point's
        /// first look).
        func hasPartsOffItsPlanes(near point: Int) -> Bool {
            guard case .found = state, !planes.isEmpty else { return false }
            return greenPoints.contains { nearestProbePoint(to: SIMD2($0.x, $0.z)) == point && isOffItsPlanes($0) }
        }

        /// Task 135: which parts of the green are drawn, for telling whether a change of the planes redraws it.
        var drawnParts: [Bool] {
            greenPoints.map { point in height(at: SIMD2(point.x, point.z)).map { !$0.refused } ?? false }
        }

        /// Fix round 2 (F2): one held rectangle per ARKit plane, the one of its anchor (or, with no anchor known, the
        /// held one it overlaps most), replaced only when one of its edges or its height moved more than
        /// `planeHoldMeters`, in or out, so a wobble costs at most that and never adds up. Fix round 3 (R2, R5): and only
        /// once the new rectangle has lasted `planeHoldSeconds` (as the levels are held), and a held plane whose anchor
        /// the frame (`frameAnchors`, every plane ARKit has now) no longer has goes after the same time, so a merge
        /// lands as one change. A plane new to the top shows at once. A look with no planes keeps them all. With no
        /// time (`now` nil) a change lands at once. True when the held planes changed.
        mutating func holdPlanes(_ seen: [LevelPlane], frameAnchors: Set<UUID>, now: TimeInterval?) -> Bool {
            var changed = false
            let readPlaces = (levels + stale).flatMap(\.whereRead)
            let hold = MonitorSpotLiveTops.planeHoldMeters
            while pendingPlanes.count < planes.count { pendingPlanes.append(nil) }
            func lasted(_ pending: PendingPlane?) -> Bool {
                guard let now, let pending else { return now == nil }
                return now - pending.since >= MonitorSpotLiveTops.planeHoldSeconds - 1e-9
            }
            for plane in seen {
                let match: Int?
                if let anchor = plane.anchorID {
                    match = planes.firstIndex { $0.anchorID == anchor }
                } else {
                    match = planes.indices.filter { planes[$0].anchorID == nil && planes[$0].overlapShare(with: plane) > 0.5 }
                        .max { planes[$0].overlapShare(with: plane) < planes[$1].overlapShare(with: plane) }
                }
                guard let match else {
                    planes.append(plane)
                    pendingPlanes.append(nil)
                    changed = true
                    continue
                }
                guard planes[match].edgesMoved(to: plane) > hold + 1e-5 else {
                    pendingPlanes[match] = nil
                    continue
                }
                var pending = pendingPlanes[match]
                if pending?.plane.map({ $0.edgesMoved(to: plane) <= hold + 1e-5 }) != true {
                    pending = PendingPlane(plane: plane, since: now ?? 0)
                }
                // Follow-up N1 (review 4): a plane still growing over the top lands at once, so the cut comes as it
                // reaches the real end, not 2 s after it settles.
                if lasted(pending) || Self.growsOnlyOverTheReadings(from: planes[match], to: plane, read: readPlaces) {
                    planes[match] = plane
                    pendingPlanes[match] = nil
                    changed = true
                } else {
                    pendingPlanes[match] = pending
                }
            }
            if !frameAnchors.isEmpty {
                var gone: [Int] = []
                for index in planes.indices {
                    guard let anchor = planes[index].anchorID, !frameAnchors.contains(anchor) else { continue }
                    let pending = pendingPlanes[index].flatMap { $0.plane == nil ? $0 : nil } ?? PendingPlane(plane: nil, since: now ?? 0)
                    if lasted(pending) { gone.append(index) } else { pendingPlanes[index] = pending }
                }
                for index in gone.reversed() {
                    planes.remove(at: index)
                    pendingPlanes.remove(at: index)
                }
                changed = changed || !gone.isEmpty
            }
            if planes.count > MonitorSpotLiveTops.keptPlanes {
                let order = planes.indices.sorted { planes[$0].width * planes[$0].depth > planes[$1].width * planes[$1].depth }
                    .prefix(MonitorSpotLiveTops.keptPlanes)
                planes = order.map { planes[$0] }
                pendingPlanes = order.map { pendingPlanes[$0] }
                changed = true
            }
            return changed
        }

        /// Follow-up N1 (review 4): `new` only adds area to `held` (it covers it), and no side of it reaches more than
        /// `planeHoldMeters` past the farthest place the top was read at that way: growth toward or over the readings.
        /// Moves away from them, past them, and any shrinking keep the hold.
        static func growsOnlyOverTheReadings(from held: LevelPlane, to new: LevelPlane, read: [SIMD2<Float>]) -> Bool {
            guard !read.isEmpty, new.covers(held, slackMeters: 1e-3) else { return false }
            let x = MonitorPlacementTarget.level(held.alongX)
            let z = SIMD3<Float>(-x.z, 0, x.x)
            func along(_ axis: SIMD3<Float>, _ point: SIMD3<Float>) -> Float { simd_dot(point - held.center, axis) }
            let hold = MonitorSpotLiveTops.planeHoldMeters
            for (axis, half) in [(x, held.width / 2), (z, held.depth / 2)] {
                let corners = new.corners.map { along(axis, $0) }
                let places = read.map { along(axis, SIMD3($0.x, held.center.y, $0.y)) }
                guard let low = corners.min(), let high = corners.max(), let readLow = places.min(), let readHigh = places.max() else { return false }
                if high > half + 1e-3, high > max(readHigh, half) + hold + 1e-5 { return false }
                if low < -half - 1e-3, low < min(readLow, -half) - hold - 1e-5 { return false }
            }
            return true
        }

        /// Review S-new-1 and fourth round m-C: the level read nearest to `place`, but a higher level only when its
        /// reading is nearer than every lower one's by `levelMarginMeters`.
        private func nearestLevel(to place: SIMD2<Float>) -> Level? {
            // Task 122: by the probes' places, so the aim wandering over the top never moves a part to another level.
            let all = (levels + stale).map { level in (level, level.whereRead.map { simd_distance($0, place) }.min() ?? .infinity) }
            guard let nearest = all.map({ $0.1 }).min(), nearest.isFinite else { return nil }
            return all.filter { $0.1 <= nearest + MonitorSpotLiveTops.levelMarginMeters }.min { $0.0.y < $1.0.y }?.0
        }

        /// Fourth round SF-C: the probe point nearest to `place` saw straight down through to well under the green
        /// (the floor past a desk's edge, a gap between two desks under one box), nearer than any level's reading.
        /// No top lies there: that part isn't drawn and the guide moves off it. Task 116 (the owner, build 99: no
        /// green hanging off the table): the real edge lies somewhere between the two, so a part is drawn only while
        /// it lies `realEdgeMarginMeters` nearer to a level's reading than to a point that saw through, which keeps
        /// it and the sensor on it in from an edge half way between them.
        /// Task 116 too: once anything was seen through, the real top is known only where it was read, so a part is
        /// drawn only inside the outline round every place a level was read (on a rectangular top, all of it lies on
        /// the top), `MonitorPlacementSpots.edgeMarginMeters` in from it, so the sensor stood there lies on the top.
        /// Review S4: only once every probe point of the top had its look (a few early readings never take the green
        /// away), and only toward the sides where a look saw through, so a front nothing saw past keeps its green.
        private func liesOverTheFloor(_ place: SIMD2<Float>) -> Bool {
            let through = seenThrough.keys.compactMap { probePoints.indices.contains($0) ? probePoints[$0] : nil }
                .map { simd_distance(SIMD2($0.x, $0.z), place) }.min() ?? .infinity
            guard through.isFinite else { return false }
            // Task 122 (the owner's dresser, build 101: the green redrawn many times a second and gone at times): only
            // the probes' places say where the top was read. The aim's readings follow the aim all over the top, and
            // with them in, each look moved this outline and the parts by the edge in and out.
            let places = (levels + stale).flatMap(\.whereRead)
            let level = places.map { simd_distance($0, place) }.min() ?? .infinity
            if through < level + MonitorSpotLiveTops.realEdgeMarginMeters { return true }
            // Second review S2: once the points that have been on the screen had their look.
            guard seenPointsLooked else { return false }
            let outline = MonitorSpotLiveTops.convexOutline(places)
            guard outline.count >= 3 else { return false }
            let seen = seenThrough.keys.compactMap { probePoints.indices.contains($0) ? SIMD2(probePoints[$0].x, probePoints[$0].z) : nil }
            return MonitorSpotLiveTops.inside(place, outline: outline, facing: seen) < MonitorPlacementSpots.edgeMarginMeters - 1e-4
        }

        /// Review S4 of task 116: every probe point had at least one look.
        var everyPointLooked: Bool { pointLooks.allSatisfy { $0 >= 1 } }

        /// Second review S2 of task 116: every probe point that has been on the screen had its look (and one was).
        var seenPointsLooked: Bool { !seenInView.isEmpty && seenInView.allSatisfy { pointLooks[$0] >= 1 } }

        /// More than one height is drawn on this top, or a part of it is refused. Third round SF-4: a top on its box is
        /// drawn at one height, though it keeps its levels so a later look can undo the glass rule.
        var drawsLevelsApart: Bool {
            if case .onTheBox = state { return false }
            let all = levels + stale
            return all.count > 1 || all.contains { $0.refusal != nil } || !seenThrough.isEmpty || hasPartsOffItsPlanes
        }

        /// Seen from above, the point lies over this top's green, and no farther than `searchMeters` above or below
        /// the box top.
        func isOver(_ point: SIMD3<Float>) -> Bool {
            rectangles.contains { $0.contains(point, heightToleranceMeters: MonitorSpotLiveTops.searchMeters + 1e-5) }
        }

        /// Third round SF-4: seen from above, the point lies over this top's green, however far under it.
        func liesUnderTheGreen(_ point: SIMD3<Float>) -> Bool {
            rectangles.contains { $0.contains(point, heightToleranceMeters: .greatestFiniteMagnitude) }
        }

        /// Third round SF-3: seen from above, how far the camera is from the nearest part of this top's green; nil
        /// without a camera.
        func greenDistance(from camera: SIMD3<Float>?) -> Float? {
            guard let camera, SpatialMath.isFinite(camera) else { return nil }
            return rectangles.compactMap { rectangle -> Float? in
                let matrix = rectangle.transform.simdMatrix
                guard abs(matrix.determinant) > 1e-9 else { return nil }
                let local = matrix.inverse * SIMD4<Float>(camera.x, matrix.columns.3.y, camera.z, 1)
                return simd_length(SIMD2(max(abs(local.x) - rectangle.width / 2, 0), max(abs(local.z) - rectangle.depth / 2, 0)))
            }.min()
        }

        /// Third round SF-3: the person is within `closeMeters` of some part of the green (no camera counts as close).
        func isClose(to camera: SIMD3<Float>?) -> Bool {
            (greenDistance(from: camera) ?? 0) <= MonitorSpotLiveTops.closeMeters + 1e-5
        }

        /// Review S-new-2: the first of its points in view, from the one looked at next.
        func pointInView(_ inView: (SIMD3<Float>) -> Bool) -> Int? {
            firstPoint { inView(probePoints[$0]) }
        }

        /// The first of its points, from the one looked at next, that `wanted` says yes to.
        private func firstPoint(where wanted: (Int) -> Bool) -> Int? {
            guard !probePoints.isEmpty else { return nil }
            return (0..<probePoints.count).map { (nextPoint + $0) % probePoints.count }.first(where: wanted)
        }

        /// Third round SF-2: the first of its points in view that still needs a look: any while it is looked for, one
        /// with fewer than `probeRounds` looks once it is found or refused, none once it is drawn on its box.
        func pointToLook(_ inView: (SIMD3<Float>) -> Bool) -> Int? {
            switch state {
            case .looking: return pointInView(inView)
            case .onTheBox: return nil
            case .found, .tooLow, .tooHigh:
                return firstPoint { pointLooks[$0] < MonitorSpotLiveTops.probeRounds && inView(probePoints[$0]) }
            }
        }

        /// Nothing more to look at: found or refused and each of its points read `probeRounds` times, or drawn on its
        /// box.
        var isDone: Bool {
            switch state {
            case .looking: return false
            case .onTheBox: return true
            case .found, .tooLow, .tooHigh: return pointLooks.allSatisfy { $0 >= MonitorSpotLiveTops.probeRounds }
            }
        }

        /// Fourth round m-E: a point of the green on the screen lies within `closeMeters` of the person (no camera
        /// counts as close). Only then do rays meet the top steeply enough that reading nothing says something.
        func hasClosePointInView(from camera: SIMD3<Float>?, _ inView: (SIMD3<Float>) -> Bool) -> Bool {
            guard let camera else { return pointInView(inView) != nil }
            return probePoints.contains { point in
                simd_distance(SIMD2(camera.x, camera.z), SIMD2(point.x, point.z)) <= MonitorSpotLiveTops.closeMeters + 1e-5 && inView(point)
            }
        }

        /// Third round m-3: still looked for, seen from afar for `farLookSeconds` already, and no close point of it on
        /// the screen yet (fourth round m-E: also when the person stands by its near end looking at its far end).
        func waitsForThePerson(at camera: SIMD3<Float>?, _ inView: (SIMD3<Float>) -> Bool) -> Bool {
            state == .looking && farSeconds >= MonitorSpotLiveTops.farLookSeconds - 1e-9 && !hasClosePointInView(from: camera, inView)
        }
    }

    private var tops: [Top]
    private let floorY: Float?
    private var lastProbeAt: TimeInterval = -.infinity
    /// Third round m-4: the last time the camera screen asked for a look.
    private var lastWatchAt: TimeInterval?
    private var nextTop = 0
    /// Review S-new-2: whose turn the next look is, a top still looked for or a found one read again.
    private var lookingNext = true
    /// Review m-new-6: how often the agreement search ran, for the tests.
    private(set) var judgements = 0

    /// `geometry` is the room the spots were found in: its floor judges whether a live top is too low or too high,
    /// and its sinks and stoves are the cut-outs whose basins never count.
    public init(spots: MonitorPlacementSpots, geometry: RoomGeometry?) {
        floorY = geometry?.floorY
        var order: [UUID] = []
        var rectangles: [UUID: [MonitorPlacementPatch.Rectangle]] = [:]
        var points: [UUID: [SIMD3<Float>]] = [:]
        var topY: [UUID: Float] = [:]
        for patch in spots.patches {
            if rectangles[patch.objectID] == nil { order.append(patch.objectID) }
            rectangles[patch.objectID, default: []] += patch.rectangles
            points[patch.objectID, default: []] += patch.points
            if topY[patch.objectID] == nil { topY[patch.objectID] = patch.topY }
        }
        if let fallback = spots.fallback, let id = fallback.objectID, rectangles[id] == nil {
            order.append(id)
            rectangles[id] = [fallback.rectangle]
            // Review S5: the marked square's corners, the middles of its sides and its middle, so the looks alone can
            // find it (one point gave one place only).
            points[id] = Self.grid(on: fallback.rectangle) + [fallback.position]
            topY[id] = fallback.position.y
        }
        let objects = geometry?.objects ?? []
        tops = order.compactMap { id in
            guard let y = topY[id], let green = rectangles[id], !green.isEmpty else { return nil }
            let cutOuts: [CutOut] = objects.compactMap { other in
                guard other.id != id, MonitorPlacementSpots.notASurfaceCategories.contains(MonitorPlacementCheck.seatCategory(of: other)) else { return nil }
                let matrix = other.transform.simdMatrix
                let size = simd_abs(other.dimensions.simd)
                guard abs(matrix.determinant) > 1e-9, SpatialMath.isFinite(size),
                      abs(matrix.columns.3.y + size.y / 2 - y) <= Self.searchMeters else { return nil }
                return CutOut(inverse: matrix.inverse, halfSize: SIMD2(size.x, size.z) / 2)
            }
            let probes = Self.spread(points[id] ?? [], count: Self.probePointsPerTop)
            let turn = green[0].transform.simdMatrix
            let axes = [SIMD2(turn.columns.0.x, turn.columns.0.z), SIMD2(turn.columns.2.x, turn.columns.2.z)]
                .map { simd_length($0) > 1e-6 ? simd_normalize($0) : $0 }
            let allByACutOut = !cutOuts.isEmpty && (points[id] ?? []).allSatisfy { point in
                cutOuts.contains { $0.isNear(SIMD2(point.x, point.z), margin: Self.cutOutMarginMeters) }
            }
            var top = Top(objectID: id, scanTopY: y, rectangles: green, cutOuts: cutOuts, greenIsAllByACutOut: allByACutOut,
                          probePoints: probes, apartMeters: Self.apartMeters(for: probes), axes: axes,
                          pointLooks: Array(repeating: 0, count: probes.count))
            top.looksLikeATable = objects.first { $0.id == id }.map { MonitorPlacementCheck.seatCategory(of: $0) == "table" } ?? false
            top.greenPoints = points[id] ?? []
            return top
        }
    }

    /// Task 135: ARKit's horizontal planes now (in the scan's numbers, as every reading), every look. Each top holds
    /// the ones over its green within `searchMeters` of its box top (fix round 1, I2: `Top.holdPlanes`, so a look with
    /// no planes or a plane a little smaller changes nothing); a found top's green is then drawn only on the plane of
    /// its level where the camera has looked (`Top.liesOffItsPlanes`). Returns true when what is drawn changes; the
    /// tops it changed are in `lastPlaneCuts`.
    /// Fix round 3 (R2): how long a plane's new rectangle (or its anchor's absence) must last before the held one
    /// follows it, as the levels' `holdSeconds`.
    public static let planeHoldSeconds: TimeInterval = 2

    /// `planes` is every horizontal plane of the frame (fix round 3, R5: their anchors say which ARKit still has);
    /// `now` the time of the look (nil: changes land at once, for the tests' still pictures).
    @discardableResult
    public mutating func planesSeen(_ planes: [LevelPlane], at now: TimeInterval? = nil) -> Bool {
        lastPlaneCuts = []
        // A look with no planes at all (an old frame) changes nothing.
        guard !planes.isEmpty else { return false }
        let frameAnchors = Set(planes.compactMap(\.anchorID))
        for index in tops.indices {
            var top = tops[index]
            let own = planes.filter { plane in
                SpatialMath.isFinite(plane.center) && plane.width.isFinite && plane.depth.isFinite
                    && abs(plane.center.y - top.scanTopY) <= Self.searchMeters + 1e-5 && top.greenPoints.contains(where: plane.holds)
            }
            guard !own.isEmpty || !top.planes.isEmpty else { continue }
            let before = top
            guard top.holdPlanes(own, frameAnchors: frameAnchors, now: now) else {
                tops[index] = top
                continue
            }
            tops[index] = top
            // Fix round 1 (m5): only a found top's drawing depends on its planes.
            guard case .found = top.state, before.drawnParts != top.drawnParts else { continue }
            lastPlaneCuts.append(PlaneCut(objectID: top.objectID, leftOutBefore: before.partsOffItsPlanes, leftOut: top.partsOffItsPlanes))
        }
        return !lastPlaneCuts.isEmpty
    }

    /// Fix round 1 (m5): the tops whose drawing the last `planesSeen` changed, for the recorder.
    public private(set) var lastPlaneCuts: [PlaneCut] = []

    /// Task 135, for the recorder: how many points of the green of `objectID` its planes leave out now.
    public func partsOffItsPlanes(of objectID: UUID) -> Int {
        tops.first { $0.objectID == objectID }?.partsOffItsPlanes ?? 0
    }

    /// Review S-new-3: how far the person was, seen from above, at the last look that counted toward the wait of the
    /// top of `objectID`. For the recorder only.
    public func lookMeters(of objectID: UUID) -> Float? {
        tops.first { $0.objectID == objectID }?.lookMeters
    }

    /// Review m-new-1: how many sinks or stoves the scan found set into the top of `objectID`. For the recorder only.
    public func cutOutCount(of objectID: UUID) -> Int {
        tops.first { $0.objectID == objectID }?.cutOuts.count ?? 0
    }

    /// What is known of the top of `objectID`; `.looking` for one this doesn't follow.
    public func state(of objectID: UUID) -> State {
        tops.first { $0.objectID == objectID }?.state ?? .looking
    }

    /// Every top this follows, in the spots' order.
    public var objectIDs: [UUID] { tops.map(\.objectID) }

    /// Nothing more to look for (review S5): every top found or refused and read through, or drawn on its box. The
    /// camera screen then takes no looks for the tops, and the aim's raycast only when the guide judges the aim.
    public var isSettled: Bool { tops.allSatisfy(\.isDone) }

    /// Review S-new-2: nothing more to look for among the tops in view: each one found or refused with its points in
    /// view read through (third round SF-2), or drawn on its box. The camera screen then takes no looks for the
    /// tops, and the aim's raycast only when the guide judges the aim. A top out of view waits, and (third round
    /// m-3) so does a top seen from afar for `farLookSeconds` already.
    public func isSettled(from camera: SIMD3<Float>?, inView: (SIMD3<Float>) -> Bool) -> Bool {
        tops.allSatisfy { $0.isDone || $0.waitsForThePerson(at: camera, inView) || $0.pointToLook(inView) == nil }
    }

    /// The next look to take now, or nil while it isn't time or nothing in view is left to look at. Review S-new-2: only
    /// tops with a point in view (`inView`), and a top still looked for and a found or refused top not yet read
    /// through take turns, so a table read after the riser on it still brings the green down while another top is
    /// looked for; then no more. `camera` (in the scan's numbers) says how far the person is.
    public mutating func nextProbe(at now: TimeInterval, from camera: SIMD3<Float>? = nil,
                                   inView: (SIMD3<Float>) -> Bool = { _ in true }) -> Probe? {
        watch(at: now, from: camera, inView: inView)
        guard !tops.isEmpty, now - lastProbeAt >= Self.secondsBetweenProbes - 1e-9 else { return nil }
        // Second review S2: which points have been on the screen.
        for index in tops.indices {
            for point in tops[index].probePoints.indices where !tops[index].seenInView.contains(point) && inView(tops[index].probePoints[point]) {
                tops[index].seenInView.insert(point)
            }
        }
        let count = tops.count
        let order = (0..<count).map { (nextTop + $0) % count }
        func pick(looking: Bool) -> (index: Int, point: Int)? {
            for index in order where (tops[index].state == .looking) == looking {
                let top = tops[index]
                if top.waitsForThePerson(at: camera, inView) { continue }
                if !top.isDone, let point = top.pointToLook(inView) { return (index, point) }
                // Review S-new-3: a top on its box, up close, once a second.
                if case .onTheBox = top.state, now - top.lastBoxLookAt >= Self.boxLookSeconds - 1e-9, top.isClose(to: camera),
                   let point = top.pointInView(inView) { return (index, point) }
            }
            return nil
        }
        guard let choice = pick(looking: lookingNext) ?? pick(looking: !lookingNext) else { return nil }
        lastProbeAt = now
        nextTop = (choice.index + 1) % count
        var top = tops[choice.index]
        lookingNext = top.state != .looking
        let point = top.probePoints[choice.point]
        top.nextPoint = choice.point + 1
        top.pointLooks[choice.point] += 1
        if case .onTheBox = top.state { top.lastBoxLookAt = now }
        tops[choice.index] = top
        return Probe(objectID: top.objectID, point: point,
                     downOrigin: SIMD3(point.x, top.scanTopY + Self.searchMeters + 0.05, point.z),
                     distanceMeters: camera.map { simd_distance(SIMD2($0.x, $0.z), SIMD2(point.x, point.z)) },
                     greenDistanceMeters: top.greenDistance(from: camera), pointIndex: choice.point)
    }

    /// Third round SF-3, m-3 and m-4: every ask for a look watches the tops still looked for. A top with no point of
    /// its green on the screen within `closeMeters` (fourth round m-E) stops its wait's clock (the next close look in
    /// view starts it again); time with only far points of it on the screen adds to `farSeconds`. When the asks
    /// stopped for a while (the position wasn't confirmed) the clocks stop too.
    private mutating func watch(at now: TimeInterval, from camera: SIMD3<Float>?, inView: (SIMD3<Float>) -> Bool) {
        let gap = lastWatchAt.map { now - $0 }
        lastWatchAt = now
        let steady = gap.map { $0 >= 0 && $0 <= Self.watchGapSeconds + 1e-9 } ?? false
        for index in tops.indices where tops[index].state == .looking {
            let inSight = tops[index].pointInView(inView) != nil
            let close = tops[index].hasClosePointInView(from: camera, inView)
            if !steady || !close { tops[index].lastInViewAt = nil }
            if steady, inSight, !close, let gap { tops[index].farSeconds += gap }
        }
    }

    /// The reading a probe takes: the ray from the camera to its point while that point is in view, else the one
    /// straight down over it. `cast` runs one raycast through `Raycasting` and returns what it met.
    /// Review S-new-4: on a small green whose box lies a few cm under the real top, the camera's ray meets the real
    /// top before the green (by the height difference times the slope of the view, 5 to 15 cm) and lands off it. Then
    /// a ray to the green's point lifted to the height that ray met (it lands on the green, on the real top), and last
    /// the ray straight down over the point. At most three raycasts, the extra ones only after a miss.
    public func reading(for probe: Probe, inView: (SIMD3<Float>) -> Bool, cast: (ProbeRay) -> Hit?) -> Hit? {
        guard let top = tops.first(where: { $0.objectID == probe.objectID }) else { return nil }
        func counts(_ hit: Hit) -> Bool {
            guard let normal = hit.normal, SpatialMath.isFinite(normal), simd_length(normal) > 0 else { return false }
            return simd_normalize(normal).y >= Self.levelNormalY && top.isOver(hit.position)
        }
        var first: Hit?
        if inView(probe.point), let hit = cast(.fromTheCamera(probe.point)) {
            if counts(hit) { return hit }
            first = hit
            if abs(hit.position.y - top.scanTopY) <= Self.searchMeters, (hit.normal?.y ?? 0) >= Self.levelNormalY {
                let lifted = SIMD3(probe.point.x, hit.position.y, probe.point.z)
                if inView(lifted), let again = cast(.fromTheCamera(lifted)), counts(again) { return again }
            }
        }
        guard let down = cast(.straightDown(probe.downOrigin)) else { return first }
        if counts(down) { return down }
        // Third round SF-4: of two hits neither of which reads the top, the one straight under the green says what
        // lies under it (the glass rule), unless the camera's hit lies under the green too.
        guard let first else { return down }
        return top.liesUnderTheGreen(first.position) || !top.liesUnderTheGreen(down.position) ? first : down
    }

    /// A probe was taken: its reading, if any, counts for the tops, and the look counts toward the wait of its top.
    /// Returns true when what is drawn changes.
    @discardableResult
    public mutating func probed(_ probe: Probe, hit: Hit?, inView: Bool, at now: TimeInterval) -> Bool {
        let stateBefore = state(of: probe.objectID)
        var changed = false
        if let hit { changed = record(hit.position, normal: hit.normal, from: .probe, point: probe.pointIndex, now: now) }
        // Review m-new-3 and third round SF-4: whether this point's look went through the top to well under its green
        // (a glass top), or read the top. Kept per point, so the floor seen past an edge or through a gap counts at
        // a few points only, and a later look can undo it. Fourth round SF-A: only a hit in the point's own column
        // says what lies under it; a camera ray that met the shelf 20 cm aside says nothing about this point.
        if let index = tops.firstIndex(where: { $0.objectID == probe.objectID }), let point = probe.pointIndex,
           tops[index].probePoints.indices.contains(point), let hit,
           simd_distance(SIMD2(hit.position.x, hit.position.z), SIMD2(probe.point.x, probe.point.z)) <= Self.columnMeters + 1e-5 {
            var top = tops[index]
            let before = top.seenThrough
            if hit.position.y < top.scanTopY - Self.searchMeters, top.liesUnderTheGreen(hit.position) {
                top.seenThrough[point] = hit.position.y
            } else if top.isOver(hit.position) {
                top.seenThrough[point] = nil
            }
            if top.seenThrough != before {
                // Fourth round SF-C: what is drawn changes with the parts over the floor.
                if case .found = top.state { changed = true }
                if !top.levels.isEmpty {
                    let judgedBefore = top.state
                    (top.state, top.levels, top.stale) = judged(top, now: now)
                    Self.readAgainIfMoved(&top, from: judgedBefore)
                    changed = changed || judgedBefore != top.state
                }
            }
            tops[index] = top
        }
        changed = probeLooked(probe, inView: inView, at: now) || changed
        // Fix round 1 (I1), fix round 2 (F1): a point's first look that says something there lets its planes leave
        // the parts round it out.
        if let index = tops.firstIndex(where: { $0.objectID == probe.objectID }), let point = probe.pointIndex,
           tops[index].probePoints.indices.contains(point), !tops[index].judgedLooks.contains(point) {
            let inColumn = hit.map { simd_distance(SIMD2($0.position.x, $0.position.z), SIMD2(probe.point.x, probe.point.z)) <= Self.columnMeters + 1e-5 } ?? false
            // Fix round 3 (R1): a look from close by that had nothing in its column counts only when its ray still met
            // something (past the Tester shelf's end, the floor beyond); a ray that met nothing (a dark top) says nothing.
            let close = hit != nil && (probe.distanceMeters ?? 0) <= Self.closeMeters + 1e-5
            if inColumn || close {
                tops[index].judgedLooks.insert(point)
                if tops[index].hasPartsOffItsPlanes(near: point) { changed = true }
            }
        }
        // Third round m-5: the recorder says how far the person was when the glass rule put a top on its box too.
        if let index = tops.firstIndex(where: { $0.objectID == probe.objectID }), case .onTheBox = tops[index].state,
           stateBefore != tops[index].state {
            tops[index].lookMeters = probe.greenDistanceMeters ?? probe.distanceMeters
        }
        return changed
    }

    /// Review S5: whether the probe's point was on the screen when it was taken. A top not found after
    /// `giveUpSeconds` with its green in view is drawn on its box. Returns true when that happened now. Review S-new-3
    /// and third round SF-3: only time with the person within `closeMeters` of the nearest part of the top's green
    /// counts (a probe without a distance counts as close), so a far point of a long table doesn't stop the clock.
    /// Third round m-4: each close look in view adds the real time since the last one, as long as the top stayed in
    /// view and close in between (`watch`), so many tops in view don't slow the wait down.
    @discardableResult
    public mutating func probeLooked(_ probe: Probe, inView: Bool, at now: TimeInterval) -> Bool {
        guard let index = tops.firstIndex(where: { $0.objectID == probe.objectID }) else { return false }
        var top = tops[index]
        defer { tops[index] = top }
        guard top.state == .looking else { return false }
        let distance = probe.greenDistanceMeters ?? probe.distanceMeters
        guard inView, (distance ?? 0) <= Self.closeMeters + 1e-5 else {
            top.lastInViewAt = nil
            return false
        }
        top.lookMeters = distance
        if let last = top.lastInViewAt { top.inViewSeconds += max(now - last, 0) }
        top.lastInViewAt = now
        guard top.inViewSeconds >= Self.giveUpSeconds - 1e-9 else { return false }
        top.state = .onTheBox(y: Self.agreedAbove(top) ?? top.scanTopY)
        return true
    }

    /// Fourth round SF-A: a top that went onto its box or off it (the glass rule either way, or a live reading
    /// replacing the box) has each of its points read again, so a wrong turn is looked at again.
    private static func readAgainIfMoved(_ top: inout Top, from before: State) {
        var wasOnTheBox = false
        var isOnTheBox = false
        if case .onTheBox = before { wasOnTheBox = true }
        if case .onTheBox = top.state { isOnTheBox = true }
        guard wasOnTheBox != isOnTheBox else { return }
        top.pointLooks = Array(repeating: 0, count: top.probePoints.count)
        top.judgedLooks = []
        top.seenInView = []
    }

    /// Review S-new-4 and third round m-1: the lowest level surface the looks saw over the green above the box top,
    /// read at two places at least the top's `apartMeters` apart that agree, so the fallback is never under a real
    /// top but one thing standing on a glass top (a stack of magazines) can't lift it. Fourth round m-D: the two
    /// places come from the looks of two different probe points, so one thing read from two angles never counts
    /// twice.
    private static func agreedAbove(_ top: Top) -> Float? {
        let above = top.readings.filter { $0.source == .probe && $0.point != nil && $0.y > top.scanTopY + agreeMeters }
        return above.filter { reading in
            above.contains {
                abs($0.y - reading.y) <= agreeMeters + 1e-6 && $0.point != reading.point
                    && simd_distance($0.place, reading.place) >= top.apartMeters - 1e-5
            }
        }.map(\.y).min()
    }

    /// A live reading: where a raycast met a surface and the surface's normal. It counts for the top over whose green
    /// it lies, seen from above, within `searchMeters` of its box top (the nearest such top); a surface that isn't
    /// level, or that lies over no green, is left out. Returns true when what is drawn changes (a top found, refused,
    /// or moved by `redrawMeters` or more).
    @discardableResult
    public mutating func read(_ position: SIMD3<Float>, normal: SIMD3<Float>?, from source: Source = .probe, at now: TimeInterval? = nil) -> Bool {
        record(position, normal: normal, from: source, point: nil, now: now)
    }

    /// `read`, with the probe point whose look took it (fourth round m-D).
    private mutating func record(_ position: SIMD3<Float>, normal: SIMD3<Float>?, from source: Source, point: Int?, now: TimeInterval? = nil) -> Bool {
        guard SpatialMath.isFinite(position), let normal, SpatialMath.isFinite(normal), simd_length(normal) > 0,
              simd_normalize(normal).y >= Self.levelNormalY else { return false }
        let candidates = tops.indices.filter { tops[$0].isOver(position) }
        guard let index = candidates.min(by: { abs(position.y - tops[$0].scanTopY) < abs(position.y - tops[$1].scanTopY) }) else { return false }
        var top = tops[index]
        let place = SIMD2(position.x, position.z)
        let replaced = top.readings.filter { $0.source == source && simd_distance($0.place, place) < Self.sameSpotMeters }
        let agreesWithAnother = top.readings.contains { abs($0.y - position.y) <= Self.agreeMeters + 1e-6 && !replaced.contains($0) }
        top.readings.removeAll { $0.source == source && simd_distance($0.place, place) < Self.sameSpotMeters }
        top.readings.append(Reading(place: place, y: position.y, source: source, point: point))
        // Review of task 122: only the probes' readings set the height; the aim rests on whatever it is on (a laptop,
        // a cutting board), and most readings are the aim's.
        if source == .probe {
            top.heights.append(position.y)
            if top.heights.count > Self.keptHeights { top.heights.removeFirst(top.heights.count - Self.keptHeights) }
        }
        let kept = source == .probe ? Self.keptProbeReadings : Self.keptAimReadings
        var dropped = false
        while top.readings.filter({ $0.source == source }).count > kept,
              let oldest = top.readings.firstIndex(where: { $0.source == source }) {
            top.readings.remove(at: oldest)
            dropped = true
        }
        // Review m-new-6: the same place read again at the same height, or a new place no other reading agrees with,
        // can't change the answer, so the search for agreeing places doesn't run.
        let samePlaceAgain = replaced.count == 1 && abs(replaced[0].y - position.y) <= Self.sameHeightMeters
        // Second review of task 122: while a level's readings have moved off its held height, every reading is judged,
        // so the hold's clock runs and the level follows a change that lasts.
        let drifting = top.levels.contains { level in
            level.movingSince != nil || (Self.levelHeight(top.heights, near: level.y, held: level.y).map { abs($0 - level.y) > Self.holdMeters + 1e-6 } ?? false)
        }
        if !dropped, !drifting, samePlaceAgain || (replaced.isEmpty && !agreesWithAnother) {
            tops[index] = top
            return false
        }
        judgements += 1
        let before = top
        (top.state, top.levels, top.stale) = judged(top, now: now)
        // Fourth round m-D: a top on its box is lifted onto a real top above it as soon as two places agree, not only
        // at the moment it went onto its box.
        if case .onTheBox(let y) = top.state, let lifted = Self.agreedAbove(top), abs(lifted - y) >= Self.redrawMeters {
            top.state = .onTheBox(y: lifted)
        }
        Self.readAgainIfMoved(&top, from: before.state)
        tops[index] = top
        return before.state != top.state || (before.drawsLevelsApart || top.drawsLevelsApart)
            && (before.levels != top.levels || before.stale != top.stale)
    }

    /// Review S3: the room's position changed or was checked again. Every reading goes and every top is looked at
    /// anew, so nothing of the old position holds the green: the first group of new readings sets it. What is drawn
    /// stays until then (about a second with the green in view), so a small correction of the origin doesn't make
    /// the green blink out.
    public mutating func startAgain() {
        for index in tops.indices {
            tops[index].readings = []
            tops[index].heights = []
            tops[index].seenThrough = [:]
            // Task 135: the planes were in the numbers of the old position; the next look brings the new ones.
            tops[index].planes = []
            tops[index].pendingPlanes = []
            tops[index].stale += tops[index].levels
            tops[index].levels = []
            tops[index].pointLooks = Array(repeating: 0, count: tops[index].probePoints.count)
            tops[index].judgedLooks = []
            tops[index].seenInView = []
            tops[index].nextPoint = 0
            tops[index].inViewSeconds = 0
            tops[index].lastInViewAt = nil
            tops[index].farSeconds = 0
        }
        lastProbeAt = -.infinity
    }

    /// Review S1: where the ring, the pin, the see-through sensor and Place Here put the spot: on the green's own
    /// height once its top is drawn, else on the scan's box. Never on a single reading. Review S-new-1: on the level
    /// of the part of the green the spot lies on.
    public func spot(for target: MonitorPlacementTarget) -> SIMD3<Float> {
        var position = target.position
        guard let id = target.objectID, let top = tops.first(where: { $0.objectID == id }) else { return position }
        if let height = top.height(at: SIMD2(position.x, position.z)), !height.refused {
            position.y = height.y
        } else if let y = top.state.drawnY {
            position.y = y
        }
        return position
    }

    /// Review m-new-2 and third round SF-5: where Place Here on the spot stores the sensor, at the point found straight
    /// down under the spot. On a found top, the height of the level the spot lies on (where the ring and the
    /// see-through sensor stand), or the real surface the ray met up to 10 cm over it (fourth round m-B: a book or a
    /// riser the green lies round). While the top is still looked for, the real height the ray met when it lies within
    /// `searchMeters` of the box top and over it (nothing is drawn yet, and the box can be 9 cm off), or under it
    /// when another place of the top agrees (fourth round m-A: a desk under a box drawn too tall, never a lone shelf
    /// under glass or a bench under the box's overhang), else the box. On a top drawn on its box, the drawn height,
    /// or the real surface the ray met when that lies higher (a book on a glass top), never a shelf seen through the
    /// glass under it. The marked spot on the floor keeps the point as found.
    public func placeHere(_ point: SIMD3<Float>, on target: MonitorPlacementTarget) -> SIMD3<Float> {
        guard let id = target.objectID, let top = tops.first(where: { $0.objectID == id }) else { return point }
        let drawn = spot(for: target).y
        let inRange = SpatialMath.isFinite(point) && abs(point.y - top.scanTopY) <= Self.searchMeters + 1e-5
        // Fourth round m-B: a real surface over the drawn height (a book, a riser the green lies round) is where the
        // sensor sits.
        // Review of task 122: a reading up to `onTheTopMeters` over the level is the level, as for the sensor drawn.
        let higher = point.y > drawn + Self.onTheTopMeters
        let y: Float
        switch top.state {
        case .looking:
            // Fourth round m-A: a hit over the box as it is (the vanity's counter); one under it only when another
            // place of the top agrees with it (a desk under a box drawn too tall), never a lone shelf under glass or a
            // bench under the box's overhang.
            let place = SIMD2(point.x, point.z)
            let agreed = top.readings.contains {
                abs($0.y - point.y) <= Self.agreeMeters + 1e-6 && simd_distance($0.place, place) >= top.apartMeters - 1e-5
            }
            y = inRange && (point.y >= top.scanTopY - Self.agreeMeters || agreed) ? point.y : drawn
        case .onTheBox: y = inRange && higher ? point.y : drawn
        case .found: y = higher && point.y - drawn <= MonitorPlacementSpots.heightToleranceMeters + 1e-5 ? point.y : drawn
        case .tooLow, .tooHigh: y = drawn
        }
        return SIMD3(point.x, y, point.z)
    }

    /// Review m5: the green under the target is drawn (or the target is the marked spot on the floor, drawn at once).
    public func showsGreen(under target: MonitorPlacementTarget) -> Bool {
        guard let id = target.objectID, let top = tops.first(where: { $0.objectID == id }) else { return true }
        guard let height = top.height(at: SIMD2(target.position.x, target.position.z)) else { return false }
        return !height.refused
    }

    /// Review S-new-1: the part of the green the target lies on is too low or too high for a sensor, so the guide
    /// moves on from it.
    public func refuses(_ target: MonitorPlacementTarget) -> Bool {
        guard let id = target.objectID, let top = tops.first(where: { $0.objectID == id }) else { return false }
        if top.state.isRefused { return true }
        return top.height(at: SIMD2(target.position.x, target.position.z))?.refused ?? false
    }

    /// Task 116: the guide moves on from a target with no place for the whole sensor on its drawn green: none of its
    /// patch fits the sensor (part of it is left out past the top's real edge), or, with nothing of it drawn, its top
    /// is refused (`refuses(_:)`). A target whose green is still looked for isn't refused.
    public func refuses(_ target: MonitorPlacementTarget, shown: MonitorPlacementSpots) -> Bool {
        if MonitorPlacementTarget.footing(of: target, in: shown) != nil { return false }
        // Review S4: not while the top's points are still looked at; the green can grow back. Second review S2: the
        // points that have been on the screen, so a far end never seen doesn't keep the guide waiting.
        if let id = target.objectID, let top = tops.first(where: { $0.objectID == id }) {
            guard top.seenPointsLooked else { return refuses(target) }
            if top.state.drawnY != nil { return true }
        }
        if let index = target.patchIndex, shown.patches.indices.contains(index), !shown.patches[index].rectangles.isEmpty { return true }
        return refuses(target)
    }

    /// Review S5: a point over the green of a top drawn on its box (no real surface found), put on the height that green
    /// is drawn at, so the aim on the real surface there is judged on the green it sees under it. Nil anywhere else.
    public func onItsBox(_ point: SIMD3<Float>) -> SIMD3<Float>? {
        guard SpatialMath.isFinite(point),
              let top = tops.first(where: { if case .onTheBox = $0.state { return $0.isOver(point) } else { return false } }),
              let y = top.state.drawnY else { return nil }
        return SIMD3(point.x, y, point.z)
    }

    /// The spots as the camera draws them: a patch whose top is found is lifted onto its live top (its rectangles, its
    /// points, its outline); one still looked for or refused keeps its place in the list (the guide's targets count on
    /// it) with nothing to draw or aim at. The marked spot on a top is lifted or hidden the same way; the one on the
    /// floor stays as it is. Review S2: only tops still looked for count as green waiting to show.
    public func shown(_ spots: MonitorPlacementSpots) -> MonitorPlacementSpots {
        var waiting = 0
        let patches = spots.patches.map { patch -> MonitorPlacementPatch in
            let state = state(of: patch.objectID)
            guard let y = state.drawnY else {
                if state == .looking { waiting += 1 }
                var empty = patch
                empty.rectangles = []
                empty.outline = []
                return empty
            }
            if let top = tops.first(where: { $0.objectID == patch.objectID }), top.drawsLevelsApart {
                return Self.split(patch, on: top, topY: y)
            }
            return patch.lifted(by: y - patch.topY)
        }
        var fallback = spots.fallback
        if let marked = spots.fallback, let id = marked.objectID {
            let state = state(of: id)
            if let y = state.drawnY {
                fallback = marked.lifted(by: y - marked.position.y)
            } else {
                if state == .looking { waiting += 1 }
                fallback = nil
            }
        }
        return MonitorPlacementSpots(patches: patches, fallback: fallback, waitingForTheirTop: waiting)
    }

    /// Review M1 and S-new-1: the groups of readings that agree at enough places far enough apart, sorted into the top's
    /// real levels and the things standing on them, with whether each level suits a sensor. What was known stays while
    /// no group qualifies.
    private func judged(_ top: Top, now: TimeInterval? = nil) -> (State, [Level], [Level]) {
        let groups = agreeingGroups(top)
        var candidates: [Level] = []
        for group in groups {
            // Review M1 and m-new-1: the basin of a sink set into the top, or a stove's burners.
            if !top.cutOuts.isEmpty, group.places.allSatisfy({ place in top.cutOuts.contains { $0.isNear(place, margin: Self.cutOutMarginMeters) } }) {
                let somethingHigher = groups.contains { $0.y > group.y + Self.agreeMeters }
                if somethingHigher || (group.y < top.scanTopY - Self.agreeMeters && !top.greenIsAllByACutOut) { continue }
            }
            // Two groups closer than this are one level read a little apart.
            if let index = candidates.lastIndex(where: { group.y - $0.y <= Self.sameLevelMeters }) {
                candidates[index].places += group.places
                candidates[index].probePlaces += group.probePlaces
                continue
            }
            candidates.append(Level(y: group.y, places: group.places, probePlaces: group.probePlaces))
        }
        // Third round SF-1: holes are decided first, whatever the box top says, so a basin the scan missed under a box
        // drawn low never takes the counter round it away. Review m-new-1 and third round m-2: a small lower level a
        // higher one lies round on two opposite sides is a hole in the top; a desk between two risers spans more.
        let all = candidates
        candidates.removeAll { lower in
            all.contains { $0.y > lower.y && Self.isAHole(lower.places, in: $0.places, axes: top.axes) }
        }
        // Then the things standing on a lower level: the lower level lies round it on two opposite sides, or, for a
        // small thing only (a riser, books), the lower level lies nearer the box top. A bar, a desk or a counter
        // spans more, so a box drawn low never removes it: a level kept wrongly puts the green on a real surface, a
        // level dropped would put it inside the furniture.
        var levels: [Level] = []
        for candidate in candidates {
            let standsOnALowerLevel = levels.contains { lower in
                Self.isSurrounded(candidate.places, by: lower.places, axes: top.axes)
                    || Self.span(candidate.places, axes: top.axes) < Self.smallThingMeters
                    && abs(lower.y - top.scanTopY) < abs(candidate.y - top.scanTopY)
            }
            if !standsOnALowerLevel { levels.append(candidate) }
        }
        guard !levels.isEmpty else { return (top.state, top.levels, top.stale) }
        // Task 122 (the owner, build 101: "the box is too high above the countertop"): the LiDAR reads one top a few
        // centimetres higher or lower from one look to the next, and a new look reads the same places again, so the
        // lowest group that agreed jumped between the two and the green and the sensor hopped with it. A level's
        // height comes from the newest probe readings within `sameLevelMeters` of it (`levelHeight`).
        for index in levels.indices {
            if let y = Self.levelHeight(top.heights, near: levels[index].y) { levels[index].y = y }
        }
        // (Each level is then held where it was, below, with its median taken toward the held height.)
        // Second review of task 122: the drawn height is held (`holdMeters`, `holdSeconds`).
        let before = top.levels + top.stale
        for index in levels.indices {
            var fresh = levels[index].y
            if let kept = before.filter({ abs($0.y - fresh) <= Self.sameLevelMeters + 1e-6 }).min(by: { abs($0.y - fresh) < abs($1.y - fresh) }) {
                // The median taken toward the held height where the middle two readings leave a choice.
                fresh = Self.levelHeight(top.heights, near: kept.y, held: kept.y) ?? fresh
                if abs(fresh - kept.y) <= Self.holdMeters + 1e-6 {
                    levels[index].y = kept.y
                } else if let now {
                    let since = kept.movingSince ?? now
                    if now - since < Self.holdSeconds - 1e-9 {
                        levels[index].y = kept.y
                        levels[index].movingSince = since
                    }
                }
            }
            levels[index].refusal = refusal(levels[index].y)
        }
        // A level of the old position stays until a new level is read near it.
        let stale = top.stale.filter { old in
            !levels.contains { level in level.places.contains { place in old.places.contains { simd_distance($0, place) < Self.apartMeters } } }
        }
        // Review m-new-3 and third round SF-4: a glass table over a shelf. The levels stay, so a later look that
        // reads the top undoes it.
        if top.looksLikeATable, Self.seesThroughTheGreen(top, levels: levels), levels.allSatisfy({ $0.y <= top.scanTopY - Self.glassMeters }) {
            return (.onTheBox(y: Self.agreedAbove(top) ?? top.scanTopY), levels, stale)
        }
        let allowed = levels.filter { $0.refusal == nil }
        let main = (allowed.isEmpty ? levels : allowed).min { abs($0.y - top.scanTopY) < abs($1.y - top.scanTopY) }!
        return (main.refusal ?? .found(y: main.y), levels, stale)
    }

    /// Second review of task 122: the height of a level read near `y`: the median of the probe readings within
    /// `sameLevelMeters` of it. With the LiDAR's two readings of one top 2 to 4 cm apart the median lies between them or
    /// by one, 1 to 2 cm off the middle at worst; the hold keeps it from hopping (`holdMeters`). Nil with fewer than
    /// `placesToAgree`.
    /// With an even count the median is the middle two readings' mean, or with `held` whichever of the two readings
    /// and their mean lies nearest it, so a count that changes by one never moves it between the LiDAR's two readings.
    static func levelHeight(_ heights: [Float], near y: Float, held: Float? = nil) -> Float? {
        let near = heights.filter { abs($0 - y) <= sameLevelMeters + 1e-6 }.sorted()
        guard near.count >= placesToAgree else { return nil }
        let middle = near.count / 2
        guard near.count % 2 == 0 else { return near[middle] }
        let choices = [near[middle - 1], (near[middle - 1] + near[middle]) / 2, near[middle]]
        guard let held else { return choices[1] }
        return choices.min { abs($0 - held) < abs($1 - held) }
    }

    /// Third round SF-4: the looks went through to well under the green, straight under it and at heights that agree,
    /// at `seenThroughShare` of the top's points and at least `seenThroughLooks`.
    private static func seesThroughTheGreen(_ top: Top, levels: [Level]) -> Bool {
        let needed = max(seenThroughLooks, Int((Float(top.probePoints.count) * seenThroughShare).rounded(.up)))
        let heights = top.seenThrough.values.sorted()
        guard heights.count >= needed else { return false }
        let agree = heights.indices.contains { start in
            heights[start...].prefix(while: { $0 - heights[start] <= agreeMeters + 1e-6 }).count >= needed
        }
        // Fourth round SF-C: where the floor shows, the level lies beside it on one side at most, as round a shelf
        // under part of a glass top. The empty corner of an L-shaped desk has the desk on two sides, a gap between two
        // desks has them on two opposite sides: no glass there, and the green nearest those points isn't drawn.
        let through = top.seenThrough.keys.compactMap { top.probePoints.indices.contains($0) ? top.probePoints[$0] : nil }
            .map { SIMD2($0.x, $0.z) }
        return agree && sidesBeside(through, by: levels.flatMap(\.places), axes: top.axes) <= 1
    }

    /// Fourth round SF-C: on how many of its four sides, along the top's x and z, readings of `outer` lie beside the
    /// block of `inner`.
    static func sidesBeside(_ inner: [SIMD2<Float>], by outer: [SIMD2<Float>], axes: [SIMD2<Float>]) -> Int {
        guard !inner.isEmpty, axes.count == 2 else { return 0 }
        var sides = 0
        for (index, axis) in axes.enumerated() {
            let across = axes[1 - index]
            let along = inner.map { simd_dot($0, axis) }
            let side = inner.map { simd_dot($0, across) }
            let beside = (side.min()! - roundMarginMeters)...(side.max()! + roundMarginMeters)
            let outside = outer.filter { beside.contains(simd_dot($0, across)) }.map { simd_dot($0, axis) }
            if outside.contains(where: { $0 < along.min()! - sameSpotMeters }) { sides += 1 }
            if outside.contains(where: { $0 > along.max()! + sameSpotMeters }) { sides += 1 }
        }
        return sides
    }

    /// Too low or too high for a sensor, judged to the millimetre as `MonitorPlacementSpots.reachableTops` judges the box.
    private func refusal(_ y: Float) -> State? {
        guard let floorY else { return nil }
        let height = ((y - floorY) * 1000).rounded() / 1000
        if height < Float(MonitorPlacementCheck.headHeightMeters.lowerBound) { return .tooLow(y: y) }
        if height > MonitorPlacementSpots.highestTopMeters { return .tooHigh(y: y) }
        return nil
    }

    private struct Group {
        var y: Float
        var places: [SIMD2<Float>]
        var probePlaces: [SIMD2<Float>] = []
    }

    /// Every group of readings within `agreeMeters` of each other that qualifies, from the bottom up, none sharing a
    /// reading.
    private func agreeingGroups(_ top: Top) -> [Group] {
        let sorted = top.readings.sorted { $0.y < $1.y }
        var groups: [Group] = []
        var start = 0
        while start < sorted.count {
            var end = start
            while end + 1 < sorted.count, sorted[end + 1].y - sorted[start].y <= Self.agreeMeters + 1e-6 { end += 1 }
            let window = Array(sorted[start...end])
            guard qualifies(window, of: top) else {
                start += 1
                continue
            }
            let heights = window.map(\.y)
            let half = heights.count / 2
            let middle = heights.count % 2 == 1 ? heights[half] : (heights[half - 1] + heights[half]) / 2
            groups.append(Group(y: middle, places: window.map(\.place), probePlaces: window.filter { $0.source == .probe }.map(\.place)))
            start = end + 1
        }
        return groups
    }

    /// Third round SF-1: how far the places reach along the top's x or its z, whichever is more.
    static func span(_ places: [SIMD2<Float>], axes: [SIMD2<Float>]) -> Float {
        guard !places.isEmpty else { return 0 }
        return axes.map { axis in
            let along = places.map { simd_dot($0, axis) }
            return along.max()! - along.min()!
        }.max() ?? 0
    }

    /// Fourth round SF-B: `inner` is a hole in `outer` (a basin the scan missed): `outer` lies round it on two
    /// opposite sides along one of the top's axes, and also beside it on a third side or reaching well past it
    /// (`holeShare`). A desk strip between two risers at its ends is neither.
    static func isAHole(_ inner: [SIMD2<Float>], in outer: [SIMD2<Float>], axes: [SIMD2<Float>]) -> Bool {
        guard !inner.isEmpty, !outer.isEmpty, axes.count == 2 else { return false }
        for (index, axis) in axes.enumerated() where isSurrounded(inner, by: outer, along: axis, across: axes[1 - index]) {
            let across = axes[1 - index]
            let along = inner.map { simd_dot($0, axis) }
            let side = inner.map { simd_dot($0, across) }
            let thirdSide = outer.contains { place in
                let a = simd_dot(place, axis)
                let s = simd_dot(place, across)
                return a >= along.min()! - sameSpotMeters && a <= along.max()! + sameSpotMeters
                    && (s > side.max()! + sameSpotMeters || s < side.min()! - sameSpotMeters)
            }
            let outerAlong = outer.map { simd_dot($0, axis) }
            let reach = along.max()! - along.min()!
            let outerReach = outerAlong.max()! - outerAlong.min()!
            if thirdSide || reach < holeShare * outerReach { return true }
        }
        return false
    }

    /// Review S-new-1: readings of `outer` lie round `inner` on two opposite sides, along the top's x or its z, beside
    /// `inner` (within its span across, `roundMarginMeters` wider).
    static func isSurrounded(_ inner: [SIMD2<Float>], by outer: [SIMD2<Float>], axes: [SIMD2<Float>]) -> Bool {
        guard !inner.isEmpty, !outer.isEmpty, axes.count == 2 else { return false }
        return axes.indices.contains { isSurrounded(inner, by: outer, along: axes[$0], across: axes[1 - $0]) }
    }

    private static func isSurrounded(_ inner: [SIMD2<Float>], by outer: [SIMD2<Float>], along axis: SIMD2<Float>,
                                     across: SIMD2<Float>) -> Bool {
        let along = inner.map { simd_dot($0, axis) }
        let side = inner.map { simd_dot($0, across) }
        let low = along.min()! - sameSpotMeters
        let high = along.max()! + sameSpotMeters
        let beside = (side.min()! - roundMarginMeters)...(side.max()! + roundMarginMeters)
        let outside = outer.filter { beside.contains(simd_dot($0, across)) }.map { simd_dot($0, axis) }
        return outside.contains(where: { $0 < low }) && outside.contains(where: { $0 > high })
    }

    /// Review S-new-1: a patch over two or more levels, each grid cell on the level read nearest to it (cells on a
    /// refused level not drawn). Its rectangles are rows of cells and its outline is made again per level.
    private static func split(_ patch: MonitorPlacementPatch, on top: Top, topY: Float) -> MonitorPlacementPatch {
        guard let first = patch.rectangles.first, !patch.points.isEmpty else { return patch.lifted(by: topY - patch.topY) }
        let matrix = first.transform.simdMatrix
        guard abs(matrix.determinant) > 1e-9 else { return patch.lifted(by: topY - patch.topY) }
        let inverse = matrix.inverse
        let locals = patch.points.map { inverse * SIMD4<Float>($0, 1) }
        func step(_ values: [Float], otherwise: Float) -> Float {
            let sorted = Set(values.map { ($0 * 10_000).rounded() / 10_000 }).sorted()
            return zip(sorted, sorted.dropFirst()).map { $1 - $0 }.filter { $0 > 1e-3 }.min() ?? otherwise
        }
        let cellX = step(locals.map(\.x), otherwise: first.width)
        let cellZ = step(locals.map(\.z), otherwise: first.depth)
        let minX = locals.map(\.x).min()!
        let minZ = locals.map(\.z).min()!
        func world(_ x: Float, _ z: Float, y: Float) -> SIMD3<Float> {
            let point = matrix * SIMD4<Float>(x, 0, z, 1)
            return SIMD3(point.x, y, point.z)
        }
        var cellsByHeight: [Float: Set<MonitorSpotOutline.Cell>] = [:]
        var points: [SIMD3<Float>] = []
        for (point, local) in zip(patch.points, locals) {
            guard let height = top.height(at: SIMD2(point.x, point.z)), !height.refused else { continue }
            let cell = MonitorSpotOutline.Cell(column: Int(((local.x - minX) / cellX).rounded()), row: Int(((local.z - minZ) / cellZ).rounded()))
            cellsByHeight[height.y, default: []].insert(cell)
            points.append(SIMD3(point.x, height.y, point.z))
        }
        var split = patch
        split.topY = topY
        split.points = points
        split.rectangles = []
        split.outline = []
        for (y, cells) in cellsByHeight.sorted(by: { $0.key < $1.key }) {
            for row in Set(cells.map(\.row)).sorted() {
                let columns = cells.filter { $0.row == row }.map(\.column).sorted()
                var runStart = 0
                for index in columns.indices where index == columns.count - 1 || columns[index + 1] != columns[index] + 1 {
                    let from = columns[runStart]
                    let to = columns[index]
                    runStart = index + 1
                    var placed = matrix
                    let middle = world(minX + Float(from + to) / 2 * cellX, minZ + Float(row) * cellZ, y: y)
                    placed.columns.3 = SIMD4(middle, 1)
                    guard let transform = try? SpatialTransform(validating: placed) else { continue }
                    split.rectangles.append(MonitorPlacementPatch.Rectangle(transform: transform, width: Float(to - from + 1) * cellX, depth: cellZ))
                }
            }
            split.outline += MonitorSpotOutline.loops(of: cells).map { loop in
                loop.map { world(minX + (Float($0.x) - 0.5) * cellX, minZ + (Float($0.y) - 0.5) * cellZ, y: y) }
            }
        }
        // Review M1 of task 116: cut at the line 5 cm in from the top's edge, as the scan's green was.
        if let inset = patch.inset { split = split.cut(at: inset) }
        return split
    }

    private func qualifies(_ group: [Reading], of top: Top) -> Bool {
        guard group.count >= Self.placesToAgree else { return false }
        // The aim alone can't find a top; once found, the aim on the table round a riser may bring it down.
        var isFound = false
        if case .found = top.state { isFound = true }
        guard isFound || group.contains(where: { $0.source == .probe }) else { return false }
        return Self.hasPlacesApart(group.map(\.place), apart: top.apartMeters, count: Self.placesToAgree)
    }

    /// `count` of the places lie at least `apart` from each other.
    static func hasPlacesApart(_ places: [SIMD2<Float>], apart: Float, count: Int) -> Bool {
        var chosen: [SIMD2<Float>] = []
        func search(from start: Int) -> Bool {
            if chosen.count == count { return true }
            guard start < places.count else { return false }
            for index in start..<places.count where chosen.allSatisfy({ simd_distance($0, places[index]) >= apart - 1e-5 }) {
                chosen.append(places[index])
                if search(from: index + 1) { return true }
                chosen.removeLast()
            }
            return false
        }
        return search(from: 0)
    }

    /// How far apart the agreeing places of a top must lie: `apartMeters`, or on a green too small for that, a little
    /// less than its own probe points are.
    static func apartMeters(for points: [SIMD3<Float>]) -> Float {
        let places = points.map { SIMD2($0.x, $0.z) }
        var best: Float = 0
        for a in places.indices {
            for b in places.indices where b > a {
                for c in places.indices where c > b {
                    best = max(best, min(simd_distance(places[a], places[b]), simd_distance(places[a], places[c]),
                                         simd_distance(places[b], places[c])))
                }
            }
        }
        return max(min(apartMeters, best * 0.9), sameSpotMeters)
    }

    /// Nine points over a rectangle: its corners and the middles of its sides 2 cm in from its edge, and its middle.
    static func grid(on rectangle: MonitorPlacementPatch.Rectangle) -> [SIMD3<Float>] {
        let matrix = rectangle.transform.simdMatrix
        let halfX = max(rectangle.width / 2 - 0.02, 0)
        let halfZ = max(rectangle.depth / 2 - 0.02, 0)
        return [-1, 0, 1].flatMap { a in [-1, 0, 1].map { b -> SIMD3<Float> in
            let world = matrix * SIMD4<Float>(Float(a) * halfX, 0, Float(b) * halfZ, 1)
            return SIMD3(world.x, world.y, world.z)
        } }
    }

    /// Task 116: the convex outline round `places`, seen from above, counterclockwise; fewer than three corners when
    /// they lie on a line.
    static func convexOutline(_ places: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let sorted = places.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count >= 3 else { return sorted }
        func cross(_ o: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower: [SIMD2<Float>] = []
        for point in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], point) <= 1e-7 { lower.removeLast() }
            lower.append(point)
        }
        var upper: [SIMD2<Float>] = []
        for point in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], point) <= 1e-7 { upper.removeLast() }
            upper.append(point)
        }
        let outline = Array(lower.dropLast() + upper.dropLast())
        // On a line: no outline with an inside.
        guard outline.count >= 3 else { return [] }
        return outline
    }

    /// Task 116: how far `place` lies inside a counterclockwise convex outline (negative outside). Review S4: with
    /// `facing`, only the sides that a place of `facing` lies beyond count (the sides toward what was seen through);
    /// infinite when none does.
    static func inside(_ place: SIMD2<Float>, outline: [SIMD2<Float>], facing: [SIMD2<Float>]? = nil) -> Float {
        var nearest = Float.infinity
        for index in outline.indices {
            let a = outline[index], b = outline[(index + 1) % outline.count]
            let edge = b - a
            let length = simd_length(edge)
            guard length > 1e-6 else { continue }
            // Left of a counterclockwise edge is inside.
            func signed(_ point: SIMD2<Float>) -> Float { (edge.x * (point.y - a.y) - edge.y * (point.x - a.x)) / length }
            if let facing, !facing.contains(where: { signed($0) < 0 }) { continue }
            nearest = min(nearest, signed(place))
        }
        return nearest
    }

    /// Up to `count` points spread over `points`: the one nearest their middle first, then each time the one farthest
    /// from those chosen.
    static func spread(_ points: [SIMD3<Float>], count: Int) -> [SIMD3<Float>] {
        guard !points.isEmpty, count > 0 else { return [] }
        let middle = points.reduce(SIMD3<Float>(repeating: 0), +) / Float(points.count)
        var chosen = [points.min { simd_distance($0, middle) < simd_distance($1, middle) }!]
        while chosen.count < min(count, points.count) {
            let next = points.max { a, b in
                chosen.map { simd_distance($0, a) }.min()! < chosen.map { simd_distance($0, b) }.min()!
            }!
            guard chosen.map({ simd_distance($0, next) }).min()! > 1e-4 else { break }
            chosen.append(next)
        }
        return chosen
    }
}

extension MonitorPlacementPatch {
    /// The same patch `dy` higher.
    func lifted(by dy: Float) -> MonitorPlacementPatch {
        guard dy != 0 else { return self }
        var patch = self
        let up = SIMD3<Float>(0, dy, 0)
        patch.topY += dy
        patch.rectangles = rectangles.map { $0.lifted(by: dy) }
        patch.points = points.map { $0 + up }
        patch.outline = outline.map { $0.map { $0 + up } }
        return patch
    }
}

extension MonitorPlacementPatch.Rectangle {
    func lifted(by dy: Float) -> MonitorPlacementPatch.Rectangle {
        var matrix = transform.simdMatrix
        matrix.columns.3.y += dy
        guard let lifted = try? SpatialTransform(validating: matrix) else { return self }
        var rectangle = self
        rectangle.transform = lifted
        return rectangle
    }
}

extension MonitorPlacementSpots.Fallback {
    func lifted(by dy: Float) -> MonitorPlacementSpots.Fallback {
        guard dy != 0 else { return self }
        var fallback = self
        fallback.position.y += dy
        fallback.rectangle = rectangle.lifted(by: dy)
        return fallback
    }
}

/// Task 135, fix round 3 (R2, R5): a held plane's change waiting to land (`Top.holdPlanes`): its new rectangle, or nil
/// for its anchor gone from the frame, and since when.
struct PendingPlane: Equatable, Sendable {
    var plane: LevelPlane?
    var since: TimeInterval
}

/// Task 135, fix round 3 (R3): which refused spots' green is left undrawn (`MonitorPlacementSpots.hiding`): a spot
/// refused for `hideAfterSeconds` on end. A spot allowed again shows at once.
public struct RefusedGreenHold: Equatable, Sendable {
    public static let hideAfterSeconds: TimeInterval = 1
    private var refusedSince: [Int: TimeInterval] = [:]

    public init() {}

    public mutating func hidden(refused: Set<Int>, now: TimeInterval) -> Set<Int> {
        refusedSince = refusedSince.filter { refused.contains($0.key) }
        for index in refused where refusedSince[index] == nil { refusedSince[index] = now }
        return Set(refusedSince.filter { now - $0.value >= Self.hideAfterSeconds - 1e-9 }.keys)
    }
}
