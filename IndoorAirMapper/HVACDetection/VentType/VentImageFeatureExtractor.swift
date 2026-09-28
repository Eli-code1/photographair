import CoreGraphics
import Foundation
import ImageIO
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
    /// The crop around a candidate is widened by this fraction of its size on each side, so a
    /// grille's frame and a window's sash stay in view.
    static let cropMarginFraction: CGFloat = 0.10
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

    /// For a candidate thumbnail, which is a whole camera frame: Vision reads only the detected
    /// rectangle (plus a margin), turned upright. Labels of the whole frame would describe the
    /// room, not the candidate. `normalizedCorners` are top left, top right, bottom right, bottom
    /// left, 0...1 with the origin at the top left of the stored image.
    static func features(fromJPEG data: Data, normalizedCorners: [CGPoint], displayRotationDegrees: Double) async -> VentImageFeatures {
        await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let crop = cropped(image, to: normalizedCorners) else { return extract(data) }
            let handler = VNImageRequestHandler(cgImage: crop, orientation: orientation(forDisplayRotation: displayRotationDegrees), options: [:])
            return extract(with: handler)
        }.value
    }

    private static func cropped(_ image: CGImage, to corners: [CGPoint]) -> CGImage? {
        guard corners.count == 4, corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let xs = corners.map { $0.x * width }
        let ys = corners.map { $0.y * height }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(), maxX > minX, maxY > minY else { return nil }
        let marginX = (maxX - minX) * VentImageFeatureConstants.cropMarginFraction
        let marginY = (maxY - minY) * VentImageFeatureConstants.cropMarginFraction
        let rect = CGRect(x: minX - marginX, y: minY - marginY, width: maxX - minX + 2 * marginX, height: maxY - minY + 2 * marginY)
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
            .integral
        guard !rect.isNull, rect.width >= 8, rect.height >= 8 else { return nil }
        return image.cropping(to: rect)
    }

    /// The thumbnail is shown turned clockwise by `displayRotationDegrees`; Vision is told the
    /// same, so text such as "EXIT" is read upright.
    private static func orientation(forDisplayRotation degrees: Double) -> CGImagePropertyOrientation {
        switch Int((degrees.truncatingRemainder(dividingBy: 360) + 360).rounded()) % 360 {
        case 90: return .right
        case 180: return .down
        case 270: return .left
        default: return .up
        }
    }

    private static func extract(_ data: Data) -> VentImageFeatures {
        extract(with: VNImageRequestHandler(data: data, options: [:]))
    }

    private static func extract(with handler: VNImageRequestHandler) -> VentImageFeatures {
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
