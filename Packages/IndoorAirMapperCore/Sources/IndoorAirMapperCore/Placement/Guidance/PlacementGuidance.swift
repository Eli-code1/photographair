import Foundation

/// Every number of the sampler placement guidance, in one replaceable table. The source is the controller's written
/// guidance ("generalGuidance", version 6, docs/PLACEMENT-GUIDANCE.md) and nothing else. The logic reads every
/// value from here, so a later version of the guidance changes this table, not the code.
///
/// Distances are in meters from the sampler's air intake. Heights are the intake's height above the floor.
public struct PlacementGuidance: Codable, Equatable, Sendable {
    public var name: String
    public var version: Int

    // 1. Breathing height
    public var preferredIntakeHeightMeters: ClosedRange<Double>
    /// Proposed when the height can be chosen freely (a stand).
    public var bestIntakeHeightMeters: Double
    public var acceptableIntakeHeightMeters: ClosedRange<Double>

    // 2. Out of the supply air stream
    public var supplyNotSuggestedWithinMeters: Double
    public var supplyPreferredFromMeters: Double
    public var supplyStreamHalfAngleDegrees: Double
    public var supplyStreamReachMeters: Double

    // 3. Toward the return
    /// Full credit from here out to `returnFullCreditUpToMeters`. Closer is a weakness.
    public var returnPreferredFromMeters: Double
    /// Closer than this the spot is right at the grille, where the air comes mostly from close by.
    public var returnWeakWithinMeters: Double
    /// Version 6: the vent types where the air leaves the room. The tester's "higher vent" is read as the return or
    /// exhaust (in the owner's home the returns sit high in the wall and the supplies are floor registers). If the
    /// owner reads it otherwise, this one line changes.
    public var ventTypesWhereAirLeaves: [HVACType]
    /// Version 6: full credit from `returnPreferredFromMeters` up to this distance.
    public var returnFullCreditUpToMeters: Double
    /// Version 6: from `returnFullCreditUpToMeters` the credit falls evenly to `returnFarCredit` at this distance,
    /// and stays there beyond it.
    public var returnFarMeters: Double
    public var returnFarCredit: Double
    /// From this distance the mark says weak (task 50): where the falling share has come down to half, what a weak
    /// mark earns elsewhere. The ranking does not change.
    public var returnFitsUpToMeters: Double
    /// Version 6: share earned between `returnWeakWithinMeters` and `returnPreferredFromMeters`.
    public var returnNearCredit: Double
    /// Version 6: share earned within `returnWeakWithinMeters` of the grille.
    public var returnAtGrilleCredit: Double
    /// Version 6: a spot nearer to a supply than to every return or exhaust earns at most this share.
    public var returnSupplySideMaximumCredit: Double

    // 4. Near people
    public var seatNotSuggestedWithinMeters: Double
    public var seatPreferredMeters: ClosedRange<Double>
    public var seatWeakBeyondMeters: Double

    // 5. Doors and windows
    public var doorNotSuggestedWithinMeters: Double
    public var doorPreferredFromMeters: Double
    /// A closed window, or one nobody marked open or closed: closer is a weakness only.
    public var windowPreferredFromMeters: Double
    /// Version 3: a window that is open or partly open counts like a door.
    public var openWindowNotSuggestedWithinMeters: Double
    public var openWindowPreferredFromMeters: Double

    // 6. Walls and corners
    public var wallNotSuggestedWithinMeters: Double
    public var wallPreferredFromMeters: Double
    /// A spot within this distance of two walls at once is in a corner.
    public var cornerWithinMeters: Double

    // 7. Free air around the intake
    public var intakeClearanceMeters: Double
    public var overheadClearanceMeters: Double

    // 8. Other sources and samplers
    public var sourcePreferredFromMeters: Double
    /// RoomPlan categories that make particles, heat, or their own air stream.
    public var sourceCategories: [String]
    public var otherSamplerMinimumMeters: Double

    // 9. Stable and reachable
    /// A floor spot needs a clear circle of this diameter for the stand's feet.
    public var standFootprintDiameterMeters: Double
    public var maximumReachableIntakeHeightMeters: Double

    // Making the suggestion
    /// Principle numbers relaxed in this order when every spot is removed. Cumulative: the second step relaxes the
    /// first two.
    public var relaxationOrder: [Int]
    /// The order without a tripod. It ends with breathing height (1), which is then relaxed for furniture tops only,
    /// never for the floor, and only down to `lowestFurnitureIntakeWithoutStandMeters`.
    public var relaxationOrderWithoutStand: [Int]
    public var lowestFurnitureIntakeWithoutStandMeters: Double
    public var weights: PlacementGuidanceWeights
    public var minimumSpacingBetweenSuggestionsMeters: Double
    public var maximumSuggestions: Int
    /// More weaknesses than this on the best spot make its label "Best available spot".
    public var bestAvailableAboveWeaknessCount: Int
    /// Share of a principle's weight that a weak mark earns in the ranking. Not in the guidance document: it is the
    /// ranking's own choice between "fits" (all of the weight) and "not suggested" (none), kept here so it is not a
    /// number hidden in the logic.
    public var weakCredit: Double

