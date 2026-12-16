#if DEBUG && (os(iOS) || os(macOS))
import Foundation
import simd

/// The camera-only test's live wall lines, traced from the pictures the way the LiDAR scan traces them: in each
/// picture, where the wall meets the ceiling and where it meets the floor (from a labelling of the picture into
/// wall, ceiling and floor) is laid in the room at the ceiling's and the floor's height. Straight runs along the
/// room's two directions become wall pieces, and pieces that line up across pictures join into walls.
///
/// A line laid this way falls on the same pixels of the picture that saw it whatever height is assumed (it lies
/// along the camera's own rays), so the lines sit on the edges where the iPhone points even before the ceiling's
/// height is known well; a wrong height only shows as a slow drift as the iPhone walks.
///
/// On Eli's 2026-12-13 scan the wall-ceiling edges sat within 3 to 9 cm of the LiDAR walls; furniture hides the
/// wall-floor edge on some walls (it then traces the front of the furniture), so the ceiling's edge decides where a
/// wall stands and the floor's edge only adds where the ceiling's wasn't seen.
struct RGBEdgeTracer: Sendable {
    /// Labels of one picture, upright (the way a person holds the view): 1 wall, 2 ceiling, 3 floor, 4 door,
    /// 5 window, 6 furniture, 0 anything else. `turns`: quarter turns from the saved picture to upright.
    struct Labels: Sendable {
        var w: Int, h: Int
        var g: [UInt8]
        var turns: Int
        /// Per pixel, the furniture kind the picture model saw (RGBObjects.kinds; 0: none), when asked for.
        var o: [UInt8] = []
        func at(_ x: Int, _ y: Int) -> UInt8 { g[y * w + x] }
    }

    /// A wall: along `axis` (0: the room's x direction, 1: its y), at `offset` across it, from `lo` to `hi` along
    /// it (room directions, metres). `seen`: how many pictures saw it; `fromTop`: from the ceiling's edge.
    struct Wall: Sendable, Equatable {
        var axis: Int, offset: Double, lo: Double, hi: Double
        var weight: Double, seen: Int, fromTop: Bool
        var lastPicture: Int
        /// A picture has shown this wall's foot on the floor.
        var fromFoot = false
        /// Where the iPhone stood when it saw the wall (room directions, weighted like `offset`).
        var camera = SIMD2<Double>(0, 0)
    }

    /// How long both walls must be to make a corner: a shelf top or a cupboard's side made corners in the middle
    /// of Eli's bedroom walls, and the corner then kept the stub on screen. 1.2 m, from 0, 0.8 and 1.2 m on the
    /// tuning half of the public homes (lines mostly floating 53, 51, 48 of about 480).
    nonisolated(unsafe) static var cornerMinLength = 1.2
    /// How far a wall's line may stretch or be trimmed to meet the wall across it at a corner. On the tuning half of
    /// the public homes 1 m joined 37 percent of the line ends at a corner (30 at 0.4 m, 34 at 0.7 m), and the
    /// share of line samples off the real walls rose from 24.2 to 25.7 percent.
    nonisolated(unsafe) static var cornerReach = 1.0

    private(set) var walls: [Wall] = []
    private(set) var pictures = 0
    var theta: Double
    var floorZ: Double
    var ceilingZ: Double

    /// One picture's edges: the camera, and per column of the labels the ray through the wall's top edge and the
    /// ray through its foot (nil where the column showed none). Kept so the walls can be laid again when the room's
    /// direction, floor or ceiling moves.
    struct Picture: Sendable {
        var origin: SIMD3<Double>
        var top: [SIMD3<Double>?]
        var bottom: [SIMD3<Double>?]
    }

    private(set) var stored: [Picture] = []
    static let maxStored = 1200

    init(theta: Double, floorZ: Double, ceilingZ: Double) {
        self.theta = theta; self.floorZ = floorZ; self.ceilingZ = ceilingZ
    }

