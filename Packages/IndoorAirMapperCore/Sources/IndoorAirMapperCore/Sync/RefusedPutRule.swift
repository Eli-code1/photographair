import Foundation

/// Task b101: what the look (`PROPFIND`, depth 0) said about a file after its PUT was refused.
public enum PropfindAnswer: Equatable, Sendable {
    /// 207 or 200: the lab holds the file.
    case there
    /// 404: the lab doesn't hold it.
    case notThere
    /// 401, 403 or anything else: the key may not look (the add-only Submitter role can't list files).
    case notAnswered(status: Int)

    public init(status: Int) {
        switch status {
        case 200, 207: self = .there
        case 404: self = .notThere
        default: self = .notAnswered(status: status)
        }
    }
}

/// Task b101: what one run of the client's PUTs has shown, and the rule for a PUT the lab refused.
/// The owner moves the app's account to the add-only Submitter role: it may add, but not read, change
/// or delete. Such a key gets 403 for a PUT of a name the lab holds (it can't replace) and 403 again
/// for the look, so the look can't tell "already there" from "refused". The run decides instead:
///
/// | PUT | The look | Taken in this run | Outcome |
/// |---|---|---|---|
/// | 401 | not asked | any | the key was not accepted |
/// | 403 | there (207, 200) | any | already there (today's key) |
/// | 403 | not there (404) | any | the key was not accepted (today's key) |
/// | 403 without `If-None-Match: *` | refused | any | the key was not accepted |
/// | 403 with `If-None-Match: *` | refused (401, 403, other) | at least one | counted as there |
/// | 403 with `If-None-Match: *` | refused (401, 403, other) | none yet | set aside for this run |
///
/// "Taken" is a PUT the lab answered as done (201, 200, 204, 412, 409, 405): this key got past the
/// lab's door in this run. A run that ends with nothing taken and something set aside ends as "the key
/// was not accepted" (`keyNotAccepted`), as before. Only this run counts, never an earlier one: the
/// role can change between runs with the same key and the same build, and a key that lost its right to
/// add must never mark a file done.
public struct PutRun: Equatable, Sendable {
    public enum Refusal: Equatable, Sendable {
        /// The look found the file.
        case alreadyThere
        /// The look was refused, and a PUT of this run went: the lab most likely holds the file.
        case countedAsThere
        /// The look was refused, and no PUT of this run went yet: the file waits.
        case setAside
        case keyNotAccepted(status: Int)
    }

    /// PUTs the lab answered as done in this run.
    public private(set) var taken = 0
    /// PUTs refused and set aside in this run.
    public private(set) var setAside = 0
    /// PUTs refused and counted as there by the run.
    public private(set) var countedAsThere = 0

    public init() {}

    /// A PUT the lab answered as done.
    public mutating func took() {
        taken += 1
    }

    /// A PUT answered 401 or 403. `conditional`: the PUT carried `If-None-Match: *`. `look`: what the
    /// look said, nil when none was made.
    public mutating func refused(status: Int, conditional: Bool, look: PropfindAnswer?) -> Refusal {
        guard status == 403 else { return .keyNotAccepted(status: status) }
        switch look {
        case .there:
            return .alreadyThere
        case .notThere:
            return .keyNotAccepted(status: status)
        case .notAnswered, nil:
            guard conditional else { return .keyNotAccepted(status: status) }
            if taken > 0 {
                countedAsThere += 1
                return .countedAsThere
            }
            setAside += 1
            return .setAside
        }
    }

    /// The end of the run: nothing went and something was refused, so the key was not accepted.
    public var keyNotAccepted: Bool {
        taken == 0 && setAside > 0
    }

    /// For the flight recorder: fixed words and the kind of file, never its path.
    public static func countedLine(kind: SyncFileKind) -> String {
        "a refused file counted as sent: other files of this run went, so the lab most likely holds it already kind=\(kind.rawValue)"
    }

    public static func setAsideLine(kind: SyncFileKind) -> String {
        "a refused file waits: no file of this run went yet kind=\(kind.rawValue)"
    }

    public static let keyNotAcceptedLine = "every file of this run was refused and none went, so the key was not accepted"
}

/// Task b101: the files of one run set aside by `PutRun` (a 403 before any PUT went). Once a PUT of
/// the run went, the engine puts them again at the end of the run, and a 403 then counts as there.
public struct SyncSetAside: Sendable {
    public struct File: Sendable, Equatable {
        public let file: SyncFile
        /// The room or project folder that keeps the file's `sync-record.json`.
        public let directory: URL

        public init(file: SyncFile, directory: URL) {
            self.file = file
            self.directory = directory
        }
    }

    /// The lab's record of the person's yes.
    public private(set) var consent = false
    /// A piece of the app's logs.
    public private(set) var logs = false
    public private(set) var files: [File] = []

    public init() {}

    public var isEmpty: Bool {
        !consent && !logs && files.isEmpty
    }

    public mutating func addConsent() {
        consent = true
    }

    public mutating func addLogs() {
        logs = true
    }

    public mutating func add(_ file: SyncFile, directory: URL) {
        guard !files.contains(where: { $0.file.labKeyPath == file.labKeyPath }) else { return }
        files.append(File(file: file, directory: directory))
    }

    /// Puts one file again and, when the lab answers done, writes it into the record of its folder.
    /// A refusal throws and marks nothing.
    public static func sendAgain(_ item: File, client: LabKeyClient, now: Date = Date()) async throws -> LabKeyAnswer {
        let answer = try await client.putFile(at: item.file.localURL, to: item.file.labKeyPath)
        var record = SendRecord.load(fromDirectory: item.directory)
        record.record(item.file, answer: answer, at: now)
        // A record that can't be written only means the file goes again.
        try? record.save(toDirectory: item.directory)
        return answer
    }
}
