import Foundation

/// Every threshold of the rule layer. All values are starting points picked from common North
/// American commercial HVAC hardware and the owner's first scans, not fitted to labelled data: they
/// must be revisited once confirmed vents from real rooms exist.
public enum VentTypeRuleConstants {
    /// Square ceiling diffusers are usually 0.3 to 0.6 m (12 to 24 inch) faces; 0.70 leaves room
    /// for the measurement error of a projected Vision rectangle.
    public static let squareDiffuserSideRangeMeters: ClosedRange<Double> = 0.30...0.70
    /// Long side over short side. A projected square rarely measures exactly 1.
    public static let squareAspectRange: ClosedRange<Double> = 0.80...1.25
    /// Linear slot diffusers are long strips, typically several times longer than wide.
    public static let linearMinimumAspectRatio = 3.0
    /// A return grille is often the largest opening in the room: either side 0.5 m or more.
    public static let largeGrilleMinimumSideMeters = 0.50
    /// Bathroom and janitor exhaust grilles are small: both sides under 0.30 m.
    public static let smallGrilleMaximumSideMeters = 0.30
    /// Same threshold as the scorer's grille factor (`HVACCandidateScorer`), so "strong" means
    /// the same thing on both screens.
    public static let strongGrilleScore = 0.50
    public static let moderateGrilleScore = 0.25
    /// A saved vent of the same type this close is weak supporting evidence: rooms usually repeat
    /// one diffuser model on one ceiling grid.
    public static let nearbySameTypeRadiusMeters = 3.0
    /// Only vents this close are described at all; farther ones say nothing about this candidate.
    public static let nearbyVentListRadiusMeters = 10.0
    public static let maximumNearbyVents = 3
    public static let maximumImageLabels = 8
    public static let maximumRecognizedTexts = 5
    public static let maximumRecognizedTextLength = 40
    /// Allowance for floating point when a measured ratio sits exactly on a bound.
    static let boundaryTolerance = 1e-9

    /// Words in a Vision classification identifier (split at "_") that name something that is not
    /// a vent (spec §28). The identifiers were read from `VNClassifyImageRequest` on macOS 26: for
    /// example "window", "frame", "painting", "computer_monitor", "television", "light_bulb",
    /// "door", "whiteboard", "clock", "street_sign". A few extra words ("poster", "screen") cover
    /// taxonomy revisions. There is no "vent" identifier, so labels can only argue against a vent.
    public static let notAVentLabelWords: Set<String> = [
        "window", "frame", "painting", "poster", "picture", "monitor", "screen", "screenshot",
        "television", "tv", "display", "light", "lamp", "bulb", "chandelier", "spotlight",
        "door", "whiteboard", "blackboard", "flipchart", "clock", "sign", "curtain", "mirror",
    ]
    /// Text that marks a sign or a door rather than a vent.
    public static let notAVentTextWords: Set<String> = ["exit", "salida", "push", "pull"]
    /// A louvered face (angled blades) points to a supply or an outdoor air intake, not a plain return.
    public static let louverLabelWords: Set<String> = ["louver", "louvre", "louvers", "louvres"]
}

/// Layer 1, always available: judges the feature summary by fixed rules. Never more than medium
/// confidence, because geometry and texture alone cannot tell a supply from a return.
public struct RuleBasedVentTypeSuggester: VentTypeSuggesting {
    public init() {}

    public func suggest(for features: VentFeatureSummary) async -> VentTypeSuggestion {
        suggestion(for: features)
    }

    /// The same result, synchronously, for callers that need the rules result as a fallback.
    public func suggestion(for features: VentFeatureSummary) -> VentTypeSuggestion {
        raisedByNearbyVents(VentTypeRules.baseSuggestion(for: features), features: features)
    }

    /// A saved vent of the same type within 3 m may lift low to medium, never to high.
    private func raisedByNearbyVents(_ suggestion: VentTypeSuggestion, features: VentFeatureSummary) -> VentTypeSuggestion {
        guard suggestion.suggestedType != .unknown, suggestion.confidence == .low else { return suggestion }
        let hasMatch = features.otherVents.contains {
            $0.type == suggestion.suggestedType && $0.distanceMeters <= VentTypeRuleConstants.nearbySameTypeRadiusMeters
        }
        guard hasMatch else { return suggestion }
        var raised = suggestion
        raised.confidence = .medium
        raised.reason += " " + VentSuggestionText.Reason.nearbySameType(suggestion.suggestedType)
        return raised
    }
}

enum VentTypeRules {
    private typealias Constants = VentTypeRuleConstants
    private typealias Reason = VentSuggestionText.Reason