    /// The edge rays of one picture.
    static func picture(_ L: Labels, frame f: RGBRoomFit.Frame, step: Int = 3) -> Picture {
        let R = simd_double3x3(columns: (SIMD3(f.pose.columns.0.x, f.pose.columns.0.y, f.pose.columns.0.z),
                                         SIMD3(f.pose.columns.1.x, f.pose.columns.1.y, f.pose.columns.1.z),
                                         SIMD3(f.pose.columns.2.x, f.pose.columns.2.y, f.pose.columns.2.z)))
        // upright label pixel -> saved picture pixel (in the frame's own size) -> world ray
        func ray(_ ux: Double, _ uy: Double) -> SIMD3<Double> {
            var x = ux, y = uy, w = Double(L.w), h = Double(L.h)
            for _ in 0..<(((L.turns % 4) + 4) % 4) { (x, y) = (h - 1 - y, x); (w, h) = (h, w) }
            let px = (x + 0.5) * f.w / w, py = (y + 0.5) * f.h / h
            return simd_normalize(R * SIMD3((px - f.cx) / f.fx, (py - f.cy) / f.fy, 1))
        }
        func isWall(_ v: UInt8) -> Bool { v == 1 || v == 4 || v == 5 }
        var rays: [[SIMD3<Double>?]] = [[], []]
        for top in [true, false] {
            // one edge per column, where the run above and below is clear for 3 pixels
            for x in stride(from: 1, to: L.w - 1, by: step) {
                var found: SIMD3<Double>?
                var y = 3
                while y < L.h - 3 {
                    let above = (y - 3..<y).allSatisfy { top ? L.at(x, $0) == 2 : isWall(L.at(x, $0)) && L.at(x, $0) != 5 }
                    let below = (y..<y + 3).allSatisfy { top ? isWall(L.at(x, $0)) : L.at(x, $0) == 3 }
                    // A wall's top runs well down below its edge (furniture may stand in front of it); a ceiling
                    // fan or a light has ceiling again just under it.
                    let deep = !top || {
                        let n = min(L.h - y, L.h / 8)
                        let wallish = (y..<y + n).filter { let v = L.at(x, $0); return isWall(v) || v == 6 }.count
                        return n >= 8 && Double(wallish) >= 0.85 * Double(n)
                    }()
                    if above && below && deep {
                        found = ray(Double(x), Double(y))
                        break
                    }
                    y += 1
                }
                rays[top ? 0 : 1].append(found)
            }
        }
        return Picture(origin: f.position, top: rays[0], bottom: rays[1])
    }

    /// Straight runs of one picture's edges laid at the floor's and the ceiling's height, in any direction: world
    /// ends and whether it is a top edge. A run breaks at a jump of more than 35 cm (another surface) or where a
    /// point strays more than 6 cm from the line.
    static func runs(_ p: Picture, floorZ: Double, ceilingZ: Double) -> [(SIMD2<Double>, SIMD2<Double>, Bool)] {
        let o = p.origin
        func lay(_ d: SIMD3<Double>, _ z: Double) -> SIMD2<Double>? {
            guard abs(d.z) > 0.04 else { return nil }
            let t = (z - o.z) / d.z
            guard t > 0.2 else { return nil }
            let q = o + t * d
            guard simd_length(SIMD2(q.x - o.x, q.y - o.y)) < 7 else { return nil }
            return SIMD2(q.x, q.y)
        }
        func straight(_ pts: ArraySlice<SIMD2<Double>?>) -> Bool {
            guard let a = pts.first!, let b = pts.last!, simd_distance(a, b) > 0.15 else { return true }
            let d = simd_normalize(b - a), n = SIMD2(-d.y, d.x)
            return pts.allSatisfy { q in q.map { abs(simd_dot($0 - a, n)) <= 0.06 } ?? false }
        }
        var out: [(SIMD2<Double>, SIMD2<Double>, Bool)] = []
        for top in [true, false] {
            let run: [SIMD2<Double>?] = (top ? p.top : p.bottom).map { $0.flatMap { lay($0, top ? ceilingZ : floorZ) } }
            var i = 0
            while i < run.count {
                guard run[i] != nil else { i += 1; continue }
                var j = i
                while j + 1 < run.count, let b = run[j + 1], simd_distance(b, run[j]!) <= 0.35, straight(run[i...(j + 1)]) {
                    j += 1
                }
                if let a = run[i], let b = run[j], simd_distance(a, b) >= 0.25 { out.append((a, b, top)) }
                i = j + 1
            }
        }
        return out
    }

