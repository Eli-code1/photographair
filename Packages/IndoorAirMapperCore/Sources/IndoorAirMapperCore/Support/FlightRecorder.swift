import Foundation

/// Writes what the app did, line by line, to a file in the app's own storage, so that a problem
/// seen on the iPad can be understood afterwards. One file per launch.
///
/// Every line is written to the file at once, so the lines before a crash are in the file.
/// Record fixed text, numbers, states, and identifiers only. Never record photo data or the
/// text of user notes (spec §90).
public final class FlightRecorder: @unchecked Sendable {
    public static let shared = FlightRecorder()

    /// Files of older launches beyond this number are removed at start.
    public static let keptFileCount = 8
    static let filePrefix = "flight-"
    static let fileSuffix = ".log"

    private let maximumFileBytes: Int
    private let lock = NSLock()
    private var handle: FileHandle?
    private var fileURL: URL?
    private var writtenBytes = 0
    private var isFull = false
    /// Audit APP-8: the files of this launch so far (a full one goes on in a second, `filesPerLaunch` at most).
    private var filesThisLaunch = 0
    static let filesPerLaunch = 2
    /// Audit APP-8: lines a failed write lost, said once a write works again.
    private var lostLines = 0

    public init(maximumFileBytes: Int = 4_000_000) {
        self.maximumFileBytes = maximumFileBytes
    }

    /// The directory the app records into: "Diagnostics" in Application Support.
    public static func defaultDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Diagnostics", isDirectory: true)
    }

    /// Task 87: the file of this launch, while it is open. The sync sends it in pieces as it grows.
    public var currentFileURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return handle == nil ? nil : fileURL
    }

    /// Opens the file of this launch. Recording never stops the app: when the file cannot be
    /// made, nothing is recorded.
    public func start(in directory: URL, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        filesThisLaunch = 0
        open(in: directory, now: now)
    }

    /// Opens a new file of this launch. The lock is held.
    private func open(in directory: URL, now: Date) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let name = Self.filePrefix + Self.fileNameTime(now) + Self.fileSuffix
            let file = directory.appendingPathComponent(name)
            if !manager.fileExists(atPath: file.path) {
                manager.createFile(atPath: file.path, contents: nil)
            }
            let opened = try FileHandle(forWritingTo: file)
            try opened.seekToEnd()
            try? handle?.close()
            handle = opened
            fileURL = file
            writtenBytes = 0
            isFull = false
            filesThisLaunch += 1
            Self.removeOldFiles(in: directory, keeping: name)
        } catch {
            handle = nil
        }
    }

    public func record(_ category: String, _ message: String, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        guard handle != nil, !isFull else { return }
        var line = Self.line(category: category, message: message, now: now)
        if writtenBytes + line.utf8.count > maximumFileBytes {
            let goesOn = filesThisLaunch < Self.filesPerLaunch
            write(Self.line(category: "recorder", message: goesOn ? "file is full, this launch goes on in the next file" : "file is full, nothing more is recorded in this launch", now: now))
            isFull = true
            // Audit APP-8: a second file takes over, so a launch of days isn't silent after its first 4 MB.
            guard goesOn, let directory = fileURL?.deletingLastPathComponent() else { return }
            open(in: directory, now: now)
            guard handle != nil else { return }
        }
        let lost = lostLines
        if lost > 0 {
            line = Self.line(category: "recorder", message: "\(lost) lines were lost, a write failed", now: now) + line
        }
        // Review of task 93, F5: cleared only once the write that reports them worked.
        if write(line), lost > 0 { lostLines -= lost }
    }

    /// Tests only: the next `count` writes fail as a full disk would.
    func failNextWritesForTesting(_ count: Int) {
        lock.lock()
        defer { lock.unlock() }
        failingWritesForTesting = count
    }
    private var failingWritesForTesting = 0

    /// Writes a line to the open file. Audit APP-8: a failed write keeps the file open and counts the line, so one
    /// failure (a full disk for a moment) doesn't silence the rest of the launch. The lock is held.
    @discardableResult
    private func write(_ line: String) -> Bool {
        guard let handle else { return false }
        let data = Data(line.utf8)
        do {
            if failingWritesForTesting > 0 {
                failingWritesForTesting -= 1
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try handle.write(contentsOf: data)
            writtenBytes += data.count
            return true
        } catch {
            lostLines += 1
            return false
        }
    }

    private static func line(category: String, message: String, now: Date) -> String {
        let oneLine = message
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return "\(lineTime(now)) | \(category) | \(oneLine)\n"
    }

    private static func removeOldFiles(in directory: URL, keeping current: String) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return }
        // The names carry the time of the launch, so sorting by name sorts by age. Audit APP-7: the file just opened
        // is never one of them, even when the clock was set back and older launches carry later names.
        let recordings = names.filter { $0.hasPrefix(filePrefix) && $0.hasSuffix(fileSuffix) && $0 != current }.sorted()
        for name in recordings.dropLast(keptFileCount - 1) {
            try? manager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private static func lineTime(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted))
    }

    private static func fileNameTime(_ date: Date) -> String {
        lineTime(date).replacingOccurrences(of: ":", with: "").replacingOccurrences(of: ".", with: "-")
    }
}

public extension AppLog {
    /// Records a line in the flight recorder of this launch. See `FlightRecorder` for what may
    /// be recorded.
    static func record(_ category: String, _ message: String) {
        FlightRecorder.shared.record(category, message)
    }
}
