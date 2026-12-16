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
    var coordinateSystem = "ARKit world; right-handed; Y up; metres; ARKit's own estimates, not validated"
    var frameImageOrientation = "native sensor; no EXIF rotation applied"
    var frames: [Frame]
    /// Flat xyz triples.
    var worldPointsXYZ: [Float]
    /// For each point, the index of the newest picture when it was first seen (-1 before the first picture).
    var pointFrameIndex: [Int]?
    var scanSeconds: Double?
    /// ARKit's own flat surfaces (no LiDAR needed), as they stood when the scan ended.
    var planes: [Plane]?
    /// Each ARKit point by its identifier over the whole walk: its first, last and mean position and how many
    /// pictures saw it (a test of whether ARKit's later guesses sit closer to the walls than the first).
    var tracks: Tracks?
    /// Small pictures with their poses: five a second at 640 pixels until 2026-12-15, then three a second at 1024, each
    /// taken when the iPhone turns slowly (depth from matching neighbouring pictures, and the 3D photo model).
    var denseFrames: [Frame]?
    /// Furniture the live scan named from the pictures (RGBObjects), as it stood when the scan ended.
    var namedObjects: [NamedObject]?

    struct NamedObject: Codable, Sendable {
        var kind: String
        /// Four corners on the floor, fit world x, y (z up), flat.
        var cornersXY: [Double]
        var bottom: Double, top: Double
    }

    struct Track: Sendable {
        var first: SIMD3<Float>
        var last: SIMD3<Float>
        var sum: SIMD3<Double>
        var count: Int
        init(_ p: SIMD3<Float>) { first = p; last = p; sum = SIMD3<Double>(p); count = 1 }
        mutating func add(_ p: SIMD3<Float>) { last = p; sum += SIMD3<Double>(p); count += 1 }
    }

    struct Tracks: Codable, Sendable {
        /// Flat xyz triples, one per point, in the same order in each list.
        var firstXYZ: [Float]
        var lastXYZ: [Float]
        var meanXYZ: [Float]
        var sightings: [Int]
        init(_ t: [Track]) {
            firstXYZ = t.flatMap { [$0.first.x, $0.first.y, $0.first.z] }
            lastXYZ = t.flatMap { [$0.last.x, $0.last.y, $0.last.z] }
            meanXYZ = t.flatMap { tr -> [Float] in let m = tr.sum / Double(tr.count); return [Float(m.x), Float(m.y), Float(m.z)] }
            sightings = t.map(\.count)
        }
    }

    struct Plane: Codable, Sendable {
        let kind: String  // ARKit's label: table, seat, floor, wall, ceiling, door, window, none
        let horizontal: Bool
        /// Plane to world, column-major; the plane is its x-z plane.
        let transformColumnMajor: [Float]
        /// The outline in the plane's own x-z, flat pairs.
        let boundaryXZ: [Float]
        let width: Float
        let height: Float
        let centerX: Float
        let centerZ: Float
    }
}

enum RGBConvert {
    /// ARKit's floor, only when it really is the floor: of the surfaces ARKit calls floor that sit 0.7 to 2.2 m
    /// under the iPhone's usual height, the lowest with no flat layer of points under it. On Eli's 2026-12-13 scan
    /// ARKit called a 1 by 1.2 m surface 65 cm above the floor "floor" (the iPhone 0.5 m above it); the app trusted
    /// it and drew every line too high. A layer is 1.5 percent of the points or more within 10 cm of one height, 15
    /// cm or more lower, over three one-metre squares or more: scattered points under a real floor (a glossy floor
    /// mirrors the room, 0.4 percent on Eli's scan p) are not one.
    /// `points`: (horizontal place, height); `cameraHeights`: the iPhone's; both in the planes' own up axis.
    static func trustedFloor(_ planes: [RGBCaptureFile.Plane], points: [(SIMD2<Double>, Double)],
                             cameraHeights: [Double]) -> Double? {
        let cams = cameraHeights.sorted()
        guard !cams.isEmpty else { return nil }
        let held = cams[cams.count / 2]
        let cands = planes.filter { $0.horizontal && $0.kind == "floor" }
            .map { Double($0.transformColumnMajor[13]) }
            .filter { held - $0 >= 0.7 && held - $0 <= 2.2 }
            .sorted()
        for y in cands {
            var bands: [Int: (count: Int, squares: Set<SIMD2<Int>>)] = [:]
            for (xy, z) in points where z < y - 0.15 && held - z <= 2.2 {
                let b = Int((z / 0.05).rounded(.down))
                var e = bands[b] ?? (0, [])
                e.count += 1
                e.squares.insert(SIMD2(Int(xy.x.rounded(.down)), Int(xy.y.rounded(.down))))
                bands[b] = e
            }
            // a band with the one above it (10 cm), so a layer on a band's edge isn't split in two
            let layer = bands.contains { b, e in
                let up = bands[b + 1] ?? (0, [])
                return e.count + up.count >= max(10, Int(0.015 * Double(points.count)))
                    && e.squares.union(up.squares).count >= 3
            }
            if !layer { return y }
        }
        return nil
    }

    /// The lowest level surface ARKit has found, of any kind, 0.7 to 2.2 m under where the iPhone is held (the
    /// median of the pictures' heights) and at least half a square metre (a floor patch, not a step or a stool's
    /// seat).
    static func lowestLevelSurface(_ planes: [RGBCaptureFile.Plane], frames: [RGBRoomFit.Frame]) -> Double? {
        let cams = frames.map(\.position.z).sorted()
        guard !cams.isEmpty else { return nil }
        let held = cams[cams.count / 2]
        return planes.filter { $0.horizontal && Double($0.width * $0.height) >= 0.5 }
            .map { Double($0.transformColumnMajor[13]) }
            .filter { held - $0 >= 0.7 && held - $0 <= 2.2 }
            .min()
    }

    static func trustedFloor(_ planes: [RGBCaptureFile.Plane], points P: [SIMD3<Double>],
                             frames: [RGBRoomFit.Frame]) -> Double? {
        trustedFloor(planes, points: P.map { (SIMD2($0.x, $0.y), $0.z) }, cameraHeights: frames.map(\.position.z))
    }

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
    var weakest: SIMD2<Double>?  // the middle of the wall to look at next
    var floorZ: Double?  // fit world heights for drawing the edges in the room
    var ceilingZ: Double?
    var theta: Double?  // the room's direction once locked
    var outline: [SIMD2<Double>] = []  // the outline on screen, fit world corners
    /// Furniture seen in two looks in a row: footprint corners (fit world), bottom and top.
    struct Piece: Sendable {
        var corners: [SIMD2<Double>]
        var bottom: Double, top: Double
        var kind: String
    }
    var furniture: [Piece] = []
}

