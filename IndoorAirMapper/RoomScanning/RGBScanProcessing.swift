#if DEBUG
import Foundation
import simd

/// What the camera-only test keeps of a scan: pictures with poses, and the phone's points, each tagged with the
/// picture that was newest when the point was first seen (so the coach can split the walk in two).
struct RGBCaptureFile: Codable, Sendable {
    struct Frame: Codable, Sendable {
        let uptimeSeconds: TimeInterval
        let jpeg: Data
        let width: Int
        let height: Int
        /// ARKit's native sensor orientation; JPEG is not rotated. Matrices are column-major.
        let intrinsicsColumnMajor: [Float]
        let cameraToWorldColumnMajor: [Float]
    }

    var schemaVersion = 2
    var coordinateSystem = "ARKit world; right-handed; Y up; metres; tracking estimates, not validated"
    var frameImageOrientation = "native sensor; no EXIF rotation applied"
    var frames: [Frame]
    /// Flat xyz triples.
    var worldPointsXYZ: [Float]
    /// For each point, the index of the newest picture when it was first seen (-1 before the first picture).
    var pointFrameIndex: [Int]?
    var scanSeconds: Double?
}

enum RGBConvert {
    // ARKit world (y up) to the fit's world (z up): (x, y, z) -> (x, -z, y). Camera: flip y and z.
    static let A = simd_double3x3(rows: [SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 1, 0)])
    static let flip = simd_double3x3(diagonal: SIMD3(1, -1, -1))

    static func fitPoint(_ p: SIMD3<Float>) -> SIMD3<Double> { A * SIMD3<Double>(p) }

    /// Back from the fit's world to ARKit's.
    static func arkitPoint(_ p: SIMD3<Double>) -> SIMD3<Float> { SIMD3<Float>(A.transpose * p) }

    static func fitFrame(cameraToWorld m: [Float], intrinsics k: [Float], width: Int, height: Int) -> RGBRoomFit.Frame {
        let M = simd_double4x4(columns: (SIMD4(Double(m[0]), Double(m[1]), Double(m[2]), Double(m[3])),
                                         SIMD4(Double(m[4]), Double(m[5]), Double(m[6]), Double(m[7])),
                                         SIMD4(Double(m[8]), Double(m[9]), Double(m[10]), Double(m[11])),
                                         SIMD4(Double(m[12]), Double(m[13]), Double(m[14]), Double(m[15]))))
        let R3 = simd_double3x3(columns: (SIMD3(M.columns.0.x, M.columns.0.y, M.columns.0.z),
                                          SIMD3(M.columns.1.x, M.columns.1.y, M.columns.1.z),
                                          SIMD3(M.columns.2.x, M.columns.2.y, M.columns.2.z)))
        let R = A * R3 * flip
        let T = A * SIMD3(M.columns.3.x, M.columns.3.y, M.columns.3.z)
        let pose = simd_double4x4(columns: (SIMD4(R.columns.0, 0), SIMD4(R.columns.1, 0), SIMD4(R.columns.2, 0), SIMD4(T, 1)))
        // column-major intrinsics: fx = k[0], fy = k[4], cx = k[6], cy = k[7]; scaled to 256 x 192
        let sx = 256.0 / Double(width), sy = 192.0 / Double(height)
        return RGBRoomFit.Frame(pose: pose, fx: Double(k[0]) * sx, fy: Double(k[4]) * sy, cx: Double(k[6]) * sx,
                                cy: Double(k[7]) * sy, w: 256, h: 192)
    }

    static func fitFrames(_ c: RGBCaptureFile) -> [RGBRoomFit.Frame] {
        c.frames.map { fitFrame(cameraToWorld: $0.cameraToWorldColumnMajor, intrinsics: $0.intrinsicsColumnMajor,
                                width: $0.width, height: $0.height) }
    }

    static func fitPoints(_ c: RGBCaptureFile) -> [SIMD3<Double>] {
        stride(from: 0, to: c.worldPointsXYZ.count - 2, by: 3).map {
            fitPoint(SIMD3(c.worldPointsXYZ[$0], c.worldPointsXYZ[$0 + 1], c.worldPointsXYZ[$0 + 2]))
        }
    }
}

// MARK: - the live coach

