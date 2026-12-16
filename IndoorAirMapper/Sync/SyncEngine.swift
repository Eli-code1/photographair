import Foundation
import Observation
import UIKit
import IndoorAirMapperCore

/// What the Devices row says about this iPad.
struct SyncDeviceFacts: Sendable {
    let deviceID: String
    let name: String
    let model: String
    let appBuild: String
    /// Task b99: for the lab's record of the person's yes (`ConsentLabRecord`).
    let appVersion: String
    /// Task 88 (code audit H15): false when iOS hasn't given the iPad's own ID (before the first unlock). Nothing is sent
    /// then: "unknown-device" stays a name on this iPad's screens and is never a folder at the lab.
    var hasOwnID = true

    /// `deviceID` replaces the iPad's own (the check against the lab, `simulator-check-<date>`).
    @MainActor static func current(deviceID: String? = nil) -> SyncDeviceFacts {
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let own = deviceID ?? ProtectedDataRule.deviceID(vendorID: UIDevice.current.identifierForVendor?.uuidString)
        return SyncDeviceFacts(
            deviceID: own ?? "unknown-device",
            name: UIDevice.current.name,
            model: machine,
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            hasOwnID: ProtectedDataRule.sends(deviceID: own)
        )
    }
}

/// Task 81: sends everything a room owns straight into the lab's LabKey folder, append only
/// (docs/SYNC.md). It walks every room, builds the manifest minus the record of what was sent, cuts
/// it into batches, puts the files one by one, appends the rows after the files of a batch, writes
/// the record after every answer, and appends one Uploads row per batch. It runs on launch, when a
/// room changes (a few seconds after the last save, so also after a scan), when the app comes to
/// the front, and at once from "Sync now". It never runs while a camera screen shows.
///
/// Task 88: an ordinary session, not a background one (that one failed on the first request
/// against the real lab). The iPad sends while the app is open and for the little while after it
/// leaves the front that the system gives (`SyncBackgroundTime`); when that time runs out the run is
/// cancelled, the record already holds every file answered, and the next run goes on from there.
///
/// Without a key in the build there is no client: `isSetUp` is false and Settings says so.
///
/// Task 87: one refused list does not stop the run. The refusal goes into the flight recorder (the
/// list, the status, what the server said, never the key), the files go on, and the list is tried
/// again with the policy's waits; the status line says the lab did not take the last send. A
/// refused key or a lost link still stops the run. Each run also sends the app's own logs (the
/// flight recorder and the self tests, `SyncLogs`), and the end of a session sends the rest of the
/// live one. In a DEBUG build `-syncTestAgainstLab` runs one sync of the check projects
/// (`SyncCheckSeed`) against the real lab and prints what each list and kind of file answered
/// (docs/SYNC.md, "The check").
///
/// Task 90: it also sends while the iPad charges on Wi-Fi with the app closed. A run that ends with
/// work left, and the app leaving the front, ask iOS for a processing task (`askSystem`, which
/// `SyncBackgroundTasks` carries out); iOS launches it when it likes and `runInSystemTask` walks the
/// same plan on the same ordinary session. The closed logs go before the rooms (`SyncRunOrder`).
/// Files over 4 MB still queued when the app leaves the front go on a background upload session
/// (`SyncBackgroundUploads`); the next plan writes their answers into the records.
@MainActor @Observable final class SyncEngine {
    static let changeQuietSeconds: Double = 5
    static let cameraRecheckSeconds: Double = 30
    static let rowsPerInsert = 200
    static let uiTestingKeyArgument = "-uiTestingLabKeyKey"
    static let syncCheckArgument = "-syncTestAgainstLab"
    /// UI tests of the consent screen: the screen is asked for, and the answer is kept in a defaults
    /// suite of its own, so it lasts across a relaunch. Without this argument a UI test store counts
    /// as agreed, so the other tests never see the screen. Debug builds only.
    static let consentAsksArgument = "-uiTestingConsentAsks"
    /// With `consentAsksArgument`: forget the answer of an earlier run first.
    static let consentForgetsArgument = "-uiTestingConsentForgets"
    /// With `consentAsksArgument`: pretend this policy version, followed by the number.
    static let consentPolicyVersionArgument = "-uiTestingConsentPolicyVersion"
    private static let consentTestSuite = "photographair.uitests.consent"

    let isSetUp: Bool
    private(set) var status: SyncStatus = .notSetUp
    private(set) var lastSentAt: Date?
    var useCellular: Bool {
        didSet {
            client?.setCellularAccess(useCellular)
            persist()
            refreshStatus()
            kick(reason: "cellular switch")
        }
    }
    var paused: Bool {
        didSet {
            persist()
            if paused { retryTask?.cancel() }
            askForTheProcessingTask()
            refreshStatus()
            if !paused { kick(reason: "resumed") }
        }
    }
    /// True while a camera screen shows (the scan, placing): nothing is sent then.
    @ObservationIgnored var cameraRuns: () -> Bool = { false }
    /// The person's answer to the policy (`ConsentRule`), kept on the iPad; a yes also goes to the lab as a small record (`ConsentLabRecord`).
    private(set) var consent: ConsentRecord?
    /// The version the screen asks about: `ConsentRule.currentPolicyVersion`, but in a UI test.
    @ObservationIgnored private let policyVersion: Int
    /// Every request of the client passes this gate: closed, nothing leaves (`SyncSendGate`).
    @ObservationIgnored private let gate: SyncSendGate

    @ObservationIgnored private let client: LabKeyClient?
    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let settings: SyncSettings
    @ObservationIgnored private let device: SyncDeviceFacts
    /// Task b98: the ID everything is filed under at the lab, for the iPad ID row in Settings, under Diagnostics (task b110).
    var deviceID: String { device.deviceID }
    /// Internal so an app unit test can take the link away (`forcesNoConnection`, debug builds).
    @ObservationIgnored let conditions: SyncConditionsSource
    @ObservationIgnored private var deviceRowSentAt: Date?
    /// Task 94 (code audit SYNC-14): the iPad ID the Devices row was sent for.
    @ObservationIgnored private var deviceRowSentFor: String?
    @ObservationIgnored private var filesLeft = 0
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var runAgain = false
    @ObservationIgnored private var failures = 0
    /// Review of task 99: the files are counted (`SyncPlan.make` ran) since launch and since the last change of a room
    /// or of the answer to send (second review, F1); until then 0 files left means nothing.
    @ObservationIgnored private var counted = false
    /// Review of task 99: the work left saved by the last run, as it was at launch (not empty: the last run stopped).
    @ObservationIgnored private var workLeftAtLaunch = SyncWorkLeft.nothing
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var changeTask: Task<Void, Never>?
    @ObservationIgnored private var deferredTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    /// Task 87: what this run did, per list and per kind of file.
    @ObservationIgnored private var report = SyncRunReport()
    @ObservationIgnored private var rowsRefusedInRun = 0
    /// Review 1 of task 139, I1: the run the owed AppLogs rows are tried in, and the rows tried in it, so a row goes and
    /// counts a refusal at most once per run.
    @ObservationIgnored private var logRun = UUID()
    @ObservationIgnored private var logRowsTriedInRun: Set<String> = []
    /// Task b101: this run's PUTs (`SyncRunPuts`): what waits, refused before any PUT of the run went.
    @ObservationIgnored private var puts: SyncRunPuts?
    /// Task b101: what the walk of the run did, kept by the walk even when it throws.
    @ObservationIgnored private var walkTally = WalkTally()