    /// The runs of one picture that lie along the room's directions (within 12 degrees), as room pieces: (axis,
    /// offset, lo, hi, top).
    static func pieces(_ p: Picture, theta: Double, floorZ: Double, ceilingZ: Double) -> [(Int, Double, Double, Double, Bool)] {
        let c = cos(theta), s = sin(theta)
        func room(_ q: SIMD2<Double>) -> SIMD2<Double> {
            let rx: Double = c * q.x + s * q.y
            let ry: Double = c * q.y - s * q.x
            return SIMD2(rx, ry)
        }
        return runs(p, floorZ: floorZ, ceilingZ: ceilingZ).compactMap { wa, wb, top in
            let a = room(wa), b = room(wb), d = b - a
            let axis = abs(d.x) >= abs(d.y) ? 0 : 1
            let along = axis == 0 ? abs(d.x) : abs(d.y), across = axis == 0 ? abs(d.y) : abs(d.x)
            guard across <= tan(12 * Double.pi / 180) * along else { return nil }
            let off = axis == 0 ? (a.y + b.y) / 2 : (a.x + b.x) / 2
            let lo = axis == 0 ? min(a.x, b.x) : min(a.y, b.y), hi = axis == 0 ? max(a.x, b.x) : max(a.y, b.y)
            return (axis, off, lo, hi, top)
        }
    }

    /// The room's direction from the edges themselves (length-weighted, folded to a quarter turn), once 2 m of
    /// straight top edges have been seen: the fitting's direction was missing (0) early in Eli's 2026-12-13 scan
    /// and off on its sparse points, and the tracer then dropped nearly every real edge.
    private var dirC = 0.0, dirS = 0.0, dirWeight = 0.0
    var ownTheta: Double? { dirWeight >= 2 ? atan2(dirS, dirC) / 4 : nil }

    /// The ceiling's height over the floor from the pictures' own columns (heightFromColumns, the 60th percentile:
    /// no lean either way on the tuning half of the public homes, while the median read 3 cm low), once 200 columns
    /// have shown both a wall's foot and its top. Worked out again every tenth picture.
    private(set) var ownHeight: Double?

    /// The height of the top half percent of ARKit's points (given to `update`). Nothing stands above the ceiling,
    /// so the ceiling is never put under it: furniture hiding the walls' feet made the walls look near and the
    /// height read 2.11 m in Eli's 2026-12-13 bedroom, under hundreds of points on its walls.
    private(set) var pointsTop: Double?

    /// The ceiling from the measured height over `floor`, raised to the points' top when that is 2 to 4 m up.
    private func measuredCeiling(over floor: Double) -> Double? {
        guard let h = ownHeight else { return nil }
        if let top = pointsTop, top - floor > 2, top - floor < 4 { return max(floor + h, top) }
        return floor + h
    }

    /// The ceiling's height from the top edges alone (no floor edge needed): at the right height one wall's top
    /// edge lands in the same place from near and from far; too low and the far looks land short, too high and they
    /// land long. For each candidate the top runs along the room's directions are grouped by wall (within 20 cm);
    /// walls whose looks came from distances 0.5 m or more apart count, and the spread of their offsets is divided
    /// by the looks' distances (a lower ceiling brings everything nearer, which alone would make the spread
    /// smaller). Returns the height with the smallest spread and the scores, or nil without such walls.
    static func ceilingFit(_ pics: [Picture], theta: Double, floorZ: Double, from lo: Double = 1.9, to hi: Double = 3.4,
                           step: Double = 0.02) -> (height: Double, scores: [(Double, Double)])? {
        let c = cos(theta), s = sin(theta)
        var scores: [(Double, Double)] = []
        var h = lo
        while h <= hi + 1e-9 {
            // (axis, offset, length, distance from the camera)
            var looks: [(Int, Double, Double, Double)] = []
            for p in pics {
                let cam = SIMD2(c * p.origin.x + s * p.origin.y, c * p.origin.y - s * p.origin.x)
                for (axis, off, a, b, top) in pieces(p, theta: theta, floorZ: floorZ, ceilingZ: floorZ + h) where top {
                    let len = b - a
                    let dist = abs((axis == 0 ? cam.y : cam.x) - off)
                    if dist > 0.4 { looks.append((axis, off, len, dist)) }
                }
            }
            // group by wall: greedy around the longest looks
            var groups: [(axis: Int, off: Double, members: [(Double, Double, Double)])] = []
            for l in looks.sorted(by: { $0.2 > $1.2 }) {
                if let k = groups.firstIndex(where: { $0.axis == l.0 && abs($0.off - l.1) < 0.2 }) {
                    groups[k].members.append((l.1, l.2, l.3))
                } else {
                    groups.append((l.0, l.1, [(l.1, l.2, l.3)]))
                }
            }
            var num = 0.0, den = 0.0
            for g in groups {
                let ds = g.members.map(\.2)
                guard g.members.count >= 4, ds.max()! - ds.min()! >= 0.5 else { continue }
                let w = g.members.map(\.1).reduce(0, +)
                let mean = g.members.map { $0.0 * $0.1 }.reduce(0, +) / w
                for (off, len, dist) in g.members { num += len * abs(off - mean); den += len * dist }
            }
            if den > 0 { scores.append((h, num / den)) }
            h += step
        }
        guard let best = scores.min(by: { $0.1 < $1.1 }) else { return nil }
        return (best.0, scores)
    }

