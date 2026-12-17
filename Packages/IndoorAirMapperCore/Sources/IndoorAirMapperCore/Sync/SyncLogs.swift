import Foundation

/// One log file of the app: a flight recorder file (Application Support/Diagnostics/flight-*.log)
/// or a self-test log (Documents/selftest/*.log).
public struct SyncLogFile: Equatable, Sendable {
    public var name: String
    public var url: URL
    public var bytes: Int64
    public var startedAt: Date
    /// The file the app still writes to (the flight recorder of this launch, a self test running now).
    public var isLive: Bool
    /// Task b85a: when the file was last written; nil when the iPad couldn't tell.
    public var modifiedAt: Date?

    public init(name: String, url: URL, bytes: Int64, startedAt: Date, isLive: Bool, modifiedAt: Date? = nil) {
        self.name = name
        self.url = url
        self.bytes = bytes
        self.startedAt = startedAt
        self.isLive = isLive
        self.modifiedAt = modifiedAt
    }
}

/// One PUT of a log: the bytes `start..<end` of the file to `labKeyPath`.
public struct SyncLogSend: Equatable, Sendable {
    public var file: SyncLogFile
    public var start: Int64
    public var end: Int64
    public var labKeyPath: String

    public init(file: SyncLogFile, start: Int64, end: Int64, labKeyPath: String) {
        self.file = file
        self.start = start
        self.end = end
        self.labKeyPath = labKeyPath
    }

    /// The whole file of a closed log, sent once.
    public var isWhole: Bool { !file.isLive && start == 0 && end == file.bytes }
}

/// Task 87: what the lab holds of each log, kept in `log-send-record.json` next to the sync settings.
public struct LogSendRecord: Codable, Equatable, Sendable {
    public static let fileName = "log-send-record.json"

    public struct Entry: Codable, Equatable, Sendable {
        /// How many bytes of the file the lab holds, in pieces or whole.
        public var sentBytes: Int64
        /// The closed file went whole: nothing more of it is sent.
        public var closedSent: Bool
        /// Task b85a: lines of this file were written while Send to the lab was off and were cut
        /// (`cutOff`): it never goes whole, only what was written after `sentBytes`.
        public var offCut: Bool?
    }

    /// Task 139 (store recheck, pass 02): the AppLogs row of a piece the lab holds, owed until the lab took it. A log
    /// was marked sent before its row went, so a row the lab refused, or a run that stopped right there, was never tried
    /// again. The row is kept with every value it had when its piece went, so it goes the same once the file is gone.
    public struct OwedRow: Codable, Equatable, Sendable {
        public var file: String
        public var filePath: String
        public var startedAt: Date
        public var bytes: Int64
        public var warnings: Int
        public var appBuild: String
        public var sentAt: Date
        /// How many runs the lab refused the row in, counting only refusals about the row (`countsAsRowRefusal`).
        public var refusals: Int
        /// Review 1 of task 139, I1: when the first counted refusal came, and the run of the last, so a row is let go
        /// only after refusals spread over `lettingGoAfter`, and a run counts once.
        public var firstRefusedAt: Date?
        public var lastRefusedRun: UUID?

        public init(file: String, filePath: String, startedAt: Date, bytes: Int64, warnings: Int, appBuild: String, sentAt: Date, refusals: Int = 0) {
            self.file = file
            self.filePath = filePath
            self.startedAt = startedAt
            self.bytes = bytes
            self.warnings = warnings
            self.appBuild = appBuild
            self.sentAt = sentAt
            self.refusals = refusals
        }

        public func row(deviceID: String) -> SyncRow {
            SyncRows.appLogRow(deviceID: deviceID, file: file, filePath: filePath, startedAt: startedAt, bytes: bytes, warnings: warnings,
                               appBuild: appBuild, sentAt: sentAt)
        }
    }

    /// A row the lab refused in this many runs, over at least `lettingGoAfter`, is let go, so one bad row never keeps
    /// every run refused. Review 1 of task 139, I1: an outage never counts (`countsAsRowRefusal`).
    public static let refusalsBeforeLettingGo = 5
    public static let lettingGoAfter: TimeInterval = 24 * 3600

