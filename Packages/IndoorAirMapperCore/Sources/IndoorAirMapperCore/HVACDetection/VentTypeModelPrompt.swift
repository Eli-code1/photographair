import Foundation

/// The text given to the Apple Intelligence language model. Kept here, as plain strings, so it is
/// tested and versioned with the rules it builds on, and so the app target holds only the call.
public enum VentTypeModelPrompt {
    /// Allowed answers, spelled exactly as the raw values the sanitizer parses.
    public static let typeNames = HVACType.allCases.map(\.rawValue)
    public static let likelihoodNames = VentLikelihood.allCases.map(\.rawValue)
    public static let confidenceNames = ["low", "medium", "high"]

    public static let instructions = """
        You help researchers label air vents in rooms. Software found a rectangle in a camera image. \
        You get a text description of it and a starting guess from simple rules. You cannot see the image.
        Decide two things. First, is it an air vent at all: likelyVent, unsure, or unlikelyVent. \
        Most rectangles found this way are windows, pictures, screens, lights, doors, or furniture. \
        Second, the vent type: supply, returnAir, exhaust, or unknown.
        Supply and return grilles can look identical. Do not choose between them without clear evidence, \
        such as a square or slot diffuser shape on the ceiling.
        unknown is the right answer when the evidence is thin, mixed, or missing. \
        A wrong confident answer is worse than unknown.
        You may disagree with the starting guess. If the starting guess is unknown, keep unknown \
        unless the image labels or text give clear new evidence. Vents on the floor or on furniture are rare in these buildings.
        Write the reason as one or two short plain sentences. Never give a percentage, a probability, or a score.
        """

    public static func prompt(for features: VentFeatureSummary, rulesResult: VentTypeSuggestion) -> String {
        """
        Rectangle:
        \(features.promptDescription)

        Starting guess from rules: type \(rulesResult.suggestedType.rawValue), \(rulesResult.likelihood.rawValue), \
        confidence \(rulesResult.confidence.rawValue). Rule reason: \(rulesResult.reason)
        """
    }
}
