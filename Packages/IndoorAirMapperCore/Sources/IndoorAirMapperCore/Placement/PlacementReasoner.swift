import Foundation

/// The seam the app implements with Apple's on-device language model. The package never imports FoundationModels.
///
/// An implementation gives the model `SamplerPlacementPrompt.instructions` as its instructions and `facts.text` as
/// the prompt (or `SamplerPlacementPrompt.prompt(for:)` as one string), and returns what the model chose. The answer
/// is untrusted: `SamplerPlacementAdvisor` sanitizes it before anyone sees it.
public protocol PlacementReasoner: Sendable {
    func choosePlacement(for facts: PlacementRoomFacts) async throws -> PlacementReasonerAnswer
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
