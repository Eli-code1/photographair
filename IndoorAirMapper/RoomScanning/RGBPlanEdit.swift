#if DEBUG
import Foundation

/// The camera-only room as the floor plan editor fixes it (docs/superpowers/specs/2026-12-14-floor-plan-editing-
/// design.md): a closed outline of square-cornered walls in the room's own frame (metres), wall i running from
/// corner i to corner i+1. Every edit is a mutating method that says whether it applied; none of them knows about
/// the screen. Checked by roomMapper-tools/nolidar-test/swiftcheck/planedit.
struct RGBPlan: Codable, Equatable, Sendable {
    var corners: [SIMD2<Double>]
    /// Per wall: 0 when it runs along y (so it moves in x), 1 when it runs along x (so it moves in y). The axis is
    /// also the index of the coordinate a move changes.
    var axes: [Int]
    /// Walls whose length was set by hand: moving other walls never changes them (magicplan's lock).
    var locked: Set<Int> = []
    var pieces: [Piece] = []
    var gaps: [Gap] = []
    var height: Double
    /// The floor's height in the fit's world (z up), so heights of pieces and openings can be kept as the scan had.
    var floor: Double

    /// A piece of furniture: a box `width` along the room's x and `depth` along its y before it is turned by `turn`
    /// (radians) about its centre. Heights are in the fit's world, like the scan's boxes.
    struct Piece: Codable, Equatable, Sendable {
        var kind: String
        var centre: SIMD2<Double>
        var width: Double
        var depth: Double
        var bottom: Double
        var top: Double
        var turn: Double
    }

    /// A door or window in wall `wall`, its middle `along` metres from the wall's first corner.
    struct Gap: Codable, Equatable, Sendable {
        var kind: String
        var wall: Int
        var along: Double
        var width: Double
        var bottom: Double
        var top: Double
    }

    /// The nearest a wall may come to a parallel wall across the room.
    static let minGap = 0.3

    init(corners: [SIMD2<Double>], axes: [Int], height: Double, floor: Double) {
        self.corners = corners; self.axes = axes; self.height = height; self.floor = floor
    }

    var count: Int { corners.count }
    func next(_ i: Int) -> Int { (i + 1) % count }
    func prev(_ i: Int) -> Int { (i - 1 + count) % count }
    /// The wall's two ends.
    func ends(_ i: Int) -> (SIMD2<Double>, SIMD2<Double>) { (corners[i], corners[next(i)]) }
    func length(_ i: Int) -> Double { let (a, b) = ends(i); return ((b - a) * (b - a)).sum().squareRoot() }
    /// Where the wall sits on the coordinate it moves in.
    func position(_ i: Int) -> Double { corners[i][axes[i]] }

    /// Floor area inside the outline (shoelace), square metres.
    var area: Double {
        var s = 0.0
        for i in 0..<count { let (a, b) = ends(i); s += a.x * b.y - b.x * a.y }
        return abs(s) / 2
    }

    // MARK: - walls

    /// Moves wall i straight in or out by d metres along the coordinate it moves in; the walls beside it stretch,
    /// so corners stay closed and square. Refused when a locked wall beside it would change length. Stops 0.3 m
    /// short of any parallel wall it faces across the room.
    @discardableResult
    mutating func moveWall(_ i: Int, by d: Double) -> Bool {
        guard count >= 4, d.isFinite else { return false }
        let c = axes[i], old = position(i)
        var to = old + d
        let (a, b) = ends(i)
        let k = 1 - c
        let lo = min(a[k], b[k]), hi = max(a[k], b[k])
        for j in 0..<count where j != i && axes[j] == c {
            let (p, q) = ends(j)
            let overlap = min(hi, max(p[k], q[k])) - max(lo, min(p[k], q[k]))
            guard overlap > 1e-6 else { continue }
            let at = position(j)
            if old > at + 1e-9, to < at + Self.minGap { to = at + Self.minGap }
            if old < at - 1e-9, to > at - Self.minGap { to = at - Self.minGap }
        }
        let move = to - old
        if abs(move) > 1e-12, locked.contains(prev(i)) || locked.contains(next(i)) { return false }
        let mids = gapMiddles()
        corners[i][c] = to
        corners[next(i)][c] = to
        reanchor(mids, sameWalls: true)
        return true
    }

