import Foundation

/// Every number the placement advisor uses, in one replaceable set. The first set, `generalPractice`, holds the
/// controller's provisional defaults from general indoor air sampling practice. They are NOT a lab protocol and
/// each one says so in its `source`. A literature review will replace them value by value.
///
/// Adding a criterion is a local change: one property here (with its default in `generalPractice` and its line in
/// `init(from:)`), one rule in `PlacementRejectionRules` or `PlacementScoring`, one reason or rejection kind, and
/// one plain sentence in `SamplerPlacementText`.
public struct SamplerPlacementCriteria: Codable, Equatable, Sendable {
    /// Recorded in every suggestion's provenance so exported advice can be traced to the set that produced it.
    public var name: String
    public var version: Int

    /// Breathing zone for seated and standing adults. Heights inside it get full credit.
    public var preferredHeightRangeMeters: PlacementCriterion<ClosedRange<Double>>
    /// Outside the preferred range the score falls off. Outside this range the spot is rejected.
    public var acceptableHeightRangeMeters: PlacementCriterion<ClosedRange<Double>>
    /// Closer spots sample supply air before it has mixed with the room.
    public var minimumDistanceFromSupplyMeters: PlacementCriterion<Double>
    /// A spot inside this cone around a supply's discharge direction, within the reach below, is rejected.
    public var supplyJetHalfAngleDegrees: PlacementCriterion<Double>
    public var supplyJetReachMeters: PlacementCriterion<Double>
    /// Too close to a return samples air that has already been drawn out of the zone unevenly.
    public var minimumDistanceFromReturnMeters: PlacementCriterion<Double>
    /// Drafts through doors and windows.
    public var minimumDistanceFromDoorOrWindowMeters: PlacementCriterion<Double>
    /// Dead air near walls and corners. Also applied to the edge of the scanned floor, because a partial scan
    /// often has a wall there that RoomPlan did not capture.
    public var minimumDistanceFromWallMeters: PlacementCriterion<Double>
    /// A supporting surface must be at least this wide and deep.
    public var minimumSurfaceSideMeters: PlacementCriterion<Double>
    public var minimumSpacingBetweenSuggestionsMeters: PlacementCriterion<Double>
    public var maximumSuggestions: PlacementCriterion<Int>
    /// A suggestion should add coverage, not duplicate a placed sampler.
    public var minimumDistanceFromExistingSamplerMeters: PlacementCriterion<Double>

    /// RoomPlan object categories whose top can hold a sampler. Sofas, chairs, beds, appliances and the like are
    /// left out: people sit or lie on them, or they are hot, wet, or not flat.
    public var supportingSurfaceCategories: PlacementCriterion<[String]>
    public var surfaceGridSpacingMeters: PlacementCriterion<Double>
    /// Keeps candidate spots away from a surface's edge, where a sampler could be knocked off.
    public var surfaceEdgeInsetMeters: PlacementCriterion<Double>
    /// Air intake height above the surface the sampler stands on, by sampler type. These are estimates of the
    /// instruments' form factors, not values from a manual.
    public var intakeHeightAboveSurfaceMeters: PlacementCriterion<[String: Double]>
    /// Intake height of a sampler on a stand. A stand can be set to this height.
    public var standHeightMeters: PlacementCriterion<Double>
    public var standGridSpacingMeters: PlacementCriterion<Double>
    /// A stand is kept at least this far from furniture so people can walk around it.
    public var objectFootprintMarginMeters: PlacementCriterion<Double>

