import Foundation

/// Plain text of the guidance suggestions, built only from measured values. Never a score or a percentage.
enum PlacementGuidanceText {
    static let scanFirst = "Scan the room first to get suggested placements."
    static let noSpotFits = "No level surface or open floor in the scan fits the sampler."
    static let noSpotAfterRelaxing = "No spot in this room meets the rules that are never relaxed: breathing height, free air, a stable reachable spot, and distance from other samplers."

    /// One decimal with "." whatever the device locale.
    static func meters(_ value: Double) -> String {
        String(format: "%.1f", locale: PlacementNumberFormat.posix, value + 0)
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
    static func sentence(checks: [PlacementPrincipleCheck], bestAvailable: Bool, _ g: PlacementGuidance) -> String {
        let strongest = checks.enumerated()
            .filter { $0.element.mark == .fits && $0.element.phrase != nil }
            .sorted { lhs, rhs in
                let a = g.weights.weight(of: lhs.element.principle)
                let b = g.weights.weight(of: rhs.element.principle)
                return a != b ? a > b : lhs.offset < rhs.offset
            }
            .prefix(3)
            .compactMap(\.element.phrase)
        var parts: [String] = []
        if bestAvailable {
            let weak = checks.filter { $0.mark == .weak }.map { shortName($0.principle) }
            parts.append("Weak on \(list(weak)).")
        }
        if strongest.isEmpty {
            parts.append(bestAvailable ? "No principle fits fully here." : "The spot that meets the guidance best in this room.")
        } else {
            let joined = strongest.joined(separator: ", ")
            parts.append(joined.prefix(1).uppercased() + joined.dropFirst() + ".")
        }
        return parts.joined(separator: " ")
    }

    static func summary(count: Int, relaxed: [PlacementPrinciple]) -> String {
        let found: String
        switch count {
        case 1: found = "One suggested spot."
        case 2: found = "Two suggested spots, best first."
        default: found = "\(count == 3 ? "Three" : "\(count)") suggested spots, best first."
        }
        guard !relaxed.isEmpty else { return found }
        return found + " No spot met every rule, so the rule for \(list(relaxed.map(shortName))) was relaxed."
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
