import CoreGraphics
import CoreML
import Foundation
import ImageIO
import IndoorAirMapperCore

/// Task 84: the people check of Check Pictures (`PicturePersonRule`). RF-DETR Nano with its standard COCO weights
/// (Roboflow, Apache 2.0), converted with Roboflow's own Core ML exporter (half precision) and compiled ahead
/// (`Resources/PersonDetectorRFDETR.mlmodelc`). It replaces Apple's five people requests (`SyncVisionPeopleCheck`,
/// kept for reference), whose person outline held back 54 of Eli's room pictures with no one in them.
///
/// Nothing leaves the iPad. When the model can't load or a picture can't be read, it throws, and the picture stays,
/// as before: a picture held back by mistake costs one tap, one sent by mistake costs someone's privacy.
struct SyncRFDETRPeopleCheck: SyncPeopleChecking {
    var priority: TaskPriority = .utility

    func showsPeople(imageAt url: URL) async throws -> Bool {
        let loaded = try await PersonDetectorModel.shared.waitUntilLoaded()
        return try await Task.detached(priority: priority) {
            try Self.look(at: url, with: loaded)
        }.value
    }

    private static func look(at url: URL, with loaded: PersonDetectorModel.Loaded) throws -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let pixels = CGImageRGBSource(image) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let side = RFDETRVentModel.inputSide
        var confidences: [Float] = []
        for turns in PicturePersonRule.quarterTurns {
            let input = try MLMultiArray(shape: [1, 3, NSNumber(value: side), NSNumber(value: side)], dataType: .float32)
            RFDETRVentModel.fillInput(
                UnsafeMutableBufferPointer(start: input.dataPointer.assumingMemoryBound(to: Float.self), count: input.count),
                side: side, source: pixels, quarterTurns: turns, normalize: true
            )
            let output = try loaded.model.prediction(from: MLDictionaryFeatureProvider(dictionary: [loaded.input: MLFeatureValue(multiArray: input)]))
            guard let logits = output.featureValue(for: loaded.scores)?.multiArrayValue, logits.shape.count >= 2 else {
                throw CocoaError(.fileReadUnknown)
            }
            let queries = logits.shape[logits.shape.count - 2].intValue
            let classes = logits.shape[logits.shape.count - 1].intValue
            let values = (0..<logits.count).map { logits[$0].floatValue }
            confidences.append(values.withUnsafeBufferPointer {
                PicturePersonRule.bestPersonConfidence(logits: $0, queries: queries, classes: classes)
            })
            // One look with a person is enough.
            if PicturePersonRule.showsPeople(bestConfidences: confidences) { return true }
        }
        return false
    }
}

/// Task 84: the person model, loaded once in the background from launch (`BackgroundLoad`), so nothing on the main
/// thread ever waits for it. The checks run off the main thread and wait for the load there.
final class PersonDetectorModel: @unchecked Sendable {
    static let shared = PersonDetectorModel()
    static let resourceName = "PersonDetectorRFDETR"
    /// The longest a check waits for the first load (the first load after an install can take tens of seconds).
    static let longestWaitSeconds: TimeInterval = 120

    struct Loaded: @unchecked Sendable {
        let model: MLModel
        let input: String
        let scores: String
    }

    private struct Unavailable: Error, CustomStringConvertible { let description: String }

    private let loader = BackgroundLoad<Loaded>(
        load: { try PersonDetectorModel.loadFromBundle() },
        onFinish: { result, milliseconds in
            switch result {
            case .success:
                AppLog.record("sync", "people check model loaded ms=\(Int(milliseconds.rounded())) inBackground=true")
            case .failure(let error):
                AppLog.record("sync", "people check model unavailable: \(String(describing: error).prefix(160))")
            }
        }
    )

    func prepare() { loader.start() }

    /// The loaded model, waiting off the main thread for the background load. Throws when it can't load.
    func waitUntilLoaded() async throws -> Loaded {
        loader.start()
        let started = Date()
        while true {
            if let loaded = loader.value { return loaded }
            if loader.isFailed { throw Unavailable(description: "the people check model did not load") }
            if Date().timeIntervalSince(started) > Self.longestWaitSeconds { throw Unavailable(description: "the people check model is still loading") }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private static func loadFromBundle() throws -> Loaded {
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "mlmodelc") else {
            throw Unavailable(description: "not in the app")
        }
        let model = try MLModel(contentsOf: url, configuration: MLModelConfiguration())
        let description = model.modelDescription
        guard let input = description.inputDescriptionsByName.keys.first,
              let scores = description.outputDescriptionsByName.first(where: { ($0.value.multiArrayConstraint?.shape.last?.intValue ?? 0) > 4 })?.key else {
            throw Unavailable(description: "unexpected inputs or outputs")
        }
        // One practice prediction here, so the slow first one never lands in a check (task 81).
        let side = NSNumber(value: RFDETRVentModel.inputSide)
        let practice = try MLMultiArray(shape: [1, 3, side, side], dataType: .float32)
        _ = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [input: MLFeatureValue(multiArray: practice)]))
        return Loaded(model: model, input: input, scores: scores)
    }
}

/// A picture file's pixels as red, green and blue from 0 to 1, for `RFDETRVentModel.fillInput`.
struct CGImageRGBSource: RFDETRPixelSource {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        width = image.width
        height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        bytes = buffer
    }

    func rgb(x: Int, y: Int) -> SIMD3<Float> {
        let index = (y * width + x) * 4
        return SIMD3(Float(bytes[index]), Float(bytes[index + 1]), Float(bytes[index + 2])) / 255
    }
}
