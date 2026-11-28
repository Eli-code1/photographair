import Foundation

/// Task 90: what a run left for later. Kept by the app between launches, so a launch by iOS in the
/// background (the refresh task) knows whether to ask for the processing task without walking the rooms.
public struct SyncWorkLeft: Codable, Equatable, Sendable {
    public var files: Int
    /// Rows a list refused, or a run that stopped before its rows.
    public var rowsWaiting: Bool
    /// The run was held or stopped before the logs went.
    public var logsWaiting: Bool

    public static let nothing = SyncWorkLeft(files: 0, rowsWaiting: false, logsWaiting: false)

    public init(files: Int, rowsWaiting: Bool, logsWaiting: Bool) {
        self.files = files
        self.rowsWaiting = rowsWaiting
        self.logsWaiting = logsWaiting
    }

    public var isEmpty: Bool { files == 0 && !rowsWaiting && !logsWaiting }
}

/// The two tasks iOS may launch the app for.
public enum SyncBackgroundTaskKind: String, Sendable {
    /// The processing task: the same plan as a run in front, on the same ordinary session.
    case catchUp = "catchup"
    /// The refresh task: only asks for the processing task when work is waiting.
    case refresh
}

/// Task 90: the iPad also sends while it charges on Wi-Fi with the app closed. iOS runs a processing
/// task (`BGProcessingTask`, network and power) when it likes; the app asks for one whenever a run
/// ends with work left and when it goes to the background, and a refresh task (`BGAppRefreshTask`)
/// asks again when work is waiting. Info.plist lists both names (`BGTaskSchedulerPermittedIdentifiers`).
public enum SyncBackgroundSchedule {
    public static let catchUpIdentifier = "edu.wisc.pathology.photographair.sync.catchup"
    public static let refreshIdentifier = "edu.wisc.pathology.photographair.sync.refresh"
    public static let permittedIdentifiers = [catchUpIdentifier, refreshIdentifier]
    public static let catchUpNeedsNetwork = true
    public static let catchUpNeedsPower = true
    /// The earliest the processing task may start after it is asked for. iOS picks the real time.
    public static let catchUpEarliestDelay: TimeInterval = 60
    /// The earliest the next refresh task may start.
    public static let refreshEarliestDelay: TimeInterval = 4 * 3600

    public enum Decision: Equatable, Sendable {
        case schedule, cancel
    }

    /// Ask for the processing task when work is left, a key is in the build, the person agreed and
    /// sync is not paused; else take back any request.
    public static func catchUp(_ work: SyncWorkLeft, hasKey: Bool, consented: Bool, paused: Bool) -> Decision {
        guard hasKey, consented, !paused, !work.isEmpty else { return .cancel }
        return .schedule
    }

    /// What a run leaves: its files left, rows when a list refused or the run stopped, the logs when
    /// it ended before them.
    public static func workLeft(filesLeft: Int, failed: Bool, rowsRefused: Bool, logsDone: Bool) -> SyncWorkLeft {
        SyncWorkLeft(files: max(0, filesLeft), rowsWaiting: rowsRefused || failed, logsWaiting: !logsDone)
    }

    /// The flight recorder's line for one background launch: which task, when, how long, how far.
    /// "background launch task=catchup started=2026-10-14T00:00:00Z seconds=42 files sent=6 left=4 outcome=done"
    public static func launchLine(task: SyncBackgroundTaskKind, startedAt: Date, seconds: TimeInterval, filesBefore: Int, filesLeft: Int, outcome: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        let sent = max(0, filesBefore - filesLeft)
        return "background launch task=\(task.rawValue) started=\(formatter.string(from: startedAt)) seconds=\(Int(seconds.rounded())) files sent=\(sent) left=\(filesLeft) outcome=\(outcome)"
    }
}

/// Task 90: the steps of one run, in order. The closed log files go right after the Devices row,
/// before every room: they are small, so a short run (a processing task iOS stops early, the little
/// time after the app leaves the front) still delivers them. The piece of the live log goes last.
/// Task b99: the record of the person's yes (`ConsentLabRecord`) goes right after the Devices row.
/// Task b102: the lab's term map (`OntologyLabRecord`) right after it.
public enum SyncRunStep: String, CaseIterable, Sendable {
    case deviceRow, consentRecord, ontologyTerms, closedLogs, projectsAndRooms, liveLog
}

public enum SyncRunOrder {
    public static let steps: [SyncRunStep] = [.deviceRow, .consentRecord, .ontologyTerms, .closedLogs, .projectsAndRooms, .liveLog]
}

/// Task 90: big files may go on a background upload session (`URLSessionConfiguration.background`)
/// when the app leaves the front with them queued. A WebDAV PUT needs no token, so the handoff is
/// the plain PUT (`LabKeyClient.putRequest`). Rows always go on the ordinary path.
public enum SyncHandoff {
    public static let sessionIdentifier = "edu.wisc.pathology.photographair.sync.bigfiles"
    /// Over 4 MB: world maps, models, long logs.
    public static let minimumBytes: Int64 = 4 * 1024 * 1024

