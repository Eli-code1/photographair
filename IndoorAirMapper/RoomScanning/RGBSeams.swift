#if DEBUG
import Foundation
import simd

/// Straight lines in a picture, for the camera-only test: a small line segment detector written here from the
/// published LSD method (von Gioi and others, 2010): pixels whose gradients run the same way within 22.5 degrees
/// grow into regions, and each long thin region becomes a segment. No outside code.
enum RGBLines {
    struct Segment: Sendable {
        var a: SIMD2<Double>, b: SIMD2<Double>  // pixels
        var pixels: Int
        var length: Double { simd_distance(a, b) }
    }

    /// `g`: grey values, rows of `w`. Segments at least `minLength` pixels long.
    static func detect(_ g: [UInt8], w: Int, h: Int, minLength: Double = 18) -> [Segment] {
        guard w > 4, h > 4, g.count >= w * h else { return [] }
        let n = w * h
        var mag = [Float](repeating: 0, count: n)
        var ang = [Float](repeating: 0, count: n)
        var maxMag: Float = 0
        for y in 0..<(h - 1) {
            for x in 0..<(w - 1) {
                let i = y * w + x
                let A = Float(g[i]), B = Float(g[i + 1]), C = Float(g[i + w]), D = Float(g[i + w + 1])
                let gx = (B + D - A - C) / 2, gy = (C + D - A - B) / 2
                let m = (gx * gx + gy * gy).squareRoot()
                mag[i] = m
                ang[i] = atan2(gx, -gy)  // the level line's direction
                maxMag = max(maxMag, m)
            }
        }
        let rho: Float = 5.2  // LSD's gradient threshold for 8-bit pictures
        guard maxMag > rho else { return [] }
        // Strongest pixels first (1024 bins).
        let bins = 1024
        var bucket = [[Int32]](repeating: [], count: bins)
        for i in 0..<n where mag[i] > rho {
            bucket[min(bins - 1, Int(mag[i] / maxMag * Float(bins - 1)))].append(Int32(i))
        }
        var used = [Bool](repeating: false, count: n)
        let tau: Float = 22.5 * .pi / 180
        var out: [Segment] = []
        var region: [Int] = []
        region.reserveCapacity(4096)
        for b in stride(from: bins - 1, through: 0, by: -1) {
            for s32 in bucket[b] {
                let seed = Int(s32)
                if used[seed] { continue }
                region.removeAll(keepingCapacity: true)
                region.append(seed)
                used[seed] = true
                var sx = cos(ang[seed]), sy = sin(ang[seed])
                var theta = ang[seed]
                var k = 0
                while k < region.count {
                    let p = region[k]
                    k += 1
                    let px = p % w, py = p / w
                    for dy in -1...1 {
                        let yy = py + dy
                        guard yy >= 0, yy < h - 1 else { continue }
                        for dx in -1...1 {
                            let xx = px + dx
                            guard xx >= 0, xx < w - 1, dx != 0 || dy != 0 else { continue }
                            let q = yy * w + xx
                            guard !used[q], mag[q] > rho else { continue }
                            var d = abs(ang[q] - theta)
                            if d > .pi { d = 2 * .pi - d }
                            guard d <= tau else { continue }
                            used[q] = true
                            region.append(q)
                            sx += cos(ang[q]); sy += sin(ang[q])
                            theta = atan2(sy, sx)
                        }
                    }
                }
                guard region.count >= 10, let seg = rectangle(region, w: w, mag: mag, minLength: minLength) else { continue }
                out.append(seg)
            }
        }
        return out
    }

