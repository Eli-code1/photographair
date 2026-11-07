import Foundation

/// Where a room stands with the marks of the off time (task b86a). The export writes it as `labChoice`.
public enum SyncOffRoomState: String, Codable, Sendable, CaseIterable {
    /// Nothing of the room was recorded while Send to the lab was off: it goes as every room does.
    case notRecordedWhileOff
    /// Recorded while off, and the person hasn't answered for it yet (every mark of task b85a reads so).
    case notAskedYet
    /// The person chose Keep on This iPad: it stays for good, and the question doesn't come back.
    case keptOnThisIPad
    /// The person chose Send to the Lab: it goes as any room recorded while sending was on.
    case sentToTheLab

    public var recordedWhileOff: Bool { self != .notRecordedWhileOff }
}

/// Task b86a. The owner, 2026-11-06: "replace this with 'This room was not uploaded to the lab. Would you
/// like to upload it?' or something and then a button to do so or not." Earlier the same night (task
/// b85a): nothing recorded while off goes on its own. So a room recorded while off asks, once, on its
/// screen, and the answer is the consent for that room alone: other rooms keep their marks.
///
/// Send to the Lab takes the room's mark away, so the next sync sends it, after a record of the answer is
/// written in its place (`sentFileName`, hidden, so it never goes). A project that holds its details, or
/// was made while off, is let go with it, since the room can't go without its project; the project's other
/// rooms that stayed only with it get a mark of their own first, so none of them goes. Pictures still wait
/// for Check Pictures as any room's do. Keep on This iPad writes the answer into the mark itself.
public enum SyncOffChoice {
    /// The record of a room (or project) the person let go. Hidden, like the mark.
    public static let sentFileName = ".sent-after-sending-was-off.json"