    /// The files over 4 MB, not handed off already, not the one the ordinary path is sending now.
    /// Paused or no key hands off nothing; any other hold still does (the system waits for the link).
    public static func files(toHandOff files: [SyncFile], book: SyncHandoffBook, inFlight: String?, hold: SyncHold?) -> [SyncFile] {
        if hold == .paused || hold == .notSetUp || hold == .noConsent { return [] }
        return files.filter {
            $0.allowsBackgroundHandoff && $0.bytes > minimumBytes &&
                book.pending[$0.labKeyPath] == nil && $0.labKeyPath != inFlight
        }
    }

    /// Task 138 (store audit, lab upload and pass 18): whether a background upload (its task description is the file's
    /// path at the lab) is a file of this project (`SyncManifest.projectFolder`), so deleting the project on the iPad
    /// cancels it. A file already at the lab stays there; the policy's deletion request covers that.
    public static func belongs(_ labKeyPath: String?, toProject projectID: UUID) -> Bool {
        guard let labKeyPath else { return false }
        let parts = labKeyPath.split(separator: "/", omittingEmptySubsequences: true)
        let id = projectID.uuidString.lowercased()
        return zip(parts, parts.dropFirst()).contains { $0 == "projects" && $1.lowercased() == id }
    }
}

/// Task 90: what was handed to the background upload session and what it answered, kept in
/// `sync-handoff.json`. A finished upload goes into the room's send record on the next plan
/// (`SyncPlan.make(handoff:)`); a failed one, or one the system no longer holds, simply goes again
/// on the ordinary path. A file still uploading is left out of the ordinary path's runs.
public struct SyncHandoffBook: Codable, Equatable, Sendable {
    public static let fileName = "sync-handoff.json"

    public struct Pending: Codable, Equatable, Sendable {
        public var sha256: String
        public var bytes: Int64
        public var handedAt: Date
    }

    public struct Finished: Codable, Equatable, Sendable {
        public var answer: LabKeyAnswer
        public var at: Date
    }

    /// By the file's path in the lab.
    public var pending: [String: Pending]
    public var finished: [String: Finished]

    public init() {
        pending = [:]
        finished = [:]
    }

    public static func load(fromDirectory directory: URL) -> SyncHandoffBook {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)),
              let book = try? JSONCoding.decoder().decode(SyncHandoffBook.self, from: data) else { return SyncHandoffBook() }
        return book
    }

    public func save(toDirectory directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONCoding.encoder().encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: [.atomic])
    }

    public mutating func handedOff(_ file: SyncFile, at date: Date) {
        pending[file.labKeyPath] = Pending(sha256: file.sha256, bytes: file.bytes, handedAt: date)
    }

    /// The upload ended: `status` is the server's, nil when there was no answer. The PUT rules
    /// (`LabKeyClient.putAnswer`) say done; anything else forgets the upload, so the file goes again
    /// on the ordinary path (a 403 there is checked against what the lab holds).
    @discardableResult
    public mutating func finish(labKeyPath: String, status: Int?, at date: Date) -> LabKeyAnswer? {
        pending[labKeyPath] = nil
        guard let status, let answer = try? LabKeyClient.putAnswer(status: status, body: Data()) else { return nil }
        finished[labKeyPath] = Finished(answer: answer, at: date)
        return answer
    }

    /// Fix round 1 of task 138 (review M1): how a background upload ended. An upload with no answer goes again on the
    /// ordinary path, except one cancelled because its project was deleted on the iPad (`cancelledProjects`): the plan
    /// no longer has that file, so it is neither a failure nor a reason to wake the iPad.
    public enum End: Equatable, Sendable {
        case answered(LabKeyAnswer)
        case goesAgain
        case cancelledWithItsProject
    }

    /// `finish`, and what that end means.
    public mutating func end(labKeyPath: String, status: Int?, at date: Date, cancelledProjects: Set<UUID>) -> End {
        if let answer = finish(labKeyPath: labKeyPath, status: status, at: date) { return .answered(answer) }
        return cancelledProjects.contains { SyncHandoff.belongs(labKeyPath, toProject: $0) } ? .cancelledWithItsProject : .goesAgain
    }

    /// At launch: an upload the system no longer holds (the app was closed from the switcher, the
    /// iPad restarted) is forgotten, so the file goes again. Returns the forgotten paths.
    public mutating func reconcile(running: Set<String>) -> [String] {
        let dropped = pending.keys.filter { !running.contains($0) }.sorted()
        for path in dropped { pending[path] = nil }
        return dropped
    }

    /// Writes the finished uploads of these files into the record. Returns their paths, for
    /// `forgetFinished` once the record is saved.
    public func apply(to record: inout SendRecord, manifest: [SyncFile]) -> [String] {
        var applied: [String] = []
        for file in manifest {
            guard let done = finished[file.labKeyPath] else { continue }
            if !record.isSent(file) { record.record(file, answer: done.answer, at: done.at) }
            applied.append(file.labKeyPath)
        }
        return applied
    }

    public mutating func forgetFinished<S: Sequence>(_ paths: S) where S.Element == String {
        for path in paths { finished[path] = nil }
    }

    /// The files not uploading in the background now.
    public func withoutPending(_ files: [SyncFile]) -> [SyncFile] {
        files.filter { pending[$0.labKeyPath] == nil }
    }
}