    /// The region's long axis (weighted by gradient) as a segment, if the region is long and thin and filled.
    private static func rectangle(_ r: [Int], w: Int, mag: [Float], minLength: Double) -> Segment? {
        var sw = 0.0, cx = 0.0, cy = 0.0
        for p in r {
            let m = Double(mag[p])
            sw += m; cx += m * Double(p % w); cy += m * Double(p / w)
        }
        cx /= sw; cy /= sw
        var ixx = 0.0, iyy = 0.0, ixy = 0.0
        for p in r {
            let m = Double(mag[p])
            let dx = Double(p % w) - cx, dy = Double(p / w) - cy
            ixx += m * dx * dx; iyy += m * dy * dy; ixy += m * dx * dy
        }
        // The axis with the largest spread.
        let t = 0.5 * atan2(2 * ixy, ixx - iyy)
        let d = SIMD2(cos(t), sin(t)), nrm = SIMD2(-d.y, d.x)
        var lo = Double.infinity, hi = -Double.infinity, wlo = Double.infinity, whi = -Double.infinity
        for p in r {
            let v = SIMD2(Double(p % w) - cx, Double(p / w) - cy)
            let a = simd_dot(v, d), b = simd_dot(v, nrm)
            lo = min(lo, a); hi = max(hi, a); wlo = min(wlo, b); whi = max(whi, b)
        }
        let length = hi - lo, width = max(1, whi - wlo + 1)
        guard length >= minLength, width <= max(4, length / 6),
              Double(r.count) / ((length + 1) * width) >= 0.5 else { return nil }
        let c = SIMD2(cx, cy)
        return Segment(a: c + d * lo, b: c + d * hi, pixels: r.count)
    }
}

/// Where the walls meet the floor, from the lines in the pictures: each line whose two ends both fall on the floor
/// (ARKit's floor height) in front of the camera is laid on the floor; lines running the room's way that several
/// pictures agree on, with the iPhone's points standing on them and few past them, are the walls' floor edges. Plain walls give ARKit
/// few points and no surfaces, but their bottom edge against the floor is usually a clear line.
struct RGBSeamMap: Sendable {
    struct Observation: Sendable {
        var a: SIMD2<Double>, b: SIMD2<Double>  // fit world, on the floor
        var frame: Int
        var camera: SIMD2<Double>  // where the iPhone stood (inside the room)
    }
    private(set) var observations: [Observation] = []
    private var frames = 0
    static let maxObservations = 6000

    /// Lays one picture's lines on the floor. `frame` is the fit frame (its intrinsics for a 256 x 192 picture);
    /// the segments are in a picture `imageW` x `imageH` of the same view.
    mutating func add(_ segments: [RGBLines.Segment], frame f: RGBRoomFit.Frame, imageW: Int, imageH: Int,
                      floorZ: Double) {
        frames += 1
        let sx = f.w / Double(imageW), sy = f.h / Double(imageH)
        let R = simd_double3x3(columns: (SIMD3(f.pose.columns.0.x, f.pose.columns.0.y, f.pose.columns.0.z),
                                         SIMD3(f.pose.columns.1.x, f.pose.columns.1.y, f.pose.columns.1.z),
                                         SIMD3(f.pose.columns.2.x, f.pose.columns.2.y, f.pose.columns.2.z)))
        let o = f.position
        func ray(_ p: SIMD2<Double>) -> SIMD3<Double> {
            simd_normalize(R * SIMD3((p.x * sx - f.cx) / f.fx, (p.y * sy - f.cy) / f.fy, 1))
        }
        // `floorZ` may be the ceiling's height too: lines where the walls meet the ceiling are laid on it the same
        // way, and furniture never hides them (on the owner's 2026-12-13 scan they sat within 3 to 9 cm of the LiDAR walls).
        func onFloor(_ d: SIMD3<Double>) -> SIMD2<Double>? {
            guard floorZ < o.z ? d.z < -0.05 : d.z > 0.05 else { return nil }
            let t = (floorZ - o.z) / d.z
            guard t > 0.2 else { return nil }
            let q = o + t * d
            guard simd_distance(SIMD2(q.x, q.y), SIMD2(o.x, o.y)) < 6 else { return nil }
            return SIMD2(q.x, q.y)
        }
        for s in segments {
            let da = ray(s.a), db = ray(s.b)
            // An upright edge (a door frame, a corner) lies in a plane through the camera that holds "up": skip it.
            let nrm = simd_normalize(simd_cross(da, db))
            guard abs(nrm.z) > 0.35, let a = onFloor(da), let b = onFloor(db), simd_distance(a, b) >= 0.25 else { continue }
            observations.append(Observation(a: a, b: b, frame: frames, camera: SIMD2(o.x, o.y)))
        }
        if observations.count > Self.maxObservations {
            observations.removeFirst(observations.count - Self.maxObservations)
        }
    }

