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
    /// Task 94 (code audit SYNC-14): the iPad ID the Devices row was sent for.
    private let deviceRowForKey = "sync.deviceRowSentFor"
    private let workLeftKey = "sync.workLeft"
    /// Task b85a: kept with the answer (the same defaults, or the consent test's suite).
    private let offMigrationDecidedKey = "sync.offMigrationDecided"
    private let offMigrationOwedSinceKey = "sync.offMigrationOwedSince"
    private let offSweepSinceKey = "sync.offSweepSince"
    /// The walked off times, start and end in turn (plain dates, so nothing can fail to decode).
    private let offLogWindowsKey = "sync.offLogWindows"
    /// Task 88 (code audit H2): when sending first went off.
    private let offSinceKey = "sync.offSince"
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
        let offState = loadOffState()
        guard let defaults else { return Values(consent: consent, offState: offState) }
        return Values(
            useCellular: defaults.bool(forKey: cellularKey),
            paused: defaults.bool(forKey: pausedKey),
            lastSentAt: defaults.object(forKey: lastSentKey) as? Date,
            deviceRowSentAt: defaults.object(forKey: deviceRowKey) as? Date,
            deviceRowSentFor: defaults.string(forKey: deviceRowForKey),
            workLeft: (defaults.data(forKey: workLeftKey)).flatMap { try? JSONDecoder().decode(SyncWorkLeft.self, from: $0) } ?? .nothing,
            consent: consent,
            offState: offState
        )
    }

    private func loadOffState() -> SyncOffState {
        guard let consentDefaults else { return SyncOffState() }
        let dates = consentDefaults.array(forKey: offLogWindowsKey) as? [Date] ?? []
        let windows = stride(from: 0, to: dates.count - 1, by: 2).map { DateInterval(start: dates[$0], end: max(dates[$0], dates[$0 + 1])) }
        return SyncOffState(
            migrationDecided: consentDefaults.bool(forKey: offMigrationDecidedKey),
            migrationOwedSince: consentDefaults.object(forKey: offMigrationOwedSinceKey) as? Date,
            walkOwedSince: consentDefaults.object(forKey: offSweepSinceKey) as? Date,
            logWindows: windows,
            offSince: consentDefaults.object(forKey: offSinceKey) as? Date
        )
    }

    func save(_ values: Values) {
        if let consentDefaults {
            // The walk that is still owed goes in before the answer that asks for it (task b85a).
            consentDefaults.set(values.offState.migrationDecided, forKey: offMigrationDecidedKey)
            consentDefaults.set(values.offState.migrationOwedSince, forKey: offMigrationOwedSinceKey)
            consentDefaults.set(values.offState.walkOwedSince, forKey: offSweepSinceKey)
            consentDefaults.set(values.offState.logWindows.flatMap { [$0.start, $0.end] }, forKey: offLogWindowsKey)
            consentDefaults.set(values.offState.offSince, forKey: offSinceKey)
            if let consent = values.consent { ConsentStore.save(consent, to: consentDefaults) }
        }
        guard let defaults else { return }
        defaults.set(values.useCellular, forKey: cellularKey)
        defaults.set(values.paused, forKey: pausedKey)
        defaults.set(values.lastSentAt, forKey: lastSentKey)
        defaults.set(values.deviceRowSentAt, forKey: deviceRowKey)
        defaults.set(values.deviceRowSentFor, forKey: deviceRowForKey)
        defaults.set(try? JSONEncoder().encode(values.workLeft), forKey: workLeftKey)
    }

    struct Values: Equatable, Sendable {
        var useCellular = false
        var paused = false
        var lastSentAt: Date?
        var deviceRowSentAt: Date?
        /// Task 94 (code audit SYNC-14).
        var deviceRowSentFor: String?
        /// Task 90: what the last run left, for the refresh task of a launch in the background.
        var workLeft: SyncWorkLeft = .nothing
        /// The person's answer to the policy.
        var consent: ConsentRecord?
        /// Task b85a: the walks owed and the walked off times (`SyncOffState`).
        var offState = SyncOffState()
    }
}
