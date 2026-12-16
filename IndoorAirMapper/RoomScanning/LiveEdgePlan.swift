import Foundation
import simd

/// Which lines the camera-only scan draws over the camera, worked out apart from the drawing so it can be checked on
/// a Mac. Points are in the fit world (x, y across the floor, z up). Display only: nothing here changes what is
/// measured or saved.
enum LiveEdgePlan {
    struct Line: Equatable {
        var a: SIMD3<Double>
        var b: SIMD3<Double>
        /// A picture showed this edge (solid), or it's only implied by the other edge of the same wall (dashed).
        var seen: Bool
    }

    /// `live` are ARKit's wall surfaces drawn from `floor` to `top`; `traced` are walls traced from the pictures,
    /// with whether a picture showed their top and their foot, drawn from `tracedFloor` to `tracedTop`.
    static func lines(live: [(SIMD2<Double>, SIMD2<Double>)], floor: Double, top: Double,
                      traced: [(SIMD2<Double>, SIMD2<Double>, Bool, Bool)], corners: [SIMD2<Double>],
                      tracedFloor: Double, tracedTop: Double) -> [Line] {
        func p(_ v: SIMD2<Double>, _ z: Double) -> SIMD3<Double> { SIMD3(v.x, v.y, z) }
        var out: [Line] = []
        for (a, b, t, f) in traced {
            out.append(Line(a: p(a, tracedFloor), b: p(b, tracedFloor), seen: f))
            out.append(Line(a: p(a, tracedTop), b: p(b, tracedTop), seen: t))
        }
        // Each live wall, less the stretch a traced wall along it already draws (Codex, 2026-12-15: the first
        // traced wall used to hide every live wall, so 12 lines fell to 2).
        for (a, b) in live {
            for (s, e) in uncovered(a, b, by: traced) {
                let u = a + (b - a) * s, v = a + (b - a) * e
                out.append(Line(a: p(u, floor), b: p(v, floor), seen: true))
                out.append(Line(a: p(u, top), b: p(v, top), seen: true))
            }
        }
        // Corners: the traced ones, then the live walls' own ends, one line per corner. Never where a live wall was
        // cut, where two live walls meet in a straight line, or inside a traced wall running along it.
        var ends: [SIMD2<Double>] = []
        for e in corners where !ends.contains(where: { simd_distance($0, e) < cornerMerge }) {
            ends.append(e)
            out.append(Line(a: p(e, tracedFloor), b: p(e, tracedTop), seen: true))
        }
        for (a, b) in live {
            for e in [a, b] where !ends.contains(where: { simd_distance($0, e) < cornerMerge }) {
                guard turns(at: e, live: live), !insideTraced(e, along: b - a, traced) else { continue }
                ends.append(e)
                out.append(Line(a: p(e, floor), b: p(e, top), seen: true))
            }
        }
        return out
    }

    /// Corners closer than this are one corner.
    static let cornerMerge = 0.15
    /// A traced wall draws over a live one when it runs within this angle of it and this far from it.
    static let alongAngle = 15.0 * .pi / 180
    static let alongDistance = 0.3
    /// Live pieces shorter than this, left between traced stretches, aren't drawn.
    static let shortest = 0.2

    /// Whether the live walls ending at e turn there (a lone end counts), rather than carrying straight on.
    static func turns(at e: SIMD2<Double>, live: [(SIMD2<Double>, SIMD2<Double>)]) -> Bool {
        let dirs = live.compactMap { (a, b) -> SIMD2<Double>? in
            guard simd_distance(a, e) < cornerMerge || simd_distance(b, e) < cornerMerge, simd_distance(a, b) > 1e-6 else { return nil }
            return simd_normalize(b - a)
        }
        guard dirs.count >= 2 else { return true }
        return dirs.dropFirst().contains { abs(simd_dot($0, dirs[0])) < cos(alongAngle) }
    }

    /// Whether e lies inside a traced wall that runs along `direction`, away from that wall's own ends.
    static func insideTraced(_ e: SIMD2<Double>, along direction: SIMD2<Double>,
                             _ traced: [(SIMD2<Double>, SIMD2<Double>, Bool, Bool)]) -> Bool {
        guard simd_length(direction) > 1e-6 else { return false }
        let d = simd_normalize(direction)
        return traced.contains { ta, tb, _, _ in
            let tl = simd_distance(ta, tb)
            guard tl > 1e-6 else { return false }
            let td = (tb - ta) / tl, s = simd_dot(e - ta, td)
            return abs(simd_dot(td, d)) >= cos(alongAngle) && abs(simd_dot(e - ta, SIMD2(-td.y, td.x))) <= alongDistance
                && s > cornerMerge && s < tl - cornerMerge
        }
    }

    /// The parts of the live wall a to b (as fractions from a) that no traced wall along it covers.
    static func uncovered(_ a: SIMD2<Double>, _ b: SIMD2<Double>,
                          by traced: [(SIMD2<Double>, SIMD2<Double>, Bool, Bool)]) -> [(Double, Double)] {
        let L = simd_distance(a, b)
        guard L > 1e-6 else { return [] }
        let d = (b - a) / L, n = SIMD2(-d.y, d.x)
        var covered: [(Double, Double)] = []
        for (ta, tb, _, _) in traced {
            let tl = simd_distance(ta, tb)
            guard tl > 1e-6 else { continue }
            let td = (tb - ta) / tl
            guard abs(simd_dot(td, d)) >= cos(alongAngle),
                  abs(simd_dot(ta - a, n)) <= alongDistance, abs(simd_dot(tb - a, n)) <= alongDistance else { continue }
            let s0 = simd_dot(ta - a, d), s1 = simd_dot(tb - a, d)
            // No margin: a margin left a gap beside an exact match (Codex, 2026-12-15: 2.90 of 3 m drawn).
            let lo = max(0, min(s0, s1)), hi = min(L, max(s0, s1))
            if hi > lo { covered.append((lo, hi)) }
        }
        covered.sort { $0.0 < $1.0 }
        var pieces: [(Double, Double)] = [], at = 0.0
        for (lo, hi) in covered {
            if lo - at >= shortest { pieces.append((at, lo)) }
            at = max(at, hi)
        }
        if L - at >= shortest { pieces.append((at, L)) }
        return pieces.map { ($0.0 / L, $0.1 / L) }
    }
}
