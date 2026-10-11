import Foundation

/// Task 52: the numbers of the look. Task 57 set them again at a temperature of 50, measured on the
/// Mac (spike-mobileclip-dataset-report.md, task-57-report.md) on two sets: the owner's 77 candidate
/// pictures of two buildings (15 vents against 58 junk) and the synthetic set (35 pictures, 63
/// vents against 136 look-alikes boxed by eye, cropped at the app's margin of 0.6).
/// AUC of the shipped lists: 30 prompts at 100, 0.972 on the 77 (office 0.913) and 0.950 on the
/// synthetic set; 30 prompts at 50, 0.983 (office 0.935) and 0.955; the 34 prompts of task 57 at
/// 50, 0.984 (office 0.929) and 0.946. (The 0.99 once quoted here was the first spike's 17 prompts.)
public enum HVACPictureLookScoreConstants {
    /// Task 57: 50, not CLIP's own 100. The only change better on both sets; at 100 a look is
    /// mostly 0 or 1, at 50 the looks spread (framed pictures up to 0.31, the junk median 0.13).
    public static let temperature: Double = 50
    /// Measured: up to 25 for and 25 against.
    public static let points = 25
    /// One mapping with this look as its zero: points against below it, points for above it.
    /// Measured at 50: where vents and junk separate best, the largest mean over the two sets of
    /// the share of vents at or above it minus the share of junk at or above it (0.95 and 0.76).
    public static let lookForNoPoints: Double = 0.55
    /// Measured at 50: all points for at the vent median, the mean of the two sets' medians
    /// (0.907 on the 77, 0.954 synthetic). The lowest vent of the 77 had 0.57.
    public static let lookForAllPointsFor: Double = 0.93
    /// Measured at 50: all points against at the junk median, the mean of the two sets' medians
    /// (0.126 on the 77, 0.247 synthetic). The framed pictures of the 77 had 0.31 or less.
    public static let lookForAllPointsAgainst: Double = 0.19
}

/// Which side a prompt speaks for.
public enum HVACLookPromptClass: String, Codable, Sendable {
    case vent, notAVent
}

/// One text prompt with MobileCLIP's text vector of it, made on the Mac (Scripts/MobileCLIPPrompts).
public struct HVACLookPrompt: Codable, Equatable, Sendable {
    public var text: String
    public var promptClass: HVACLookPromptClass
    public var vector: [Float]

    public init(text: String, promptClass: HVACLookPromptClass, vector: [Float]) {
        self.text = text
        self.promptClass = promptClass
        self.vector = vector
    }

    private enum CodingKeys: String, CodingKey {
        case text, promptClass = "class", vector
    }
}

/// The app's resource MobileCLIPPrompts.json. `revision` names the text model the vectors were
/// made with; the image model in the app is its pair.
public struct HVACLookPrompts: Codable, Equatable, Sendable {
    public var model: String
    public var revision: String
    public var prompts: [HVACLookPrompt]

    public init(model: String, revision: String, prompts: [HVACLookPrompt]) {
        self.model = model
        self.revision = revision
        self.prompts = prompts
    }

    public static func decode(from data: Data) throws -> HVACLookPrompts {
        try JSONDecoder().decode(HVACLookPrompts.self, from: data)
    }
}

/// How much a candidate's picture looks like an air vent to MobileCLIP, 0 to 1 (the look), and the
/// points it gives. The app gives the picture's 512 numbers; this needs no image code.
public enum HVACPictureLookScore {
    /// The cosine of the picture with every prompt, a softmax at `temperature` as CLIP does, and
    /// the shares of the vent prompts summed. Nil when the numbers cannot be compared, or when the
    /// prompts do not have both classes.
    public static func ventLook(embedding: [Float], prompts: HVACLookPrompts) -> Double? {
        let all = prompts.prompts
        guard !embedding.isEmpty, all.contains(where: { $0.promptClass == .vent }), all.contains(where: { $0.promptClass == .notAVent }),
              let picture = unit(embedding) else { return nil }
        var logits: [Double] = []
        for prompt in all {
            guard prompt.vector.count == picture.count, let text = unit(prompt.vector) else { return nil }
            let cosine = zip(picture, text).reduce(0) { $0 + $1.0 * $1.1 }
            logits.append(HVACPictureLookScoreConstants.temperature * cosine)
        }
        // The largest is taken off first, so the exponentials never overflow.
        guard let largest = logits.max() else { return nil }
        let weights = logits.map { exp($0 - largest) }
        let total = weights.reduce(0, +)
        let vent = zip(all, weights).filter { $0.0.promptClass == .vent }.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return nil }
        return min(1, max(0, vent / total))
    }

    /// None at `lookForNoPoints`; straight up to `points` for at `lookForAllPointsFor`, and straight
    /// down to `points` against at `lookForAllPointsAgainst`. Rounded half away from zero, as the
    /// scorer rounds.
    public static func points(_ look: Double?) -> Int {
        guard let look, look.isFinite else { return 0 }
        let constants = HVACPictureLookScoreConstants.self
        let full = Double(constants.points)
        if look >= constants.lookForNoPoints {
            return Int((share(look, from: constants.lookForNoPoints, to: constants.lookForAllPointsFor) * full).rounded())
        }
        return -Int((share(look, from: constants.lookForNoPoints, to: constants.lookForAllPointsAgainst) * full).rounded())
    }

    /// 0 at `from`, 1 at `to`, straight in between, in either direction.
    private static func share(_ value: Double, from: Double, to: Double) -> Double {
        min(max((value - from) / (to - from), 0), 1)
    }

    private static func unit(_ values: [Float]) -> [Double]? {
        let numbers = values.map(Double.init)
        guard numbers.allSatisfy(\.isFinite) else { return nil }
        let length = numbers.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length > 0, length.isFinite else { return nil }
        return numbers.map { $0 / length }
    }
}
