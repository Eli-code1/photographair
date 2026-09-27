import Foundation
import IndoorAirMapperCore

/// Keeps the Settings toggles across launches, so a feature switched off in the field stays off
/// (spec §92). The tolerant, versioned decoding that makes this survive a flag added in a later
/// build lives in the package as `FeatureFlagSnapshot`; this type only knows about `UserDefaults`.
struct FeatureFlagStorage {
    private let key = "featureFlags"

    func load() -> (flags: FeatureFlags, developerDiagnostics: Bool) {
        guard let data = UserDefaults.standard.data(forKey: key) else { return (.defaults, false) }
        if let snapshot = FeatureFlagSnapshot.decode(data) {
            return (snapshot.flags, snapshot.developerDiagnostics)
        }
        // The format saved before schemaVersion existed: a bare FeatureFlags object. Migrate it once
        // so a person who already toggled a flag under the old format does not lose it, and so the
        // next load takes the fast path above.
        if let legacy = FeatureFlagSnapshot.decodeLegacyFlags(data) {
            save(legacy.flags, developerDiagnostics: legacy.developerDiagnostics)
            return (legacy.flags, legacy.developerDiagnostics)
        }
        AppLog.app.error("Stored feature flags could not be read, using defaults.")
        return (.defaults, false)
    }

    func save(_ flags: FeatureFlags, developerDiagnostics: Bool) {
        let snapshot = FeatureFlagSnapshot(flags: flags, developerDiagnostics: developerDiagnostics)
        do {
            UserDefaults.standard.set(try JSONCoding.encoder().encode(snapshot), forKey: key)
        } catch {
            AppLog.app.error("Feature flags could not be saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
