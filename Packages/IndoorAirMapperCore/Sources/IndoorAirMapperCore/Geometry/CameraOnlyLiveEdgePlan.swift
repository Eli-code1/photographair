import Foundation
import simd

/// Which lines the camera-only scan (a test build only) draws over the camera, and the walls its doors and windows go
/// on. Points are in the fit world: x and y across the floor, z up. Display only: nothing here changes what is
/// measured or saved.
///
/// ARKit's own wall surfaces ("live" walls) are drawn from the live floor to the live top. A wall traced from the
/// pictures that runs along a live wall is drawn on that live wall, at its heights, over the stretch it covers, so the
/// two join with no step or gap; the rest of every live wall stays. A traced wall along no live wall is drawn where
/// it was traced. Corners stand only where walls turn. A memory of the last looks keeps a stretch from flickering
/// when a distance or a length sits right at a limit (Codex, 2026-12-15).
public enum CameraOnlyLiveEdgePlan {
    public typealias Point = SIMD2<Double>
    /// Ends of a traced wall, and whether a picture showed its top and its foot.
    public typealias TracedWall = (Point, Point, Bool, Bool)

    public struct Line: Equatable, Sendable {
        public var a: SIMD3<Double>
        public var b: SIMD3<Double>
        /// A picture showed this edge (drawn solid), or it's only implied by the other edge of its wall (dashed).
        public var seen: Bool
    }

    public struct Result: Sendable {
        public var lines: [Line] = []
        /// The walls as drawn, one per foot line: where doors and windows are placed.
        public var walls: [(Point, Point)] = []
        public init() {}
    }

    /// What the last looks decided, so a decision right at a limit holds.
    public struct Memory: Sendable {
        struct Kept: Sendable {
            var p: Point
            var q: Point
            var yes: Bool
            var age: Int
        }
        var matches: [Kept] = []
        var gaps: [Kept] = []
        public init() {}
        public var isEmpty: Bool { matches.isEmpty && gaps.isEmpty }
    }

    /// Corners closer than this are one corner.
    public static let cornerMerge = 0.15
    /// A traced wall runs along a live wall within this angle and this distance (looser once it has, stricter once
    /// it hasn't).
    public static let alongAngle = 15.0 * .pi / 180
    public static let alongDistance = 0.3
    static let holdAngle = 20.0 * .pi / 180
    static let holdDistance = 0.4
    static let refuseDistance = 0.2
    /// A live stretch left beside a traced one is drawn when at least this long (or this once drawn, or this once
    /// joined to the traced stretch); shorter, the traced stretch takes it in.
    public static let shortest = 0.2
    static let holdShortest = 0.15
    static let refuseShortest = 0.25
    /// Looks a memory lasts without being seen again.
    static let remembered = 3
    static let sameMatch = 0.2
    static let sameGap = 0.15

    /// Without a memory, as for a single look.
    public static func lines(live: [(Point, Point)], floor: Double, top: Double, traced: [TracedWall], corners: [Point],
                             tracedFloor: Double, tracedTop: Double) -> [Line] {
        var memory = Memory()
        return plan(live: live, floor: floor, top: top, traced: traced, corners: corners, tracedFloor: tracedFloor,
                    tracedTop: tracedTop, memory: &memory).lines
    }

