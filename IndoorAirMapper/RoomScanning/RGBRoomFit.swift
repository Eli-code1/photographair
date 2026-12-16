#if DEBUG
import Foundation
import simd

// Camera-only room outline (test build only). A line-by-line port of the Mac test's fit
// (nolidar-test/scripts/fit.py fit_sets and pointfit.py fit_points), so the phone and the Mac give the same answer.
//
// Conventions inside this file: world z is up (ARKit's y-up world turned by (x, y, z) -> (x, -z, y)); cameras look
// along +z with y down (ARKit's camera turned by diag(1, -1, -1)); intrinsics are for a 256 x 192 picture.

enum RGBRoomFit {
    static let cell = 0.05
    static let wallBandLow = 1.0
    static let minWall = 0.30
    /// Parts of the room narrower than this are cut off as stray bulges (and so are recesses and jutting walls
    /// narrower than it). Set from outside only by the test harness, to measure other widths on the practice homes.
    nonisolated(unsafe) static var narrowCut = 1.0
    /// Experimental parts of the fit, switched on by name from the test harness only (empty in the app):
    /// "dir" room direction from points whose surfaces face along each axis; "dirlines" room direction from separate
    /// straight lines on both axes (directionByLines); "outerfree" a wall line where the open floor ends past the outermost
    /// one (outerFreeLines); "lines" more possible wall lines;
    /// "cut" the room chosen by one balanced decision over the grid's cells (cutInside).
    nonisolated(unsafe) static var experiment: Set<String> = []
    /// cutInside's weights: unseen area kept inside (per m2), any wall drawn (per m), a wall drawn where no points
    /// line up (per m). Set only by the test harness until chosen on the practice homes.
    nonisolated(unsafe) static var cutWeights: [Double] = [0.3, 0.1, 1.0]
    /// Doors and windows located from the pictures alone (RGBOpenings.located), seen from above in the fit's world:
    /// with "doors" on, clues that can close a wall line (see doorSplit).
    nonisolated(unsafe) static var openingClues: [(SIMD2<Double>, SIMD2<Double>)] = []
    /// Test harness only: where to write the fit's grids for a picture of them (nil: nowhere).
    nonisolated(unsafe) static var dumpPath: String?
    /// Steps in the outline shorter than this are flattened. 30 cm: 20 cm (chosen on the practice homes, corners 37
    /// against 41 cm on the held-out ones) gave the same areas on Eli's scans but 4 to 14 more short walls, and he saw
    /// the lines get worse (2026-12-15). Set from outside only by the test harness.
    nonisolated(unsafe) static var stepMin = 0.30
    static let maxRange = 5.0
    static let minRange = 0.25
    static let grid = 0.045

    struct Frame {
        var pose: simd_double4x4  // camera to world
        var fx: Double, fy: Double, cx: Double, cy: Double
        var w: Double, h: Double
        var position: SIMD3<Double> { SIMD3(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z) }
    }

    struct PointSet {
        var P: [SIMD3<Double>]
        var N: [SIMD3<Double>]
        var g: [Bool]
        var cam: SIMD3<Double>
    }

    struct Wall: Codable {
        var a: [Double]
        var b: [Double]
        var axis: Int
        var length: Double
        var seen: Double
    }

    struct Result: Codable {
        var ok: Bool
        var why: String?
        var floor: Double?
        var ceiling: Double?
        var height: Double?
        var theta: Double?
        var rot: [[Double]]?
        var area: Double?
        var walls: [Wall]?
        var seenShare: Double?
        var limitedSweep: Bool?
        var weakUpperWall: Bool?

        /// A plausible closed polygon can be made from just one side of a room.
        var coverageWarning: String? {
            guard ok else { return nil }
            if limitedSweep == true {
                return "Only part of the room was in view. Scan again, turning slowly to include every wall."
            }
            if weakUpperWall == true || closed == false || walls?.contains(where: { $0.length >= 1 && $0.seen < 0.25 }) == true {
                return "Some walls have little evidence. Check the outline and scan inside any recesses."
            }
            return nil
        }
        var closed: Bool?
        var nFrames: Int?
        var xs: [Double]?
        var ys: [Double]?

        static func fail(_ why: String, floor: Double? = nil, ceiling: Double? = nil) -> Result {
            Result(ok: false, why: why, floor: floor, ceiling: ceiling)
        }
    }

    struct Settings {
        var bandLow = RGBRoomFit.wallBandLow
        var minVert = 500
        var lineCount = 30
        var freeMin = 3
        var floorMin = 2
        var close = 3
        var byPosition = false
        var fillHoles = false
        /// A room direction to use instead of finding one (the live coach locks it so the plan doesn't turn).
        var theta: Double?
        /// ARKit's floor, when it found one: steadier than a floor from the points, which on Eli's 2026-12-12
        /// scan sat on the sofa and table tops 87 cm up.
        var floor: Double?
        static let sparse = Settings(bandLow: 0.5, minVert: 150, lineCount: 12, freeMin: 1, floorMin: 1, close: 5,
                                     byPosition: true, fillHoles: true)
    }

    // MARK: - entry points

    /// Walls and floor from the phone's own points; free space carved from what each picture saw of them, or from
    /// scaled depth maps when given.
    static func fitPoints(_ P: [SIMD3<Double>], frames: [Frame], depthSets: [PointSet]? = nil,
                          theta: Double? = nil, floor: Double? = nil) -> Result {
        let (N0, good) = normals(P)
        let sets = depthSets ?? buildSets(P, frames: frames, N: N0, good: good)
        if sets.count < (experiment.contains("few") ? 5 : 10) { return .fail("too few pictures with points") }
        var N = N0
        let cams = frames.map(\.position)
        for i in P.indices {
            var best = 0, bd = Double.infinity
            for (k, c) in cams.enumerated() {
                let d = simd_length_squared(c - P[i])
                if d < bd { bd = d; best = k }
            }
            if simd_dot(cams[best] - P[i], N[i]) < 0 { N[i] = -N[i] }
        }
        let mean = cams.reduce(SIMD3<Double>(repeating: 0), +) / Double(max(cams.count, 1))
        let stats = [PointSet(P: P, N: N, g: good, cam: mean)]
        var settings = Settings.sparse
        settings.theta = theta
        settings.floor = floor
        var result = fitSets(sets, settings: settings, stats: stats)
        // If all useful camera directions fit in a semicircle, the opposite side may be missing.
        let bearings = frames.compactMap { frame -> Double? in
            let f = frame.pose.columns.2
            return hypot(f.x, f.y) > 0.35 ? atan2(f.y, f.x) : nil
        }.sorted()
        if let first = bearings.first, let last = bearings.last {
            let gaps = zip(bearings, bearings.dropFirst()).map { $1 - $0 }
            result.limitedSweep = max(gaps.max() ?? 0, first + 2 * .pi - last) >= .pi
        } else { result.limitedSweep = true }
        return result
    }

    // MARK: - points

    /// Normals from the 16 nearest points within 25 cm (a plane through them); "good" when they lie flat.
    static func normals(_ P: [SIMD3<Double>], k: Int = 16, radius: Double = 0.25) -> ([SIMD3<Double>], [Bool]) {
        struct Key: Hashable { let x: Int, y: Int, z: Int }
        func key(_ p: SIMD3<Double>) -> Key { Key(x: Int(floor(p.x / radius)), y: Int(floor(p.y / radius)), z: Int(floor(p.z / radius))) }
        var cells: [Key: [Int]] = [:]
        for (i, p) in P.enumerated() { cells[key(p), default: []].append(i) }
        var N = [SIMD3<Double>](repeating: SIMD3(0, 0, 1), count: P.count)
        var good = [Bool](repeating: false, count: P.count)
        let r2 = radius * radius
        var cand: [(Double, Int)] = []
        for (i, p) in P.enumerated() {
            let c = key(p)
            cand.removeAll(keepingCapacity: true)
            for dx in -1...1 { for dy in -1...1 { for dz in -1...1 {
                guard let list = cells[Key(x: c.x + dx, y: c.y + dy, z: c.z + dz)] else { continue }
                for j in list {
                    let d = simd_length_squared(P[j] - p)
                    if d <= r2 { cand.append((d, j)) }
                }
            } } }
            if cand.count > k { cand.sort { $0.0 < $1.0 }; cand.removeLast(cand.count - k) }
            let cnt = cand.count
            var mu = SIMD3<Double>(repeating: 0)
            for (_, j) in cand { mu += P[j] }
            mu /= Double(max(cnt, 1))
            var C = simd_double3x3(0)
            for (_, j) in cand {
                let d = P[j] - mu
                C += simd_double3x3(columns: (d * d.x, d * d.y, d * d.z))
            }
            C = C * (1.0 / Double(max(cnt, 1)))
            let (vals, vecs) = symmetricEigen(C)
            N[i] = vecs[0]
            let sum = vals[0] + vals[1] + vals[2]
            let flat = vals[0] / max(sum, 1e-12)
            good[i] = cnt >= 6 && flat < 0.15
        }
        return (N, good)
    }

