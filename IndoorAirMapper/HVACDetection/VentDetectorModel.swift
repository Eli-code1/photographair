import CoreML
import CoreVideo
import Foundation
import ImageIO
import IndoorAirMapperCore

/// Task 80: the trained vent detector is RF-DETR Nano (Roboflow, Apache 2.0), trained on upright
/// pictures of many buildings with boxes checked by eye, converted with Roboflow's own Core ML
/// exporter (`Resources/VentDetectorRFDETR.mlpackage`, about 54 MB, half precision). It replaced
/// the six-shape Create ML model of task 59, which found 18 of 69 vents in three held-out
/// buildings against 36 for this one (docs/VENT-DETECTOR.md).
///
/// Task 81: loaded once on a background queue as early as possible (at launch, and again asked for when the vent
/// search starts), never inside a frame's detection and never on the main thread. Build 93 loaded it inside the first
/// frame's detection: on an M1 iPad Pro the first load took 18 s, the 5 s detection timer stopped the vent search for
/// the whole scan, and the main thread waited 13 s on the loader's lock. Now nothing ever waits for the load: until
/// the model is ready a frame has no boxes of the detector and the rectangle search goes on alone. A model that does
/// not load is recorded once in the flight recorder and the app goes on without it.
final class VentDetectorModel: @unchecked Sendable {
    static let shared = VentDetectorModel()

    static let resourceName = "VentDetectorRFDETR"

    struct Loaded: @unchecked Sendable {
        let model: MLModel
        let input: String
        let boxes: String
        let scores: String
    }

    private struct Unavailable: Error, CustomStringConvertible { let description: String }

    private let loader = BackgroundLoad<Loaded>(
        load: { try VentDetectorModel.loadFromBundle() },
        onFinish: { result, milliseconds in
            switch result {
            case .success:
                AppLog.record("hvac", "vent detector model loaded ms=\(Int(milliseconds.rounded())) inBackground=true practicePrediction=true")
            case .failure(let error):
                AppLog.record("hvac", "vent detector model unavailable: \(String(describing: error).prefix(160))")
            }
        }
    )

    /// Starts the background load the first time; later calls do nothing. Never waits.
    func prepare() {
        loader.start()
    }

    /// How long compiling and loading took, once loaded. Nil before, and when it did not load. Never waits.
    var loadMilliseconds: Double? { loader.loadMilliseconds }

    /// True once a load was tried and failed. Never waits.
    var isUnavailable: Bool { loader.isFailed }

    /// The model and the names of its input and its two outputs (boxes: last size 4; scores: one per class), once the
    /// background load has finished. Nil while it loads and when it did not load. Starts the load if nothing has yet.
    /// Never waits.
    func model() -> (model: MLModel, input: String, boxes: String, scores: String)? {
        guard let loaded = loader.value else {
            loader.start()
            return nil
        }
        return (loaded.model, loaded.input, loaded.boxes, loaded.scores)
    }

    private static func loadFromBundle() throws -> Loaded {
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "mlmodelc") else {
            throw Unavailable(description: "not in the app")
        }
        let model = try MLModel(contentsOf: url, configuration: MLModelConfiguration())
        let description = model.modelDescription
        guard let input = description.inputDescriptionsByName.keys.first,
              let boxes = description.outputDescriptionsByName.first(where: { $0.value.multiArrayConstraint?.shape.last?.intValue == 4 })?.key,
              let scores = description.outputDescriptionsByName.keys.first(where: { $0 != boxes }) else {
            throw Unavailable(description: "unexpected inputs or outputs")
        }
        // Task 81: one practice prediction here, in the background. On an M1 iPad Pro the first prediction after a load
        // took 5.0 s (the system prepares the model for its chips), as long as the 5 s detection timer; after it,
        // a prediction takes well under a second.
        // Task 102: on a plain mid grey picture, never on the leftover memory of a new MLMultiArray (Core ML doesn't fill
        // it; the people model's practice on such memory gave no usable answer on the owner's iPad).
        let practice = try RFDETRPracticeInput.make()
        _ = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [input: MLFeatureValue(multiArray: practice)]))
        return Loaded(model: model, input: input, boxes: boxes, scores: scores)
    }
}

/// Task 102: the input of both RF-DETR models' practice prediction, a plain mid grey picture filled the way a real
/// picture is (`RFDETRVentModel.fillPracticeInput`). Core ML leaves a new MLMultiArray's memory as it was.
enum RFDETRPracticeInput {
    static func make() throws -> MLMultiArray {
        let side = RFDETRVentModel.inputSide
        let practice = try MLMultiArray(shape: [1, 3, NSNumber(value: side), NSNumber(value: side)], dataType: .float32)
        RFDETRVentModel.fillPracticeInput(
            UnsafeMutableBufferPointer(start: practice.dataPointer.assumingMemoryBound(to: Float.self), count: practice.count), side: side
        )
        return practice
    }
}

