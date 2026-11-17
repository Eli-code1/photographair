import Foundation
import IndoorAirMapperCore
import Vision

/// Task 41: what a candidate's picture looks like to Apple's Vision: the labels of
/// `VNClassifyImageRequest` and the feature print of `VNGenerateImageFeaturePrintRequest`. Run
/// once per picture (when it is saved or replaced, or when an older one is first shown), never per
/// camera frame, and never on the main thread. What decides with it is in the package
/// (`HVACPictureLook`, `HVACLikeness`). The picture is not kept and nothing of it is logged.
/// Task b104: Vision only. No look of an image model is made, so `ventLook` stays nil.
enum HVACPictureLookAnalyzer {
    struct Result: Sendable {
        var look: HVACPictureLook
        var classifyMilliseconds: Double
        var featurePrintMilliseconds: Double
    }

    /// Nil when Vision could do neither. The stored picture has no orientation of its own, and it is
    /// read as it is stored, the way the study measured it.
    static func analyze(jpeg: Data) -> Result? {
        let handler = VNImageRequestHandler(data: jpeg, options: [:])
        let classify = VNClassifyImageRequest()
        let printRequest = VNGenerateImageFeaturePrintRequest()
        let started = ContinuousClock.now
        let classified = (try? handler.perform([classify])) != nil
        let classifiedAt = ContinuousClock.now
        let printed = (try? handler.perform([printRequest])) != nil
        let printedAt = ContinuousClock.now
        guard classified || printed else { return nil }
        let labels = (classify.results ?? []).map { HVACVisionLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
        let print = printRequest.results?.first.flatMap { observation in makePrint(of: observation, revision: printRequest.revision) }
        return Result(
            look: HVACPictureLook(labels: HVACPictureLook.keptLabels(labels), featurePrint: print),
            classifyMilliseconds: milliseconds(classifiedAt - started),
            featurePrintMilliseconds: milliseconds(printedAt - classifiedAt)
        )
    }

    /// The numbers of the observation as 32 bit floats, whichever element type Vision used.
    private static func makePrint(of observation: VNFeaturePrintObservation, revision: Int) -> HVACFeaturePrint? {
        let count = observation.elementCount
        let data = observation.data
        let values: [Float]
        switch observation.elementType {
        case .float:
            guard data.count >= count * MemoryLayout<Float>.size else { return nil }
            values = data.withUnsafeBytes { raw in (0..<count).map { raw.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Float>.size, as: Float.self) } }
        case .double:
            guard data.count >= count * MemoryLayout<Double>.size else { return nil }
            values = data.withUnsafeBytes { raw in (0..<count).map { Float(raw.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Double>.size, as: Double.self)) } }
        default:
            return nil
        }
        let made = HVACFeaturePrint(revision: revision, values: values)
        return made.isUsable ? made : nil
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}