    /// Moves corner k: the two walls that meet there follow it.
    @discardableResult
    mutating func moveCorner(_ k: Int, to p: SIMD2<Double>) -> Bool {
        let saved = self
        let w1 = prev(k), w2 = k
        guard moveWall(w1, by: p[axes[w1]] - corners[k][axes[w1]]),
              moveWall(w2, by: p[axes[w2]] - corners[k][axes[w2]]) else { self = saved; return false }
        return true
    }

    /// Sets wall i's length by moving the wall at its far end (or, when that can't move, the wall at its near end),
    /// then locks it. When neither can move, nothing changes (its lock included).
    @discardableResult
    mutating func setLength(_ i: Int, _ L: Double) -> Bool {
        guard L > 0.05 else { return false }
        var base = self
        base.locked.remove(i)
        let k = 1 - axes[i]
        let (a, b) = ends(i)
        let s: Double = b[k] >= a[k] ? 1 : -1
        var t = base
        if !t.moveWall(next(i), by: a[k] + s * L - b[k]) {
            t = base
            guard t.moveWall(prev(i), by: b[k] - s * L - a[k]) else { return false }
        }
        t.locked.insert(i)
        self = t
        return true
    }

    /// Splits wall i around point p into a 1 m middle piece (a third of a wall shorter than 3 m) with two
    /// zero-length walls beside it, so dragging the middle piece makes a recess or a bay. Returns its index.
    mutating func splitWall(_ i: Int, at p: SIMD2<Double>) -> Int? {
        let L = length(i)
        guard L >= 0.3 else { return nil }
        let a0 = axes[i], k = 1 - a0
        let (a, b) = ends(i)
        let s: Double = b[k] >= a[k] ? 1 : -1
        let h = min(0.5, L / 6)
        // The middle along the wall, kept so both pieces stay inside it.
        let u = min(max((p[k] - a[k]) * s, h + 0.05), L - h - 0.05)
        var p1 = a, p2 = a
        p1[k] = a[k] + s * (u - h)
        p2[k] = a[k] + s * (u + h)
        let mids = gapMiddles()
        let at = i + 1
        corners.insert(contentsOf: [p1, p1, p2, p2], at: at)
        axes.insert(contentsOf: [1 - a0, a0, 1 - a0, a0], at: at)
        locked = Set(locked.compactMap { $0 == i ? nil : ($0 > i ? $0 + 4 : $0) })
        reanchor(mids, sameWalls: false)
        return i + 2
    }

    /// Flattens a step: wall i goes back onto the line of the wall two before it, and the walls left with no
    /// length are dropped. Refused when the room would have fewer than four walls.
    @discardableResult
    mutating func removeStep(_ i: Int) -> Bool {
        guard count >= 6 else { return false }
        let mids = gapMiddles()
        let target = position(prev(prev(i)))
        corners[i][axes[i]] = target
        corners[next(i)][axes[i]] = target
        locked.remove(i)
        simplify()
        reanchor(mids, sameWalls: false)
        return true
    }

    /// Lines wall i up with a parallel wall when moving it by d would bring it within 10 cm of that wall's line.
    func align(_ i: Int, offset d: Double) -> (d: Double, guide: Int?) {
        let c = axes[i], target = position(i) + d
        var best: (Double, Int)?
        for j in 0..<count where j != i && axes[j] == c && length(j) > 1e-6 {
            let q = position(j)
            let gap = abs(q - target)
            if gap <= 0.10, abs(q - position(i)) > 1e-9, best == nil || gap < best!.0 { best = (gap, j) }
        }
        guard let (_, j) = best else { return (d, nil) }
        return (position(j) - position(i), j)
    }

    // MARK: - furniture

    /// The smallest a piece may be, each way.
    static let minPiece = 0.1
    /// A turn this close to a quarter turn (so to a wall's direction: every wall runs along x or y) snaps to it.
    static let turnSnap = 5.0 * .pi / 180

    mutating func movePiece(_ k: Int, to c: SIMD2<Double>) { pieces[k].centre = c }

    mutating func resizePiece(_ k: Int, width: Double, depth: Double) {
        pieces[k].width = max(Self.minPiece, width)
        pieces[k].depth = max(Self.minPiece, depth)
    }

    mutating func turnPiece(_ k: Int, to a: Double) {
        let q = (a / (.pi / 2)).rounded() * (.pi / 2)
        pieces[k].turn = abs(a - q) <= Self.turnSnap ? q : a
    }