/// Task 59, task 80: the trained vent detector as a second source of candidate boxes, next to
/// `RectangleHVACDetector`, on the same analyzed frame. The model was trained on upright pictures,
/// so the camera picture is turned upright first (`upright`, the same choice the thumbnails use),
/// shrunk to the model's square input exactly as in training (`RFDETRVentModel.fillInput`), and
/// each box is turned back into the camera picture as it was taken, where ARKit's points are.
struct TrainedVentDetector: Sendable {
    /// Nil when the model is not available (recorded once by `VentDetectorModel`), or the camera
    /// picture is not the bi-planar kind ARKit gives: the frame then has no boxes of the detector,
    /// and the rectangle search goes on alone.
    func detect(pixelBuffer: CVPixelBuffer, upright: HVACThumbnailOrientation) throws -> [HVACImageCandidate]? {
        guard let loaded = VentDetectorModel.shared.model() else { return nil }
        let side = RFDETRVentModel.inputSide
        let input = try MLMultiArray(shape: [1, 3, NSNumber(value: side), NSNumber(value: side)], dataType: .float32)
        let turns = RFDETRVentModel.quarterTurns(for: upright)
        guard Self.fill(input, from: pixelBuffer, side: side, quarterTurns: turns) else { return nil }
        let output = try loaded.model.prediction(from: MLDictionaryFeatureProvider(dictionary: [loaded.input: MLFeatureValue(multiArray: input)]))
        guard let boxes = output.featureValue(for: loaded.boxes)?.multiArrayValue,
              let scores = output.featureValue(for: loaded.scores)?.multiArrayValue else { return nil }
        let queries = boxes.shape.count >= 2 ? boxes.shape[boxes.shape.count - 2].intValue : 0
        let classes = scores.shape.last?.intValue ?? 0
        let found = Self.floats(boxes).withUnsafeBufferPointer { boxValues in
            Self.floats(scores).withUnsafeBufferPointer { scoreValues in
                RFDETRVentModel.decode(
                    boxes: boxValues, logits: scoreValues, queries: queries, classes: classes,
                    minimumConfidence: HVACDetectorSettings.minimumConfidence
                )
            }
        }
        return found.compactMap { box in
            let sensor = RFDETRVentModel.sensorRect(fromUpright: box.uprightRect, quarterTurns: turns)
            // Vision's boxes have their origin at the bottom left.
            let vision = CGRect(x: sensor.minX, y: 1 - sensor.maxY, width: sensor.width, height: sensor.height)
            return ImageCornerConversion.candidate(visionBoundingBox: vision, confidence: box.confidence, shape: .rectangle)
        }
    }

    /// The model's outputs as plain numbers, whatever precision Core ML hands back.
    private static func floats(_ array: MLMultiArray) -> [Float] {
        (0..<array.count).map { array[$0].floatValue }
    }

    private static func fill(_ input: MLMultiArray, from pixelBuffer: CVPixelBuffer, side: Int, quarterTurns: Int) -> Bool {
        guard CVPixelBufferIsPlanar(pixelBuffer), CVPixelBufferGetPlaneCount(pixelBuffer) >= 2,
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        let chromaRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
        let chromaHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
        guard width > 0, height > 0,
              let lumaBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) else { return false }
        let source = YCbCrBiPlanarSource(
            luma: UnsafeBufferPointer(start: lumaBase.assumingMemoryBound(to: UInt8.self), count: lumaRow * height),
            lumaBytesPerRow: lumaRow,
            chroma: UnsafeBufferPointer(start: chromaBase.assumingMemoryBound(to: UInt8.self), count: chromaRow * chromaHeight),
            chromaBytesPerRow: chromaRow,
            width: width,
            height: height
        )
        let pointer = input.dataPointer.assumingMemoryBound(to: Float.self)
        RFDETRVentModel.fillInput(
            UnsafeMutableBufferPointer(start: pointer, count: input.count), side: side, source: source, quarterTurns: quarterTurns, normalize: true
        )
        return true
    }
}

