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
    }

    static let voxel = 0.05
    /// Kept clear of the walls: nine in ten fitted walls sit within 25 cm of the real one (the 40 test rooms).
    static let margin = 0.25

    static func find(sets: [RGBRoomFit.PointSet], fit: RGBRoomFit.Result, dense: Bool) -> [Box] {
        guard fit.ok, let walls = fit.walls, let rot = fit.rot, let floorZ = fit.floor, walls.count >= 3 else { return [] }
        let R = simd_double2x2(rows: [SIMD2(rot[0][0], rot[0][1]), SIMD2(rot[1][0], rot[1][1])])
        let poly = walls.map { SIMD2($0.a[0], $0.a[1]) }
        let lo = SIMD2(poly.map(\.x).min()!, poly.map(\.y).min()!) - 0.2
        let hi = SIMD2(poly.map(\.x).max()!, poly.map(\.y).max()!) + 0.2
        let nx = Int(((hi.x - lo.x) / voxel).rounded(.up)), ny = Int(((hi.y - lo.y) / voxel).rounded(.up))
        let ceilingZ = fit.ceiling ?? floorZ + 2.4
        let topZ = min(floorZ + 2.2, ceilingZ - 0.2)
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
        return boxes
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