    /// Moves a piece flush with a wall when one of its edges is within 10 cm of that wall's line (only when it is
    /// square to the room, turned by a quarter turn or none). Returns the wall it lined up with, for the guide line.
    @discardableResult
    mutating func snapPieceToWalls(_ k: Int) -> Int? {
        let pc = pieces[k]
        let quarter = (pc.turn / (.pi / 2)).rounded()
        guard abs(pc.turn - quarter * .pi / 2) < 1e-6 else { return nil }
        let swap = Int(abs(quarter)) % 2 == 1
        let half = SIMD2(swap ? pc.depth : pc.width, swap ? pc.width : pc.depth) / 2
        var guide: Int?
        for c in 0...1 {
            let k2 = 1 - c
            var best: (Double, Int)?
            for j in 0..<count where axes[j] == c {
                let (a, b) = ends(j)
                // The wall must run past the piece's side.
                guard min(a[k2], b[k2]) < pc.centre[k2] + half[k2], max(a[k2], b[k2]) > pc.centre[k2] - half[k2] else { continue }
                for edge in [pc.centre[c] - half[c], pc.centre[c] + half[c]] {
                    let d = position(j) - edge
                    if abs(d) <= 0.10 + 1e-9, best == nil || abs(d) < abs(best!.0) { best = (d, j) }
                }
            }
            if let (d, j) = best {
                pieces[k].centre[c] += d
                guide = guide ?? j
            }
        }
        return guide
    }

    /// A new kind keeps the piece's size and place (Polycam keeps the scanned size when a piece is replaced).
    mutating func setKind(_ k: Int, _ kind: String) { pieces[k].kind = kind }

    /// Adds a piece of `kind` at `c`, 60 by 60 cm and 75 cm tall, and returns its index.
    @discardableResult
    mutating func addPiece(kind: String, at c: SIMD2<Double>) -> Int {
        pieces.append(Piece(kind: kind, centre: c, width: 0.6, depth: 0.6, bottom: floor, top: floor + 0.75, turn: 0))
        return pieces.count - 1
    }

    /// Copies a piece and puts the copy 10 cm beside it: to its right, else its left, else behind or in front,
    /// whichever keeps the whole copy in the room (right when none does). Returns the copy's index.
    @discardableResult
    mutating func duplicatePiece(_ k: Int) -> Int {
        var copy = pieces[k]
        let c = cos(copy.turn), s = sin(copy.turn)
        let across = SIMD2(c, s) * (copy.width + 0.1), along = SIMD2(-s, c) * (copy.depth + 0.1)
        let tries = [across, -across, along, -along].map { copy.centre + $0 }
        copy.centre = tries.first { t in
            var q = copy
            q.centre = t
            return Self.corners(of: q).allSatisfy(contains)
        } ?? tries[0]
        pieces.append(copy)
        return pieces.count - 1
    }

    /// Copies a door or window and puts the copy 30 cm along the same wall, after it, else before it; nil when
    /// the wall has no room for it.
    @discardableResult
    mutating func duplicateGap(_ k: Int) -> Int? {
        let g = gaps[k], L = length(g.wall), step = g.width + 0.3
        let after = g.along + step, before = g.along - step
        let at: Double
        if after <= L - g.width / 2 + 1e-9 { at = after } else if before >= g.width / 2 - 1e-9 { at = before } else { return nil }
        var copy = g
        copy.along = at
        gaps.append(copy)
        return gaps.count - 1
    }

    /// The four corners of a piece, turned.
    static func corners(of pc: Piece) -> [SIMD2<Double>] {
        let c = cos(pc.turn), s = sin(pc.turn)
        return [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { sx, sy in
            let l = SIMD2(sx * pc.width / 2, sy * pc.depth / 2)
            return pc.centre + SIMD2(l.x * c - l.y * s, l.x * s + l.y * c)
        }
    }

    /// Whether a point is inside the outline (on it counts).
    func contains(_ p: SIMD2<Double>) -> Bool {
        var inside = false
        for i in 0..<count {
            let (a, b) = ends(i)
            // On the wall itself.
            let ab = b - a, L2 = (ab * ab).sum()
            if L2 > 0 {
                let u = min(max(((p - a) * ab).sum() / L2, 0), 1)
                let q = a + ab * u
                if ((q - p) * (q - p)).sum() < 1e-12 { return true }
            }
            if (a.y > p.y) != (b.y > p.y), p.x < a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x) { inside.toggle() }
        }
        return inside
    }

    // MARK: - doors and windows

    /// Slides a door or window along its wall, no further than the wall's ends.
    mutating func slideGap(_ k: Int, along: Double) {
        gaps[k].along = along
        clampGap(k)
    }