    // 11. Which way the sampler faces (version 4)
    /// Nothing (wall, closed furniture, window) may be closer than this in front of the intake.
    public var facingFrontClearanceMeters: Double
    /// The facing is turned in steps of this size, the smaller turn first.
    public var facingTurnStepDegrees: Double
    /// A supply within this distance of the intake...
    public var facingSupplyReachMeters: Double
    /// ...must be more than this far off the front.
    public var facingSupplyHalfAngleDegrees: Double
    /// No wall closer than this behind the intake, where the air leaves the device.
    public var facingBackClearanceMeters: Double
    /// "Toward the people" holds while the front is within this angle of the direction to them.
    /// Not a number of the written rule: its reading of "faces the part of the room people use".
    public var facingPeopleHalfAngleDegrees: Double

    // 9b. Which sampler types can go on a stand (version 5)
    /// Types with no mount for a tripod, matched without case. An AerosolSense is a box with its
    /// sampling head on top: it stands on a surface. Every other type (an Apollo, "Other") can.
    public var samplerTypesWithoutStand: [String]

    /// Whether a sampler of this stored type can stand on a tripod.
    public func canStandOnAStand(_ samplerType: String?) -> Bool {
        guard let samplerType else { return true }
        return !samplerTypesWithoutStand.contains { $0.lowercased() == samplerType.lowercased() }
    }

    public static let generalGuidance = PlacementGuidance(
        name: "generalGuidance",
        version: 6,
        preferredIntakeHeightMeters: 1.0...1.5,
        bestIntakeHeightMeters: 1.2,
        acceptableIntakeHeightMeters: 0.7...1.8,
        supplyNotSuggestedWithinMeters: 1.0,
        supplyPreferredFromMeters: 2.0,
        supplyStreamHalfAngleDegrees: 30,
        supplyStreamReachMeters: 3.0,
        returnPreferredFromMeters: 1.0,
        returnWeakWithinMeters: 0.5,
        ventTypesWhereAirLeaves: [.returnAir, .exhaust],
        returnFullCreditUpToMeters: 2.0,
        returnFarMeters: 5.0,
        returnFarCredit: 0.25,
        returnFitsUpToMeters: 4.0,
        returnNearCredit: 0.5,
        returnAtGrilleCredit: 0.25,
        returnSupplySideMaximumCredit: 0.5,
        seatNotSuggestedWithinMeters: 0.6,
        seatPreferredMeters: 1.0...3.0,
        seatWeakBeyondMeters: 4.0,
        doorNotSuggestedWithinMeters: 1.0,
        doorPreferredFromMeters: 2.0,
        windowPreferredFromMeters: 1.0,
        openWindowNotSuggestedWithinMeters: 1.0,
        openWindowPreferredFromMeters: 2.0,
        wallNotSuggestedWithinMeters: 0.3,
        wallPreferredFromMeters: 0.5,
        cornerWithinMeters: 1.0,
        intakeClearanceMeters: 0.3,
        overheadClearanceMeters: 0.3,
        sourcePreferredFromMeters: 1.0,
        sourceCategories: ["stove", "oven", "refrigerator", "dishwasher", "washerDryer", "fireplace"],
        otherSamplerMinimumMeters: 2.0,
        standFootprintDiameterMeters: 0.6,
        maximumReachableIntakeHeightMeters: 1.8,
        relaxationOrder: [6, 4, 5, 2],
        relaxationOrderWithoutStand: [6, 4, 5, 2, 1],
        lowestFurnitureIntakeWithoutStandMeters: 0.40,
        weights: PlacementGuidanceWeights(
            breathingHeight: 20, supplyStream: 20, nearPeople: 15, towardReturn: 25,
            doorsAndWindows: 8, wallsAndCorners: 7, otherSources: 3, central: 2
        ),
        minimumSpacingBetweenSuggestionsMeters: 1.5,
        maximumSuggestions: 3,
        bestAvailableAboveWeaknessCount: 2,
        weakCredit: 0.5,
        facingFrontClearanceMeters: 0.5,
        facingTurnStepDegrees: 15,
        facingSupplyReachMeters: 3.0,
        facingSupplyHalfAngleDegrees: 30,
        facingBackClearanceMeters: 0.3,
        facingPeopleHalfAngleDegrees: 90,
        samplerTypesWithoutStand: ["AerosolSense"]
    )
}

/// Ranking weights out of 100. Principles 7 and 9 only remove spots, so they have no weight.
public struct PlacementGuidanceWeights: Codable, Equatable, Sendable {
    public var breathingHeight: Double
    public var supplyStream: Double
    public var nearPeople: Double
    public var towardReturn: Double
    public var doorsAndWindows: Double
    public var wallsAndCorners: Double
    public var otherSources: Double
    public var central: Double

    public init(
        breathingHeight: Double, supplyStream: Double, nearPeople: Double, towardReturn: Double,
        doorsAndWindows: Double, wallsAndCorners: Double, otherSources: Double, central: Double
    ) {
        self.breathingHeight = breathingHeight
        self.supplyStream = supplyStream
        self.nearPeople = nearPeople
        self.towardReturn = towardReturn
        self.doorsAndWindows = doorsAndWindows
        self.wallsAndCorners = wallsAndCorners
        self.otherSources = otherSources
        self.central = central
    }

    func weight(of principle: PlacementPrinciple) -> Double {
        switch principle {
        case .breathingHeight: return breathingHeight
        case .supplyStream: return supplyStream
        case .towardReturn: return towardReturn
        case .nearPeople: return nearPeople
        case .doorsAndWindows: return doorsAndWindows
        case .wallsAndCorners: return wallsAndCorners
        case .otherSources: return otherSources
        case .central: return central
        case .freeAir, .stableAndReachable: return 0
        }
    }
}
