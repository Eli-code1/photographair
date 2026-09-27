/// Switches for features that may be turned off in the field (spec §92).
public struct FeatureFlags: Codable, Equatable, Sendable {
    public var automaticHVACDetection: Bool
    public var qualitativeAirflow: Bool
    public var airflowStreamlines: Bool
    /// Opt-in, because it keeps extra camera images on the device (spec §44).
    public var hvacTrainingDataCapture: Bool
    /// Reserved. ARWorldMap persistence is not implemented in this version.
    public var worldMapPersistence: Bool

    public init(
        automaticHVACDetection: Bool = true,
        qualitativeAirflow: Bool = true,
        airflowStreamlines: Bool = true,
        hvacTrainingDataCapture: Bool = false,
        worldMapPersistence: Bool = false
    ) {
        self.automaticHVACDetection = automaticHVACDetection
        self.qualitativeAirflow = qualitativeAirflow
        self.airflowStreamlines = airflowStreamlines
        self.hvacTrainingDataCapture = hvacTrainingDataCapture
        self.worldMapPersistence = worldMapPersistence
    }

    public static let defaults = FeatureFlags()
}