    /// Eigenvalues ascending and their unit vectors (Jacobi rotations; 3 x 3 symmetric).
    static func symmetricEigen(_ M: simd_double3x3) -> ([Double], [SIMD3<Double>]) {
        var a = [[M[0][0], M[1][0], M[2][0]], [M[0][1], M[1][1], M[2][1]], [M[0][2], M[1][2], M[2][2]]]
        var v: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for _ in 0..<50 {
            var off = 0.0
            for p in 0..<3 { for q in (p + 1)..<3 { off += a[p][q] * a[p][q] } }
            if off < 1e-30 { break }
            for p in 0..<3 {
                for q in (p + 1)..<3 where abs(a[p][q]) > 1e-300 {
                    let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
                    let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
                    let c = 1 / (t * t + 1).squareRoot(), s = t * c
                    for r in 0..<3 {
                        let arp = a[r][p], arq = a[r][q]
                        a[r][p] = c * arp - s * arq
                        a[r][q] = s * arp + c * arq
                    }
                    for r in 0..<3 {
                        let apr = a[p][r], aqr = a[q][r]
                        a[p][r] = c * apr - s * aqr
                        a[q][r] = s * apr + c * aqr
                    }
                    for r in 0..<3 {
                        let vrp = v[r][p], vrq = v[r][q]
                        v[r][p] = c * vrp - s * vrq
                        v[r][q] = s * vrp + c * vrq
                    }
                }
            }
        }
        let order = [0, 1, 2].sorted { a[$0][$0] < a[$1][$1] }
        return (order.map { a[$0][$0] }, order.map { simd_normalize(SIMD3(v[0][$0], v[1][$0], v[2][$0])) })
    }

    /// For each picture, the nearest point in each 8 x 8 pixel block counts as seen from there.
    static func buildSets(_ P: [SIMD3<Double>], frames: [Frame], N: [SIMD3<Double>], good: [Bool],
                          block: Double = 8) -> [PointSet] {
        var sets: [PointSet] = []
        for f in frames {
            let W = f.pose.inverse
            var hits: [(key: Int, z: Double, i: Int)] = []
            for (i, p) in P.enumerated() {
                let q4 = W * SIMD4(p, 1)
                let z = q4.z
                guard z > minRange, z < maxRange else { continue }
                let u = f.fx * q4.x / z + f.cx, v = f.fy * q4.y / z + f.cy
                guard u >= 0, u < f.w, v >= 0, v < f.h else { continue }
                hits.append((Int(floor(v / block)) * 10000 + Int(floor(u / block)), z, i))
            }
            if hits.count < 20 { continue }
            hits.sort { $0.key != $1.key ? $0.key < $1.key : $0.z < $1.z }
            var ps: [SIMD3<Double>] = [], ns: [SIMD3<Double>] = [], gs: [Bool] = []
            var last = Int.min
            let cam = f.position
            for h in hits where h.key != last {
                last = h.key
                var n = N[h.i]
                if simd_dot(cam - P[h.i], n) < 0 { n = -n }
                ps.append(P[h.i]); ns.append(n); gs.append(good[h.i])
            }
            sets.append(PointSet(P: ps, N: ns, g: gs, cam: cam))
        }
        return sets
    }

    /// A depth map (rows of `w`) in metres into world points with normals, as the Mac's frame_points.
    static func framePoints(depth: [Float], w: Int, h: Int, frame f: Frame) -> PointSet {
        let sx = f.w / Double(w), sy = f.h / Double(h)
        let fx = f.fx / sx, fy = f.fy / sy, cx = f.cx / sx, cy = f.cy / sy
        var X = [SIMD3<Double>](repeating: .zero, count: w * h)
        for r in 0..<h { for c in 0..<w {
            let d = Double(depth[r * w + c])
            X[r * w + c] = SIMD3((Double(c) + 0.5 - cx) / fx * d, (Double(r) + 0.5 - cy) / fy * d, d)
        } }
        var ps: [SIMD3<Double>] = [], ns: [SIMD3<Double>] = [], gs: [Bool] = []
        let R = simd_double3x3(columns: (SIMD3(f.pose.columns.0.x, f.pose.columns.0.y, f.pose.columns.0.z),
                                         SIMD3(f.pose.columns.1.x, f.pose.columns.1.y, f.pose.columns.1.z),
                                         SIMD3(f.pose.columns.2.x, f.pose.columns.2.y, f.pose.columns.2.z)))
        let t = f.position
        for r in 0..<h { for c in 0..<w {
            let i = r * w + c
            let d = X[i].z
            var dx = SIMD3<Double>(repeating: 0), dy = SIMD3<Double>(repeating: 0)
            if c > 0 && c < w - 1 { dx = X[i + 1] - X[i - 1] }
            if r > 0 && r < h - 1 { dy = X[i + w] - X[i - w] }
            var n = simd_cross(dx, dy)
            let nn = simd_length(n)
            guard d.isFinite, d > minRange, d < maxRange, nn > 0, nn.isFinite else { continue }
            n /= nn
            if simd_dot(n, X[i]) > 0 { n = -n }
            var jump = false
            if c > 0 && c < w - 1 { jump = jump || abs(X[i + 1].z - X[i - 1].z) > 0.1 * d }
            if r > 0 && r < h - 1 { jump = jump || abs(X[i + w].z - X[i - w].z) > 0.1 * d }
            ps.append(R * X[i] + t); ns.append(R * n); gs.append(!jump)
        } }
        return PointSet(P: ps, N: ns, g: gs, cam: t)
    }

    // MARK: - layers

    static func gaussian1D(_ x: [Double], sigma: Double, wrap: Bool = false) -> [Double] {
        let n = x.count
        guard n > 0 else { return [] }
        let radius = Int(4 * sigma + 0.5)
        var k = (-radius...radius).map { exp(-0.5 * Double($0 * $0) / (sigma * sigma)) }
        let s = k.reduce(0, +)
        k = k.map { $0 / s }
        func at(_ i: Int) -> Double {
            if wrap { return x[((i % n) + n) % n] }
            // scipy "reflect": d c b a | a b c d | d c b a
            var j = i
            while j < 0 || j >= n {
                if j < 0 { j = -j - 1 }
                if j >= n { j = 2 * n - j - 1 }
            }
            return x[j]
        }
        return (0..<n).map { i in (-radius...radius).reduce(0.0) { $0 + k[$1 + radius] * at(i + $1) } }
    }

    /// np.arange(lo, hi, step) edges and a histogram over them.
    static func histogram(_ v: [Double], lo: Double, hiExclusive: Double, step: Double) -> (counts: [Double], edges: [Double]) {
        let nEdges = max(1, Int(ceil((hiExclusive - lo) / step)))
        let edges = (0..<nEdges).map { lo + Double($0) * step }
        let nb = max(0, nEdges - 1)
        var counts = [Double](repeating: 0, count: nb)
        guard nb > 0 else { return (counts, edges) }
        let last = edges[nb]
        for x in v {
            guard x >= lo, x <= last else { continue }
            var b = Int(floor((x - lo) / step))
            if b >= nb { b = nb - 1 }
            if b > 0 && x < edges[b] { b -= 1 }
            counts[b] += 1
        }
        return (counts, edges)
    }

    static func layerPeaks(_ z: [Double], bin: Double = 0.02, minFrac: Double = 0) -> [(Double, Double)] {
        guard let mn = z.min(), let mx = z.max() else { return [] }
        let lo = floor(mn / bin) * bin, hi = mx + bin
        let (hist, edges) = histogram(z, lo: lo, hiExclusive: hi + bin, step: bin)
        let hs = gaussian1D(hist, sigma: 1.5)
        var res: [(Double, Double)] = []
        for i in hs.indices where hs[i] > 0 && hs[i] >= hs[max(0, i - 1)] && hs[i] >= hs[min(hs.count - 1, i + 1)] {
            let c = 0.5 * (edges[i] + edges[i + 1])
            let mass = hist[max(0, i - 3)..<min(hist.count, i + 4)].reduce(0, +) / Double(max(1, z.count))
            if mass >= minFrac { res.append((c, mass)) }
        }
        return res
    }

    static func median(_ v: [Double]) -> Double {
        let s = v.sorted()
        let n = s.count
        return n % 2 == 1 ? s[n / 2] : 0.5 * (s[n / 2 - 1] + s[n / 2])
    }