#if DEBUG
extension TrainedVentDetector {
    /// Task 81, debug builds only: what the model sees and answers on one camera frame, for the `hvac` self test.
    /// Reports the camera picture's format, the input's mean per channel, each output's shape, strides and type, and
    /// the best confidences read two ways: by plain order (as `detect` reads them) and by each element's index
    /// through the strides. When the two differ, the outputs are laid out with padding.
    func probe(pixelBuffer: CVPixelBuffer, upright: HVACThumbnailOrientation) -> String {
        guard let loaded = VentDetectorModel.shared.model() else { return "probe model=notReady" }
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let fourCC = String(bytes: [24, 16, 8, 0].map { UInt8((format >> $0) & 0xff) }, encoding: .ascii) ?? "\(format)"
        let side = RFDETRVentModel.inputSide
        guard let input = try? MLMultiArray(shape: [1, 3, NSNumber(value: side), NSNumber(value: side)], dataType: .float32) else { return "probe input=failed" }
        let turns = RFDETRVentModel.quarterTurns(for: upright)
        guard Self.fill(input, from: pixelBuffer, side: side, quarterTurns: turns) else { return "probe fill=failed format=\(fourCC)" }
        let pointer = input.dataPointer.assumingMemoryBound(to: Float.self)
        let plane = side * side
        let means = (0..<3).map { c in (0..<plane).reduce(Float(0)) { $0 + pointer[c * plane + $1] } / Float(plane) }
        guard let output = try? loaded.model.prediction(from: MLDictionaryFeatureProvider(dictionary: [loaded.input: MLFeatureValue(multiArray: input)])),
              let boxes = output.featureValue(for: loaded.boxes)?.multiArrayValue,
              let scores = output.featureValue(for: loaded.scores)?.multiArrayValue else { return "probe predict=failed" }
        func describe(_ a: MLMultiArray) -> String {
            "shape=\(a.shape.map(\.intValue)) strides=\(a.strides.map(\.intValue)) type=\(a.dataType.rawValue) count=\(a.count)"
        }
        func sigmoid(_ x: Float) -> Float { 1 / (1 + exp(-x)) }
        let queries = scores.shape[scores.shape.count - 2].intValue, classes = scores.shape.last!.intValue
        var plain = [Float](), strided = [Float]()
        for q in 0..<queries {
            var bestPlain = -Float.infinity, bestStrided = -Float.infinity
            for c in 0..<classes {
                bestPlain = max(bestPlain, scores[q * classes + c].floatValue)
                bestStrided = max(bestStrided, scores[[0, NSNumber(value: q), NSNumber(value: c)]].floatValue)
            }
            plain.append(sigmoid(bestPlain)); strided.append(sigmoid(bestStrided))
        }
        let top = { (v: [Float]) in v.sorted(by: >).prefix(5).map { String(format: "%.3f", $0) }.joined(separator: ",") }
        // The same input on the plain processor, to compare with the Neural Engine's answer.
        var cpuTop = "none"
        if let url = Bundle.main.url(forResource: VentDetectorModel.resourceName, withExtension: "mlmodelc") {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .cpuOnly
            if let cpu = try? MLModel(contentsOf: url, configuration: configuration),
               let out = try? cpu.prediction(from: MLDictionaryFeatureProvider(dictionary: [loaded.input: MLFeatureValue(multiArray: input)])),
               let s2 = out.featureValue(for: loaded.scores)?.multiArrayValue {
                cpuTop = top((0..<queries).map { q in sigmoid((0..<classes).map { s2[q * classes + $0].floatValue }.max() ?? -50) })
            }
        }
        // The exact picture the model sees, as a JPEG in tmp (pulled to the Mac for comparison, then deleted).
        let name = "vent-probe-\(Int(Date().timeIntervalSince1970 * 1000) % 1_000_000).jpg"
        var rgba = [UInt8](repeating: 255, count: plane * 4)
        let mean: [Float] = [0.485, 0.456, 0.406], spread: [Float] = [0.229, 0.224, 0.225]
        for i in 0..<plane { for c in 0..<3 { rgba[i * 4 + c] = UInt8(max(0, min(255, (pointer[c * plane + i] * spread[c] + mean[c]) * 255))) } }
        if let provider = CGDataProvider(data: Data(rgba) as CFData),
           let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
           let destination = CGImageDestinationCreateWithURL(FileManager.default.temporaryDirectory.appendingPathComponent(name) as CFURL, "public.jpeg" as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
            CGImageDestinationFinalize(destination)
        }
        return "probe format=\(fourCC) upright=\(upright) turns=\(turns) inputMean=\(means.map { String(format: "%.2f", $0) }) "
            + "boxes[\(describe(boxes))] scores[\(describe(scores))] topPlain=\(top(plain)) topStrided=\(top(strided)) topCPU=\(cpuTop) saved=tmp/\(name)"
    }
}
#endif