    /// Review 1 of task 139, I1: only an answer that says something about the row counts toward letting it go: a 4xx
    /// other than 408 (timeout) and 429 (too many requests). A 5xx, a redirect, no answer or a key not accepted is the
    /// lab or the line, and the row waits for it.
    public static func countsAsRowRefusal(_ error: Error) -> Bool {
        guard case LabKeyError.refused(let status, _) = error else { return false }
        return (400..<500).contains(status) && status != 408 && status != 429
    }

    public var files: [String: Entry]
    /// Nil in a record written before task 139.
    private var owed: [OwedRow]?

    public init() {
        files = [:]
    }

    private enum CodingKeys: String, CodingKey { case files, owed }

    /// The rows owed, oldest piece first.
    public var rowsOwed: [OwedRow] { owed ?? [] }

    /// The piece went: its row is owed until `rowWent(forPath:)`. One row per piece.
    public mutating func owe(_ row: OwedRow) {
        var rows = rowsOwed
        guard !rows.contains(where: { $0.filePath == row.filePath }) else { return }
        rows.append(row)
        owed = rows
    }

    public mutating func rowWent(forPath path: String) {
        setOwed(rowsOwed.filter { $0.filePath != path })
    }

    /// The lab didn't take the row in the run `run`. It counts only when the answer was about the row and only once per
    /// run; the row is let go once `refusalsBeforeLettingGo` counted refusals span at least `lettingGoAfter`. True when
    /// it was let go.
    @discardableResult
    public mutating func rowRefused(forPath path: String, error: Error, at now: Date, run: UUID) -> Bool {
        guard Self.countsAsRowRefusal(error) else { return false }
        var letGo = false
        setOwed(rowsOwed.compactMap { row in
            guard row.filePath == path, row.lastRefusedRun != run else { return row }
            var refused = row
            refused.refusals += 1
            refused.lastRefusedRun = run
            let first = refused.firstRefusedAt ?? now
            refused.firstRefusedAt = first
            if refused.refusals >= Self.refusalsBeforeLettingGo, now.timeIntervalSince(first) >= Self.lettingGoAfter {
                letGo = true
                return nil
            }
            return refused
        })
        return letGo
    }

    /// None owed reads as a record without the list, as one written before task 139.
    private mutating func setOwed(_ rows: [OwedRow]) {
        owed = rows.isEmpty ? nil : rows
    }

    public static func load(fromDirectory directory: URL) -> LogSendRecord {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)),
              let record = try? JSONCoding.decoder().decode(LogSendRecord.self, from: data) else { return LogSendRecord() }
        return record
    }

    public func save(toDirectory directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONCoding.encoder().encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: [.atomic])
    }

    public mutating func recordSent(_ send: SyncLogSend) {
        var entry = files[send.file.name] ?? Entry(sentBytes: 0, closedSent: false)
        entry.sentBytes = max(entry.sentBytes, send.end)
        if send.isWhole { entry.closedSent = true }
        files[send.file.name] = entry
    }

    /// Task b85a: sending is on again after an off time that began at `since`. Every log written to
    /// since then counts as sent up to its present size, so the lines of the off time never go (nor
    /// any unsent lines before them in the same file, which only sends less). A file closed before
    /// the off time goes as before.
    /// A file whose date can't be read counts as written to.
    public mutating func cutOff(_ logs: [SyncLogFile], since: Date) {
        let start = since.addingTimeInterval(-SyncOffMarks.slackSeconds)
        for log in logs {
            guard (log.modifiedAt ?? .distantFuture) >= start else { continue }
            var entry = files[log.name] ?? Entry(sentBytes: 0, closedSent: false)
            entry.sentBytes = max(entry.sentBytes, log.bytes)
            entry.offCut = true
            files[log.name] = entry
        }
    }

    /// The flight recorder keeps 8 files: the record forgets the ones it removed. Rows owed stay: the lab holds their
    /// files.
    public mutating func keepOnly(names: Set<String>) {
        files = files.filter { names.contains($0.key) }
    }
}

/// Task 87: the app's logs go to the lab, kind `log`, to `devices/<deviceID>/logs/<file name>`.
/// A closed file goes once, whole. The live one goes in pieces, `<stem>.<start>-<end>.log`, when it
/// has grown by 64 KB since the last piece or when the session ends; the next launch sends it
/// whole once it is closed, so the lab ends up with every file whole under its own name.
public enum SyncLogs {
    public static let liveStepBytes: Int64 = 65_536

    public static func logsFolder(deviceID: String) -> String {
        "devices/\(deviceID)/logs"
    }

