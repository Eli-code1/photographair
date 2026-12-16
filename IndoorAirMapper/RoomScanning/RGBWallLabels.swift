#if DEBUG && (os(iOS) || os(macOS))
import CoreImage
import CoreML
import Foundation
import Vision

/// Labels a camera picture into wall, ceiling, floor, door, window and furniture for the live wall lines
/// (RGBEdgeTracer). Apple's DETR ResNet50 semantic segmentation (Apache 2.0, from Apple's Core ML models), kept in
/// Resources/TestDepthModels like the depth models: the camera-only test build only.
final class RGBWallLabels: @unchecked Sendable {
    static let side = 448
    private let model: MLModel
    private let groups: [UInt8]
    private let objects: [UInt8]
    private let window: [Bool]
    private let context = CIContext()

    init?() {
        guard let url = RGBDepth.url("DETRResnet50SemanticSegmentationF16") else { return nil }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .cpuAndNeuralEngine
        guard let m = try? MLModel(contentsOf: url, configuration: cfg) else { return nil }
        model = m
        let md = m.modelDescription.metadata[.creatorDefinedKey] as? [String: String] ?? [:]
        let params = md["com.apple.coreml.model.preview.params"] ?? "{}"
        let o = (try? JSONSerialization.jsonObject(with: Data(params.utf8))) as? [String: Any]
        let names = o?["labels"] as? [String] ?? []
        guard !names.isEmpty else { return nil }
        groups = names.map(Self.group)
        objects = names.map(RGBObjects.kind(of:))
        window = names.map { $0.hasPrefix("window") }
    }

    static func group(_ n: String) -> UInt8 {  // 1 wall, 2 ceiling, 3 floor, 4 door, 5 window, 6 furniture, 0 other
        if n.hasPrefix("wall") { return 1 }
        if n == "ceiling" { return 2 }
        if n.hasPrefix("floor") || n == "rug" { return 3 }
        if n == "door" { return 4 }
        if n.hasPrefix("window") || n == "curtain" { return 5 }
        if ["cabinet", "shelf", "table", "dining table", "couch", "chair", "bed", "counter", "tv", "refrigerator", "bench",
            "potted plant", "book", "pillow", "blanket", "laptop", "oven", "microwave", "sink", "toilet", "cardboard"].contains(n) { return 6 }
        return 0
    }

    /// The model's class for each pixel of the picture turned upright, side by side pixels.
    private func predict(_ buffer: CVPixelBuffer, turns: Int) -> MLMultiArray? {
        var image = CIImage(cvPixelBuffer: buffer)
        // numpy rot90 k (counterclockwise) on the picture as stored
        let k = ((turns % 4) + 4) % 4
        if k != 0 {
            let orientation: CGImagePropertyOrientation = k == 1 ? .left : k == 2 ? .down : .right
            image = image.oriented(orientation)
        }
        let S = Double(Self.side)
        image = image.transformed(by: CGAffineTransform(scaleX: S / image.extent.width, y: S / image.extent.height))
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, Self.side, Self.side, kCVPixelFormatType_32BGRA, nil, &out)
        guard let pb = out else { return nil }
        context.render(image, to: pb)
        guard let res = try? model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)])) else { return nil }
        return res.featureValue(for: "semanticPredictions")?.multiArrayValue
    }

    /// The labels of a camera picture turned upright by `turns` quarter turns (RGBDepth.uprightTurns).
    func labels(_ buffer: CVPixelBuffer, turns: Int) -> RGBEdgeTracer.Labels? {
        guard let arr = predict(buffer, turns: turns) else { return nil }
        let s0 = arr.strides[0].intValue, s1 = arr.strides[1].intValue
        let ptr = arr.dataPointer.bindMemory(to: Int32.self, capacity: Self.side * Self.side)
        var g = [UInt8](repeating: 0, count: Self.side * Self.side)
        var o = g
        for y in 0..<Self.side {
            for x in 0..<Self.side {
                let c = Int(ptr[y * s0 + x * s1])
                guard c >= 0 && c < groups.count else { continue }
                g[y * Self.side + x] = groups[c]
                o[y * Self.side + x] = objects[c]
            }
        }
        return RGBEdgeTracer.Labels(w: Self.side, h: Self.side, g: g, turns: turns, o: o)
    }
    /// Which pixels of a saved picture (JPEG), turned upright, are a window, side by side pixels.
    func windowMask(jpeg: Data, turns: Int) -> [Bool]? {
        guard let ci = CIImage(data: jpeg) else { return nil }
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(ci.extent.width), Int(ci.extent.height), kCVPixelFormatType_32BGRA, nil, &made)
        guard let pb = made else { return nil }
        context.render(ci, to: pb)
        guard let arr = predict(pb, turns: turns) else { return nil }
        let s0 = arr.strides[0].intValue, s1 = arr.strides[1].intValue
        let ptr = arr.dataPointer.bindMemory(to: Int32.self, capacity: Self.side * Self.side)
        var out = [Bool](repeating: false, count: Self.side * Self.side)
        for y in 0..<Self.side {
            for x in 0..<Self.side {
                let c = Int(ptr[y * s0 + x * s1])
                if c >= 0 && c < window.count && window[c] { out[y * Self.side + x] = true }
            }
        }
        return out
    }

    /// Which of the iPhone's points sit on a window in the key picture that first saw them: what was seen through the
    /// glass (outside, or the space past a glass wall) and the window's own frame. The room fit leaves them out, so a
    /// line of sight through a window doesn't open up the room past it (the "glass" switch, test only).
    func onWindows(_ P: [SIMD3<Double>], firstSeen: [Int], frames: [RGBRoomFit.Frame], pictures: [Data]) -> [Bool] {
        var out = [Bool](repeating: false, count: P.count)
        var byPicture: [Int: [Int]] = [:]
        for i in P.indices where i < firstSeen.count {
            let k = firstSeen[i]
            if k >= 0 && k < frames.count && k < pictures.count { byPicture[k, default: []].append(i) }
        }
        let side = Self.side, S = Double(side)
        for (k, idx) in byPicture {
            let f = frames[k], turns = RGBDepth.uprightTurns(f)
            guard let mask = windowMask(jpeg: pictures[k], turns: turns) else { continue }
            let W = f.pose.inverse, t = ((turns % 4) + 4) % 4
            for i in idx {
                let q = W * SIMD4(P[i], 1)
                guard q.z > 0.1 else { continue }
                let u = f.fx * q.x / q.z + f.cx, v = f.fy * q.y / q.z + f.cy
                guard u >= 0, u < f.w, v >= 0, v < f.h else { continue }
                // saved picture pixel -> the upright label's pixel (the inverse of RGBEdgeTracer.picture's turn)
                var x = min(side - 1, Int(u * S / f.w)), y = min(side - 1, Int(v * S / f.h))
                for _ in 0..<t { (x, y) = (y, side - 1 - x) }
                if mask[y * side + x] { out[i] = true }
            }
        }
        return out
    }
}
#endif
