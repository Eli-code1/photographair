import XCTest
@testable import IndoorAirMapperCore

/// Task b94: the app's main switches also on its page in the iPad's Settings app. The app keeps its own
/// stores; the Settings app reads and writes a mirror under `settingsApp.<name>`. Which side changed is
/// decided against what the app last wrote, so a person's choices never flip and the two never loop.
final class SettingsAppMirrorTests: XCTestCase {
    private typealias Mirror = SettingsAppMirror

    /// A person's own choices, none of them the defaults.
    private let chosen = SettingsAppMirror.Values(useCellular: true, paused: true, saveScanPictures: false,
                                                  saveVentPictures: true, suggestVentTypes: false)

    // MARK: - The keys and the page

    func testEverySwitchHasItsOwnSettingsAppKey() {
        XCTAssertEqual(Mirror.Switch.allCases.map(\.key), [
            "settingsApp.syncOverCellular", "settingsApp.pauseSync", "settingsApp.saveScanPictures",
            "settingsApp.saveVentPictures", "settingsApp.suggestVentTypes",
        ])
        XCTAssertEqual(Mirror.versionKey, "settingsApp.version")
        XCTAssertFalse(Mirror.lastWrittenKey.hasPrefix("settingsApp."), "what the app last wrote is not a switch")
    }

    func testThePageHasTheSyncGroupThenTheScansGroup() {
        XCTAssertEqual(Mirror.Group.allCases.map(\.title), ["Sync", "Scans"])
        XCTAssertEqual(Mirror.Group.sync.switches.map(\.label), ["Sync over Cellular", "Pause Sync"])
        XCTAssertEqual(Mirror.Group.scans.switches.map(\.label), ["Save Scan Pictures", "Save Vent Pictures", "Suggest Vent Types"])
        XCTAssertEqual(Mirror.Group.allCases.flatMap(\.switches), Mirror.Switch.allCases)
    }

    func testEachSwitchNamesTheAppsOwnSetting() {
        XCTAssertEqual(Mirror.Switch.syncOverCellular.inAppText, SyncText.cellularSwitch)
        XCTAssertEqual(Mirror.Switch.pauseSync.inAppText, SyncText.pauseSwitch)
        XCTAssertEqual(Mirror.Switch.saveScanPictures.inAppText, SettingsText.saveScanPicturesSwitch)
        XCTAssertEqual(Mirror.Switch.saveVentPictures.inAppText, SettingsText.saveVentPicturesSwitch)
        XCTAssertEqual(Mirror.Switch.suggestVentTypes.inAppText, VentSuggestionText.settingsToggle)
    }

    func testTheVersionReadsLikeTheSettingsApp() {
        XCTAssertEqual(Mirror.versionValue(version: "0.2.0", build: "85"), "0.2.0 (85)")
    }

