import Foundation

/// Task b85a. The owner, 2026-11-06: "Make sure if someone decides to send to the lab later that any
/// data they recorded while they are not sending to the lab is not sent."
///
/// The unit is the room. A room that is made, or has anything saved into it, while Send to the lab is
/// off gets a small file in its own folder (`fileName`), and from then on nothing of it goes to the
/// lab: no files, no rows, no pictures, no sensor data, also what is added to it after sending is on
/// again. A project made while off keeps itself and all its rooms on the iPad; a project whose own
/// details (project.json) were saved while off keeps those details, and its rooms follow their own marks.
/// The mark lives with the data, so it can't drift from it, and a mark that can't be read holds too.
/// docs/SYNC.md, "Recorded while sending was off".
public enum SyncOffMarks {
    /// Hidden, so the sync manifest, the project's inventory and the export never pick it up.
    public static let fileName = ".stays-on-this-ipad.json"

    /// Off is the person's "no" (`ConsentChoice.declined`) in a build that can send. Pause only holds
    /// new sends for a while and is no part of this; a build without a key never asked, so it is never off.
    /// A "no" to an older version of the policy still counts: the person never said yes since.
    public static func sendingIsOff(_ consent: ConsentRecord?, hasKey: Bool) -> Bool {
        hasKey && consent?.choice == .declined
    }

    // MARK: Writing a mark

    /// Marks a room. False when it was marked already (the first mark is kept).
    @discardableResult
    public static func markRoom(_ directory: URL, cause: SyncOffMark.Cause, at date: Date) throws -> Bool {
        guard !FileManager.default.fileExists(atPath: directory.appendingPathComponent(fileName).path) else { return false }
        try write(SyncOffMark(kind: .room, cause: cause, markedAt: date), into: directory)
        return true
    }

    /// Marks a project: its details, or (made while off) everything. A mark only grows, from the details
    /// to everything, never back. False when nothing changed.
    @discardableResult
    public static func markProject(_ directory: URL, madeWhileOff: Bool, cause: SyncOffMark.Cause, at date: Date) throws -> Bool {
        let now = projectHold(projectDirectory: directory)
        let wanted: ProjectHold = madeWhileOff ? .everything : .details
        guard wanted.rank > now.rank else { return false }
        try write(SyncOffMark(kind: madeWhileOff ? .projectMadeWhileOff : .projectDetails, cause: cause, markedAt: date), into: directory)
        return true
    }

    static func write(_ mark: SyncOffMark, into directory: URL) throws {
        let data = try JSONCoding.encoder().encode(mark)
        try data.write(to: directory.appendingPathComponent(fileName), options: [.atomic])
    }

    // MARK: Reading a mark

