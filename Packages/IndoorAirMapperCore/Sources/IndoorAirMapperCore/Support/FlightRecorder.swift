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
            Self.removeOldFiles(in: directory)
        } catch {
            handle = nil
        }
    }

    public func record(_ category: String, _ message: String, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        guard let handle, !isFull else { return }
        var line = Self.line(category: category, message: message, now: now)
        if writtenBytes + line.utf8.count > maximumFileBytes {
            isFull = true
            line = Self.line(category: "recorder", message: "file is full, nothing more is recorded in this launch", now: now)
        }
        let data = Data(line.utf8)
        do {
            try handle.write(contentsOf: data)
            writtenBytes += data.count
        } catch {
            self.handle = nil
        }
    }

    private static func line(category: String, message: String, now: Date) -> String {
        let oneLine = message
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return "\(lineTime(now)) | \(category) | \(oneLine)\n"
    }

    private static func removeOldFiles(in directory: URL) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return }
        // The names carry the time of the launch, so sorting by name sorts by age.
        let recordings = names.filter { $0.hasPrefix(filePrefix) && $0.hasSuffix(fileSuffix) }.sorted()
        for name in recordings.dropLast(keptFileCount) {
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