    /// Sets a door or window's width, never wider than its wall.
    mutating func setGapWidth(_ k: Int, _ w: Double) {
        gaps[k].width = max(Self.minPiece, w)
        clampGap(k)
    }

    /// Sets a door or window's height from its bottom: at least 30 cm, and never past the ceiling.
    mutating func setGapHeight(_ k: Int, _ h: Double) {
        gaps[k].top = min(gaps[k].bottom + max(0.3, h), floor + height)
    }

    /// Adds a door (90 cm wide, floor to 2.03 m) or a window (1.2 m wide, 0.9 m to 2.1 m) in wall `wall` where the
    /// point `p` falls along it, and returns its index.
    @discardableResult
    mutating func addGap(kind: String, wall: Int, near p: SIMD2<Double>) -> Int {
        let door = kind == "door"
        gaps.append(Gap(kind: kind, wall: wall, along: along(wall, p), width: door ? 0.9 : 1.2,
                        bottom: floor + (door ? 0 : 0.9), top: floor + (door ? 2.03 : 2.1)))
        clampGap(gaps.count - 1)
        return gaps.count - 1
    }

    /// How far along wall i the point p falls, from its first corner.
    func along(_ i: Int, _ p: SIMD2<Double>) -> Double {
        let k = 1 - axes[i]
        let (a, b) = ends(i)
        return (p[k] - a[k]) * (b[k] >= a[k] ? 1 : -1)
    }

    /// The point `t` metres along wall i.
    func point(_ i: Int, _ t: Double) -> SIMD2<Double> {
        let (a, b) = ends(i)
        let L = length(i)
        return L > 0 ? a + (b - a) / L * t : a
    }

    private mutating func clampGap(_ k: Int) {
        let L = length(gaps[k].wall)
        gaps[k].width = min(gaps[k].width, L)
        gaps[k].along = min(max(gaps[k].along, gaps[k].width / 2), L - gaps[k].width / 2)
    }

    private func gapMiddles() -> [(SIMD2<Double>, Int)] { gaps.map { (point($0.wall, $0.along), axes[$0.wall]) } }

    /// Puts each door and window back where it was in the room after the outline changed: on the same wall when
    /// the walls kept their numbers, else on the nearest wall running the same way.
    private mutating func reanchor(_ mids: [(SIMD2<Double>, Int)], sameWalls: Bool) {
        for (k, (m, ax)) in mids.enumerated() {
            if !sameWalls {
                var best = (Double.infinity, gaps[k].wall)
                for j in 0..<count where axes[j] == ax && length(j) > 1e-6 {
                    let t = min(max(along(j, m), 0), length(j))
                    let q = point(j, t)
                    let d = ((q - m) * (q - m)).sum()
                    if d < best.0 { best = (d, j) }
                }
                gaps[k].wall = best.1
            }
            // A door or window whose wall was squeezed shorter than the smallest it may be (a step dragged flush
            // leaves its side walls with no length) goes to the nearest wall running the same way that has room.
            if sameWalls && length(gaps[k].wall) < Self.minPiece {
                var best = (Double.infinity, gaps[k].wall)
                for j in 0..<count where axes[j] == ax && length(j) >= Self.minPiece {
                    let q = point(j, min(max(along(j, m), 0), length(j)))
                    let d = ((q - m) * (q - m)).sum()
                    if d < best.0 { best = (d, j) }
                }
                gaps[k].wall = best.1
            }
            gaps[k].along = along(gaps[k].wall, m)
            clampGap(k)
        }
    }

    // MARK: - to and from a scan result

    static func snap(_ v: Double, fast: Bool) -> Double {
        let step = fast ? 0.05 : 0.01
        return (v / step).rounded() * step
    }