    /// The mark in a folder, nil when there is none or it can't be read.
    public static func mark(in directory: URL) -> SyncOffMark? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)) else { return nil }
        return try? JSONCoding.decoder().decode(SyncOffMark.self, from: data)
    }

    private static func hasMarkFile(_ directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(fileName).path)
    }

    public enum ProjectHold: String, Sendable {
        /// The project goes as before.
        case none
        /// project.json and its ProjectVersions rows never go again; the rooms go one by one.
        case details
        /// Nothing of the project goes, none of its rooms either.
        case everything

        var rank: Int {
            switch self {
            case .none: return 0
            case .details: return 1
            case .everything: return 2
            }
        }
    }

    /// What a project's mark holds back. A mark file that can't be read holds everything.
    public static func projectHold(projectDirectory directory: URL) -> ProjectHold {
        guard hasMarkFile(directory) else { return .none }
        switch mark(in: directory)?.kind {
        case .projectDetails: return .details
        case .projectMadeWhileOff, .room, nil: return .everything
        }
    }

    /// The room stays on this iPad: its own mark, or its project was made while off. The project's
    /// folder is the one above the room's `rooms` folder.
    public static func roomStays(roomDirectory directory: URL) -> Bool {
        if hasMarkFile(directory) { return true }
        let project = directory.deletingLastPathComponent().deletingLastPathComponent()
        return projectHold(projectDirectory: project) == .everything
    }

    /// The last look before a file of a room or a project goes (and before a big file is handed to the
    /// system): any mark in a folder above it holds it, except a project's "details" mark, which holds
    /// only the files right in the project's folder (project.json). It climbs to the store's Projects
    /// folder (or the top of the disk), whatever the depth.
    public static func keepsBack(_ file: URL) -> Bool {
        var folder = file.deletingLastPathComponent()
        var depth = 0
        while folder.lastPathComponent != projectsFolderName {
            defer { depth += 1 }
            if hasMarkFile(folder) {
                switch mark(in: folder)?.kind {
                case .projectDetails:
                    if depth == 0 { return true }
                case .room, .projectMadeWhileOff, nil:
                    return true
                }
            }
            let parent = folder.deletingLastPathComponent()
            if parent.path == folder.path { break }
            folder = parent
        }
        return false
    }

    /// The store's folder of projects (`ProjectSerializer`): the last look stops there.
    static let projectsFolderName = "Projects"

    // MARK: Finding what was written while off

    /// Seconds before the "no" that still count as after it: a file saved in the same moment is held,
    /// which only ever sends less.
    public static let slackSeconds: TimeInterval = 1

    /// The room was recorded into in the off time from `since` to `now`: a file of it was written at or
    /// after `since`, or a CO2 reading ran in that time (`co2RanThrough`). The iPad's own bookkeeping
    /// (the send record, the picture check's marks, this mark), hidden files and half written files
    /// don't count: they are not something the person recorded.
    public static func roomRecorded(since: Date, now: Date, in directory: URL) -> Bool {
        co2RanThrough(since: since, now: now, in: directory) || fileWritten(since: since, in: directory)
    }

    /// Fix round 1: a CO2 reading keeps running with the app closed, and its minutes sit in the sensor
    /// until the stop downloads them into the room, so a reading that ran through the off time may have
    /// written nothing then. A session that started before `now` and wasn't stopped before `since` ran in
    /// the off time. A sessions file that can't be read counts as one (it only sends less).
    public static func co2RanThrough(since: Date, now: Date, in directory: URL) -> Bool {
        let sessions: [CO2Session]
        do {
            sessions = try CO2SessionsFile.load(from: directory)
        } catch {
            return true
        }
        let start = since.addingTimeInterval(-slackSeconds)
        return sessions.contains { $0.startedAt <= now && ($0.stoppedAt ?? .distantFuture) >= start }
    }

    static func fileWritten(since: Date, in directory: URL) -> Bool {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        guard let walk = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return false }
        let bookkeeping: Set<String> = [SendRecord.fileName, SyncPeopleBook.fileName, fileName]
        let start = since.addingTimeInterval(-slackSeconds)
        for case let url as URL in walk {
            let name = url.lastPathComponent
            if bookkeeping.contains(name) || name.contains(FileStore.temporaryMarker) { continue }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            if let modified = values.contentModificationDate, modified >= start { return true }
        }
        return false
    }

    static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}

/// What a mark file says. Only its presence matters to the rule; the rest is for the flight recorder.
public struct SyncOffMark: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case room
        case projectMadeWhileOff
        case projectDetails
    }

    public enum Cause: String, Codable, Sendable {
        /// The store saved into it while sending was off.
        case savedWhileOff
        /// When sending was turned on again, a file of it was dated in the off time.
        case foundWhenTurnedOn
        /// The first launch of this build, with the answer "no" at that moment.
        case existingInstall
        /// Task b86a: the room stayed only with its project (made while off), and the project was let go
        /// with another room, or the person kept this room: the room gets a mark of its own.
        case withItsProject
    }

    /// Task b86a: what the person chose on the room's screen (`SyncOffChoice`). A mark without one (every
    /// mark of task b85a) is "not asked yet".
    public enum Choice: String, Codable, Sendable {
        /// Keep on This iPad: the room stays for good, and the question doesn't come back.
        case keptOnThisIPad
        /// Send to the Lab: only in the record of a room let go (`SyncOffChoice.sentFileName`), never in a mark.
        case sentToTheLab
    }

    public var kind: Kind
    public var cause: Cause
    public var markedAt: Date
    public var choice: Choice?
    public var answeredAt: Date?

    public init(kind: Kind, cause: Cause, markedAt: Date, choice: Choice? = nil, answeredAt: Date? = nil) {
        self.kind = kind
        self.cause = cause
        self.markedAt = markedAt
        self.choice = choice
        self.answeredAt = answeredAt
    }
}

/// Whether sending is off right now, shared by the engine (which knows the answer) and the store
/// (which marks what it saves). Set by the engine before any save could see the old value.
public final class SyncOffSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var off: Bool

    public init(isOff: Bool = false) {
        off = isOff
    }

    public var isOff: Bool {
        get { lock.withLock { off } }
        set { lock.withLock { off = newValue } }
    }
}

/// The two walks over every project and room: when sending is turned on again, and on the first launch
/// of this build. Both run before the gate opens, so the marks are on disk before anything can go.
public enum SyncOffSweep {
    public struct Result: Equatable, Sendable {
        public var rooms = 0
        public var projects = 0
        public var projectDetails = 0

