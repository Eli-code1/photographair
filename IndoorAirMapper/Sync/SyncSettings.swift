import Foundation
import IndoorAirMapperCore

/// Task 81: the two switches of Settings, Sync, the time of the last send, whether this iPad's
/// Devices row is in, and what the last run left (task 90). Kept in `UserDefaults`; nil defaults (UI tests) keep them for the launch only.
struct SyncSettings {
    private let defaults: UserDefaults?
    private let cellularKey = "sync.useCellular"
    private let pausedKey = "sync.paused"
    private let lastSentKey = "sync.lastSentAt"
    private let deviceRowKey = "sync.deviceRowSentAt"
    private let workLeftKey = "sync.workLeft"
    /// Task b85a: kept with the answer (the same defaults, or the consent test's suite).
    private let offSweepSinceKey = "sync.offSweepSince"
    private let offMarksMigratedKey = "sync.offMarksMigrated"
    /// Where the answer to the policy is kept: the same defaults, or a suite of its own in a UI test.
    private let consentDefaults: UserDefaults?
    /// A UI test store with no consent test: this answer, for the launch only.
    private let launchConsent: ConsentRecord?

    init(defaults: UserDefaults?, consentDefaults: UserDefaults? = nil, launchConsent: ConsentRecord? = nil) {
        self.defaults = defaults
        self.consentDefaults = consentDefaults ?? defaults
        self.launchConsent = launchConsent
    }

    func load() -> Values {
        let consent = consentDefaults.flatMap(ConsentStore.load(from:)) ?? launchConsent
        let offSweepSince = consentDefaults?.object(forKey: offSweepSinceKey) as? Date
        let offMarksMigrated = consentDefaults?.bool(forKey: offMarksMigratedKey) ?? false
        guard let defaults else { return Values(consent: consent, offSweepSince: offSweepSince, offMarksMigrated: offMarksMigrated) }
        return Values(
            useCellular: defaults.bool(forKey: cellularKey),
            paused: defaults.bool(forKey: pausedKey),
            lastSentAt: defaults.object(forKey: lastSentKey) as? Date,
            deviceRowSentAt: defaults.object(forKey: deviceRowKey) as? Date,
            workLeft: (defaults.data(forKey: workLeftKey)).flatMap { try? JSONDecoder().decode(SyncWorkLeft.self, from: $0) } ?? .nothing,
            consent: consent,
            offSweepSince: offSweepSince,
            offMarksMigrated: offMarksMigrated
        )
    }

    func save(_ values: Values) {
        if let consentDefaults {
            // The walk that is still owed goes in before the answer that asks for it (task b85a).
            consentDefaults.set(values.offSweepSince, forKey: offSweepSinceKey)
            consentDefaults.set(values.offMarksMigrated, forKey: offMarksMigratedKey)
            if let consent = values.consent { ConsentStore.save(consent, to: consentDefaults) }
        }
        guard let defaults else { return }
        defaults.set(values.useCellular, forKey: cellularKey)
        defaults.set(values.paused, forKey: pausedKey)
        defaults.set(values.lastSentAt, forKey: lastSentKey)
        defaults.set(values.deviceRowSentAt, forKey: deviceRowKey)
        defaults.set(try? JSONEncoder().encode(values.workLeft), forKey: workLeftKey)
    }

    struct Values: Equatable, Sendable {
        var useCellular = false
        var paused = false
        var lastSentAt: Date?
        var deviceRowSentAt: Date?
        /// Task 90: what the last run left, for the refresh task of a launch in the background.
        var workLeft: SyncWorkLeft = .nothing
        /// The person's answer to the policy.
        var consent: ConsentRecord?
        /// Task b85a: sending was turned on again after an off time that began then, and the walk that
        /// marks what was recorded in it has not finished yet: nothing goes until it has.
        var offSweepSince: Date?
        /// Task b85a: the first launch of this build has marked what an existing "no" asks for.
        var offMarksMigrated = false
    }
}
