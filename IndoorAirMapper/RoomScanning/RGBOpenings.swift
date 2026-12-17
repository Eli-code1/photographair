#if DEBUG
import CoreML
import Foundation
import simd

/// Doors and windows from the scan's pictures, for the camera-only test (Swift port of
/// nolidar-test/scripts/openings_owl.py). OWLv2 base (Google, Apache 2.0) with the words "a door", "an open
/// doorway" and "a window" baked in (DoorWindowOWL, git-ignored with the depth models) boxes them in each upright
/// picture; each box is cast from the camera onto the wall its middle hits, which gives its place along the wall,
/// its width, and its bottom and top. Boxes on one wall that overlap join, and an opening needs two pictures.
/// On the owner's scan of room A of 2026-12-12 it found 3 of the 4 doors the iPhone looked at, within 6 to 12 cm.
enum RGBOpenings {
    /// One box in one picture: the camera and the rays through its left, right, top and bottom middles (fit world).
    struct Sighting: Sendable {
        var frame: Int
        var kind: String
        var score: Float
        var origin: SIMD3<Double>
        var mid: SIMD3<Double>, left: SIMD3<Double>, right: SIMD3<Double>, top: SIMD3<Double>, bottom: SIMD3<Double>
        /// Box sides at the picture's edge (left, right, top, bottom of the upright picture): the opening may go on past them.
        var cut: [Bool] = [false, false, false, false]
    }

    static let modelName = "DoorWindowOWL"
    static let kinds = ["door", "door", "window"]
    static let minScore: Float = 0.25

    static var available: Bool { RGBDepth.url(modelName) != nil }

    /// Runs the model over every picture and returns the boxes as rays.
    static func sightings(pictures: [Data], frames: [RGBRoomFit.Frame],
                          progress: @Sendable (Int) -> Void) throws -> [Sighting] {
        guard let u = RGBDepth.url(modelName) else { throw CocoaError(.fileNoSuchFile) }
        // Every unit while the app is on screen; the processor and Neural Engine once it leaves (a backgrounded app
        // can't use the graphics chip), with a picture that failed as it left tried once more that way.
        var units = RGBAppState.units(onScreen: .all)
        func load() throws -> MLModel {
            let cfg = MLModelConfiguration()
            cfg.computeUnits = units
            return try MLModel(contentsOf: u, configuration: cfg)
        }
        var model = try load()
        var out: [Sighting] = []
        for (i, jpeg) in pictures.enumerated() {
            if units != .cpuAndNeuralEngine, RGBAppState.inBackground { units = .cpuAndNeuralEngine; model = try load() }
            do {
                try autoreleasepool { out += try look(model, jpeg: jpeg, frame: frames[i], index: i) }
            } catch where units != .cpuAndNeuralEngine && RGBAppState.inBackground {
                units = .cpuAndNeuralEngine
                model = try load()
                try autoreleasepool { out += try look(model, jpeg: jpeg, frame: frames[i], index: i) }
            }
            progress(i + 1)
        }
        return out
    }

    /// The model, loaded once by the live scan to look at a picture every couple of seconds.
    struct Loaded: @unchecked Sendable { let model: MLModel }

    static func load() -> Loaded? {
        guard let u = RGBDepth.url(modelName) else { return nil }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        return (try? MLModel(contentsOf: u, configuration: cfg)).map(Loaded.init)
    }

