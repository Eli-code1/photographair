import Foundation

/// The review's one way to ask for suggestions, with the owner's "I have a tripod" switch: "Pick
/// tripod generally if we can but if we dont have tripods table is a suitable alternative".
///
/// Without a tripod the advisor gets `standAvailable` false (its own no-tripod rules) and a stand
/// height range that holds no height, which it treats as "no stand fits", so floor spots drop out
/// before ranking and the picks are made from furniture tops alone.
public enum PlacementSuggestionRequest {
    public static let noSpotWithoutTripod = "No spot without a tripod was found."
    private static let noStandHeight = PlacementHeightRange(lowestMeters: 1, highestMeters: 0)

    public static func advise(
        roomID: UUID,
        geometry: RoomGeometry?,
        annotations: RoomAnnotations,
        samplerKind: String?,
        standAvailable: Bool,
        guidance: PlacementGuidance = .generalGuidance,
        now: Date
    ) -> PlacementGuidanceResult {
        var result = PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: samplerKind,
            // Audit PLACE-2: the advisor's own no-tripod rules (the device on the floor, the low table allowed).
            standHeightRange: standAvailable ? nil : noStandHeight, standAvailable: standAvailable, guidance: guidance, now: now
        )
        // Audit PLACE-2: when the advisor found nothing, its own reason stays (the rule that removed the last spots).
        guard !standAvailable, geometry?.boundsMin != nil, !result.suggestions.isEmpty else { return result }
        // Never a spot that needs a stand without a tripod, whatever the advisor returned. Only when that leaves
        // nothing does the general sentence replace a summary that counted those spots.
        result.suggestions.removeAll { $0.needsStand }
        if result.suggestions.isEmpty { result.summary = noSpotWithoutTripod }
        return result
    }
}

extension PlacementGuidanceSuggestion {
    /// "On a tripod, intake 1.2 m above the floor" for a spot that needs a stand, nil otherwise.
    public var standLine: String? {
        guard needsStand else { return nil }
        return "On a tripod, intake \(PlacementGuidanceText.meters(intakeHeightAboveFloorMeters)) m above the floor"
    }
}
