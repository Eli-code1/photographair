import simd

/// The foot of a scanned wall on the floor, seen from above (world X and Z).
struct PlacementWallFoot: Sendable {
    let a: SIMD2<Float>
    let b: SIMD2<Float>

    /// The two lowest corners of a wall rectangle; nil for a wall with a bad corner or no length.
    init?(corners: [SIMD3<Float>]) {
        let finite = corners.filter(SpatialMath.isFinite)
        guard finite.count == 4 else { return nil }
        let foot = finite.sorted { $0.y < $1.y }.prefix(2).map { SIMD2($0.x, $0.z) }
        guard simd_distance(foot[0], foot[1]) > 1e-4 else { return nil }
        a = foot[0]
        b = foot[1]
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
/// here; the supply stream rule still traces furniture on its straight line (`PlacementGeometry.lineFromSupply`).
///
/// The way round is searched seen from above, through a point just past each end of each wall (`cornerStepMeters`
/// on along the wall, inside the walls, `cornerClearanceMeters` from every wall), so a partition's free end or the
/// inner corner of an L-shaped room is gone round and a corner where two walls meet is not slipped through. The
/// height between the vent and the intake is added at the end, as if the way ran at a steady slope.
struct PlacementAirWay: Sendable {
    enum Result: Equatable, Sendable {
        /// Nothing between: the straight distance.
        case straight(meters: Float)
        /// Round a wall: the length of the way round.
        case aroundAWall(meters: Float)
        /// No way round inside the room.
        case closedOff
    }

    /// Walls this close to the vent are the one it sits on (or the two of its corner): its line never crosses them
    /// into the room.
    static let ownWallMeters: Float = 0.1
    static let cornerStepMeters: Float = 0.15
    static let cornerClearanceMeters: Float = 0.1
    /// Past this many walls (a corrupt file, nothing RoomPlan scans) the way round isn't searched and the straight
    /// distance is used, as before task 143. The search costs about the square of the walls' ends times the walls.
    static let maximumWallsForAWayRound = 64

    let vent: SIMD3<Float>
    private let flatVent: SIMD2<Float>
    /// Every wall but the vent's own.
    private let walls: [PlacementWallFoot]
    private let allWalls: [PlacementWallFoot]
    private let nodes: [SIMD2<Float>]
    /// The length of the shortest way from the vent to each node, seen from above; infinity when none.
    private let reach: [Float]
    private let searched: Bool

    init(vent: SIMD3<Float>, room: PlacementGeometry) {
        self.vent = vent
        let flat = SIMD2(vent.x, vent.z)
        flatVent = flat
        let every = room.wallFeet
        let others = every.filter { $0.distance(to: flat) > Self.ownWallMeters }
        allWalls = every
        walls = others
        searched = every.count <= Self.maximumWallsForAWayRound
        guard searched, !others.isEmpty else {
            nodes = []
            reach = []
            return
        }
        var ends: [SIMD2<Float>] = []
        for wall in every {
            let along = simd_normalize(wall.b - wall.a)
            for end in [wall.a - along * Self.cornerStepMeters, wall.b + along * Self.cornerStepMeters] {
                guard room.isInsideWalls(SIMD3(end.x, room.floorY, end.y)),
                      every.allSatisfy({ $0.distance(to: end) >= Self.cornerClearanceMeters }) else { continue }
                ends.append(end)
            }
        }
        // Dijkstra over the few nodes: the vent's own walls don't block its first leg.
        var lengths = ends.map { node in Self.isClear(flat, node, walls: others) ? simd_distance(flat, node) : Float.infinity }
        var done = [Bool](repeating: false, count: ends.count)
        while let next = ends.indices.filter({ !done[$0] && lengths[$0].isFinite }).min(by: { lengths[$0] < lengths[$1] }) {
            done[next] = true
            for other in ends.indices where !done[other] {
                let through = lengths[next] + simd_distance(ends[next], ends[other])
                if through < lengths[other], Self.isClear(ends[next], ends[other], walls: every) { lengths[other] = through }
            }
        }
        self.nodes = ends
        self.reach = lengths
    }

    /// The way to `point`. `tests` counts the wall crossings tried, for the work bound of the performance test.
    func way(to point: SIMD3<Float>, tests: inout Int) -> Result {
        let straight = simd_distance(vent, point)
        let flat = SIMD2(point.x, point.z)
        tests += walls.count
        guard searched, !Self.isClear(flatVent, flat, walls: walls) else { return .straight(meters: straight) }
        var best = Float.infinity
        for index in nodes.indices where reach[index].isFinite {
            let total = reach[index] + simd_distance(nodes[index], flat)
            guard total < best else { continue }
            tests += allWalls.count
            if Self.isClear(nodes[index], flat, walls: allWalls) { best = total }
        }
        guard best.isFinite else { return .closedOff }
        let rise = point.y - vent.y
        return .aroundAWall(meters: (best * best + rise * rise).squareRoot())
    }

    private static func isClear(_ p: SIMD2<Float>, _ q: SIMD2<Float>, walls: [PlacementWallFoot]) -> Bool {
        !walls.contains { $0.isCrossed(from: p, to: q) }
    }
}
