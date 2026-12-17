import Foundation

/// Every user-facing string of the vent type suggestion feature.
public enum VentSuggestionText {
    public static let settingsToggle = "Suggest vent types"
    /// True for the layers this build uses: Vision requests and the Apple Intelligence language
    /// model (`FoundationModels.SystemLanguageModel`) both run on the device. The pictures go to the lab
    /// only after a person checks them (SyncPeople).
    public static let settingsFooter = "Suggestions are made on this iPad. Room pictures upload to LabKey only after you approve them."
    public static let statusRowTitle = "Vent type suggestions"
    public static let mayNotBeVent = "This may not be a vent."
    /// Offered inside the confirm sheet next to Save when the suggestion says it may not be a vent. Audit ANNO-12: the
    /// same name as the answer in the lists, one name for one answer.
    public static let rejectCandidate = HVACCandidateText.notAVentButton
    public static let loading = "Working out a suggestion..."
    public static let noReasonGiven = "The suggestion came with no reason."
    public static let diagnosticsTitle = "Vent suggestion test"

    public static func sourceLabel(_ source: VentSuggestionSource) -> String {
        switch source {
        case .appleIntelligence: return "Suggestion from Apple Intelligence on this iPad. Check before saving."
        case .rules: return "Suggestion from built-in rules. Check before saving."
        }
    }

    public static func suggestedType(_ type: HVACType) -> String {
        "Suggested type: \(typeTitle(type))"
    }

    /// Task 61: said instead of "Suggested type: Unknown HVAC", which read like a type.
    public static let cannotTellType = "Choose the type below: the iPad can't tell it from what it saw."

    /// The first line of a suggestion: the type, or plainly that the app cannot tell it.
    public static func headline(for suggestion: VentTypeSuggestion) -> String {
        suggestion.suggestedType == .unknown ? cannotTellType : suggestedType(suggestion.suggestedType)
    }

    /// The titles of the confirm sheet's type picker, so the suggestion reads like the choice it pre-selects.
    public static func typeTitle(_ type: HVACType) -> String {
        HVACCandidateText.typeChoices.first { $0.value == type }?.title ?? AppWords.notSure
    }

    /// Spec §31: a level, never a number.
    public static func confidence(_ level: HVACConfidenceLevel) -> String {
        "Suggestion confidence: \(level.rawValue)"
    }

    public static func availability(_ availability: VentSuggestionAvailability) -> String {
        switch availability {
        case .available: return "Available"
        case .deviceNotEligible: return "This iPad doesn't support Apple Intelligence, so suggestions use built-in rules."
        case .appleIntelligenceNotEnabled: return "Apple Intelligence is switched off in Settings, so suggestions use built-in rules."
        case .modelNotReady: return "Apple Intelligence is still getting ready, so suggestions use built-in rules for now."
        case .systemTooOld: return "Apple Intelligence needs iPadOS 26 or later, so suggestions use built-in rules."
        case .turnedOff: return "Off"
        }
    }

    /// Reasons of the rule layer. One or two plain sentences, no numbers.
    public enum Reason {
        public static let squareDiffuser = "A square shape on the ceiling with a grille texture usually is a square ceiling diffuser, which supplies air."
        public static let squareDiffuserNoTexture = "A square shape on the ceiling of this size often is a square ceiling diffuser, which supplies air. Ceiling tiles and light panels look similar."
        public static let linearSlot = "A long narrow strip on the ceiling may be a linear slot diffuser, which supplies air. Strip lights look similar."
        public static let largeGrille = "A large plain grille is often a return. Supply and return grilles can look the same."
        public static let smallGrille = "A small grille high up is often an exhaust. Smoke detectors and speakers look similar."
        public static let floorOrFurniture = "Rectangles on the floor or on furniture are often something other than a vent."
        public static let floorWithGrille = "This has a grille but sits on the floor or on furniture, so check that it's a vent."
        public static let notEnoughEvidence = "The iPad saw too little to suggest a type."
        /// Audit VENT-8.
        public static let floorRegister = "A register in the floor usually supplies air."
        public static let signWords = "a sign"

        /// Task 60: the trained vent detector's label.
        public static func detectorDiffuser(_ shape: HVACCandidateShape) -> String {
            "The vent detector saw \(VentFeatureSummary.shapeWords(shape)) here, which supplies air."
        }

        public static func detectorFloorRegister(_ shape: HVACCandidateShape) -> String {
            "The vent detector saw \(VentFeatureSummary.shapeWords(shape)) on the floor. A register there usually supplies air."
        }

        public static func detectorGrille(_ shape: HVACCandidateShape) -> String {
            "The vent detector saw \(VentFeatureSummary.shapeWords(shape)) here, which often is a return. Supply and return grilles can look the same."
        }

        public static let detectorFan = "The vent detector saw a bathroom fan here, which exhausts air."

        public static func looksLike(_ thing: String) -> String {
            let phrase = thing.hasPrefix("a ") ? thing : "\(article(for: thing)) \(thing)"
            return "The image looks like \(phrase), not a vent."
        }

        public static func nearbySameType(_ type: HVACType) -> String {
            let words = VentFeatureSummary.typeWords(type)
            return "\(article(for: words).capitalized) \(words) vent is already saved nearby."
        }

        private static func article(for thing: String) -> String {
            "aeiou".contains(thing.first?.lowercased().first ?? "x") ? "an" : "a"
        }
    }
}

/// Why Apple Intelligence can or cannot be used, as the System Status row and the Settings screen
/// report it. `systemTooOld` is this app's own case: the app runs on iPadOS 18, where the
/// framework does not exist at all.
public enum VentSuggestionAvailability: String, Equatable, Sendable, CaseIterable {
    case available, deviceNotEligible, appleIntelligenceNotEnabled, modelNotReady, systemTooOld, turnedOff
}
