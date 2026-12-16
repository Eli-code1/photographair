#if DEBUG
import Foundation
import simd

/// Furniture as boxes, from what the camera-only scan saw inside the room (test build only). Points come from the
/// depth models scaled by the iPhone's points when there are any, else from the iPhone's points alone, each with the
/// camera that saw it. In the room's own frame (the fit's `rot`) a 5 cm voxel grid from the floor to 2.2 m counts,
/// for every voxel, the sightings that ended there and the sight lines that passed through it; a voxel is solid when
/// sightings end there often and more often than lines pass through (noisy points above the floor get cleared by
/// the lines that pass them, the way a LiDAR scan clears empty space). Columns with solid voxels 15 cm or more above
/// the floor, at least 25 cm from the walls, join into pieces; each piece becomes a box up to its taller columns.
/// A guess at what it is comes from its size alone.
enum RGBFurniture {
    struct Box: Codable, Sendable {
        var x0: Double, x1: Double, y0: Double, y1: Double  // the room's own frame (rotated), metres
        var bottom: Double, top: Double  // fit world z
        var kind: String
        var cells: Int
        /// Turned this far (radians) about its centre, in the room's frame; nil for square to the room. Only the
        /// floor plan editor turns a box: x0 to y1 are then its size before turning.
        var turn: Double?
    }

    static let voxel = 0.05
    /// Kept clear of the walls: nine in ten fitted walls sit within 25 cm of the real one (the 40 test rooms).
    static let margin = 0.25