    /// The `.log` files of the flight recorder (`flight-` names) and of the self tests, by name.
    public static func files(flightDirectory: URL, selftestDirectory: URL, liveNames: Set<String>) -> [SyncLogFile] {
        logFiles(in: flightDirectory, liveNames: liveNames) { $0.hasPrefix("flight-") }
            + logFiles(in: selftestDirectory, liveNames: liveNames) { _ in true }
    }

    /// Task 90: which files a plan looks at. The closed ones go before the rooms, the live one last
    /// (`SyncRunOrder`).
    public enum Part: Sendable {
        case all, closed, live
    }

    ///
    /// Task b85a: `offWindows` are the off times already walked (`SyncOffState.logWindows`). A file
    /// written to in one of them whose record doesn't hold the cut (a record lost or unreadable) goes
    /// not at all, so the lines of the off time never go.
    public static func plan(_ files: [SyncLogFile], record: LogSendRecord, deviceID: String, endOfSession: Bool, part: Part = .all, offWindows: [DateInterval] = []) -> [SyncLogSend] {
        let folder = logsFolder(deviceID: deviceID)
        var sends: [SyncLogSend] = []
        for file in files where file.bytes > 0 {
            if part == .closed && file.isLive { continue }
            if part == .live && !file.isLive { continue }
            let entry = record.files[file.name]
            if entry?.offCut != true, offWindows.contains(where: { written(file, in: $0) }) { continue }
            // A damaged record can hold a count below zero: that means nothing sent yet.
            let sent = max(0, entry?.sentBytes ?? 0)
            if file.isLive {
                let grown = file.bytes - sent
                guard grown >= liveStepBytes || (endOfSession && grown > 0) else { continue }
                sends.append(SyncLogSend(file: file, start: sent, end: file.bytes, labKeyPath: folder + "/" + pieceName(of: file.name, start: sent, end: file.bytes)))
            } else if entry?.offCut == true {
                // Task b85a: never whole; only what came after the cut, once, as a piece.
                guard file.bytes > sent else { continue }
                sends.append(SyncLogSend(file: file, start: sent, end: file.bytes, labKeyPath: folder + "/" + pieceName(of: file.name, start: sent, end: file.bytes)))
            } else if entry?.closedSent != true {
                sends.append(SyncLogSend(file: file, start: 0, end: file.bytes, labKeyPath: folder + "/" + file.name))
            }
        }
        return sends
    }

    /// The file has lines of the off time `window`: begun before it ended, written to after it began.
    static func written(_ file: SyncLogFile, in window: DateInterval) -> Bool {
        file.startedAt <= window.end && (file.modifiedAt ?? .distantFuture) >= window.start.addingTimeInterval(-SyncOffMarks.slackSeconds)
    }

    /// Task b85a, fix round 1: what replaces the id of a room or project that stays on the iPad in a
    /// log line that goes to the lab.
    public static let heldIDText = "held"

    /// The bytes of a log with every id of `ids` (upper or lower case) replaced by `heldIDText`.
    public static func redact(_ data: Data, ids: Set<UUID>) -> Data {
        guard !ids.isEmpty else { return data }
        var text = String(decoding: data, as: UTF8.self)
        for id in ids {
            text = text.replacingOccurrences(of: id.uuidString, with: heldIDText, options: [.caseInsensitive])
        }
        return Data(text.utf8)
    }

    /// The text an AppLogs row counts its warnings in: up to the end of the send, or, for a file that
    /// was cut for an off time, only the piece that goes.
    public static func rowText(of send: SyncLogSend, fileData: Data, cut: Bool) -> Data {
        let end = min(Int(send.end), fileData.count)
        guard cut else { return fileData.prefix(end) }
        let start = min(max(0, Int(send.start)), end)
        return fileData.subdata(in: start..<end)
    }

    /// "flight-A.log", 0, 65536: "flight-A.0-65536.log".
    public static func pieceName(of name: String, start: Int64, end: Int64) -> String {
        let stem = name.hasSuffix(".log") ? String(name.dropLast(4)) : name
        return "\(stem).\(start)-\(end).log"
    }

    /// The bytes of a send, read from the file.
    public static func bytes(of send: SyncLogSend) throws -> Data {
        let handle = try FileHandle(forReadingFrom: send.file.url)
        defer { try? handle.close() }
        let start = max(0, send.start)
        try handle.seek(toOffset: UInt64(start))
        return try handle.read(upToCount: Int(max(0, send.end - start))) ?? Data()
    }

