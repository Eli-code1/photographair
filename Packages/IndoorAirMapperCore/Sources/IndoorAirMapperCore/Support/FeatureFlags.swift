/// Switches for features that may be turned off in the field (spec §92).
public struct FeatureFlags: Codable, Equatable, Sendable {
    public var automaticHVACDetection: Bool
    public var qualitativeAirflow: Bool
    public var airflowStreamlines: Bool
    /// Opt-in, because it keeps extra camera images on the device (spec §44).
    public var hvacTrainingDataCapture: Bool
    /// Task 53: the world map of a scan is saved, and "Annotate in AR" can find the room again
    /// on a later visit.
    public var worldMapPersistence: Bool
    /// Suggests the type of a detected vent in the confirm sheet. The person always confirms.
    public var ventTypeSuggestion: Bool
    /// Diagnostics only: outlines of seen vents drawn over the RoomPlan scan. Off until it is
    /// proven on a device that the scan keeps working with it on.
    public var scanVentHighlights: Bool
    /// Task 59, Diagnostics only: the trained vent detector proposes candidate boxes next to the
    /// rectangle search (`HVACDetectorSettings`). Task 60: on by default, the owner's decision
    /// ("Bring in the trained detector please!!"), though on the owner's real crops it fired on junk too and
    /// it was not yet measured on real camera images. The Diagnostics switch turns it off.
    public var ventDetector: Bool
    /// Task 59, Diagnostics only: a scan saves one camera picture every 2 seconds into the room
    /// folder for the owner's dataset (`DatasetFrames`). Off: it keeps camera images of the room.
    public var datasetFrameCapture: Bool

    public init(
        automaticHVACDetection: Bool = true,
        qualitativeAirflow: Bool = true,
        airflowStreamlines: Bool = true,
        hvacTrainingDataCapture: Bool = false,
        worldMapPersistence: Bool = true,
        ventTypeSuggestion: Bool = true,
        scanVentHighlights: Bool = true,
        ventDetector: Bool = true,
        datasetFrameCapture: Bool = true
    ) {
        self.automaticHVACDetection = automaticHVACDetection
        self.qualitativeAirflow = qualitativeAirflow
        self.airflowStreamlines = airflowStreamlines
        self.hvacTrainingDataCapture = hvacTrainingDataCapture
        self.worldMapPersistence = worldMapPersistence
        self.ventTypeSuggestion = ventTypeSuggestion
        self.scanVentHighlights = scanVentHighlights
        self.ventDetector = ventDetector
        self.datasetFrameCapture = datasetFrameCapture
    }

    public static let defaults = FeatureFlags()
}

extension FeatureFlags {
    private enum CodingKeys: String, CodingKey {
        case automaticHVACDetection, qualitativeAirflow, airflowStreamlines, hvacTrainingDataCapture, worldMapPersistence, ventTypeSuggestion, scanVentHighlights
        case ventDetector, datasetFrameCapture
    }

    /// Only `ventTypeSuggestion`, `scanVentHighlights`, `ventDetector`, and `datasetFrameCapture` may be missing: it was added after the bare-flags format was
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
            ventTypeSuggestion: try container.decodeIfPresent(Bool.self, forKey: .ventTypeSuggestion) ?? FeatureFlags.defaults.ventTypeSuggestion,
            scanVentHighlights: try container.decodeIfPresent(Bool.self, forKey: .scanVentHighlights) ?? FeatureFlags.defaults.scanVentHighlights,
            ventDetector: try container.decodeIfPresent(Bool.self, forKey: .ventDetector) ?? FeatureFlags.defaults.ventDetector,
            datasetFrameCapture: try container.decodeIfPresent(Bool.self, forKey: .datasetFrameCapture) ?? FeatureFlags.defaults.datasetFrameCapture
        )
    }
}