    public static func plan(live: [(Point, Point)], floor: Double, top: Double, traced: [TracedWall], corners: [Point],
                            tracedFloor: Double, tracedTop: Double, memory: inout Memory) -> Result {
        guard !(live.isEmpty && traced.isEmpty) else {
            memory = Memory()
            return Result()
        }
        func p3(_ v: Point, _ z: Double) -> SIMD3<Double> { SIMD3(v.x, v.y, z) }
        var out = Result()
        var usedMatches: [Memory.Kept] = [], usedGaps: [Memory.Kept] = []

        struct Span { var lo: Double; var hi: Double; var top: Bool; var foot: Bool; var drawn: Bool }
        var spans: [[Span]] = live.map { _ in [] }
        // Only a real turn is an anchor. The end of an isolated or split wall is not.
        func connected(_ e: Point, direction: Point) -> Bool {
            live.contains { a, b in
                (simd_distance(e, a) < 0.001 || simd_distance(e, b) < 0.001)
                    && simd_distance(a, b) > 1e-6 && abs(simd_dot(direction, simd_normalize(b - a))) < cos(alongAngle)
            }
        }
        var free: [(origin: Point, direction: Point, spans: [Span])] = []
        // Each traced wall: the live walls it runs along (all of them hide their stretch; the nearest draws it).
        for (ta, tb, topSeen, footSeen) in traced {
            let tl = simd_distance(ta, tb)
            guard tl > 1e-6 else { continue }
            let td = (tb - ta) / tl, tmid = (ta + tb) / 2
            var along: [(i: Int, off: Double)] = []
            for (i, (a, b)) in live.enumerated() {
                let L = simd_distance(a, b)
                guard L > 1e-6 else { continue }
                let d = (b - a) / L, n = Point(-d.y, d.x), lmid = (a + b) / 2
                let off = max(abs(simd_dot(ta - a, n)), abs(simd_dot(tb - a, n)))
                let s0 = simd_dot(ta - a, d), s1 = simd_dot(tb - a, d)
                guard min(max(s0, s1), L) - max(min(s0, s1), 0) > 0.05 else { continue }
                let before = memory.matches.first { simd_distance($0.p, lmid) < sameMatch && simd_distance($0.q, tmid) < sameMatch }
                let (angle, dist) = before.map { $0.yes ? (holdAngle, holdDistance) : (alongAngle, refuseDistance) }
                    ?? (alongAngle, alongDistance)
                let parallel = abs(simd_dot(td, d)) >= cos(angle)
                let yes = parallel && off <= dist
                if parallel && off <= holdDistance { usedMatches.append(.init(p: lmid, q: tmid, yes: yes, age: 0)) }
                if yes { along.append((i, off)) }
            }
            guard let nearest = along.min(by: { $0.off < $1.off }) else {
                // A trace can overlap an earlier one even before ARKit supplies a wall.
                let group = free.firstIndex { g in
                    let n = Point(-g.direction.y, g.direction.x)
                    return abs(simd_dot(ta - g.origin, n)) < 1e-6 && abs(simd_dot(tb - g.origin, n)) < 1e-6
                } ?? free.count
                if group == free.count { free.append((ta, td, [])) }
                let x = simd_dot(ta - free[group].origin, free[group].direction)
                let y = simd_dot(tb - free[group].origin, free[group].direction)
                free[group].spans.append(Span(lo: min(x, y), hi: max(x, y), top: topSeen, foot: footSeen, drawn: true))
                continue
            }
            // Prefer a connected wall over a duplicate just a few centimetres closer.
            let best = along.filter { match in
                guard match.off <= nearest.off + cornerMerge else { return false }
                let (a, b) = live[match.i], d = simd_normalize(b - a)
                return connected(a, direction: d) || connected(b, direction: d)
            }.min(by: { $0.off < $1.off })?.i ?? nearest.i
            for (i, _) in along {
                let (a, b) = live[i], L = simd_distance(a, b), d = (b - a) / L
                let s0 = simd_dot(ta - a, d), s1 = simd_dot(tb - a, d)
                var lo = min(s0, s1), hi = max(s0, s1)
                if i == best {
                    // The far end may be on a different fragment of the same wall.
                    for match in along {
                        let (u, v) = live[match.i]
                        for e in [u, v] where abs(simd_dot(e - a, Point(-d.y, d.x))) < 0.001 {
                            let x = simd_dot(e - a, d)
                            let gap = min(abs(x - lo), abs(x - hi))
                            // Match the short-gap rule, including a trace that ends on a second fragment.
                            guard gap <= cornerMerge + 1e-9 || (x < lo || x > hi) && gap < shortest else { continue }
                            guard connected(e, direction: d) else { continue }
                            if abs(x - lo) < abs(x - hi) { lo = x } else { hi = x }
                        }
                    }
                }
                spans[i].append(Span(lo: lo, hi: hi, top: topSeen, foot: footSeen, drawn: i == best))
            }
        }
        for g in free {
            let joined = union(g.spans.map { ($0.lo, $0.hi, $0.top, $0.foot) })
            func point(_ x: Double) -> Point { g.origin + g.direction * x }
            for (segments, z) in [(joined.foot, tracedFloor), (joined.top, tracedTop)] {
                for (lo, hi, seen) in segments {
                    out.lines.append(Line(a: p3(point(lo), z), b: p3(point(hi), z), seen: seen))
                }
            }
            for (lo, hi) in joined.covered { out.walls.append((point(lo), point(hi))) }
        }

        // Each live wall: its traced stretches, and the live pieces between them.
        for (i, (a, b)) in live.enumerated() {
            let L = simd_distance(a, b)
            guard L > 1e-6 else { continue }
            let d = (b - a) / L
            func at(_ s: Double) -> Point { a + d * s }
            var drawn = spans[i].filter(\.drawn).sorted { $0.lo < $1.lo }
            // Where the stretches cover the wall (all of them), as one sorted list of covered intervals.
            var covered: [(Double, Double)] = []
            for s in spans[i].sorted(by: { $0.lo < $1.lo }) {
                let lo = max(0, s.lo), hi = min(L, s.hi)
                guard hi > lo else { continue }
                if let last = covered.last, lo <= last.1 { covered[covered.count - 1].1 = max(last.1, hi) } else { covered.append((lo, hi)) }
            }
            var pieces: [(Double, Double)] = []
            var cursor = 0.0
            for (k, c) in (covered + [(L, L)]).enumerated() {
                let gap = (cursor, c.0)
                defer { cursor = max(cursor, c.1) }
                let len = gap.1 - gap.0
                guard len > 1e-9 else { continue }
                if covered.isEmpty { pieces.append(gap); continue }
                let mid = at((gap.0 + gap.1) / 2)
                let before = memory.gaps.first { simd_distance($0.p, mid) < sameGap }
                let need = before.map { $0.yes ? holdShortest : refuseShortest } ?? shortest
                let shown = len >= need
                usedGaps.append(.init(p: mid, q: mid, yes: shown, age: 0))
                if shown { pieces.append(gap); continue }
                // Too short to draw: the drawn stretch beside it reaches over it.
                if let j = drawn.firstIndex(where: { abs($0.hi - gap.0) < 1e-9 || ($0.hi >= gap.0 - 1e-9 && $0.hi <= gap.1) }) {
                    drawn[j].hi = max(drawn[j].hi, gap.1)
                } else if let j = drawn.firstIndex(where: { abs($0.lo - gap.1) < 1e-9 || ($0.lo <= gap.1 + 1e-9 && $0.lo >= gap.0) }) {
                    drawn[j].lo = min(drawn[j].lo, gap.0)
                }
                _ = k
            }
            // Codex, 2026-12-16: traces overlapping on one wall drew the overlap twice (13 m of roof on a 12 m room,
            // with two loose ends). The drawn stretches are joined: each edge is drawn once, and each piece of it is
            // seen where any trace over it saw that edge.
            let joinedSpans = union(drawn.map { ($0.lo, $0.hi, $0.top, $0.foot) })
            for (lo, hi, seen) in joinedSpans.foot {
                out.lines.append(Line(a: p3(at(lo), floor), b: p3(at(hi), floor), seen: seen))
            }
            for (lo, hi, seen) in joinedSpans.top {
                out.lines.append(Line(a: p3(at(lo), top), b: p3(at(hi), top), seen: seen))
            }
            for (lo, hi) in joinedSpans.covered {
                out.walls.append((at(lo), at(hi)))
            }
            for (lo, hi) in pieces {
                let u = at(lo), v = at(hi)
                out.lines.append(Line(a: p3(u, floor), b: p3(v, floor), seen: true))
                out.lines.append(Line(a: p3(u, top), b: p3(v, top), seen: true))
                out.walls.append((u, v))
            }
        }

        // Corners: the traced ones (at the live heights when they stand on a live wall a traced stretch is drawn on),
        // then the live walls' own ends where they turn and no traced wall runs past them.
        // Codex, 2026-12-16: a traced corner on a live wall stood where it was traced, a few centimetres off the
        // drawn edges (which are drawn on the live wall), joined to nothing. It now stands on them: on the nearest
        // drawn end within `cornerMerge`, else on the live wall it stands by.
        let drawnOn = live.indices.filter { spans[$0].contains(where: \.drawn) }
        let drawnEnds = out.walls.flatMap { [$0.0, $0.1] }
        var ends: [Point] = []
        for traced in corners {
            var e = traced
            var onLive = false
            var nearest = holdDistance
            for i in drawnOn {
                let (a, b) = live[i], L = simd_distance(a, b), d = (b - a) / L
                let s = simd_dot(traced - a, d), off = abs(simd_dot(traced - a, Point(-d.y, d.x)))
                guard off <= nearest, s > -cornerMerge, s < L + cornerMerge else { continue }
                nearest = off
                onLive = true
                e = a + d * s
            }
            if onLive, let end = drawnEnds.min(by: { simd_distance($0, traced) < simd_distance($1, traced) }),
               simd_distance(end, traced) < cornerMerge {
                e = end
            }
            guard !ends.contains(where: { simd_distance($0, e) < cornerMerge }) else { continue }
            ends.append(e)
            out.lines.append(Line(a: p3(e, onLive ? floor : tracedFloor), b: p3(e, onLive ? top : tracedTop), seen: true))
        }
        for (a, b) in live {
            for e in [a, b] where !ends.contains(where: { simd_distance($0, e) < cornerMerge }) {
                guard turns(at: e, live: live), !insideTraced(e, along: b - a, traced) else { continue }
                ends.append(e)
                out.lines.append(Line(a: p3(e, floor), b: p3(e, top), seen: true))
            }
        }

        // The memory: what this look decided, and the earlier decisions not seen again for up to three looks.
        func carry(_ old: [Memory.Kept], _ new: [Memory.Kept], same: Double) -> [Memory.Kept] {
            new + old.compactMap { k in
                guard !new.contains(where: { simd_distance($0.p, k.p) < same && simd_distance($0.q, k.q) < same }),
                      k.age + 1 <= remembered else { return nil }
                var k = k
                k.age += 1
                return k
            }
        }
        memory.matches = carry(memory.matches, usedMatches, same: sameMatch)
        memory.gaps = carry(memory.gaps, usedGaps, same: sameGap)
        return out
    }

