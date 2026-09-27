import Foundation

/// Why a spot is good. Each reason is one scoring factor that clearly favored the spot. `valueMeters` is the
/// measured distance or height behind it, when there is one, so the text layer can say "about 2.3 m".
public enum PlacementReasonKind: String, Codable, Sendable, CaseIterable {
    case inBreathingZone
    case awayFromSupplies
    case onPathTowardReturn
    case nearRoomCenter
    case clearOfWalls
    case clearOfDoorsAndWindows
    case onExistingSurface
    case addsCoverage
}

public struct PlacementReason: Codable, Hashable, Sendable {
    public var kind: PlacementReasonKind
    public var valueMeters: Double?

    public init(kind: PlacementReasonKind, valueMeters: Double? = nil) {
        self.kind = kind
        self.valueMeters = valueMeters
    }
}

/// What the user should know before trusting a suggestion: missing inputs and weaker aspects of the spot.
public enum PlacementCaution: String, Codable, Sendable, CaseIterable {
    case noVentsMarked
    case noSupplyMarked
    case noReturnMarked
    case noAirflowEstimate
    case belowBreathingZone
    case aboveBreathingZone
    case requiresStand
    case intakeHeightEstimated
    case samplerTypeUnknown
    case roomOutlineEstimated
}

/// Why a candidate spot was dropped. Counted per advice, so an empty result can say why nothing was found.
public enum PlacementRejectionKind: String, Codable, Sendable, CaseIterable {
    case unsuitableSurface
    case surfaceTooSmall
    case outsideRoom
    case heightOutsideAcceptableRange
    case tooCloseToSupply
    case insideSupplyJet
    case tooCloseToReturn
    case tooCloseToDoorOrWindow
    case tooCloseToWall
    case tooCloseToExistingSampler
    case blockedByObject
}

public struct PlacementRejectionTally: Codable, Hashable, Sendable {
    public var kind: PlacementRejectionKind
    /// Number of candidate spots (or, for the two surface kinds, objects) that failed this check.
    public var count: Int

    public init(kind: PlacementRejectionKind, count: Int) {
        self.kind = kind
        self.count = count
    }
}

/// Every suggestion is advice from software, never an observation (spec §4, §176).
public struct SuggestionProvenance: Codable, Hashable, Sendable {
    public var method: String
    public var estimated: Bool
    public var criteriaName: String
    public var criteriaVersion: Int

    public init(method: String = SuggestionProvenance.ruleBasedMethod, estimated: Bool = true, criteriaName: String, criteriaVersion: Int) {
        self.method = method
        self.estimated = estimated
        self.criteriaName = criteriaName
        self.criteriaVersion = criteriaVersion
    }

    public static let ruleBasedMethod = "ruleBasedPlacementAdvisor"
}

/// A "Suggested placement". It is never stored as an annotation. Only a sampler the user places himself (or
/// accepts from here, recorded as `manualEntry` with a note) becomes one.
public struct SamplerPlacementSuggestion: Codable, Equatable, Sendable, Identifiable {
    /// Deterministic from the room and the position, so the same room gives the same IDs on every run.
    public var id: UUID
    /// The AIR INTAKE position, in ARKit world meters.
    public var position: CodableVector3
    /// Nil when a stand is required.
    public var supportingObjectID: UUID?
    public var supportingObjectCategory: String?
    public var requiresStand: Bool
    public var heightAboveFloorMeters: Double
    public var level: HVACConfidenceLevel
    /// Strongest first.
    public var reasons: [PlacementReason]
    public var cautions: [PlacementCaution]
    /// One plain sentence for the list, built from the strongest reason and where the spot is.
    public var headline: String
    /// Every reason and caution as a plain sentence, for the "Why here?" view.
    public var details: [String]
    public var provenance: SuggestionProvenance

    public init(
        id: UUID,
        position: CodableVector3,
        supportingObjectID: UUID?,
        supportingObjectCategory: String?,
        requiresStand: Bool,
        heightAboveFloorMeters: Double,
        level: HVACConfidenceLevel,
        reasons: [PlacementReason],
        cautions: [PlacementCaution],
        headline: String,
        details: [String],
        provenance: SuggestionProvenance
    ) {
        self.id = id
        self.position = position
        self.supportingObjectID = supportingObjectID
        self.supportingObjectCategory = supportingObjectCategory
        self.requiresStand = requiresStand
        self.heightAboveFloorMeters = heightAboveFloorMeters
        self.level = level
        self.reasons = reasons
        self.cautions = cautions
        self.headline = headline
        self.details = details
        self.provenance = provenance
    }
}

public struct SamplerPlacementAdvice: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var roomID: UUID
    /// Best first, at most `criteria.maximumSuggestions`.
    public var suggestions: [SamplerPlacementSuggestion]
    /// One plain sentence (two at most) for the whole room, including the honest cases.
    public var summary: String
    /// Plain sentences about what limited the advice.
    public var notes: [String]
    public var rejections: [PlacementRejectionTally]
    public var criteria: SamplerPlacementCriteria
    public var generatedAt: Date

    public init(
        schemaVersion: Int = SchemaVersion.current,
        roomID: UUID,
        suggestions: [SamplerPlacementSuggestion],
        summary: String,
        notes: [String],
        rejections: [PlacementRejectionTally],
        criteria: SamplerPlacementCriteria,
        generatedAt: Date
    ) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.suggestions = suggestions
        self.summary = summary
        self.notes = notes
        self.rejections = rejections
        self.criteria = criteria
        self.generatedAt = generatedAt
    }
}