    static func baseSuggestion(for features: VentFeatureSummary) -> VentTypeSuggestion {
        if let other = notAVentEvidence(features) {
            return make(.unknown, .unlikelyVent, .low, Reason.looksLike(other))
        }
        if let detected = detectorSuggestion(features) { return detected }
        let grille = grilleStrength(features.grilleScore)
        switch features.surfaceContext {
        case .floor, .furnitureHeightSurface:
            // Audit VENT-8: what the vent model saw on the floor is a register, not unlikely (its one class since
            // build 93 gives no label for `detectorSuggestion`). Said without naming how it was found.
            if features.surfaceContext == .floor, features.seenByVentModel {
                return make(.supply, .unsure, .low, Reason.floorRegister)
            }
            // Floor registers exist but are rare in the buildings this app is used in; a desk or
            // shelf top is far more common.
            if grille == .strong { return make(.unknown, .unsure, .low, Reason.floorWithGrille) }
            return make(.unknown, .unlikelyVent, .low, Reason.floorOrFurniture)
        case .ceiling, .upperWall, .lowerWall, .unknown:
            break
        }
        guard let width = features.widthMeters, let height = features.heightMeters,
              let aspect = aspectRatio(width: width, height: height) else {
            return make(.unknown, .unsure, .low, Reason.notEnoughEvidence)
        }
        let longSide = max(width, height)
        let shortSide = min(width, height)
        let tolerance = Constants.boundaryTolerance
        let isCeiling = features.surfaceContext == .ceiling

        let squareSides = Constants.squareDiffuserSideRangeMeters
        if isCeiling, aspect <= Constants.squareAspectRange.upperBound + tolerance,
           shortSide >= squareSides.lowerBound - tolerance, longSide <= squareSides.upperBound + tolerance {
            // Ceiling tiles and flat light panels share this size, so without grille texture the
            // type stays a guess even though a diffuser is the most common vent of this shape.
            let hasTexture = grille == .strong || grille == .moderate
            return make(.supply, hasTexture ? .likelyVent : .unsure, .medium, hasTexture ? Reason.squareDiffuser : Reason.squareDiffuserNoTexture)
        }
        if isCeiling, aspect >= Constants.linearMinimumAspectRatio - tolerance {
            // Strip lights have the same outline; a strong grille is what separates the two.
            let isStrong = grille == .strong
            return make(.supply, isStrong ? .likelyVent : .unsure, isStrong ? .medium : .low, Reason.linearSlot)
        }
        let onWallOrCeiling = isCeiling || features.surfaceContext == .upperWall || features.surfaceContext == .lowerWall
        if onWallOrCeiling, longSide >= Constants.largeGrilleMinimumSideMeters - tolerance, grille == .strong, !hasLouverLabel(features) {
            return make(.returnAir, .likelyVent, .low, Reason.largeGrille)
        }
        if isCeiling || features.surfaceContext == .upperWall, longSide < Constants.smallGrilleMaximumSideMeters {
            // Smoke detectors, speakers, and sensors are small ceiling squares too.
            return make(.exhaust, grille == .strong ? .likelyVent : .unsure, .low, Reason.smallGrille)
        }
        return make(.unknown, .unsure, .low, Reason.notEnoughEvidence)
    }

    /// Task 60: the trained detector's label, where the rules above only had the rectangle's
    /// sides to go by. Square, round, and slot are diffusers, which supply air; a floor register
    /// or a wall grille goes by the surface it is on (on the floor a register that supplies, on a
    /// wall or the ceiling a return), and by its label when the surface is not known; a fan
    /// exhausts. A top at furniture height stays as the rules have it. Medium at most, as every rule.
    private static func detectorSuggestion(_ features: VentFeatureSummary) -> VentTypeSuggestion? {
        guard let label = features.detectorLabel, features.surfaceContext != .furnitureHeightSurface else { return nil }
        switch label {
        case .square, .round, .slot:
            return make(.supply, .likelyVent, .medium, Reason.detectorDiffuser(label))
        case .floor, .wall:
            let onTheFloor: Bool
            switch features.surfaceContext {
            case .floor: onTheFloor = true
            case .ceiling, .upperWall, .lowerWall: onTheFloor = false
            case .unknown, .furnitureHeightSurface: onTheFloor = label == .floor
            }
            return onTheFloor
                ? make(.supply, .likelyVent, .medium, Reason.detectorFloorRegister(label))
                : make(.returnAir, .likelyVent, .medium, Reason.detectorGrille(label))
        case .fan:
            return make(.exhaust, .likelyVent, .medium, Reason.detectorFan)
        case .rectangle:
            return nil
        }
    }

    /// Long side over short side, or nil when either side is missing, non-finite, or not positive.
    static func aspectRatio(width: Double, height: Double) -> Double? {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return max(width, height) / min(width, height)
    }

    static func grilleStrength(_ score: Double?) -> VentFeatureSummary.ImageLabel.Strength? {
        guard let score, score.isFinite else { return nil }
        if score >= VentTypeRuleConstants.strongGrilleScore { return .strong }
        if score >= VentTypeRuleConstants.moderateGrilleScore { return .moderate }
        return .weak
    }

    /// The name of the first thing that is clearly not a vent. Weak labels are ignored: Vision
    /// gives low scores to many classes for any image, and a guess must not veto a vent.
    private static func notAVentEvidence(_ features: VentFeatureSummary) -> String? {
        for label in features.imageLabels where label.strength >= .moderate {
            if !words(in: label.name).isDisjoint(with: VentTypeRuleConstants.notAVentLabelWords) {
                return label.name.replacingOccurrences(of: "_", with: " ")
            }
        }
        for text in features.recognizedText where !words(in: text).isDisjoint(with: VentTypeRuleConstants.notAVentTextWords) {
            return VentSuggestionText.Reason.signWords
        }
        return nil
    }

    private static func hasLouverLabel(_ features: VentFeatureSummary) -> Bool {
        features.imageLabels.contains { $0.strength >= .moderate && !words(in: $0.name).isDisjoint(with: VentTypeRuleConstants.louverLabelWords) }
    }

    private static func words(in text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter }.map(String.init))
    }

    private static func make(_ type: HVACType, _ likelihood: VentLikelihood, _ confidence: HVACConfidenceLevel, _ reason: String) -> VentTypeSuggestion {
        VentTypeSuggestion(suggestedType: type, likelihood: likelihood, confidence: confidence, reason: reason, source: .rules)
    }
}