    /// The lines that say WARNING, error or failed, in any case.
    public static func warningCount(in data: Data) -> Int {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).filter { line in
            let lower = line.lowercased()
            return lower.contains("warning") || lower.contains("error") || lower.contains("failed")
        }.count
    }

    /// The build of the launch that wrote a flight recorder file (`launch version=... build=71`).
    public static func appBuild(in data: Data) -> String? {
        let text = String(decoding: data.prefix(16_384), as: UTF8.self)
        guard let line = text.split(whereSeparator: \.isNewline).first(where: { $0.contains("launch version=") }) else { return nil }
        guard let word = line.split(separator: " ").first(where: { $0.hasPrefix("build=") }) else { return nil }
        let build = String(word.dropFirst("build=".count))
        return build.isEmpty ? nil : build
    }

    private static func logFiles(in directory: URL, liveNames: Set<String>, accept: (String) -> Bool) -> [SyncLogFile] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { !$0.hasPrefix(".") && $0.hasSuffix(".log") && accept($0) }
            .sorted()
        return names.compactMap { name in
            let url = directory.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { return nil }
            let startedAt = values.creationDate ?? values.contentModificationDate ?? Date(timeIntervalSince1970: 0)
            return SyncLogFile(name: name, url: url, bytes: Int64(values.fileSize ?? 0), startedAt: startedAt, isLive: liveNames.contains(name), modifiedAt: values.contentModificationDate)
        }
    }
}

/// The outcome of one send, as a word for the check and the flight recorder.
public enum SyncOutcomeWord: String, Sendable, CaseIterable {
    case created, alreadyThere, refused, keyNotAccepted, noAnswer
}

/// Task 87: what a run did, per list and per kind of file. The engine keeps one per run; the status
/// line asks `anyRefused`, the check against the lab (`-syncTestAgainstLab`) prints `checkLines`.
public struct SyncRunReport: Sendable {
    private struct Key: Hashable, Sendable {
        let word: SyncOutcomeWord
        let code: Int?
        let message: String?
    }

    private var lists: [SyncList: [Key: Int]] = [:]
    private var kinds: [SyncFileKind: [Key: Int]] = [:]
    private var listOrder: [SyncList: [Key]] = [:]
    private var kindOrder: [SyncFileKind: [Key]] = [:]
    public private(set) var refusedLists: [SyncList] = []
    public private(set) var anyRefused = false
    /// Task 150: the lab answered 401 in this run: the key itself was refused, whatever went before it (a key revoked
    /// mid-run).
    public private(set) var anyKeyRefused401 = false
    /// Task 150: the lab answered a 403 the client gives to the key in this run. A 403 can be the key's role, not the
    /// key, so alone it counts only when nothing was taken.
    public private(set) var anyKeyNotAccepted403 = false
    /// Task 150: the lab took something in this run (created, or a duplicate it already holds), so it took the key.
    public private(set) var anyTaken = false
    /// The 403s given to the key, by what was refused: rows (a list) or files (a room's, the project's, the record of
    /// the yes, the term map, logs; the end of a run records every waiting file this way before it stops).
    public private(set) var anyRowKeyNotAccepted403 = false
    public private(set) var anyFileKeyNotAccepted403 = false

    /// Task 150: LabKey refused the key itself: any 401, or a 403 given to the key with nothing taken in the run.
    public var keyRefused: Bool { anyKeyRefused401 || (anyKeyNotAccepted403 && !anyTaken) }

    /// Task 150: the same rule for an error that stopped the run without being written down.
    public func keyRefused(stoppedBy error: Error?) -> Bool {
        guard case LabKeyError.keyNotAccepted(let status)? = error else { return keyRefused }
        return keyRefused || status == 401 || !anyTaken
    }

