import Foundation

/// Plain text of the guidance suggestions, built only from measured values. Never a score or a percentage.
enum PlacementGuidanceText {
    static let scanFirst = "Scan the room first to get suggested placements."
    static let noSpotFits = "No level surface or open floor in the scan fits the sampler."
    static let noFurnitureWithoutStand = "No table or shelf at a usable height was found, so without a tripod the sampler would stand on the floor, below breathing height."
    static let noTripodNeeded = "No tripod needed"
    static let noSpotAfterRelaxing = "No spot in this room meets the rules that are never relaxed: breathing height, free air, a stable reachable spot, and distance from other samplers."

    /// One decimal with "." whatever the device locale.
    static func meters(_ value: Double) -> String {
        String(format: "%.1f", locale: PlacementNumberFormat.posix, value + 0)
    }

    /// "washer dryer" for the RoomPlan category "washerDryer": what the thing is, in plain words.
    static func objectName(_ category: String) -> String {
        var words: [String] = []
        var current = ""
        for character in category {
            if character.isUppercase, !current.isEmpty {
                words.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0.lowercased() }.joined(separator: " ")
    }

    /// A sampler that cannot go on a tripod, on the floor because no furniture top fits.
    static func onTheFloorBelowBreathingHeight(intakeMeters: Double) -> String {
        "No furniture top fits, so it stands on the floor. Its intake is then at \(meters(intakeMeters)) m, below breathing height."
    }

    static func shortName(_ principle: PlacementPrinciple) -> String {
        switch principle {
        case .breathingHeight: return "breathing height"
        case .supplyStream: return "supply air"
        case .towardReturn: return "return side"
        case .nearPeople: return "distance to people"
        case .doorsAndWindows: return "doors and windows"
        case .wallsAndCorners: return "walls and corners"
        case .freeAir: return "free air"
        case .otherSources: return "other sources"
        case .stableAndReachable: return "stability"
        case .central: return "position in the room"
        }
    }

    /// The one sentence under a suggestion: the measured facts of its strongest principles (highest weight first),
    /// and for a "Best available spot" its weaknesses first.
    /// RoomPlan's "storage" reads oddly in a sentence ("On the storage").
    static func furnitureName(_ category: String) -> String {
        let lowered = category.lowercased()
        return lowered == "storage" ? "storage unit" : lowered
    }

    static let lowerThanBreathingHeight = "Lower than breathing height. A tripod or a higher table would be better."
    static let noPrincipleFits = "No principle fits fully here."
    static let bestInThisRoom = "The spot that meets the guidance best in this room."

    static func sentence(
        checks: [PlacementPrincipleCheck], bestAvailable: Bool, lowIntake: Bool = false,
        furniture: String? = nil, intakeMeters: Double = 0, _ g: PlacementGuidance
    ) -> String {
        // On furniture the sentence starts with the furniture and the height it gives, so the height phrase is not repeated.
        let strongest = checks.enumerated()
            // Version 6: the return or exhaust is named whenever the spot is on its side, even when it is close or far,
            // because it is the strongest reason; its weight puts it first.
            .filter { ($0.element.mark == .fits || $0.element.principle == .towardReturn) && $0.element.phrase != nil }
            .filter { !(furniture != nil && $0.element.principle == .breathingHeight) }
            .sorted { lhs, rhs in
                let a = g.weights.weight(of: lhs.element.principle)
                let b = g.weights.weight(of: rhs.element.principle)
                return a != b ? a > b : lhs.offset < rhs.offset
            }
            .prefix(3)
            .compactMap(\.element.phrase)
        var parts: [String] = []
        if lowIntake { parts.append(lowerThanBreathingHeight) }
        if bestAvailable {
            let weak = checks.filter { $0.mark == .weak && !(lowIntake && $0.principle == .breathingHeight) }.map { shortName($0.principle) }
            if !weak.isEmpty { parts.append("Weak on \(list(weak)).") }
        }
        let lead = furniture.map { ["On the \($0)", "intake \(meters(intakeMeters)) m above the floor"] } ?? []
        let phrases = lead + strongest
        if phrases.isEmpty {
            parts.append(bestAvailable ? noPrincipleFits : bestInThisRoom)
        } else {
            let joined = phrases.joined(separator: ", ")
            parts.append(joined.prefix(1).uppercased() + joined.dropFirst() + ".")
        }
        return parts.joined(separator: " ")
    }

    /// Why nothing can be suggested, naming the rule that removed the last candidates.
    static func nothingSuggested(rule: PlacementPrinciple, what: String, samplerID: String?, standAvailable: Bool, _ g: PlacementGuidance) -> String {
        let reason: String
        switch rule {
        case .otherSources:
            let sampler = samplerID.map { "sampler \($0)" } ?? "a placed sampler"
            reason = "Every \(what) left is within \(meters(g.otherSamplerMinimumMeters)) m of \(sampler)."
        case .breathingHeight:
            reason = standAvailable
                ? "Every \(what) left would put the intake outside \(meters(g.acceptableIntakeHeightMeters.lowerBound)) to \(meters(g.acceptableIntakeHeightMeters.upperBound)) m."
                : "Every \(what) left would put the intake lower than \(meters(g.lowestFurnitureIntakeWithoutStandMeters)) m or higher than \(meters(g.acceptableIntakeHeightMeters.upperBound)) m."
        case .freeAir:
            reason = "Every \(what) left has furniture within \(meters(g.intakeClearanceMeters)) m of the intake or above it."
        case .stableAndReachable:
            reason = "Every \(what) left would put the intake above \(meters(g.maximumReachableIntakeHeightMeters)) m, out of reach."
        default:
            reason = "Every \(what) left breaks the rule for \(shortName(rule))."
        }
        return "No spot can be suggested. " + reason
    }

    static func summary(count: Int, relaxed: [PlacementPrinciple]) -> String {
        let found: String
        switch count {
        case 1: found = "One suggested spot."
        case 2: found = "Two suggested spots, best first."
        default: found = "\(count == 3 ? "Three" : "\(count)") suggested spots, best first."
        }
        guard !relaxed.isEmpty else { return found }
        return found + " No spot met every rule, so the suggestion relaxed the rule for \(list(relaxed.map(shortName)))."
    }

    /// Review 2 of task 101 (minor 4): every line the advisor can put under Suggested Spots on Review
    /// (`AppMessage.reviewPlacementSummary`): the fixed ones, why nothing fits for every rule with and without a tripod,
    /// and the counts with each relaxed rule.
    static var everySummary: [String] {
        let g = PlacementGuidance.generalGuidance
        var texts = [scanFirst, noSpotFits, noFurnitureWithoutStand, noSpotAfterRelaxing, PlacementSuggestionRequest.noSpotWithoutTripod]
        for rule in PlacementPrinciple.allCases {
            for stand in [true, false] {
                for sampler in [nil, "AE-104"] as [String?] {
                    texts.append(nothingSuggested(rule: rule, what: stand ? "spot" : "table or shelf top", samplerID: sampler, standAvailable: stand, g))
                }
            }
        }
        texts += (1...4).map { summary(count: $0, relaxed: []) }
        texts += PlacementPrinciple.allCases.map { summary(count: 1, relaxed: [$0]) }
        texts.append(summary(count: 3, relaxed: [.supplyStream, .doorsAndWindows, .wallsAndCorners]))
        return texts
    }

    /// The notes and fixed sentences of a suggested spot (`AppMessage.reviewPlacementSpotNotes`).
    static var everySpotNote: [String] {
        [noTripodNeeded, onTheFloorBelowBreathingHeight(intakeMeters: 0.4), lowerThanBreathingHeight,
         noPrincipleFits, bestInThisRoom]
    }

    private static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + ", and " + (items.last ?? "")
        }
    }
}
