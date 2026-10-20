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

    @MainActor static func current() -> SyncDeviceFacts {
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return SyncDeviceFacts(
            deviceID: UIDevice.current.identifierForVendor?.uuidString ?? "unknown-device",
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
@MainActor @Observable final class SyncEngine {
    static let changeQuietSeconds: Double = 5
    static let cameraRecheckSeconds: Double = 30
    static let rowsPerInsert = 200
    static let uiTestingKeyArgument = "-uiTestingLabKeyKey"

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

    init(client: LabKeyClient?, store: any ProjectStoring, settings: SyncSettings, device: SyncDeviceFacts, conditions: SyncConditionsSource) {
        self.client = client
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
        var client: LabKeyClient?
        if !key.isEmpty {
            let background = configuration ?? {
                let background = URLSessionConfiguration.background(withIdentifier: LabKeyClient.backgroundSessionIdentifier)
                background.sessionSendsLaunchEvents = true
                return background
            }()
            client = LabKeyClient(apiKey: key, configuration: background)
        }
        return SyncEngine(client: client, store: store, settings: SyncSettings(defaults: keepsSettings ? .standard : nil), device: .current(), conditions: SyncConditionsSource())
    }

    // MARK: When it runs

    /// Once, at launch.
    func start() {
        guard !started else { return }
        started = true
        refreshStatus()
        guard let client else { return }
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
        run(reason: "launch")
    }

    func appBecameActive() {
        guard started else { return }
        refreshStatus()
        kick(reason: "the app came to the front")
    }

    /// A save of a room: run a few seconds after the last one.
    func roomChanged() {
        guard isSetUp else { return }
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
        guard currentHold() == nil else { return }
        run(reason: reason)
    }

    private static func syncNowIgnores(_ hold: SyncHold) -> Bool {
        switch hold {
        case .wiFiOnly, .lowBattery, .lowDataMode: return true
        case .notSetUp, .paused, .noConnection: return false
        }
    }

    private func currentHold() -> SyncHold? {
        SyncPolicy.hold(conditions.current(hasKey: client != nil, paused: paused, cellularAllowed: useCellular))
    }

    private func refreshStatus() {
        status = SyncStatus(hold: currentHold(), filesLeft: filesLeft, isSending: isRunning, failedBefore: failures > 0)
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
                if let projectOutcome, projectOutcome != .sent {
                    failed = true
                    break walk
                }
                for room in rooms where room.project.id == projectID {
                    var roomRecord = room.record
                    let outcome = try await send(roomRecord.unsent(from: room.manifest), client: client, force: force, record: &roomRecord, directory: room.directory, sentSomething: &sentSomething, heldUp: &heldUp) { client, record in
                        try await self.appendRoomRows(client, work: room, record: &record)
                    }
                    if heldUp { break walk }
                    if let outcome, outcome != .sent {
                        failed = true
                        break walk
                    }
                }
            }
        } catch {
            failed = true
            AppLog.record("sync", "run stopped: \(Self.describe(error))")
        }
        isRunning = false
        if sentSomething {
            lastSentAt = Date()
            persist()
        }
        if failed {
            failures += 1
            scheduleRetry()
        } else if !heldUp {
            failures = 0
        }
        refreshStatus()
        AppLog.record("sync", "run ends: \(failed ? "stopped" : heldUp ? "held" : "done"), \(filesLeft) files left")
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
        if batches.isEmpty {
            // Rows left over from a run that stopped between the files and the rows.
            do {
                try await rows(client, &record)
                try? record.save(toDirectory: directory)
            } catch {
                AppLog.record("sync", "refused rows: \(Self.describe(error))")
                return .rowsNotAppended
            }
            return nil
        }
        for batch in batches {
            if let hold = currentHold(), !(force && Self.syncNowIgnores(hold)) {
                heldUp = true
                AppLog.record("sync", "held: \(hold.rawValue)")
                return .stopped
            }
            let batchID = UUID()
            let startedAt = Date()
            var bytes: Int64 = 0
            var count = 0
            var outcome = Outcome.sent
            do {
                for file in batch {
                    let answer = try await client.putFile(at: file.localURL, to: file.labKeyPath)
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
            } catch {
                outcome = count == batch.count ? .rowsNotAppended : .stopped
                AppLog.record("sync", "refused \(outcome == .stopped ? "file \(count + 1) of the batch" : "rows"): \(Self.describe(error))")
            }
            if count > 0 {
                let row = SyncRows.uploadRow(batchID: batchID, deviceID: device.deviceID, startedAt: startedAt, finishedAt: Date(), files: count, bytes: bytes, outcome: outcome.rawValue)
                _ = try? await client.insertRows(into: .uploads, rows: [row])
            }
            AppLog.record("sync", "batch \(batchID.uuidString) files=\(count) bytes=\(bytes) outcome=\(outcome.rawValue)")
            if outcome != .sent { return outcome }
        }
        return .sent
    }

    private func appendRoomRows(_ client: LabKeyClient, work: RoomWork, record: inout SendRecord) async throws {
        let waiting = record.picturesWithoutRows
        for chunk in stride(from: 0, to: waiting.count, by: Self.rowsPerInsert).map({ Array(waiting[$0..<min($0 + Self.rowsPerInsert, waiting.count)]) }) {
            let batchID = UUID()
            let rows = chunk.map { SyncRows.pictureRow($0, deviceID: device.deviceID, projectID: work.project.id, roomID: work.room.id, batchID: batchID) }
            _ = try await client.insertRows(into: .pictures, rows: rows)
            record.recordRows(forPaths: Set(chunk.map(\.labKeyPath)), at: Date())
        }
        let now = Date()
        let folder = SyncManifest.roomFolder(deviceID: device.deviceID, projectID: work.project.id, roomID: work.room.id)
        if let roomHash = work.manifest.first(where: { $0.relativePath == "room.json" })?.sha256, record.needsRows(of: .roomVersions, sourceHash: roomHash) {
            _ = try await client.insertRows(into: .roomVersions, rows: [SyncRows.roomVersionRow(room: work.room, samplerCount: work.samplerCount, ventCount: work.ventCount, folder: folder, sentAt: now)])
            record.recordRows(of: .roomVersions, sourceHash: roomHash)
        }
        if let annotationsHash = work.manifest.first(where: { $0.relativePath == "annotations.json" })?.sha256 {
            let annotations = try await store.loadAnnotations(projectID: work.project.id, roomID: work.room.id)
            if record.needsRows(of: .ventVersions, sourceHash: annotationsHash) {
                let rows = SyncRows.ventRows(annotations, sentAt: now)
                if !rows.isEmpty { _ = try await client.insertRows(into: .ventVersions, rows: rows) }
                record.recordRows(of: .ventVersions, sourceHash: annotationsHash)
            }
            if record.needsRows(of: .samplerVersions, sourceHash: annotationsHash) {
                let rows = SyncRows.samplerRows(annotations, sentAt: now)
                if !rows.isEmpty { _ = try await client.insertRows(into: .samplerVersions, rows: rows) }
                record.recordRows(of: .samplerVersions, sourceHash: annotationsHash)
            }
        }
        // Task 82: one CO2Readings row per reading not sent yet. The file is append only, so the
        // record's count says where to go on.
        if work.manifest.contains(where: { $0.kind == .sensor }) {
            let readings = try CO2ReadingsFile.load(from: work.directory)
            let unsent = record.unsentCO2Readings(of: readings)
            for chunk in stride(from: 0, to: unsent.count, by: Self.rowsPerInsert).map({ Array(unsent[$0..<min($0 + Self.rowsPerInsert, unsent.count)]) }) {
                _ = try await client.insertRows(into: .co2Readings, rows: SyncRows.co2ReadingRows(chunk, roomID: work.room.id, sentAt: now))
                record.recordCO2Rows(sent: chunk.count)
                try? record.save(toDirectory: work.directory)
            }
            if !unsent.isEmpty { AppLog.record("sync", "CO2Readings rows appended room=\(work.room.id.uuidString) rows=\(unsent.count)") }
        }
    }

    private func appendProjectRows(_ client: LabKeyClient, work: ProjectWork, record: inout SendRecord) async throws {
        guard let hash = work.manifest.first(where: { $0.relativePath == "project.json" })?.sha256, record.needsRows(of: .projectVersions, sourceHash: hash) else { return }
        _ = try await client.insertRows(into: .projectVersions, rows: [SyncRows.projectVersionRow(work.project, sentAt: Date())])
        record.recordRows(of: .projectVersions, sourceHash: hash)
    }

    /// The Devices row, once per iPad: appended on the first run with a key. A duplicate is done.
    private func ensureDeviceRow(_ client: LabKeyClient) async throws {
        guard deviceRowSentAt == nil else { return }
        let row = SyncRows.deviceRow(deviceID: device.deviceID, name: device.name, model: device.model, appBuild: device.appBuild, enrolledOn: Date())
        _ = try await client.insertRows(into: .devices, rows: [row])
        deviceRowSentAt = Date()
        persist()
        AppLog.record("sync", "device row appended")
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