/// What the coach remembers between looks, so the plan on screen holds still.
struct RGBCoachMemory: Sendable {
    var shown: [SIMD2<Double>] = []  // the outline on screen, corners in order
    var agree: [Int] = []  // per shown wall: looks in a row that put a wall there
    var percent = 0
    var target: SIMD2<Double>?
    var areas: [Double] = []  // the outline's area at each look (about 3 seconds apart)
    var thetas: [Double] = []  // the room's direction from the first looks; locked after three
    var pending: [SIMD2<Double>] = []  // a different outline seen once, shown if the next look agrees
    var differing = 0  // looks in a row whose outline differed from the one on screen
    var floorZ: Double?
    var ceilingZ: Double?
    var pieces: [RGBCoachState.Piece] = []  // the last look's furniture, shown once the next look agrees
    var hint: String?  // the hint on screen and how many looks it has shown, so it doesn't flip every look
    var hintLooks = 0
    var seen = (points: 0, frames: 0)  // what the last counted look had, so standing still adds no looks
    var ready = false  // the room looks complete now; clears when the room grows again
}

/// Replaying Eli's fifth phone scan (2026-12-12) showed why the first coach jumped: every look refitted the room from
/// scratch, so notches of 10 to 30 cm came and went, the wall count ran from 6 to 12, and since the even and odd
/// halves of the walk rarely agreed no wall turned green and the percent followed how fast the area grew. Now:
/// the room's direction is locked after three looks; the outline on screen drops jogs under 60 cm and changes when
/// two looks in a row differ from it by 15 cm or 5 percent of the area; walls move onto ARKit's own wall surfaces; a wall turns green after three looks in a row
/// put a wall within 15 cm of it and the iPhone has points on half of it with few past it; and the percent only
/// goes up.
enum RGBCoach {
    static let lookAgain = 0.15
    static let settleLooks = 3

