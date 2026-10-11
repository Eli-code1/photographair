import Foundation

/// Who answers a vent type suggestion.
public enum VentSuggester: String, Equatable, Sendable {
    case languageModel, rules
}

/// Task 61: the on-device language model is asked only while no camera of a room runs.
///
/// While the camera of a room runs, ARKit computes depth and classifies its mesh on the same
/// Neural Engine and GPU that the model uses. On the owner's iPad the camera delivered no frames
/// for 3 or 6 s each time a confirm sheet asked the model, and ARKit started its tracking again
/// (task 61 report). The rules answer at once, from the stored picture and the stored facts of
/// the candidate, with no live camera frame. Little is lost: under `VentSuggestionSanitizer.guarded`
/// the model can never name a type the rules did not name, only be less sure than they are.
public enum VentSuggestionRouting {
    public static func suggester(availability: VentSuggestionAvailability, cameraRunsInARoom: Bool) -> VentSuggester {
        availability == .available && !cameraRunsInARoom ? .languageModel : .rules
    }

    /// The flight recorder's line when a suggestion is asked for.
    public static func askedLine(candidateID: UUID, suggester: VentSuggester, availability: VentSuggestionAvailability, cameraRunsInARoom: Bool) -> String {
        "suggestion asked candidate=\(shortID(candidateID)) by=\(suggester.rawValue) availability=\(availability.rawValue) cameraRunsInARoom=\(cameraRunsInARoom)"
    }

    /// The flight recorder's line when the suggestion is there.
    public static func answeredLine(candidateID: UUID, suggestion: VentTypeSuggestion, seconds: Double) -> String {
        "suggestion answered candidate=\(shortID(candidateID)) type=\(suggestion.suggestedType.rawValue) "
            + "likelihood=\(suggestion.likelihood.rawValue) source=\(suggestion.source.rawValue) seconds=\(String(format: "%.2f", seconds))"
    }

    private static func shortID(_ id: UUID) -> String {
        String(id.uuidString.prefix(8))
    }
}
