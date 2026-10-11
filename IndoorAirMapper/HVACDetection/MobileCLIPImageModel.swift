import CoreImage
import CoreML
import CoreVideo
import Foundation
import IndoorAirMapperCore

/// Task 52: Apple's MobileCLIP-S2 image model (`Resources/mobileclip_s2_image.mlpackage`, Apple
/// Machine Learning Research Model License, see docs/MOBILECLIP.md). It turns a candidate's
/// picture into 512 numbers; what they mean for a vent is decided in the package
/// (`HVACPictureLookScore`) against the prompt vectors made on the Mac.
///
/// Loaded once, the first time a picture is judged, on that caller's thread (the look is always
/// made in a detached task, never on the main thread), and kept for the life of the app. The
/// compute units are left to Core ML's default. A model that does not load is recorded once and
/// the app goes on without the look: the candidates then rank as before.
///
/// Core ML runs this model from iOS 15 on (an ML program of specification 6); the app needs
/// iPadOS 18, so every supported iPad runs it, the A12Z of the iPad Pro 11-inch 2nd generation
/// included (Neural Engine, GPU or CPU, as Core ML chooses).
final class MobileCLIPImageModel: @unchecked Sendable {
    static let shared = MobileCLIPImageModel()

    /// The model's input is a color image of this side; scaling to its own range is inside it.
    static let inputSide = 256
    static let resourceName = "mobileclip_s2_image"
    private static let inputName = "image"
    private static let outputName = "final_emb_1"

    /// The prompt vectors made on the Mac (Resources/MobileCLIPPrompts.json), read once. Nil, and
    /// recorded once, when the file is missing or unreadable; the model is then never loaded.
    static let prompts: HVACLookPrompts? = {
        guard let url = Bundle.main.url(forResource: "MobileCLIPPrompts", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let prompts = try? HVACLookPrompts.decode(from: data) else {
            AppLog.record("hvac", "mobileclip prompts unavailable")
            return nil
        }
        AppLog.record("hvac", "mobileclip prompts count=\(prompts.prompts.count) revision=\(prompts.revision)")
        return prompts
    }()

    struct Embedding: Sendable {
        var values: [Float]
        var milliseconds: Double
    }

    private enum State {
        case notLoaded
        case loaded(MLModel)
        case unavailable
    }

    /// Guards `state` and every prediction: one detached task makes the looks at a time anyway, and
    /// an MLModel is not documented as safe to share between threads.
    private let lock = NSLock()
    private var state = State.notLoaded
    private var loadTime: Double?
    private let context = CIContext()

    /// How long compiling and loading took, once loaded. Nil before, and when it did not load.
    var loadMilliseconds: Double? {
        lock.lock()
        defer { lock.unlock() }
        return loadTime
    }

    /// The 512 numbers of the picture, as the model gives them. Nil when the model is unavailable
    /// or the picture cannot be read. The picture is not kept and nothing of it is logged.
    func embedding(jpeg: Data) -> Embedding? {
        lock.lock()
        defer { lock.unlock() }
        guard let model = loadedModel(), let buffer = pixelBuffer(jpeg: jpeg) else { return nil }
        let started = ContinuousClock.now
        guard let input = try? MLDictionaryFeatureProvider(dictionary: [Self.inputName: MLFeatureValue(pixelBuffer: buffer)]),
              let output = try? model.prediction(from: input),
              let array = output.featureValue(for: Self.outputName)?.multiArrayValue else { return nil }
        let milliseconds = Self.milliseconds(ContinuousClock.now - started)
        let values = (0..<array.count).map { array[$0].floatValue }
        return Embedding(values: values, milliseconds: milliseconds)
    }

    /// Called with the lock held.
    private func loadedModel() -> MLModel? {
        switch state {
        case .loaded(let model):
            return model
        case .unavailable:
            return nil
        case .notLoaded:
            let started = ContinuousClock.now
            guard let url = Bundle.main.url(forResource: Self.resourceName, withExtension: "mlmodelc") else {
                state = .unavailable
                AppLog.record("hvac", "mobileclip model unavailable: not in the app")
                return nil
            }
            do {
                let model = try MLModel(contentsOf: url, configuration: MLModelConfiguration())
                state = .loaded(model)
                let milliseconds = Self.milliseconds(ContinuousClock.now - started)
                loadTime = milliseconds
                AppLog.record("hvac", "mobileclip model loaded ms=\(Int(milliseconds.rounded()))")
                return model
            } catch {
                state = .unavailable
                AppLog.record("hvac", "mobileclip model unavailable: \(String(describing: error).prefix(160))")
                return nil
            }
        }
    }

    /// The center square of the picture at the model's side, 32 bit ARGB, as Apple's demo app does
    /// and as the measurement on the Mac did (spike-mobileclip-report.md). The stored picture has
    /// no orientation of its own and is read as it is stored.
    private func pixelBuffer(jpeg: Data) -> CVPixelBuffer? {
        guard let image = CIImage(data: jpeg) else { return nil }
        let extent = image.extent
        let side = min(extent.width, extent.height)
        guard side > 0, extent.minX.isFinite, extent.minY.isFinite else { return nil }
        let target = CGFloat(Self.inputSide)
        let originX = extent.midX - side / 2, originY = extent.midY - side / 2
        let square = image
            .cropped(to: CGRect(x: originX, y: originY, width: side, height: side))
            .transformed(by: CGAffineTransform(translationX: -originX, y: -originY))
            .transformed(by: CGAffineTransform(scaleX: target / side, y: target / side))
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, Self.inputSide, Self.inputSide, kCVPixelFormatType_32ARGB, nil, &buffer)
        guard status == kCVReturnSuccess, let buffer else { return nil }
        context.render(square, to: buffer)
        return buffer
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}