        public init(rooms: Int = 0, projects: Int = 0, projectDetails: Int = 0) {
            self.rooms = rooms
            self.projects = projects
            self.projectDetails = projectDetails
        }

        public var isEmpty: Bool { rooms == 0 && projects == 0 && projectDetails == 0 }

        /// For the flight recorder.
        public var line: String { "rooms=\(rooms) projects=\(projects) projectDetails=\(projectDetails)" }
    }

    /// Sending is on again after an off time that began at `since`: every room with a file written since
    /// then is marked (also what was written past the store: the sensor's readings, the scan pictures),
    /// and every project whose project.json was written since then (made since then: everything).
    public static func markRecordedWhileOff(store: any ProjectStoring, since: Date, now: Date) async throws -> Result {
        var result = Result()
        for (project, directory, rooms) in try await walk(store) {
            for room in rooms {
                let recorded = await Task.detached { SyncOffMarks.roomRecorded(since: since, now: now, in: room) }.value
                if recorded, try SyncOffMarks.markRoom(room, cause: .foundWhenTurnedOn, at: now) { result.rooms += 1 }
            }
            guard let directory else { continue }
            let projectFile = directory.appendingPathComponent("project.json")
            guard let modified = SyncOffMarks.modified(projectFile), modified >= since.addingTimeInterval(-SyncOffMarks.slackSeconds) else { continue }
            let madeWhileOff = madeSince(project, since)
            if try SyncOffMarks.markProject(directory, madeWhileOff: madeWhileOff, cause: .foundWhenTurnedOn, at: now) {
                if madeWhileOff { result.projects += 1 } else { result.projectDetails += 1 }
            }
        }
        return result
    }

    /// The first launch of this build: when the answer is "no" right now, every project and room on
    /// the iPad is marked (a project made after the "no" holds everything, an older one its details).
    /// With "yes", or no answer, or no key, nothing is marked.
    public static func markForExistingInstall(store: any ProjectStoring, consent: ConsentRecord?, hasKey: Bool, now: Date) async throws -> Result {
        guard SyncOffMarks.sendingIsOff(consent, hasKey: hasKey), let since = consent?.answeredAt else { return Result() }
        var result = Result()
        for (project, directory, rooms) in try await walk(store) {
            for room in rooms where try SyncOffMarks.markRoom(room, cause: .existingInstall, at: now) {
                result.rooms += 1
            }
            guard let directory else { continue }
            let madeWhileOff = madeSince(project, since)
            if try SyncOffMarks.markProject(directory, madeWhileOff: madeWhileOff, cause: .existingInstall, at: now) {
                if madeWhileOff { result.projects += 1 } else { result.projectDetails += 1 }
            }
        }
        return result
    }

    /// Fix round 1: the ids of what stays on the iPad: every room that stays (its own mark, or its project
    /// was made while off) and every project made while off. They are blanked in the log lines that go
    /// (`SyncLogs.redact`). A project whose details are held is not here: its id goes with its rooms.
    public static func heldIDs(store: any ProjectStoring) async throws -> Set<UUID> {
        var held: Set<UUID> = []
        for summary in try await store.listProjects() {
            let projectID = summary.project.id
            var projectDirectory = await store.projectDirectoryURL(projectID: projectID)
            for room in try await store.roomSummaries(projectID: projectID) {
                guard let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.room.id) else { continue }
                if projectDirectory == nil { projectDirectory = directory.deletingLastPathComponent().deletingLastPathComponent() }
                if SyncOffMarks.roomStays(roomDirectory: directory) { held.insert(room.room.id) }
            }
            if let projectDirectory, SyncOffMarks.projectHold(projectDirectory: projectDirectory) == .everything { held.insert(projectID) }
        }
        return held
    }

    /// Dates in project.json keep whole seconds.
    private static func madeSince(_ project: Project, _ since: Date) -> Bool {
        project.createdAt >= Date(timeIntervalSince1970: since.timeIntervalSince1970.rounded(.down) - SyncOffMarks.slackSeconds)
    }

    private static func walk(_ store: any ProjectStoring) async throws -> [(Project, URL?, [URL])] {
        var found: [(Project, URL?, [URL])] = []
        for summary in try await store.listProjects() {
            let projectID = summary.project.id
            var rooms: [URL] = []
            for room in try await store.roomSummaries(projectID: projectID) {
                if let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.room.id) { rooms.append(directory) }
            }
            var directory = await store.projectDirectoryURL(projectID: projectID)
            if directory == nil, let room = rooms.first { directory = room.deletingLastPathComponent().deletingLastPathComponent() }
            found.append((summary.project, directory, rooms))
        }
        return found
    }
}
