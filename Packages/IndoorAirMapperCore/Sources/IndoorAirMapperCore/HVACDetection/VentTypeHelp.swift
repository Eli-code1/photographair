import Foundation

/// "How to tell": help for choosing a vent type by hand, always available, no software judgment
/// involved. Only physical facts a person can check in the room. No airflow numbers (spec §67)
/// and no advice on where to put anything.
public enum VentTypeHelp {
    /// Which drawing the help sheet shows for a type.
    public enum AirDirection: String, Sendable, Equatable {
        case outOfGrille, intoGrille, intoGrilleAndOutside, notKnown
    }

    public struct Entry: Identifiable, Equatable, Sendable {
        public var type: HVACType
        public var title: String
        public var whatItDoes: String
        public var whatYouCanCheck: String
        public var airDirection: AirDirection
        public var id: HVACType { type }
    }

    public static let buttonTitle = "How to tell"
    public static let sheetTitle = "How to tell the vent type"
    public static let intro = "You decide the type. These are things you can check in the room."
    public static let tissueTest = "Easiest check: hold a strip of tissue or a thin ribbon a hand's width from the grille and watch which way it moves."
    /// The room form's question about the heating and air conditioning, quoted so the reader can find it.
    public static let roomRunningQuestion = "Is the heating or air conditioning running right now?"
    public static let returnOrExhaust = "Telling a return from an exhaust is often not possible by looking or with the tissue: both pull air in. The building's facilities staff or the mechanical drawings can tell you which it is."
    public static let systemOff = "If the heating or air conditioning is off, none of these checks work, because no air moves. Check the room's answer to \"\(roomRunningQuestion)\", and choose Not sure."
    public static let notSure = "Not sure is a valid answer. Choose Not sure; the type can be changed later."

    /// A switch, so adding an `HVACType` case fails to compile until it has help.
    public static func entry(for type: HVACType) -> Entry {
        let title = VentSuggestionText.typeTitle(type)
        switch type {
        case .supply:
            return Entry(
                type: type, title: title,
                whatItDoes: "Air comes out of it into the room.",
                whatYouCanCheck: "The tissue is blown away from the vent. You may feel moving air on your hand, often cooler or warmer than the room.",
                airDirection: .outOfGrille
            )
        case .returnAir:
            return Entry(
                type: type, title: title,
                whatItDoes: "Air is drawn in from the room and goes back to the heating or cooling system.",
                whatYouCanCheck: "The tissue is pulled toward the grille and may stick to it. Often a larger grille, often with a filter behind it.",
                airDirection: .intoGrille
            )
        case .exhaust:
            return Entry(
                type: type, title: title,
                whatItDoes: "Air is drawn in and sent out of the building.",
                whatYouCanCheck: "The tissue is pulled toward it, as with a return. Usual in bathrooms, kitchens, labs, and above equipment, often with its own switch or fan noise.",
                airDirection: .intoGrilleAndOutside
            )
        case .unknown:
            return Entry(
                type: type, title: title,
                whatItDoes: "It is an HVAC opening, but which way the air goes is not known yet.",
                whatYouCanCheck: "Choose this when the checks do not give a clear answer or the system is off. You can change it later.",
                airDirection: .notKnown
            )
        }
    }

    public static let entries: [Entry] = HVACType.allCases.map(entry(for:))
}

extension VentSuggestionText {
    public static let noSuggestion = "No suggestion for this one"

    /// One line built only from measured features, never from model text, so it always says what
    /// the suggestion was actually based on. Words only, no numbers. Nil when nothing was measured.
    public static func suggestedBecause(_ features: VentFeatureSummary) -> String? {
        let parts = becauseParts(features)
        guard !parts.isEmpty else { return nil }
        return "Suggested because: " + parts.joined(separator: ", ")
    }

    /// Task 56: the confirm sheet says why in one short line, the first facts only. The full line
    /// stays in the vent suggestion test of Settings.
    public static let shortBecauseParts = 2

    public static func shortSuggestedBecause(_ features: VentFeatureSummary) -> String? {
        let parts = becauseParts(features).prefix(shortBecauseParts)
        guard !parts.isEmpty else { return nil }
        return "Suggested because: " + parts.joined(separator: ", ")
    }

    private static func becauseParts(_ features: VentFeatureSummary) -> [String] {
        var parts: [String] = []
        switch features.surfaceContext {
        case .ceiling: parts.append("on the ceiling")
        case .upperWall: parts.append("on the upper part of a wall")
        case .lowerWall: parts.append("on the lower part of a wall")
        case .floor: parts.append("on the floor")
        case .furnitureHeightSurface: parts.append("on a surface at furniture height")
        case .unknown: break
        }
        if let label = features.detectorLabel {
            parts.append("seen by the vent detector as \(VentFeatureSummary.shapeWords(label))")
        }
        if let width = features.widthMeters, let height = features.heightMeters,
           let aspect = VentTypeRules.aspectRatio(width: width, height: height) {
            if aspect <= VentTypeRuleConstants.squareAspectRange.upperBound {
                parts.append("roughly square")
            } else if aspect >= VentTypeRuleConstants.linearMinimumAspectRatio {
                parts.append("long and narrow")
            } else {
                parts.append("rectangular")
            }
            let longSide = max(width, height)
            if longSide < VentTypeRuleConstants.smallGrilleMaximumSideMeters {
                parts.append("small")
            } else if longSide > VentTypeRuleConstants.squareDiffuserSideRangeMeters.upperBound {
                parts.append("large")
            } else {
                parts.append("medium sized")
            }
        }
        if let strength = VentTypeRules.grilleStrength(features.grilleScore) {
            parts.append("\(strength.rawValue) grille-like stripes")
        }
        for label in features.imageLabels where label.strength >= .moderate {
            parts.append("looks like a \(label.name.replacingOccurrences(of: "_", with: " "))")
        }
        for text in features.recognizedText {
            parts.append("the text \"\(text)\"")
        }
        for vent in features.otherVents where vent.distanceMeters <= VentTypeRuleConstants.nearbySameTypeRadiusMeters {
            parts.append("a \(VentFeatureSummary.typeWords(vent.type)) vent saved nearby")
        }
        return parts
    }
}