    /// Drawn stretches along one wall, joined: the foot and the top as pieces with what was seen over each (seen by
    /// any stretch over it is seen; touching pieces seen alike are one line), and the covered intervals as wholes.
    static func union(_ spans: [(lo: Double, hi: Double, top: Bool, foot: Bool)])
        -> (foot: [(Double, Double, Bool)], top: [(Double, Double, Bool)], covered: [(Double, Double)]) {
        var cuts: [Double] = []
        for c in spans.flatMap({ [$0.lo, $0.hi] }).sorted() where cuts.last.map({ c - $0 > 1e-9 }) ?? true {
            cuts.append(c)
        }
        var foot: [(Double, Double, Bool)] = [], top: [(Double, Double, Bool)] = [], covered: [(Double, Double)] = []
        func add(_ list: inout [(Double, Double, Bool)], _ lo: Double, _ hi: Double, _ seen: Bool) {
            if let last = list.last, abs(last.1 - lo) < 1e-9, last.2 == seen { list[list.count - 1].1 = hi } else { list.append((lo, hi, seen)) }
        }
        for (lo, hi) in zip(cuts, cuts.dropFirst()) {
            let over = spans.filter { $0.lo <= lo + 1e-9 && $0.hi >= hi - 1e-9 }
            guard !over.isEmpty else { continue }
            add(&foot, lo, hi, over.contains(where: \.foot))
            add(&top, lo, hi, over.contains(where: \.top))
            if let last = covered.last, abs(last.1 - lo) < 1e-9 { covered[covered.count - 1].1 = hi } else { covered.append((lo, hi)) }
        }
        return (foot, top, covered)
    }

