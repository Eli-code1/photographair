import Foundation

/// One line of the record: a file the lab holds.
public struct SendRecordEntry: Codable, Equatable, Sendable {
    public var labKeyPath: String
    public var sha256: String
    public var kind: SyncFileKind
    public var bytes: Int64
    public var sentAt: Date
    /// What the server said: created, or refused because the name exists (done as well).
    public var answer: LabKeyAnswer
    /// The facts of the Pictures row, kept until the row is in.
    public var picture: SyncPictureFacts?
    /// When the Pictures row was appended. Nil while it waits.
    public var rowSentAt: Date?
}

/// Task 81: the file per room (and per project) that remembers what was sent: `sync-record.json`.
/// A file in the record is never sent again. The record is written after every answer, so a
/// closed app or a dropped link costs at most the file in flight, which is sent again whole and
/// answered "already there". The server is never asked what it holds (the account cannot read).
///
/// `versions` remembers, per list, the hash of the source file whose rows were last appended
/// (RoomVersions from room.json, VentVersions and SamplerVersions from annotations.json,
/// ProjectVersions from project.json): a change in the file means a new version row.
/// `co2ReadingsSent` counts the CO2Readings rows that are in (task 82).
public struct SendRecord: Codable, Equatable, Sendable {
    public static let fileName = "sync-record.json"
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var entries: [SendRecordEntry]
    public var versions: [String: String]
    public var lastSentAt: Date?
    /// Task 82: how many readings of co2-readings.csv have their CO2Readings row in. The file is
    /// append only, so the readings after that many are the ones still to send. Absent in older
    /// records, which means none yet. Task 89: the count is of the readings looked at; a reading
    /// outside a session is passed over (it has no row) and counted, so the place stays right.
    public var co2ReadingsSent: Int?

    public init() {
        schemaVersion = Self.currentSchemaVersion
        entries = []
        versions = [:]
    }

    /// The readings of the file whose rows are not in yet.
    public func unsentCO2Readings(of readings: [CO2Reading]) -> [CO2Reading] {
        Array(readings.dropFirst(readingsCounted))
    }

    public mutating func recordCO2Rows(sent count: Int) {
        let (sum, overflowed) = readingsCounted.addingReportingOverflow(max(0, count))
        co2ReadingsSent = overflowed ? Int.max : sum
    }

    /// A damaged record can hold a count below zero, and dropping a negative number of readings stops
    /// the app. Below zero means none yet, so the readings go again, which loses nothing.
    private var readingsCounted: Int { max(0, co2ReadingsSent ?? 0) }

    /// Empty when there is no record, or it cannot be read (then files are sent again, which costs
    /// time and loses nothing).
    public static func load(fromDirectory directory: URL) -> SendRecord {
        let url = directory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url), let record = try? JSONCoding.decoder().decode(SendRecord.self, from: data) else { return SendRecord() }
        return record
    }

    /// Task 94 (code audit SYNC-15): never makes the folder: a room or project deleted during a walk stays deleted (the
    /// consent and term map folders are made before their files are written).
    public func save(toDirectory directory: URL) throws {
        try JSONCoding.encoder().encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: [.atomic])
    }

    public func isSent(_ file: SyncFile) -> Bool {
        entries.contains { $0.labKeyPath == file.labKeyPath }
    }

    public func unsent(from files: [SyncFile]) -> [SyncFile] {
        let sent = Set(entries.map(\.labKeyPath))
        return files.filter { !sent.contains($0.labKeyPath) }
    }

    public mutating func record(_ file: SyncFile, answer: LabKeyAnswer, at now: Date) {
        entries.removeAll { $0.labKeyPath == file.labKeyPath }
        entries.append(SendRecordEntry(labKeyPath: file.labKeyPath, sha256: file.sha256, kind: file.kind, bytes: file.bytes, sentAt: now, answer: answer, picture: file.picture, rowSentAt: nil))
        lastSentAt = now
    }

    /// The pictures the lab holds whose Pictures row is not in yet.
    public var picturesWithoutRows: [SendRecordEntry] {
        entries.filter { $0.kind.pictureKind != nil && $0.rowSentAt == nil }
    }

    public mutating func recordRows(forPaths paths: Set<String>, at now: Date) {
        for index in entries.indices where paths.contains(entries[index].labKeyPath) {
            entries[index].rowSentAt = now
        }
    }

    public func needsRows(of list: SyncList, sourceHash: String) -> Bool {
        versions[list.rawValue] != sourceHash
    }

    public mutating func recordRows(of list: SyncList, sourceHash: String) {
        versions[list.rawValue] = sourceHash
    }
}