    /// The boxes in one picture, as rays.
    static func look(_ model: MLModel, jpeg: Data, frame f: RGBRoomFit.Frame, index: Int) throws -> [Sighting] {
        // The picture at 960 x 720 (the frame's 4:3), turned upright, padded grey at the right or bottom to a
        // 960 square as OWLv2's own processor does.
        guard let img = RGBImage.decode(jpeg: jpeg, width: 960, height: 720) else { return [] }
        let k = RGBDepth.uprightTurns(f)
        let up = img.rot90(k)
        let S = 960
        let mean: [Float] = [0.48145466, 0.4578275, 0.40821073], std: [Float] = [0.26862954, 0.26130258, 0.27577711]
        let arr = try MLMultiArray(shape: [1, 3, NSNumber(value: S), NSNumber(value: S)], dataType: .float32)
        let ptr = arr.dataPointer.bindMemory(to: Float.self, capacity: 3 * S * S)
        for c in 0..<3 {
            let grey = (0.5 - mean[c]) / std[c]
            for y in 0..<S {
                for x in 0..<S {
                    ptr[c * S * S + y * S + x] = (x < up.w && y < up.h)
                        ? (Float(up.px[(y * up.w + x) * 3 + c]) / 255 - mean[c]) / std[c] : grey
                }
            }
        }
        let res = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["pixels": arr]))
        guard let sc = res.featureValue(for: "scores")?.multiArrayValue,
              let bx = res.featureValue(for: "boxes")?.multiArrayValue else { return [] }
        let q = kinds.count
        let n = sc.shape[1].intValue
        let scores = rows(sc, n: n, k: q), boxes = rows(bx, n: n, k: 4)

        // A pixel of the upright picture back in the 960 x 720 picture, then in the frame's 256 x 192 pixels.
        let turns = ((k % 4) + 4) % 4
        func ray(_ px: Double, _ py: Double) -> SIMD3<Double> {
            var x = px, y = py
            var w = Double(up.w), h = Double(up.h)
            for _ in 0..<turns {
                (x, y) = (h - 1 - y, x)
                (w, h) = (h, w)
            }
            let u = x * f.w / Double(img.w), v = y * f.h / Double(img.h)
            let d = SIMD3((u - f.cx) / f.fx, (v - f.cy) / f.fy, 1)
            let R = simd_double3x3(columns: (SIMD3(f.pose.columns.0.x, f.pose.columns.0.y, f.pose.columns.0.z),
                                             SIMD3(f.pose.columns.1.x, f.pose.columns.1.y, f.pose.columns.1.z),
                                             SIMD3(f.pose.columns.2.x, f.pose.columns.2.y, f.pose.columns.2.z)))
            return simd_normalize(R * d)
        }
        var out: [Sighting] = []
        for i in 0..<n {
            var best = 0, s: Float = 0
            for j in 0..<q where scores[i * q + j] > s { s = scores[i * q + j]; best = j }
            guard s >= minScore else { continue }
            let cx = Double(boxes[i * 4]) * Double(S), cy = Double(boxes[i * 4 + 1]) * Double(S)
            let bw = Double(boxes[i * 4 + 2]) * Double(S), bh = Double(boxes[i * 4 + 3]) * Double(S)
            let x0 = max(0, cx - bw / 2), x1 = min(Double(up.w - 1), cx + bw / 2)
            let y0 = max(0, cy - bh / 2), y1 = min(Double(up.h - 1), cy + bh / 2)
            guard x1 - x0 >= 8, y1 - y0 >= 8 else { continue }
            let mx = (x0 + x1) / 2, my = (y0 + y1) / 2
            out.append(Sighting(frame: index, kind: kinds[best], score: s, origin: f.position,
                                mid: ray(mx, my), left: ray(x0, my), right: ray(x1, my), top: ray(mx, y0),
                                bottom: ray(mx, y1),
                                cut: [x0 <= 2, x1 >= Double(up.w - 3), y0 <= 2, y1 >= Double(up.h - 3)]))
        }
        return out
    }

    /// The sightings placed on one fit's walls and joined: each opening seen in two pictures or more.
    static func place(_ sightings: [Sighting], fit: RGBRoomFit.Result) -> [RGBFurniture.Opening] {
        guard fit.ok, let rot = fit.rot, let floor = fit.floor else { return [] }
        let R = simd_double2x2(rows: [SIMD2(rot[0][0], rot[0][1]), SIMD2(rot[1][0], rot[1][1])])
        let walls = (fit.walls ?? []).filter { $0.length >= 0.3 }.map { (SIMD2($0.a[0], $0.a[1]), SIMD2($0.b[0], $0.b[1])) }
        guard !walls.isEmpty else { return [] }
        struct Placed {
            var wall: Int; var kind: String; var s0, s1, bottom, top: Double; var frame: Int; var score: Float
            var origin: SIMD3<Double>; var look: SIMD3<Double>
            var cut: [Bool]  // s0, s1, bottom, top measured at the picture's edge
        }
        var placed: [Placed] = []
        for sg in sightings {
            let o2 = R * SIMD2(sg.origin.x, sg.origin.y)
            let d2 = R * SIMD2(sg.mid.x, sg.mid.y)
            var best: (Double, Int)?
            for (wi, (a, b)) in walls.enumerated() {
                let e = b - a
                let den = d2.x * (-e.y) - d2.y * (-e.x)
                guard abs(den) > 1e-9 else { continue }
                let rel = a - o2
                let t = (rel.x * (-e.y) - rel.y * (-e.x)) / den
                let s = (d2.x * rel.y - d2.y * rel.x) / den
                if t > 0.3, s >= -0.05, s <= 1.05, best.map({ t < $0.0 }) ?? true { best = (t, wi) }
            }
            guard let (_, wi) = best else { continue }
            let (a, b) = walls[wi]
            let e = simd_normalize(b - a)
            let nrm = SIMD2(-e.y, e.x)
            let off = simd_dot(a, nrm)
            func hit(_ d: SIMD3<Double>) -> (Double, Double)? {
                let d3 = R * SIMD2(d.x, d.y)
                let den = simd_dot(d3, nrm)
                guard abs(den) > 1e-6 else { return nil }
                let t = (off - simd_dot(o2, nrm)) / den
                guard t > 0 else { return nil }
                return (simd_dot(o2 + t * d3 - a, e), sg.origin.z + t * d.z - floor)
            }
            guard let l = hit(sg.left), let r = hit(sg.right), let tp = hit(sg.top), let bt = hit(sg.bottom) else { continue }
            let s0 = min(l.0, r.0), s1 = max(l.0, r.0)
            let top = max(tp.1, bt.1), bottom = min(tp.1, bt.1)
            let leftFirst = l.0 <= r.0, topHigher = tp.1 >= bt.1
            let cut = [leftFirst ? sg.cut[0] : sg.cut[1], leftFirst ? sg.cut[1] : sg.cut[0],
                       topHigher ? sg.cut[3] : sg.cut[2], topHigher ? sg.cut[2] : sg.cut[3]]
            let width = s1 - s0, height = top - bottom
            guard (0.4...3.0).contains(width), (0.3...3.0).contains(height) else { continue }
            if sg.kind == "door" && (height < 1.5 || bottom > 0.4) { continue }  // a door reaches the floor
            if sg.kind == "window" && bottom < 0.2 { continue }
            placed.append(Placed(wall: wi, kind: sg.kind, s0: s0, s1: s1, bottom: bottom, top: top,
                                 frame: sg.frame, score: sg.score, origin: sg.origin, look: sg.mid, cut: cut))
        }
        var groups: [[Placed]] = []
        for p in placed.sorted(by: { $0.score > $1.score }) {
            if let g = groups.firstIndex(where: { g in
                g[0].wall == p.wall && g[0].kind == p.kind &&
                    min(g[0].s1, p.s1) - max(g[0].s0, p.s0) > 0.4 * min(g[0].s1 - g[0].s0, p.s1 - p.s0)
            }) {
                // One vote a viewpoint: a second box from the same picture, or from a picture taken from the same
                // place looking the same way (within 10 cm and 10 degrees), adds nothing (the best scored one stays).
                let repeat_ = groups[g].contains { q in
                    q.frame == p.frame || (simd_distance(q.origin, p.origin) < 0.1 && simd_dot(q.look, p.look) > cos(10 * Double.pi / 180))
                }
                if !repeat_ { groups[g].append(p) }
            } else {
                groups.append([p])
            }
        }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        return groups.compactMap { g in
            guard g.count >= 2 else { return nil }  // two separate viewpoints
            let (a, b) = walls[g[0].wall]
            let e = simd_normalize(b - a)
            // each edge from the views that saw it whole, when any did
            func edge(_ k: Int, _ v: KeyPath<Placed, Double>) -> Double {
                let whole = g.filter { !$0.cut[k] }
                return median((whole.isEmpty ? g : whole).map { $0[keyPath: v] })
            }
            let s0 = edge(0, \.s0), s1 = edge(1, \.s1)
            let pa = a + e * s0, pb = a + e * s1
            return RGBFurniture.Opening(kind: g[0].kind, a: [pa.x, pa.y], b: [pb.x, pb.y],
                                        bottom: edge(2, \.bottom) + floor, top: edge(3, \.top) + floor)
        }
    }

    /// Doors and windows located from the sightings alone, without any fitted walls: for two sightings of one kind
    /// in pictures taken 30 cm or more apart, the rays through the box's left sides cross at one jamb and the rays
    /// through its right sides at the other (seen from above). A pair counts when both crossings lie 0.3 to 8 m in
    /// front of both cameras, neither side touches the picture's edge, and the opening is 0.6 to 1.4 m wide (doors)
    /// or 0.4 to 2.5 m (windows). Pairs whose middles lie within 30 cm join; an opening needs pictures taken from
    /// three different places, 30 cm or more apart (so a repeated box, a second picture from the same spot, or one
    /// lucky pair never makes one). Boxes of one kind in one
    /// picture that nearly match (rays within 2 degrees) count once.
    static func located(_ seen: [Sighting]) -> [(kind: String, a: SIMD2<Double>, b: SIMD2<Double>)] {
        func xy(_ v: SIMD3<Double>) -> SIMD2<Double> { SIMD2(v.x, v.y) }
        func cross(_ p: SIMD2<Double>, _ d: SIMD2<Double>, _ q: SIMD2<Double>, _ e: SIMD2<Double>) -> (Double, Double)? {
            let den = d.x * e.y - d.y * e.x
            guard abs(den) > 1e-3 else { return nil }
            let w = q - p
            return ((w.x * e.y - w.y * e.x) / den, (w.x * d.y - w.y * d.x) / den)
        }
        var boxes: [Sighting] = []
        for s in seen where !boxes.contains(where: { $0.frame == s.frame && $0.kind == s.kind
            && simd_dot($0.left, s.left) > cos(2 * Double.pi / 180) && simd_dot($0.right, s.right) > cos(2 * Double.pi / 180) }) {
            boxes.append(s)
        }
        var pairs: [(kind: String, a: SIMD2<Double>, b: SIMD2<Double>, from: [SIMD2<Double>])] = []
        for i in boxes.indices { for j in boxes.indices where j > i {
            let s = boxes[i], t = boxes[j]
            guard s.kind == t.kind, s.frame != t.frame, !s.cut[0], !s.cut[1], !t.cut[0], !t.cut[1],
                  simd_length(xy(s.origin) - xy(t.origin)) >= 0.3 else { continue }
            var ends: [SIMD2<Double>] = []
            for (u, v) in [(s.left, t.left), (s.right, t.right)] {
                let du = xy(u), dv = xy(v)
                guard simd_length(du) > 0.2, simd_length(dv) > 0.2 else { break }
                let nu = simd_normalize(du), nv = simd_normalize(dv)
                guard let (a, b) = cross(xy(s.origin), nu, xy(t.origin), nv), a > 0.3, a < 8, b > 0.3, b < 8 else { break }
                ends.append(xy(s.origin) + a * nu)
            }
            guard ends.count == 2 else { continue }
            let w = simd_length(ends[1] - ends[0])
            let ok = s.kind == "door" ? (w >= 0.6 && w <= 1.4) : (w >= 0.4 && w <= 2.5)
            if ok { pairs.append((s.kind, ends[0], ends[1], [xy(s.origin), xy(t.origin)])) }
        } }
        var groups: [[Int]] = []
        for k in pairs.indices {
            let m = (pairs[k].a + pairs[k].b) / 2
            if let g = groups.firstIndex(where: { g in pairs[g[0]].kind == pairs[k].kind
                && simd_length((pairs[g[0]].a + pairs[g[0]].b) / 2 - m) < 0.3 }) { groups[g].append(k) } else { groups.append([k]) }
        }
        // Any three camera spots of the group, each 30 cm or more from the other two (so the order the boxes come in
        // never matters).
        func threePlaces(_ g: [Int]) -> Bool {
            let o = g.flatMap { pairs[$0].from }
            func apart(_ i: Int, _ j: Int) -> Bool { simd_length(o[i] - o[j]) >= 0.3 }
            for i in o.indices { for j in o.indices where j > i && apart(i, j) {
                for k in o.indices where k > j && apart(i, k) && apart(j, k) { return true }
            } }
            return false
        }
        return groups.filter(threePlaces).map { g in
            func med(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
            // jambs in a consistent order (a pair's left and right can swap with the viewing side)
            let ref = pairs[g[0]]
            let ends = g.map { k -> (SIMD2<Double>, SIMD2<Double>) in
                let p = pairs[k]
                return simd_length(p.a - ref.a) + simd_length(p.b - ref.b) <= simd_length(p.a - ref.b) + simd_length(p.b - ref.a) ? (p.a, p.b) : (p.b, p.a)
            }
            return (ref.kind, SIMD2(med(ends.map(\.0.x)), med(ends.map(\.0.y))), SIMD2(med(ends.map(\.1.x)), med(ends.map(\.1.y))))
        }
    }

    /// ARKit's own doors and windows first; the pictures' ones are added where ARKit has none of that kind.
    static func merged(arkit: [RGBFurniture.Opening], pictures: [RGBFurniture.Opening]) -> [RGBFurniture.Opening] {
        var out = arkit
        for p in pictures {
            let pa = SIMD2(p.a[0], p.a[1]), pb = SIMD2(p.b[0], p.b[1])
            let clash = out.contains { o in
                guard o.kind == p.kind else { return false }
                let oa = SIMD2(o.a[0], o.a[1]), ob = SIMD2(o.b[0], o.b[1])
                return simd_distance((oa + ob) / 2, (pa + pb) / 2) < 0.5 * max(simd_distance(oa, ob), simd_distance(pa, pb))
            }
            if !clash { out.append(p) }
        }
        return out
    }

    /// A (1, n, k) array as n rows of k, packed. Core ML pads each row (strides of 32 for k = 3 on the Mac),
    /// so the strides are followed rather than assumed.
    private static func rows(_ a: MLMultiArray, n: Int, k: Int) -> [Float] {
        let sr = a.strides[1].intValue, sc = a.strides[2].intValue
        var v = [Float](repeating: 0, count: n * k)
        switch a.dataType {
        case .float16:
            let p = a.dataPointer.bindMemory(to: Float16.self, capacity: (n - 1) * sr + (k - 1) * sc + 1)
            for i in 0..<n { for j in 0..<k { v[i * k + j] = Float(p[i * sr + j * sc]) } }
        case .float32:
            let p = a.dataPointer.bindMemory(to: Float.self, capacity: (n - 1) * sr + (k - 1) * sc + 1)
            for i in 0..<n { for j in 0..<k { v[i * k + j] = p[i * sr + j * sc] } }
        default:
            for i in 0..<n { for j in 0..<k { v[i * k + j] = a[[0, NSNumber(value: i), NSNumber(value: j)]].floatValue } }
        }
        return v
    }
}
#endif