    static func evaluate(points P: [SIMD3<Double>], frames: [RGBRoomFit.Frame], camera: SIMD3<Double>?,
                         forward: SIMD3<Double>?, planes: [RGBCaptureFile.Plane] = [],
                         seams: [(SIMD2<Double>, SIMD2<Double>, Double)] = [],
                         memory m: inout RGBCoachMemory) -> RGBCoachState {
        var st = RGBCoachState()
        func finish() -> RGBCoachState {
            st.percent = m.percent
            st.floorZ = m.floorZ
            st.ceilingZ = m.ceilingZ
            st.theta = m.thetas.count >= 3 ? quarterMedian(m.thetas) : nil
            st.outline = m.shown
            return st
        }
        guard frames.count >= 12, P.count >= 300 else {
            m.percent = max(m.percent, min(10, frames.count))
            return finish()
        }
        let locked: Double? = m.thetas.count >= 3 ? quarterMedian(m.thetas) : nil
        var arkitFloorNow = RGBConvert.trustedFloor(planes, points: P, frames: frames)
        var full = RGBRoomFit.fitPoints(P, frames: frames, theta: locked, floor: arkitFloorNow)
        // Nothing level lies under the floor: a level surface ARKit found well below the points' floor is the
        // floor, whatever ARKit called it. On Eli's 2026-12-13 bedroom scan ARKit called the floor a seat, and the
        // points' floor was the top of the bed, 65 cm up, so every line was laid from the bed.
        if arkitFloorNow == nil, let pf = full.floor,
           let low = RGBConvert.lowestLevelSurface(planes, frames: frames), low < pf - 0.15 {
            arkitFloorNow = low
            full = RGBRoomFit.fitPoints(P, frames: frames, theta: locked, floor: low)
        }
        guard full.ok, let walls = full.walls, let rot = full.rot, walls.count >= 3 else {
            m.percent = max(m.percent, 10)
            st.walls = lines(m.shown, m.agree)
            st.hint = m.shown.isEmpty ? "Keep going: point the iPhone at the walls you haven't covered yet."
                                      : "Keep going: walk along the walls and aim at the corners."
            return finish()
        }
        if locked == nil, let t = full.theta { m.thetas.append(t) }
        let R = simd_double2x2(rows: [SIMD2(rot[0][0], rot[0][1]), SIMD2(rot[1][0], rot[1][1])])
        let loopRot = walls.map { SIMD2($0.a[0], $0.a[1]) }
        var simple = RGBRoomFit.simplifyLoop(loopRot, minLen: 0.6) ?? loopRot
        simple = snapToSurfaces(simple, surfaces: wallSurfaces(planes).map { (R * $0.0, R * $0.1, $0.2) })
        let new = simple.map { R.transpose * $0 }
        let newArea = polygonArea(new)

        if m.shown.isEmpty {
            m.shown = new
            m.agree = Array(repeating: 1, count: new.count)
        } else {
            let moved = max(outlineGap(new, m.shown), outlineGap(m.shown, new))
            let oldArea = polygonArea(m.shown)
            let areaChange = oldArea > 0 ? abs(newArea - oldArea) / oldArea : 1
            let pendingAgrees: Bool = {
                guard !m.pending.isEmpty else { return false }
                let a0 = polygonArea(m.pending)
                return max(outlineGap(new, m.pending), outlineGap(m.pending, new)) < lookAgain
                    && a0 > 0 && abs(newArea - a0) / a0 < 0.05
            }()
            if moved < lookAgain && areaChange < 0.05 {
                m.pending = []
                m.differing = 0
                // Same room: keep the plan still and count one more look for each wall the new fit backs.
                let backedNow = edges(m.shown).map { backed($0, by: edges(new)) }
                m.agree = zip(m.agree, backedNow).map { $1 ? $0 + 1 : 0 }
            } else if !pendingAgrees && m.differing < 1 {
                // A different outline once: wait for the next look before redrawing. (Waiting for two looks that
                // agree froze the plan for 50 seconds while Eli walked into new parts of the frog room: a growing
                // room differs at every look.)
                m.pending = new
                m.differing += 1
            } else {
                // Two looks in a row saw the room differently: show the new outline, keeping the count of walls
                // that were already there.
                m.pending = []
                m.differing = 0
                let old = edges(m.shown)
                m.agree = edges(new).map { e in
                    var best = 0
                    for (k, o) in old.enumerated() where backed(e, by: [o]) { best = max(best, m.agree[k]) }
                    return best + 1
                }
                m.shown = new
            }
        }
        // ARKit's own floor, when it has found one, is steadier than the floor from the points.
        let arkitFloor = arkitFloorNow
        let floorZ = arkitFloor ?? full.floor ?? P.map(\.z).min() ?? 0
        // Heights for the edges drawn in the room: held unless they move by 15 cm. ARKit rarely finds points on a
        // plain ceiling, so without one the top edge sits 2.4 m up.
        if m.floorZ.map({ abs($0 - floorZ) > 0.15 }) ?? true { m.floorZ = floorZ }
        let top = full.ceiling.flatMap { $0 - floorZ > 1.9 && $0 - floorZ < 4 ? $0 : nil } ?? floorZ + 2.4
        if m.ceilingZ.map({ abs($0 - top) > 0.15 }) ?? true { m.ceilingZ = top }
        let ccw = signedArea(m.shown) > 0
        let surfacesWorld = wallSurfaces(planes) + seams
        let evidence = edges(m.shown).map { e -> Double in
            // Points on the wall, or ARKit's own wall surfaces or the floor edges in the pictures along it: a
            // plain painted wall gives few points however long it is looked at, so on Eli's scans most walls
            // never settled and the percent stalled at 40 to 55.
            let found = surfaceCover(e, surfacesWorld)
            let on = max(wallEvidence(e, points: P, floor: floorZ), found)
            // Points well past a wall say the room goes on there, unless a surface or a floor edge shows the wall
            // itself (points past it then come through a doorway or a window).
            let past = beyondShare(e, outwardLeft: !ccw, points: P, floor: floorZ)
            return past > 0.3 && found < 0.5 ? 0 : on
        }
        st.walls = lines(m.shown, m.agree, evidence)
        st.furniture = livePieces(P, frames: frames, planes: planes, fit: full, R: R, memory: &m)
        st.area = polygonArea(m.shown)
        // A look counts towards "the room has stopped growing" only when it brought new points or pictures:
        // standing still, or a pause while the iPhone can't place itself, must not run the clock.
        if P.count != m.seen.points || frames.count != m.seen.frames {
            m.seen = (P.count, frames.count)
            m.areas.append(st.area ?? 0)
        }
        // How much of the outline you have looked at: a wall counts as far as it is settled, or as far as two
        // pictures saw it face on enough from within 6 m when something shows it's there. The settled rule alone needs points on the wall, and in
        // Eli's frog room the closet doors and the doorways gave too few, so two fifths of the outline never
        // settled and the scan never reached done (2026-12-12).
        let total = st.walls.reduce(0) { $0 + $1.length }
        // A wall with nothing on it at all (no points, surface or floor edge) is the outline's guess, often across
        // a part of the room not walked yet, so looking at it doesn't count: on the replays of Eli's scans that
        // guess let done show at 17 m2 in a 22 m2 room.
        let looked = st.walls.indices.reduce(0.0) { sum, k in
            let w = st.walls[k]
            let credit = w.state == .settled ? 1
                : (k < evidence.count && evidence[k] >= 0.2
                    ? viewedShare((w.a, w.b), frames: frames, floor: floorZ,
                                  others: st.walls.indices.filter { $0 != k }.map { (st.walls[$0].a, st.walls[$0].b) })
                    : 0)
            return sum + w.length * credit
        }
        let share = total > 0 ? looked / total : 0
        // 10 percent for a first outline and up to 80 more as its walls settle; the last 10 once four fifths of
        // the outline has settled and the area has held within 3 percent for 15 seconds. At most 10 up a look; it drops back when the room grows again.
        var raw = Int((10 + 80 * share).rounded())
        // Looks come every 1.5 seconds: ten back is 15 seconds. A short jog that never settles doesn't hold the
        // room back once four fifths of the outline has.
        // The room still grows when the area now (the middle of the last three counted looks) is more than `by`
        // above the area `looks` looks ago (the middle of the five looks up to then). Only growth counts: the
        // area wobbling both ways kept the old rule (held within 5 percent) at 70 for the last 90 seconds of Eli's
        // 2026-12-12 scan. Middles, not the largest, so one odd outline can't hide growth after it.
        func median(_ a: ArraySlice<Double>) -> Double {
            let s = a.sorted()
            return s.isEmpty ? 0 : s[s.count / 2]
        }
        func grew(_ looks: Int, by: Double) -> Bool {
            guard m.areas.count >= looks + 5 else { return true }
            let now = median(m.areas.suffix(3))
            let before = median(m.areas.dropLast(looks).suffix(5))
            return before <= 0 || now > before * (1 + by)
        }
        // While the room is still growing the percent stops at 70: on Eli's frog room scan it read 90 while only
        // three quarters of the room was found. Done is a separate check made fresh each look, so walking into a
        // missed alcove after a pause takes it away again.
        let growing = grew(7, by: 0.05)
        if growing { raw = min(raw, 70) }
        m.ready = share >= 0.8 && !grew(10, by: 0.03)
        m.percent = m.ready ? 100 : min(max(m.percent, min(raw, m.percent + 10)), 90)
        if growing { m.percent = min(m.percent, 70) }

        // Next wall to look at: keep the same one until it settles.
        let open = st.walls.filter { $0.state == .shaky && $0.length >= 0.6 }
        if let t = m.target, let keep = open.min(by: { simd_distance(mid($0), t) < simd_distance(mid($1), t) }),
           simd_distance(mid(keep), t) < 0.8 {
            m.target = mid(keep)
        } else if let c = camera, let pick = open.max(by: { score($0, c) < score($1, c) }) {
            m.target = mid(pick)
        } else {
            m.target = nil
        }
        st.weakest = m.target
        // A hint stays at least three looks (4.5 seconds) unless the room is done: turning on the spot flipped
        // it between left, right and around every look in Eli's recording.
        let next = hint(target: m.target, camera: camera, forward: forward, percent: m.percent)
        if m.hint == nil || m.hintLooks >= 3 || m.percent >= 95 || m.hint?.hasPrefix("The room looks complete") == true {
            if next != m.hint { m.hint = next; m.hintLooks = 0 }
        }
        m.hintLooks += 1
        st.hint = m.hint ?? next
        return finish()
    }

