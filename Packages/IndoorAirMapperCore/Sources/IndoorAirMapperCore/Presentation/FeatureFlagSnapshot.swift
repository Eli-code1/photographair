import Foundation

/// Root of the feature-flag data kept in `UserDefaults` (spec §92). Separate from `FeatureFlags`,
/// which is a fixed contract type, because that JSON blob needs its own schema version and its own
/// tolerant decoding: a flag added in a later build must not make every earlier toggle reset to its
/// default just because decoding the whole object failed.
public struct FeatureFlagSnapshot: Equatable, Sendable {
    public var flags: FeatureFlags
    public var developerDiagnostics: Bool

    public init(flags: FeatureFlags = .defaults, developerDiagnostics: Bool = false) {
        self.flags = flags
        self.developerDiagnostics = developerDiagnostics
    }
}

extension FeatureFlagSnapshot: Codable {
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, flags, developerDiagnostics
    }

    private enum FlagsCodingKeys: String, CodingKey {
        case automaticHVACDetection, qualitativeAirflow, airflowStreamlines, hvacTrainingDataCapture, worldMapPersistence, ventTypeSuggestion
        // Task 59: kept across launches. The owner switches the picture saving on once and scans
        // rooms over days. `scanVentHighlights` is kept since build 56: the device test of
        // 2026-10-11 showed the scan keeps working under the outlines, and it is on by default.
        // Task 60: `ventDetector` is on by default, so a snapshot without its key reads it as on.
        case ventDetector, datasetFrameCapture, scanVentHighlights
    }

    /// A missing individual flag inside `flags`, or a missing `developerDiagnostics`, falls back to
    /// `FeatureFlags.defaults` field by field, so the other stored flags are never disturbed. An
    /// unknown key anywhere is ignored: it is simply never looked up. The `flags` key itself is
    /// required (its absence means this is the pre-snapshot bare `FeatureFlags` document, which
    /// `FeatureFlagSnapshot.decode(_:)` must also turn into `nil` so the caller falls back to
    /// `decodeLegacyFlags(_:)` instead of quietly losing every stored flag). A `schemaVersion` under 1
    /// throws; any other is read (audit APP-6).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let storedVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.snapshotVersion
        // Audit APP-6: its own version, and any from 1 up is read field by field (an unknown flag is skipped, a
        // missing one takes its default), so neither a raise of the app-wide schema version nor an older build over a
        // newer one resets the switches.
        guard storedVersion >= 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion, in: container,
                debugDescription: "Unsupported feature flag schema version \(storedVersion)."
            )
        }

        var flags = FeatureFlags.defaults
        let flagsContainer = try container.nestedContainer(keyedBy: FlagsCodingKeys.self, forKey: .flags)
        flags.automaticHVACDetection = try flagsContainer.decodeIfPresent(Bool.self, forKey: .automaticHVACDetection) ?? flags.automaticHVACDetection
        flags.qualitativeAirflow = try flagsContainer.decodeIfPresent(Bool.self, forKey: .qualitativeAirflow) ?? flags.qualitativeAirflow
        flags.airflowStreamlines = try flagsContainer.decodeIfPresent(Bool.self, forKey: .airflowStreamlines) ?? flags.airflowStreamlines
        flags.hvacTrainingDataCapture = try flagsContainer.decodeIfPresent(Bool.self, forKey: .hvacTrainingDataCapture) ?? flags.hvacTrainingDataCapture
        // Task 53: the flag never had a switch in Settings, so a stored value is the default of
        // the build that wrote it (false before task 53), never a choice. It is not read.
        _ = try flagsContainer.decodeIfPresent(Bool.self, forKey: .worldMapPersistence)
        flags.ventTypeSuggestion = try flagsContainer.decodeIfPresent(Bool.self, forKey: .ventTypeSuggestion) ?? flags.ventTypeSuggestion
        flags.ventDetector = try flagsContainer.decodeIfPresent(Bool.self, forKey: .ventDetector) ?? flags.ventDetector
        flags.datasetFrameCapture = try flagsContainer.decodeIfPresent(Bool.self, forKey: .datasetFrameCapture) ?? flags.datasetFrameCapture
        flags.scanVentHighlights = try flagsContainer.decodeIfPresent(Bool.self, forKey: .scanVentHighlights) ?? flags.scanVentHighlights
        self.flags = flags
        self.developerDiagnostics = try container.decodeIfPresent(Bool.self, forKey: .developerDiagnostics) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.snapshotVersion, forKey: .schemaVersion)
        var flagsContainer = container.nestedContainer(keyedBy: FlagsCodingKeys.self, forKey: .flags)
        try flagsContainer.encode(flags.automaticHVACDetection, forKey: .automaticHVACDetection)
        try flagsContainer.encode(flags.qualitativeAirflow, forKey: .qualitativeAirflow)
        try flagsContainer.encode(flags.airflowStreamlines, forKey: .airflowStreamlines)
        try flagsContainer.encode(flags.hvacTrainingDataCapture, forKey: .hvacTrainingDataCapture)
        try flagsContainer.encode(flags.worldMapPersistence, forKey: .worldMapPersistence)
        try flagsContainer.encode(flags.ventTypeSuggestion, forKey: .ventTypeSuggestion)
        try flagsContainer.encode(flags.ventDetector, forKey: .ventDetector)
        try flagsContainer.encode(flags.datasetFrameCapture, forKey: .datasetFrameCapture)
        try flagsContainer.encode(flags.scanVentHighlights, forKey: .scanVentHighlights)
        try container.encode(developerDiagnostics, forKey: .developerDiagnostics)
    }
}

extension FeatureFlagSnapshot {
    /// `nil` for anything the tolerant `init(from:)` above cannot make sense of: an unsupported
    /// schema version, or data that fails to decode at all (corrupt, truncated, not JSON). Callers
    /// fall back to `FeatureFlags.defaults` and log once; they never retry or guess at a shape.
    /// Audit APP-6: the switches' own format version, apart from `SchemaVersion.current` of the project files.
    public static let snapshotVersion = 1

    public static func decode(_ data: Data) -> FeatureFlagSnapshot? {
        try? JSONCoding.decoder().decode(FeatureFlagSnapshot.self, from: data)
    }

    /// The format written before this snapshot existed: a bare `FeatureFlags` object with no
    /// wrapper, no schema version, and no developer-diagnostics switch. Tried once, after
    /// `decode(_:)` fails, so a user who already toggled a flag under the old format keeps it.
    public static func decodeLegacyFlags(_ data: Data) -> FeatureFlagSnapshot? {
        guard var flags = try? JSONCoding.decoder().decode(FeatureFlags.self, from: data) else { return nil }
        // As in `init(from:)`: a stored worldMapPersistence was never a choice.
        flags.worldMapPersistence = FeatureFlags.defaults.worldMapPersistence
        return FeatureFlagSnapshot(flags: flags, developerDiagnostics: false)
    }
}
