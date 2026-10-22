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

    /// `deviceID` replaces the iPad's own (the check against the lab, `simulator-check-<date>`).
    @MainActor static func current(deviceID: String? = nil) -> SyncDeviceFacts {
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return SyncDeviceFacts(
            deviceID: deviceID ?? UIDevice.current.identifierForVendor?.uuidString ?? "unknown-device",
            name: UIDevice.current.name,
            model: machine,
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        )
    }
}

/// Task 81: sends everything a room owns straight into the lab's LabKey folder, append only
/// (docs/SYNC.md). It walks every room, builds the manifest minus the record of what was sent, cuts
/// it into batches, puts the files one by one, appends the rows after the files of a batch, writes
/// the record after every answer, and appends one Uploads row per batch. It runs on launch, when a
/// room changes (a few seconds after the last save), when the app comes to the front, on the
/// system's background wake, and at once from "Sync now". It never runs while a camera screen shows.
///
/// Without a key in the build there is no client: `isSetUp` is false and Settings says so.
///
/// Task 87: one refused list does not stop the run. The refusal goes into the flight recorder (the
/// list, the status, what the server said, never the key), the files go on, and the list is tried
/// again with the policy's waits; the status line says the lab did not take the last send. A
/// refused key or a lost link still stops the run. Each run also sends the app's own logs (the
/// flight recorder and the self tests, `SyncLogs`), and the end of a session sends the rest of the
/// live one. In a DEBUG build `-syncTestAgainstLab` runs one sync of the demo project against the
/// real lab and prints what each list and kind of file answered (docs/SYNC.md, "The check").
@MainActor @Observable final class SyncEngine {
    static let changeQuietSeconds: Double = 5
    static let cameraRecheckSeconds: Double = 30
    static let rowsPerInsert = 200
    static let uiTestingKeyArgument = "-uiTestingLabKeyKey"
    static let syncCheckArgument = "-syncTestAgainstLab"

    let isSetUp: Bool
    private(set) var status: SyncStatus = .notSetUp
    private(set) var lastSentAt: Date?
    var useCellular: Bool {
        didSet { persist(); refreshStatus(); kick(reason: "cellular switch") }
    }
    var paused: Bool {
        didSet {
            persist()
            if paused { retryTask?.cancel() }
            refreshStatus()
            if !paused { kick(reason: "resumed") }
        }
    }
    /// True while a camera screen shows (the scan, placing): nothing is sent then.
    @ObservationIgnored var cameraRuns: () -> Bool = { false }

    @ObservationIgnored private let client: LabKeyClient?
    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let settings: SyncSettings
    @ObservationIgnored private let device: SyncDeviceFacts
    @ObservationIgnored private let conditions: SyncConditionsSource
    @ObservationIgnored private var deviceRowSentAt: Date?
    @ObservationIgnored private var filesLeft = 0
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var runAgain = false
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var changeTask: Task<Void, Never>?
    @ObservationIgnored private var deferredTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    /// Task 87: what this run did, per list and per kind of file.
    @ObservationIgnored private var report = SyncRunReport()
    @ObservationIgnored private var rowsRefusedInRun = 0
    /// The last run ended with a refusal of the lab: the status line says so.
    @ObservationIgnored private var lastRefused = false
    /// Where `log-send-record.json` is kept.
    @ObservationIgnored private let logRecordDirectory: URL?
    @ObservationIgnored private let launchedAt = Date()
    @ObservationIgnored private var logTaskID = UIBackgroundTaskIdentifier.invalid
    /// `-syncTestAgainstLab`: one run of the demo project, printed, nothing else.
    @ObservationIgnored private let checkMode: Bool

    init(client: LabKeyClient?, store: any ProjectStoring, settings: SyncSettings, device: SyncDeviceFacts, conditions: SyncConditionsSource, logRecordDirectory: URL? = try? FlightRecorder.defaultDirectory(), checkMode: Bool = false) {
        self.client = client
        self.logRecordDirectory = logRecordDirectory
        self.checkMode = checkMode
        self.store = store
        self.settings = settings
        self.device = device
        self.conditions = conditions
        isSetUp = client != nil
        let saved = settings.load()
        useCellular = saved.useCellular
        paused = saved.paused
        lastSentAt = saved.lastSentAt
        deviceRowSentAt = saved.deviceRowSentAt
    }