    /// The ceiling's height (over `floorZ`) from pictures that show a wall's foot on the floor and its top at the
    /// ceiling: the foot gives the distance to the wall, the angle up to the top gives the height. The top's ray is
    /// paired with the foot in the same direction across the floor, found between two neighbouring columns' feet,
    /// not with the foot in the same column: with the iPhone turned 10 degrees about its lens a column runs across
    /// the wall at a slant and the height came out 6 to 9 cm wrong (Codex's test of one wall). Neighbours more than
    /// a little apart in distance (a door's side, a chair in front) are skipped. The given share of every height
    /// (walls 0.5 to 6 m away, heights 1.8 to 4 m), and how many there were.
    static func heightFromColumns(_ pics: [Picture], floorZ: Double, quantile: Double = 0.5) -> (height: Double, columns: Int)? {
        var hs: [Double] = []
        for p in pics {
            let o = p.origin
            // Each column's foot: its direction across the floor and its distance.
            var feet: [(column: Int, bearing: Double, dist: Double)] = []
            for (k, b) in p.bottom.enumerated() {
                guard let db = b, db.z < -0.04 else { continue }
                let foot = o + (floorZ - o.z) / db.z * db
                let d = SIMD2(foot.x - o.x, foot.y - o.y)
                feet.append((k, atan2(d.y, d.x), simd_length(d)))
            }
            guard feet.count >= 2 else { continue }
            for t in p.top {
                guard let dt = t, dt.z > 0.04 else { continue }
                let bearing = atan2(dt.y, dt.x)
                var dist: Double?
                for k in 1..<feet.count {
                    let f0 = feet[k - 1], f1 = feet[k]
                    guard f1.column == f0.column + 1 else { continue }
                    let a = remainder(bearing - f0.bearing, 2 * .pi), span = remainder(f1.bearing - f0.bearing, 2 * .pi)
                    guard abs(span) > 1e-6, a / span >= 0, a / span <= 1 else { continue }
                    guard abs(f1.dist - f0.dist) < 0.03 + 0.05 * f0.dist else { break }
                    dist = f0.dist + (f1.dist - f0.dist) * a / span
                    break
                }
                guard let dist, dist > 0.5, dist < 6 else { continue }
                let h = o.z + dist * dt.z / simd_length(SIMD2(dt.x, dt.y)) - floorZ
                if h > 1.8, h < 4 { hs.append(h) }
            }
        }
        guard hs.count >= 20 else { return nil }
        hs.sort()
        return (hs[min(hs.count - 1, Int(Double(hs.count) * quantile))], hs.count)
    }

    /// Adds one picture.
    mutating func add(_ L: Labels, frame f: RGBRoomFit.Frame) { add(Self.picture(L, frame: f)) }

