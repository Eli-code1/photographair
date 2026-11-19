import Foundation

/// Task b110, fix round 1 (review I1): each picture's SHA-256, kept with the file's size and change date, so the look
/// ahead hashes a picture again only when it changed and a room with nothing new costs one listing of its folders. In
/// memory, for the launch.
public final class PictureHashCache: @unchecked Sendable {
    /// What says a file is still the one that was hashed.
    public struct Stamp: Equatable, Sendable {
        let size: Int
        let modified: Date
    }

    private let lock = NSLock()
    private var known: [String: (stamp: Stamp, sha256: String)] = [:]
    private var hashed: [String] = []

    public init() {}

    /// Read from the file system each time (a URL's resource values are cached on the URL and would miss a change).
    public func stamp(of url: URL) -> Stamp? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue, let modified = attributes[.modificationDate] as? Date else { return nil }
        return Stamp(size: size, modified: modified)
    }

    /// The file's hash, read again only when its size or change date differ from the last time.
    public func hash(of url: URL) -> String? {
        guard let stamp = stamp(of: url) else { return nil }
        if let entry = lock.withLock({ known[url.path] }), entry.stamp == stamp { return entry.sha256 }
        guard let sha = try? SyncManifest.sha256(ofFileAt: url) else { return nil }
        lock.withLock {
            known[url.path] = (stamp, sha)
            hashed.append(url.path)
        }
        return sha
    }

    /// The files hashed (not taken from the cache), for the tests.
    public var hashedPaths: [String] { lock.withLock { hashed } }

    public func forgetWhatWasHashed() {
        lock.withLock { hashed.removeAll() }
    }
}