    /// The key comes from the build (`LabKeyAPIKey` in Info.plist, filled from the Keychain by the build
    /// script). Empty means no client. UI tests pass a fake key with `-uiTestingLabKeyKey` and get a
    /// session that answers everything itself, so nothing reaches the network.
    static func make(arguments: [String], store: any ProjectStoring, keepsSettings: Bool) -> SyncEngine {
        var key = (Bundle.main.object(forInfoDictionaryKey: "LabKeyAPIKey") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var configuration: URLSessionConfiguration?
        #if DEBUG
        if let index = arguments.firstIndex(of: uiTestingKeyArgument), index + 1 < arguments.count {
            key = arguments[index + 1]
            let stubbed = URLSessionConfiguration.ephemeral
            stubbed.protocolClasses = [SyncUITestStub.self]
            configuration = stubbed
        }
        #endif
        var store = store
        var settings = SyncSettings(defaults: keepsSettings ? .standard : nil)
        var device = SyncDeviceFacts.current()
        var logRecordDirectory = try? FlightRecorder.defaultDirectory()
        var checkMode = false
        #if DEBUG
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
        }
        // Diagnosis (2026-10-22): the same run on an ordinary session instead of the background one.
        if arguments.contains("-syncForegroundSession"), configuration == nil {
            configuration = URLSessionConfiguration.default
        }
        #endif
        var client: LabKeyClient?
        if !key.isEmpty {
            let background = configuration ?? {
                let background = URLSessionConfiguration.background(withIdentifier: LabKeyClient.backgroundSessionIdentifier)
                background.sessionSendsLaunchEvents = true
                return background
            }()
            client = LabKeyClient(apiKey: key, configuration: background)
        }
        return SyncEngine(client: client, store: store, settings: settings, device: device, conditions: SyncConditionsSource(), logRecordDirectory: logRecordDirectory, checkMode: checkMode)
    }

