import Foundation

/// Task b94 (the owner, 2026-11-08: "I don't like the idea people have to dig through in app settings"): the
/// app's main switches also on PhotographAir's page in the iPad's Settings app (`Settings.bundle/Root.plist`).
///
/// The app keeps its own stores as they were (`featureFlags` and `sync.useCellular`, `sync.paused`), so
/// nothing a person already set changes. The Settings app reads and writes a mirror of them in the standard
/// defaults, under `settingsApp.<name>`. The app also keeps what it last wrote there (`lastWrittenKey`):
/// a mirror value that differs from it was changed in the Settings app and goes into the app; an app value
/// that differs from it was changed in the app and is written out. Nothing is written when both sides
/// agree, so a write never sets off another.
public enum SettingsAppMirror {
    /// The switches on the Settings app page, in their order there.
    public enum Switch: String, CaseIterable, Sendable {
        case syncOverCellular, pauseSync, saveScanPictures, saveVentPictures, suggestVentTypes

        /// Where the Settings app keeps it.
        public var key: String { "settingsApp." + rawValue }

        /// Its label on the Settings app page, in the Settings app's Title Case.
        public var label: String {
            switch self {
            case .syncOverCellular: return "Sync over Cellular"
            case .pauseSync: return "Pause Sync"
            case .saveScanPictures: return "Save Scan Pictures"
            case .saveVentPictures: return "Save Vent Pictures"
            case .suggestVentTypes: return "Suggest Vent Types"
            }
        }

        /// The same switch in the app's own Settings.
        public var inAppText: String {
            switch self {
            case .syncOverCellular: return SyncText.cellularSwitch
            case .pauseSync: return SyncText.pauseSwitch
            case .saveScanPictures: return SettingsText.saveScanPicturesSwitch
            case .saveVentPictures: return SettingsText.saveVentPicturesSwitch
            case .suggestVentTypes: return VentSuggestionText.settingsToggle
            }
        }
    }

    /// The groups of the Settings app page, in their order there.
    public enum Group: CaseIterable, Sendable {
        case sync, scans

        public var title: String {
            switch self {
            case .sync: return SyncText.sectionTitle
            case .scans: return "Scans"
            }
        }

        public var switches: [Switch] {
            switch self {
            case .sync: return [.syncOverCellular, .pauseSync]
            case .scans: return [.saveScanPictures, .saveVentPictures, .suggestVentTypes]
            }
        }
    }

    /// The read-only Version row, written by the app at every start.
    public static let versionKey = "settingsApp.version"
    public static let versionLabel = "Version"
    public static let aboutTitle = "About"
    /// Under the Sync group: the Settings app shows these two even while the app sends nothing.
    public static let syncFooter = "These work while \(ConsentText.settingsSwitch) is on in the app."
    /// What the app last wrote to the mirror, one value per switch key. Not a switch, so not `settingsApp.`.
    public static let lastWrittenKey = "settingsAppMirror.lastWritten"

    /// "0.2.0 (85)", as the Settings app shows versions.
    public static func versionValue(version: String, build: String) -> String {
        "\(version) (\(build))"
    }

    /// Every text of the Settings app page.
    public static var allTexts: [String] {
        Group.allCases.map(\.title) + Switch.allCases.map(\.label) + [syncFooter, aboutTitle, versionLabel]
    }

    /// The five switches' values, as the app holds them.
    public struct Values: Equatable, Sendable {
        public var useCellular: Bool
        public var paused: Bool
        public var saveScanPictures: Bool
        public var saveVentPictures: Bool
        public var suggestVentTypes: Bool

        public init(useCellular: Bool, paused: Bool, saveScanPictures: Bool, saveVentPictures: Bool, suggestVentTypes: Bool) {
            self.useCellular = useCellular
            self.paused = paused
            self.saveScanPictures = saveScanPictures
            self.saveVentPictures = saveVentPictures
            self.suggestVentTypes = suggestVentTypes
        }

        /// From the app's two stores: the feature flags and the two sync switches.
        public init(flags: FeatureFlags, useCellular: Bool, paused: Bool) {
            self.init(useCellular: useCellular, paused: paused, saveScanPictures: flags.datasetFrameCapture,
                      saveVentPictures: flags.hvacTrainingDataCapture, suggestVentTypes: flags.ventTypeSuggestion)
        }

