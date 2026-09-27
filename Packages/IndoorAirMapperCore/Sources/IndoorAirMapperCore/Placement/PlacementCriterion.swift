import Foundation

/// How strong the backing for one placement criterion is. The advisor gives advice to scientists, so every
/// number it uses says where it came from and how much weight that origin deserves.
public enum PlacementEvidenceLevel: String, Codable, Sendable, CaseIterable {
    case standardOrAgencyGuidance
    case manufacturerInstruction
    case empiricalStudy
    case commonPractice
    case reasonedEstimate
}

/// One adjustable value with its citation. A lab replaces a criterion by changing all three together, so
/// exported advice always shows which value was used and on what grounds.
public struct PlacementCriterion<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var value: Value
    /// Short citation text, for example a standard's clause or a manual's page.
    public var source: String
    public var evidence: PlacementEvidenceLevel

    public init(_ value: Value, source: String = PlacementCriterionSource.provisional, evidence: PlacementEvidenceLevel = .reasonedEstimate) {
        self.value = value
        self.source = source
        self.evidence = evidence
    }
}

public enum PlacementCriterionSource {
    /// Carried by every value in the first criteria set until the literature review replaces it.
    public static let provisional = "Provisional default, to be replaced by the literature review."
}

/// Relative weights of the scoring factors. Only their ratios matter: the score is normalized by their sum,
/// so a lab can raise one weight without rescaling the rest.
public struct SamplerPlacementScoreWeights: Codable, Equatable, Sendable {
    public var height: Double
    public var supplyDistance: Double
    public var returnPath: Double
    public var centrality: Double
    public var wallClearance: Double
    public var openingClearance: Double
    public var existingSurface: Double
    public var coverage: Double

    public init(
        height: Double = 25,
        supplyDistance: Double = 20,
        returnPath: Double = 20,
        centrality: Double = 15,
        wallClearance: Double = 5,
        openingClearance: Double = 5,
        existingSurface: Double = 5,
        coverage: Double = 5
    ) {
        self.height = height
        self.supplyDistance = supplyDistance
        self.returnPath = returnPath
        self.centrality = centrality
        self.wallClearance = wallClearance
        self.openingClearance = openingClearance
        self.existingSurface = existingSurface
        self.coverage = coverage
    }

    private enum CodingKeys: String, CodingKey {
        case height, supplyDistance, returnPath, centrality, wallClearance, openingClearance, existingSurface, coverage
    }

    /// A missing weight keeps its default, so a lab file that only changes one weight still decodes.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SamplerPlacementScoreWeights()
        height = try container.decodeIfPresent(Double.self, forKey: .height) ?? defaults.height
        supplyDistance = try container.decodeIfPresent(Double.self, forKey: .supplyDistance) ?? defaults.supplyDistance
        returnPath = try container.decodeIfPresent(Double.self, forKey: .returnPath) ?? defaults.returnPath
        centrality = try container.decodeIfPresent(Double.self, forKey: .centrality) ?? defaults.centrality
        wallClearance = try container.decodeIfPresent(Double.self, forKey: .wallClearance) ?? defaults.wallClearance
        openingClearance = try container.decodeIfPresent(Double.self, forKey: .openingClearance) ?? defaults.openingClearance
        existingSurface = try container.decodeIfPresent(Double.self, forKey: .existingSurface) ?? defaults.existingSurface
        coverage = try container.decodeIfPresent(Double.self, forKey: .coverage) ?? defaults.coverage
    }
}