    /// The rule across runs, for the status line. `labTookBefore`: the lab has taken a file from this iPad in an earlier
    /// run. Then a 403 on files alone is the key's role, not the key, even in a retry where nothing else was left to take:
    /// a key that may add but not replace, whose project file the lab already holds, gets a 403 for that file on every
    /// retry. A 403 on rows, or one that stopped the run before any file was refused (the token), is still the key, and
    /// a 401 is the key whatever went before. What is marked sent never depends on this.
    public func keyRefused(stoppedBy error: Error?, labTookBefore: Bool) -> Bool {
        if anyKeyRefused401 { return true }
        let stopped403: Bool
        switch error {
        case LabKeyError.keyNotAccepted(let status)?:
            if status == 401 { return true }
            stopped403 = true
        default:
            stopped403 = false
        }
        guard labTookBefore else { return keyRefused(stoppedBy: error) }
        if anyTaken { return false }
        if anyRowKeyNotAccepted403 { return true }
        return stopped403 && !anyFileKeyNotAccepted403
    }

    public init() {}

    public mutating func record(_ list: SyncList, _ result: Result<LabKeyAnswer, Error>) {
        let key = Self.key(result)
        if lists[list]?[key] == nil { listOrder[list, default: []].append(key) }
        lists[list, default: [:]][key, default: 0] += 1
        note(key)
        if key.word == .keyNotAccepted, key.code != 401 { anyRowKeyNotAccepted403 = true }
        if Self.isRefusal(key.word) {
            anyRefused = true
            if !refusedLists.contains(list) { refusedLists.append(list) }
        }
    }

    public mutating func record(_ kind: SyncFileKind, _ result: Result<LabKeyAnswer, Error>) {
        let key = Self.key(result)
        if kinds[kind]?[key] == nil { kindOrder[kind, default: []].append(key) }
        kinds[kind, default: [:]][key, default: 0] += 1
        note(key)
        if key.word == .keyNotAccepted, key.code != 401 { anyFileKeyNotAccepted403 = true }
        if Self.isRefusal(key.word) { anyRefused = true }
    }

    private mutating func note(_ key: Key) {
        switch key.word {
        case .created, .alreadyThere: anyTaken = true
        case .keyNotAccepted: if key.code == 401 { anyKeyRefused401 = true } else { anyKeyNotAccepted403 = true }
        case .refused, .noAnswer: break
        }
    }

    /// `SYNC CHECK list=Devices status=created count=1`, one line per list and outcome, then per kind
    /// of file (by its folder name). A list or kind nothing went to says `status=none`.
    public var checkLines: [String] {
        var lines: [String] = []
        for list in SyncList.allCases {
            lines += Self.lines(label: "list=" + list.rawValue, order: listOrder[list] ?? [], counts: lists[list] ?? [:])
        }
        for kind in SyncFileKind.allCases {
            lines += Self.lines(label: "kind=" + kind.folder, order: kindOrder[kind] ?? [], counts: kinds[kind] ?? [:])
        }
        return lines
    }

    /// For the flight recorder: the list, the status and what the server said. Never the key (the
    /// client cuts it out of what the server said).
    public static func refusalLine(list: SyncList, error: Error) -> String {
        switch error {
        case LabKeyError.refused(let status, let message): return "list refused list=\(list.rawValue) status=\(status) message=\(message)"
        case LabKeyError.keyNotAccepted(let status): return "list refused list=\(list.rawValue) status=\(status) message=the key was not accepted"
        case LabKeyError.noAnswer(let reason): return "list not answered list=\(list.rawValue) reason=\(reason)"
        default: return "list refused list=\(list.rawValue) message=\(String(describing: error))"
        }
    }

    private static func lines(label: String, order: [Key], counts: [Key: Int]) -> [String] {
        guard !order.isEmpty else { return ["SYNC CHECK \(label) status=none"] }
        return order.map { key in
            var line = "SYNC CHECK \(label) status=\(key.word.rawValue) count=\(counts[key] ?? 0)"
            if let code = key.code { line += " code=\(code)" }
            if let message = key.message { line += " message=\(message)" }
            return line
        }
    }

    private static func isRefusal(_ word: SyncOutcomeWord) -> Bool {
        word == .refused || word == .keyNotAccepted
    }

    private static func key(_ result: Result<LabKeyAnswer, Error>) -> Key {
        switch result {
        case .success(.created): return Key(word: .created, code: nil, message: nil)
        case .success(.alreadyThere): return Key(word: .alreadyThere, code: nil, message: nil)
        case .failure(LabKeyError.refused(let status, let message)): return Key(word: .refused, code: status, message: message)
        case .failure(LabKeyError.keyNotAccepted(let status)): return Key(word: .keyNotAccepted, code: status, message: nil)
        case .failure: return Key(word: .noAnswer, code: nil, message: nil)
        }
    }
}