    private static func mid(_ w: RGBCoachState.WallLine) -> SIMD2<Double> { (w.a + w.b) / 2 }

    /// Furniture for the small 3D model while scanning: ARKit's tables and seats with the solid pieces from the
    /// points (the finished scan's own way, RGBProcess.furniture), each shown once two looks in a row put a piece
    /// of the same kind within 40 cm of it, so boxes don't flicker.
    static func livePieces(_ P: [SIMD3<Double>], frames: [RGBRoomFit.Frame], planes: [RGBCaptureFile.Plane],
                           fit: RGBRoomFit.Result, R: simd_double2x2, memory m: inout RGBCoachMemory) -> [RGBCoachState.Piece] {
        let voxels = RGBProcess.pointSets(P, frames).map { RGBFurniture.find(sets: $0, fit: fit, dense: false) } ?? []
        let boxes = RGBFurniture.combine(planes: RGBFurniture.fromPlanes(planes, fit: fit), voxels: voxels, fit: fit)
        let now = boxes.map { b in
            RGBCoachState.Piece(corners: [SIMD2(b.x0, b.y0), SIMD2(b.x1, b.y0), SIMD2(b.x1, b.y1), SIMD2(b.x0, b.y1)]
                                    .map { R.transpose * $0 }, bottom: b.bottom, top: b.top, kind: b.kind)
        }
        func centre(_ p: RGBCoachState.Piece) -> SIMD2<Double> { p.corners.reduce(SIMD2(0, 0), +) / 4 }
        let kept = now.filter { n in m.pieces.contains { simd_distance(centre($0), centre(n)) < 0.4 } }
        m.pieces = now
        return kept
    }

    /// ARKit's upright surfaces 50 cm or wider (walls, doors, windows, unnamed), as fit world floor lines with width.
    static func wallSurfaces(_ planes: [RGBCaptureFile.Plane]) -> [(SIMD2<Double>, SIMD2<Double>, Double)] {
        planes.filter { !$0.horizontal && $0.width >= 0.5 && $0.kind != "seat" && $0.kind != "table" }.map { p in
            let m = p.transformColumnMajor
            let T = simd_float4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                            SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
            let ends = [-p.width / 2, p.width / 2].map { dx -> SIMD2<Double> in
                let w = T * SIMD4(p.centerX + dx, 0, p.centerZ, 1)
                let f = RGBConvert.fitPoint(SIMD3(w.x, w.y, w.z))
                return SIMD2(f.x, f.y)
            }
            return (ends[0], ends[1], Double(p.width))
        }
    }

    /// Moves each wall of a square-cornered outline (the room's own frame) onto the ARKit surfaces that run the
    /// same way within 10 degrees, lie within 30 cm and overlap it (their mean, weighted by width). ARKit tracks
    /// these every frame, and on Eli's frog room scan its wider ones sat 2 to 15 cm from LiDAR's walls.
    static func snapToSurfaces(_ poly: [SIMD2<Double>], surfaces: [(SIMD2<Double>, SIMD2<Double>, Double)]) -> [SIMD2<Double>] {
        guard poly.count >= 4, !surfaces.isEmpty else { return poly }
        var P = poly
        let n = P.count
        for k in 0..<n {
            let a = poly[k], b = poly[(k + 1) % n]
            let alongX = abs(a.y - b.y) < 1e-6, alongY = abs(a.x - b.x) < 1e-6
            guard alongX || alongY else { continue }
            var sum = 0.0, wsum = 0.0
            for (c, d, w) in surfaces {
                let dir = simd_normalize(d - c)
                let par = alongX ? abs(dir.x) : abs(dir.y)
                guard par > cos(10 * Double.pi / 180) else { continue }
                let off = alongX ? (c.y + d.y) / 2 : (c.x + d.x) / 2
                let here = alongX ? a.y : a.x
                guard abs(off - here) < 0.3 else { continue }
                let (lo, hi) = alongX ? (min(a.x, b.x), max(a.x, b.x)) : (min(a.y, b.y), max(a.y, b.y))
                let (slo, shi) = alongX ? (min(c.x, d.x), max(c.x, d.x)) : (min(c.y, d.y), max(c.y, d.y))
                guard min(hi, shi) - max(lo, slo) > 0.1 else { continue }
                sum += off * w; wsum += w
            }
            guard wsum > 0 else { continue }
            let v = sum / wsum
            if alongX { P[k].y = v; P[(k + 1) % n].y = v } else { P[k].x = v; P[(k + 1) % n].x = v }
        }
        return P
    }

    /// Long walls first, then the nearer one.
    private static func score(_ w: RGBCoachState.WallLine, _ c: SIMD3<Double>) -> Double {
        w.length - 0.3 * simd_distance(mid(w), SIMD2(c.x, c.y))
    }

    /// A wall is settled when it has stayed put for three looks and the iPhone has points on at least half of it
    /// (a wall can stay put only because the camera never saw past it).
    private static func lines(_ poly: [SIMD2<Double>], _ agree: [Int], _ evidence: [Double]? = nil) -> [RGBCoachState.WallLine] {
        edges(poly).enumerated().map { k, e in
            let still = k < agree.count && agree[k] >= settleLooks
            let seen = evidence.map { k < $0.count && $0[k] >= 0.5 } ?? true
            return .init(a: e.0, b: e.1, state: still && seen ? .settled : .shaky, length: simd_distance(e.0, e.1))
        }
    }

