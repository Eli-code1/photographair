#if os(iOS) || os(macOS)
import Foundation
import simd

/// Furniture named from the pictures, for the camera-only test: the picture model that finds the walls
/// (RGBWallLabels, Apple's DETR) also names chairs, sofas, beds, tables, toilets, sinks, fridges, ovens, TVs,
/// cabinets and stairs. Each time a picture is labelled, every ARKit point in view takes a vote for what it landed
/// on; a point is a piece of furniture once two pictures or more agree and most of its votes say so. Points of one
/// kind gather on a 10 cm grid over the floor into boxes along the room's walls (RoomPlan's names). Washers and
/// dryers, dishwashers, bathtubs and fireplaces the model doesn't know, so those stay unnamed.
enum RGBObjects {
    /// RoomPlan's names the picture model can give; index 0 is "anything else".
    static let kinds = ["", "storage", "table", "bed", "chair", "sofa", "toilet", "sink", "refrigerator", "oven",
                        "television", "stairs"]

    static func kind(of name: String) -> UInt8 {
        switch name {
        case "cabinet", "shelf", "counter": return 1
        case "table", "dining table": return 2
        case "bed": return 3
        case "chair": return 4
        case "couch": return 5
        case "toilet": return 6
        case "sink": return 7
        case "refrigerator": return 8
        case "oven": return 9
        case "tv": return 10
        case "stairs": return 11
        default: return 0
        }
    }

    /// A named box: its four corners on the floor (fit world x, y), bottom and top (fit world z).
    struct Found: Sendable {
        var corners: [SIMD2<Double>]
        var bottom: Double, top: Double
        var kind: String
        var points: Int
    }

    /// Per point, how many labelled pictures showed it on each kind (index 0: on anything else). A class, so the
    /// live scan's 30,000 points aren't copied with every picture; used by one picture's work at a time.
    final class Votes<Key: Hashable & Sendable>: @unchecked Sendable {
        private(set) var counts: [Key: [UInt16]] = [:]

        init() {}

        /// Adds one labelled picture's votes for the points in front of the camera, up to `reach` metres away.
        func add(_ L: RGBEdgeTracer.Labels, frame f: RGBRoomFit.Frame, points: [(Key, SIMD3<Double>)],
                          reach: Double = 5) {
            guard L.o.count == L.w * L.h else { return }
            let R = simd_double3x3(columns: (SIMD3(f.pose.columns.0.x, f.pose.columns.0.y, f.pose.columns.0.z),
                                             SIMD3(f.pose.columns.1.x, f.pose.columns.1.y, f.pose.columns.1.z),
                                             SIMD3(f.pose.columns.2.x, f.pose.columns.2.y, f.pose.columns.2.z)))
            let Rt = R.transpose
            let k = ((L.turns % 4) + 4) % 4
            // The saved picture's grid in label pixels: the upright labels turned back k quarter turns.
            let sw = Double(k % 2 == 0 ? L.w : L.h), sh = Double(k % 2 == 0 ? L.h : L.w)
            let n = RGBObjects.kinds.count
            for (key, p) in points {
                let c = Rt * (p - f.position)
                guard c.z > 0.2, c.z < reach else { continue }
                let px = f.fx * c.x / c.z + f.cx, py = f.fy * c.y / c.z + f.cy
                guard px >= 0, py >= 0, px < f.w, py < f.h else { continue }
                // stored label pixel, then back to upright (the inverse of RGBEdgeTracer.picture's turns)
                var x = px * sw / f.w, y = py * sh / f.h, w = sw
                for _ in 0..<k { (x, y) = (y, w - 1 - x); w = (w == sw ? sh : sw) }
                let ux = Int(x), uy = Int(y)
                guard ux >= 0, uy >= 0, ux < L.w, uy < L.h else { continue }
                let v = Int(L.o[uy * L.w + ux])
                guard v < n else { continue }
                counts[key, default: [UInt16](repeating: 0, count: n)][v] &+= 1
            }
        }