    private struct WalkTally {
        var sentSomething = false
        var failed = false
        var heldUp = false
        var logsDone = false
    }
    /// The last run ended with a refusal of the lab: the status line says so.
    @ObservationIgnored private var lastRefused = false
    /// Task 150: that refusal was of the key itself (rejected or revoked), so the status line says the LabKey connection
    /// is away for now. Cleared by the next run that gets through.
    @ObservationIgnored private var lastKeyRefused = false
    /// Where `log-send-record.json` is kept.
    @ObservationIgnored private let logRecordDirectory: URL?
    /// Task b99: where the lab's record of the person's yes is written and its `sync-record.json` kept.
    @ObservationIgnored private let consentRecordDirectory: URL?
    /// Task b102: where the lab's term map is written and its `sync-record.json` kept.
    @ObservationIgnored private let ontologyRecordDirectory: URL?
    /// Task b102: the term map as the app ships it (`OntologyTermsResource`).
    @ObservationIgnored private let ontologyTerms: Data?
    @ObservationIgnored private let launchedAt = Date()
    /// Task 88: the time asked of the system when the app leaves the front mid-run.
    @ObservationIgnored private var backgroundTime: SyncBackgroundTime!
    /// The run (or the end of session send of the logs) going now, cancelled when that time runs out.
    @ObservationIgnored private var workTask: Task<Void, Never>?
    @ObservationIgnored private var stoppedForBackground = false
    /// `-syncTestAgainstLab`: one run of the demo project, printed, nothing else.
    @ObservationIgnored private let checkMode: Bool
    /// Task 88 (code audit APP-3): the made up demo project goes only to the lab check and the UI tests' stub.
    @ObservationIgnored var sendsTheDemo = false
    /// Task 94 (code audit SYNC-16): each file's hash by its size and change date, for the launch, so a run with nothing
    /// new doesn't read every picture, map and model again.
    @ObservationIgnored private let fileHashes = PictureHashCache()
    /// Task 90: what the last run left, kept between launches for the refresh task.
    @ObservationIgnored private(set) var workLeft: SyncWorkLeft
    /// Task 90: asks iOS for the processing task, or takes the request back; and the refresh task.
    @ObservationIgnored var askSystem: (SyncBackgroundSchedule.Decision) -> Void = { _ in }
    @ObservationIgnored var askRefresh: () -> Void = {}
    /// Task 90: the background upload session for big files. Nil in the UI tests and the check
    /// (their sessions answer themselves or must not leave the launch).
    @ObservationIgnored private let uploads: SyncBackgroundUploads?
    /// Big files of the plan not answered yet, by their path in the lab, for the handoff.
    @ObservationIgnored private var queuedBigFiles: [String: SyncFile] = [:]
    @ObservationIgnored private var inFlightPath: String?
    /// How the last run ended, for the line of a background launch.
    @ObservationIgnored private var lastEnding = "not run"
    /// Task b85a: whether sending is off now, shared with the store, which marks what it saves then.
    @ObservationIgnored private let offSwitch: SyncOffSwitch
    /// Task b85a: the walks owed and the off times walked (`SyncOffState`, the package's rule). The gate
    /// stays shut while a walk is owed or running.
    @ObservationIgnored private var offState: SyncOffState
    /// Task 88 (code audit SYNC-8): the files the lab refused this launch, each waiting its own longer turn.
    @ObservationIgnored private var refusedFiles = SyncRefusedFiles()
    /// The walks (the first launch of this build, turning sending on again), one after the other.
    @ObservationIgnored private var offWork: Task<Void, Never>?
    @ObservationIgnored private var offWorkNumber = 0
    /// Each answer counts up, so a walk knows when the answer changed under it.
    @ObservationIgnored private var answers = 0
    /// Bumped when the walks marked something, so the room screen looks at its mark again.
    private(set) var offMarksRevision = 0

    /// Task b86a, fix round 1: a walk of the off time is owed or running. Read with `offMarksRevision`, which
    /// is bumped when a walk starts and when it ends.
    var offWalkPending: Bool {
        offState.walkOwed || offWork != nil
    }

    init(client: LabKeyClient?, store: any ProjectStoring, settings: SyncSettings, device: SyncDeviceFacts, conditions: SyncConditionsSource, logRecordDirectory: URL? = try? FlightRecorder.defaultDirectory(), consentRecordDirectory: URL? = SyncEngine.defaultConsentRecordDirectory(), ontologyRecordDirectory: URL? = SyncEngine.defaultOntologyRecordDirectory(), ontologyTerms: Data? = OntologyTermsResource.data, checkMode: Bool = false, uploads: SyncBackgroundUploads? = nil, gate: SyncSendGate, policyVersion: Int = ConsentRule.currentPolicyVersion, offSwitch: SyncOffSwitch = SyncOffSwitch()) {
        self.client = client
        self.offSwitch = offSwitch
        self.gate = gate
        self.policyVersion = policyVersion
        self.uploads = uploads
        self.logRecordDirectory = logRecordDirectory
        self.consentRecordDirectory = consentRecordDirectory
        self.ontologyRecordDirectory = ontologyRecordDirectory
        self.ontologyTerms = ontologyTerms
        self.checkMode = checkMode
        self.store = store
        self.settings = settings
        self.device = device
        self.conditions = conditions
        isSetUp = client != nil
        let saved = settings.load()
        useCellular = saved.useCellular
        client?.setCellularAccess(saved.useCellular)
        paused = saved.paused
        lastSentAt = saved.lastSentAt
        deviceRowSentAt = saved.deviceRowSentAt
        deviceRowSentFor = saved.deviceRowSentFor
        workLeft = saved.workLeft
        workLeftAtLaunch = saved.workLeft
        consent = saved.consent
        offState = saved.offState
        // Task b85a: from the first save on, what is saved while the person said no is marked.
        offSwitch.isOff = !checkMode && SyncOffMarks.sendingIsOff(saved.consent, hasKey: client != nil)
        // The first launch of this build decides from the answer saved now, once, and keeps it.
        let decidedBefore = offState.migrationDecided
        if !checkMode { offState.launched(consent: saved.consent, hasKey: client != nil) }
        // The check against the lab has a store of its own and is never held; every other run asks.
        // A walk owed keeps the gate shut until it has run.
        gate.isOpen = checkMode || offState.gateMayOpen(consent: saved.consent, policyVersion: policyVersion, walkRunning: false)
        backgroundTime = SyncBackgroundTime(system: SystemBackgroundTime()) { [weak self] in
            self?.backgroundTimeRanOut()
        }
        if offState.migrationDecided != decidedBefore { persist() }
    }

    /// The key comes from the build (`LabKeyAPIKey` in Info.plist, filled from the Keychain by the build
    /// script). Empty means no client. UI tests pass a fake key with `-uiTestingLabKeyKey` and get a
    /// session that answers everything itself, so nothing reaches the network.
    static func make(arguments: [String], store: any ProjectStoring, keepsSettings: Bool, offSwitch: SyncOffSwitch = SyncOffSwitch()) -> SyncEngine {
        var key = (Bundle.main.object(forInfoDictionaryKey: "LabKeyAPIKey") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var configuration: URLSessionConfiguration?
        var handsOffBigFiles = true
        #if DEBUG
        if let index = arguments.firstIndex(of: uiTestingKeyArgument), index + 1 < arguments.count {
            key = arguments[index + 1]
            let stubbed = URLSessionConfiguration.ephemeral
            stubbed.protocolClasses = [SyncUITestStub.self]
            configuration = stubbed
            handsOffBigFiles = false
        }
        #endif
        var store = store
        var settings = SyncSettings(defaults: keepsSettings ? .standard : nil)
        var device = SyncDeviceFacts.current()
        var logRecordDirectory = try? FlightRecorder.defaultDirectory()
        var consentRecordDirectory = defaultConsentRecordDirectory()
        var ontologyRecordDirectory = defaultOntologyRecordDirectory()
        var checkMode = false
        var policyVersion = ConsentRule.currentPolicyVersion
        #if DEBUG
        if arguments.contains(consentAsksArgument) {
            let suite = UserDefaults(suiteName: consentTestSuite)
            if arguments.contains(consentForgetsArgument) { suite?.removePersistentDomain(forName: consentTestSuite) }
            settings = SyncSettings(defaults: nil, consentDefaults: suite)
            if let index = arguments.firstIndex(of: consentPolicyVersionArgument), index + 1 < arguments.count, let version = Int(arguments[index + 1]) {
                policyVersion = version
            }
        } else if !keepsSettings {
            // A UI test store: every other UI test goes straight to the app.
            settings = SyncSettings(defaults: nil, launchConsent: ConsentRecord(policyVersion: policyVersion, choice: .agreed, answeredAt: Date()))
        }
        if !keepsSettings {
            // A UI test: the record of the yes is kept for this launch only, like the settings.
            consentRecordDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("consent-record-" + UUID().uuidString, isDirectory: true)
            ontologyRecordDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("ontology-record-" + UUID().uuidString, isDirectory: true)
        }
        // Task 88 (code audit SYNC-5): a test store never reaches the real lab, also in a build with the real key.
        if !SyncDebugRule.usesTheKey(liveStore: keepsSettings, uiTestStub: configuration != nil, labCheck: arguments.contains(syncCheckArgument)) {
            key = ""
        }
        if arguments.contains(syncCheckArgument) {
            // The check against the lab: the demo project in a store of its own, a device id of its
            // own, settings and records that last for this launch only.
            checkMode = true
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sync-check-" + UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            store = ProjectStore(rootDirectory: folder)
            settings = SyncSettings(defaults: nil)
            device = SyncDeviceFacts.current(deviceID: "simulator-check-" + Self.checkDay(Date()))
            logRecordDirectory = folder
            consentRecordDirectory = folder.appendingPathComponent("consent", isDirectory: true)
            ontologyRecordDirectory = folder.appendingPathComponent("ontology", isDirectory: true)
            handsOffBigFiles = false
        }
        #endif
        let gate = SyncSendGate(isOpen: false)
        var client: LabKeyClient?
        if !device.hasOwnID {
            // Task 88 (code audit H15): never under a name other iPads could share.
            AppLog.record("sync", "the iPad's own ID isn't known yet, so nothing is sent this launch")
        }
        if !key.isEmpty, device.hasOwnID {
            client = LabKeyClient(apiKey: key, configuration: configuration ?? LabKeyClient.ordinaryConfiguration(), gate: gate)
        }
        let uploads = client != nil && handsOffBigFiles ? SyncBackgroundUploads.shared : nil
        let engine = SyncEngine(client: client, store: store, settings: settings, device: device, conditions: SyncConditionsSource(), logRecordDirectory: logRecordDirectory, consentRecordDirectory: consentRecordDirectory, ontologyRecordDirectory: ontologyRecordDirectory, checkMode: checkMode, uploads: uploads, gate: gate, policyVersion: policyVersion, offSwitch: offSwitch)
        engine.sendsTheDemo = SyncDebugRule.sendsTheDemo(labCheck: checkMode, uiTestStub: configuration != nil)
        return engine
    }

    /// Task b99: Application Support/Sync/consent, beside the book of the big files. Never in the
    /// projects' folders, so the walk of the rooms never sees it.
    nonisolated static func defaultConsentRecordDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Sync", isDirectory: true)
            .appendingPathComponent("consent", isDirectory: true)
    }

