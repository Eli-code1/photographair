#if DEBUG
import CoreGraphics
import CoreML
import Foundation
import ImageIO
import simd

// Depth models for the camera-only test build. The model files live in Resources/TestDepthModels, which git
// ignores (Depth Pro 2 is for research use only and never ships). Each model takes the picture turned upright
// (by gravity, as the Mac test did), gives depth or inverse depth, and the result is turned back to the sensor's
// orientation at 128 x 96, the size the Mac test fitted.

enum RGBDepthKind: String, Codable, CaseIterable, Sendable {
    case depthPro2 = "Depth Pro 2"
    case depthAnything2 = "Depth Anything 2"
    case depthAnything3 = "Depth Anything 3"

    /// Inverse depth gets a scale and a shift from the points; depth gets a scale only.
    var isInverse: Bool { self == .depthAnything2 }
}

/// A picture as RGB bytes, rows of `w`.
struct RGBImage: Sendable {
    var w: Int, h: Int
    var px: [UInt8]  // r g b

    static func decode(jpeg: Data, width: Int = 256, height: Int = 192) -> RGBImage? {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return from(cg, width: width, height: height)
    }

    static func from(_ cg: CGImage, width: Int, height: Int) -> RGBImage? {
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        var px = [UInt8](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) { px[i * 3] = buf[i * 4]; px[i * 3 + 1] = buf[i * 4 + 1]; px[i * 3 + 2] = buf[i * 4 + 2] }
        return RGBImage(w: width, h: height, px: px)
    }

    var cgImage: CGImage? {
        var buf = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) { buf[i * 4] = px[i * 3]; buf[i * 4 + 1] = px[i * 3 + 1]; buf[i * 4 + 2] = px[i * 3 + 2] }
        let data = Data(buf) as CFData
        guard let prov = CGDataProvider(data: data) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    func resized(_ nw: Int, _ nh: Int) -> RGBImage { cgImage.flatMap { RGBImage.from($0, width: nw, height: nh) } ?? self }

    /// Quarter turns counterclockwise (numpy rot90 with k).
    func rot90(_ k: Int) -> RGBImage {
        let kk = ((k % 4) + 4) % 4
        if kk == 0 { return self }
        var out = self
        for _ in 0..<kk {
            let (ow, oh) = (out.h, out.w)
            var p = [UInt8](repeating: 0, count: ow * oh * 3)
            // numpy rot90 k=1: out[i, j] = in[j, W - 1 - i]
            for i in 0..<oh { for j in 0..<ow {
                let si = j, sj = out.w - 1 - i
                for c in 0..<3 { p[(i * ow + j) * 3 + c] = out.px[(si * out.w + sj) * 3 + c] }
            } }
            out = RGBImage(w: ow, h: oh, px: p)
        }
        return out
    }
}

/// A float map, rows of `w`.
struct FloatMap: Sendable {
    var w: Int, h: Int
    var v: [Float]

    func rot90(_ k: Int) -> FloatMap {
        let kk = ((k % 4) + 4) % 4
        var out = self
        for _ in 0..<kk {
            let (ow, oh) = (out.h, out.w)
            var p = [Float](repeating: 0, count: ow * oh)
            for i in 0..<oh { for j in 0..<ow { p[i * ow + j] = out.v[j * out.w + (out.w - 1 - i)] } }
            out = FloatMap(w: ow, h: oh, v: p)
        }
        return out
    }

    /// Bilinear, pixel centres (align_corners false).
    func resized(_ nw: Int, _ nh: Int) -> FloatMap {
        var o = [Float](repeating: 0, count: nw * nh)
        let sx = Float(w) / Float(nw), sy = Float(h) / Float(nh)
        for r in 0..<nh {
            let y = max(0, min(Float(h - 1), (Float(r) + 0.5) * sy - 0.5))
            let y0 = Int(y), y1 = min(h - 1, y0 + 1), fy = y - Float(y0)
            for c in 0..<nw {
                let x = max(0, min(Float(w - 1), (Float(c) + 0.5) * sx - 0.5))
                let x0 = Int(x), x1 = min(w - 1, x0 + 1), fx = x - Float(x0)
                let a = v[y0 * w + x0] * (1 - fx) + v[y0 * w + x1] * fx
                let b = v[y1 * w + x0] * (1 - fx) + v[y1 * w + x1] * fx
                o[r * nw + c] = a * (1 - fy) + b * fy
            }
        }
        return FloatMap(w: nw, h: nh, v: o)
    }

    func cropped(x0: Int, y0: Int, w cw: Int, h ch: Int) -> FloatMap {
        var o = [Float](repeating: 0, count: cw * ch)
        for r in 0..<ch { for c in 0..<cw { o[r * cw + c] = v[(r + y0) * w + (c + x0)] } }
        return FloatMap(w: cw, h: ch, v: o)
    }
}