    static func refine(_ z: [Double], _ c: Double, half: Double = 0.05) -> Double {
        let m = z.filter { abs($0 - c) < half }
        return m.count > 10 ? median(m) : c
    }

    static func floorAndCeiling(_ sets: [PointSet], floor known: Double? = nil) -> (Double?, Double?) {
        var zu: [Double] = [], zd: [Double] = []
        for s in sets { for i in s.P.indices where s.g[i] {
            if s.N[i].z > 0.9 { zu.append(s.P[i].z) } else if s.N[i].z < -0.9 { zd.append(s.P[i].z) }
        } }
        var floorZ: Double? = known
        let peaks = layerPeaks(zu, minFrac: 0.03)
        if known == nil, let biggest = peaks.map(\.1).max() {
            let cands = peaks.filter { $0.1 >= 0.25 * biggest }.map(\.0)
            floorZ = refine(zu, cands.min()!)
        }
        var ceiling: Double?
        if let fz = floorZ, zd.count > 200 {
            // The highest strong layer facing down, not the biggest: shelf tops seen from below, a window head and
            // the underside of a table make layers too, and on Eli's 2026-12-12 frog room scan the biggest one
            // sat 45 cm under the ceiling.
            let p = layerPeaks(zd, minFrac: 0.03).filter { $0.0 > fz + 1.8 }
            if let biggest = p.map(\.1).max(),
               let top = p.filter({ $0.1 >= 0.3 * biggest }).max(by: { $0.0 < $1.0 }) {
                ceiling = refine(zd, top.0)
            }
        }
        // A plain painted ceiling gives the iPhone almost no points, so that layer is often something lower. The
        // walls' points thin out at the ceiling, though: the top half percent of all points sat within 13 cm of
        // the LiDAR's 2.44 m on three of Eli's scans while the layer read 1.9 to 2.2 m. Used when it is higher.
        if let fz = floorZ {
            let z = sets.flatMap { $0.P.map(\.z) }.filter { $0 > fz }.sorted()
            if z.count > 2000 {
                let tall = z[Int(Double(z.count) * 0.995)]
                let above = tall - fz, before = ceiling ?? -Double.infinity
                if above > 2.0 && above < 4 && tall > before + 0.15 { ceiling = tall }
            }
        }
        return (floorZ, ceiling)
    }

    // MARK: - walls

    static func directionByPosition(_ xy: [SIMD2<Double>]) -> Double {
        var best = (score: -1.0, t: 0.0)
        var d = 0.0
        while d < 90.0 {
            let t = d * .pi / 180, c = cos(t), s = sin(t)
            var qx = [Double](), qy = [Double]()
            qx.reserveCapacity(xy.count); qy.reserveCapacity(xy.count)
            for p in xy { qx.append(c * p.x + s * p.y); qy.append(-s * p.x + c * p.y) }
            var sc = 0.0
            for q in [qx, qy] {
                let lo = q.min()!, hi = q.max()!
                let (h, _) = histogram(q, lo: lo, hiExclusive: hi + 0.05, step: 0.05)
                sc += h.reduce(0) { $0 + $1 * $1 }
            }
            if sc > best.score { best = (sc, t) }
            d += 0.5
        }
        return best.t
    }

    /// The room's direction from separate straight lines of wall points on both axes (the "dirlines" switch, off in
    /// the app). At each angle, each axis finds lines at least 0.5 m apart, and each line counts the metres along it
    /// that hold 2 or more points (in 25 cm cells, within 5 cm of it), up to 4 m, so one dense surface counts no more
    /// than its length. A line counts from 0.8 m. The score needs both axes (the square root of their product).
    /// `baseline` is kept when the best angle has fewer than two lines on either axis or isn't 15% better than it.
    static func directionByLines(_ xy: [SIMD2<Double>], baseline: Double) -> Double {
        guard xy.count >= 60 else { return baseline }
        func axis(_ across: [Double], _ along: [Double]) -> (score: Double, lines: Int) {
            let lo = across.min()!, step = 0.05
            let n = Int(((across.max()! - lo) / step).rounded(.down)) + 1
            var h = [Int](repeating: 0, count: n)
            for a in across { h[Int((a - lo) / step)] += 1 }
            // candidate centres: the middle of each pair of 5 cm bins, strongest first (ties by position)
            var cand: [(count: Int, at: Double)] = []
            for i in 0..<(n - 1) { let c = h[i] + h[i + 1]; if c >= 4 { cand.append((c, lo + Double(i + 1) * step)) } }
            cand.sort { $0.count != $1.count ? $0.count > $1.count : $0.at < $1.at }
            var taken: [Double] = [], total = 0.0, lines = 0
            for c in cand where taken.count < 8 {
                if taken.contains(where: { abs($0 - c.at) < 0.5 }) { continue }
                taken.append(c.at)
                var cells: [Int: Int] = [:]
                for k in across.indices where abs(across[k] - c.at) <= 0.05 { cells[Int((along[k] / 0.25).rounded(.down)), default: 0] += 1 }
                let spread = Double(cells.values.filter { $0 >= 2 }.count) * 0.25
                if spread >= 0.8 { total += min(spread, 4); lines += 1 }
            }
            return (total, lines)
        }
        func support(_ t: Double) -> (score: Double, ok: Bool) {
            let c = cos(t), s = sin(t)
            let u = xy.map { c * $0.x + s * $0.y }, v = xy.map { -s * $0.x + c * $0.y }
            let a = axis(u, v), b = axis(v, u)
            return ((a.score * b.score).squareRoot(), a.lines >= 2 && b.lines >= 2)
        }
        var best = (score: -1.0, t: 0.0, ok: false)
        var d = 0.0
        while d < 90.0 {
            let t = d * .pi / 180, r = support(t)
            if r.score > best.score { best = (r.score, t, r.ok) }
            d += 0.5
        }
        guard best.ok, best.score >= 1.15 * support(baseline).score else { return baseline }
        return best.t
    }

    static func wallLines(_ coord: [Double], _ other: [Double], minLen: Double = 0.4, bin: Double = 0.02,
                          minCount: Int = 30) -> [Double] {
        guard coord.count >= 50 else { return [] }
        let lo = coord.min()! - 0.1, hi = coord.max()! + 0.1
        let (hist, edges) = histogram(coord, lo: lo, hiExclusive: hi + bin, step: bin)
        let hs = gaussian1D(hist, sigma: 1.0)
        let order = hs.indices.sorted { hs[$0] > hs[$1] }
        var lines: [Double] = []
        for i in order {
            if hs[i] < 5 { break }
            let c = 0.5 * (edges[i] + edges[i + 1])
            if lines.contains(where: { abs(c - $0) < 0.15 }) { continue }
            var near: [Double] = [], cover = Set<Int>()
            for k in coord.indices where abs(coord[k] - c) < 0.04 {
                near.append(coord[k]); cover.insert(Int(floor(other[k] / 0.05)))
            }
            if near.count < minCount { continue }
            if Double(cover.count) * 0.05 < minLen { continue }
            lines.append(median(near))
        }
        return lines.sorted()
    }

    // MARK: - grids

    struct Grid {
        let nx: Int, ny: Int
        var v: [Bool]
        init(_ nx: Int, _ ny: Int, _ fill: Bool = false) { self.nx = nx; self.ny = ny; v = Array(repeating: fill, count: nx * ny) }
        subscript(i: Int, j: Int) -> Bool {
            get { v[i * ny + j] }
            set { v[i * ny + j] = newValue }
        }
        func inside(_ i: Int, _ j: Int) -> Bool { i >= 0 && i < nx && j >= 0 && j < ny }
    }

    static func disk(_ r: Int) -> [(Int, Int)] {
        var o: [(Int, Int)] = []
        for a in -r...r { for b in -r...r where a * a + b * b <= r * r { o.append((a, b)) } }
        return o
    }

    static func square(_ n: Int) -> [(Int, Int)] {
        let lo = -(n / 2), hi = n - 1 - n / 2
        var o: [(Int, Int)] = []
        for a in lo...hi { for b in lo...hi { o.append((a, b)) } }
        return o
    }

    static func dilate(_ g: Grid, _ s: [(Int, Int)]) -> Grid {
        var o = Grid(g.nx, g.ny)
        for i in 0..<g.nx { for j in 0..<g.ny where g[i, j] {
            for (a, b) in s { let p = i - a, q = j - b; if o.inside(p, q) { o[p, q] = true } }
        } }
        return o
    }