    /// The plan of a scan's room; nil when the scan found no closed square-cornered room (Edit Room isn't offered).
    init?(method m: RGBScanResult.Method) {
        guard m.fit.ok, let walls = m.fit.walls, walls.count >= 4,
              walls.allSatisfy({ $0.a.count >= 2 && $0.b.count >= 2 && ($0.axis == 0 || $0.axis == 1) }) else { return nil }
        let n = walls.count
        for i in 0..<n {
            let w = walls[i], nx = walls[(i + 1) % n]
            // Closed, alternating, and each wall straight along its axis to 2 cm.
            guard abs(w.b[0] - nx.a[0]) < 0.02, abs(w.b[1] - nx.a[1]) < 0.02, w.axis != nx.axis,
                  abs(w.a[w.axis] - w.b[w.axis]) < 0.02 else { return nil }
        }
        var c = walls.map { SIMD2($0.a[0], $0.a[1]) }
        for i in 0..<n {
            let ax = walls[i].axis
            let v = (walls[i].a[ax] + walls[i].b[ax]) / 2
            c[i][ax] = v
            c[(i + 1) % n][ax] = v
        }
        self.init(corners: c, axes: walls.map(\.axis), height: m.heightFromDepth ?? m.fit.height ?? 2.4,
                  floor: m.fit.floor ?? 0)
        pieces = (m.furniture ?? []).map {
            Piece(kind: $0.kind, centre: SIMD2(($0.x0 + $0.x1) / 2, ($0.y0 + $0.y1) / 2), width: $0.x1 - $0.x0,
                  depth: $0.y1 - $0.y0, bottom: $0.bottom, top: $0.top, turn: $0.turn ?? 0)
        }
        for o in m.openings ?? [] where o.a.count >= 2 && o.b.count >= 2 {
            let a = SIMD2(o.a[0], o.a[1]), b = SIMD2(o.b[0], o.b[1])
            let mid = (a + b) / 2, ax = abs(b.x - a.x) < abs(b.y - a.y) ? 0 : 1
            var best = (Double.infinity, -1)
            for j in 0..<count where axes[j] == ax {
                let q = point(j, min(max(along(j, mid), 0), length(j)))
                let d = ((q - mid) * (q - mid)).sum()
                if d < best.0 { best = (d, j) }
            }
            guard best.1 >= 0 else { continue }
            gaps.append(Gap(kind: o.kind, wall: best.1, along: along(best.1, mid),
                            width: ((b - a) * (b - a)).sum().squareRoot(), bottom: o.bottom, top: o.top))
            clampGap(gaps.count - 1)
        }
    }

    /// The fixed room as a result method named Fixed, from the method it was opened from.
    func method(from base: RGBScanResult.Method) -> RGBScanResult.Method {
        var m = base
        m.name = "Fixed"
        m.fit.walls = (0..<count).map { i in
            let (a, b) = ends(i)
            return RGBRoomFit.Wall(a: [a.x, a.y], b: [b.x, b.y], axis: axes[i], length: length(i), seen: 1)
        }
        m.fit.area = area
        m.fit.height = height
        m.fit.ceiling = floor + height
        m.fit.closed = true
        m.fit.seenShare = 1
        m.heightFromDepth = height
        m.furniture = pieces.map {
            RGBFurniture.Box(x0: $0.centre.x - $0.width / 2, x1: $0.centre.x + $0.width / 2,
                             y0: $0.centre.y - $0.depth / 2, y1: $0.centre.y + $0.depth / 2,
                             bottom: $0.bottom, top: $0.top, kind: $0.kind, cells: 0,
                             turn: abs($0.turn) < 1e-9 ? nil : $0.turn)
        }
        m.openings = gaps.map {
            let a = point($0.wall, $0.along - $0.width / 2), b = point($0.wall, $0.along + $0.width / 2)
            return RGBFurniture.Opening(kind: $0.kind, a: [a.x, a.y], b: [b.x, b.y], bottom: $0.bottom, top: $0.top)
        }
        return m
    }

    // MARK: - keeping the outline tidy

    /// Drops walls with no length and joins neighbours on one line, keeping at least four walls; the axes are
    /// worked out again from the walls' directions.
    mutating func simplify() {
        func dropCorner(_ r: Int) {
            let n = count
            corners.remove(at: r)
            axes.remove(at: r)
            // Walls r-1 and r become one (wall r-1); neither keeps a lock, since its length changed.
            locked = Set(locked.compactMap { w in w == r || w == (r - 1 + n) % n ? nil : (w > r ? w - 1 : w) })
        }
        var changed = true
        while changed && count > 4 {
            changed = false
            for j in 0..<count where length(j) < 1e-6 {
                dropCorner(next(j)); changed = true; break
            }
            if changed { continue }
            for j in 0..<count {
                let (a, b) = ends(j), (_, c) = ends(next(j))
                let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
                if abs(cross) < 1e-9 { dropCorner(next(j)); changed = true; break }
            }
        }
        for j in 0..<count where length(j) > 1e-6 {
            let (a, b) = ends(j)
            axes[j] = abs(b.y - a.y) > abs(b.x - a.x) ? 0 : 1
        }
        for j in 0..<count where length(j) <= 1e-6 { axes[j] = 1 - axes[prev(j)] }
    }
}
#endif