    static func find(sets: [RGBRoomFit.PointSet], fit: RGBRoomFit.Result, dense: Bool, rawPoints: [SIMD3<Double>] = []) -> [Box] {
        guard fit.ok, let walls = fit.walls, let rot = fit.rot, let floorZ = fit.floor, walls.count >= 3 else { return [] }
        let R = simd_double2x2(rows: [SIMD2(rot[0][0], rot[0][1]), SIMD2(rot[1][0], rot[1][1])])
        let poly = walls.map { SIMD2($0.a[0], $0.a[1]) }
        let lo = SIMD2(poly.map(\.x).min()!, poly.map(\.y).min()!) - 0.2
        let hi = SIMD2(poly.map(\.x).max()!, poly.map(\.y).max()!) + 0.2
        let nx = Int(((hi.x - lo.x) / voxel).rounded(.up)), ny = Int(((hi.y - lo.y) / voxel).rounded(.up))
        let ceilingZ = fit.ceiling ?? floorZ + 2.4
        // Furniture is looked for up to 1.9 m: above that the iPhone's points are mostly the walls' and the
        // ceiling's, and once the ceiling read right (2026-12-12) boxes grew 70 to 130 cm too tall.
        let topZ = min(floorZ + 1.9, ceilingZ - 0.2)
        let nz = Int(((topZ - floorZ) / voxel).rounded(.down))
        guard nx > 2, ny > 2, nz > 4, nx * ny * nz < 8_000_000 else { return [] }

        // Cells inside the outline and 10 cm or more from it.
        var inside = [Bool](repeating: false, count: nx * ny)
        for i in 0..<nx { for j in 0..<ny {
            let c = lo + SIMD2((Double(i) + 0.5) * voxel, (Double(j) + 0.5) * voxel)
            guard contains(poly, c) else { continue }
            var dmin = Double.infinity
            for k in poly.indices { dmin = min(dmin, segDist(c, poly[k], poly[(k + 1) % poly.count])) }
            inside[i * ny + j] = dmin >= margin
        } }

        // Sightings that end in each voxel, and sight lines that pass through it.
        var hits = [UInt16](repeating: 0, count: nx * ny * nz)
        var through = [UInt16](repeating: 0, count: nx * ny * nz)
        func local(_ p: SIMD3<Double>) -> SIMD3<Double> {
            let q = R * SIMD2(p.x, p.y) - lo
            return SIMD3(q.x / voxel, q.y / voxel, (p.z - floorZ) / voxel)
        }
        func index(_ v: SIMD3<Double>) -> Int? {
            let i = Int(v.x.rounded(.down)), j = Int(v.y.rounded(.down)), k = Int(v.z.rounded(.down))
            guard i >= 0, i < nx, j >= 0, j < ny, k >= 0, k < nz else { return nil }
            return (i * ny + j) * nz + k
        }
        for s in sets {
            let c = local(s.cam)
            for p in s.P {
                let e = local(p)
                if let k = index(e) { hits[k] &+= hits[k] < .max ? 1 : 0 }
                let d = e - c
                let L = simd_length(d)
                guard L > 3, L < 100 else { continue }  // 15 cm to 5 m, in voxels
                let n = Int(L * 2)  // half a voxel a step
                var last = -1
                for t in 0..<(n - 3) {  // stop 1.5 voxels short of the sighting
                    guard let k = index(c + d * (Double(t) / Double(n))) else { continue }
                    if k != last { through[k] &+= through[k] < .max ? 1 : 0; last = k }
                }
            }
        }
        let need: UInt16 = dense ? 3 : 1
        // Columns with a solid voxel 15 cm or more above the floor; the column's top is its highest solid voxel.
        var occ = [Bool](repeating: false, count: nx * ny)
        var colTop = [Double](repeating: 0, count: nx * ny)
        // Solid: sightings end there at least `need` times and outnumber the lines passing through. A column counts
        // with two or more solid voxels 15 cm or more up (noise on the floor is one layer thick).
        for i in 0..<nx { for j in 0..<ny where inside[i * ny + j] {
            var solid = 0, top = -1
            for k in 3..<nz {
                let v = (i * ny + j) * nz + k
                if hits[v] >= need && hits[v] >= through[v] { solid += 1; top = k }
            }
            if solid >= (dense ? 2 : 1) {
                occ[i * ny + j] = true
                colTop[i * ny + j] = floorZ + (Double(top) + 1) * voxel
            }
        } }
        if !dense { occ = erode(dilate(occ, nx, ny), nx, ny).enumerated().map { $0.element && inside[$0.offset] } }
        var label = [Int](repeating: -1, count: nx * ny)
        var boxes: [Box] = []
        var pieces = 0
        for start in occ.indices where occ[start] && label[start] < 0 {
            var stack = [start], members: [Int] = []
            label[start] = pieces
            pieces += 1
            while let k = stack.popLast() {
                members.append(k)
                let i = k / ny, j = k % ny
                for (di, dj) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let a = i + di, b = j + dj
                    guard a >= 0, a < nx, b >= 0, b < ny else { continue }
                    let n = a * ny + b
                    if occ[n] && label[n] < 0 { label[n] = label[start]; stack.append(n) }
                }
            }
            guard Double(members.count) * voxel * voxel >= 0.06 else { continue }
            let xs = members.map { Double($0 / ny) }.sorted(), ys = members.map { Double($0 % ny) }.sorted()
            func pct(_ v: [Double], _ f: Double) -> Double { v[min(v.count - 1, max(0, Int(Double(v.count) * f)))] }
            let t = members.map { colTop[$0] }.sorted()
            var b = Box(x0: lo.x + pct(xs, 0.02) * voxel, x1: lo.x + (pct(xs, 0.98) + 1) * voxel,
                        y0: lo.y + pct(ys, 0.02) * voxel, y1: lo.y + (pct(ys, 0.98) + 1) * voxel,
                        bottom: floorZ, top: pct(t, 0.8), kind: "object", cells: members.count)
            b.kind = guess(b)
            boxes.append(b)
        }
        guard !dense, !rawPoints.isEmpty, boxes.count > 1 else { return boxes }
        // A missing column of voxels can split one horizontal surface. Require independent
        // sightings across the gap before joining pieces. Proximity alone is insufficient.
        return joiningSupportedTops(boxes, points: rawPoints, rotation: R)
    }

    static func joiningSupportedTops(_ boxes: [Box], points: [SIMD3<Double>], rotation: simd_double2x2) -> [Box] {
        func bridged(_ a: Box, _ b: Box, swap: Bool) -> Bool {
            let end = swap ? a.y1 : a.x1, start = swap ? b.y0 : b.x0
            let gap = start - end
            guard gap > 0.001, gap <= 0.26, abs(a.top-b.top) <= 0.055 else { return false }
            let lo = swap ? max(a.x0,b.x0) : max(a.y0,b.y0)
            let hi = swap ? min(a.x1,b.x1) : min(a.y1,b.y1)
            let span = swap ? max(a.x1-a.x0,b.x1-b.x0) : max(a.y1-a.y0,b.y1-b.y0)
            guard hi-lo >= max(0.35,0.75*span) else { return false }
            var across = Set<Int>(), along = Set<Int>()
            let top = (a.top+b.top)*0.5
            let sections = max(1,Int(ceil(gap/0.10)))
            for p in points where abs(p.z-top) < 0.07 {
                let q = rotation * SIMD2(p.x,p.y)
                let x = swap ? q.y : q.x, y = swap ? q.x : q.y
                guard x > end+0.15*gap, x < start-0.15*gap, y >= lo, y <= hi else { continue }
                along.insert(Int((y-lo)/0.1))
                across.insert(Int((x-end)/gap * Double(sections)))
            }
            return along.count >= (gap <= 0.06 ? 2 : 3) && across.count == sections
        }
        var out: [Box] = []
        for b in boxes {
            guard let k = out.firstIndex(where: { a in
                bridged(a,b,swap:false) || bridged(b,a,swap:false) || bridged(a,b,swap:true) || bridged(b,a,swap:true)
            }) else { out.append(b); continue }
            var a = out[k]
            a.x0 = min(a.x0,b.x0); a.x1 = max(a.x1,b.x1)
            a.y0 = min(a.y0,b.y0); a.y1 = max(a.y1,b.y1)
            a.top = max(a.top,b.top); a.cells += b.cells
            a.kind = guess(a)
            out[k] = a
        }
        return out
    }

    // MARK: - ARKit's flat surfaces

    struct Opening: Codable, Sendable {
        var kind: String  // door or window
        var a: [Double], b: [Double]  // the room's own frame, metres
        var bottom: Double, top: Double  // fit world z
    }

    /// The plane's points in the fit's world.
    private static func world(_ p: RGBCaptureFile.Plane, _ local: [SIMD2<Float>]) -> [SIMD3<Double>] {
        let m = p.transformColumnMajor
        let T = simd_float4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                        SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
        return local.map { q in
            let w = T * SIMD4(q.x, 0, q.y, 1)
            return RGBConvert.fitPoint(SIMD3(w.x, w.y, w.z))
        }
    }

    private static func corners(_ p: RGBCaptureFile.Plane) -> [SIMD2<Float>] {
        let c = SIMD2(p.centerX, p.centerZ), h = SIMD2(p.width / 2, p.height / 2)
        return [c + SIMD2(-h.x, -h.y), c + SIMD2(h.x, -h.y), c + SIMD2(h.x, h.y), c + SIMD2(-h.x, h.y)]
    }

    /// Raised flat surfaces as furniture: ARKit's tables and seats, and unnamed level surfaces 30 cm to 1.3 m up.
    static func fromPlanes(_ planes: [RGBCaptureFile.Plane], fit: RGBRoomFit.Result) -> [Box] {
        guard fit.ok, let walls = fit.walls, let rot = fit.rot, let floorZ = fit.floor else { return [] }
        let R = simd_double2x2(rows: [SIMD2(rot[0][0], rot[0][1]), SIMD2(rot[1][0], rot[1][1])])
        let poly = walls.map { SIMD2($0.a[0], $0.a[1]) }
        var out: [Box] = []
        for p in planes where p.horizontal {
            let outline = stride(from: 0, to: p.boundaryXZ.count - 1, by: 2).map { SIMD2(p.boundaryXZ[$0], p.boundaryXZ[$0 + 1]) }
            let pts = world(p, outline.count >= 3 ? outline : corners(p))
            guard !pts.isEmpty else { continue }
            let z = pts.map(\.z).reduce(0, +) / Double(pts.count)
            let up = z - floorZ
            let q = pts.map { R * SIMD2($0.x, $0.y) }
            var b = Box(x0: q.map(\.x).min()!, x1: q.map(\.x).max()!, y0: q.map(\.y).min()!, y1: q.map(\.y).max()!,
                        bottom: floorZ, top: z, kind: "object", cells: 0)
            let area = (b.x1 - b.x0) * (b.y1 - b.y0)
            guard contains(poly, SIMD2((b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2)), area >= 0.06 else { continue }
            let long = max(b.x1 - b.x0, b.y1 - b.y0)
            switch p.kind {
            case "table": b.kind = "table"
            case "seat": b.kind = long >= 1.3 ? "sofa" : "chair"
            case "none" where up >= 0.3 && up <= 1.3 && area >= 0.15: b.kind = up >= 1.0 ? "storage" : "table"
            default: continue
            }
            guard up >= 0.2 && up <= 1.6 else { continue }
            out.append(b)
        }
        return out
    }

    /// ARKit's doors and windows, on the walls.
    static func openings(_ planes: [RGBCaptureFile.Plane], fit: RGBRoomFit.Result) -> [Opening] {
        guard fit.ok, let rot = fit.rot else { return [] }
        let R = simd_double2x2(rows: [SIMD2(rot[0][0], rot[0][1]), SIMD2(rot[1][0], rot[1][1])])
        return planes.filter { !$0.horizontal && ($0.kind == "door" || $0.kind == "window") }.compactMap { p in
            let pts = world(p, corners(p))
            let q = pts.map { R * SIMD2($0.x, $0.y) }
            var best = (0.0, 0, 0)
            for i in q.indices { for j in q.indices where j > i {
                let d = simd_distance(q[i], q[j])
                if d > best.0 { best = (d, i, j) }
            } }
            guard best.0 >= 0.5 else { return nil }
            // Kept only when it lies on a wall (running the same way within 15 degrees, within 30 cm), and moved
            // onto it: without LiDAR ARKit also calls cupboards and slanted patches doors (Eli's frog room scan h).
            let a = q[best.1], b = q[best.2]
            let d = simd_normalize(b - a)
            let onWall = (fit.walls ?? []).filter { $0.length >= 0.3 }.compactMap { w -> (SIMD2<Double>, SIMD2<Double>)? in
                let wa = SIMD2(w.a[0], w.a[1]), wb = SIMD2(w.b[0], w.b[1])
                let e = simd_normalize(wb - wa), n = SIMD2(-e.y, e.x)
                guard abs(simd_dot(d, e)) > cos(15 * Double.pi / 180),
                      abs(simd_dot(a - wa, n)) < 0.3, abs(simd_dot(b - wa, n)) < 0.3 else { return nil }
                let L = simd_distance(wa, wb)
                let s0 = simd_dot(a - wa, e), s1 = simd_dot(b - wa, e)
                guard max(s0, s1) > 0, min(s0, s1) < L else { return nil }
                if fit.limitedSweep == true {
                    let overlap = min(L, max(s0,s1)) - max(0, min(s0,s1))
                    guard w.seen >= 0.25, overlap >= 0.75 * abs(s1-s0) else { return nil }
                }
                return (wa + e * max(0, min(L, s0)), wa + e * max(0, min(L, s1)))
            }.first
            guard let (pa, pb) = onWall, simd_distance(pa, pb) >= 0.4 else { return nil }
            return Opening(kind: p.kind, a: [pa.x, pa.y], b: [pb.x, pb.y],
                           bottom: pts.map(\.z).min()!, top: pts.map(\.z).max()!)
        }
    }

    /// RoomPlan's way: ARKit's surfaces first, each grown by the solid piece under it (unless that piece is far
    /// bigger) and as tall as it; solid pieces that no surface explains stay only when big (0.25 m2 or more); then
    /// any side within 35 cm of a wall moves to the wall.
    static func combine(planes: [Box], voxels: [Box], fit: RGBRoomFit.Result) -> [Box] {
        func area(_ b: Box) -> Double { max(0, b.x1 - b.x0) * max(0, b.y1 - b.y0) }
        func overlap(_ a: Box, _ b: Box) -> Double {
            max(0, min(a.x1, b.x1) - max(a.x0, b.x0)) * max(0, min(a.y1, b.y1) - max(a.y0, b.y0))
        }
        var out: [Box] = []
        var used = Set<Int>()
        for var p in planes {
            for (k, v) in voxels.enumerated() where overlap(p, v) > 0.3 * min(area(p), area(v)) {
                // A far bigger piece is something else: the surface keeps its own size and top. That piece stays
                // itself when it's furniture-sized (a tall cabinet the table stands against, 4 m2 at most); a
                // bigger blob (the sparse points join half a room into one) is dropped, as before.
                // One of about the surface's size (a desk with its screen) joins it.
                guard area(v) <= 2.5 * area(p) else {
                    if area(v) > 4 { used.insert(k) }
                    continue
                }
                used.insert(k)
                p.top = max(p.top, v.top)
                p.x0 = min(p.x0, v.x0); p.x1 = max(p.x1, v.x1); p.y0 = min(p.y0, v.y0); p.y1 = max(p.y1, v.y1)
            }
            // Two surfaces of one piece (a sofa's two seats): join them.
            if let k = out.firstIndex(where: { overlap($0, p) > 0.3 * min(area($0), area(p)) }) {
                out[k].x0 = min(out[k].x0, p.x0); out[k].x1 = max(out[k].x1, p.x1)
                out[k].y0 = min(out[k].y0, p.y0); out[k].y1 = max(out[k].y1, p.y1)
                out[k].top = max(out[k].top, p.top)
            } else {
                out.append(p)
            }
        }
        for (k, v) in voxels.enumerated() where !used.contains(k) && area(v) >= 0.25 { out.append(v) }
        return out.map { snap($0, fit) }
    }

    /// The furniture the live scan named from the pictures, at the size the pictures gave it, and the other boxes
    /// only where no named piece stands (they are often a piece seen in part, or two pieces joined into one).
    static func name(_ boxes: [Box], by named: [RGBCaptureFile.NamedObject], fit: RGBRoomFit.Result) -> [Box] {
        guard !named.isEmpty, let rot = fit.rot, let floorZ = fit.floor else { return boxes }
        let R = simd_double2x2(rows: [SIMD2(rot[0][0], rot[0][1]), SIMD2(rot[1][0], rot[1][1])])
        let pieces: [Box] = named.compactMap { o in
            guard o.cornersXY.count == 8 else { return nil }
            let r = (0..<4).map { R * SIMD2(o.cornersXY[2 * $0], o.cornersXY[2 * $0 + 1]) }
            return Box(x0: r.map(\.x).min()!, x1: r.map(\.x).max()!, y0: r.map(\.y).min()!, y1: r.map(\.y).max()!,
                       bottom: max(floorZ, o.bottom), top: o.top, kind: o.kind, cells: 0)
        }
        func area(_ b: Box) -> Double { max(0, b.x1 - b.x0) * max(0, b.y1 - b.y0) }
        func overlap(_ a: Box, _ b: Box) -> Double {
            max(0, min(a.x1, b.x1) - max(a.x0, b.x0)) * max(0, min(a.y1, b.y1) - max(a.y0, b.y0))
        }
        let others = boxes.filter { b in !pieces.contains { overlap(b, $0) >= 0.2 * min(area(b), area($0)) } }
        return pieces.map { snap($0, fit) } + others
    }

    static func snap(_ box: Box, _ fit: RGBRoomFit.Result) -> Box {
        guard let walls = fit.walls else { return box }
        var b = box
        for w in walls where w.length >= 0.5 {
            let a = SIMD2(w.a[0], w.a[1]), c = SIMD2(w.b[0], w.b[1])
            if abs(a.x - c.x) < 1e-6 {  // a wall at x, along y
                let lo = min(a.y, c.y), hi = max(a.y, c.y)
                guard min(hi, b.y1) - max(lo, b.y0) > 0.5 * (b.y1 - b.y0) else { continue }
                if a.x >= b.x1 && a.x - b.x1 < 0.35 { b.x1 = a.x - 0.02 }
                if a.x <= b.x0 && b.x0 - a.x < 0.35 { b.x0 = a.x + 0.02 }
            } else if abs(a.y - c.y) < 1e-6 {  // a wall at y, along x
                let lo = min(a.x, c.x), hi = max(a.x, c.x)
                guard min(hi, b.x1) - max(lo, b.x0) > 0.5 * (b.x1 - b.x0) else { continue }
                if a.y >= b.y1 && a.y - b.y1 < 0.35 { b.y1 = a.y - 0.02 }
                if a.y <= b.y0 && b.y0 - a.y < 0.35 { b.y0 = a.y + 0.02 }
            }
        }
        return b
    }

    /// What a box probably is, from its size alone (RoomPlan's names).
    static func guess(_ b: Box) -> String {
        let h = b.top - b.bottom
        let w = b.x1 - b.x0, d = b.y1 - b.y0
        let long = max(w, d), short = min(w, d), area = w * d
        if h >= 1.2 && short <= 0.7 { return "storage" }
        if h >= 0.6 && h <= 0.95 && area >= 0.5 && long >= 0.9 { return "table" }
        if h >= 0.35 && h <= 0.7 && long >= 1.8 && short >= 0.9 { return "bed" }
        if h >= 0.5 && h <= 1.1 && area <= 0.6 && long <= 0.9 { return "chair" }
        if h >= 0.6 && h <= 1.1 && long >= 1.4 && short >= 0.6 { return "sofa" }
        return "object"
    }

    private static func contains(_ poly: [SIMD2<Double>], _ p: SIMD2<Double>) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in poly.indices {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    private static func segDist(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a, L2 = simd_length_squared(ab)
        let t = L2 > 0 ? max(0, min(1, simd_dot(p - a, ab) / L2)) : 0
        return simd_distance(p, a + t * ab)
    }

    private static func dilate(_ m: [Bool], _ nx: Int, _ ny: Int) -> [Bool] {
        var o = m
        for i in 0..<nx { for j in 0..<ny where !m[i * ny + j] {
            outer: for di in -1...1 { for dj in -1...1 {
                let a = i + di, b = j + dj
                if a >= 0, a < nx, b >= 0, b < ny, m[a * ny + b] { o[i * ny + j] = true; break outer }
            } }
        } }
        return o
    }

    private static func erode(_ m: [Bool], _ nx: Int, _ ny: Int) -> [Bool] {
        var o = m
        for i in 0..<nx { for j in 0..<ny where m[i * ny + j] {
            outer: for di in -1...1 { for dj in -1...1 {
                let a = i + di, b = j + dj
                if !(a >= 0 && a < nx && b >= 0 && b < ny && m[a * ny + b]) { o[i * ny + j] = false; break outer }
            } }
        } }
        return o
    }
}
#endif