    /// Adds one picture's edges (from `picture`, which can run off the main thread).
    mutating func add(_ p: Picture) {
        stored.append(p)
        if stored.count > Self.maxStored { stored.removeFirst(stored.count - Self.maxStored) }
        for (a, b, top) in Self.runs(p, floorZ: floorZ, ceilingZ: ceilingZ) where top {
            let d = b - a, len = simd_length(d)
            guard len >= 0.4 else { continue }
            let ang = 4 * atan2(d.y, d.x)
            dirC += len * cos(ang); dirS += len * sin(ang); dirWeight += len
        }
        let before = theta, beforeCeiling = ceilingZ
        if let own = ownTheta, abs(remainder(own - theta, .pi / 2)) > 2 * .pi / 180 {
            theta = own
        }
        if stored.count % 10 == 0, let r = Self.heightFromColumns(stored, floorZ: floorZ, quantile: 0.6), r.columns >= 200 {
            ownHeight = r.height
            if let c = measuredCeiling(over: floorZ), abs(c - ceilingZ) >= 0.04 { ceilingZ = c }
        }
        if theta != before || ceilingZ != beforeCeiling {
            walls = []; pictures = 0
            for q in stored { absorb(q) }
        } else {
            absorb(p)
        }
    }

    /// Lays every picture again when the floor (2 cm) or the ceiling has moved, or the room's direction (2 degrees)
    /// while the edges haven't given their own yet.
    mutating func update(theta suggested: Double, floorZ newFloor: Double, ceilingZ newCeiling: Double,
                         pointsTop top: Double? = nil) {
        if let top { pointsTop = top }
        let newTheta = ownTheta ?? suggested
        let dt = abs(remainder(newTheta - theta, .pi / 2))
        // A floor move of 2 cm or more is taken at once, and the ceiling's height measured again on it: a wall's
        // place comes from the floor, and a 5 cm floor correction left a wall 12 cm out for good behind the old
        // 10 cm guard (Codex's test). The coach's own ceiling still needs 10 cm, so its small changes don't lay
        // every line again.
        let floorMoved = abs(newFloor - floorZ) >= 0.02
        if floorMoved, ownHeight != nil,
           let r = Self.heightFromColumns(stored, floorZ: newFloor, quantile: 0.6), r.columns >= 200 {
            ownHeight = r.height
        }
        let ceiling = measuredCeiling(over: newFloor) ?? newCeiling
        guard dt > 2 * .pi / 180 || floorMoved || abs(ceiling - ceilingZ) >= (ownHeight == nil ? 0.1 : 0.02) else { return }
        theta = newTheta; floorZ = newFloor; ceilingZ = ceiling
        walls = []; pictures = 0
        for p in stored { absorb(p) }
    }

    private mutating func absorb(_ p: Picture) {
        pictures += 1
        let found = Self.pieces(p, theta: theta, floorZ: floorZ, ceilingZ: ceilingZ)
        let c = cos(theta), s = sin(theta)
        let cam = SIMD2(c * p.origin.x + s * p.origin.y, c * p.origin.y - s * p.origin.x)
        for (axis, off, lo, hi, top) in found {
            let len = hi - lo
            if let k = walls.firstIndex(where: { $0.axis == axis && abs($0.offset - off) < 0.2
                && min($0.hi, hi) - max($0.lo, lo) > -0.5 }) {
                var w = walls[k]
                // The ceiling's edge decides where the wall stands; the floor's only fills in.
                if top || !w.fromTop {
                    let wt = top && !w.fromTop ? w.weight * 0.2 : w.weight
                    w.offset = (w.offset * wt + off * len) / (wt + len)
                    w.fromTop = w.fromTop || top
                }
                w.fromFoot = w.fromFoot || !top
                w.lo = min(w.lo, lo); w.hi = max(w.hi, hi)
                w.camera = (w.camera * w.weight + cam * len) / (w.weight + len)
                w.weight += len
                if w.lastPicture != pictures { w.seen += 1; w.lastPicture = pictures }
                walls[k] = w
            } else {
                walls.append(Wall(axis: axis, offset: off, lo: lo, hi: hi, weight: len, seen: 1, fromTop: top,
                                  lastPicture: pictures, fromFoot: !top, camera: cam))
            }
        }
        // Walls that grew into each other join.
        var merged: [Wall] = []
        for w in walls.sorted(by: { $0.weight > $1.weight }) {
            if let k = merged.firstIndex(where: { $0.axis == w.axis && abs($0.offset - w.offset) < 0.15
                && min($0.hi, w.hi) - max($0.lo, w.lo) > -0.3 }) {
                merged[k].lo = min(merged[k].lo, w.lo); merged[k].hi = max(merged[k].hi, w.hi)
                merged[k].camera = (merged[k].camera * merged[k].weight + w.camera * w.weight) / (merged[k].weight + w.weight)
                merged[k].weight += w.weight; merged[k].seen = max(merged[k].seen, w.seen)
                merged[k].fromTop = merged[k].fromTop || w.fromTop
                merged[k].fromFoot = merged[k].fromFoot || w.fromFoot
            } else {
                merged.append(w)
            }
        }
        walls = merged
    }