struct RGBCoachState: Sendable {
    enum WallState: Sendable { case settled, shaky }
    struct WallLine: Sendable {
        var a: SIMD2<Double>  // fit world x, y (z up)
        var b: SIMD2<Double>
        var state: WallState
        var length: Double
    }
    var walls: [WallLine] = []
    var percent: Int = 0
    var hint: String = "Walk slowly around the room and point the iPhone at each wall."
    var area: Double?
    var weakest: SIMD2<Double>?  // the middle of the wall that needs the most help
}

enum RGBCoach {
    /// One look at the scan so far: the outline from every picture, and from the even and odd pictures apart.
    /// A wall is settled when both halves put a wall within 10 cm of it and points back half its length.
    /// The percent is half how much of the outline is settled (70 percent settled counts as all) and half how
    /// still the floor area has kept since `areaBefore` (about 15 seconds earlier): on the 40 test rooms the
    /// halves agreeing barely predicted the real error, but an area that had stopped changing cut the worst
    /// errors in half. So the percent says how complete the scan looks, not how accurate it is.
    static func evaluate(points P: [SIMD3<Double>], tags: [Int], frames: [RGBRoomFit.Frame],
                         camera: SIMD3<Double>?, forward: SIMD3<Double>?, areaBefore: Double?) -> RGBCoachState {
        var st = RGBCoachState()
        guard frames.count >= 12, P.count >= 300 else {
            st.percent = min(10, frames.count)
            return st
        }
        let full = RGBRoomFit.fitPoints(P, frames: frames)
        guard full.ok, let walls = full.walls, let rot = full.rot else {
            st.percent = 10
            st.hint = "Keep going: point the iPhone at the walls you haven't covered yet."
            return st
        }
        func half(_ parity: Int) -> RGBRoomFit.Result {
            let fi = frames.indices.filter { $0 % 2 == parity }
            let keepFrame = Set(fi)
            let pts = P.indices.filter { tags[$0] >= 0 && keepFrame.contains(tags[$0]) }.map { P[$0] }
            return RGBRoomFit.fitPoints(pts, frames: fi.map { frames[$0] })
        }
        let a = half(0), b = half(1)
        let R = simd_double2x2(rows: [SIMD2(rot[0][0], rot[0][1]), SIMD2(rot[1][0], rot[1][1])])
        func world(_ p: [Double]) -> SIMD2<Double> { R.transpose * SIMD2(p[0], p[1]) }
        func worldWalls(_ r: RGBRoomFit.Result) -> [(SIMD2<Double>, SIMD2<Double>)] {
            guard r.ok, let ws = r.walls, let ro = r.rot else { return [] }
            let RR = simd_double2x2(rows: [SIMD2(ro[0][0], ro[0][1]), SIMD2(ro[1][0], ro[1][1])])
            return ws.map { (RR.transpose * SIMD2($0.a[0], $0.a[1]), RR.transpose * SIMD2($0.b[0], $0.b[1])) }
        }
        let wa = worldWalls(a), wb = worldWalls(b)
        func backed(_ p: SIMD2<Double>, _ q: SIMD2<Double>, by list: [(SIMD2<Double>, SIMD2<Double>)]) -> Bool {
            let d = simd_normalize(q - p), n = SIMD2(-d.y, d.x), L = simd_length(q - p)
            return list.contains { (c, e) in
                let de = simd_normalize(e - c)
                guard abs(simd_dot(d, de)) > cos(15 * .pi / 180) else { return false }
                let off = 0.5 * (abs(simd_dot(c - p, n)) + abs(simd_dot(e - p, n)))
                guard off < 0.10 else { return false }
                let s = [simd_dot(c - p, d), simd_dot(e - p, d)].sorted()
                return min(s[1], L) - max(s[0], 0) >= 0.5 * min(L, simd_length(e - c))
            }
        }
        var settledLen = 0.0, total = 0.0
        var weakest: (Double, SIMD2<Double>)?
        for w in walls {
            let p = world(w.a), q = world(w.b)
            let ok = backed(p, q, by: wa) && backed(p, q, by: wb) && w.seen >= 0.5
            st.walls.append(.init(a: p, b: q, state: ok ? .settled : .shaky, length: w.length))
            total += w.length
            if ok { settledLen += w.length } else if w.length >= RGBRoomFit.minWall,
                                                      weakest == nil || w.length > weakest!.0 {
                weakest = (w.length, (p + q) / 2)
            }
        }
        st.area = full.area
        let cover = min(1, (total > 0 ? settledLen / total : 0) / 0.7)
        var still = 0.0
        if let before = areaBefore, let now = full.area, now > 0 {
            let change = abs(now - before) / now
            still = max(0, min(1, 1 - (change - 0.03) / 0.12))
        }
        st.percent = max(10, Int(((0.5 * cover + 0.5 * still) * 100).rounded()))
        st.weakest = weakest?.1
        st.hint = hint(weakest: weakest?.1, camera: camera, forward: forward, percent: st.percent)
        return st
    }

