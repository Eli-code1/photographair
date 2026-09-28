import Foundation

/// The seam the app implements with Apple's on-device language model. The package never imports FoundationModels.
///
/// An implementation gives the model `SamplerPlacementPrompt.instructions` as its instructions and `facts.text` as
/// the prompt (or `SamplerPlacementPrompt.prompt(for:)` as one string), and returns what the model chose. The answer
/// is untrusted: `SamplerPlacementAdvisor` sanitizes it before anyone sees it.
public protocol PlacementReasoner: Sendable {
    func choosePlacement(for facts: PlacementRoomFacts) async throws -> PlacementReasonerAnswer
}

/// Why a reasoner gave no answer. The app maps the language model framework's errors to these, so the package can
/// react (a too-long request is retried with fewer candidates) and show a plain reason.
public enum PlacementReasonerError: Error, Equatable, Sendable, CaseIterable {
    case systemTooOld
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case contextTooLong
    case guardrailViolation
    case refusal
    case cancelled
    case timedOut
    case busy
    case unreadableAnswer
    case unsupportedLanguage
    case failed

    /// True when the model cannot be used at all right now, as opposed to failing on this request.
    public var meansUnavailable: Bool {
        switch self {
        case .systemTooOld, .deviceNotEligible, .appleIntelligenceNotEnabled, .modelNotReady: return true
        case .contextTooLong, .guardrailViolation, .refusal, .cancelled, .timedOut, .busy, .unreadableAnswer, .unsupportedLanguage, .failed: return false
        }
    }

    public var plainReason: String {
        switch self {
        case .systemTooOld: return "This iPad's system is older than iPadOS 26, which the on-device model needs."
        case .deviceNotEligible: return "This iPad does not support Apple Intelligence."
        case .appleIntelligenceNotEnabled: return "Apple Intelligence is turned off in Settings."
        case .modelNotReady: return "The on-device model is not ready yet. It may still be downloading."
        case .contextTooLong: return "The room facts were too long for the on-device model, even with fewer candidate spots."
        case .guardrailViolation: return "The on-device model declined the request because of its safety rules."
        case .refusal: return "The on-device model refused to answer."
        case .cancelled: return "The request was cancelled."
        case .timedOut: return "The on-device model took too long to answer."
        case .busy: return "The on-device model is busy. Try again in a moment."
        case .unreadableAnswer: return "The on-device model gave an answer that could not be read."
        case .unsupportedLanguage: return "The on-device model does not support the language set on this iPad."
        case .failed: return "The on-device model returned an error."
        }
    }
}

/// The model's raw answer: up to three candidate ids in order, a short reason for each, and one overall sentence.
public struct PlacementReasonerAnswer: Codable, Equatable, Sendable {
    public struct Choice: Codable, Equatable, Sendable {
        public var candidateID: String
        public var reason: String

        public init(candidateID: String, reason: String) {
            self.candidateID = candidateID
            self.reason = reason
        }
    }

    public var choices: [Choice]
    public var overall: String

    public init(choices: [Choice], overall: String) {
        self.choices = choices
        self.overall = overall
    }
}

/// The task given to the language model. It states the goal and the answer format only. It contains no placement
/// guidance (no distances, heights, or rules), so the choice rests on the measured facts and the model alone.
public enum SamplerPlacementPrompt {
    public static let instructions = """
    You help a researcher decide where to put an air sampler in a room. The sampler collects airborne particles. \
    The goal is to choose where it should sit to best sample the air that the people in this room breathe.
    You receive facts measured from a scan of the room and a list of candidate spots, each with an id such as C1. \
    Use only these facts. Do not add measurements or room features that are not listed. A value marked "not measured" is unknown.
    Choose up to three candidate ids, first choice first. For each, give one short reason in plain language, based on the facts. \
    Then give one sentence about the choice as a whole. If the facts do not let you choose any candidate, choose none and say why in that sentence.
    """

    public static func prompt(for facts: PlacementRoomFacts) -> String {
        instructions + "\n\n" + facts.text
    }
}
