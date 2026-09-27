/// Switches for features that may be turned off in the field (spec §92).
public struct FeatureFlags: Codable, Equatable, Sendable {
    public var automaticHVACDetection: Bool
    public var qualitativeAirflow: Bool
    public var airflowStreamlines: Bool
    /// Opt-in, because it keeps extra camera images on the device (spec §44).
    public var hvacTrainingDataCapture: Bool
    /// Reserved. ARWorldMap persistence is not implemented in this version.
    public var worldMapPersistence: Bool
    /// Suggests the type of a detected vent in the confirm sheet. The person always confirms.
    public var ventTypeSuggestion: Bool

    public init(
        automaticHVACDetection: Bool = true,
        qualitativeAirflow: Bool = true,
        airflowStreamlines: Bool = true,
        hvacTrainingDataCapture: Bool = false,
        worldMapPersistence: Bool = false,
        ventTypeSuggestion: Bool = true
    ) {
        self.automaticHVACDetection = automaticHVACDetection
        self.qualitativeAirflow = qualitativeAirflow
        self.airflowStreamlines = airflowStreamlines
        self.hvacTrainingDataCapture = hvacTrainingDataCapture
        self.worldMapPersistence = worldMapPersistence
        self.ventTypeSuggestion = ventTypeSuggestion
    }

    public static let defaults = FeatureFlags()
}

extension FeatureFlags {
    private enum CodingKeys: String, CodingKey {
        case automaticHVACDetection, qualitativeAirflow, airflowStreamlines, hvacTrainingDataCapture, worldMapPersistence, ventTypeSuggestion
    }

    /// Only `ventTypeSuggestion` may be missing: it was added after the bare-flags format was
    /// written to devices, and a missing key must not fail the whole decode (which would reset
    /// every other stored flag, see `FeatureFlagSnapshot.decodeLegacyFlags`).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            automaticHVACDetection: try container.decode(Bool.self, forKey: .automaticHVACDetection),
            qualitativeAirflow: try container.decode(Bool.self, forKey: .qualitativeAirflow),
            airflowStreamlines: try container.decode(Bool.self, forKey: .airflowStreamlines),
            hvacTrainingDataCapture: try container.decode(Bool.self, forKey: .hvacTrainingDataCapture),
            worldMapPersistence: try container.decode(Bool.self, forKey: .worldMapPersistence),
            ventTypeSuggestion: try container.decodeIfPresent(Bool.self, forKey: .ventTypeSuggestion) ?? FeatureFlags.defaults.ventTypeSuggestion
        )
    }
}