    /// Share of a wall's length (in 10 cm steps, at 1.2 m up) that two pictures taken at least 50 cm apart saw:
    /// in the picture, 0.3 to 6 m in front of the camera, no more than 70 degrees off square, and with no other
    /// wall of the outline in between (`others`). Two nearly identical pictures count once.
    static func viewedShare(_ e: (SIMD2<Double>, SIMD2<Double>), frames: [RGBRoomFit.Frame], floor: Double,
                            others: [(SIMD2<Double>, SIMD2<Double>)] = []) -> Double {
        let (a, b) = e
        let L = simd_distance(a, b)
        guard L > 0.05, !frames.isEmpty else { return 0 }
        let steps = max(1, Int(L / 0.1))
        let d = (b - a) / L, n = SIMD2(-d.y, d.x)
        let views = frames.map { f -> (simd_double4x4, RGBRoomFit.Frame) in (f.pose.inverse, f) }
        func crosses(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ s: (SIMD2<Double>, SIMD2<Double>)) -> Bool {
            func side(_ o: SIMD2<Double>, _ u: SIMD2<Double>, _ v: SIMD2<Double>) -> Double {
                (u.x - o.x) * (v.y - o.y) - (u.y - o.y) * (v.x - o.x)
            }
            return side(p, q, s.0) * side(p, q, s.1) < 0 && side(s.0, s.1, p) * side(s.0, s.1, q) < 0
        }
        var seen = 0
        for k in 0..<steps {
            let q = a + d * (Double(k) + 0.5) * 0.1
            let p = SIMD4(q.x, q.y, floor + 1.2, 1)
            var from: SIMD2<Double>?
            var twice = false
            for (inv, f) in views {
                let c = inv * p
                guard c.z > 0.3, c.z < 6 else { continue }
                let u = f.fx * c.x / c.z + f.cx, v = f.fy * c.y / c.z + f.cy
                guard u >= 0, u < f.w, v >= 0, v < f.h else { continue }
                let cam = SIMD2(f.position.x, f.position.y)
                let ray = q - cam
                let r = simd_length(ray)
                guard r > 0.1, abs(simd_dot(ray / r, n)) > 0.34 else { continue }  // within 70 degrees of square
                // Stop 5 cm short so the wall's own neighbours at a corner don't count as in the way.
                let near = q - ray / r * 0.05
                guard !others.contains(where: { crosses(cam, near, $0) }) else { continue }
                if let first = from {
                    if simd_distance(first, cam) >= 0.5 { twice = true; break }
                } else {
                    from = cam
                }
            }
            if twice { seen += 1 }
        }
        return Double(seen) / Double(steps)
    }

    /// Share of a wall's length (in 10 cm steps) with at least two of the iPhone's points within 12 cm of it,
    /// between 30 cm above the floor and 2.2 m.
    static func wallEvidence(_ e: (SIMD2<Double>, SIMD2<Double>), points P: [SIMD3<Double>], floor: Double) -> Double {
        let (a, b) = e
        let L = simd_distance(a, b)
        guard L > 0.05 else { return 0 }
        let steps = max(1, Int(L / 0.1))
        var hits = [Int](repeating: 0, count: steps)
        let d = (b - a) / L, n = SIMD2(-d.y, d.x)
        for p in P where p.z > floor + 0.3 && p.z < floor + 2.2 {
            let v = SIMD2(p.x, p.y) - a
            let along = simd_dot(v, d)
            guard along >= 0, along < L, abs(simd_dot(v, n)) < 0.12 else { continue }
            hits[min(steps - 1, Int(along / 0.1))] += 1
        }
        return Double(hits.filter { $0 >= 2 }.count) / Double(steps)
    }

    private static func edges(_ p: [SIMD2<Double>]) -> [(SIMD2<Double>, SIMD2<Double>)] {
        p.indices.map { (p[$0], p[($0 + 1) % p.count]) }
    }

    /// A wall in `list` runs the same way within 15 cm and covers half of it.
    private static func backed(_ e: (SIMD2<Double>, SIMD2<Double>), by list: [(SIMD2<Double>, SIMD2<Double>)]) -> Bool {
        let (p, q) = e
        let L = simd_distance(p, q)
        guard L > 1e-6 else { return false }
        let d = (q - p) / L, n = SIMD2(-d.y, d.x)
        return list.contains { (c, f) in
            let Lf = simd_distance(c, f)
            guard Lf > 1e-6, abs(simd_dot(d, (f - c) / Lf)) > cos(15 * .pi / 180) else { return false }
            let off = 0.5 * (abs(simd_dot(c - p, n)) + abs(simd_dot(f - p, n)))
            guard off < lookAgain else { return false }
            let s = [simd_dot(c - p, d), simd_dot(f - p, d)].sorted()
            return min(s[1], L) - max(s[0], 0) >= 0.5 * min(L, Lf)
        }
    }

    /// The farthest any corner of `a` lies from the outline `b`.
    private static func outlineGap(_ a: [SIMD2<Double>], _ b: [SIMD2<Double>]) -> Double {
        let eb = edges(b)
        return a.map { p in eb.map { segDist(p, $0.0, $0.1) }.min() ?? .infinity }.max() ?? .infinity
    }

    private static func segDist(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a, L2 = simd_length_squared(ab)
        let t = L2 > 0 ? max(0, min(1, simd_dot(p - a, ab) / L2)) : 0
        return simd_distance(p, a + t * ab)
    }

    /// Share of a wall's length (in 10 cm steps) that ARKit's upright surfaces cover, running the same way within
    /// 10 degrees and 20 cm of it.
    static func surfaceCover(_ e: (SIMD2<Double>, SIMD2<Double>), _ surfaces: [(SIMD2<Double>, SIMD2<Double>, Double)]) -> Double {
        let (a, b) = e
        let L = simd_distance(a, b)
        guard L > 0.05, !surfaces.isEmpty else { return 0 }
        let d = (b - a) / L, n = SIMD2(-d.y, d.x)
        let steps = max(1, Int(L / 0.1))
        var hit = [Bool](repeating: false, count: steps)
        for (c, f, _) in surfaces {
            let sd = simd_normalize(f - c)
            guard abs(simd_dot(sd, d)) > cos(10 * Double.pi / 180),
                  abs(simd_dot((c + f) / 2 - a, n)) < 0.2 else { continue }
            let s0 = simd_dot(c - a, d), s1 = simd_dot(f - a, d)
            for k in 0..<steps {
                let t = (Double(k) + 0.5) * 0.1
                if t >= min(s0, s1) && t <= max(s0, s1) { hit[k] = true }
            }
        }
        return Double(hit.filter { $0 }.count) / Double(steps)
    }