    static func hint(weakest: SIMD2<Double>?, camera: SIMD3<Double>?, forward: SIMD3<Double>?, percent: Int) -> String {
        if percent >= 95 { return "The room looks complete. Tap Finish Scan." }
        guard let m = weakest, let c = camera, let f = forward else {
            return "Keep going: walk along the walls and point at the corners."
        }
        let to = m - SIMD2(c.x, c.y)
        let dist = simd_length(to)
        let fw = SIMD2(f.x, f.y)
        guard simd_length(fw) > 0.2, dist > 0.01 else { return "Point the iPhone at the orange wall." }
        let ang = atan2(fw.x * to.y - fw.y * to.x, simd_dot(fw, to)) * 180 / .pi  // left is positive
        if ang > 45 { return "Turn left to the orange wall." }
        if ang < -45 { return "Turn right to the orange wall." }
        if dist > 3 { return "Walk toward the orange wall." }
        return "Move slowly along the orange wall, pointing at it."
    }
}

// MARK: - after the scan

struct RGBScanResult: Codable, Sendable {
    struct Method: Codable, Sendable {
        var name: String
        var fit: RGBRoomFit.Result
        var heightFromDepth: Double?
        var seconds: Double
        var picturesScaled: Int
    }
    var methods: [Method]
    var pointCount: Int
    var pictureCount: Int
    var scanSeconds: Double?
}

enum RGBProcess {
    /// Points only, then each available depth model: its maps scaled to the points carve the free space (the
    /// walls still come from the points) and give the ceiling.
    static func run(_ capture: RGBCaptureFile, kinds: [RGBDepthKind],
                    progress: @Sendable (String) -> Void) -> RGBScanResult {
        let frames = RGBConvert.fitFrames(capture)
        let P = RGBConvert.fitPoints(capture)
        var methods: [RGBScanResult.Method] = []
        progress("Finding walls from the points")
        let t0 = Date()
        let pointsOnly = RGBRoomFit.fitPoints(P, frames: frames)
        methods.append(.init(name: "Points only", fit: pointsOnly, heightFromDepth: nil,
                             seconds: Date().timeIntervalSince(t0), picturesScaled: 0))
        let pictures = capture.frames.map(\.jpeg)
        for kind in kinds where RGBDepth.available(kind) {
            let t1 = Date()
            let n = pictures.count
            guard let maps = try? RGBDepth.run(kind, pictures: pictures, frames: frames,
                                                progress: { progress("\(kind.rawValue): picture \($0) of \(n)") })
            else { continue }
            progress("\(kind.rawValue): fitting the room")
            var sets: [RGBRoomFit.PointSet] = []
            for (i, m) in maps.enumerated() {
                guard let m, let s = RGBDepth.scaled(m, frame: frames[i], points: P, inverse: kind.isInverse) else { continue }
                sets.append(RGBRoomFit.framePoints(depth: s.v, w: s.w, h: s.h, frame: frames[i]))
            }
            let fit = RGBRoomFit.fitPoints(P, frames: frames, depthSets: sets)
            let (fz, cz) = RGBRoomFit.floorAndCeiling(sets)
            var height: Double?
            if let fz, let cz { height = cz - fz }
            methods.append(.init(name: kind.rawValue, fit: fit, heightFromDepth: height,
                                 seconds: Date().timeIntervalSince(t1), picturesScaled: sets.count))
        }
        return RGBScanResult(methods: methods, pointCount: P.count, pictureCount: frames.count,
                             scanSeconds: capture.scanSeconds)
    }
}
#endif
