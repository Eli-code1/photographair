import Foundation

/// One principle in short form, for "About this guidance".
public struct PlacementGuidanceAboutEntry: Equatable, Sendable, Identifiable {
    public var principle: PlacementPrinciple
    public var title: String
    public var text: String
    public var id: Int { principle.rawValue }
}

extension PlacementGuidance {
    /// "generalGuidance, version 1".
    public var nameAndVersion: String { "\(name), version \(version)" }

    /// Principle 11 (version 4) in short form, from the table's numbers.
    public var facingAboutText: String {
        func m(_ value: Double) -> String { "\(PlacementGuidanceText.meters(value)) m" }
        return "Apollo: the front faces the seats, or the middle of the room, with \(m(facingFrontClearanceMeters)) free in front, "
            + "more than \(Int(facingSupplyHalfAngleDegrees.rounded())) degrees off a supply within \(m(facingSupplyReachMeters)), "
            + "and its back \(m(facingBackClearanceMeters)) from a wall. AerosolSense: the side you work at faces the open floor."
    }

    /// The ten principles of docs/PLACEMENT-GUIDANCE.md in short form. Every number is read from
    /// this table, so a new version of the guidance changes the text with it. The weights are left
    /// out on purpose: they only order the spots and are never shown.
    public var about: [PlacementGuidanceAboutEntry] {
        PlacementPrinciple.allCases.map { PlacementGuidanceAboutEntry(principle: $0, title: $0.title, text: shortText($0)) }
    }

    private func shortText(_ principle: PlacementPrinciple) -> String {
        func m(_ value: Double) -> String { "\(PlacementGuidanceText.meters(value)) m" }
        switch principle {
        case .breathingHeight:
            return "Intake \(PlacementGuidanceText.meters(preferredIntakeHeightMeters.lowerBound)) to \(m(preferredIntakeHeightMeters.upperBound)) above the floor, \(m(bestIntakeHeightMeters)) when the height can be chosen. Never below \(m(acceptableIntakeHeightMeters.lowerBound)) or above \(m(acceptableIntakeHeightMeters.upperBound))."
        case .supplyStream:
            return "At least \(m(supplyNotSuggestedWithinMeters)) from a supply vent, better \(m(supplyPreferredFromMeters)), and not in its air stream up to \(m(supplyStreamReachMeters)) in front of it."
        case .towardReturn:
            return "Toward a return or exhaust, where the air leaves the room, and nearer to it than to a supply vent. Best \(PlacementGuidanceText.meters(returnPreferredFromMeters)) to \(m(returnFullCreditUpToMeters)) from its grille, less so closer or farther out to \(m(returnFarMeters)). This counts most."
        case .nearPeople:
            return "\(PlacementGuidanceText.meters(seatPreferredMeters.lowerBound)) to \(m(seatPreferredMeters.upperBound)) from the nearest seat, never closer than \(m(seatNotSuggestedWithinMeters))."
        case .doorsAndWindows:
            return "At least \(m(doorNotSuggestedWithinMeters)) from a door or opening, better \(m(doorPreferredFromMeters)). The same for an open window: at least \(m(openWindowNotSuggestedWithinMeters)), better \(m(openWindowPreferredFromMeters)). Better \(m(windowPreferredFromMeters)) or more from a closed window."
        case .wallsAndCorners:
            return "Intake at least \(m(wallPreferredFromMeters)) from every wall, never closer than \(m(wallNotSuggestedWithinMeters)), and not in a corner."
        case .freeAir:
            return "Nothing within \(m(intakeClearanceMeters)) of the intake, and \(m(overheadClearanceMeters)) free above the device."
        case .otherSources:
            return "At least \(m(sourcePreferredFromMeters)) from appliances that make heat, particles, or their own air stream, and \(m(otherSamplerMinimumMeters)) from another sampler."
        case .stableAndReachable:
            return "On a level top where the device fits, or on the floor with room for a stand's feet (\(m(standFootprintDiameterMeters)) across). Intake no higher than \(m(maximumReachableIntakeHeightMeters)). Check for a power outlet."
        case .central:
            return "When nothing else decides, nearer to the middle of the room."
        }
    }
}
