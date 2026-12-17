import Foundation

/// What the review's "Suggest a Spot" panel shows, decided here so the view only displays it.
extension PlacementGuidanceResult {
    /// True when the advisor said no vents are marked, so the panel offers to mark one.
    public var noVentsMarked: Bool {
        notKnown.contains(PlacementGuidanceAdvisor.noVentsSentence)
    }

    /// Design batch C (review D, J25): the panel's one line about the vents, only when one is
    /// missing. What else the room lacked stays in "Why here?", principle by principle.
    public var ventLine: String? {
        if noVentsMarked { return "Mark the vents for better spots." }
        // Audit H14: a type or a direction the spots had to assume is asked for too.
        let typeMissing = notKnown.contains(PlacementGuidanceAdvisor.noSupplySentence) || notKnown.contains(PlacementGuidanceAdvisor.noReturnSentence)
            || notKnown.contains { $0.hasPrefix("The type of ") && $0.contains("isn't set, so the suggestion takes it as a supply blowing") }
        let directionMissing = notKnown.contains { $0.hasPrefix("Which way ") && $0.contains("blows isn't set, so the suggestion takes it as blowing") }
        switch (typeMissing, directionMissing) {
        case (true, true): return "Set the vent types and which way the air blows for better spots."
        case (true, false): return "Set the vent types for better spots."
        case (false, true): return "Set which way the air blows for better spots."
        case (false, false): return nil
        }
    }
}

extension PlacementPrincipleMark {
    /// The mark as a word. It is always shown with `symbolName`, never as a color alone.
    public var word: String {
        switch self {
        case .fits: return "Fits"
        case .weak: return "Weak"
        case .notSuggested: return "Not suggested"
        case .notKnown: return "Not known"
        }
    }

    /// An SF Symbol name, a different shape for each mark.
    public var symbolName: String {
        switch self {
        case .fits: return "checkmark.circle"
        case .weak: return "exclamationmark.triangle"
        case .notSuggested: return "xmark.octagon"
        case .notKnown: return "questionmark.circle"
        }
    }
}

extension PlacementGuidanceSuggestion {
    /// What "Why here?" says before the list of principles: the rules relaxed to find any spot,
    /// then each weakness with its measured sentence, so the drawbacks are never hidden in the list.
    public var whyHereLead: [String] {
        let relaxed = relaxedPrinciples.map { "To find any spot, the suggestion relaxed the rule about \(PlacementGuidanceText.shortName($0))." }
        let weak = whyHere.filter { $0.mark == .weak }.map { "Weak on \(PlacementGuidanceText.shortName($0.principle)): \($0.sentence)" }
        return relaxed + weak
    }
}