    /// Share of a wall's length (in 10 cm steps) with at least three points 25 cm to 1.5 m outside it, and more
    /// than twice as many there as on it.
    static func beyondShare(_ e: (SIMD2<Double>, SIMD2<Double>), outwardLeft: Bool, points P: [SIMD3<Double>],
                            floor: Double) -> Double {
        let (a, b) = e
        let L = simd_distance(a, b)
        guard L > 0.05 else { return 0 }
        let steps = max(1, Int(L / 0.1))
        var hits = [Int](repeating: 0, count: steps), on = [Int](repeating: 0, count: steps)
        let d = (b - a) / L
        let out = outwardLeft ? SIMD2(-d.y, d.x) : SIMD2(d.y, -d.x)
        for p in P where p.z > floor + 0.3 && p.z < floor + 2.2 {
            let v = SIMD2(p.x, p.y) - a
            let along = simd_dot(v, d), off = simd_dot(v, out)
            guard along >= 0, along < L else { continue }
            let k = min(steps - 1, Int(along / 0.1))
            if abs(off) < 0.12 { on[k] += 1 }
            if off > 0.25, off < 1.5 { hits[k] += 1 }
        }
        // A step counts as open only when more points lie past it than on it: over a two minute scan stray
        // points pile up behind nearly every wall (on Eli's scans 3 or more past most of them), which kept real
        // walls from settling and the percent near 40.
        return Double(zip(hits, on).filter { $0 >= 3 && $0 > 2 * $1 }.count) / Double(steps)
    }

    /// The middle of several room directions, which repeat every quarter turn.
    static func quarterMedian(_ t: [Double]) -> Double {
        let ref = t[0]
        let q = Double.pi / 2
        let folded = t.map { x -> Double in
            var v = (x - ref).truncatingRemainder(dividingBy: q)
            if v > q / 2 { v -= q }
            if v < -q / 2 { v += q }
            return ref + v
        }.sorted()
        return folded[folded.count / 2]
    }

    static func signedArea(_ p: [SIMD2<Double>]) -> Double {
        guard p.count >= 3 else { return 0 }
        var s = 0.0
        for k in p.indices { let a = p[k], b = p[(k + 1) % p.count]; s += a.x * b.y - b.x * a.y }
        return s / 2
    }

    static func polygonArea(_ p: [SIMD2<Double>]) -> Double {
        guard p.count >= 3 else { return 0 }
        var s = 0.0
        for k in p.indices { let a = p[k], b = p[(k + 1) % p.count]; s += a.x * b.y - b.x * a.y }
        return abs(s) / 2
    }

    static func hint(target: SIMD2<Double>?, camera: SIMD3<Double>?, forward: SIMD3<Double>?, percent: Int) -> String {
        // Never "complete": on replays of Eli's six frog room scans the check said so once at 18 of 23 m2 and
        // never on the five full walks, so you decide when you're done, as with the LiDAR scan.
        guard let m = target, let c = camera, let f = forward else {
            return "Keep going: walk along the walls and aim at the corners."
        }
        let to = m - SIMD2(c.x, c.y)
        let dist = simd_length(to)
        let fw = SIMD2(f.x, f.y)
        // No wall is coloured on screen any more (an orange one confused Eli), so the hint says where it is.
        guard simd_length(fw) > 0.2, dist > 0.01 else { return "Keep going: walk along the walls and aim at the corners." }
        let ang = atan2(fw.x * to.y - fw.y * to.x, simd_dot(fw, to)) * 180 / .pi  // left is positive
        if ang > 120 || ang < -120 { return "Turn around: the wall behind you needs another look." }
        if ang > 45 { return "Turn left: the wall there needs another look." }
        if ang < -45 { return "Turn right: the wall there needs another look." }
        if dist > 3 { return "Walk toward the wall ahead so the iPhone sees it closer." }
        return "Sweep slowly along the wall ahead, aiming at its corners and where it meets the floor."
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
        var furniture: [RGBFurniture.Box]?
        var openings: [RGBFurniture.Opening]?
    }
    var methods: [Method]
    var pointCount: Int

    /// The method named `name`, or the default one: the room as you fixed it, else Combined, else the first that
    /// found the room, else the first.
    func index(of name: String?) -> Int {
        if let name, let k = methods.firstIndex(where: { $0.name == name }) { return k }
        return methods.firstIndex(where: { $0.name == "Fixed" && $0.fit.ok })
            ?? methods.firstIndex(where: { $0.name == "Combined" && $0.fit.ok })
            ?? methods.firstIndex(where: { $0.fit.ok }) ?? 0
    }
    var pictureCount: Int
    var scanSeconds: Double?
}

enum RGBProcess {
    /// Points only, then each available depth model: its maps scaled to the points carve the free space (the
    /// walls still come from the points) and give the ceiling.
    /// `partial` gets the result so far after each step, so the room shows in seconds (the walls from the points)
    /// while the doors and the depth models follow: Eli's LiDAR scan shows its room after 5 seconds, the camera
    /// test kept him on a spinner for minutes.
    /// How many pictures the door and window finder looks at, spread over the walk.
    nonisolated(unsafe) static var openingPictures = 60
    /// How many points the "glass" switch left out on the last run (for the test harness).
    nonisolated(unsafe) static var windowPointsLeftOut = 0