enum RGBDepth {
    /// How many quarter turns counterclockwise make the picture upright, from gravity in the pose (fit
    /// convention: world z up, camera y down). Mirrors common.upright_turn and to_upright.
    static func uprightTurns(_ f: RGBRoomFit.Frame) -> Int {
        let R = simd_double3x3(columns: (SIMD3(f.pose.columns.0.x, f.pose.columns.0.y, f.pose.columns.0.z),
                                         SIMD3(f.pose.columns.1.x, f.pose.columns.1.y, f.pose.columns.1.z),
                                         SIMD3(f.pose.columns.2.x, f.pose.columns.2.y, f.pose.columns.2.z)))
        let u = R.transpose * SIMD3(0, 0, 1)
        let ang = atan2(u.x, -u.y) * 180 / .pi
        let q = ((Int((ang / 90).rounded()) % 4) + 4) % 4
        // sky Up 0, Right 1 (rot90 k=1), Down 2 (k=2), Left 3 (k=-1)
        return [0, 1, 2, -1][q]
    }

    static func url(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "mlmodelc")
            ?? Bundle.main.url(forResource: name, withExtension: "mlmodelc", subdirectory: "TestDepthModels")
    }

    static func available(_ kind: RGBDepthKind) -> Bool {
        switch kind {
        case .depthPro2: return url("depthpro2-s_w4") != nil
        case .depthAnything2: return url("DepthAnythingV2SmallF16") != nil
        case .depthAnything3: return url("DA3SmallLandscape") != nil && url("DA3SmallPortrait") != nil
        }
    }

    /// Runs one model over the pictures in time order. Returns per picture a 128 x 96 map in the sensor's
    /// orientation: metres up to one scale, or relative inverse depth for Depth Anything 2.
    static func run(_ kind: RGBDepthKind, pictures: [Data], frames: [RGBRoomFit.Frame],
                    progress: @Sendable (Int) -> Void) throws -> [FloatMap?] {
        // The graphics chip while the app is on screen; once it leaves, the models are loaded again for the
        // processor and Neural Engine (a backgrounded app can't use the graphics chip), and a picture that failed
        // as the app left is tried once more that way.
        var units = RGBAppState.units(onScreen: .cpuAndGPU)
        func load(_ u: URL, function: String? = nil) throws -> MLModel {
            let cfg = MLModelConfiguration()
            cfg.computeUnits = units
            if let function { cfg.functionName = function }
            return try MLModel(contentsOf: u, configuration: cfg)
        }
        /// Runs `body` for each picture, reloading with `reload` when the app has left the screen since loading.
        func each(_ reload: () throws -> Void, _ body: (Int, Data) throws -> FloatMap?) throws -> [FloatMap?] {
            var out: [FloatMap?] = []
            for (i, jpeg) in pictures.enumerated() {
                if units != .cpuAndNeuralEngine, RGBAppState.inBackground { units = .cpuAndNeuralEngine; try reload() }
                do {
                    out.append(try autoreleasepool { try body(i, jpeg) })
                } catch where units != .cpuAndNeuralEngine && RGBAppState.inBackground {
                    units = .cpuAndNeuralEngine
                    try reload()
                    out.append(try autoreleasepool { try body(i, jpeg) })
                }
                progress(i + 1)
            }
            return out
        }
        switch kind {
        case .depthPro2:
            guard let u = url("depthpro2-s_w4") else { throw CocoaError(.fileNoSuchFile) }
            var m = try load(u, function: "res_854x480")
            var state = m.makeState()
            return try each({ m = try load(u, function: "res_854x480"); state = m.makeState() }) { i, jpeg in
                try depthPro2(m, state: state, jpeg: jpeg, frame: frames[i])
            }
        case .depthAnything2:
            guard let u = url("DepthAnythingV2SmallF16") else { throw CocoaError(.fileNoSuchFile) }
            var m = try load(u)
            return try each({ m = try load(u) }) { i, jpeg in try depthAnything2(m, jpeg: jpeg, frame: frames[i]) }
        case .depthAnything3:
            guard let ul = url("DA3SmallLandscape"), let up = url("DA3SmallPortrait") else { throw CocoaError(.fileNoSuchFile) }
            var land = try load(ul), port = try load(up)
            return try each({ land = try load(ul); port = try load(up) }) { i, jpeg in
                try depthAnything3(land: land, port: port, jpeg: jpeg, frame: frames[i])
            }
        }
    }

    /// The upright picture at 256 x 192 (as the Mac test), its quarter turns, and its focal length.
    private static func upright(_ jpeg: Data, _ f: RGBRoomFit.Frame) -> (RGBImage, Int, Double)? {
        guard let img = RGBImage.decode(jpeg: jpeg) else { return nil }
        let k = uprightTurns(f)
        let fx = (k == 1 || k == -1) ? f.fy : f.fx
        return (img.rot90(k), k, fx)
    }

    /// Back to the sensor's orientation, then 128 x 96 (the Mac test averaged 2 x 2 blocks; this resizes).
    private static func finish(_ m: FloatMap, turns k: Int) -> FloatMap {
        m.resized(k == 1 || k == -1 ? 192 : 256, k == 1 || k == -1 ? 256 : 192).rot90(-k).resized(128, 96)
    }

    private static func edgePadded(_ img: RGBImage, canvasW: Int, canvasH: Int) -> (RGBImage, Int, Int) {
        let x0 = (canvasW - img.w) / 2, y0 = (canvasH - img.h) / 2
        var p = [UInt8](repeating: 0, count: canvasW * canvasH * 3)
        for r in 0..<canvasH {
            let sr = min(img.h - 1, max(0, r - y0))
            for c in 0..<canvasW {
                let sc = min(img.w - 1, max(0, c - x0))
                for ch in 0..<3 { p[(r * canvasW + c) * 3 + ch] = img.px[(sr * img.w + sc) * 3 + ch] }
            }
        }
        return (RGBImage(w: canvasW, h: canvasH, px: p), x0, y0)
    }

    private static func depthPro2(_ m: MLModel, state: MLState, jpeg: Data, frame: RGBRoomFit.Frame) throws -> FloatMap? {
        guard let (img, k, fx) = upright(jpeg, frame) else { return nil }
        let W = 854, H = 480
        let s = Double(H) / Double(img.h)
        let nw = Int((Double(img.w) * s).rounded())
        let (canvas, x0, _) = edgePadded(img.resized(nw, H), canvasW: W, canvasH: H)
        let arr = try MLMultiArray(shape: [1, 3, NSNumber(value: H), NSNumber(value: W)], dataType: .float16)
        let ptr = arr.dataPointer.bindMemory(to: Float16.self, capacity: 3 * H * W)
        for c in 0..<3 { for i in 0..<(H * W) { ptr[c * H * W + i] = Float16(Float(canvas.px[i * 3 + c]) / 255) } }
        let res = try m.prediction(from: MLDictionaryFeatureProvider(dictionary: ["frame": arr]), using: state)
        guard let inv = res.featureValue(for: "inverse_depth")?.multiArrayValue else { return nil }
        let full = floats(inv, count: H * W)
        let fpx = Float(fx * s)
        var map = FloatMap(w: W, h: H, v: full.map { $0 > 0 ? fpx / (Float(W) * $0) : .nan }).cropped(x0: x0, y0: 0, w: nw, h: H)
        map = map.resized(img.w, img.h)
        return finish(map, turns: k)
    }

    private static func depthAnything2(_ m: MLModel, jpeg: Data, frame: RGBRoomFit.Frame) throws -> FloatMap? {
        guard let (img, k, _) = upright(jpeg, frame) else { return nil }
        let W = 518, H = 392
        let s = min(Double(W) / Double(img.w), Double(H) / Double(img.h))
        let nw = Int((Double(img.w) * s).rounded()), nh = Int((Double(img.h) * s).rounded())
        let (canvas, x0, y0) = edgePadded(img.resized(nw, nh), canvasW: W, canvasH: H)
        guard let cg = canvas.cgImage else { return nil }
        let constraint = m.modelDescription.inputDescriptionsByName["image"]!.imageConstraint!
        let input = try MLFeatureValue(cgImage: cg, constraint: constraint)
        let res = try m.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": input]))
        guard let pb = res.featureValue(for: "depth")?.imageBufferValue else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let bw = CVPixelBufferGetWidth(pb), bh = CVPixelBufferGetHeight(pb)
        let row = CVPixelBufferGetBytesPerRow(pb)
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        var v = [Float](repeating: 0, count: bw * bh)
        for r in 0..<bh {
            let p = (base + r * row).assumingMemoryBound(to: Float16.self)
            for c in 0..<bw { v[r * bw + c] = Float(p[c]) }
        }
        let map = FloatMap(w: bw, h: bh, v: v).cropped(x0: x0, y0: y0, w: nw, h: nh).resized(img.w, img.h)
        return finish(map, turns: k)
    }

    private static func depthAnything3(land: MLModel, port: MLModel, jpeg: Data, frame: RGBRoomFit.Frame) throws -> FloatMap? {
        guard let (img, k, _) = upright(jpeg, frame) else { return nil }
        let portrait = img.h > img.w
        let W = portrait ? 378 : 504, H = portrait ? 504 : 378
        let r = img.resized(W, H)
        let mean: [Float] = [0.485, 0.456, 0.406], std: [Float] = [0.229, 0.224, 0.225]
        let arr = try MLMultiArray(shape: [1, 3, NSNumber(value: H), NSNumber(value: W)], dataType: .float32)
        let ptr = arr.dataPointer.bindMemory(to: Float.self, capacity: 3 * H * W)
        for c in 0..<3 { for i in 0..<(H * W) { ptr[c * H * W + i] = (Float(r.px[i * 3 + c]) / 255 - mean[c]) / std[c] } }
        let res = try (portrait ? port : land).prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": arr]))
        guard let d = res.featureValue(for: "depth")?.multiArrayValue else { return nil }
        let map = FloatMap(w: W, h: H, v: floats(d, count: W * H)).resized(img.w, img.h)
        return finish(map, turns: k)
    }

    private static func floats(_ a: MLMultiArray, count: Int) -> [Float] {
        var v = [Float](repeating: 0, count: count)
        switch a.dataType {
        case .float16:
            let p = a.dataPointer.bindMemory(to: Float16.self, capacity: count)
            for i in 0..<count { v[i] = Float(p[i]) }
        case .float32:
            let p = a.dataPointer.bindMemory(to: Float.self, capacity: count)
            for i in 0..<count { v[i] = p[i] }
        default:
            for i in 0..<count { v[i] = a[i].floatValue }
        }
        return v
    }

    // MARK: - scale from the phone's points (phone_eval.arkit_scaled)

    /// Per picture: the model's map fitted to the phone's points that land in it (nearest per 4 x 4 block,
    /// three rounds of trimming). Returns metres (NaN where unknown), or nil when too few points agree.
    static func scaled(_ m: FloatMap, frame f: RGBRoomFit.Frame, points P: [SIMD3<Double>], inverse: Bool,
                       cell: Int = 4) -> FloatMap? {
        let sx = f.w / Double(m.w), sy = f.h / Double(m.h)
        let W = f.pose.inverse
        var best: [Int: (Int, Int, Double)] = [:]
        for p in P {
            let q = W * SIMD4(p, 1)
            let z = q.z
            guard z > 0.25, z < 5 else { continue }
            let u = (f.fx * q.x / z + f.cx) / sx, v = (f.fy * q.y / z + f.cy) / sy
            guard u >= 0, u < Double(m.w), v >= 0, v < Double(m.h) else { continue }
            let a = Int(v), b = Int(u)
            let key = (a / cell) * 100000 + b / cell
            if let e = best[key], e.2 <= z { continue }
            best[key] = (a, b, z)
        }
        guard best.count >= 10 else { return nil }
        var zt: [Double] = [], val: [Double] = []
        for (a, b, z) in best.values {
            let x = Double(m.v[a * m.w + b])
            if x.isFinite && x > 0 { zt.append(z); val.append(x) }
        }
        guard zt.count >= 10 else { return nil }
        var keep = [Bool](repeating: true, count: zt.count)
        var s = 1.0, t = 0.0
        func medianOf(_ x: [Double]) -> Double { RGBRoomFit.median(x) }
        for _ in 0..<3 {
            let idx = keep.indices.filter { keep[$0] }
            if inverse {
                // least squares on 1/z = s * val + t
                var sxx = 0.0, sx_ = 0.0, sxy = 0.0, sy_ = 0.0
                let n = Double(idx.count)
                for i in idx { let x = val[i], y = 1 / zt[i]; sxx += x * x; sx_ += x; sxy += x * y; sy_ += y }
                let det = n * sxx - sx_ * sx_
                guard abs(det) > 1e-12 else { return nil }
                s = (n * sxy - sx_ * sy_) / det
                t = (sy_ - s * sx_) / n
            } else {
                s = medianOf(idx.map { zt[$0] / val[$0] })
            }
            let r: [Double] = zt.indices.map { i in
                let pred = inverse ? 1 / (s * val[i] + t) : s * val[i]
                return pred > 0 ? log(pred / zt[i]) : .nan
            }
            let kept = idx.map { r[$0] }.filter(\.isFinite)
            guard !kept.isEmpty else { return nil }
            let med = medianOf(kept)
            let mad = medianOf(kept.map { abs($0 - med) }) + 1e-6
            keep = r.map { $0.isFinite && abs($0 - med) < 3 * 1.4826 * mad }
            if keep.filter({ $0 }).count < 10 { break }
        }
        guard keep.filter({ $0 }).count >= 10 else { return nil }
        let out: [Float] = m.v.map { x in
            if inverse {
                let inv = s * Double(x) + t
                return inv > 1e-3 ? Float(1 / inv) : .nan
            }
            return Float(s * Double(x))
        }
        return FloatMap(w: m.w, h: m.h, v: out)
    }
}
#endif