    /// Task b102: Application Support/Sync/ontology, beside the consent folder.
    nonisolated static func defaultOntologyRecordDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Sync", isDirectory: true)
            .appendingPathComponent("ontology", isDirectory: true)
    }

    /// "2026-10-22", in the Mac's time zone.
    static func checkDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    // MARK: The person's answer

    /// The app shows the consent screen instead of its screens.
    var needsConsentAnswer: Bool {
        !checkMode && ConsentRule.needsAsking(consent, policyVersion: policyVersion, hasKey: isSetUp)
    }

    /// The person agreed to this version of the policy.
    var consentAllowsSending: Bool {
        ConsentRule.allowsSending(consent, policyVersion: policyVersion)
    }

    /// This iPad sends to the lab now: the person agreed and the build has a key.
    var sendsToLab: Bool {
        consentAllowsSending && isSetUp
    }

    /// The person said no: the app stops asking for things only sending needs (Check pictures).
    var consentDeclined: Bool {
        consent?.choice == .declined && !needsConsentAnswer
    }

    /// From the consent screen, and from the switch in Settings. Agreeing starts sending what the
    /// iPad holds. Declining shuts the gate first, so no new request leaves from here on, then stops
    /// the run under way and takes back what the system holds for the background.
    ///
    /// Task b85a: what was recorded while the answer was "no" never goes. Saying no turns on the marks of
    /// the store at once. Saying yes after a "no" owes a walk over every room (`SyncOffSweep`) that marks
    /// what was written in the off time, also past the store, and cuts the log lines of that time; the
    /// walk is written down before the answer, and the gate stays shut until it has run.
    func answerConsent(_ choice: ConsentChoice) {
        let previous = consent
        let answer = ConsentRecord(policyVersion: policyVersion, choice: choice, answeredAt: Date())
        consent = answer
        answers += 1
        offSwitch.isOff = !checkMode && SyncOffMarks.sendingIsOff(consent, hasKey: isSetUp)
        offState.answered(previous: previous, now: answer, hasKey: isSetUp && !checkMode)
        gate.isOpen = checkMode || offState.gateMayOpen(consent: consent, policyVersion: policyVersion, walkRunning: offWork != nil)
        persist()
        AppLog.record("sync", "consent answer=\(choice.rawValue) policy=\(policyVersion)")
        if consentAllowsSending {
            // A run still ending from a "no" a moment ago goes on again by itself.
            stoppedForBackground = false
            askForTheProcessingTask()
            refreshStatus()
            if offState.walkOwed || offWork != nil {
                startOffWork(then: "the person agreed")
            } else {
                kick(reason: "the person agreed")
            }
        } else {
            stopSendingForConsent()
        }
    }

    /// Nothing may go on: no waiting run, no run under way, no upload the system still holds, no
    /// launch asked of iOS. A file the lab already answered for stays there.
    private func stopSendingForConsent() {
        retryTask?.cancel()
        changeTask?.cancel()
        deferredTask?.cancel()
        runAgain = false
        if workTask != nil {
            stoppedForBackground = true
            workTask?.cancel()
        }
        filesLeft = 0
        // Second review of task 99 (F1): what is left isn't known until the next run counts.
        counted = false
        uploads?.cancelAll()
        askForTheProcessingTask()
        refreshStatus()
    }

    // MARK: Recorded while sending was off (task b85a)

    /// The walks the marks need, one after the other, before the gate opens (`SyncOffState` decides
    /// which are owed and when the gate may open): the first launch of this build with the answer "no"
    /// then marks every project and room; turning sending on after a "no" marks every room recorded into
    /// in the off time and cuts the log lines of that time. A walk that fails (the store can't be read,
    /// the log record can't be written) stays owed with the gate shut, and tries again when the app comes
    /// to the front or on the next launch. `reason` names the run that follows.
    private func startOffWork(then reason: String) {
        guard !checkMode, client != nil, offState.walkOwed || offWork != nil else { return }
        let previous = offWork
        offWorkNumber += 1
        let number = offWorkNumber
        gate.isOpen = false
        defer { offMarksRevision += 1 }
        offWork = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            let done = await self.doOffWork()
            guard self.offWorkNumber == number else { return }
            self.offWork = nil
            self.gate.isOpen = self.offState.gateMayOpen(consent: self.consent, policyVersion: self.policyVersion, walkRunning: false)
            self.offMarksRevision += 1
            self.refreshStatus()
            if done { self.kick(reason: reason) }
        }
    }

    /// False when a walk is still owed.
    private func doOffWork() async -> Bool {
        if let since = offState.migrationOwedSince {
            do {
                let launchAnswer = ConsentRecord(policyVersion: policyVersion, choice: .declined, answeredAt: since)
                let result = try await SyncOffSweep.markForExistingInstall(store: store, consent: launchAnswer, hasKey: true, now: Date())
                AppLog.record("sync", "first launch of this build with sending off: everything on the iPad stays here, \(result.line)")
                offState.migrationMarked()
                persist()
            } catch {
                AppLog.record("sync", "first launch of this build with sending off: the marks could not be written yet: \(Self.describe(error))")
                return false
            }
        }
        guard let since = offState.walkOwedSince else { return !offState.walkOwed }
        let answersBefore = answers
        do {
            let result = try await SyncOffSweep.markRecordedWhileOff(store: store, since: since, now: Date())
            try cutOffLogs(since: since)
            AppLog.record("sync", "sending is on again: what was recorded while it was off stays on the iPad, \(result.line)")
        } catch {
            AppLog.record("sync", "sending is on again: the marks of the off time could not be written yet: \(Self.describe(error))")
            return false
        }
        // A "no" during the walk began a new off time: the walk runs again before anything goes.
        offState.walkMarked(since: since, at: Date(), answerChangedDuring: answers != answersBefore)
        persist()
        return !offState.walkOwed
    }

    /// Task b86a: the person's answer on the screen of a room recorded while sending was off
    /// (`SyncOffChoice`). Send to the Lab lets that room go (and its project's details, when they were
    /// held) and starts a run; Keep on This iPad keeps it for good. False when the answer couldn't be
    /// written: then nothing changed, and the room stays.
    ///
    /// Fix round 1 (review note 4): no answer while the turn-on walk is owed or running (`offWalkPending`):
    /// the walk would mark the room again and the answer would be lost. The screen doesn't ask then.
    @discardableResult
    func answerRoomQuestion(roomDirectory: URL, sends: Bool) -> Bool {
        guard !offWalkPending else {
            AppLog.record("sync", "a room recorded while sending was off: the answer waits, the marks of the off time are still being written")
            return false
        }
        do {
            if sends {
                let sent = try SyncOffChoice.send(roomDirectory: roomDirectory, at: Date())
                AppLog.record("sync", sent.line)
            } else {
                try SyncOffChoice.keep(roomDirectory: roomDirectory, at: Date())
                AppLog.record("sync", SyncOffChoice.keptLine)
            }
        } catch {
            AppLog.record("sync", "a room recorded while sending was off: the answer could not be written: \(Self.describe(error))")
            return false
        }
        offMarksRevision += 1
        if sends { kick(reason: "a room recorded while sending was off was let go") }
        return true
    }

    private struct LogCutNotWritten: Error {}

    /// The flight recorder and self-test lines written since `since` never go (`LogSendRecord.cutOff`).
    /// Throws when the cut can't be written, so the walk stays owed and nothing goes. Without the flight
    /// recorder's folder there is nothing to cut, and `sendLogs` sends nothing either.
    private func cutOffLogs(since: Date) throws {
        guard let flight = try? FlightRecorder.defaultDirectory() else { return }
        guard let logRecordDirectory else { throw LogCutNotWritten() }
        let selftest = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("selftest", isDirectory: true)
        let files = SyncLogs.files(flightDirectory: flight, selftestDirectory: selftest, liveNames: [])
        var record = LogSendRecord.load(fromDirectory: logRecordDirectory)
        record.cutOff(files, since: since)
        try record.save(toDirectory: logRecordDirectory)
    }

    // MARK: When it runs

    /// Once, at launch.
    func start() {
        guard !started else { return }
        started = true
        refreshStatus()
        guard let client else {
            if checkMode { Self.printCheck(["SYNC CHECK no key in this build", "SYNC CHECK finished outcome=notSetUp"]) }
            return
        }
        if checkMode {
            Task { await runCheck(client) }
            return
        }
        watchTheApp()
        // An install that hasn't answered (or said no): the big files an earlier build handed to the
        // system don't go on behind the screen.
        if !consentAllowsSending { uploads?.cancelAll() }
        startOffWork(then: "launch")
        run(reason: "launch")
    }

    /// The connection, the app leaving and coming to the front.
    private func watchTheApp() {
        uploads?.connect()
        uploads?.uploadFailed = { [weak self] in self?.askForTheProcessingTask(force: true) }
        conditions.onChange = { [weak self] in
            self?.refreshStatus()
            self?.kick(reason: "the connection changed")
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.backgroundTime.appWentToBackground()
                self?.sessionEnded()
                self?.wentToBackground()
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.backgroundTime.appCameToFront() }
        }
    }

    // MARK: In the background (task 90)

    /// The app left the front: the big files still queued go to the background upload session, and
    /// iOS is asked for the processing task when work is left.
    private func wentToBackground() {
        guard let client, !checkMode else { return }
        if let uploads {
            // Task b85a: the last look before a big file leaves with the system.
            let queued = queuedBigFiles.values.filter { !SyncOffMarks.keepsBack($0.localURL) }.sorted { $0.labKeyPath < $1.labKeyPath }
            let files = SyncHandoff.files(toHandOff: queued, book: uploads.book, inFlight: inFlightPath, hold: currentHold())
            uploads.handOff(files, client: client, cellular: useCellular)
            for file in files { queuedBigFiles[file.labKeyPath] = nil }
        }
        askForTheProcessingTask()
        askRefresh()
    }

    /// `force`: a background upload failed, so its file goes again on the ordinary path.
    private func askForTheProcessingTask(force: Bool = false) {
        guard !checkMode else { return }
        var work = workLeft
        if force { work.files = max(1, work.files) }
        askSystem(SyncBackgroundSchedule.catchUp(work, hasKey: client != nil, consented: consentAllowsSending, paused: paused))
    }

    /// iOS launched the processing task: the ordinary run, on the ordinary session, until it ends
    /// (and the runs it asks for after it). Returns how far it got, for the flight recorder.
    func runInSystemTask() async -> (filesBefore: Int, filesLeft: Int, word: String) {
        guard client != nil, !checkMode else { return (0, 0, "not set up") }
        let before = workLeft.files
        backgroundTime.systemTaskStarted()
        defer { backgroundTime.systemTaskEnded() }
        if !started {
            started = true
            refreshStatus()
            watchTheApp()
            if !consentAllowsSending { uploads?.cancelAll() }
            startOffWork(then: "the processing task of iOS")
        }
        while let work = offWork { await work.value }
        lastEnding = "held"
        run(reason: "the processing task of iOS")
        while let task = workTask { await task.value }
        return (before, filesLeft, lastEnding)
    }

    /// iOS ends the processing task: the run stops now, like the end of the background time.
    func systemTaskExpired() {
        AppLog.record("sync", "the processing task of iOS ends: the run stops and goes on next time")
        backgroundTimeRanOut()
        lastEnding = "out of time"
    }

    func appBecameActive() {
        guard started, !checkMode else { return }
        // A walk that could not finish (the store could not be read) tries again.
        if offWork == nil, offState.walkOwed { startOffWork(then: "the app came to the front") }
        refreshStatus()
        kick(reason: "the app came to the front")
    }

    /// A save of a room: run a few seconds after the last one.
    func roomChanged() {
        guard isSetUp, !checkMode else { return }
        // Second review of task 99 (F1): the new work isn't counted yet, so never "Everything sent" until a run counts
        // it (under a hold the hold's own line shows, without a count).
        counted = false
        refreshStatus()
        changeTask?.cancel()
        changeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.changeQuietSeconds))
            guard !Task.isCancelled else { return }
            self?.run(reason: "a room changed")
        }
    }

    private func kick(reason: String) {
        guard !checkMode, currentHold() == nil else { return }
        run(reason: reason)
    }

    private static func syncNowIgnores(_ hold: SyncHold) -> Bool {
        switch hold {
        case .wiFiOnly, .lowBattery, .lowDataMode: return true
        case .notSetUp, .noConsent, .paused, .noConnection, .cameraScreen: return false
        }
    }

    /// The hold that stops a send now. The check against the lab is never held.
    /// Task 88 (code audit SYNC-6): asked before each batch and each file, so a camera screen that opens during a run
    /// holds it there (`SyncPolicy.holdDuringARun`); the run then looks again after the camera, as a new run does.
    private func holdNow(force: Bool) -> SyncHold? {
        guard !checkMode,
              let hold = SyncPolicy.holdDuringARun(conditions.current(hasKey: client != nil, consented: gate.isOpen, paused: paused, cellularAllowed: useCellular),
                                                   cameraRuns: cameraRuns()),
              !(force && Self.syncNowIgnores(hold)) else { return nil }
        return hold
    }

    private func currentHold() -> SyncHold? {
        SyncPolicy.hold(conditions.current(hasKey: client != nil, consented: gate.isOpen, paused: paused, cellularAllowed: useCellular))
    }

    /// Review I: with the camera too, so "Waiting for the camera to close" shows while a camera screen holds the files.
    private func refreshStatus() {
        let hold = SyncPolicy.holdDuringARun(conditions.current(hasKey: client != nil, consented: gate.isOpen, paused: paused, cellularAllowed: useCellular),
                                                               cameraRuns: cameraRuns())
        let stoppedBefore = SyncStatus.lastRunStopped(savedAtLaunch: workLeftAtLaunch, counted: counted)
        status = SyncStatus(hold: hold, filesLeft: filesLeft, isSending: isRunning, failedBefore: failures > 0 || stoppedBefore,
                            lastRefused: lastRefused, keyRefused: lastKeyRefused, counted: counted)
    }

    private func persist() {
        settings.save(SyncSettings.Values(useCellular: useCellular, paused: paused, lastSentAt: lastSentAt, deviceRowSentAt: deviceRowSentAt, deviceRowSentFor: deviceRowSentFor, workLeft: workLeft, consent: consent, offState: offState))
    }

    func run(reason: String, force: Bool = false) {
        guard let client else {
            status = .notSetUp
            return
        }
        if isRunning {
            runAgain = true
            return
        }
        // Task b85a: the walk of the off time runs first; it starts a run when it is done.
        if offWork != nil { return }
        if cameraRuns() {
            // The camera screen has the iPad: look again in a while.
            deferredTask?.cancel()
            deferredTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.cameraRecheckSeconds))
                guard !Task.isCancelled else { return }
                self?.run(reason: "after the camera screen", force: force)
            }
            return
        }
        if let hold = currentHold(), !(force && Self.syncNowIgnores(hold)) {
            refreshStatus()
            return
        }
        retryTask?.cancel()
        isRunning = true
        // Second review of task 99 (M4): before this run counts, "Sending" without a count.
        status = counted ? .sending(filesLeft: filesLeft) : .sendingUncounted
        workTask = Task { await perform(client: client, reason: reason, force: force) }
    }

    /// The system's time in the background ran out: the run stops now. Every file answered is in
    /// the record already; the one in flight goes again next time and is answered "already there".
    private func backgroundTimeRanOut() {
        guard workTask != nil else { return }
        stoppedForBackground = true
        AppLog.record("sync", "the time in the background ran out: the run stops and goes on next time")
        workTask?.cancel()
    }

    // MARK: The run

    private typealias RoomWork = SyncPlan.Room
    private typealias ProjectWork = SyncPlan.ProjectItem

    private enum Outcome: String { case sent, stopped, rowsNotAppended = "rows not appended" }

    private func perform(client: LabKeyClient, reason: String, force: Bool) async {
        client.setNetworkOverride(force)
        AppLog.record("sync", "run starts: \(reason)")
        backgroundTime.runStarted()
        stoppedForBackground = false
        report = SyncRunReport()
        rowsRefusedInRun = 0
        startLogRun()
        walkTally = WalkTally()
        var ending = SyncRunPuts.Ending.notReached
        var stopError: Error?
        do {
            // Task b101: one run's PUTs (`SyncRunPuts`). A refused PUT is judged by this run only; when the
            // walk got to its end, what waited goes again once a PUT of the run went, or the run ends as
            // "the key was not accepted" when none went.
            ending = try await SyncRunPuts.run(client: client, note: { AppLog.record("sync", $0) }, end: endOfRun(client, force: force)) { puts in
                try await self.walk(client, force: force, puts: puts)
            }
        } catch {
            stopError = error
        }
        client.setNetworkOverride(false)
        puts = nil
        var sentSomething = walkTally.sentSomething
        var failed = walkTally.failed
        var heldUp = walkTally.heldUp
        let logsDone = walkTally.logsDone
        switch ending {
        case .notReached: break
        case .done(let sentAgain):
            if sentAgain > 0 { sentSomething = true }
        case .held(let sentAgain):
            if sentAgain > 0 { sentSomething = true }
            heldUp = true
        }
        if let stopError {
            if stoppedForBackground {
                heldUp = true
            } else {
                failed = true
                AppLog.record("sync", "run stopped: \(Self.describe(stopError))")
            }
        }
        isRunning = false
        workTask = nil
        inFlightPath = nil
        backgroundTime.runStopped()
        // Task 90: what is left, kept for a launch in the background, and iOS asked to go on with it.
        workLeft = SyncBackgroundSchedule.workLeft(filesLeft: filesLeft, failed: failed, rowsRefused: rowsRefusedInRun > 0 || report.anyRefused, logsDone: logsDone)
        if sentSomething {
            lastSentAt = Date()
        }
        persist()
        if !checkMode { askForTheProcessingTask() }
        lastRefused = report.anyRefused
        // Task 150: a run stopped by a refused key it never wrote down (the end of the run) counts too. Once the lab
        // has taken a file from this iPad (`lastSentAt`, kept across launches), a 403 on files alone is the key's role.
        lastKeyRefused = report.keyRefused(stoppedBy: stopError, labTookBefore: lastSentAt != nil)
        if failed || report.anyRefused {
            failures += 1
            if !checkMode { scheduleRetry() }
        } else if !heldUp {
            failures = 0
        }
        refreshStatus()
        let refused = report.refusedLists.map(\.rawValue).joined(separator: ",")
        lastEnding = failed ? "stopped" : stoppedForBackground ? "out of time" : heldUp ? "held" : "done"
        AppLog.record("sync", "run ends: \(failed ? "stopped" : stoppedForBackground ? "out of time in the background" : heldUp ? "held" : "done"), \(filesLeft) files left" + (refused.isEmpty ? "" : ", refused lists \(refused)"))
        if stoppedForBackground {
            // The next run starts when the app comes to the front again.
            runAgain = false
        } else if runAgain {
            runAgain = false
            run(reason: "changes during the run")
        } else if heldUp, cameraRuns() {
            // Task 88 (code audit SYNC-6): held by a camera screen: look again once it has closed.
            run(reason: "held by the camera screen")
        }
    }

    /// Task b101: the walk of one run, inside `SyncRunPuts.run`: the Devices row, the record of the yes,
    /// the term map (task b102), the closed logs, every project and room, the live log. True when it got to its end (not held,
    /// not stopped), so the end of the run follows. What it did is kept in `walkTally`, even when it throws.
    private func walk(_ client: LabKeyClient, force: Bool, puts: SyncRunPuts) async throws -> Bool {
        self.puts = puts
        var sentSomething = false
        var failed = false
        var heldUp = false
        var logsDone = false
        defer { walkTally = WalkTally(sentSomething: sentSomething, failed: failed, heldUp: heldUp, logsDone: logsDone) }
        try await ensureDeviceRow(client)
        // Task b99: the lab's record of the person's yes, right after the Devices row (`SyncRunOrder`).
        try await sendConsentRecord(client)
        // Task b102: the lab's term map, right after the record of the yes (`SyncRunOrder`).
        try await sendOntologyTerms(client)
        // Task 90: the closed logs before the rooms (`SyncRunOrder`), so a short run delivers them.
        try await sendLogs(client, endOfSession: false, force: force, part: .closed)
        // Task 88: every project and every room on the iPad; with empty records (a new install,
        // an update) that is all of them, the past scans too. Task 90: the background uploads'
        // answers go into the records, and the files still uploading are left out.
        await uploads?.ready()
        // The owner, 2026-10-27: a picture goes only once a person let it go on Check pictures,
        // so none with people in it leaves the iPad (`SyncPeopleFilter`).
        let plan = try await SyncPlan.make(store: store, deviceID: device.deviceID, handoff: uploads?.book ?? SyncHandoffBook(), onlyCheckedPictures: true, includesTheDemo: sendsTheDemo, hashes: fileHashes)
        if !plan.held.isEmpty { AppLog.record("sync", "kept on the iPad, recorded while sending was off: \(plan.held.line)") }
        let keptBack = plan.projects.flatMap(\.rooms).reduce(0) { $0 + $1.picturesKeptBack }
        if keptBack > 0 { AppLog.record("sync", "pictures waiting or staying on the iPad: \(keptBack)") }
        uploads?.forgetFinished(plan.handoffApplied)
        queuedBigFiles = Dictionary(plan.unsentFiles.filter { $0.bytes > SyncHandoff.minimumBytes }.map { ($0.labKeyPath, $0) }, uniquingKeysWith: { first, _ in first })
        filesLeft = plan.filesLeft
        counted = true
        // This launch has counted once, so the last launch's work left no longer speaks for it.
        workLeftAtLaunch = .nothing
        status = .sending(filesLeft: filesLeft)
        AppLog.record("sync", "plan projects=\(plan.projects.count) rooms=\(plan.projects.reduce(0) { $0 + $1.rooms.count }) files=\(filesLeft)")

        walk: for project in plan.projects {
            try Task.checkCancellation()
            // Task b85a: the last look at the marks before the project's files go.
            let projectHold = SyncOffMarks.projectHold(projectDirectory: project.directory)
            if projectHold == .everything {
                AppLog.record("sync", "a project kept on the iPad: made while sending was off")
                continue walk
            }
            var projectRecord = project.record
            let projectOutcome = try await send(projectRecord.unsent(from: project.manifest), client: client, puts: puts, force: force, record: &projectRecord, directory: project.directory, sentSomething: &sentSomething, heldUp: &heldUp) { client, record in
                try await self.appendProjectRows(client, work: project, record: &record)
            }
            if heldUp { break walk }
            // A refused list waits for the next try; a refused file is set aside (task 88, code audit SYNC-8).
            if projectOutcome == .stopped {
                failed = true
                break walk
            }
            for room in project.rooms {
                try Task.checkCancellation()
                if SyncOffMarks.roomStays(roomDirectory: room.directory) {
                    AppLog.record("sync", "a room kept on the iPad: recorded while sending was off")
                    filesLeft = max(0, filesLeft - room.unsent.count)
                    continue
                }
                var roomRecord = room.record
                let outcome = try await send(roomRecord.unsent(from: room.manifest), client: client, puts: puts, force: force, record: &roomRecord, directory: room.directory, sentSomething: &sentSomething, heldUp: &heldUp) { client, record in
                    try await self.appendRoomRows(client, work: room, record: &record)
                }
                if heldUp { break walk }
                if outcome == .stopped {
                    failed = true
                    break walk
                }
            }
        }
        if !heldUp {
            try await sendLogs(client, endOfSession: false, force: force, part: .live)
            logsDone = true
        }
        return !heldUp && !failed
    }

    /// Task b101: the engine's part of the end of the run (`SyncRunPuts.EndOfRun`): the record of the
    /// yes and the logs again, the walk's last looks before each file (a hold, a file handed to the
    /// background upload session meanwhile, a file kept back), and the run's report.
    private func endOfRun(_ client: LabKeyClient, force: Bool) -> SyncRunPuts.EndOfRun {
        SyncRunPuts.EndOfRun(
            consent: { try await self.sendConsentRecord(client) },
            ontology: { try await self.sendOntologyTerms(client) },
            logs: { try await self.sendLogs(client, endOfSession: false, force: force, part: .all) },
            look: { file in
                if let hold = self.holdNow(force: force) {
                    AppLog.record("sync", "held: \(hold.rawValue)")
                    return .hold
                }
                // Task 90: handed to the background upload session since the walk, as the walk skips it.
                // Task b85a: the last look, right before the file goes.
                if self.uploads?.isPending(file.labKeyPath) == true || SyncOffMarks.keepsBack(file.localURL) {
                    self.filesLeft = max(0, self.filesLeft - 1)
                    return .skip
                }
                self.inFlightPath = file.labKeyPath
                return .send
            },
            answered: { file, result in
                self.inFlightPath = nil
                switch result {
                case .success(let answer):
                    self.report.record(file.kind, .success(answer))
                    self.queuedBigFiles[file.labKeyPath] = nil
                    self.filesLeft = max(0, self.filesLeft - 1)
                    self.status = .sending(filesLeft: self.filesLeft)
                case .failure(let deferred as SyncUploadDeferred):
                    self.queuedBigFiles[file.labKeyPath] = nil
                    AppLog.record("sync", "a file waits for the next sync: \(deferred.rawValue)")
                case .failure(let error):
                    self.report.record(file.kind, .failure(error))
                    AppLog.record("sync", "refused a file put again: \(Self.describe(error))")
                }
            },
            refused: { waited in
                let notAccepted = LabKeyError.keyNotAccepted(status: 403)
                if waited.consent { self.report.record(.consent, .failure(notAccepted)) }
                if waited.ontology { self.report.record(.ontology, .failure(notAccepted)) }
                if waited.logs { self.report.record(.log, .failure(notAccepted)) }
                for item in waited.files { self.report.record(item.file.kind, .failure(notAccepted)) }
            }
        )
    }

    /// Sends the files in batches, appends the rows after each batch, writes the record after every
    /// answer. Nil when nothing was done; `.sent` when every batch went; else the first bad outcome.
    /// `heldUp` is set when the conditions changed under the run (Wi-Fi gone, battery low).
    private func send(
        _ unsent: [SyncFile], client: LabKeyClient, puts: SyncRunPuts, force: Bool, record: inout SendRecord, directory: URL, sentSomething: inout Bool, heldUp: inout Bool,
        rows: (LabKeyClient, inout SendRecord) async throws -> Void
    ) async throws -> Outcome? {
        let batches = SyncPolicy.batches(unsent)
        let refusedBeforeAll = rowsRefusedInRun
        if batches.isEmpty {
            // Rows left over from a run that stopped between the files and the rows. A refused list
            // is written down by `insert` and waits for the next try.
            let refusedBefore = rowsRefusedInRun
            try await rows(client, &record)
            try? record.save(toDirectory: directory)
            return rowsRefusedInRun > refusedBefore ? .rowsNotAppended : nil
        }
        for batch in batches {
            if let hold = holdNow(force: force) {
                heldUp = true
                AppLog.record("sync", "held: \(hold.rawValue)")
                return .stopped
            }
            let batchID = UUID()
            let startedAt = Date()
            var bytes: Int64 = 0
            var count = 0
            var skipped = 0
            // Task b101: unconfirmed files wait for a later attempt.
            var waiting = 0
            var outcome = Outcome.sent
            var stopError: Error?
            let refusedBefore = rowsRefusedInRun
            do {
                for file in batch {
                    try Task.checkCancellation()
                    // Task 90: handed to the background upload session since the plan was made.
                    if uploads?.isPending(file.labKeyPath) == true {
                        skipped += 1
                        filesLeft = max(0, filesLeft - 1)
                        continue
                    }
                    // Task b85a: the last look, right before the file goes.
                    if SyncOffMarks.keepsBack(file.localURL) {
                        skipped += 1
                        filesLeft = max(0, filesLeft - 1)
                        continue
                    }
                    // Task 88 (code audit SYNC-8): a file the lab refused waits its turn and doesn't hold the rest.
                    if !refusedFiles.triesAgain(file.labKeyPath, now: Date()) {
                        skipped += 1
                        continue
                    }
                    let answer: LabKeyAnswer
                    inFlightPath = file.labKeyPath
                    do {
                        guard let taken = try await puts.put(file, directory: directory) else {
                            // Task b101: this file waits for another attempt.
                            inFlightPath = nil
                            waiting += 1
                            continue
                        }
                        answer = taken
                        report.record(file.kind, .success(answer))
                    } catch {
                        inFlightPath = nil
                        report.record(file.kind, .failure(error))
                        if SyncRefusedFiles.setsAside(error) {
                            // Task 88 (code audit SYNC-8): set aside; the walk goes on with the others.
                            refusedFiles.refused(file.labKeyPath, at: Date())
                            AppLog.record("sync", "refused file set aside kind=\(file.kind.rawValue): \(Self.describe(error))")
                            skipped += 1
                            continue
                        }
                        throw error
                    }
                    inFlightPath = nil
                    refusedFiles.delivered(file.labKeyPath)
                    queuedBigFiles[file.labKeyPath] = nil
                    record.record(file, answer: answer, at: Date())
                    try? record.save(toDirectory: directory)
                    bytes += file.bytes
                    count += 1
                    filesLeft = max(0, filesLeft - 1)
                    status = .sending(filesLeft: filesLeft)
                    sentSomething = true
                }
                try await rows(client, &record)
                try? record.save(toDirectory: directory)
                if rowsRefusedInRun > refusedBefore { outcome = .rowsNotAppended }
            } catch {
                outcome = count + skipped + waiting == batch.count ? .rowsNotAppended : .stopped
                if Task.isCancelled {
                    AppLog.record("sync", "stopped at file \(count + 1) of the batch: the time in the background ran out")
                } else {
                    AppLog.record("sync", "refused \(outcome == .stopped ? "file \(count + 1) of the batch" : "rows"): \(Self.describe(error))")
                }
                // A refused key or a lost link stops the run; a refused file stops the walk.
                if Self.stopsTheRun(error) || outcome == .rowsNotAppended { stopError = error }
            }
            if count > 0, !Task.isCancelled {
                let row = SyncRows.uploadRow(batchID: batchID, deviceID: device.deviceID, startedAt: startedAt, finishedAt: Date(), files: count, bytes: bytes, outcome: outcome.rawValue)
                _ = try? await insert(client, .uploads, [row])
            }
            AppLog.record("sync", "batch \(batchID.uuidString) files=\(count) bytes=\(bytes) outcome=\(outcome.rawValue)")
            if let stopError { throw stopError }
            if outcome == .stopped { return outcome }
        }
        return rowsRefusedInRun > refusedBeforeAll ? .rowsNotAppended : .sent
    }

    private func appendRoomRows(_ client: LabKeyClient, work: RoomWork, record: inout SendRecord) async throws {
        // Task b85a: the last look before the room's rows go.
        guard !SyncOffMarks.roomStays(roomDirectory: work.directory) else { return }
        let waiting = record.picturesWithoutRows
        for chunk in stride(from: 0, to: waiting.count, by: Self.rowsPerInsert).map({ Array(waiting[$0..<min($0 + Self.rowsPerInsert, waiting.count)]) }) {
            let batchID = UUID()
            let rows = chunk.map { SyncRows.pictureRow($0, deviceID: device.deviceID, projectID: work.project.id, roomID: work.room.id, batchID: batchID) }
            guard try await insert(client, .pictures, rows) else { break }
            record.recordRows(forPaths: Set(chunk.map(\.labKeyPath)), at: Date())
        }
        let now = Date()
        if let roomHash = work.manifest.first(where: { $0.relativePath == "room.json" })?.sha256, record.needsRows(of: .roomVersions, sourceHash: roomHash) {
            if try await insert(client, .roomVersions, [SyncRows.roomVersionRow(room: work.room, samplerCount: work.samplerCount, ventCount: work.ventCount, deviceID: device.deviceID, sentAt: now)]) {
                record.recordRows(of: .roomVersions, sourceHash: roomHash)
            }
        }
        if let source = work.manifest.first(where: { $0.relativePath == "annotations.json" }),
           // Task 133, review 1: the rows' positions in the scan's frame, as SYNC.md says, also from an older file.
           let annotations = try? source.annotationsForRows(alignment: work.manifest.lazy.compactMap { $0.scanAlignmentForRows(roomID: work.room.id) }.first) {
            let annotationsHash = source.sourceSHA256
            if record.needsRows(of: .ventVersions, sourceHash: annotationsHash) {
                let rows = SyncRows.ventRows(annotations, sentAt: now)
                let inserted = rows.isEmpty ? true : try await insert(client, .ventVersions, rows)
                if inserted {
                    record.recordRows(of: .ventVersions, sourceHash: annotationsHash)
                }
            }
            if record.needsRows(of: .samplerVersions, sourceHash: annotationsHash) {
                let rows = SyncRows.samplerRows(annotations, sentAt: now)
                let inserted = rows.isEmpty ? true : try await insert(client, .samplerVersions, rows)
                if inserted {
                    record.recordRows(of: .samplerVersions, sourceHash: annotationsHash)
                }
            }
        }
        // Task 82: one CO2Readings row per reading not sent yet. The file is append only, so the
        // record's count says where to go on. Task 89: only readings of a session are rows; the
        // others are passed over and counted, so the count stays the place in the file.
        if work.manifest.contains(where: { $0.kind == .sensor }) {
            let readings = try CO2ReadingsFile.load(from: work.directory)
            let unsent = record.unsentCO2Readings(of: readings)
            var appended = 0
            for chunk in stride(from: 0, to: unsent.count, by: Self.rowsPerInsert).map({ Array(unsent[$0..<min($0 + Self.rowsPerInsert, unsent.count)]) }) {
                let rows = SyncRows.co2ReadingRows(chunk, roomID: work.room.id, sentAt: now)
                if !rows.isEmpty {
                    guard try await insert(client, .co2Readings, rows) else { break }
                }
                record.recordCO2Rows(sent: chunk.count)
                try? record.save(toDirectory: work.directory)
                appended += rows.count
            }
            if appended > 0 { AppLog.record("sync", "CO2Readings rows appended room=\(work.room.id.uuidString) rows=\(appended)") }
        }
    }

    private func appendProjectRows(_ client: LabKeyClient, work: ProjectWork, record: inout SendRecord) async throws {
        guard SyncOffMarks.projectHold(projectDirectory: work.directory) == .none else { return }
        guard let hash = work.manifest.first(where: { $0.relativePath == "project.json" })?.sha256, record.needsRows(of: .projectVersions, sourceHash: hash) else { return }
        guard try await insert(client, .projectVersions, [SyncRows.projectVersionRow(work.project, sentAt: Date())]) else { return }
        record.recordRows(of: .projectVersions, sourceHash: hash)
    }

    /// The Devices row, once per iPad: appended on the first run with a key. A duplicate is done. Task 94 (code audit
    /// SYNC-14): once per iPad ID, so a backup restored onto another iPad sends a row for its new ID.
    private func ensureDeviceRow(_ client: LabKeyClient) async throws {
        guard SyncRows.devicesRowDue(sentFor: deviceRowSentFor, deviceID: device.deviceID) else { return }
        let row = SyncRows.deviceRow(deviceID: device.deviceID, name: device.name, model: device.model, appBuild: device.appBuild, enrolledOn: Date())
        guard try await insert(client, .devices, [row]) else { return }
        deviceRowSentAt = Date()
        deviceRowSentFor = device.deviceID
        persist()
        AppLog.record("sync", "device row appended")
    }

    /// Task b99: the lab's record of the person's yes (`ConsentLabRecord`), once per answer; a no is never
    /// sent, and the gate holds everything without a yes. A refusal of the lab is written down and the
    /// run goes on (the record stays due and goes with the next try); a refused key or a lost link stops
    /// the run, as for any file. A record that can't be written on the iPad waits for the next run.
    private func sendConsentRecord(_ client: LabKeyClient) async throws {
        guard let consentRecordDirectory else { return }
        do {
            guard let sent = try await ConsentLabRecord.sendIfDue(consent: consent, policyVersion: policyVersion, deviceID: device.deviceID, appVersion: device.appVersion, appBuild: device.appBuild, directory: consentRecordDirectory, client: client) else { return }
            report.record(.consent, .success(sent.answer))
            AppLog.record("sync", "consent record sent policy=\(sent.record.policyVersion) answer=\(sent.answer.rawValue)")
        } catch LabKeyError.setAside {
            // Task b101: the record waits for another attempt.
            puts?.waits(.consent)
        } catch let error as LabKeyError {
            report.record(.consent, .failure(error))
            AppLog.record("sync", "consent record refused: \(Self.describe(error))")
            if Self.stopsTheRun(error) { throw error }
        } catch {
            AppLog.record("sync", "consent record not written on the iPad: \(Self.describe(error))")
        }
    }

    /// Task b102: the lab's term map (`OntologyLabRecord`), once per device per map (its version and hash), only with
    /// a yes to the current policy. Handled as the record of the yes: a refusal is written down and the
    /// run goes on; a refused key or a lost link stops it; refused before any PUT of the run went, it waits.
    private func sendOntologyTerms(_ client: LabKeyClient) async throws {
        guard let ontologyRecordDirectory, let ontologyTerms else { return }
        do {
            guard let sent = try await OntologyLabRecord.sendIfDue(terms: ontologyTerms, consent: consent, policyVersion: policyVersion, deviceID: device.deviceID, directory: ontologyRecordDirectory, client: client) else { return }
            report.record(.ontology, .success(sent.answer))
            AppLog.record("sync", "ontology terms sent answer=\(sent.answer.rawValue)")
        } catch LabKeyError.setAside {
            puts?.waits(.ontology)
        } catch let error as LabKeyError {
            report.record(.ontology, .failure(error))
            AppLog.record("sync", "ontology terms refused: \(Self.describe(error))")
            if Self.stopsTheRun(error) { throw error }
        } catch {
            AppLog.record("sync", "ontology terms not sent: \(Self.describe(error))")
        }
    }

    /// Appends rows to one list. A refusal of the lab is written down (the list, the status, what the
    /// server said) and the run goes on: false, and the list is tried again with the policy's waits.
    /// A refused key or a lost link throws and stops the run.
    @discardableResult
    private func insert(_ client: LabKeyClient, _ list: SyncList, _ rows: [SyncRow]) async throws -> Bool {
        do {
            // 2026-10-22: one row whose key the lab holds (or twice in one batch: the same picture in
            // two rooms) made the lab refuse the whole batch as a duplicate, and no row was written.
            // Rows with the same key go once; a duplicate answer for several rows is tried row by row.
            let unique = SyncRows.uniqueByKey(rows, list: list)
            var answer = try await client.insertRows(into: list, rows: unique)
            if answer == .alreadyThere, unique.count > 1 {
                var created = false
                for row in unique where try await client.insertRows(into: list, rows: [row]) == .created { created = true }
                answer = created ? .created : .alreadyThere
            }
            report.record(list, .success(answer))
            return true
        } catch {
            report.record(list, .failure(error))
            AppLog.record("sync", SyncRunReport.refusalLine(list: list, error: error))
            if Self.stopsTheRun(error) { throw error }
            rowsRefusedInRun += 1
            return false
        }
    }

    /// A refused key, no answer, or anything that is not the lab's refusal.
    private static func stopsTheRun(_ error: Error) -> Bool {
        if case LabKeyError.refused = error { return false }
        if case LabKeyError.setAside = error { return false }
        return true
    }

    // MARK: The app's logs (task 87)

    /// Sends what the lab does not hold yet of the flight recorder files and the self-test logs, one
    /// AppLogs row per file sent. The live file goes when it has grown by 64 KB, or at the end of a
    /// session (`endOfSession`).
    private func sendLogs(_ client: LabKeyClient, endOfSession: Bool, force: Bool, part: SyncLogs.Part = .all) async throws {
        guard let flight = try? FlightRecorder.defaultDirectory() else { return }
        let selftest = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("selftest", isDirectory: true)
        var live: Set<String> = []
        if let current = FlightRecorder.shared.currentFileURL { live.insert(current.lastPathComponent) }
        // A self test writes its log while it runs: a file written to during this launch is live.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: selftest.path)) ?? [] {
            let modified = (try? selftest.appendingPathComponent(name).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified >= launchedAt { live.insert(name) }
        }
        let files = SyncLogs.files(flightDirectory: flight, selftestDirectory: selftest, liveNames: live)
        var record = logRecordDirectory.map(LogSendRecord.load(fromDirectory:)) ?? LogSendRecord()
        record.keepOnly(names: Set(files.map(\.name)))
        // Task b85a: a file written to in a walked off time, with no cut in the record, goes not at all.
        let sends = SyncLogs.plan(files, record: record, deviceID: device.deviceID, endOfSession: endOfSession, part: part, offWindows: offState.logWindows)
        // Task b85a, fix round 1: no id of a room or project that stays on the iPad goes in a log line.
        var held: Set<UUID> = []
        if !sends.isEmpty {
            do {
                held = try await SyncOffSweep.heldIDs(store: store)
            } catch {
                AppLog.record("sync", "logs held: the rooms that stay could not be listed: \(Self.describe(error))")
                return
            }
        }
        for send in sends {
            if let hold = holdNow(force: force) {
                AppLog.record("sync", "logs held: \(hold.rawValue)")
                break
            }
            let cut = record.files[send.file.name]?.offCut == true
            do {
                let bytes = send.isWhole ? try Data(contentsOf: send.file.url).prefix(Int(send.end)) : try SyncLogs.bytes(of: send)
                let answer = try await client.putBytes(SyncLogs.redact(bytes, ids: held), to: send.labKeyPath)
                report.record(.log, .success(answer))
            } catch LabKeyError.setAside {
                // Task b101: the logs are planned again at the end of the run.
                puts?.waits(.log)
                continue
            } catch {
                report.record(.log, .failure(error))
                AppLog.record("sync", "log refused file=\(send.file.name): \(Self.describe(error))")
                if Self.stopsTheRun(error) { throw error }
                continue
            }
            record.recordSent(send)
            let fileData = (try? Data(contentsOf: send.file.url)) ?? Data()
            let text = SyncLogs.rowText(of: send, fileData: fileData, cut: cut)
            // Task 139: the piece is at the lab, so its row is owed, in the same write, until the lab takes it.
            let owed = LogSendRecord.OwedRow(
                file: send.file.name, filePath: send.labKeyPath, startedAt: send.file.startedAt, bytes: send.end,
                warnings: SyncLogs.warningCount(in: text), appBuild: SyncLogs.appBuild(in: fileData) ?? device.appBuild, sentAt: Date()
            )
            record.owe(owed)
            if let logRecordDirectory { try? record.save(toDirectory: logRecordDirectory) }
            try await insertLogRow(client, owed, record: &record)
        }
        // Task 139 (store recheck, pass 02): the rows owed since an earlier run. Review 1, M2: after the rooms (the live
        // part, the end of the run, the end of a session), never in the closed part before them, and a row that gets no
        // answer ends the owed rows for this run without stopping it, so a stuck row never holds back a room.
        if part != .closed {
            for owed in record.rowsOwed where !logRowsTriedInRun.contains(owed.filePath) {
                if let hold = holdNow(force: force) {
                    AppLog.record("sync", "log rows held: \(hold.rawValue)")
                    break
                }
                do {
                    try await insertLogRow(client, owed, record: &record)
                } catch {
                    AppLog.record("sync", "owed log rows wait for the next run: \(Self.describe(error))")
                    break
                }
            }
        }
        if let logRecordDirectory { try? record.save(toDirectory: logRecordDirectory) }
        if !sends.isEmpty { AppLog.record("sync", "logs sent=\(sends.count)\(endOfSession ? " at the end of the session" : "")") }
    }

    /// Review 1 of task 139, I1: a new run for the owed AppLogs rows.
    private func startLogRun() {
        logRun = UUID()
        logRowsTriedInRun = []
    }

    /// Task 139: one owed AppLogs row, at most once per run. It stays owed until the lab took it (or answered that it
    /// holds it). Review 1, I1: only a refusal about the row counts toward letting it go
    /// (`LogSendRecord.countsAsRowRefusal`, once per run, over a day); an outage never does. An error that stops a run is
    /// thrown, as `insert` throws it, and the row waits. The record is written after each answer, as the files' record is.
    private func insertLogRow(_ client: LabKeyClient, _ owed: LogSendRecord.OwedRow, record: inout LogSendRecord) async throws {
        logRowsTriedInRun.insert(owed.filePath)
        defer { if let logRecordDirectory { try? record.save(toDirectory: logRecordDirectory) } }
        do {
            let answer = try await client.insertRows(into: .appLogs, rows: [owed.row(deviceID: device.deviceID)])
            report.record(.appLogs, .success(answer))
            record.rowWent(forPath: owed.filePath)
        } catch {
            report.record(.appLogs, .failure(error))
            AppLog.record("sync", SyncRunReport.refusalLine(list: .appLogs, error: error))
            if Self.stopsTheRun(error) { throw error }
            rowsRefusedInRun += 1
            if record.rowRefused(forPath: owed.filePath, error: error, at: Date(), run: logRun) {
                AppLog.record("sync", "log row let go after \(LogSendRecord.refusalsBeforeLettingGo) refusals over a day file=\(owed.file)")
            }
        }
    }

    /// The app went to the background: the rest of the live log goes now, in the time the system
    /// gives (`backgroundTime`, asked for by `runStarted`).
    private func sessionEnded() {
        guard let client, !checkMode, !isRunning, !cameraRuns(), holdNow(force: false) == nil else { return }
        isRunning = true
        backgroundTime.runStarted()
        stoppedForBackground = false
        startLogRun()
        workTask = Task {
            do {
                // Task b101: a send of its own (`SyncRunPuts`): a refused log waits, and goes again once a
                // log of this send went; when none went, it ends as "the key was not accepted".
                _ = try await SyncRunPuts.run(client: client, note: { AppLog.record("sync", $0) }, end: endOfRun(client, force: false)) { puts in
                    self.puts = puts
                    try await self.sendLogs(client, endOfSession: true, force: false)
                    return true
                }
            } catch {
                AppLog.record("sync", "logs stopped: \(Self.describe(error))")
            }
            puts = nil
            isRunning = false
            workTask = nil
            backgroundTime.runStopped()
            if runAgain, !stoppedForBackground {
                runAgain = false
                run(reason: "changes during the run")
            }
        }
    }

    // MARK: The check against the lab (task 87, DEBUG)

    /// One sync of the demo project into the real lab, then a line per list and per kind of file on
    /// standard output and in the flight recorder. The controller reads LabKey afterwards.
    private func runCheck(_ client: LabKeyClient) async {
        #if DEBUG
        do {
            try await SyncCheckSeed.seed(into: store, jpeg: Self.checkPicture())
        } catch {
            Self.printCheck(["SYNC CHECK the check projects could not be made: \(error)"])
        }
        Self.printCheck(["SYNC CHECK start device=\(device.deviceID)"])
        isRunning = true
        await perform(client: client, reason: "the check against the lab", force: true)
        Self.printCheck(report.checkLines + ["SYNC CHECK finished outcome=\(report.anyRefused ? "refused" : failures > 0 ? "stopped" : "sent")"])
        #endif
    }

    /// A small picture for the check's photo and scan picture.
    private static func checkPicture() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48))
        let image = renderer.image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
            UIColor.white.setFill()
            context.fill(CGRect(x: 16, y: 12, width: 32, height: 24))
        }
        return image.jpegData(compressionQuality: 0.8) ?? Data()
    }

    private static func printCheck(_ lines: [String]) {
        for line in lines {
            print(line)
            AppLog.record("sync", line)
        }
        fflush(stdout)
    }

    private func scheduleRetry() {
        let wait = SyncPolicy.retryWait(afterFailures: failures)
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.run(reason: "trying again after \(Int(wait)) seconds")
        }
    }

    /// For the flight recorder: the status and what the server said, never the key.
    private static func describe(_ error: Error) -> String {
        switch error {
        case LabKeyError.keyNotAccepted(let status): return "the key was not accepted (status \(status))"
        case LabKeyError.refused(let status, let message): return "status \(status): \(message)"
        case LabKeyError.noAnswer(let reason): return "no answer: \(reason)"
        case LabKeyError.notAllowed: return "sending is off: the person's answer"
        case LabKeyError.setAside(let status): return "delivery not confirmed (status \(status)); the file will be tried again"
        default: return String(describing: error)
        }
    }
}

/// Task 88: the system's time in the background, for `SyncBackgroundTime`.
@MainActor final class SystemBackgroundTime: SyncBackgroundTimeAsking {
    func beginBackgroundTime(name: String, expiration: @escaping @MainActor () -> Void) -> Int? {
        let id = UIApplication.shared.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated { expiration() }
        }
        return id == .invalid ? nil : id.rawValue
    }

    func endBackgroundTime(_ id: Int) {
        UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: id))
    }
}