        /// The kind a point is, once two pictures or more name it and most of its votes agree.
        func kind(_ key: Key) -> UInt8? {
            guard let row = counts[key] else { return nil }
            let total = row.reduce(0) { $0 + Int($1) }
            guard let best = (1..<row.count).max(by: { row[$0] < row[$1] }) else { return nil }
            let b = Int(row[best])
            return b >= 2 && 2 * b > total ? UInt8(best) : nil
        }
    }

    /// Boxes from named points (fit world), along the room's direction `theta`, standing on `floorZ`. A box starts
    /// at the floor unless its lowest points sit 30 cm or more above it (a TV, wall cabinets). A box needs 80 named
    /// points: on the tuning half of the public homes the wrong boxes had a median of 25 to 140 points and the right
    /// ones 200 to 2,000, and 80 took the boxes drawn right from 60 to 76 percent while the pieces found went from
    /// 65 to 55 percent (6, 40, 80, 120 and 160 tried).
    static func boxes(_ named: [(SIMD3<Double>, UInt8)], floorZ: Double, theta: Double, minPoints: Int = 80) -> [Found] {
        let c = cos(theta), s = sin(theta)
        func room(_ p: SIMD3<Double>) -> SIMD2<Double> { SIMD2(c * p.x + s * p.y, c * p.y - s * p.x) }
        func world(_ r: SIMD2<Double>) -> SIMD2<Double> { SIMD2(c * r.x - s * r.y, s * r.x + c * r.y) }
        let cell = 0.1
        var out: [Found] = []
        for k in 1..<UInt8(kinds.count) {
            let pts = named.filter { $0.1 == k && $0.0.z > floorZ + 0.03 && $0.0.z < floorZ + 2.6 }.map(\.0)
            guard pts.count >= minPoints else { continue }
            var cells: [SIMD2<Int>: [Int]] = [:]
            for (i, p) in pts.enumerated() {
                let r = room(p)
                cells[SIMD2(Int((r.x / cell).rounded(.down)), Int((r.y / cell).rounded(.down))), default: []].append(i)
            }
            // Cells within two of each other join (a gap of one empty cell is the same piece).
            var seen = Set<SIMD2<Int>>()
            for start in cells.keys where !seen.contains(start) {
                var stack = [start], members: [Int] = []
                seen.insert(start)
                while let q = stack.popLast() {
                    members += cells[q] ?? []
                    for dx in -2...2 { for dy in -2...2 {
                        let nb = q &+ SIMD2(dx, dy)
                        if cells[nb] != nil, !seen.contains(nb) { seen.insert(nb); stack.append(nb) }
                    } }
                }
                guard members.count >= minPoints else { continue }
                func pct(_ v: [Double], _ q: Double) -> Double {
                    let s = v.sorted(); return s[min(s.count - 1, max(0, Int(Double(s.count) * q)))]
                }
                let rs = members.map { room(pts[$0]) }, zs = members.map { pts[$0].z }
                let x0 = pct(rs.map(\.x), 0.03), x1 = pct(rs.map(\.x), 0.97)
                let y0 = pct(rs.map(\.y), 0.03), y1 = pct(rs.map(\.y), 0.97)
                guard x1 - x0 >= 0.1 || y1 - y0 >= 0.1 else { continue }
                let low = pct(zs, 0.05)
                let bottom = low > floorZ + 0.3 ? low : floorZ
                let top = pct(zs, 0.95)
                guard top - bottom >= 0.1 else { continue }
                let pad = 0.03
                let corners = [SIMD2(x0 - pad, y0 - pad), SIMD2(x1 + pad, y0 - pad), SIMD2(x1 + pad, y1 + pad),
                               SIMD2(x0 - pad, y1 + pad)].map(world)
                out.append(Found(corners: corners, bottom: bottom, top: top, kind: kinds[Int(k)], points: members.count))
            }
        }
        return out
    }
}
#endif
