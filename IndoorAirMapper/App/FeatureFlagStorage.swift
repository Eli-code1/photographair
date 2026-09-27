import Foundation
import IndoorAirMapperCore

/// Keeps the Settings toggles across launches, so a feature switched off in the field stays off (spec §92).
struct FeatureFlagStorage {
    private let key = "featureFlags"

    func load() -> FeatureFlags {
        guard let data = UserDefaults.standard.data(forKey: key) else { return .defaults }
        do {
            return try JSONCoding.decoder().decode(FeatureFlags.self, from: data)
        } catch {
            AppLog.app.error("Stored feature flags could not be read, using defaults: \(error.localizedDescription, privacy: .public)")
            return .defaults
        }
    }

    func save(_ flags: FeatureFlags) {
        do {
            UserDefaults.standard.set(try JSONCoding.encoder().encode(flags), forKey: key)
        } catch {
            AppLog.app.error("Feature flags could not be saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