        /// From the mirror's keys; a key that is missing takes its value from `fallback`.
        public init(entries: [String: Bool], missingFrom fallback: Values) {
            self = fallback
            for item in Switch.allCases {
                if let value = entries[item.key] { self[item] = value }
            }
        }

        /// The app's values before anyone changed them (a new install).
        public static let appDefaults = Values(flags: .defaults, useCellular: false, paused: false)

        public subscript(item: Switch) -> Bool {
            get {
                switch item {
                case .syncOverCellular: return useCellular
                case .pauseSync: return paused
                case .saveScanPictures: return saveScanPictures
                case .saveVentPictures: return saveVentPictures
                case .suggestVentTypes: return suggestVentTypes
                }
            }
            set {
                switch item {
                case .syncOverCellular: useCellular = newValue
                case .pauseSync: paused = newValue
                case .saveScanPictures: saveScanPictures = newValue
                case .saveVentPictures: saveVentPictures = newValue
                case .suggestVentTypes: suggestVentTypes = newValue
                }
            }
        }

        /// The flags with these three switches set; every other flag stays as it was.
        public func applied(to flags: FeatureFlags) -> FeatureFlags {
            var flags = flags
            flags.datasetFrameCapture = saveScanPictures
            flags.hvacTrainingDataCapture = saveVentPictures
            flags.ventTypeSuggestion = suggestVentTypes
            return flags
        }
    }

    /// The mirror's keys and values for these values.
    public static func entries(of values: Values) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: Switch.allCases.map { ($0.key, values[$0]) })
    }

    /// What one pass of the mirror does.
    public struct Outcome: Equatable, Sendable {
        /// The app's values after the pass.
        public var app: Values
        /// True when a change made in the Settings app goes into the app.
        public var appChanged: Bool
        /// The mirror keys to write; only the ones whose value differs. Empty when the two sides agree.
        public var mirrorWrites: [String: Bool]
        /// What to keep as last written; nil when it stays as it is.
        public var lastWritten: [String: Bool]?
    }

    /// The keys the app's two stores save its switches under: `FeatureFlagStorage` and `SyncSettings`.
    public static let appStoreKeys: Set<String> = ["featureFlags", "sync.useCellular", "sync.paused"]

    /// Audit PRES-8: whether the app's own stores hold anything, read at launch before anything is saved. False on a
    /// new install (and on an update by someone who never changed a switch, whose values are the defaults anyway).
    public static func appHoldsChoices(storedKeys: some Sequence<String>) -> Bool {
        storedKeys.contains { appStoreKeys.contains($0) }
    }

    /// One pass, at start, on coming back to the front, at every defaults change and at every change of
    /// an app value. `mirror` holds the switch keys found in the defaults; `lastWritten` is nil before the
    /// first pass of this build. Then, when the app's stores hold choices (an update from a build without the page),
    /// the app's values are written out and nothing in the app changes: what the Settings app shows is its default.
    /// Audit PRES-8: when they hold nothing (a new install), a value in the mirror is a choice the person made in the
    /// Settings app before the first launch, and the app takes it. `appHoldsChoices` matters only on that first pass.
    public static func reconcile(app: Values, mirror: [String: Bool], lastWritten: [String: Bool]?, appHoldsChoices: Bool = true) -> Outcome {
        var result = app
        var writes: [String: Bool] = [:]
        for item in Switch.allCases {
            let key = item.key
            let shown = mirror[key]
            if lastWritten == nil, !appHoldsChoices, let shown {
                result[item] = shown
            } else if let lastWritten, let shown, shown != lastWritten[key] {
                // Changed in the Settings app since the app last wrote it: the newer act wins.
                result[item] = shown
            } else if shown != app[item] {
                writes[key] = app[item]
            }
        }
        let remembered = entries(of: result)
        return Outcome(app: result, appChanged: result != app, mirrorWrites: writes,
                       lastWritten: remembered == lastWritten ? nil : remembered)
    }
}
