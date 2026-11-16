import Foundation

/// Task b101: what the look (`PROPFIND`, depth 0) said about a file after its PUT was refused.
public enum PropfindAnswer: Equatable, Sendable {
    /// 207 or 200: the lab holds the file.
    case there
    /// 404: the lab doesn't hold it.
    case notThere
    /// 401 or 403: the key may not look (the add-only Submitter role can't list files).
    case notAnswered(status: Int)
    /// Anything else (500, 503, a redirect): server trouble, not a refused look. Fix round of b101.
    case unclear(status: Int)

    public init(status: Int) {
        switch status {
        case 200, 207: self = .there
        case 404: self = .notThere
        case 401, 403: self = .notAnswered(status: status)
        default: self = .unclear(status: status)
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
/// | 403 | anything else (500, 503) | any | the key was not accepted, as before b101: the run stops |
/// | 403 without `If-None-Match: *` | refused (401, 403) | any | the key was not accepted |
/// | 403 with `If-None-Match: *` | refused (401, 403) | at least one | counted as there |
/// | 403 with `If-None-Match: *` | refused (401, 403) | none yet | set aside for this run |
///
/// "Taken" is a PUT the lab answered 200, 201, 204 or 412: this key got past the lab's door in this
/// run. A 409 (a missing folder) or a 405 (a refused method) is still done for its own file, but
/// proves nothing about the key, so it is not taken (the fix round of b101). A run that ends with nothing taken and something set aside ends as "the key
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

    /// The answers that show the key can add.
    public static let takenStatuses: Set<Int> = [200, 201, 204, 412]

    /// A PUT the lab took.
    public mutating func took() {
        taken += 1
    }

    /// A PUT the lab answered as done: taken only for 200, 201, 204 or 412.
    public mutating func answered(status: Int) {
        if Self.takenStatuses.contains(status) { took() }
    }

    /// A PUT answered 401 or 403. `conditional`: the PUT carried `If-None-Match: *`. `look`: what the
    /// look said, nil when none was made.
    public mutating func refused(status: Int, conditional: Bool, look: PropfindAnswer?) -> Refusal {
        guard status == 403 else { return .keyNotAccepted(status: status) }
        switch look {
        case .there:
            return .alreadyThere
        case .notThere, .unclear:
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
    /// Task b102: the lab's term map (`OntologyLabRecord`).
    public private(set) var ontology = false
    /// A piece of the app's logs.
    public private(set) var logs = false
    public private(set) var files: [File] = []

    public init() {}

    public var isEmpty: Bool {
        !consent && !ontology && !logs && files.isEmpty
    }

    public mutating func addConsent() {
        consent = true
    }

    public mutating func addOntology() {
        ontology = true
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

/// Task b101, fix round: the PUTs of one run and the end of the run, in one place so the end can't be
/// left out. `run` starts the client's run (`LabKeyClient.startRun`), hands this to the engine's walk,
/// and when the walk got to its end (not held, not stopped) does the end of the run (`finish`): what
/// waited goes again once a PUT of the run went, or the run ends as "the key was not accepted" when
/// none went. Nothing is marked done without a PUT of this run taken.
@MainActor public final class SyncRunPuts {
    /// What the engine says about one file before it goes again.
    public enum FileStep: Equatable, Sendable {
        case send
        /// Not now: handed to the background upload session meanwhile, or kept back on the iPad.
        case skip
        /// The conditions changed (Wi-Fi gone, battery low): the rest waits for the next run.
        case hold
    }

    /// How the end of the run went. A run with nothing taken and something waiting throws instead.
    public enum Ending: Equatable, Sendable {
        /// The walk was held or stopped: what waited waits for the next run.
        case notReached
        case done(sentAgain: Int)
        case held(sentAgain: Int)
    }

    /// The engine's part of the end of the run.
    public struct EndOfRun {
        /// The record of the yes again (it goes only when due).
        public var consent: @MainActor () async throws -> Void
        /// Task b102: the term map again (it goes only when due).
        public var ontology: @MainActor () async throws -> Void
        /// The logs planned again.
        public var logs: @MainActor () async throws -> Void
        /// Before each file goes again.
        public var look: @MainActor (SyncFile) -> FileStep
        /// Each file put again, with the lab's answer.
        public var answered: @MainActor (SyncFile, Result<LabKeyAnswer, Error>) -> Void
        /// Nothing of the run went: what waited, before the run ends as "the key was not accepted".
        public var refused: @MainActor (SyncSetAside) -> Void

        public init(consent: @escaping @MainActor () async throws -> Void, ontology: @escaping @MainActor () async throws -> Void, logs: @escaping @MainActor () async throws -> Void, look: @escaping @MainActor (SyncFile) -> FileStep, answered: @escaping @MainActor (SyncFile, Result<LabKeyAnswer, Error>) -> Void, refused: @escaping @MainActor (SyncSetAside) -> Void) {
            self.consent = consent
            self.ontology = ontology
            self.logs = logs
            self.look = look
            self.answered = answered
            self.refused = refused
        }
    }

    public let client: LabKeyClient
    /// What waits in this run.
    public private(set) var waiting = SyncSetAside()
    private let note: @MainActor (String) -> Void

    private init(client: LabKeyClient, note: @escaping @MainActor (String) -> Void) {
        self.client = client
        self.note = note
    }

    /// One run. `note` gets the flight recorder lines. `body` is the walk; it returns true when it got
    /// to its end (not held, not stopped), and only then does the end of the run follow.
    public static func run(client: LabKeyClient, note: @escaping @MainActor (String) -> Void, end: EndOfRun, _ body: @MainActor (SyncRunPuts) async throws -> Bool) async throws -> Ending {
        client.startRun()
        let puts = SyncRunPuts(client: client, note: note)
        guard try await body(puts) else { return .notReached }
        return try await puts.finish(end)
    }

    /// Puts one room or project file. Nil when it waits (refused before any PUT of the run went);
    /// nothing is marked then.
    public func put(_ file: SyncFile, directory: URL) async throws -> LabKeyAnswer? {
        let before = countedSoFar
        do {
            let answer = try await client.putFile(at: file.localURL, to: file.labKeyPath)
            noteCounted(since: before, kind: file.kind)
            return answer
        } catch LabKeyError.setAside {
            waiting.add(file, directory: directory)
            note(PutRun.setAsideLine(kind: file.kind))
            return nil
        }
    }

    /// The record of the yes (`.consent`), the term map (`.ontology`, task b102) or a log (`.log`) waits:
    /// the engine caught `setAside`.
    public func waits(_ kind: SyncFileKind) {
        if kind == .consent { waiting.addConsent() } else if kind == .ontology { waiting.addOntology() } else { waiting.addLogs() }
        note(PutRun.setAsideLine(kind: kind))
    }

    /// Files counted as there so far, for `noteCounted`.
    public var countedSoFar: Int {
        client.putRun.countedAsThere
    }

    /// One line when a PUT since `before` was counted as there by the run.
    public func noteCounted(since before: Int, kind: SyncFileKind) {
        if countedSoFar > before { note(PutRun.countedLine(kind: kind)) }
    }

    /// The end of the run (see the type).
    private func finish(_ end: EndOfRun) async throws -> Ending {
        let items = waiting
        guard !items.isEmpty else { return .done(sentAgain: 0) }
        if client.putRun.keyNotAccepted {
            note(PutRun.keyNotAcceptedLine)
            end.refused(items)
            try client.endRun()
        }
        waiting = SyncSetAside()
        if items.consent { try await end.consent() }
        if items.ontology { try await end.ontology() }
        if items.logs { try await end.logs() }
        var sent = 0
        for item in items.files {
            try Task.checkCancellation()
            switch end.look(item.file) {
            case .send: break
            case .skip: continue
            case .hold: return .held(sentAgain: sent)
            }
            let before = countedSoFar
            do {
                let answer = try await SyncSetAside.sendAgain(item, client: client)
                noteCounted(since: before, kind: item.file.kind)
                sent += 1
                end.answered(item.file, .success(answer))
            } catch {
                end.answered(item.file, .failure(error))
                // A refusal of the lab is written down and the rest goes on; a refused key or a lost link stops.
                if case LabKeyError.refused = error { continue }
                throw error
            }
        }
        return .done(sentAgain: sent)
    }
}
