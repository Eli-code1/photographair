import Foundation

/// Plain language for placement advice, built only from the structured reasons and cautions. Used directly when
/// Apple Intelligence is unavailable, and as the input the on-device model rephrases when it is.
/// Never contains airflow numbers (no speeds, flow rates, or air change rates, spec §67), scores, or percentages.
public enum SamplerPlacementText {
    public static let disclaimer = "Suggested placements are estimates based on the scanned room and the vents you marked. They are not a sampling protocol. Check them against your lab's guidelines."

    /// Suggestions are ordered best first. The list labels them by rank, never by score.
    public static func rankLabel(forIndex index: Int) -> String {
        index == 0 ? "Best spot" : "Also good"
    }

    /// One or two plain sentences: the strongest reason, then the first caution (or the next reason).
    public static func explanation(for suggestion: SamplerPlacementSuggestion) -> String {
        let reasons = suggestion.reasons.map { sentence(for: $0, in: suggestion) }
        let spotCautions = suggestion.cautions.filter(isSpotCaution).map(sentence(for:))
        var parts = Array(reasons.prefix(1))
        if let caution = spotCautions.first {
            parts.append(caution)
        } else if reasons.count > 1 {
            parts.append(reasons[1])
        }
        if parts.isEmpty { parts = [suggestion.headline] }
        return parts.joined(separator: " ")
    }

    /// A deterministic plain text description of the room and one suggestion, for the on-device language model.
    /// No user notes, no IDs, no sampler names, and no airflow numbers.
    public static func promptDescription(for suggestion: SamplerPlacementSuggestion, advice: SamplerPlacementAdvice, geometry: RoomGeometry?) -> String {
        var lines: [String] = []
        if let geometry {
            lines.append(roomSizeLine(geometry))
            lines.append(objectsLine(geometry))
        }
        let hasVentCaution = suggestion.cautions.contains(.noVentsMarked)
        lines.append(hasVentCaution ? "No vents are marked in this room." : "Vents are marked in this room.")
        let place = suggestion.requiresStand ? "on a stand" : "on the \(surfaceName(suggestion.supportingObjectCategory))"
        lines.append("Suggested spot: \(place), with the air intake about \(meters(suggestion.heightAboveFloorMeters)) m above the floor.")
        lines.append("Overall fit: \(suggestion.level.rawValue).")
        let reasons = suggestion.reasons.map { sentence(for: $0, in: suggestion) }
        if !reasons.isEmpty { lines.append("Reasons: " + reasons.joined(separator: " ")) }
        let cautions = suggestion.cautions.map(sentence(for:))
        if !cautions.isEmpty { lines.append("Cautions: " + cautions.joined(separator: " ")) }
        lines.append("This is an estimate from the scanned room, not a sampling protocol.")
        return lines.joined(separator: "\n")
    }

    // MARK: - Sentences

    public static func sentence(for reason: PlacementReason, in suggestion: SamplerPlacementSuggestion) -> String {
        let value = reason.valueMeters.map(meters) ?? ""
        switch reason.kind {
        case .inBreathingZone:
            return "The intake is about \(value) m above the floor, in the breathing zone."
        case .awayFromSupplies:
            return "It is about \(value) m from the nearest supply vent, out of the direct supply air."
        case .onPathTowardReturn:
            return "It is on the estimated path of air toward a return vent."
        case .nearRoomCenter:
            return "It is near the middle of the room."
        case .clearOfWalls:
            return "It is about \(value) m from the nearest wall, away from still air near walls and corners."
        case .clearOfDoorsAndWindows:
            return "It is about \(value) m from the nearest door or window, away from drafts."
        case .onExistingSurface:
            return "It sits on the \(surfaceName(suggestion.supportingObjectCategory)), so no stand is needed."
        case .addsCoverage:
            return "It is about \(value) m from the nearest placed sampler, so it adds coverage."
        }
    }

    public static func sentence(for caution: PlacementCaution) -> String {
        switch caution {
        case .noVentsMarked: return "No vents are marked yet. Mark the room's vents for better suggestions."
        case .noSupplyMarked: return "No supply vent is marked, so distance from supply air was not checked."
        case .noReturnMarked: return "No return vent is marked, so the path of air toward a return is not known."
        case .noAirflowEstimate: return "No estimated air movement is available, so the air path is judged from the vent positions only."
        case .belowBreathingZone: return "The intake is lower than the breathing zone."
        case .aboveBreathingZone: return "The intake is higher than the breathing zone."
        case .requiresStand: return "This spot needs a stand that holds the sampler at the suggested height."
        case .intakeHeightEstimated: return "The intake height above the surface is an estimate for this sampler type."
        case .samplerTypeUnknown: return "The sampler type is not known, so the intake is taken to be at the surface."
        case .roomOutlineEstimated: return "No floor was captured, so the room outline is estimated from the walls."
        }
    }

    /// Cautions about the spot itself, as opposed to missing room inputs that apply to every spot.
    static func isSpotCaution(_ caution: PlacementCaution) -> Bool {
        switch caution {
        case .belowBreathingZone, .aboveBreathingZone, .requiresStand, .intakeHeightEstimated, .samplerTypeUnknown: return true
        case .noVentsMarked, .noSupplyMarked, .noReturnMarked, .noAirflowEstimate, .roomOutlineEstimated: return false
        }
    }

    /// RoomPlan's "storage" reads oddly in a sentence ("on the storage").
    static func surfaceName(_ category: String?) -> String {
        guard let category, !category.isEmpty else { return "surface" }
        let lowered = category.lowercased()
        return lowered == "storage" ? "storage unit" : lowered
    }

    /// One decimal, always with "." whatever the device locale, like every number the app writes.
    static func meters(_ value: Double) -> String {
        let tenths = (value * 10).rounded()
        let whole = Int(tenths / 10)
        let fraction = abs(Int(tenths) % 10)
        let sign = tenths < 0 && whole == 0 ? "-" : ""
        return "\(sign)\(whole).\(fraction)"
    }

    private static func roomSizeLine(_ geometry: RoomGeometry) -> String {
        // The largest floor rectangle gives the true size of a rotated room. The bounding box overstates it.
        let floor = geometry.surfaces.filter { $0.kind == .floor }.max { $0.dimensions.x * $0.dimensions.y < $1.dimensions.x * $1.dimensions.y }
        var line: String
        if let floor {
            line = "Room: about \(meters(Double(floor.dimensions.x))) m by \(meters(Double(floor.dimensions.y))) m"
        } else if let dimensions = geometry.dimensions {
            line = "Room: about \(meters(dimensions.widthMeters)) m by \(meters(dimensions.lengthMeters)) m, outline estimated from the walls"
        } else {
            line = "Room: size not known"
        }
        if let height = geometry.dimensions?.heightMeters {
            line += ", walls about \(meters(height)) m high"
        }
        return line + "."
    }

    private static func objectsLine(_ geometry: RoomGeometry) -> String {
        guard !geometry.objects.isEmpty else { return "No furniture was scanned." }
        var counts: [String: Int] = [:]
        geometry.objects.forEach { counts[surfaceName($0.category), default: 0] += 1 }
        let items = counts.keys.sorted().map { name -> String in
            let count = counts[name] ?? 0
            return count == 1 ? "1 \(name)" : "\(count) \(name)s"
        }
        return "Scanned furniture: " + items.joined(separator: ", ") + "."
    }
}