    /// The floor edges found so far (fit world ends and a weight), with the room's direction `theta`. A line counts
    /// when two pictures or more agree on it within 10 cm and the iPhone has points standing on it (within 12 cm,
    /// 25 cm to 2.3 m up): lines on the floor itself (a rug, a tile) have none.
    func walls(theta: Double, points P: [SIMD3<Double>], floorZ: Double) -> [(SIMD2<Double>, SIMD2<Double>, Double)] {
        let c = cos(theta), s = sin(theta)
        let toRoom = simd_double2x2(rows: [SIMD2(c, s), SIMD2(-s, c)])
        let toWorld = toRoom.transpose
        struct Line {
            var axis: Int; var off: Double; var lo: Double; var hi: Double; var w: Double; var frames: Set<Int>
            var side: Double  // summed: plus when the cameras stood on the side of larger offsets
        }
        var lines: [Line] = []
        for ob in observations {
            let p = toRoom * ob.a, q = toRoom * ob.b
            let d = q - p
            let len = simd_length(d)
            let axis = abs(d.x) >= abs(d.y) ? 0 : 1
            guard abs(axis == 0 ? d.y : d.x) / len < sin(10 * Double.pi / 180) else { continue }
            let off = axis == 0 ? (p.y + q.y) / 2 : (p.x + q.x) / 2
            let lo = axis == 0 ? min(p.x, q.x) : min(p.y, q.y), hi = axis == 0 ? max(p.x, q.x) : max(p.y, q.y)
            let cr = toRoom * ob.camera
            let camOff = axis == 0 ? cr.y : cr.x
            lines.append(Line(axis: axis, off: off, lo: lo, hi: hi, w: len, frames: [ob.frame],
                              side: camOff > off ? len : -len))
        }
        lines.sort { $0.w > $1.w }
        var merged: [Line] = []
        for l in lines {
            if let k = merged.firstIndex(where: { $0.axis == l.axis && abs($0.off - l.off) < 0.1
                && min($0.hi, l.hi) - max($0.lo, l.lo) > -0.4 }) {
                let m = merged[k]
                merged[k] = Line(axis: m.axis, off: (m.off * m.w + l.off * l.w) / (m.w + l.w), lo: min(m.lo, l.lo),
                                 hi: max(m.hi, l.hi), w: m.w + l.w, frames: m.frames.union(l.frames), side: m.side + l.side)
            } else {
                merged.append(l)
            }
        }
        // Points standing on each line, counted once over all the points.
        var standing = [Int](repeating: 0, count: merged.count)
        var beyond = [Int](repeating: 0, count: merged.count)
        let candidates = merged.indices.filter { merged[$0].frames.count >= 2 && merged[$0].hi - merged[$0].lo >= 0.4 }
        if !candidates.isEmpty {
            for p in P where p.z > floorZ + 0.25 && p.z < floorZ + 2.3 {
                let r = toRoom * SIMD2(p.x, p.y)
                for k in candidates {
                    let l = merged[k]
                    let (along, across) = l.axis == 0 ? (r.x, r.y) : (r.y, r.x)
                    guard along > l.lo - 0.1, along < l.hi + 0.1 else { continue }
                    if abs(across - l.off) < 0.12 { standing[k] += 1 }
                    // Past the line, away from where the iPhone stood: a wall has nothing there, a sofa's or a
                    // table's bottom edge has the sofa or the table.
                    let past = (across - l.off) * (l.side > 0 ? -1 : 1)
                    if past > 0.3, past < 2 { beyond[k] += 1 }
                }
            }
        }
        return candidates.compactMap { k in
            let l = merged[k]
            guard Double(standing[k]) >= max(4, 3 * (l.hi - l.lo)),
                  Double(beyond[k]) <= max(3, 0.25 * Double(standing[k])) else { return nil }
            let a = l.axis == 0 ? SIMD2(l.lo, l.off) : SIMD2(l.off, l.lo)
            let b = l.axis == 0 ? SIMD2(l.hi, l.off) : SIMD2(l.off, l.hi)
            return (toWorld * a, toWorld * b, 2 * l.w)
        }
    }
}
#endif
