import simd

/// A piece of a scanned wall's foot on the floor, seen from above (world X and Z).
struct PlacementWallFoot: Sendable {
    let a: SIMD2<Float>
    let b: SIMD2<Float>

    init(a: SIMD2<Float>, b: SIMD2<Float>) {
        self.a = a
        self.b = b
    }

    /// Review 1 of task 143, M1: a wall whose top is lower than this above the floor (a kitchen bar wall, a stair wall)
    /// leaves the air free above it and is no wall for the way air goes.
    static let lowestBlockingTopMeters: Float = 1.5
    /// Review 1, I1: a door, an opening or an open window whose middle lies this close to a wall's line, and runs along
    /// it, opens the wall where it lies (`SensorSpotGuideConstants.doorOnWallMeters`, the CO2 guide's rule).
    static let openingOnWallMeters: Float = 0.2
    /// How far out from the wall, each way, a gap's sides are checked to lie inside the room.
    static let insideCheckMeters: Float = 0.15

    /// The feet of the walls air can't pass, in pieces. RoomPlan sets a door, a window or an opening inside its wall and
    /// the wall's rectangle runs across it, so each is cut out of the wall it lies in: an opening and every door (a
    /// closed door gets opened, as principle 5 has it), and a window that is open. Low walls are left out.
    ///
    /// Review 2, M2: a gap is cut only where the room lies on both sides of the wall (`isInside` a step out each way):
    /// a door between two parts of the room. A door in an outer wall leads out, and the way never leaves through one
    /// door and comes back through another.
    static func airWalls(wallCorners: [[SIMD3<Float>]], openings: [PlacementLabeledOpening], floorY: Float, isInside: (SIMD3<Float>) -> Bool) -> [PlacementWallFoot] {
        let gaps: [(center: SIMD2<Float>, along: SIMD2<Float>, half: Float)] = openings.compactMap { opening in
            guard opening.kind == .opening || opening.kind == .door || (opening.kind == .window && opening.isOpen == true),
                  let foot = Self.foot(of: opening.corners) else { return nil }
            let corners = opening.corners
            let center = corners.reduce(SIMD3<Float>(repeating: 0), +) / Float(corners.count)
            let length = simd_distance(foot.0, foot.1)
            return (SIMD2(center.x, center.z), (foot.1 - foot.0) / length, length / 2)
        }
        var pieces: [PlacementWallFoot] = []
        for corners in wallCorners {
            guard let foot = Self.foot(of: corners), let top = corners.map(\.y).max(), top - floorY >= lowestBlockingTopMeters else { continue }
            let length = simd_distance(foot.0, foot.1)
            let along = (foot.1 - foot.0) / length
            var cuts: [ClosedRange<Float>] = []
            for gap in gaps {
                let offset = gap.center - foot.0
                let t = simd_dot(offset, along)
                let away = abs(offset.x * along.y - offset.y * along.x)
                guard away <= openingOnWallMeters, abs(simd_dot(gap.along, along)) > 0.7, t >= -gap.half, t <= length + gap.half else { continue }
                let onTheWall = foot.0 + along * min(max(t, 0), length)
                let across = SIMD2(-along.y, along.x) * insideCheckMeters
                guard [onTheWall + across, onTheWall - across].allSatisfy({ isInside(SIMD3($0.x, floorY, $0.y)) }) else { continue }
                cuts.append(max(0, t - gap.half)...min(length, t + gap.half))
            }
            var start: Float = 0
            for cut in cuts.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                if cut.lowerBound > start { pieces.append(PlacementWallFoot(a: foot.0 + along * start, b: foot.0 + along * cut.lowerBound)) }
                start = max(start, cut.upperBound)
            }
            if start < length { pieces.append(PlacementWallFoot(a: foot.0 + along * start, b: foot.1)) }
        }
        return pieces.filter { simd_distance($0.a, $0.b) > 1e-3 }
    }

    /// The two lowest corners of a rectangle; nil for one with a bad corner or no length.
    private static func foot(of corners: [SIMD3<Float>]) -> (SIMD2<Float>, SIMD2<Float>)? {
        let finite = corners.filter(SpatialMath.isFinite)
        guard finite.count == 4 else { return nil }
        let foot = finite.sorted { $0.y < $1.y }.prefix(2).map { SIMD2($0.x, $0.z) }
        guard simd_distance(foot[0], foot[1]) > 1e-4 else { return nil }
        return (foot[0], foot[1])
    }

    func distance(to point: SIMD2<Float>) -> Float {
        PlacementFootprint.segmentDistance(point, a, b)
    }

    /// True when the segment from `p` to `q` crosses this foot (touching an end is no crossing).
    func isCrossed(from p: SIMD2<Float>, to q: SIMD2<Float>) -> Bool {
        func side(_ o: SIMD2<Float>, _ e: SIMD2<Float>, _ c: SIMD2<Float>) -> Float {
            (e.x - o.x) * (c.y - o.y) - (e.y - o.y) * (c.x - o.x)
        }
        let d1 = side(a, b, p), d2 = side(a, b, q), d3 = side(p, q, a), d4 = side(p, q, b)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }
}

