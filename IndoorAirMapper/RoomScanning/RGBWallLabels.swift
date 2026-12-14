#if os(iOS)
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

    /// The labels of a camera picture turned upright by `turns` quarter turns (RGBDepth.uprightTurns).
    func labels(_ buffer: CVPixelBuffer, turns: Int) -> RGBEdgeTracer.Labels? {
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
        guard let res = try? model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)])),
              let arr = res.featureValue(for: "semanticPredictions")?.multiArrayValue else { return nil }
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
}
#endif