    static func run(_ capture: RGBCaptureFile, kinds: [RGBDepthKind],
                    progress: @Sendable (String) -> Void,
                    partial: @Sendable (RGBScanResult) -> Void = { _ in }) -> RGBScanResult {
        let frames = RGBConvert.fitFrames(capture)
        var P = RGBConvert.fitPoints(capture)
        // "glass" (test only): the points on a window in the picture that first saw them are left out, so the view
        // through a window or a glass wall doesn't open up the room past it.
        if RGBRoomFit.experiment.contains("glass"), let tags = capture.pointFrameIndex, let labeller = RGBWallLabels() {
            progress("Leaving out what the iPhone saw through windows")
            let on = labeller.onWindows(P, firstSeen: tags, frames: frames, pictures: capture.frames.map(\.jpeg))
            windowPointsLeftOut = on.filter { $0 }.count
            P = P.indices.filter { !on[$0] }.map { P[$0] }
        }
        var methods: [RGBScanResult.Method] = []
        progress("Finding walls from the points")
        let t0 = Date()
        let arkitFloor = RGBConvert.trustedFloor(capture.planes ?? [], points: P, frames: frames)
        let pointsOnly = RGBRoomFit.fitPoints(P, frames: frames, floor: arkitFloor)
        let pointsSeconds = Date().timeIntervalSince(t0)
        let pictures = capture.frames.map(\.jpeg)
        func now() -> RGBScanResult {
            RGBScanResult(methods: methods, pointCount: P.count, pictureCount: frames.count, scanSeconds: capture.scanSeconds)
        }
        methods.append(.init(name: "Points only", fit: pointsOnly, heightFromDepth: nil,
                             seconds: pointsSeconds, picturesScaled: 0,
                             furniture: furniture(capture, voxels: pointSets(P, frames).map {
                                 RGBFurniture.find(sets: $0, fit: pointsOnly, dense: false, rawPoints: P) } ?? [], fit: pointsOnly),
                             openings: RGBFurniture.openings(capture.planes ?? [], fit: pointsOnly)))
        partial(now())
        // Doors and windows from the pictures, once, on up to 60 spread over the walk; each method places them on
        // its own walls. The room already shows while this runs. Only 16 pictures found 0 of 6 on Eli's scan where
        // all of them found 3, since a door needs two pictures that both see it.
        var seen: [RGBOpenings.Sighting] = []
        if RGBOpenings.available, !pictures.isEmpty {
            let most = openingPictures
            let pick = pictures.count <= most ? Array(pictures.indices)
                : (0..<most).map { Int((Double($0) + 0.5) * Double(pictures.count) / Double(most)) }
            let n = pick.count
            seen = (try? RGBOpenings.sightings(pictures: pick.map { pictures[$0] }, frames: pick.map { frames[$0] },
                                               progress: { progress("Doors and windows: picture \($0) of \(n)") })) ?? []
        }
        func openings(_ fit: RGBRoomFit.Result) -> [RGBFurniture.Opening] {
            RGBOpenings.merged(arkit: RGBFurniture.openings(capture.planes ?? [], fit: fit),
                               pictures: RGBOpenings.place(seen, fit: fit))
        }
        methods[0].openings = openings(pointsOnly)
        partial(now())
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
            // The room's direction from the points, shared, so furniture found in one outline fits the others.
            let fit = RGBRoomFit.fitPoints(P, frames: frames, depthSets: sets, theta: pointsOnly.theta, floor: arkitFloor)
            let (fz, cz) = RGBRoomFit.floorAndCeiling(sets)
            var height: Double?
            if let fz, let cz { height = cz - fz }
            var withHeight = fit
            // The depth points' own floor, so furniture heights don't carry the gap between the two floors.
            if let cz { withHeight.ceiling = cz }
            if let fz { withHeight.floor = fz }
            let found = furniture(capture, voxels: RGBFurniture.find(sets: sets, fit: withHeight, dense: true),
                                  fit: withHeight)
            methods.append(.init(name: kind.rawValue, fit: fit, heightFromDepth: height,
                                 seconds: Date().timeIntervalSince(t1), picturesScaled: sets.count,
                                 furniture: found, openings: openings(fit)))
            partial(now())
        }
        // Combined, shown first: the walls from the points (all 7 walls on Eli's 2026-12-12 scan, against 5 or 6
        // for the depth models), the furniture from Depth Anything 3 (5 of 10 against 1 or 2 from the points), and
        // the height halfway between the points' and Depth Anything 2's. That height was chosen on the 25 practice
        // homes of nolidar-test's split (median 10 cm off, against 11 for Depth Anything 2 alone, 16 for the points
        // and 35 for Depth Anything 3), never on Eli's rooms or the held-out homes.
        // Each borrowed part is checked on its own: a depth model needs at least 10 pictures it could scale to the
        // points (the fit's own minimum) before its height or furniture count, and a height outside 1.8 to 5 m
        // isn't used. With no Depth Anything 3, there's no Combined and Points only is the default.
        if pointsOnly.ok, let da3 = methods.first(where: { $0.name == RGBDepthKind.depthAnything3.rawValue }),
           da3.picturesScaled >= 10 {
            func usable(_ h: Double?) -> Double? { h.flatMap { (1.8...5.0).contains($0) ? $0 : nil } }
            let da2 = methods.first(where: { $0.name == RGBDepthKind.depthAnything2.rawValue && $0.picturesScaled >= 10 })
            let fromPoints = usable(pointsOnly.height), fromDA2 = usable(da2?.heightFromDepth)
            let h = fromPoints.flatMap { p in fromDA2.map { (p + $0) / 2 } } ?? fromPoints ?? fromDA2
            methods.insert(.init(name: "Combined", fit: pointsOnly, heightFromDepth: h ?? pointsOnly.height,
                                 seconds: methods[0].seconds + da3.seconds, picturesScaled: da3.picturesScaled,
                                 furniture: da3.furniture ?? methods[0].furniture, openings: methods[0].openings), at: 0)
        }
        return RGBScanResult(methods: methods, pointCount: P.count, pictureCount: frames.count,
                             scanSeconds: capture.scanSeconds)
    }

    /// ARKit's raised surfaces with the solid pieces, RoomPlan's way (see RGBFurniture.combine). A scan made
    /// before planes were kept has only the solid pieces, big ones first.
    static func furniture(_ c: RGBCaptureFile, voxels: [RGBFurniture.Box], fit: RGBRoomFit.Result) -> [RGBFurniture.Box] {
        let planes = RGBFurniture.fromPlanes(c.planes ?? [], fit: fit)
        let boxes = RGBFurniture.combine(planes: planes, voxels: voxels, fit: fit)
        return RGBFurniture.name(boxes, by: c.namedObjects ?? [], fit: fit)
    }

    /// The iPhone's points, each with a picture that saw it, as the room fit groups them.
    static func pointSets(_ P: [SIMD3<Double>], _ frames: [RGBRoomFit.Frame]) -> [RGBRoomFit.PointSet]? {
        guard !P.isEmpty else { return nil }
        let (N, good) = RGBRoomFit.normals(P)
        return RGBRoomFit.buildSets(P, frames: frames, N: N, good: good)
    }
}

// MARK: - walls straight from ARKit's surfaces, for the lines over the camera

/// The walls ARKit has found (its upright surfaces, which it updates every frame), squared to the room, joined when
/// they lie on one wall, stretched to the outline's wall when one lies along them, and stretched to meet the wall
/// round the corner, so the lines over the camera reach the corners and a corner line drops as soon as both walls
/// are seen (Eli, 2026-12-12: "the lines don't nicely hit the corners and come down as soon as you see them").
enum RGBLiveWalls {
    struct Wall: Sendable, Equatable {
        var a: SIMD2<Double>, b: SIMD2<Double>  // fit world, metres
    }
    struct Result: Sendable {
        var walls: [Wall] = []
        var corners: [SIMD2<Double>] = []  // where two walls meet (fit world)
        var theta: Double?
    }