/// Task 143 (store audit pass 12): how far the air goes between a vent and a spot. Straight when no wall stands
/// between them; otherwise round the walls' ends, the shortest way that stays inside the room; or not at all when the
/// walls close the spot's part of the room off from the vent. Air goes round furniture (task 68), so only walls count
/// here (`PlacementWallFoot.airWalls`: doors, openings and open windows are gaps, low walls aren't walls); the supply
/// stream rule still traces furniture on its straight line (`PlacementGeometry.lineFromSupply`).
///
/// The way starts just in front of the vent's own walls (review 1, I2 and M3): every wall within `ownWallMeters` of the
/// vent is its own, and the start is moved `startInFrontMeters` in front of each, on the room's side (the side inside
/// the walls; for a partition, the vent's own side). So a vent saved a little behind its wall still reaches the room,
/// and a vent on one face of a partition doesn't reach straight through it.
///
/// The way round is searched seen from above, through a point just past each end of each wall piece
/// (`cornerStepMeters` on along the wall, inside the walls, `cornerClearanceMeters` from every wall), so a partition's
/// free end, a doorway or the inner corner of an L-shaped room is gone round and a corner where two walls meet is not
/// slipped through; a gap narrower than about 25 cm counts as closed. The height between the vent and the intake is
/// added at the end, as if the way ran at a steady slope.
struct PlacementAirWay: Sendable {
    enum Result: Equatable, Sendable {
        /// Nothing between: the straight distance.
        case straight(meters: Float)
        /// Round a wall: the length of the way round.
        case aroundAWall(meters: Float)
        /// No way round inside the room.
        case closedOff
    }

    /// Walls this close to the vent are its own (the one it sits on, the two of its corner).
    static let ownWallMeters: Float = 0.3
    static let startInFrontMeters: Float = 0.15
    static let cornerStepMeters: Float = 0.15
    static let cornerClearanceMeters: Float = 0.1
    /// Past this many wall pieces (a corrupt file, nothing RoomPlan scans) the way round isn't searched and the straight
    /// distance is used, as before task 143. The search costs about the square of the walls' ends times the walls.
    static let maximumWallsForAWayRound = 64

    let vent: SIMD3<Float>
    /// Where the way starts, seen from above: the vent moved in front of its own walls.
    private let start: SIMD2<Float>
    private let walls: [PlacementWallFoot]
    private let nodes: [SIMD2<Float>]
    /// The length of the shortest way from the start to each node, seen from above; infinity when none.
    private let reach: [Float]
    private let searched: Bool
    /// The wall crossings the search tried, for the work bound of the performance test.
    let searchTests: Int

