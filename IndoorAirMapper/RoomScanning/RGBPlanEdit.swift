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
    var height: Double
    /// The floor's height in the fit's world (z up), so heights of pieces and openings can be kept as the scan had.
    var floor: Double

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
        corners[i][c] = to
        corners[next(i)][c] = to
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
    /// then locks it.
    @discardableResult
    mutating func setLength(_ i: Int, _ L: Double) -> Bool {
        guard L > 0.05 else { return false }
        locked.remove(i)
        let k = 1 - axes[i]
        let (a, b) = ends(i)
        let s: Double = b[k] >= a[k] ? 1 : -1
        var t = self
        if t.moveWall(next(i), by: a[k] + s * L - b[k]) {
            self = t
        } else if moveWall(prev(i), by: b[k] - s * L - a[k]) {
        } else { return false }
        locked.insert(i)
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
        let at = i + 1
        corners.insert(contentsOf: [p1, p1, p2, p2], at: at)
        axes.insert(contentsOf: [1 - a0, a0, 1 - a0, a0], at: at)
        locked = Set(locked.compactMap { $0 == i ? nil : ($0 > i ? $0 + 4 : $0) })
        return i + 2
    }

    /// Flattens a step: wall i goes back onto the line of the wall two before it, and the walls left with no
    /// length are dropped. Refused when the room would have fewer than four walls.
    @discardableResult
    mutating func removeStep(_ i: Int) -> Bool {
        guard count >= 6 else { return false }
        let target = position(prev(prev(i)))
        corners[i][axes[i]] = target
        corners[next(i)][axes[i]] = target
        locked.remove(i)
        simplify()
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
