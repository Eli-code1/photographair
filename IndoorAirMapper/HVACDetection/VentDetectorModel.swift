import CoreML
import CoreVideo
import Foundation
import IndoorAirMapperCore

/// Task 80: the trained vent detector is RF-DETR Nano (Roboflow, Apache 2.0), trained on upright
/// pictures of many buildings with boxes checked by eye, converted with Roboflow's own Core ML
/// exporter (`Resources/VentDetectorRFDETR.mlpackage`, about 54 MB, half precision). It replaced
/// the six-shape Create ML model of task 59, which found 18 of 69 vents in three held-out
/// buildings against 36 for this one (docs/VENT-DETECTOR.md).
///
/// Loaded once, lazily, the first time a frame is analyzed while the switch "Trained vent detector"
/// is on, in the detached task of the frame analysis, never on the main thread. A model that does
/// not load is recorded once in the flight recorder and the app goes on without it: the rectangle
/// search alone proposes candidates, as before.
final class VentDetectorModel: @unchecked Sendable {
    static let shared = VentDetectorModel()

    static let resourceName = "VentDetectorRFDETR"

    private enum State {
        case notLoaded
        case loaded(MLModel, input: String, boxes: String, scores: String)
        case unavailable
    }

    /// Guards `state`. The pipeline analyzes one frame at a time.
    private let lock = NSLock()
    private var state = State.notLoaded
    private var loadTime: Double?

    /// How long compiling and loading took, once loaded. Nil before, and when it did not load.
    var loadMilliseconds: Double? {
        lock.lock()
        defer { lock.unlock() }
        return loadTime
    }

    /// True once a load was tried and failed.
    var isUnavailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        if case .unavailable = state { return true }
        return false
    }

    /// The model and the names of its input and its two outputs (boxes: last size 4; scores: one
    /// per class), loaded on the first call. Nil when it is not in the app or does not load.
    func model() -> (model: MLModel, input: String, boxes: String, scores: String)? {
        lock.lock()
        defer { lock.unlock() }
        switch state {
        case let .loaded(model, input, boxes, scores):
            return (model, input, boxes, scores)
        case .unavailable:
            return nil
        case .notLoaded:
            let started = ContinuousClock.now
            guard let url = Bundle.main.url(forResource: Self.resourceName, withExtension: "mlmodelc") else {
                state = .unavailable
                AppLog.record("hvac", "vent detector model unavailable: not in the app")
                return nil
            }
            do {
                let model = try MLModel(contentsOf: url, configuration: MLModelConfiguration())
                let description = model.modelDescription
                guard let input = description.inputDescriptionsByName.keys.first,
                      let boxes = description.outputDescriptionsByName.first(where: { $0.value.multiArrayConstraint?.shape.last?.intValue == 4 })?.key,
                      let scores = description.outputDescriptionsByName.keys.first(where: { $0 != boxes }) else {
                    state = .unavailable
                    AppLog.record("hvac", "vent detector model unavailable: unexpected inputs or outputs")
                    return nil
                }
                state = .loaded(model, input: input, boxes: boxes, scores: scores)
                let milliseconds = Self.milliseconds(ContinuousClock.now - started)
                loadTime = milliseconds
                AppLog.record("hvac", "vent detector model loaded ms=\(Int(milliseconds.rounded()))")
                return (model, input, boxes, scores)
            } catch {
                state = .unavailable
                AppLog.record("hvac", "vent detector model unavailable: \(String(describing: error).prefix(160))")
                return nil
            }
        }
    }

    static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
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
