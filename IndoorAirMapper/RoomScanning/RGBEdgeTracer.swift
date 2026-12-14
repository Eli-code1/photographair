#if os(iOS) || os(macOS)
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
        func at(_ x: Int, _ y: Int) -> UInt8 { g[y * w + x] }
    }

    /// A wall: along `axis` (0: the room's x direction, 1: its y), at `offset` across it, from `lo` to `hi` along
    /// it (room directions, metres). `seen`: how many pictures saw it; `fromTop`: from the ceiling's edge.
    struct Wall: Sendable, Equatable {
        var axis: Int, offset: Double, lo: Double, hi: Double
        var weight: Double, seen: Int, fromTop: Bool
        var lastPicture: Int
        /// Where the iPhone stood when it saw the wall (room directions, weighted like `offset`).
        var camera = SIMD2<Double>(0, 0)
    }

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

    /// The edge runs of one picture, as room pieces: (axis, offset, lo, hi, top).
    static func pieces(_ p: Picture, theta: Double, floorZ: Double, ceilingZ: Double) -> [(Int, Double, Double, Double, Bool)] {
        let o = p.origin
        let c = cos(theta), s = sin(theta)
        func lay(_ d: SIMD3<Double>, _ z: Double) -> SIMD2<Double>? {
            guard abs(d.z) > 0.04 else { return nil }
            let t = (z - o.z) / d.z
            guard t > 0.2 else { return nil }
            let q = o + t * d
            let r = SIMD2(q.x - o.x, q.y - o.y)
            guard simd_length(r) < 7 else { return nil }
            let rx: Double = c * q.x + s * q.y
            let ry: Double = c * q.y - s * q.x
            return SIMD2(rx, ry)  // room directions
        }
        var out: [(Int, Double, Double, Double, Bool)] = []
        for top in [true, false] {
            let run: [SIMD2<Double>?] = (top ? p.top : p.bottom).map { $0.flatMap { lay($0, top ? ceilingZ : floorZ) } }
            // straight runs along a room direction
            var i = 0
            while i < run.count {
                guard let a = run[i] else { i += 1; continue }
                var j = i
                var axis = -1
                while j + 1 < run.count, let b = run[j + 1] {
                    let d = b - (run[j] ?? b)
                    if simd_length(d) > 0.35 { break }  // a jump: another surface
                    if simd_length(b - a) > 0.15 {
                        let ax = abs(b.x - a.x) >= abs(b.y - a.y) ? 0 : 1
                        if axis == -1 { axis = ax }
                        let across = ax == 0 ? abs(b.y - a.y) : abs(b.x - a.x)
                        let along = ax == 0 ? abs(b.x - a.x) : abs(b.y - a.y)
                        if ax != axis || across > 0.08 + 0.18 * along { break }
                    }
                    j += 1
                }
                if axis >= 0, j > i {
                    let pts = (i...j).compactMap { run[$0] }
                    let alongs = pts.map { axis == 0 ? $0.x : $0.y }
                    let acrosses = pts.map { axis == 0 ? $0.y : $0.x }.sorted()
                    let lo = alongs.min()!, hi = alongs.max()!
                    if hi - lo >= 0.25 {
                        out.append((axis, acrosses[acrosses.count / 2], lo, hi, top))
                    }
                }
                i = max(j, i) + 1
            }
        }
        return out
    }

    /// Adds one picture.
    mutating func add(_ L: Labels, frame f: RGBRoomFit.Frame) { add(Self.picture(L, frame: f)) }

    /// Adds one picture's edges (from `picture`, which can run off the main thread).
    mutating func add(_ p: Picture) {
        stored.append(p)
        if stored.count > Self.maxStored { stored.removeFirst(stored.count - Self.maxStored) }
        absorb(p)
    }

    /// Lays every picture again when the room's direction (2 degrees), floor or ceiling (4 cm) has moved.
    mutating func update(theta newTheta: Double, floorZ newFloor: Double, ceilingZ newCeiling: Double) {
        let dt = abs(remainder(newTheta - theta, .pi / 2))
        guard dt > 2 * .pi / 180 || abs(newFloor - floorZ) > 0.04 || abs(newCeiling - ceilingZ) > 0.04 else { return }
        theta = newTheta; floorZ = newFloor; ceilingZ = newCeiling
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
                w.lo = min(w.lo, lo); w.hi = max(w.hi, hi)
                w.camera = (w.camera * w.weight + cam * len) / (w.weight + len)
                w.weight += len
                if w.lastPicture != pictures { w.seen += 1; w.lastPicture = pictures }
                walls[k] = w
            } else {
                walls.append(Wall(axis: axis, offset: off, lo: lo, hi: hi, weight: len, seen: 1, fromTop: top,
                                  lastPicture: pictures, camera: cam))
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
            } else {
                merged.append(w)
            }
        }
        walls = merged
    }

    /// The walls to draw: seen in two pictures or more. Ends that come within 40 cm of a crossing wall are taken to
    /// the corner. World ends (x, y) of each wall's foot, and the corners where two walls meet.
    /// `room`: the walls the points say the room has (fit world ends), when known: a traced wall more than 60 cm
    /// from all of them belongs to another room (seen through a doorway) and is left out.
    /// `points`: ARKit's points (fit world); a wall needs some standing on it under its edge (within 15 cm, from
    /// 30 cm over the floor to 20 cm under the ceiling): a ceiling fan's or a light's edge, or a line across an
    /// opening, has none.
    func shown(minSeen: Int = 3, room: [(SIMD2<Double>, SIMD2<Double>)] = [], points: [SIMD3<Double>] = []) -> (walls: [(SIMD2<Double>, SIMD2<Double>, Bool)], corners: [SIMD2<Double>]) {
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
        var ws = strong.filter { w in
            let camAcross = w.axis == 0 ? w.camera.y : w.camera.x
            return !strong.contains { v in
                guard v.axis == w.axis, v.weight >= 0.5 * w.weight, abs(v.offset - w.offset) > 0.25 else { return false }
                let between = (v.offset - camAcross) * (w.offset - v.offset) > 0
                let overlap = min(v.hi, w.hi) - max(v.lo, w.lo)
                return between && overlap > 0.5 * (w.hi - w.lo)
            }
        }
        var corners: [SIMD2<Double>] = []
        for i in ws.indices where ws[i].axis == 0 {
            for j in ws.indices where ws[j].axis == 1 {
                // wall i: y = off_i, x in [lo_i, hi_i]; wall j: x = off_j, y in [lo_j, hi_j]
                let x = ws[j].offset, y = ws[i].offset
                // A corner only where both walls end (a wall that runs on past the other is a crossing line, not
                // a corner).
                let endI = abs(x - ws[i].lo) < 0.4 || abs(x - ws[i].hi) < 0.4
                let endJ = abs(y - ws[j].lo) < 0.4 || abs(y - ws[j].hi) < 0.4
                guard endI && endJ else { continue }
                if abs(x - ws[i].lo) < 0.4 { ws[i].lo = x } else if abs(x - ws[i].hi) < 0.4 { ws[i].hi = x }
                if abs(y - ws[j].lo) < 0.4 { ws[j].lo = y } else if abs(y - ws[j].hi) < 0.4 { ws[j].hi = y }
                corners.append(SIMD2(x, y))
            }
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
        let out = ws.map { w -> (SIMD2<Double>, SIMD2<Double>, Bool) in
            let a = w.axis == 0 ? SIMD2(w.lo, w.offset) : SIMD2(w.offset, w.lo)
            let b = w.axis == 0 ? SIMD2(w.hi, w.offset) : SIMD2(w.offset, w.hi)
            return (world(a), world(b), w.fromTop)
        }
        return (out, corners.map(world))
    }
}
#endif