    /// "2026-10-22", in the Mac's time zone.
    static func checkDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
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
        conditions.onChange = { [weak self] in
            self?.refreshStatus()
            self?.kick(reason: "the connection changed")
        }
        client.backgroundEventsDone = {
            Task { @MainActor in SyncAppDelegate.finishBackgroundEvents() }
        }
        NotificationCenter.default.addObserver(forName: SyncAppDelegate.backgroundWake, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.run(reason: "background wake") }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sessionEnded() }
        }
        run(reason: "launch")
    }

    func appBecameActive() {
        guard started, !checkMode else { return }
        refreshStatus()
        kick(reason: "the app came to the front")
    }

    /// A save of a room: run a few seconds after the last one.
    func roomChanged() {
        guard isSetUp, !checkMode else { return }
        changeTask?.cancel()
        changeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.changeQuietSeconds))
            guard !Task.isCancelled else { return }
            self?.run(reason: "a room changed")
        }
    }

    /// The Settings row: at once, also on cellular or a low battery. Not while paused.
    func syncNow() {
        run(reason: "sync now", force: true)
    }

    private func kick(reason: String) {
        guard !checkMode, currentHold() == nil else { return }
        run(reason: reason)
    }

    private static func syncNowIgnores(_ hold: SyncHold) -> Bool {
        switch hold {
        case .wiFiOnly, .lowBattery, .lowDataMode: return true
        case .notSetUp, .paused, .noConnection: return false
        }
    }

    /// The hold that stops a send now. The check against the lab is never held.
    private func holdNow(force: Bool) -> SyncHold? {
        guard !checkMode, let hold = currentHold(), !(force && Self.syncNowIgnores(hold)) else { return nil }
        return hold
    }

    private func currentHold() -> SyncHold? {
        SyncPolicy.hold(conditions.current(hasKey: client != nil, paused: paused, cellularAllowed: useCellular))
    }

    private func refreshStatus() {
        status = SyncStatus(hold: currentHold(), filesLeft: filesLeft, isSending: isRunning, failedBefore: failures > 0, lastRefused: lastRefused)
    }

    private func persist() {
        settings.save(SyncSettings.Values(useCellular: useCellular, paused: paused, lastSentAt: lastSentAt, deviceRowSentAt: deviceRowSentAt))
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
        status = .sending(filesLeft: filesLeft)
        Task { await perform(client: client, reason: reason, force: force) }
    }

    // MARK: The run

    private struct RoomWork {
        let project: Project
        let room: RoomRecord
        let samplerCount: Int
        let ventCount: Int
        let directory: URL
        var manifest: [SyncFile]
        var record: SendRecord
    }

    private struct ProjectWork {
        let project: Project
        let directory: URL
        var manifest: [SyncFile]
        var record: SendRecord
    }

    private enum Outcome: String { case sent, stopped, rowsNotAppended = "rows not appended" }

    private func perform(client: LabKeyClient, reason: String, force: Bool) async {
        AppLog.record("sync", "run starts: \(reason)")
        var sentSomething = false
        var failed = false
        var heldUp = false
        report = SyncRunReport()
        rowsRefusedInRun = 0
        do {
            try await ensureDeviceRow(client)
            var rooms: [RoomWork] = []
            var projects: [UUID: ProjectWork] = [:]
            for summary in try await store.listProjects() {
                for room in try await store.roomSummaries(projectID: summary.project.id) {
                    guard let directory = await store.roomDirectoryURL(projectID: summary.project.id, roomID: room.room.id) else { continue }
                    let deviceID = device.deviceID
                    let (projectID, roomID) = (summary.project.id, room.room.id)
                    let manifest = await Task.detached { SyncManifest.files(forRoomDirectory: directory, deviceID: deviceID, projectID: projectID, roomID: roomID) }.value
                    rooms.append(RoomWork(project: summary.project, room: room.room, samplerCount: room.samplerCount, ventCount: room.hvacCount, directory: directory, manifest: manifest, record: SendRecord.load(fromDirectory: directory)))
                    if projects[projectID] == nil {
                        let projectDirectory = directory.deletingLastPathComponent().deletingLastPathComponent()
                        let projectManifest = await Task.detached { SyncManifest.files(forProjectDirectory: projectDirectory, deviceID: deviceID, projectID: projectID) }.value
                        projects[projectID] = ProjectWork(project: summary.project, directory: projectDirectory, manifest: projectManifest, record: SendRecord.load(fromDirectory: projectDirectory))
                    }
                }
            }
            filesLeft = rooms.reduce(0) { $0 + $1.record.unsent(from: $1.manifest).count } + projects.values.reduce(0) { $0 + $1.record.unsent(from: $1.manifest).count }
            status = .sending(filesLeft: filesLeft)

            walk: for projectID in projects.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
                guard let project = projects[projectID] else { continue }
                var projectRecord = project.record
                let projectOutcome = try await send(projectRecord.unsent(from: project.manifest), client: client, force: force, record: &projectRecord, directory: project.directory, sentSomething: &sentSomething, heldUp: &heldUp) { client, record in
                    try await self.appendProjectRows(client, work: project, record: &record)
                }
                if heldUp { break walk }
                // A refused list waits for the next try; a refused file stops the walk.
                if projectOutcome == .stopped {
                    failed = true
                    break walk
                }
                for room in rooms where room.project.id == projectID {
                    var roomRecord = room.record
                    let outcome = try await send(roomRecord.unsent(from: room.manifest), client: client, force: force, record: &roomRecord, directory: room.directory, sentSomething: &sentSomething, heldUp: &heldUp) { client, record in
                        try await self.appendRoomRows(client, work: room, record: &record)
                    }
                    if heldUp { break walk }
                    if outcome == .stopped {
                        failed = true
                        break walk
                    }
                }
            }
            if !heldUp { try await sendLogs(client, endOfSession: false, force: force) }
        } catch {
            failed = true
            AppLog.record("sync", "run stopped: \(Self.describe(error))")
        }
        isRunning = false
        if sentSomething {
            lastSentAt = Date()
            persist()
        }
        lastRefused = report.anyRefused
        if failed || report.anyRefused {
            failures += 1
            if !checkMode { scheduleRetry() }
        } else if !heldUp {
            failures = 0
        }
        refreshStatus()
        let refused = report.refusedLists.map(\.rawValue).joined(separator: ",")
        AppLog.record("sync", "run ends: \(failed ? "stopped" : heldUp ? "held" : "done"), \(filesLeft) files left" + (refused.isEmpty ? "" : ", refused lists \(refused)"))
        if runAgain {
            runAgain = false
            run(reason: "changes during the run")
        }
    }

    /// Sends the files in batches, appends the rows after each batch, writes the record after every
    /// answer. Nil when nothing was done; `.sent` when every batch went; else the first bad outcome.
    /// `heldUp` is set when the conditions changed under the run (Wi-Fi gone, battery low).
    private func send(
        _ unsent: [SyncFile], client: LabKeyClient, force: Bool, record: inout SendRecord, directory: URL, sentSomething: inout Bool, heldUp: inout Bool,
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
            var outcome = Outcome.sent
            var stopError: Error?
            let refusedBefore = rowsRefusedInRun
            do {
                for file in batch {
                    let answer: LabKeyAnswer
                    do {
                        answer = try await client.putFile(at: file.localURL, to: file.labKeyPath)
                        report.record(file.kind, .success(answer))
                    } catch {
                        report.record(file.kind, .failure(error))
                        throw error
                    }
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
                outcome = count == batch.count ? .rowsNotAppended : .stopped
                AppLog.record("sync", "refused \(outcome == .stopped ? "file \(count + 1) of the batch" : "rows"): \(Self.describe(error))")
                // A refused key or a lost link stops the run; a refused file stops the walk.
                if Self.stopsTheRun(error) || outcome == .rowsNotAppended { stopError = error }
            }
            if count > 0 {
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
        let waiting = record.picturesWithoutRows
        for chunk in stride(from: 0, to: waiting.count, by: Self.rowsPerInsert).map({ Array(waiting[$0..<min($0 + Self.rowsPerInsert, waiting.count)]) }) {
            let batchID = UUID()
            let rows = chunk.map { SyncRows.pictureRow($0, deviceID: device.deviceID, projectID: work.project.id, roomID: work.room.id, batchID: batchID) }
            guard try await insert(client, .pictures, rows) else { break }
            record.recordRows(forPaths: Set(chunk.map(\.labKeyPath)), at: Date())
        }
        let now = Date()
        let folder = SyncManifest.roomFolder(deviceID: device.deviceID, projectID: work.project.id, roomID: work.room.id)
        if let roomHash = work.manifest.first(where: { $0.relativePath == "room.json" })?.sha256, record.needsRows(of: .roomVersions, sourceHash: roomHash) {
            if try await insert(client, .roomVersions, [SyncRows.roomVersionRow(room: work.room, samplerCount: work.samplerCount, ventCount: work.ventCount, folder: folder, sentAt: now)]) {
                record.recordRows(of: .roomVersions, sourceHash: roomHash)
            }
        }
        if let annotationsHash = work.manifest.first(where: { $0.relativePath == "annotations.json" })?.sha256 {
            let annotations = try await store.loadAnnotations(projectID: work.project.id, roomID: work.room.id)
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
        // record's count says where to go on.
        if work.manifest.contains(where: { $0.kind == .sensor }) {
            let readings = try CO2ReadingsFile.load(from: work.directory)
            let unsent = record.unsentCO2Readings(of: readings)
            var appended = 0
            for chunk in stride(from: 0, to: unsent.count, by: Self.rowsPerInsert).map({ Array(unsent[$0..<min($0 + Self.rowsPerInsert, unsent.count)]) }) {
                guard try await insert(client, .co2Readings, SyncRows.co2ReadingRows(chunk, roomID: work.room.id, sentAt: now)) else { break }
                record.recordCO2Rows(sent: chunk.count)
                try? record.save(toDirectory: work.directory)
                appended += chunk.count
            }
            if appended > 0 { AppLog.record("sync", "CO2Readings rows appended room=\(work.room.id.uuidString) rows=\(appended)") }
        }
    }

    private func appendProjectRows(_ client: LabKeyClient, work: ProjectWork, record: inout SendRecord) async throws {
        guard let hash = work.manifest.first(where: { $0.relativePath == "project.json" })?.sha256, record.needsRows(of: .projectVersions, sourceHash: hash) else { return }
        guard try await insert(client, .projectVersions, [SyncRows.projectVersionRow(work.project, sentAt: Date())]) else { return }
        record.recordRows(of: .projectVersions, sourceHash: hash)
    }

    /// The Devices row, once per iPad: appended on the first run with a key. A duplicate is done.
    private func ensureDeviceRow(_ client: LabKeyClient) async throws {
        guard deviceRowSentAt == nil else { return }
        let row = SyncRows.deviceRow(deviceID: device.deviceID, name: device.name, model: device.model, appBuild: device.appBuild, enrolledOn: Date())
        guard try await insert(client, .devices, [row]) else { return }
        deviceRowSentAt = Date()
        persist()
        AppLog.record("sync", "device row appended")
    }

    /// Appends rows to one list. A refusal of the lab is written down (the list, the status, what the
    /// server said) and the run goes on: false, and the list is tried again with the policy's waits.
    /// A refused key or a lost link throws and stops the run.
    @discardableResult
    private func insert(_ client: LabKeyClient, _ list: SyncList, _ rows: [SyncRow]) async throws -> Bool {
        do {
            let answer = try await client.insertRows(into: list, rows: rows)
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
        return true
    }

    // MARK: The app's logs (task 87)

    /// Sends what the lab does not hold yet of the flight recorder files and the self-test logs, one
    /// AppLogs row per file sent. The live file goes when it has grown by 64 KB, or at the end of a
    /// session (`endOfSession`).
    private func sendLogs(_ client: LabKeyClient, endOfSession: Bool, force: Bool) async throws {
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
        let sends = SyncLogs.plan(files, record: record, deviceID: device.deviceID, endOfSession: endOfSession)
        for send in sends {
            if let hold = holdNow(force: force) {
                AppLog.record("sync", "logs held: \(hold.rawValue)")
                break
            }
            do {
                let answer = send.isWhole
                    ? try await client.putFile(at: send.file.url, to: send.labKeyPath)
                    : try await client.putBytes(try SyncLogs.bytes(of: send), to: send.labKeyPath)
                report.record(.log, .success(answer))
            } catch {
                report.record(.log, .failure(error))
                AppLog.record("sync", "log refused file=\(send.file.name): \(Self.describe(error))")
                if Self.stopsTheRun(error) { throw error }
                continue
            }
            record.recordSent(send)
            if let logRecordDirectory { try? record.save(toDirectory: logRecordDirectory) }
            let text = ((try? Data(contentsOf: send.file.url)) ?? Data()).prefix(Int(send.end))
            let row = SyncRows.appLogRow(
                deviceID: device.deviceID, file: send.file.name, filePath: send.labKeyPath, startedAt: send.file.startedAt, bytes: send.end,
                warnings: SyncLogs.warningCount(in: text), appBuild: SyncLogs.appBuild(in: text) ?? device.appBuild, sentAt: Date()
            )
            try await insert(client, .appLogs, [row])
        }
        if let logRecordDirectory { try? record.save(toDirectory: logRecordDirectory) }
        if !sends.isEmpty { AppLog.record("sync", "logs sent=\(sends.count)\(endOfSession ? " at the end of the session" : "")") }
    }

    /// The app went to the background: the rest of the live log goes now, with a little time asked
    /// of the system. The background session finishes the PUT if the app is suspended first.
    private func sessionEnded() {
        guard let client, !checkMode, !isRunning, !cameraRuns(), holdNow(force: false) == nil else { return }
        isRunning = true
        logTaskID = UIApplication.shared.beginBackgroundTask(withName: "sync logs") { [weak self] in
            MainActor.assumeIsolated { self?.endLogTask() }
        }
        Task {
            do {
                try await sendLogs(client, endOfSession: true, force: false)
            } catch {
                AppLog.record("sync", "logs stopped: \(Self.describe(error))")
            }
            isRunning = false
            endLogTask()
            if runAgain {
                runAgain = false
                run(reason: "changes during the run")
            }
        }
    }

    private func endLogTask() {
        guard logTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(logTaskID)
        logTaskID = .invalid
    }

    // MARK: The check against the lab (task 87, DEBUG)

    /// One sync of the demo project into the real lab, then a line per list and per kind of file on
    /// standard output and in the flight recorder. The controller reads LabKey afterwards.
    private func runCheck(_ client: LabKeyClient) async {
        #if DEBUG
        do {
            try await DemoSeeder.seed(into: store)
        } catch {
            Self.printCheck(["SYNC CHECK the demo project could not be made: \(error)"])
        }
        Self.printCheck(["SYNC CHECK start device=\(device.deviceID)"])
        isRunning = true
        await perform(client: client, reason: "the check against the lab", force: true)
        Self.printCheck(report.checkLines + ["SYNC CHECK finished outcome=\(report.anyRefused ? "refused" : failures > 0 ? "stopped" : "sent")"])
        #endif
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
        default: return String(describing: error)
        }
    }
}