    /// Distance from the nearest supply at which the supply factor earns full credit.
    public var supplyDistanceFullCreditMeters: PlacementCriterion<Double>
    /// Distance from the estimated path toward a return at which the return path factor falls to zero.
    public var returnPathFalloffMeters: PlacementCriterion<Double>
    /// Clearance beyond the wall or door and window minimum at which those factors earn full credit.
    public var clearanceFullCreditMeters: PlacementCriterion<Double>
    /// Distance beyond the placed sampler minimum at which the coverage factor earns full credit.
    public var coverageFullCreditMeters: PlacementCriterion<Double>
    public var scoreWeights: PlacementCriterion<SamplerPlacementScoreWeights>
    /// Score (0 to 100) boundaries for the "high" and "medium" levels shown to people.
    public var highLevelMinimumScore: PlacementCriterion<Double>
    public var mediumLevelMinimumScore: PlacementCriterion<Double>

    public static let generalPractice = SamplerPlacementCriteria(
        name: "generalPractice",
        version: 1,
        preferredHeightRangeMeters: PlacementCriterion(1.0...1.5),
        acceptableHeightRangeMeters: PlacementCriterion(0.6...1.8),
        minimumDistanceFromSupplyMeters: PlacementCriterion(1.0),
        supplyJetHalfAngleDegrees: PlacementCriterion(35),
        supplyJetReachMeters: PlacementCriterion(2.5),
        minimumDistanceFromReturnMeters: PlacementCriterion(0.5),
        minimumDistanceFromDoorOrWindowMeters: PlacementCriterion(1.0),
        minimumDistanceFromWallMeters: PlacementCriterion(0.5),
        minimumSurfaceSideMeters: PlacementCriterion(0.30),
        minimumSpacingBetweenSuggestionsMeters: PlacementCriterion(1.5),
        maximumSuggestions: PlacementCriterion(3),
        minimumDistanceFromExistingSamplerMeters: PlacementCriterion(1.5),
        supportingSurfaceCategories: PlacementCriterion(["table", "storage", "cabinet", "shelf", "desk", "counter"]),
        surfaceGridSpacingMeters: PlacementCriterion(0.25),
        surfaceEdgeInsetMeters: PlacementCriterion(0.10),
        intakeHeightAboveSurfaceMeters: PlacementCriterion(["Apollo": 0.06, "AerosolSense": 0.41]),
        standHeightMeters: PlacementCriterion(1.2),
        standGridSpacingMeters: PlacementCriterion(0.5),
        objectFootprintMarginMeters: PlacementCriterion(0.2),
        supplyDistanceFullCreditMeters: PlacementCriterion(3.0),
        returnPathFalloffMeters: PlacementCriterion(2.0),
        clearanceFullCreditMeters: PlacementCriterion(1.0),
        coverageFullCreditMeters: PlacementCriterion(1.5),
        scoreWeights: PlacementCriterion(SamplerPlacementScoreWeights()),
        highLevelMinimumScore: PlacementCriterion(70),
        mediumLevelMinimumScore: PlacementCriterion(45)
    )

