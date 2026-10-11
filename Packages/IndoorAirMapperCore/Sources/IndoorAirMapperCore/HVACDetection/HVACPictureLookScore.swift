import Foundation

/// Task 52: the numbers of the look, from the measurement on the Mac (spike-mobileclip-report.md,
/// 77 candidate pictures of two buildings, 15 vents). MobileCLIP-S2 with the vent prompts summed
/// had an AUC of 0.99 against 0.87 for the points before; added at up to 25 for and 25 against it
/// put every vent in its room's first 8.
public enum HVACPictureLookScoreConstants {
    /// CLIP's own scale of the cosines before the softmax (its learned logit scale is 100).
    public static let temperature: Double = 100
    /// Measured: up to 25 for and 25 against.
    public static let points = 25
    /// One mapping with this look as its zero: points against below it, points for above it.
    public static let lookForNoPoints: Double = 0.3
    /// Measured: all points for at 0.7 and above. All 15 vents of the spike had 0.96 or more.
    public static let lookForAllPointsFor: Double = 0.7
    /// Measured: all points against at 0.05 and below. The framed pictures had 0.06 or less, the
    /// median of the junk was 0.11.
    public static let lookForAllPointsAgainst: Double = 0.05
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