    /// `searchesTheWayRound` false builds only the straight test (`isStraight(to:)`), for the facing.
    init(vent: SIMD3<Float>, room: PlacementGeometry, searchesTheWayRound: Bool = true) {
        self.vent = vent
        let flat = SIMD2(vent.x, vent.z)
        let every = room.wallFeet
        walls = every
        var from = flat
        for own in every.filter({ $0.distance(to: flat) <= Self.ownWallMeters }).sorted(by: { $0.distance(to: flat) < $1.distance(to: flat) }) {
            from = Self.inFront(of: own, from: from, original: flat, room: room)
        }
        start = from
        searched = searchesTheWayRound && every.count <= Self.maximumWallsForAWayRound
        guard searched, !every.isEmpty else {
            nodes = []
            reach = []
            searchTests = 0
            return
        }
        var tests = 0
        var ends: [SIMD2<Float>] = []
        for wall in every {
            let along = simd_normalize(wall.b - wall.a)
            for end in [wall.a - along * Self.cornerStepMeters, wall.b + along * Self.cornerStepMeters] {
                tests += every.count
                guard room.isInsideWalls(SIMD3(end.x, room.floorY, end.y)),
                      every.allSatisfy({ $0.distance(to: end) >= Self.cornerClearanceMeters }) else { continue }
                ends.append(end)
            }
        }
        // Dijkstra over the few nodes.
        var lengths = ends.map { node in Self.isClear(from, node, walls: every) ? simd_distance(from, node) : Float.infinity }
        tests += ends.count * every.count
        var done = [Bool](repeating: false, count: ends.count)
        while let next = ends.indices.filter({ !done[$0] && lengths[$0].isFinite }).min(by: { lengths[$0] < lengths[$1] }) {
            done[next] = true
            for other in ends.indices where !done[other] {
                let through = lengths[next] + simd_distance(ends[next], ends[other])
                guard through < lengths[other] else { continue }
                tests += every.count
                if Self.isClear(ends[next], ends[other], walls: every) { lengths[other] = through }
            }
        }
        nodes = ends
        reach = lengths
        searchTests = tests
    }

    /// No wall stands between the vent and `point`.
    func isStraight(to point: SIMD3<Float>) -> Bool {
        Self.isClear(start, SIMD2(point.x, point.z), walls: walls)
    }

    /// The way to `point`. `tests` counts the wall crossings tried, for the work bound of the performance test.
    func way(to point: SIMD3<Float>, tests: inout Int) -> Result {
        let straight = simd_distance(vent, point)
        let flat = SIMD2(point.x, point.z)
        tests += walls.count
        guard searched, !Self.isClear(start, flat, walls: walls) else { return .straight(meters: straight) }
        var best = Float.infinity
        for index in nodes.indices where reach[index].isFinite {
            let total = reach[index] + simd_distance(nodes[index], flat)
            guard total < best else { continue }
            tests += walls.count
            if Self.isClear(nodes[index], flat, walls: walls) { best = total }
        }
        guard best.isFinite else { return .closedOff }
        // From the vent itself to where the way starts, then round.
        let flatLength = best + simd_distance(SIMD2(vent.x, vent.z), start)
        let rise = point.y - vent.y
        return .aroundAWall(meters: (flatLength * flatLength + rise * rise).squareRoot())
    }

    /// `point` moved to `startInFrontMeters` in front of `wall` on the room's side: the side whose point just in front lies
    /// inside the walls, or, when both or neither do (a partition, a room with no outline), the side `original` is on.
    private static func inFront(of wall: PlacementWallFoot, from point: SIMD2<Float>, original: SIMD2<Float>, room: PlacementGeometry) -> SIMD2<Float> {
        let edge = wall.b - wall.a
        let lengthSquared = simd_length_squared(edge)
        guard lengthSquared > 0 else { return point }
        let share = min(max(simd_dot(point - wall.a, edge) / lengthSquared, 0), 1)
        let foot = wall.a + share * edge
        var normal = simd_normalize(SIMD2(-edge.y, edge.x))
        let step = startInFrontMeters
        let inside = room.isInsideWalls(SIMD3(foot.x + normal.x * step, room.floorY, foot.y + normal.y * step))
        let behind = room.isInsideWalls(SIMD3(foot.x - normal.x * step, room.floorY, foot.y - normal.y * step))
        if inside == behind {
            if simd_dot(original - foot, normal) < 0 { normal = -normal }
        } else if behind {
            normal = -normal
        }
        let depth = simd_dot(point - foot, normal)
        return depth >= step ? point : point + normal * (step - depth)
    }

    private static func isClear(_ p: SIMD2<Float>, _ q: SIMD2<Float>, walls: [PlacementWallFoot]) -> Bool {
        !walls.contains { $0.isCrossed(from: p, to: q) }
    }
}
