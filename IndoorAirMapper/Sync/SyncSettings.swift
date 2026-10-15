import Foundation
import IndoorAirMapperCore

/// Task 81: the two switches of Settings, Sync, the time of the last send and whether this iPad's
/// Devices row is in. Kept in `UserDefaults`; nil defaults (UI tests) keep them for the launch only.
struct SyncSettings {
    private let defaults: UserDefaults?
    private let cellularKey = "sync.useCellular"
    private let pausedKey = "sync.paused"
    private let lastSentKey = "sync.lastSentAt"
    private let deviceRowKey = "sync.deviceRowSentAt"

    init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    func load() -> Values {
        guard let defaults else { return Values() }
        return Values(
            useCellular: defaults.bool(forKey: cellularKey),
            paused: defaults.bool(forKey: pausedKey),
            lastSentAt: defaults.object(forKey: lastSentKey) as? Date,
            deviceRowSentAt: defaults.object(forKey: deviceRowKey) as? Date
        )
    }

    func save(_ values: Values) {
        guard let defaults else { return }
        defaults.set(values.useCellular, forKey: cellularKey)
        defaults.set(values.paused, forKey: pausedKey)
        defaults.set(values.lastSentAt, forKey: lastSentKey)
        defaults.set(values.deviceRowSentAt, forKey: deviceRowKey)
    }

    struct Values: Equatable, Sendable {
        var useCellular = false
        var paused = false
        var lastSentAt: Date?
        var deviceRowSentAt: Date?
    }
}