    public init(
        name: String,
        version: Int,
        preferredHeightRangeMeters: PlacementCriterion<ClosedRange<Double>>,
        acceptableHeightRangeMeters: PlacementCriterion<ClosedRange<Double>>,
        minimumDistanceFromSupplyMeters: PlacementCriterion<Double>,
        supplyJetHalfAngleDegrees: PlacementCriterion<Double>,
        supplyJetReachMeters: PlacementCriterion<Double>,
        minimumDistanceFromReturnMeters: PlacementCriterion<Double>,
        minimumDistanceFromDoorOrWindowMeters: PlacementCriterion<Double>,
        minimumDistanceFromWallMeters: PlacementCriterion<Double>,
        minimumSurfaceSideMeters: PlacementCriterion<Double>,
        minimumSpacingBetweenSuggestionsMeters: PlacementCriterion<Double>,
        maximumSuggestions: PlacementCriterion<Int>,
        minimumDistanceFromExistingSamplerMeters: PlacementCriterion<Double>,
        supportingSurfaceCategories: PlacementCriterion<[String]>,
        surfaceGridSpacingMeters: PlacementCriterion<Double>,
        surfaceEdgeInsetMeters: PlacementCriterion<Double>,
        intakeHeightAboveSurfaceMeters: PlacementCriterion<[String: Double]>,
        standHeightMeters: PlacementCriterion<Double>,
        standGridSpacingMeters: PlacementCriterion<Double>,
        objectFootprintMarginMeters: PlacementCriterion<Double>,
        supplyDistanceFullCreditMeters: PlacementCriterion<Double>,
        returnPathFalloffMeters: PlacementCriterion<Double>,
        clearanceFullCreditMeters: PlacementCriterion<Double>,
        coverageFullCreditMeters: PlacementCriterion<Double>,
        scoreWeights: PlacementCriterion<SamplerPlacementScoreWeights>,
        highLevelMinimumScore: PlacementCriterion<Double>,
        mediumLevelMinimumScore: PlacementCriterion<Double>
    ) {
        self.name = name
        self.version = version
        self.preferredHeightRangeMeters = preferredHeightRangeMeters
        self.acceptableHeightRangeMeters = acceptableHeightRangeMeters
        self.minimumDistanceFromSupplyMeters = minimumDistanceFromSupplyMeters
        self.supplyJetHalfAngleDegrees = supplyJetHalfAngleDegrees
        self.supplyJetReachMeters = supplyJetReachMeters
        self.minimumDistanceFromReturnMeters = minimumDistanceFromReturnMeters
        self.minimumDistanceFromDoorOrWindowMeters = minimumDistanceFromDoorOrWindowMeters
        self.minimumDistanceFromWallMeters = minimumDistanceFromWallMeters
        self.minimumSurfaceSideMeters = minimumSurfaceSideMeters
        self.minimumSpacingBetweenSuggestionsMeters = minimumSpacingBetweenSuggestionsMeters
        self.maximumSuggestions = maximumSuggestions
        self.minimumDistanceFromExistingSamplerMeters = minimumDistanceFromExistingSamplerMeters
        self.supportingSurfaceCategories = supportingSurfaceCategories
        self.surfaceGridSpacingMeters = surfaceGridSpacingMeters
        self.surfaceEdgeInsetMeters = surfaceEdgeInsetMeters
        self.intakeHeightAboveSurfaceMeters = intakeHeightAboveSurfaceMeters
        self.standHeightMeters = standHeightMeters
        self.standGridSpacingMeters = standGridSpacingMeters
        self.objectFootprintMarginMeters = objectFootprintMarginMeters
        self.supplyDistanceFullCreditMeters = supplyDistanceFullCreditMeters
        self.returnPathFalloffMeters = returnPathFalloffMeters
        self.clearanceFullCreditMeters = clearanceFullCreditMeters
        self.coverageFullCreditMeters = coverageFullCreditMeters
        self.scoreWeights = scoreWeights
        self.highLevelMinimumScore = highLevelMinimumScore
        self.mediumLevelMinimumScore = mediumLevelMinimumScore
    }

    /// Internal so the decoder in `SamplerPlacementCriteria+Coding.swift` shares it with the synthesized encoder.
    enum CodingKeys: String, CodingKey {
        case name, version
        case preferredHeightRangeMeters, acceptableHeightRangeMeters
        case minimumDistanceFromSupplyMeters, supplyJetHalfAngleDegrees, supplyJetReachMeters
        case minimumDistanceFromReturnMeters, minimumDistanceFromDoorOrWindowMeters, minimumDistanceFromWallMeters
        case minimumSurfaceSideMeters, minimumSpacingBetweenSuggestionsMeters, maximumSuggestions
        case minimumDistanceFromExistingSamplerMeters
        case supportingSurfaceCategories, surfaceGridSpacingMeters, surfaceEdgeInsetMeters, intakeHeightAboveSurfaceMeters
        case standHeightMeters, standGridSpacingMeters, objectFootprintMarginMeters
        case supplyDistanceFullCreditMeters, returnPathFalloffMeters, clearanceFullCreditMeters, coverageFullCreditMeters
        case scoreWeights, highLevelMinimumScore, mediumLevelMinimumScore
    }
}
