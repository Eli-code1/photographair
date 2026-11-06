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

    public init(name: String, url: URL, bytes: Int64, startedAt: Date, isLive: Bool) {
        self.name = name
        self.url = url
        self.bytes = bytes
        self.startedAt = startedAt
        self.isLive = isLive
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

    public var files: [String: Entry]

    public init() {
        files = [:]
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
    public mutating func cutOff(_ logs: [SyncLogFile], modifiedAt: [String: Date], since: Date) {
        let start = since.addingTimeInterval(-SyncOffMarks.slackSeconds)
        for log in logs {
            guard let modified = modifiedAt[log.name], modified >= start else { continue }
            var entry = files[log.name] ?? Entry(sentBytes: 0, closedSent: false)
            entry.sentBytes = max(entry.sentBytes, log.bytes)
            entry.offCut = true
            files[log.name] = entry
        }
    }

    /// The flight recorder keeps 8 files: the record forgets the ones it removed.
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

    public static func plan(_ files: [SyncLogFile], record: LogSendRecord, deviceID: String, endOfSession: Bool, part: Part = .all) -> [SyncLogSend] {
        let folder = logsFolder(deviceID: deviceID)
        var sends: [SyncLogSend] = []
        for file in files where file.bytes > 0 {
            if part == .closed && file.isLive { continue }
            if part == .live && !file.isLive { continue }
            let entry = record.files[file.name]
            if file.isLive {
                let sent = entry?.sentBytes ?? 0
                let grown = file.bytes - sent
                guard grown >= liveStepBytes || (endOfSession && grown > 0) else { continue }
                sends.append(SyncLogSend(file: file, start: sent, end: file.bytes, labKeyPath: folder + "/" + pieceName(of: file.name, start: sent, end: file.bytes)))
            } else if entry?.offCut == true {
                // Task b85a: never whole; only what came after the cut, once, as a piece.
                let sent = entry?.sentBytes ?? 0
                guard file.bytes > sent else { continue }
                sends.append(SyncLogSend(file: file, start: sent, end: file.bytes, labKeyPath: folder + "/" + pieceName(of: file.name, start: sent, end: file.bytes)))
            } else if entry?.closedSent != true {
                sends.append(SyncLogSend(file: file, start: 0, end: file.bytes, labKeyPath: folder + "/" + file.name))
            }
        }
        return sends
    }

    /// Task b85a: when each file was last written, for `LogSendRecord.cutOff`.
    public static func modificationDates(of files: [SyncLogFile]) -> [String: Date] {
        var dates: [String: Date] = [:]
        for file in files { dates[file.name] = SyncOffMarks.modified(file.url) }
        return dates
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
        try handle.seek(toOffset: UInt64(send.start))
        return try handle.read(upToCount: Int(send.end - send.start)) ?? Data()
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
            return SyncLogFile(name: name, url: url, bytes: Int64(values.fileSize ?? 0), startedAt: startedAt, isLive: liveNames.contains(name))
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

    public init() {}

    public mutating func record(_ list: SyncList, _ result: Result<LabKeyAnswer, Error>) {
        let key = Self.key(result)
        if lists[list]?[key] == nil { listOrder[list, default: []].append(key) }
        lists[list, default: [:]][key, default: 0] += 1
        if Self.isRefusal(key.word) {
            anyRefused = true
            if !refusedLists.contains(list) { refusedLists.append(list) }
        }
    }

    public mutating func record(_ kind: SyncFileKind, _ result: Result<LabKeyAnswer, Error>) {
        let key = Self.key(result)
        if kinds[kind]?[key] == nil { kindOrder[kind, default: []].append(key) }
        kinds[kind, default: [:]][key, default: 0] += 1
        if Self.isRefusal(key.word) { anyRefused = true }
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
