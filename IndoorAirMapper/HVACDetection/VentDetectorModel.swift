import CoreML
import CoreVideo
import ImageIO
import Foundation
import IndoorAirMapperCore
import Vision

/// Task 59: the trained vent detector (`Resources/VentDetector.mlmodel`, a Create ML object
/// detector of six classes trained on the owner's own synthetic pictures, see docs/VENT-DETECTOR.md).
/// Xcode compiles it into the app as `VentDetector.mlmodelc`.
///
/// Loaded once, lazily, the first time a frame is analyzed while the switch "Trained vent detector"
/// is on. That happens in the detached task of the frame analysis, never on the main thread. A
/// model that does not load is recorded once in the flight recorder and the app goes on without
/// it: the rectangle search alone proposes candidates, as before. The compute units are left to
/// Core ML's default.
///
/// The model needs iOS 14 (specification 5, a pipeline of Vision's feature print, a network, and
/// non maximum suppression); the app needs iPadOS 18, so every supported iPad runs it.
final class VentDetectorModel: @unchecked Sendable {
    static let shared = VentDetectorModel()

    static let resourceName = "VentDetector"
    /// What the spike passed to the model's own non maximum suppression (spike-createml-report.md).
    static let iouThreshold = 0.45

    private enum State {
        case notLoaded
        case loaded(VNCoreMLModel)
        case unavailable
    }

    /// Guards `state`. Vision's requests on one VNCoreMLModel run one at a time anyway: the
    /// pipeline analyzes one frame at a time.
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

    /// The model for Vision, loaded on the first call, with the confidence below which its own non
    /// maximum suppression drops a box. Nil when it is not in the app or does not load.
    func visionModel(minimumConfidence: Float) -> VNCoreMLModel? {
        lock.lock()
        defer { lock.unlock() }
        switch state {
        case .loaded(let model):
            return model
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
                let vision = try VNCoreMLModel(for: model)
                vision.featureProvider = Thresholds(confidence: Double(minimumConfidence), iou: Self.iouThreshold)
                state = .loaded(vision)
                let milliseconds = Self.milliseconds(ContinuousClock.now - started)
                loadTime = milliseconds
                AppLog.record("hvac", "vent detector model loaded ms=\(Int(milliseconds.rounded()))")
                return vision
            } catch {
                state = .unavailable
                AppLog.record("hvac", "vent detector model unavailable: \(String(describing: error).prefix(160))")
                return nil
            }
        }
    }

    /// The two optional inputs of the model's non maximum suppression, given through Vision.
    private final class Thresholds: NSObject, MLFeatureProvider {
        let confidence: Double
        let iou: Double

        init(confidence: Double, iou: Double) {
            self.confidence = confidence
            self.iou = iou
        }

        var featureNames: Set<String> { ["confidenceThreshold", "iouThreshold"] }

        func featureValue(for featureName: String) -> MLFeatureValue? {
            switch featureName {
            case "confidenceThreshold": return MLFeatureValue(double: confidence)
            case "iouThreshold": return MLFeatureValue(double: iou)
            default: return nil
            }
        }
    }

    static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}

/// Task 59: the trained vent detector as a second source of candidate boxes, next to
/// `RectangleHVACDetector`. One `VNCoreMLRequest` on the same analyzed frame the rectangle search
/// takes, in the same orientation (`.up`, the sensor's own landscape image, which is how ARKit's
/// normalized points are given).
///
/// Crop and scale: `.scaleFill`. Create ML trains an object detector on the whole picture stretched
/// to the model's 299 by 299 input, and the spike measured the model through Vision with scale fill
/// (spike-createml-report.md, src/detect.swift). The training pictures were about 4 by 3
/// (1448 by 1086), as the iPad's camera image is (1920 by 1440), so the stretch is the same as in
/// training. `.centerCrop` would cut off the sides of the frame, and `.scaleFit` would pad it, which
/// training never saw.
struct TrainedVentDetector: Sendable {
    /// Nil when the model is not available (recorded once by `VentDetectorModel`): the frame then
    /// has no boxes of the detector, and the rectangle search goes on alone.
    func detect(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) throws -> [HVACImageCandidate]? {
        guard let model = VentDetectorModel.shared.visionModel(minimumConfidence: HVACDetectorSettings.minimumConfidence) else { return nil }
        let request = VNCoreMLRequest(model: model)
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        try handler.perform([request])
        return (request.results as? [VNRecognizedObjectObservation] ?? []).compactMap { observation in
            guard observation.confidence >= HVACDetectorSettings.minimumConfidence,
                  let label = observation.labels.first?.identifier,
                  let shape = HVACDetectorSettings.shape(forLabel: label) else { return nil }
            return ImageCornerConversion.candidate(visionBoundingBox: observation.boundingBox, confidence: observation.confidence, shape: shape)
        }
    }
}