    static func erode(_ g: Grid, _ s: [(Int, Int)]) -> Grid {
        var o = Grid(g.nx, g.ny)
        for i in 0..<g.nx { for j in 0..<g.ny where g[i, j] {
            var all = true
            for (a, b) in s {
                let p = i + a, q = j + b
                if !g.inside(p, q) || !g[p, q] { all = false; break }
            }
            o[i, j] = all
        } }
        return o
    }

    /// 4-connected labels, 0 for background.
    static func label(_ g: Grid) -> ([Int], Int) {
        var lab = [Int](repeating: 0, count: g.nx * g.ny)
        var n = 0
        var stack: [Int] = []
        for start in 0..<(g.nx * g.ny) where g.v[start] && lab[start] == 0 {
            n += 1
            lab[start] = n
            stack.append(start)
            while let c = stack.popLast() {
                let i = c / g.ny, j = c % g.ny
                for (a, b) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let p = i + a, q = j + b
                    guard g.inside(p, q) else { continue }
                    let k = p * g.ny + q
                    if g.v[k] && lab[k] == 0 { lab[k] = n; stack.append(k) }
                }
            }
        }
        return (lab, n)
    }

    static func fillHoles(_ g: Grid) -> Grid {
        var outside = Grid(g.nx, g.ny)
        var stack: [Int] = []
        for i in 0..<g.nx { for j in 0..<g.ny where (i == 0 || j == 0 || i == g.nx - 1 || j == g.ny - 1) && !g[i, j] {
            outside[i, j] = true; stack.append(i * g.ny + j)
        } }
        while let c = stack.popLast() {
            let i = c / g.ny, j = c % g.ny
            for (a, b) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let p = i + a, q = j + b
                if g.inside(p, q) && !g[p, q] && !outside[p, q] { outside[p, q] = true; stack.append(p * g.ny + q) }
            }
        }
        var o = g
        for k in o.v.indices { o.v[k] = !outside.v[k] }
        return o
    }

    // MARK: - free space

    /// Cells of the fine grid that hold real wall: 3 or more wall points (already turned to the room) within one
    /// cell of it, so a sight line can't slip through between two points. For the "barrier" switch.
    static func barrierGrid(_ wall: [SIMD2<Double>], origin: SIMD2<Double>, nx: Int, ny: Int) -> Grid {
        var count = [Int32](repeating: 0, count: nx * ny)
        for p in wall {
            let i = Int(floor((p.x - origin.x) / cell)), j = Int(floor((p.y - origin.y) / cell))
            if i >= 0 && i < nx && j >= 0 && j < ny { count[i * ny + j] += 1 }
        }
        var g = Grid(nx, ny)
        for i in 0..<nx { for j in 0..<ny {
            var c: Int32 = 0
            for a in max(0, i - 1)...min(nx - 1, i + 1) { for b in max(0, j - 1)...min(ny - 1, j + 1) { c += count[a * ny + b] } }
            g[i, j] = c >= 3
        } }
        return g
    }

    /// Open floor from sight lines: each line from a picture's camera to a point it saw opens the cells it crosses
    /// (all but the last 10 cm). With a barrier (the "barrier" switch, test only), a line stops at the first cell of
    /// real wall it meets 30 cm or more from the camera and 15 cm or more short of its point, so a point seen past a
    /// wall (through a gap, a doorway or glass) doesn't open the floor behind that wall.
    static func carve(_ sets: [PointSet], floor fz: Double, top: Double, rot: simd_double2x2, origin: SIMD2<Double>,
                      nx: Int, ny: Int, barrier: Grid? = nil) -> (free: [Int32], seenFloor: [Int32]) {
        var free = [Int32](repeating: 0, count: nx * ny)
        var seen = [Int32](repeating: 0, count: nx * ny)
        func g(_ p: SIMD3<Double>) -> SIMD2<Double> { (rot * SIMD2(p.x, p.y) - origin) / cell }
        for s in sets {
            let cam2 = g(s.cam)
            var Q: [SIMD2<Double>] = []
            for (i, p) in s.P.enumerated() where p.z > fz + 0.1 && p.z < top { _ = i; Q.append(g(p)) }
            if Q.count > 4000 {
                let n = Q.count
                Q = (0..<4000).map { Q[Int(Double($0) * Double(n - 1) / 3999.0)] }
            }
            for q in Q {
                let vec = q - cam2
                let L = simd_length(vec)
                guard L > 2 else { continue }
                var k = 0.5
                while k / L < 1 - 2.0 / L {
                    let p = cam2 + (k / L) * vec
                    let i = Int(floor(p.x)), j = Int(floor(p.y))
                    if let barrier, k >= 6, L - k > 3, i >= 0 && i < nx && j >= 0 && j < ny, barrier[i, j] { break }
                    if i >= 0 && i < nx && j >= 0 && j < ny { free[i * ny + j] += 1 }
                    k += 1
                }
            }
            for i in s.P.indices where s.g[i] && s.N[i].z > 0.9 && abs(s.P[i].z - fz) < 0.06 {
                let c = g(s.P[i])
                let a = Int(floor(c.x)), b = Int(floor(c.y))
                if a >= 0 && a < nx && b >= 0 && b < ny { seen[a * ny + b] += 1 }
            }
        }
        return (free, seen)
    }

    static func percentile(_ v: [Double], _ q: Double) -> Double {
        let s = v.sorted()
        guard !s.isEmpty else { return 0 }
        let pos = q / 100 * Double(s.count - 1)
        let lo = Int(floor(pos)), hi = min(s.count - 1, lo + 1)
        return s[lo] + (s[hi] - s[lo]) * (pos - Double(lo))
    }

    // MARK: - the fit

    static func fitSets(_ sets: [PointSet], settings st: Settings = Settings(), stats: [PointSet]? = nil) -> Result {
        if sets.count < (experiment.contains("few") ? 5 : 10) { return .fail("too few frames with depth") }
        let src = stats ?? sets
        var (floorZ, ceiling) = floorAndCeiling(src, floor: st.floor)
        if let f = st.floor { floorZ = f }
        guard let fz = floorZ else { return .fail("no floor found") }
        // From the iPhone's own points, walls are taken up to 1.9 m at most: higher up the points get sparse and
        // stray, and they widened the room by up to 2 m2 on Eli's scans once the ceiling read right.
        var top = ceiling.map { $0 - 0.15 } ?? fz + 2.3
        if st.byPosition && !experiment.contains("nocap") { top = min(top, fz + 1.9) }
        var P: [SIMD3<Double>] = [], N: [SIMD3<Double>] = [], G: [Bool] = []
        for s in src { P += s.P; N += s.N; G += s.g }
        var vertIdx: [Int] = []
        for i in P.indices {
            let inBand = P[i].z > fz + st.bandLow && P[i].z < top
            let isVert = st.byPosition ? !(G[i] && abs(N[i].z) > 0.8) : (G[i] && abs(N[i].z) < 0.2)
            if inBand && isVert { vertIdx.append(i) }
        }
        if vertIdx.count < st.minVert { return .fail("too few wall points", floor: fz, ceiling: ceiling) }
        let xy = vertIdx.map { SIMD2(P[$0].x, P[$0].y) }
        var N2: [SIMD2<Double>] = vertIdx.map { let n = SIMD2(N[$0].x, N[$0].y); let l = simd_length(n); return l > 0 ? n / l : n }
        let facing: [Bool] = vertIdx.map { G[$0] && abs(N[$0].z) < 0.3 }
        let theta = st.theta ?? (st.byPosition ? (experiment.contains("dir") ? directionByFacing(xy, N2, facing)
                                                  : experiment.contains("dirlines") ? directionByLines(xy, baseline: directionByPosition(xy))
                                                                                : directionByPosition(xy)) : mainDirection(N2))
        let c = cos(theta), s = sin(theta)
        // rotated = rot * p, with rot = [[c, s], [-s, c]] (rows)
        let rot = simd_double2x2(rows: [SIMD2(c, s), SIMD2(-s, c)])
        let W = xy.map { rot * $0 }
        N2 = N2.map { rot * $0 }
        let cos15 = cos(15 * Double.pi / 180)
        let ax0 = st.byPosition ? [Bool](repeating: true, count: W.count) : N2.map { abs($0.x) > cos15 }
        let ax1 = st.byPosition ? [Bool](repeating: true, count: W.count) : N2.map { abs($0.y) > cos15 }
        let more = experiment.contains("lines")
        let lineMin = more ? max(5, st.lineCount / 2) : st.lineCount, lineLen = more ? 0.3 : 0.4
        var xl = wallLines(W.indices.filter { ax0[$0] }.map { W[$0].x }, W.indices.filter { ax0[$0] }.map { W[$0].y },
                           minLen: lineLen, minCount: lineMin)
        var yl = wallLines(W.indices.filter { ax1[$0] }.map { W[$0].y }, W.indices.filter { ax1[$0] }.map { W[$0].x },
                           minLen: lineLen, minCount: lineMin)
        if xl.count < 2 || yl.count < 2 { return .fail("fewer than two walls each way", floor: fz, ceiling: ceiling) }

        let allxy = P.indices.filter { G[$0] }.map { rot * SIMD2(P[$0].x, P[$0].y) }
        var lo = SIMD2(percentile(allxy.map(\.x), 0.5), percentile(allxy.map(\.y), 0.5)) - 0.5
        var hi = SIMD2(percentile(allxy.map(\.x), 99.5), percentile(allxy.map(\.y), 99.5)) + 0.5
        lo = SIMD2(min(lo.x, xl.min()!), min(lo.y, yl.min()!)) - 0.3
        hi = SIMD2(max(hi.x, xl.max()!), max(hi.y, yl.max()!)) + 0.3
        let nx = Int(ceil((hi.x - lo.x) / cell)), ny = Int(ceil((hi.y - lo.y) / cell))
        guard nx > 0, ny > 0, nx * ny < 4_000_000 else { return .fail("room too large", floor: fz, ceiling: ceiling) }
        // "rays": a line of sight to any point below the ceiling crosses the room too (picture rails, the top of the
        // wall, the ceiling's edge), so it carves open floor out to the walls past the furniture.
        // Without "rays", sight lines keep the 1.9 m limit even when "nocap" lifts it for wall points, so the two
        // switches stay apart.
        let carveTop = experiment.contains("rays") ? (ceiling.map { $0 - 0.1 } ?? fz + 2.8) : (st.byPosition ? min(top, fz + 1.9) : top)
        let (free, seenFloor) = carve(sets, floor: fz, top: carveTop, rot: rot, origin: lo, nx: nx, ny: ny,
                                      barrier: experiment.contains("barrier") ? barrierGrid(W, origin: lo, nx: nx, ny: ny) : nil)
        var freemask = Grid(nx, ny)
        for k in freemask.v.indices { freemask.v[k] = free[k] >= Int32(st.freeMin) || seenFloor[k] >= Int32(st.floorMin) }

        // 1 m across: wide enough that the room seen through a doorway stays a separate piece.
        let r = Int((0.50 / cell).rounded())
        let dk = disk(r)
        var closedG = erode(dilate(freemask, square(st.close)), square(st.close))
        if st.fillHoles { closedG = fillHoles(closedG) }
        let core = erode(closedG, dk)
        let (lab, n) = label(core)
        if n == 0 { return .fail("no inside found", floor: fz, ceiling: ceiling) }
        var votes = [Double](repeating: 0, count: n + 1)
        for set in sets {
            let cg = (rot * SIMD2(set.cam.x, set.cam.y) - lo) / cell
            let a = Int(floor(cg.x)), b = Int(floor(cg.y))
            guard a >= 0, a < nx, b >= 0, b < ny else { continue }
            var best = Int.max, bl = 0
            for i in max(0, a - 20)..<min(nx, a + 21) { for j in max(0, b - 20)..<min(ny, b + 21) {
                let l = lab[i * ny + j]
                if l > 0 {
                    let d = (i - a) * (i - a) + (j - b) * (j - b)
                    if d < best { best = d; bl = l }
                }
            } }
            if bl > 0 { votes[bl] += 1 }
        }
        if votes.max() == 0 {
            for l in lab where l > 0 { votes[l] += 1 }
        }
        let kBest = votes.indices.max { votes[$0] < votes[$1] }!
        var pick = Grid(nx, ny)
        for i in lab.indices { pick.v[i] = lab[i] == kBest }
        var room = dilate(pick, dk)
        for i in room.v.indices { room.v[i] = room.v[i] && closedG.v[i] }

        if experiment.contains("edges") {
            // Where the open floor seen ends along a straight run, the rays stopped at something: a wall line there
            // too, even when few points lie on that wall.
            xl = (xl + edgeLines(room, across: true, origin: lo.x)).sorted()
            yl = (yl + edgeLines(room, across: false, origin: lo.y)).sorted()
            xl = xl.reduce(into: [Double]()) { if let l = $0.last, $1 - l < 0.15 { return }; $0.append($1) }
            yl = yl.reduce(into: [Double]()) { if let l = $0.last, $1 - l < 0.15 { return }; $0.append($1) }
        }
        if experiment.contains("outerfree") {
            // only inside the grid's own bounds, so no cell is empty
            xl = (xl + outerFreeLines(room, across: true, origin: lo.x, lines: xl).filter { $0 > lo.x + cell && $0 < hi.x - cell }).sorted()
            yl = (yl + outerFreeLines(room, across: false, origin: lo.y, lines: yl).filter { $0 > lo.y + cell && $0 < hi.y - cell }).sorted()
        }
        let xs = [lo.x] + xl + [hi.x], ys = [lo.y] + yl + [hi.y]
        let cnx = xs.count - 1, cny = ys.count - 1
        func idx(_ x: Double, _ o: Double) -> Int { Int(((x - o) / cell).rounded(.toNearestOrEven)) }
        func blockMean(_ m: Grid, _ i: Int, _ j: Int) -> Double? {
            let a0 = idx(xs[i], lo.x), a1 = min(nx, idx(xs[i + 1], lo.x))
            let b0 = idx(ys[j], lo.y), b1 = min(ny, idx(ys[j + 1], lo.y))
            guard a1 > a0, b1 > b0 else { return nil }
            var cnt = 0
            for p in a0..<a1 { for q in b0..<b1 where m[p, q] { cnt += 1 } }
            return Double(cnt) / Double((a1 - a0) * (b1 - b0))
        }
        var inside = Grid(cnx, cny)
        if experiment.contains("cut") {
            let free = (0..<cnx).map { i in (0..<cny).map { j in blockMean(closedG, i, j) ?? 0 } }
            let cams = sets.map { rot * SIMD2($0.cam.x, $0.cam.y) }
            inside = cutInside(xs: xs, ys: ys, free: free, cams: cams,
                               xPts: W.indices.filter { ax0[$0] }.map { W[$0] }, yPts: W.indices.filter { ax1[$0] }.map { W[$0] },
                               edge: experiment.contains("edges") ? (room, lo) : nil)
        } else {
            for i in 0..<cnx { for j in 0..<cny { inside[i, j] = (blockMean(room, i, j) ?? 0) >= 0.5 } }
        }
        for i in 0..<cnx { inside[i, 0] = false; inside[i, cny - 1] = false }
        for j in 0..<cny { inside[0, j] = false; inside[cnx - 1, j] = false }
        let (lab2, n2) = label(inside)
        if n2 == 0 { return .fail("no inside found", floor: fz, ceiling: ceiling) }
        var sizes = [Double](repeating: 0, count: n2 + 1)
        for i in 0..<cnx { for j in 0..<cny where lab2[i * cny + j] > 0 {
            sizes[lab2[i * cny + j]] += (xs[i + 1] - xs[i]) * (ys[j + 1] - ys[j])
        } }
        let big2 = (1...n2).max { sizes[$0] < sizes[$1] }!
        for k in inside.v.indices { inside.v[k] = lab2[k] == big2 }
        inside = fillHoles(inside)
        if experiment.contains("doors"), !openingClues.isEmpty {
            let cams = sets.map { rot * SIMD2($0.cam.x, $0.cam.y) }
            inside = doorSplit(inside, xs: xs, ys: ys, cams: cams, clues: openingClues.map { (rot * $0.0, rot * $0.1) },
                               xPts: W.indices.filter { ax0[$0] }.map { W[$0] }, yPts: W.indices.filter { ax1[$0] }.map { W[$0] })
        }

        // cut off parts narrower than narrowCut (1 m)
        var cm = Grid(nx, ny)
        for i in 0..<cnx { for j in 0..<cny where inside[i, j] {
            let a0 = idx(xs[i], lo.x), a1 = min(nx, idx(xs[i + 1], lo.x))
            let b0 = idx(ys[j], lo.y), b1 = min(ny, idx(ys[j + 1], lo.y))
            if a1 > a0 && b1 > b0 { for p in a0..<a1 { for q in b0..<b1 { cm[p, q] = true } } }
        } }
        let dn = disk(Int((narrowCut / 2 / cell).rounded()))
        let opened = dilate(erode(cm, dn), dn)
        let (lab3, n3) = label(opened)
        if n3 > 0 {
            var cnt = [Int](repeating: 0, count: n3 + 1)
            for l in lab3 where l > 0 { cnt[l] += 1 }
            let big = (1...n3).max { cnt[$0] < cnt[$1] }!
            var am = Grid(nx, ny)
            for k in am.v.indices { am.v[k] = lab3[k] == big }
            var inside2 = Grid(cnx, cny)
            for i in 0..<cnx { for j in 0..<cny { inside2[i, j] = (blockMean(am, i, j) ?? 0) >= 0.5 } }
            let (lab4, n4) = label(inside2)
            if n4 > 0 {
                var c4 = [Int](repeating: 0, count: n4 + 1)
                for l in lab4 where l > 0 { c4[l] += 1 }
                let b4 = (1...n4).max { c4[$0] < c4[$1] }!
                var g4 = Grid(cnx, cny)
                for k in g4.v.indices { g4.v[k] = lab4[k] == b4 }
                inside = fillHoles(g4)
            }
        }
        var area = 0.0
        for i in 0..<cnx { for j in 0..<cny where inside[i, j] { area += (xs[i + 1] - xs[i]) * (ys[j + 1] - ys[j]) } }
        if let path = dumpPath {
            let d: [String: Any] = ["nx": nx, "ny": ny, "lo": [lo.x, lo.y], "cell": cell, "rot": [[c, s], [-s, c]],
                                    "free": freemask.v.map { $0 ? 1 : 0 }, "closed": closedG.v.map { $0 ? 1 : 0 },
                                    "room": room.v.map { $0 ? 1 : 0 }, "xs": xs, "ys": ys, "inside": inside.v.map { $0 ? 1 : 0 },
                                    "cams": sets.map { let q = rot * SIMD2($0.cam.x, $0.cam.y); return [q.x, q.y] },
                                    "wall": W.map { [$0.x, $0.y] },
                                    "clues": openingClues.map { let a = rot * $0.0, b = rot * $0.1; return [a.x, a.y, b.x, b.y] }]
            if let data = try? JSONSerialization.data(withJSONObject: d) { try? data.write(to: URL(fileURLWithPath: path)) }
        }
        var segs = boundaryWalls(inside, xs: xs, ys: ys)
        if let loop = simplifyLoop(orderLoop(segs), minLen: stepMin) {
            segs = loop.indices.map { k in
                let a = loop[k], b = loop[(k + 1) % loop.count]
                return (a, b, abs(a.x - b.x) < 1e-6 ? 0 : 1)
            }
        }
        var walls: [Wall] = []
        var upperShares: [Double] = []
        for (a, b, axis) in segs {
            let L = abs(b.x - a.x) + abs(b.y - a.y)
            var cover = Set<Int>(), upper = Set<Int>()
            for k in W.indices {
                if axis == 0, ax0[k], abs(W[k].x - a.x) < 0.10, W[k].y >= min(a.y, b.y), W[k].y <= max(a.y, b.y) {
                    cover.insert(Int(floor(W[k].y / 0.05)))
                    if P[vertIdx[k]].z > fz + 1.25 { upper.insert(Int(floor(W[k].y / 0.1))) }
                } else if axis == 1, ax1[k], abs(W[k].y - a.y) < 0.10, W[k].x >= min(a.x, b.x), W[k].x <= max(a.x, b.x) {
                    cover.insert(Int(floor(W[k].x / 0.05)))
                    if P[vertIdx[k]].z > fz + 1.25 { upper.insert(Int(floor(W[k].x / 0.1))) }
                }
            }
            if L >= 1 { upperShares.append(Double(upper.count) * 0.1 / L) }
            let cv = min(L, Double(cover.count) * 0.05)
            walls.append(Wall(a: [a.x, a.y], b: [b.x, b.y], axis: axis, length: L, seen: L > 0 ? cv / L : 0))
        }
        let total = walls.reduce(0) { $0 + $1.length }
        let seenShare = total > 0 ? walls.filter { $0.seen >= 0.5 }.reduce(0) { $0 + $1.length } / total : 0
        // A cabinet can supply low points along an invented wall. Only compare when
        // at least two other long walls have substantial evidence above cabinet height.
        let weakUpper = upperShares.filter { $0 >= 0.5 }.count >= 2 && upperShares.contains { $0 < 0.2 }
        return Result(ok: true, why: nil, floor: fz, ceiling: ceiling, height: ceiling.map { $0 - fz }, theta: theta,
                      rot: [[c, s], [-s, c]], area: area, walls: walls, seenShare: seenShare,
                      weakUpperWall: weakUpper, closed: seenShare >= 0.8, nFrames: sets.count, xs: xs, ys: ys)
    }

    /// Like directionByPosition, but each axis's histogram uses only the points whose surface faces along that axis
    /// (within 25 degrees), so table legs, clutter and the other walls' points don't blur it. Falls back to
    /// directionByPosition when fewer than 60 points face any way.
    static func directionByFacing(_ xy: [SIMD2<Double>], _ n: [SIMD2<Double>], _ ok: [Bool]) -> Double {
        let idx = xy.indices.filter { ok[$0] && simd_length(n[$0]) > 0.5 }
        if idx.count < 60 { return directionByPosition(xy) }
        let c25 = cos(25 * Double.pi / 180)
        var best = (score: -1.0, t: 0.0)
        var d = 0.0
        while d < 90.0 {
            let t = d * .pi / 180, c = cos(t), s = sin(t)
            var qx = [Double](), qy = [Double]()
            for k in idx {
                let p = xy[k], m = simd_normalize(n[k])
                let mx = c * m.x + s * m.y, my = -s * m.x + c * m.y
                if abs(mx) > c25 { qx.append(c * p.x + s * p.y) }
                if abs(my) > c25 { qy.append(-s * p.x + c * p.y) }
            }
            var sc = 0.0
            for q in [qx, qy] where q.count > 1 {
                let (h, _) = histogram(q, lo: q.min()!, hiExclusive: q.max()! + 0.05, step: 0.05)
                sc += h.reduce(0) { $0 + $1 * $1 }
            }
            if sc > best.score { best = (sc, t) }
            d += 0.5
        }
        return best.t
    }

    /// The room as the cells of the wall-line grid that one minimum cut puts inside. Each cell pays to be outside
    /// for the open floor seen in it (and a lot if the camera stood in it), and to be inside for the area nobody
    /// saw (cutWeights[0] per m2); each piece of line between an inside and an outside cell pays cutWeights[1] per m,
    /// plus cutWeights[2] per m for the part no wall points line up along (within 8 cm, in 5 cm steps). Outer cells
    /// stay outside, so a camera standing in one (past the last wall line found) counts for nothing.
    static func cutInside(xs: [Double], ys: [Double], free: [[Double]], cams: [SIMD2<Double>],
                          xPts: [SIMD2<Double>], yPts: [SIMD2<Double>], edge: (Grid, SIMD2<Double>)? = nil) -> Grid {
        let nx = xs.count - 1, ny = ys.count - 1, n = nx * ny
        let (wEmpty, wAny, wGap) = (cutWeights[0], cutWeights[1], cutWeights[2])
        let big = 1e6
        func cover(_ pts: [SIMD2<Double>], along: (SIMD2<Double>) -> Double, across: (SIMD2<Double>) -> Double,
                   at c: Double, from a: Double, to b: Double) -> Double {
            var bins = Set<Int>()
            for p in pts where abs(across(p) - c) < 0.08 {
                let u = along(p)
                if u >= a && u <= b { bins.insert(Int(floor(u / 0.05))) }
            }
            return min(1, Double(bins.count) * 0.05 / max(b - a, 1e-6))
        }
        /// Share of a line piece where the open floor seen ends (within one fine cell either side).
        func edgeCover(vertical: Bool, at c: Double, from a: Double, to b: Double) -> Double {
            guard let (g, o) = edge else { return 0 }
            var hit = 0, all = 0
            var u = a + cell / 2
            while u < b {
                all += 1
                let k = Int(((c - (vertical ? o.x : o.y)) / cell).rounded()), m = Int(floor((u - (vertical ? o.y : o.x)) / cell))
                var change = false
                for d in -1...1 {
                    let i0 = k + d - 1, i1 = k + d
                    let inA = vertical ? (i0 >= 0 && i0 < g.nx && m >= 0 && m < g.ny && g[i0, m]) : (i0 >= 0 && i0 < g.ny && m >= 0 && m < g.nx && g[m, i0])
                    let inB = vertical ? (i1 >= 0 && i1 < g.nx && m >= 0 && m < g.ny && g[i1, m]) : (i1 >= 0 && i1 < g.ny && m >= 0 && m < g.nx && g[m, i1])
                    if inA != inB { change = true }
                }
                if change { hit += 1 }
                u += cell
            }
            return all > 0 ? Double(hit) / Double(all) : 0
        }
        var walked = [Bool](repeating: false, count: n)
        for c in cams {
            guard let i = xs.firstIndex(where: { $0 > c.x }), let j = ys.firstIndex(where: { $0 > c.y }), i > 0, j > 0,
                  i - 1 < nx, j - 1 < ny else { continue }
            walked[(i - 1) * ny + (j - 1)] = true
        }
        // source = inside, sink = outside
        var g = MaxFlow(n + 2)
        let S = n, T = n + 1
        for i in 0..<nx { for j in 0..<ny {
            let k = i * ny + j
            let area = (xs[i + 1] - xs[i]) * (ys[j + 1] - ys[j])
            let border = i == 0 || j == 0 || i == nx - 1 || j == ny - 1
            let payOut = walked[k] && !border ? big : area * free[i][j]   // cost if this cell is put outside
            let payIn = border ? big : area * wEmpty * (1 - free[i][j])   // cost if put inside
            g.add(S, k, payOut)
            g.add(k, T, payIn)
            if i + 1 < nx {  // shared piece of the line x = xs[i + 1]
                let L = ys[j + 1] - ys[j]
                let cv = max(cover(xPts, along: { $0.y }, across: { $0.x }, at: xs[i + 1], from: ys[j], to: ys[j + 1]),
                             edgeCover(vertical: true, at: xs[i + 1], from: ys[j], to: ys[j + 1]))
                let w = L * (wAny + wGap * (1 - cv))
                g.add(k, k + ny, w); g.add(k + ny, k, w)
            }
            if j + 1 < ny {  // shared piece of the line y = ys[j + 1]
                let L = xs[i + 1] - xs[i]
                let cv = max(cover(yPts, along: { $0.x }, across: { $0.y }, at: ys[j + 1], from: xs[i], to: xs[i + 1]),
                             edgeCover(vertical: false, at: ys[j + 1], from: xs[i], to: xs[i + 1]))
                let w = L * (wAny + wGap * (1 - cv))
                g.add(k, k + 1, w); g.add(k + 1, k, w)
            }
        } }
        let side = g.sourceSide(S, T)
        var out = Grid(nx, ny)
        for k in 0..<n { out.v[k] = side[k] }
        return out
    }

    /// Lines where the region's edge runs straight: across = true gives x positions (edges between columns i and
    /// i + 1), false y positions. A line needs 50 cm of edge (after a light smoothing) and is the local peak.
    /// Where the chosen room's open floor runs on past the outermost wall line on a side (by 30 cm or more), one more
    /// line where it ends, so the cells the camera walked aren't lost in the outer ring (the "outerfree" switch, off in
    /// the app). A column of open floor counts once it holds 50 cm or more of it, so a sliver doesn't. The cells
    /// between still need to be half open floor or more to be inside.
    static func outerFreeLines(_ g: Grid, across: Bool, origin: Double, lines: [Double]) -> [Double] {
        guard let first = lines.min(), let last = lines.max() else { return [] }
        let n = across ? g.nx : g.ny, m = across ? g.ny : g.nx
        var lo: Int?, hi: Int?
        for i in 0..<n {
            var c = 0
            for j in 0..<m where across ? g[i, j] : g[j, i] { c += 1 }
            if Double(c) * cell >= 0.5 { if lo == nil { lo = i }; hi = i }
        }
        var out: [Double] = []
        if let lo { let x = origin + Double(lo) * cell; if x < first - 0.3 { out.append(x) } }
        if let hi { let x = origin + Double(hi + 1) * cell; if x > last + 0.3 { out.append(x) } }
        return out
    }

    static func edgeLines(_ g: Grid, across: Bool, origin: Double) -> [Double] {
        let n = across ? g.nx : g.ny, m = across ? g.ny : g.nx
        guard n > 2 else { return [] }
        var cnt = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { for j in 0..<m {
            let a = across ? g[i, j] : g[j, i], b = across ? g[i + 1, j] : g[j, i + 1]
            if a != b { cnt[i] += 1 }
        } }
        let sm = gaussian1D(cnt, sigma: 1.0)
        var out: [Double] = []
        for i in sm.indices where sm[i] * cell >= 0.5 {
            if (i > 0 && sm[i - 1] > sm[i]) || (i + 1 < sm.count && sm[i + 1] >= sm[i]) { continue }
            out.append(origin + Double(i + 1) * cell)
        }
        return out
    }

    /// Doors and windows as clues: a piece of wall line between two inside cells is closed when a located opening
    /// lies along it (within 20 cm, along it within 25 degrees) and the opening plus the wall points along the piece
    /// cover 60% of it or more, so a wide opening with no wall either side (open plan) stays open. Then the inside
    /// parts that hold 15% of the camera spots or more stay, with the part holding the most; the rest, reached only
    /// through a closed opening, go.
    static func doorSplit(_ g: Grid, xs: [Double], ys: [Double], cams: [SIMD2<Double>], clues: [(SIMD2<Double>, SIMD2<Double>)],
                          xPts: [SIMD2<Double>], yPts: [SIMD2<Double>]) -> Grid {
        let nx = g.nx, ny = g.ny
        func cover(_ pts: [SIMD2<Double>], along: (SIMD2<Double>) -> Double, across: (SIMD2<Double>) -> Double,
                   at c: Double, from a: Double, to b: Double) -> Set<Int> {
            var bins = Set<Int>()
            for p in pts where abs(across(p) - c) < 0.08 { let u = along(p); if u >= a && u <= b { bins.insert(Int(floor(u / 0.05))) } }
            return bins
        }
        func closed(vertical: Bool, at c: Double, from a: Double, to b: Double) -> Bool {
            var bins = vertical ? cover(xPts, along: { $0.y }, across: { $0.x }, at: c, from: a, to: b)
                                : cover(yPts, along: { $0.x }, across: { $0.y }, at: c, from: a, to: b)
            var any = false
            for (p, q) in clues {
                let d = q - p, L = simd_length(d)
                guard L > 0.1 else { continue }
                let par = vertical ? abs(d.y) / L : abs(d.x) / L
                guard par > cos(25 * Double.pi / 180) else { continue }
                let off = vertical ? abs((p.x + q.x) / 2 - c) : abs((p.y + q.y) / 2 - c)
                guard off < 0.2 else { continue }
                let u0 = max(a, min(vertical ? p.y : p.x, vertical ? q.y : q.x)), u1 = min(b, max(vertical ? p.y : p.x, vertical ? q.y : q.x))
                guard u1 - u0 > 0.3 else { continue }
                any = true
                var u = u0
                while u < u1 { bins.insert(Int(floor(u / 0.05))); u += 0.05 }
            }
            return any && Double(bins.count) * 0.05 >= 0.6 * (b - a)
        }
        // label inside cells with closed pieces as walls
        var lab = [Int](repeating: 0, count: nx * ny), n = 0
        for s in 0..<(nx * ny) where g.v[s] && lab[s] == 0 {
            n += 1; lab[s] = n; var stack = [s]
            while let k = stack.popLast() {
                let i = k / ny, j = k % ny
                var next: [(Int, Bool, Double, Double, Double)] = []  // (cell, vertical line?, at, from, to)
                if i + 1 < nx { next.append(((i + 1) * ny + j, true, xs[i + 1], ys[j], ys[j + 1])) }
                if i > 0 { next.append(((i - 1) * ny + j, true, xs[i], ys[j], ys[j + 1])) }
                if j + 1 < ny { next.append((i * ny + j + 1, false, ys[j + 1], xs[i], xs[i + 1])) }
                if j > 0 { next.append((i * ny + j - 1, false, ys[j], xs[i], xs[i + 1])) }
                for (m, v, c, a, b) in next where g.v[m] && lab[m] == 0 && !closed(vertical: v, at: c, from: a, to: b) {
                    lab[m] = n; stack.append(m)
                }
            }
        }
        if dumpPath != nil {
            FileHandle.standardError.write("doorSplit: \(clues.count) clues, \(n) parts\n".data(using: .utf8)!)
        }
        guard n > 1 else { return g }
        var count = [Int](repeating: 0, count: n + 1)
        for c in cams {
            guard let i = xs.firstIndex(where: { $0 > c.x }), let j = ys.firstIndex(where: { $0 > c.y }), i > 0, j > 0,
                  i - 1 < nx, j - 1 < ny else { continue }
            count[lab[(i - 1) * ny + (j - 1)]] += 1
        }
        let total = max(1, count[1...].reduce(0, +))
        let best = (1...n).max { count[$0] < count[$1] }!
        var out = g
        for k in out.v.indices where out.v[k] {
            let l = lab[k]
            out.v[k] = l == best || Double(count[l]) >= 0.15 * Double(total)
        }
        return out
    }

    static func mainDirection(_ N2: [SIMD2<Double>]) -> Double {
        let ang = N2.map { v -> Double in
            let a = atan2(v.y, v.x).truncatingRemainder(dividingBy: .pi / 2)
            return a < 0 ? a + .pi / 2 : a
        }
        var hist = [Double](repeating: 0, count: 90)
        for a in ang { hist[min(89, Int(a / (.pi / 2) * 90))] += 1 }
        let hs = gaussian1D(hist, sigma: 1.5, wrap: true)
        let i = hs.indices.max { hs[$0] < hs[$1] }!
        let c = (Double(i) + 0.5) * (.pi / 2) / 90
        var d: [Double] = []
        for a in ang {
            let x = 4 * (a - c)
            let w = atan2(sin(x), cos(x)) / 4
            if abs(w) < 4 * .pi / 180 { d.append(w) }
        }
        return d.count > 20 ? c + median(d) : c
    }

    // MARK: - outline

    typealias Seg = (SIMD2<Double>, SIMD2<Double>, Int)

    static func boundaryWalls(_ inside: Grid, xs: [Double], ys: [Double]) -> [Seg] {
        let nx = inside.nx, ny = inside.ny
        func pad(_ i: Int, _ j: Int) -> Bool { i >= 1 && i <= nx && j >= 1 && j <= ny ? inside[i - 1, j - 1] : false }
        var segs: [Seg] = []
        for i in 0...nx {
            var run: (Int, Int, Bool)?
            for j in 0..<ny {
                let a = pad(i, j + 1), b = pad(i + 1, j + 1)
                if a != b {
                    if let r = run, r.2 == b, r.1 == j - 1 { run = (r.0, j, r.2) } else {
                        if let r = run { segs.append((SIMD2(xs[i], ys[r.0]), SIMD2(xs[i], ys[r.1 + 1]), 0)) }
                        run = (j, j, b)
                    }
                } else if let r = run {
                    segs.append((SIMD2(xs[i], ys[r.0]), SIMD2(xs[i], ys[r.1 + 1]), 0)); run = nil
                }
            }
            if let r = run { segs.append((SIMD2(xs[i], ys[r.0]), SIMD2(xs[i], ys[r.1 + 1]), 0)) }
        }
        for j in 0...ny {
            var run: (Int, Int, Bool)?
            for i in 0..<nx {
                let a = pad(i + 1, j), b = pad(i + 1, j + 1)
                if a != b {
                    if let r = run, r.2 == b, r.1 == i - 1 { run = (r.0, i, r.2) } else {
                        if let r = run { segs.append((SIMD2(xs[r.0], ys[j]), SIMD2(xs[r.1 + 1], ys[j]), 1)) }
                        run = (i, i, b)
                    }
                } else if let r = run {
                    segs.append((SIMD2(xs[r.0], ys[j]), SIMD2(xs[r.1 + 1], ys[j]), 1)); run = nil
                }
            }
            if let r = run { segs.append((SIMD2(xs[r.0], ys[j]), SIMD2(xs[r.1 + 1], ys[j]), 1)) }
        }
        return segs
    }

    struct PKey: Hashable { let x: Int64, y: Int64
        init(_ p: SIMD2<Double>) { x = Int64((p.x * 10000).rounded()); y = Int64((p.y * 10000).rounded()) }
        var point: SIMD2<Double> { SIMD2(Double(x) / 10000, Double(y) / 10000) }
    }

    static func orderLoop(_ segs: [Seg]) -> [SIMD2<Double>]? {
        var adj: [PKey: [PKey]] = [:]
        var order: [PKey] = []
        for (a, b, _) in segs {
            let ka = PKey(a), kb = PKey(b)
            if adj[ka] == nil { order.append(ka) }
            adj[ka, default: []].append(kb)
            if adj[kb] == nil { order.append(kb) }
            adj[kb, default: []].append(ka)
        }
        guard !adj.isEmpty, adj.values.allSatisfy({ $0.count == 2 }) else { return nil }
        let start = order[0]
        var loop = [start]
        var prev: PKey?, cur = start
        while true {
            let nb = adj[cur]!
            let nxt = nb[0] != prev ? nb[0] : nb[1]
            if nxt == start { break }
            loop.append(nxt)
            prev = cur; cur = nxt
            if loop.count > adj.count { return nil }
        }
        guard loop.count == adj.count else { return nil }
        let pts = loop.map(\.point)
        var out: [SIMD2<Double>] = []
        let n = pts.count
        for i in 0..<n {
            let p = pts[(i - 1 + n) % n], q = pts[i], r = pts[(i + 1) % n]
            if (abs(p.x - q.x) < 1e-6 && abs(q.x - r.x) < 1e-6) || (abs(p.y - q.y) < 1e-6 && abs(q.y - r.y) < 1e-6) { continue }
            out.append(q)
        }
        return out
    }

    static func simplifyLoop(_ loop: [SIMD2<Double>]?, minLen: Double = minWall) -> [SIMD2<Double>]? {
        guard var P = loop else { return nil }
        for _ in 0..<500 {
            let n = P.count
            if n <= 4 { break }
            let L = (0..<n).map { abs(P[($0 + 1) % n].x - P[$0].x) + abs(P[($0 + 1) % n].y - P[$0].y) }
            let i = L.indices.min { L[$0] < L[$1] }!
            if L[i] >= minLen - 1e-6 { break }  // a wall exactly at the cutoff stays (grid sums carry rounding)
            let a = (i - 1 + n) % n, b = (i + 1) % n
            let la = L[a], lb = L[b]
            let constX = abs(P[a].x - P[i].x) < 1e-6
            let cval = constX ? (la * P[i].x + lb * P[b].x) / max(la + lb, 1e-9)
                              : (la * P[i].y + lb * P[b].y) / max(la + lb, 1e-9)
            let va = a, vb = (b + 1) % n
            if constX { P[va].x = cval; P[vb].x = cval } else { P[va].y = cval; P[vb].y = cval }
            P = P.enumerated().filter { $0.offset != i && $0.offset != b }.map(\.element)
            var changed = true
            while changed && P.count > 4 {
                changed = false
                let m = P.count
                for k in 0..<m {
                    let p = P[(k - 1 + m) % m], q = P[k], r = P[(k + 1) % m]
                    let same = abs(p.x - q.x) < 1e-9 && abs(p.y - q.y) < 1e-9
                    let col = (abs(p.x - q.x) < 1e-6 && abs(q.x - r.x) < 1e-6) || (abs(p.y - q.y) < 1e-6 && abs(q.y - r.y) < 1e-6)
                    if same || col { P.remove(at: k); changed = true; break }
                }
            }
        }
        for k in P.indices {
            let p = P[k], q = P[(k + 1) % P.count]
            if abs(p.x - q.x) > 1e-6 && abs(p.y - q.y) > 1e-6 { return nil }
        }
        return P
    }
}
/// Maximum flow (Dinic) for the room cut: a few thousand cells at most.
struct MaxFlow {
    struct Edge { var to: Int; var cap: Double }
    var edges: [Edge] = []
    var adj: [[Int]]
    init(_ n: Int) { adj = Array(repeating: [], count: n) }
    mutating func add(_ a: Int, _ b: Int, _ c: Double) {
        guard c > 0 else { return }
        adj[a].append(edges.count); edges.append(Edge(to: b, cap: c))
        adj[b].append(edges.count); edges.append(Edge(to: a, cap: 0))
    }
    /// After the maximum flow, the nodes still reachable from s: the source side of a minimum cut.
    mutating func sourceSide(_ s: Int, _ t: Int) -> [Bool] {
        let n = adj.count
        while true {
            var level = [Int](repeating: -1, count: n); level[s] = 0
            var q = [s], h = 0
            while h < q.count { let u = q[h]; h += 1
                for e in adj[u] where edges[e].cap > 1e-12 && level[edges[e].to] < 0 { level[edges[e].to] = level[u] + 1; q.append(edges[e].to) } }
            if level[t] < 0 { return level.map { $0 >= 0 } }
            var it = [Int](repeating: 0, count: n)
            func push(_ u: Int, _ f: Double) -> Double {
                if u == t { return f }
                while it[u] < adj[u].count {
                    let e = adj[u][it[u]], v = edges[e].to
                    if edges[e].cap > 1e-12 && level[v] == level[u] + 1 {
                        let d = push(v, min(f, edges[e].cap))
                        if d > 0 { edges[e].cap -= d; edges[e ^ 1].cap += d; return d }
                    }
                    it[u] += 1
                }
                return 0
            }
            while true { let f = push(s, .infinity); if f <= 0 { break } }
        }
    }
}
#endif
