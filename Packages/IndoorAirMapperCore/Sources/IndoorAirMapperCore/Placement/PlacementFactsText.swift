import Foundation

/// Renders room facts as plain text. Measurements and labels only: no adjectives, no judgement, no advice.
enum PlacementFactsText {
    static let notMeasured = "not measured"

    /// Two decimals with "." whatever the device locale.
    static func meters(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value + 0)
    }

    static func preciseMeters(_ value: Double) -> String {
        String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), value + 0)
    }

    static func metersOrUnknown(_ value: Double?) -> String {
        value.map { "\(meters($0)) m" } ?? notMeasured
    }

    static func text(for facts: PlacementRoomFacts) -> String {
        guard facts.isScanned else {
            return "Room facts: the room has not been scanned, so no measurements exist."
        }
        var lines = roomLines(for: facts) + [
            "",
            "Candidate spots: \(facts.candidates.count). Each is the center of the sampler's base.",
        ]
        for candidate in facts.candidates {
            guard let first = candidate.lines.first else { continue }
            lines.append("\(candidate.id): \(first)")
            lines += candidate.lines.dropFirst().map { "  \($0)" }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The room-level part of the text: facts that hold for every candidate.
    static func roomLines(for facts: PlacementRoomFacts) -> [String] {
        guard facts.isScanned else { return [] }
        return [
            "Room facts. Distances are in meters, measured from the scan. \"\(notMeasured)\" means the scan does not contain that value.",
            "Floor area: \(facts.floorAreaSquareMeters.map { "\(meters($0)) square meters" } ?? notMeasured).",
            "Ceiling height: \(metersOrUnknown(facts.ceilingHeightMeters)).",
            "Room outline: \(outlineText(facts.outline)).",
            "Walls: \(facts.wallCount).",
            "Doors, windows, openings: \(list(facts.openings.map { "\($0.label) \($0.kind)" }, empty: "none scanned")).",
            "Furniture: \(list(facts.furniture.map(furnitureText), empty: "none scanned")).",
            "HVAC features: \(list(facts.vents.map(ventSummaryText), empty: "none confirmed")).",
            "Placed samplers: \(facts.placedSamplerCount == 0 ? "none" : "\(facts.placedSamplerCount) (\((1...facts.placedSamplerCount).map { "P\($0)" }.joined(separator: ", ")))").",
            samplerText(facts.samplerFootprint),
        ]
    }

    static func lines(for candidate: PlacementCandidateFacts) -> [String] {
        let surface = candidate.surface == "floor" ? "Floor" : candidate.surface.prefix(1).uppercased() + candidate.surface.dropFirst()
        return [
            "\(surface), \(meters(candidate.surfaceHeightAboveFloorMeters)) m above the floor.",
            "Nearest wall: \(metersOrUnknown(candidate.nearestWallMeters)).",
            "Doors, windows, openings: \(list(candidate.openings.map { "\($0.label) \($0.kind) \(metersOrUnknown($0.meters))" }, empty: "none scanned")).",
            "HVAC: \(list(candidate.vents.map(ventText), separator: "; ", empty: "none confirmed")).",
            "Seats: \(list(candidate.seats.map { "\($0.label) \($0.kind) \(metersOrUnknown($0.meters))" }, empty: "none scanned")).",
            "Placed samplers: \(list(candidate.placedSamplers.map { "\($0.label) \(metersOrUnknown($0.meters))" }, empty: "none")).",
        ]
    }

    private static func list(_ items: [String], separator: String = ", ", empty: String) -> String {
        items.isEmpty ? empty : items.joined(separator: separator)
    }

    private static func outlineText(_ outline: PlacementOutlineSource) -> String {
        switch outline {
        case .scannedFloor: return "from the scanned floor"
        case .estimatedFromWalls: return "estimated from the walls, no floor was scanned"
        case .notMeasured: return notMeasured
        }
    }

    private static func furnitureText(_ item: PlacementFurnitureFact) -> String {
        "\(item.label) \(item.category) (top \(meters(item.topHeightAboveFloorMeters)) m above the floor\(item.isSeat ? ", seat" : ""))"
    }

    static func typeText(_ type: HVACType) -> String {
        switch type {
        case .supply: return "supply"
        case .returnAir: return "return"
        case .exhaust: return "exhaust"
        case .unknown: return "unknown type"
        }
    }

    private static func ventSummaryText(_ vent: PlacementVentSummary) -> String {
        "\(vent.label) \(typeText(vent.type)) (discharge direction \(vent.directionMeasured ? "measured" : notMeasured))"
    }

    private static func ventText(_ vent: PlacementVentFact) -> String {
        var text = "\(vent.label) \(typeText(vent.type)) \(meters(vent.meters)) m"
        if let angle = vent.dischargeAngleDegrees {
            text += ", discharge direction \(angle) degrees from the line to this spot"
        }
        switch vent.lineFromSupply {
        case .clear?: text += ", straight line from \(vent.label) not blocked"
        case .blocked(let by)?: text += ", straight line from \(vent.label) blocked by \(by)"
        case nil: break
        }
        return text
    }

    private static func samplerText(_ footprint: PlacementSamplerFootprint) -> String {
        // Four decimals here: the Apollo was measured as 0.1105 by 0.0635 m, and two would hide most of that.
        let size = "\(preciseMeters(footprint.widthMeters)) m by \(preciseMeters(footprint.depthMeters)) m"
        guard let kind = footprint.samplerKind else { return "Sampler: type not given, footprint taken as \(size)." }
        return "Sampler: \(kind), footprint \(size)."
    }
}