    /// The room's direction from the surfaces, weighted by width (folded into 0 to 90 degrees).
    static func direction(_ s: [(SIMD2<Double>, SIMD2<Double>, Double)]) -> Double? {
        var re = 0.0, im = 0.0
        for (a, b, w) in s {
            let ang = atan2(b.y - a.y, b.x - a.x)
            re += w * cos(4 * ang); im += w * sin(4 * ang)
        }
        guard re != 0 || im != 0 else { return nil }
        let t = atan2(im, re) / 4
        return t < 0 ? t + .pi / 2 : t
    }

    /// `theta`: the room's direction when the coach has locked it (radians, the angle of the room's x axis).
    /// `outline`: the coach's outline on screen (fit world corners), used to stretch walls along their line.
    /// `seams`: the walls' floor edges from the pictures' lines (RGBSeamMap), with their weights.
    static func find(planes: [RGBCaptureFile.Plane], theta locked: Double?, outline: [SIMD2<Double>],
                     seams: [(SIMD2<Double>, SIMD2<Double>, Double)] = [], reach: Double = 1.2) -> Result {
        let surf = RGBCoach.wallSurfaces(planes.filter { $0.width >= 0.4 || $0.kind == "door" || $0.kind == "window" })
            + seams
        guard !surf.isEmpty, let theta = locked ?? direction(surf) else { return Result(theta: locked) }
        let c = cos(theta), s = sin(theta)
        let toRoom = simd_double2x2(rows: [SIMD2(c, s), SIMD2(-s, c)])  // world to room frame
        let toWorld = toRoom.transpose
        // Each surface as a wall along x (axis 0) or y (axis 1) of the room frame: offset and span.
        struct Line { var axis: Int; var off: Double; var lo: Double; var hi: Double; var w: Double }
        var lines: [Line] = []
        for (a, b, w) in surf {
            let p = toRoom * a, q = toRoom * b
            let d = q - p
            let along = abs(d.x) >= abs(d.y) ? 0 : 1
            let len = simd_length(d)
            guard len > 0.05, abs(along == 0 ? d.y : d.x) / len < sin(15 * Double.pi / 180) else { continue }
            if along == 0 {
                lines.append(Line(axis: 0, off: (p.y + q.y) / 2, lo: min(p.x, q.x), hi: max(p.x, q.x), w: w))
            } else {
                lines.append(Line(axis: 1, off: (p.x + q.x) / 2, lo: min(p.y, q.y), hi: max(p.y, q.y), w: w))
            }
        }
        // Join surfaces on one wall: same way, within 15 cm, spans overlapping or less than 60 cm apart.
        lines.sort { $0.w > $1.w }
        var merged: [Line] = []
        for l in lines {
            if let k = merged.firstIndex(where: { $0.axis == l.axis && abs($0.off - l.off) < 0.15
                && min($0.hi, l.hi) - max($0.lo, l.lo) > -0.6 }) {
                let m = merged[k]
                merged[k] = Line(axis: m.axis, off: (m.off * m.w + l.off * l.w) / (m.w + l.w),
                                 lo: min(m.lo, l.lo), hi: max(m.hi, l.hi), w: m.w + l.w)
            } else {
                merged.append(l)
            }
        }
        // Stretch along the outline's wall on the same line (within 25 cm).
        let ol = outline.map { toRoom * $0 }
        for k in merged.indices where ol.count >= 3 {
            for i in ol.indices {
                let p = ol[i], q = ol[(i + 1) % ol.count]
                let axis = abs(q.x - p.x) >= abs(q.y - p.y) ? 0 : 1
                guard axis == merged[k].axis else { continue }
                let off = axis == 0 ? (p.y + q.y) / 2 : (p.x + q.x) / 2
                let lo = axis == 0 ? min(p.x, q.x) : min(p.y, q.y), hi = axis == 0 ? max(p.x, q.x) : max(p.y, q.y)
                guard abs(off - merged[k].off) < 0.25, min(hi, merged[k].hi) - max(lo, merged[k].lo) > 0 else { continue }
                merged[k].lo = min(merged[k].lo, lo); merged[k].hi = max(merged[k].hi, hi)
            }
        }
        // Stretching can lay two pieces of one wall on top of each other: join them again.
        var joined: [Line] = []
        for l in merged {
            if let k = joined.firstIndex(where: { $0.axis == l.axis && abs($0.off - l.off) < 0.15
                && min($0.hi, l.hi) - max($0.lo, l.lo) > -0.3 }) {
                let m = joined[k]
                joined[k] = Line(axis: m.axis, off: (m.off * m.w + l.off * l.w) / (m.w + l.w),
                                 lo: min(m.lo, l.lo), hi: max(m.hi, l.hi), w: m.w + l.w)
            } else {
                joined.append(l)
            }
        }
        merged = joined
        // Corners: a wall along x and one along y whose ends come within `reach` of the meeting point both
        // stretch (or trim) to it.
        var corners: [SIMD2<Double>] = []
        var lo = merged.map(\.lo), hi = merged.map(\.hi)
        for i in merged.indices where merged[i].axis == 0 {
            for j in merged.indices where merged[j].axis == 1 {
                let x = merged[j].off, y = merged[i].off  // the meeting point in the room frame
                let di = min(abs(x - merged[i].lo), abs(x - merged[i].hi))
                let dj = min(abs(y - merged[j].lo), abs(y - merged[j].hi))
                let insideI = x > merged[i].lo + 0.3 && x < merged[i].hi - 0.3
                let insideJ = y > merged[j].lo + 0.3 && y < merged[j].hi - 0.3
                guard di < reach, dj < reach, !(insideI && insideJ) else { continue }
                if !insideI {
                    if abs(x - merged[i].lo) < abs(x - merged[i].hi) { lo[i] = x } else { hi[i] = x }
                }
                if !insideJ {
                    if abs(y - merged[j].lo) < abs(y - merged[j].hi) { lo[j] = y } else { hi[j] = y }
                }
                corners.append(toWorld * SIMD2(x, y))
            }
        }
        var walls: [Wall] = []
        for k in merged.indices where hi[k] - lo[k] >= 0.3 {
            let l = merged[k]
            let a = l.axis == 0 ? SIMD2(lo[k], l.off) : SIMD2(l.off, lo[k])
            let b = l.axis == 0 ? SIMD2(hi[k], l.off) : SIMD2(l.off, hi[k])
            walls.append(Wall(a: toWorld * a, b: toWorld * b))
        }
        return Result(walls: walls, corners: corners, theta: theta)
    }
}
#endif