    /// The room's state, read from its folder and its project's.
    public static func state(roomDirectory directory: URL) -> SyncOffRoomState {
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent(SyncOffMarks.fileName).path) {
            // A mark that can't be read holds, and was never answered.
            return SyncOffMarks.mark(in: directory)?.choice == .keptOnThisIPad ? .keptOnThisIPad : .notAskedYet
        }
        if SyncOffMarks.projectHold(projectDirectory: projectDirectory(of: directory)) == .everything { return .notAskedYet }
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent(sentFileName).path) { return .sentToTheLab }
        return .notRecordedWhileOff
    }

    /// The question shows on the room's screen: the room was recorded while off, nobody answered for it,
    /// and Send to the lab is on (while it is off nothing goes, so there is nothing to ask). Fix round 1
    /// (review note 4): not while the turn-on walk is owed or running (`walkPending`): the walk would mark
    /// a room let go before it ran again, and the answer would be lost.
    public static func asksOnScreen(_ state: SyncOffRoomState, sendsToLab: Bool, walkPending: Bool) -> Bool {
        sendsToLab && !walkPending && state == .notAskedYet
    }

    /// The way back from Keep on This iPad: the plain row "Send This Room to the Lab" in the room's menu.
    public static func offersMenuRow(_ state: SyncOffRoomState, sendsToLab: Bool, walkPending: Bool) -> Bool {
        sendsToLab && !walkPending && state == .keptOnThisIPad
    }

    /// Fix round 1 (review note 6): the lab has an earlier version of the room (its send record lists a file).
    public static func labHasAnEarlierVersion(roomDirectory directory: URL) -> Bool {
        !SendRecord.load(fromDirectory: directory).entries.isEmpty
    }

    /// The question: about the room, or about its changes when the lab already has the room.
    public static func question(labHasAnEarlierVersion: Bool) -> String {
        labHasAnEarlierVersion ? SyncText.roomChangesNotSentQuestion : SyncText.roomNotSentQuestion
    }

    /// Sending the room lets its project's details go too.
    public static func projectGoesToo(roomDirectory directory: URL) -> Bool {
        SyncOffMarks.projectHold(projectDirectory: projectDirectory(of: directory)) != .none
    }

    /// The line under the question, only when the project is let go with the room.
    public static func questionDetail(projectGoesToo: Bool) -> String? {
        projectGoesToo ? SyncText.roomNotSentProjectToo : nil
    }

    /// The record of the answer in a folder let go, nil when there is none or it can't be read.
    public static func sentRecord(in directory: URL) -> SyncOffMark? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(sentFileName)) else { return nil }
        return try? JSONCoding.decoder().decode(SyncOffMark.self, from: data)
    }

    public struct Sent: Equatable, Sendable {
        /// What the project held before it was let go with the room (`.none`: nothing).
        public var projectReleased: SyncOffMarks.ProjectHold
        /// The project's other rooms that stayed only with it and got a mark of their own.
        public var otherRoomsKept: Int

        public init(projectReleased: SyncOffMarks.ProjectHold, otherRoomsKept: Int) {
            self.projectReleased = projectReleased
            self.otherRoomsKept = otherRoomsKept
        }

        /// For the flight recorder. No ids, as every line about the marks.
        public var line: String {
            "a room recorded while sending was off: the person chose Send to the Lab, project details go too=\(projectReleased == .none ? "no" : "yes"), other rooms of its project kept=\(otherRoomsKept)"
        }
    }

    /// For the flight recorder.
    public static let keptLine = "a room recorded while sending was off: the person chose Keep on This iPad"

    /// Send to the Lab. In this order, so a stop halfway only ever sends less: the project's other rooms
    /// get their own marks, the room's answer is recorded, the room's mark goes, then the project's.
    @discardableResult
    public static func send(roomDirectory directory: URL, at date: Date) throws -> Sent {
        let project = projectDirectory(of: directory)
        let hold = SyncOffMarks.projectHold(projectDirectory: project)
        var kept = 0
        if hold == .everything {
            // A room with a mark of its own keeps it (`markRoom` keeps the first mark).
            for other in try roomFolders(besides: directory) where try SyncOffMarks.markRoom(other, cause: .withItsProject, at: date) {
                kept += 1
            }
        }
        try letGo(directory, fallback: SyncOffMark(kind: .room, cause: .withItsProject, markedAt: date), at: date)
        if hold != .none {
            try letGo(project, fallback: SyncOffMark(kind: hold == .details ? .projectDetails : .projectMadeWhileOff, cause: .savedWhileOff, markedAt: date), at: date)
        }
        return Sent(projectReleased: hold, otherRoomsKept: kept)
    }

    /// Keep on This iPad: the answer goes into the room's mark (its kind, cause and date stay). A room
    /// that stayed only with its project gets a mark of its own with the answer.
    public static func keep(roomDirectory directory: URL, at date: Date) throws {
        var mark = SyncOffMarks.mark(in: directory) ?? SyncOffMark(kind: .room, cause: .withItsProject, markedAt: date)
        mark.choice = .keptOnThisIPad
        mark.answeredAt = date
        try SyncOffMarks.write(mark, into: directory)
    }

    // MARK: Inside

    /// The project's folder is the one above the room's `rooms` folder (as `SyncOffMarks.roomStays`).
    static func projectDirectory(of roomDirectory: URL) -> URL {
        roomDirectory.deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The other room folders of the room's project.
    private static func roomFolders(besides directory: URL) throws -> [URL] {
        let rooms = directory.deletingLastPathComponent()
        let items = try FileManager.default.contentsOfDirectory(at: rooms, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        return items.filter { item in
            item.standardizedFileURL.path != directory.standardizedFileURL.path
                && (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
    }

    /// Writes the record of the answer, then takes the mark away. A mark that can't be read leaves `fallback`
    /// in the record.
    private static func letGo(_ directory: URL, fallback: SyncOffMark, at date: Date) throws {
        var record = SyncOffMarks.mark(in: directory) ?? fallback
        record.choice = .sentToTheLab
        record.answeredAt = date
        let data = try JSONCoding.encoder().encode(record)
        try data.write(to: directory.appendingPathComponent(sentFileName), options: [.atomic])
        let mark = directory.appendingPathComponent(SyncOffMarks.fileName)
        if FileManager.default.fileExists(atPath: mark.path) { try FileManager.default.removeItem(at: mark) }
    }
}
