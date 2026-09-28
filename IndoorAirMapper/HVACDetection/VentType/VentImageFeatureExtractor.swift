import Foundation
import IndoorAirMapperCore
import os
import Vision

/// Mapping from Vision's classification confidence to the words the rest of the feature uses.
/// Starting points: Vision spreads small confidences over hundreds of classes for any image, so
/// anything under the weak threshold is noise and is dropped.
enum VentImageFeatureConstants {
    static let strongLabelConfidence: Float = 0.60
    static let moderateLabelConfidence: Float = 0.30
    static let weakLabelConfidence: Float = 0.10
}

/// What Vision saw in one candidate thumbnail, as text only.
struct VentImageFeatures: Equatable, Sendable {
    var labels: [VentFeatureSummary.ImageLabel]
    var recognizedText: [String]

    static let empty = VentImageFeatures(labels: [], recognizedText: [])
}

/// Runs Vision classification and text recognition on a candidate thumbnail, on the device. The
/// image is only read, never kept or written anywhere.
enum VentImageFeatureExtractor {
    private static let hasLoggedFailure = OSAllocatedUnfairLock(initialState: false)

    /// Off the main actor: Vision requests block their thread for tens of milliseconds.
    static func features(fromJPEG data: Data) async -> VentImageFeatures {
        await Task.detached(priority: .utility) { extract(data) }.value
    }

    private static func extract(_ data: Data) -> VentImageFeatures {
        let handler = VNImageRequestHandler(data: data, options: [:])
        let classify = VNClassifyImageRequest()
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        // Signs like "EXIT" are short words; correction toward dictionary words only hurts here.
        text.usesLanguageCorrection = false
        do {
            try handler.perform([classify, text])
        } catch {
            logFailureOnce(error)
            return .empty
        }
        let labels = (classify.results ?? [])
            .filter { $0.confidence >= VentImageFeatureConstants.weakLabelConfidence }
            .sorted { $0.confidence > $1.confidence }
            .prefix(VentTypeRuleConstants.maximumImageLabels)
            .map { VentFeatureSummary.ImageLabel(name: $0.identifier, strength: strength(for: $0.confidence)) }
        let strings = (text.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .prefix(VentTypeRuleConstants.maximumRecognizedTexts)
        return VentImageFeatures(labels: Array(labels), recognizedText: Array(strings))
    }

    private static func strength(for confidence: Float) -> VentFeatureSummary.ImageLabel.Strength {
        if confidence >= VentImageFeatureConstants.strongLabelConfidence { return .strong }
        if confidence >= VentImageFeatureConstants.moderateLabelConfidence { return .moderate }
        return .weak
    }

    /// Once per launch: a device without the Neural Engine path fails every call the same way.
    private static func logFailureOnce(_ error: any Error) {
        let isFirst = hasLoggedFailure.withLock { logged in
            defer { logged = true }
            return !logged
        }
        guard isFirst else { return }
        AppLog.hvac.error("Vent image features could not be read: \(String(describing: error), privacy: .public)")
    }
}