    func testTheTextsAreCalmAndPlain() {
        let texts = Mirror.allTexts
        XCTAssertEqual(texts.count, 10)
        for text in texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.contains("!"), text)
            for word in ["tracking", "frame", "coordinate", "relocalize", "features", "please"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in \(text)")
            }
        }
    }

    // MARK: - The mapping both ways

    func testTheAppsValuesComeFromItsTwoStores() {
        var flags = FeatureFlags.defaults
        flags.datasetFrameCapture = false
        flags.hvacTrainingDataCapture = true
        flags.ventTypeSuggestion = false
        XCTAssertEqual(Mirror.Values(flags: flags, useCellular: true, paused: true), chosen)
    }

    func testValuesGoBackIntoTheFlagsAndLeaveEveryOtherFlagAlone() {
        var flags = FeatureFlags.defaults
        flags.ventDetector = false
        flags.scanVentHighlights = false
        var expected = flags
        expected.datasetFrameCapture = false
        expected.hvacTrainingDataCapture = true
        expected.ventTypeSuggestion = false
        XCTAssertEqual(chosen.applied(to: flags), expected)
    }

    func testTheKeysOutAndBackGiveTheSameValues() {
        let entries = Mirror.entries(of: chosen)
        XCTAssertEqual(entries, [
            "settingsApp.syncOverCellular": true, "settingsApp.pauseSync": true, "settingsApp.saveScanPictures": false,
            "settingsApp.saveVentPictures": true, "settingsApp.suggestVentTypes": false,
        ])
        XCTAssertEqual(Mirror.Values(entries: entries, missingFrom: .appDefaults), chosen)
    }

    func testTheDefaultsAreTheAppsDefaults() {
        let defaults = Mirror.Values.appDefaults
        XCTAssertEqual(defaults, Mirror.Values(flags: .defaults, useCellular: false, paused: false))
    }

    // MARK: - First launch after the update

    func testTheFirstLaunchWritesTheMirrorFromTheAppAndChangesNothingInTheApp() {
        let outcome = Mirror.reconcile(app: chosen, mirror: [:], lastWritten: nil)
        XCTAssertEqual(outcome.app, chosen)
        XCTAssertFalse(outcome.appChanged)
        XCTAssertEqual(outcome.mirrorWrites, Mirror.entries(of: chosen))
        XCTAssertEqual(outcome.lastWritten, Mirror.entries(of: chosen))
    }

    /// After an update from a build without the page, the app's stores hold the person's choices, and anything in the
    /// mirror is the Settings app's default shown before the app wrote it: no choice.
    /// Audit PRES-8: this rule used to hold for a new install too, where it threw away a choice made in the Settings app
    /// before the first launch; a new install now has its own rule (below). This test pins the update only.
    func testAnUpdateKeepsTheAppsChoicesOverAnythingAlreadyInTheMirror() {
        let outcome = Mirror.reconcile(app: chosen, mirror: Mirror.entries(of: .appDefaults), lastWritten: nil, appHoldsChoices: true)
        XCTAssertEqual(outcome.app, chosen)
        XCTAssertFalse(outcome.appChanged)
        XCTAssertEqual(outcome.mirrorWrites, Mirror.entries(of: chosen).filter { Mirror.entries(of: .appDefaults)[$0.key] != $0.value })
        XCTAssertEqual(outcome.lastWritten, Mirror.entries(of: chosen))
    }

    func testEveryCombinationOfChoicesSurvivesTheFirstLaunch() {
        for bits in 0 ..< 32 {
            var values = Mirror.Values.appDefaults
            for (index, item) in Mirror.Switch.allCases.enumerated() { values[item] = bits & (1 << index) != 0 }
            let outcome = Mirror.reconcile(app: values, mirror: [:], lastWritten: nil)
            XCTAssertEqual(outcome.app, values)
            XCTAssertEqual(Mirror.Values(entries: outcome.mirrorWrites, missingFrom: .appDefaults), values)
        }
    }

    /// Audit PRES-8: a careful person opens PhotographAir's page in the Settings app before the first launch and turns
    /// Save Scan Pictures off (or Pause Sync on). The app's stores hold nothing yet, so what the mirror holds is the
    /// person's choice, and the first launch takes it instead of writing the defaults over it.
    func testANewInstallTakesTheChoicesMadeInTheSettingsAppBeforeTheFirstLaunch() {
        let mirror = [Mirror.Switch.saveScanPictures.key: false, Mirror.Switch.pauseSync.key: true]
        let outcome = Mirror.reconcile(app: .appDefaults, mirror: mirror, lastWritten: nil, appHoldsChoices: false)
        var expected = Mirror.Values.appDefaults
        expected.saveScanPictures = false
        expected.paused = true
        XCTAssertEqual(outcome.app, expected)
        XCTAssertTrue(outcome.appChanged)
        XCTAssertEqual(outcome.mirrorWrites, Mirror.entries(of: expected).filter { mirror[$0.key] == nil },
                       "the switches the person didn't touch are written out from the app")
        XCTAssertEqual(outcome.lastWritten, Mirror.entries(of: expected))
        let next = Mirror.reconcile(app: outcome.app, mirror: mirror.merging(outcome.mirrorWrites) { $1 }, lastWritten: outcome.lastWritten)
        XCTAssertFalse(next.appChanged)
        XCTAssertTrue(next.mirrorWrites.isEmpty, "settles after one pass")
    }

    func testANewInstallWithNothingInTheSettingsAppWritesTheDefaultsOut() {
        let outcome = Mirror.reconcile(app: .appDefaults, mirror: [:], lastWritten: nil, appHoldsChoices: false)
        XCTAssertEqual(outcome.app, .appDefaults)
        XCTAssertFalse(outcome.appChanged)
        XCTAssertEqual(outcome.mirrorWrites, Mirror.entries(of: .appDefaults))
    }

    /// The app's own stores: a choice is held once either of them saved anything.
    func testTheAppHoldsChoicesOnceEitherStoreSavedAny() {
        XCTAssertFalse(Mirror.appHoldsChoices(storedKeys: []))
        XCTAssertFalse(Mirror.appHoldsChoices(storedKeys: ["settingsApp.saveScanPictures", "unrelated"]))
        XCTAssertTrue(Mirror.appHoldsChoices(storedKeys: ["featureFlags"]))
        XCTAssertTrue(Mirror.appHoldsChoices(storedKeys: ["sync.useCellular"]))
        XCTAssertTrue(Mirror.appHoldsChoices(storedKeys: ["sync.paused"]))
    }

    // MARK: - A change on either side

    func testAChangeInTheSettingsAppIsPickedUp() {
        let written = Mirror.entries(of: chosen)
        var mirror = written
        mirror[Mirror.Switch.pauseSync.key] = false
        mirror[Mirror.Switch.suggestVentTypes.key] = true
        let outcome = Mirror.reconcile(app: chosen, mirror: mirror, lastWritten: written)
        var expected = chosen
        expected.paused = false
        expected.suggestVentTypes = true
        XCTAssertEqual(outcome.app, expected)
        XCTAssertTrue(outcome.appChanged)
        XCTAssertEqual(outcome.mirrorWrites, [:], "the Settings app already shows it")
        XCTAssertEqual(outcome.lastWritten, mirror)
    }

    func testAChangeInTheAppIsWrittenOut() {
        let written = Mirror.entries(of: chosen)
        var app = chosen
        app.saveVentPictures = false
        let outcome = Mirror.reconcile(app: app, mirror: written, lastWritten: written)
        XCTAssertEqual(outcome.app, app)
        XCTAssertFalse(outcome.appChanged)
        XCTAssertEqual(outcome.mirrorWrites, [Mirror.Switch.saveVentPictures.key: false])
        XCTAssertEqual(outcome.lastWritten, Mirror.entries(of: app))
    }

    func testChangesOnBothSidesOfDifferentSwitchesBothLand() {
        let written = Mirror.entries(of: chosen)
        var mirror = written
        mirror[Mirror.Switch.syncOverCellular.key] = false
        var app = chosen
        app.saveScanPictures = true
        let outcome = Mirror.reconcile(app: app, mirror: mirror, lastWritten: written)
        XCTAssertFalse(outcome.app.useCellular)
        XCTAssertTrue(outcome.app.saveScanPictures)
        XCTAssertEqual(outcome.mirrorWrites, [Mirror.Switch.saveScanPictures.key: true])
    }

    /// The app writes the mirror the moment its value changes, so a difference left in the mirror is the
    /// person's newer act in the Settings app.
    func testTheSettingsAppWinsWhenBothSidesChangedTheSameSwitch() {
        let written = Mirror.entries(of: chosen)
        var mirror = written
        mirror[Mirror.Switch.saveScanPictures.key] = true
        var app = chosen
        app.saveScanPictures = true
        let outcome = Mirror.reconcile(app: app, mirror: mirror, lastWritten: written)
        XCTAssertEqual(outcome.app, app)
        XCTAssertEqual(outcome.mirrorWrites, [:])
        XCTAssertEqual(outcome.lastWritten, Mirror.entries(of: app))
    }

    func testAKeyMissingFromTheMirrorIsWrittenAgainFromTheApp() {
        let written = Mirror.entries(of: chosen)
        var mirror = written
        mirror[Mirror.Switch.pauseSync.key] = nil
        let outcome = Mirror.reconcile(app: chosen, mirror: mirror, lastWritten: written)
        XCTAssertEqual(outcome.app, chosen)
        XCTAssertEqual(outcome.mirrorWrites, [Mirror.Switch.pauseSync.key: true])
        XCTAssertNil(outcome.lastWritten, "nothing new to remember")
    }

    // MARK: - No loop

    func testWhenBothSidesAgreeNothingIsWritten() {
        let written = Mirror.entries(of: chosen)
        let outcome = Mirror.reconcile(app: chosen, mirror: written, lastWritten: written)
        XCTAssertEqual(outcome.app, chosen)
        XCTAssertFalse(outcome.appChanged)
        XCTAssertEqual(outcome.mirrorWrites, [:])
        XCTAssertNil(outcome.lastWritten)
    }

    /// The app's side as it runs: every write to the defaults calls `reconcile` again, and every change of
    /// an app value does too. It settles after one round, whichever side moved.
    func testEitherSidesChangeSettlesWithoutALoop() {
        var app = chosen
        var mirror: [String: Bool] = [:]
        var lastWritten: [String: Bool]?

        func runUntilStill() -> Int {
            var rounds = 0
            while rounds < 10 {
                let outcome = Mirror.reconcile(app: app, mirror: mirror, lastWritten: lastWritten)
                let moved = outcome.appChanged || !outcome.mirrorWrites.isEmpty || outcome.lastWritten != nil
                app = outcome.app
                mirror.merge(outcome.mirrorWrites) { $1 }
                if let written = outcome.lastWritten { lastWritten = written }
                if !moved { return rounds }
                rounds += 1
            }
            return rounds
        }

        XCTAssertEqual(runUntilStill(), 1, "the first launch writes once")
        XCTAssertEqual(mirror, Mirror.entries(of: chosen))
        mirror[Mirror.Switch.saveVentPictures.key] = false
        XCTAssertEqual(runUntilStill(), 1, "a Settings app change lands once")
        XCTAssertFalse(app.saveVentPictures)
        app.useCellular = false
        XCTAssertEqual(runUntilStill(), 1, "an app change is written once")
        XCTAssertEqual(mirror[Mirror.Switch.syncOverCellular.key], false)
        XCTAssertEqual(runUntilStill(), 0)
    }

    // MARK: - The Settings app's page itself

    private struct Specifier: Equatable {
        var type: String
        var title: String
        var key: String?
        var defaultValue: String?
    }

    private func rootPlist() throws -> [[String: Any]] {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = repository.appendingPathComponent("IndoorAirMapper/Resources/Settings.bundle/Root.plist")
        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        return try XCTUnwrap(plist["PreferenceSpecifiers"] as? [[String: Any]])
    }

    func testTheSettingsAppPageListsExactlyTheseSwitchesInThisOrder() throws {
        let specifiers = try rootPlist().map { entry in
            Specifier(type: entry["Type"] as? String ?? "", title: entry["Title"] as? String ?? "",
                      key: entry["Key"] as? String, defaultValue: (entry["DefaultValue"]).map { "\($0)" })
        }
        let defaults = Mirror.Values.appDefaults
        func toggle(_ item: Mirror.Switch) -> Specifier {
            Specifier(type: "PSToggleSwitchSpecifier", title: item.label, key: item.key, defaultValue: defaults[item] ? "1" : "0")
        }
        let expected: [Specifier] = [Specifier(type: "PSGroupSpecifier", title: Mirror.Group.sync.title)]
            + Mirror.Group.sync.switches.map(toggle)
            + [Specifier(type: "PSGroupSpecifier", title: Mirror.Group.scans.title)]
            + Mirror.Group.scans.switches.map(toggle)
            + [Specifier(type: "PSGroupSpecifier", title: Mirror.aboutTitle),
               Specifier(type: "PSTitleValueSpecifier", title: Mirror.versionLabel, key: Mirror.versionKey, defaultValue: "")]
        XCTAssertEqual(specifiers, expected)
    }

    func testTheSyncGroupSaysWhenItsSwitchesWork() throws {
        let sync = try XCTUnwrap(rootPlist().first { $0["Title"] as? String == Mirror.Group.sync.title })
        XCTAssertEqual(sync["FooterText"] as? String, Mirror.syncFooter)
        XCTAssertEqual(Mirror.syncFooter, "These work while Send to the lab is on in the app.")
        XCTAssertTrue(Mirror.syncFooter.contains(ConsentText.settingsSwitch))
    }

    func testTheConsentAndDiagnosticsSwitchesStayInTheApp() throws {
        let keys = try rootPlist().compactMap { $0["Key"] as? String }
        XCTAssertEqual(Set(keys), Set(Mirror.Switch.allCases.map(\.key) + [Mirror.versionKey]))
        let titles = try rootPlist().compactMap { $0["Title"] as? String }
        XCTAssertFalse(titles.contains(ConsentText.settingsSwitch))
        XCTAssertFalse(titles.contains(SettingsText.diagnosticsRow))
    }
}