    /// The walls to draw: a wall whose top showed needs `minSeen` pictures (three unless asked), one whose top never
    /// showed needs eight. Ends that come within `cornerReach` (1 m) of a crossing wall are taken to the corner.
    /// World ends (x, y) of each wall's foot, whether a picture showed its top and whether one showed its foot, and
    /// the corners where two walls meet.
    /// `room`: the walls the points say the room has (fit world ends), when known: a traced wall more than 60 cm
    /// from all of them belongs to another room (seen through a doorway) and is left out.
    /// `points`: ARKit's points (fit world); a wall needs some standing on it under its edge (within 15 cm, from
    /// 30 cm over the floor to 20 cm under the ceiling): a ceiling fan's or a light's edge, or a line across an
    /// opening, has none.
    func shown(minSeen: Int = 3, room: [(SIMD2<Double>, SIMD2<Double>)] = [], points: [SIMD3<Double>] = []) -> (walls: [(SIMD2<Double>, SIMD2<Double>, Bool, Bool)], corners: [SIMD2<Double>]) {
        let c0 = cos(theta), s0 = sin(theta)
        var standing: [Int] = []
        if !points.isEmpty {
            standing = [Int](repeating: 0, count: walls.count)
            for p in points where p.z > floorZ + 0.3 && p.z < ceilingZ - 0.2 {
                let rx = c0 * p.x + s0 * p.y, ry = c0 * p.y - s0 * p.x
                for (k, w) in walls.enumerated() {
                    let (along, across) = w.axis == 0 ? (rx, ry) : (ry, rx)
                    if abs(across - w.offset) < 0.15, along > w.lo, along < w.hi { standing[k] += 1 }
                }
            }
        }
        func stands(_ k: Int) -> Bool {
            standing.isEmpty || Double(standing[k]) >= max(5, 4 * (walls[k].hi - walls[k].lo))
        }
        func inRoom(_ w: Wall) -> Bool {
            guard room.count >= 3 else { return true }
            for t in [0.25, 0.5, 0.75] {
                let along = w.lo + t * (w.hi - w.lo)
                let r = w.axis == 0 ? SIMD2(along, w.offset) : SIMD2(w.offset, along)
                let p = SIMD2(c0 * r.x - s0 * r.y, s0 * r.x + c0 * r.y)
                let near = room.contains { a, b in
                    let d = b - a, L2 = simd_length_squared(d)
                    let u = L2 > 0 ? max(0, min(1, simd_dot(p - a, d) / L2)) : 0
                    return simd_distance(a + u * d, p) < 0.6
                }
                if !near { return false }
            }
            return true
        }
        // A wall whose top was never seen needs many looks: its foot alone is often the front of a sofa or the
        // next room's wall seen through a doorway.
        let strong = walls.indices.filter { stands($0) }.map { walls[$0] }.filter {
            $0.hi - $0.lo >= 0.4 && inRoom($0)
                && ($0.fromTop ? $0.seen >= minSeen && $0.weight >= 1 : $0.seen >= 8 && $0.weight >= 3)
        }
        // A wall behind a nearer one, from where the iPhone stood (another room's, through a doorway), is left out.
        let behindFree = strong.filter { w in
            let camAcross = w.axis == 0 ? w.camera.y : w.camera.x
            return !strong.contains { v in
                guard v.axis == w.axis, v.weight >= 0.5 * w.weight, abs(v.offset - w.offset) > 0.25 else { return false }
                let between = (v.offset - camAcross) * (w.offset - v.offset) > 0
                let overlap = min(v.hi, w.hi) - max(v.lo, w.lo)
                return between && overlap > 0.5 * (w.hi - w.lo)
            }
        }
        // One line for one edge: parallel pieces within 40 cm that overlap or nearly touch are the same edge seen
        // from different places (a ceiling height a little off lays far looks a little off), the strongest kept.
        var ws: [Wall] = []
        for w in behindFree.sorted(by: { $0.weight > $1.weight }) {
            if let k = ws.firstIndex(where: { $0.axis == w.axis && abs($0.offset - w.offset) < 0.4
                && min($0.hi, w.hi) - max($0.lo, w.lo) > -0.3 }) {
                ws[k].lo = min(ws[k].lo, w.lo); ws[k].hi = max(ws[k].hi, w.hi)
                ws[k].fromTop = ws[k].fromTop || w.fromTop
                ws[k].fromFoot = ws[k].fromFoot || w.fromFoot
            } else {
                ws.append(w)
            }
        }
        // Corners: where a wall's end comes near a wall across it, both lines stretch or trim to meet there, so
        // the floor and ceiling lines join at the corner like RoomPlan's. Each end meets one corner, the nearest
        // first; a wall that runs on well past the other is a crossing line, not a corner.
        var corners: [SIMD2<Double>] = []
        var pairs: [(cost: Double, i: Int, j: Int, iLo: Bool, jLo: Bool)] = []
        for i in ws.indices where ws[i].axis == 0 && ws[i].hi - ws[i].lo >= Self.cornerMinLength {
            for j in ws.indices where ws[j].axis == 1 && ws[j].hi - ws[j].lo >= Self.cornerMinLength {
                // wall i: y = off_i, x in [lo_i, hi_i]; wall j: x = off_j, y in [lo_j, hi_j]
                let x = ws[j].offset, y = ws[i].offset
                guard !(x > ws[i].lo + 0.4 && x < ws[i].hi - 0.4), !(y > ws[j].lo + 0.4 && y < ws[j].hi - 0.4) else { continue }
                let iLo = abs(x - ws[i].lo) < abs(x - ws[i].hi), jLo = abs(y - ws[j].lo) < abs(y - ws[j].hi)
                let dI = abs(x - (iLo ? ws[i].lo : ws[i].hi)), dJ = abs(y - (jLo ? ws[j].lo : ws[j].hi))
                guard dI <= Self.cornerReach, dJ <= Self.cornerReach else { continue }
                pairs.append((dI + dJ, i, j, iLo, jLo))
            }
        }
        var usedEnds = Set<Int>()  // wall index * 2 + (0 for lo, 1 for hi)
        for p in pairs.sorted(by: { $0.cost < $1.cost }) {
            let ei = p.i * 2 + (p.iLo ? 0 : 1), ej = p.j * 2 + (p.jLo ? 0 : 1)
            guard !usedEnds.contains(ei), !usedEnds.contains(ej) else { continue }
            usedEnds.formUnion([ei, ej])
            let x = ws[p.j].offset, y = ws[p.i].offset
            if p.iLo { ws[p.i].lo = x } else { ws[p.i].hi = x }
            if p.jLo { ws[p.j].lo = y } else { ws[p.j].hi = y }
            corners.append(SIMD2(x, y))
        }
        // Short pieces (a door frame's side, the end of a cupboard) only at a corner.
        ws = ws.filter { w in
            w.hi - w.lo >= 0.6 || corners.contains { cr in
                let along = w.axis == 0 ? cr.x : cr.y, across = w.axis == 0 ? cr.y : cr.x
                return abs(across - w.offset) < 0.05 && (abs(along - w.lo) < 0.05 || abs(along - w.hi) < 0.05)
            }
        }
        let c = cos(theta), s = sin(theta)
        func world(_ r: SIMD2<Double>) -> SIMD2<Double> { SIMD2(c * r.x - s * r.y, s * r.x + c * r.y) }
        let out = ws.map { w -> (SIMD2<Double>, SIMD2<Double>, Bool, Bool) in
            let a = w.axis == 0 ? SIMD2(w.lo, w.offset) : SIMD2(w.offset, w.lo)
            let b = w.axis == 0 ? SIMD2(w.hi, w.offset) : SIMD2(w.offset, w.hi)
            return (world(a), world(b), w.fromTop, w.fromFoot)
        }
        return (out, corners.map(world))
    }
}
#endif
