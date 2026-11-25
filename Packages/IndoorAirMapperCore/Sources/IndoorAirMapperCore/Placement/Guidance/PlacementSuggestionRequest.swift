import Foundation

/// The review's one way to ask for suggestions, with the owner's "I have a tripod" switch: "Pick
/// tripod generally if we can but if we dont have tripods table is a suitable alternative".
///
/// The advisor is getting its own `standAvailable` input (Task 22). Until then, no tripod is asked
/// for with a stand height range that holds no height, which the advisor already treats as "no
/// stand fits", so floor spots drop out before ranking and the three picks are made from furniture
/// tops alone. When the advisor takes the argument, the call below changes and nothing else.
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
        guard !standAvailable, geometry?.boundsMin != nil else { return result }
        // Never a spot that needs a stand without a tripod, whatever the advisor returned.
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