    /// Whether the live walls ending at e turn there (a lone end counts), rather than carrying straight on.
    static func turns(at e: Point, live: [(Point, Point)]) -> Bool {
        let dirs = live.compactMap { (a, b) -> Point? in
            guard simd_distance(a, e) < cornerMerge || simd_distance(b, e) < cornerMerge, simd_distance(a, b) > 1e-6 else { return nil }
            return simd_normalize(b - a)
        }
        guard dirs.count >= 2 else { return true }
        return dirs.dropFirst().contains { abs(simd_dot($0, dirs[0])) < cos(alongAngle) }
    }

    /// Whether e lies inside a traced wall that runs along `direction`, away from that wall's own ends.
    static func insideTraced(_ e: Point, along direction: Point, _ traced: [TracedWall]) -> Bool {
        guard simd_length(direction) > 1e-6 else { return false }
        let d = simd_normalize(direction)
        return traced.contains { ta, tb, _, _ in
            let tl = simd_distance(ta, tb)
            guard tl > 1e-6 else { return false }
            let td = (tb - ta) / tl, s = simd_dot(e - ta, td)
            return abs(simd_dot(td, d)) >= cos(alongAngle) && abs(simd_dot(e - ta, Point(-td.y, td.x))) <= alongDistance
                && s > cornerMerge && s < tl - cornerMerge
        }
    }
}
