import Foundation

/// Owns only files inside the camera-only scanner's local folder.
public enum LocalScanFiles {
    /// Complete protection on the iPad. A Mac (the package's tests, the Studio) refuses that class with error 513, so
    /// it writes atomically there.
    #if os(iOS)
    static let writing: Data.WritingOptions = [.atomic, .completeFileProtection]
    #else
    static let writing: Data.WritingOptions = [.atomic]
    #endif

    public static func saveCapture(_ data: Data, under root: URL, stamp: String) throws -> URL {
        let fm = FileManager.default
        let scans = root.appendingPathComponent("scans", isDirectory: true)
        try fm.createDirectory(at: scans, withIntermediateDirectories: true)
        var dir = scans.appendingPathComponent(stamp, isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        } catch CocoaError.fileWriteFileExists {
            // Two saves in one second must never pair a new capture with an older result.
            dir = scans.appendingPathComponent(stamp + "-" + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        }
        let capture = dir.appendingPathComponent("capture.json")
        do {
            try data.write(to: capture, options: writing)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
        let last = root.appendingPathComponent("last-capture.json")
        try? fm.removeItem(at: last)
        if (try? fm.linkItem(at: capture, to: last)) == nil {
            try? data.write(to: last, options: writing)
        }
        return dir
    }

    public static func saveResult<T: Encodable>(_ result: T, in directory: URL) throws {
        let data = try JSONEncoder().encode(result)
        try data.write(to: directory.appendingPathComponent("result.json"), options: writing)
    }
}
