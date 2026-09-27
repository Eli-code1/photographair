import Foundation

/// Whether the straight line from a supply to a spot passes through room geometry.
public enum PlacementLineOfSight: Codable, Hashable, Sendable {
    case clear
    /// The label of what is in the way ("F2", "W1") or "a wall".
    case blocked(by: String)
}

public enum PlacementOutlineSource: String, Codable, Sendable {
    case scannedFloor, estimatedFromWalls, notMeasured
}

/// A measured distance to one labeled feature ("D1 door 1.23 m").
public struct PlacementDistanceFact: Codable, Hashable, Sendable {
    public var label: String
    public var kind: String
    /// Rounded to centimeters, the same value the text shows. Nil when it could not be measured.
    public var meters: Double?
}

public struct PlacementVentFact: Codable, Hashable, Sendable {
    public var label: String
    public var type: HVACType
    public var meters: Double
    /// Angle between the vent's measured discharge direction and the line from the vent to the spot, in whole
    /// degrees (0 = pointing straight at the spot). Nil when the user did not set a direction.
    public var dischargeAngleDegrees: Int?
    /// Only for supplies.
    public var lineFromSupply: PlacementLineOfSight?
}

/// Every measured fact about one candidate spot. `lines` is the same content as plain sentences, used both in the
/// text for the language model and in the "Why here?" details.
public struct PlacementCandidateFacts: Codable, Equatable, Sendable, Identifiable {
    /// "C1", "C2", ... in position order. The order carries no ranking.
    public var id: String
    /// Center of the sampler's base on the surface, ARKit world meters.
    public var position: CodableVector3
    public var supportingObjectID: UUID?
    /// "floor" or "top of F3 table".
    public var surface: String
    public var surfaceHeightAboveFloorMeters: Double
    public var nearestWallMeters: Double?
    public var openings: [PlacementDistanceFact]
    public var vents: [PlacementVentFact]
    public var seats: [PlacementDistanceFact]
    public var placedSamplers: [PlacementDistanceFact]
    public var lines: [String]
}

public struct PlacementFurnitureFact: Codable, Hashable, Sendable {
    public var label: String
    public var category: String
    public var topHeightAboveFloorMeters: Double
    public var isSeat: Bool
}

public struct PlacementVentSummary: Codable, Hashable, Sendable {
    public var label: String
    public var type: HVACType
    public var directionMeasured: Bool
}

/// The objective description of a room that the language model reads: measured values only, no judgement.
/// Unknown values are "not measured", never a guess.
public struct PlacementRoomFacts: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var roomID: UUID
    public var isScanned: Bool
    public var samplerFootprint: PlacementSamplerFootprint
    public var floorAreaSquareMeters: Double?
    public var ceilingHeightMeters: Double?
    public var outline: PlacementOutlineSource
    public var wallCount: Int
    public var openings: [PlacementDistanceFact]
    public var furniture: [PlacementFurnitureFact]
    public var vents: [PlacementVentSummary]
    public var placedSamplerCount: Int
    public var candidates: [PlacementCandidateFacts]
    /// The full plain text given to the language model after `SamplerPlacementPrompt.instructions`.
    public var text: String
}
