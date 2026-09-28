import Foundation

/// Whether a candidate rectangle is an air vent at all. Most rectangles the detector finds are
/// windows, pictures, screens, or furniture (the owner's first real scans had 18, none of them a
/// vent), so this question matters as much as the type.
public enum VentLikelihood: String, Codable, Sendable, CaseIterable {
    case likelyVent, unsure, unlikelyVent
}

/// Which layer produced a suggestion. Only software that runs on the iPad, free to the user, is a
/// source. Another implementation of `VentTypeSuggesting` would add its own case here.
public enum VentSuggestionSource: String, Codable, Sendable, CaseIterable {
    case rules, appleIntelligence
}

/// A suggestion a person confirms or changes, never a fact the app asserts (spec §4, §35).
public struct VentTypeSuggestion: Codable, Equatable, Sendable {
    public var suggestedType: HVACType
    public var likelihood: VentLikelihood
    /// Confidence in the type, as a level only (spec §31).
    public var confidence: HVACConfidenceLevel
    /// One or two plain sentences, with no number that could be read as a probability.
    public var reason: String
    public var source: VentSuggestionSource

    public init(suggestedType: HVACType, likelihood: VentLikelihood, confidence: HVACConfidenceLevel, reason: String, source: VentSuggestionSource) {
        self.suggestedType = suggestedType
        self.likelihood = likelihood
        self.confidence = confidence
        self.reason = reason
        self.source = source
    }
}

/// One way to suggest a vent type. Implementations never throw: on any failure they return the
/// rules result, so an experimental layer can never block confirming a vent (spec §135).
public protocol VentTypeSuggesting: Sendable {
    func suggest(for features: VentFeatureSummary) async -> VentTypeSuggestion
}

/// What is stored with a confirmed vent about the suggestion shown when it was confirmed. The
/// reason text is not stored: it is model output, not data.
public struct VentTypeSuggestionRecord: Codable, Hashable, Sendable {
    public var suggestedType: HVACType
    public var likelihood: VentLikelihood
    public var confidence: HVACConfidenceLevel
    public var source: VentSuggestionSource
    /// True when the person kept the suggested type.
    public var acceptedByUser: Bool
    public var suggestedAt: Date

    public init(suggestedType: HVACType, likelihood: VentLikelihood, confidence: HVACConfidenceLevel, source: VentSuggestionSource, acceptedByUser: Bool, suggestedAt: Date) {
        self.suggestedType = suggestedType
        self.likelihood = likelihood
        self.confidence = confidence
        self.source = source
        self.acceptedByUser = acceptedByUser
        self.suggestedAt = suggestedAt
    }

    /// `acceptedByUser` is derived from the type the person saved, so it can never disagree with it.
    public init(suggestion: VentTypeSuggestion, chosenType: HVACType, suggestedAt: Date) {
        self.init(
            suggestedType: suggestion.suggestedType,
            likelihood: suggestion.likelihood,
            confidence: suggestion.confidence,
            source: suggestion.source,
            acceptedByUser: suggestion.suggestedType == chosenType,
            suggestedAt: suggestedAt
        )
    }

    /// How the saved type was decided. Keeping a suggested `unknown` is not a classification by
    /// software, so it counts as the person's own choice.
    public var classificationMethod: ClassificationMethod {
        acceptedByUser && suggestedType != .unknown ? .aiSuggestedUserConfirmed : .userConfirmed
    }
}
