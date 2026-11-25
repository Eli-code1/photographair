import Foundation
import Observation
import IndoorAirMapperCore

/// Task b94: keeps PhotographAir's page in the iPad's Settings app (`Resources/Settings.bundle`) and the
/// app's own switches the same. The rule is `SettingsAppMirror` in the package; this type only reads and
/// writes `UserDefaults.standard` and the app's two stores.
///
/// A pass runs when the app starts, when it comes to the front, at every defaults change (the Settings app's
/// writes arrive that way too) and at every change of one of the app's values. A pass writes nothing when
/// both sides agree, so the writes it makes settle after one more pass and never loop.
///
/// Only the live app has one: UI tests and the iPad's self-driving mode keep their switches for the launch
/// and never touch the real defaults.
@MainActor final class SettingsAppMirrorLink {
    private weak var environment: AppEnvironment?
    private let defaults: UserDefaults
    private var defaultsObserver: NSObjectProtocol?
    private var passQueued = false
    private var started = false

    /// Audit PRES-8: read at launch, before the app's stores save anything. Only the first pass of a build uses it.
    private let appHoldsChoices: Bool

    init(environment: AppEnvironment, appHoldsChoices: Bool, defaults: UserDefaults = .standard) {
        self.environment = environment
        self.appHoldsChoices = appHoldsChoices
        self.defaults = defaults
    }

    /// The first pass of this build writes the app's values out and changes nothing in the app, unless this is a new
    /// install whose Settings app page was changed before the first launch (audit PRES-8).
    func start() {
        guard !started else { return }
        started = true
        writeVersion()
        pass(reason: "start")
        watchTheAppsValues()
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.queuePass(reason: "defaults changed") }
        }
    }

    /// The person may have changed a switch in the Settings app while the app was away.
    func appCameToTheFront() {
        guard started else { return }
        writeVersion()
        pass(reason: "came to the front")
    }

    private var appValues: SettingsAppMirror.Values? {
        guard let environment else { return nil }
        return SettingsAppMirror.Values(flags: environment.featureFlags, useCellular: environment.syncEngine.useCellular,
                                        paused: environment.syncEngine.paused)
    }

    /// Several defaults writes in a row ask for one pass.
    private func queuePass(reason: String) {
        guard !passQueued else { return }
        passQueued = true
        Task { @MainActor in
            passQueued = false
            pass(reason: reason)
        }
    }

    private func pass(reason: String) {
        guard let environment, let app = appValues else { return }
        var mirror: [String: Bool] = [:]
        for item in SettingsAppMirror.Switch.allCases {
            if let value = defaults.object(forKey: item.key) as? Bool { mirror[item.key] = value }
        }
        let lastWritten = defaults.dictionary(forKey: SettingsAppMirror.lastWrittenKey) as? [String: Bool]
        let outcome = SettingsAppMirror.reconcile(app: app, mirror: mirror, lastWritten: lastWritten, appHoldsChoices: appHoldsChoices)
        if lastWritten == nil {
            AppLog.record("settings", "first pass of this build appHoldsChoices=\(appHoldsChoices) settingsAppKeys=\(mirror.count)")
        }

        if outcome.appChanged {
            let changed = SettingsAppMirror.Switch.allCases.filter { app[$0] != outcome.app[$0] }
            AppLog.record("settings", "from the Settings app (\(reason)): "
                + changed.map { "\($0.rawValue)=\(outcome.app[$0])" }.joined(separator: " "))
            let flags = outcome.app.applied(to: environment.featureFlags)
            if flags != environment.featureFlags { environment.featureFlags = flags }
            let sync = environment.syncEngine
            if sync.useCellular != outcome.app.useCellular { sync.useCellular = outcome.app.useCellular }
            if sync.paused != outcome.app.paused { sync.paused = outcome.app.paused }
        }
        // The mirror goes in before what the app last wrote, so a pass between the two would only find the
        // app's own value in the Settings app and take it again.
        if !outcome.mirrorWrites.isEmpty {
            AppLog.record("settings", "to the Settings app (\(reason)): "
                + outcome.mirrorWrites.keys.sorted().map { "\($0)=\(outcome.mirrorWrites[$0] ?? false)" }.joined(separator: " "))
            for (key, value) in outcome.mirrorWrites { defaults.set(value, forKey: key) }
        }
        if let written = outcome.lastWritten {
            defaults.set(written, forKey: SettingsAppMirror.lastWrittenKey)
        }
    }

    /// Re-armed after every change, as `HVACDetectionPipeline.observeFeatureFlags` does. The change is read
    /// in a task, after the new value is set.
    private func watchTheAppsValues() {
        _ = withObservationTracking {
            appValues
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.watchTheAppsValues()
                self?.queuePass(reason: "changed in the app")
            }
        }
    }

    /// The read-only Version row: "0.2.0 (85)".
    private func writeVersion() {
        let info = Bundle.main.infoDictionary
        let value = SettingsAppMirror.versionValue(version: info?["CFBundleShortVersionString"] as? String ?? "",
                                                   build: info?["CFBundleVersion"] as? String ?? "")
        if defaults.string(forKey: SettingsAppMirror.versionKey) != value {
            defaults.set(value, forKey: SettingsAppMirror.versionKey)
        }
    }
}
