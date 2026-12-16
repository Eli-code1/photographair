import Foundation

/// Moves the camera-only test's saved scans from an old folder to a new one. Each scan moves whole; one whose name is
/// already in the new folder stays where it was, so nothing is overwritten and nothing is deleted.
public enum LocalScanFolderMove {
    /// Returns how many scans moved.
    @discardableResult
    public static func move(from old: URL, to new: URL, fileManager fm: FileManager = .default) -> Int {
        guard let items = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) else { return 0 }
        try? fm.createDirectory(at: new, withIntermediateDirectories: true)
        var moved = 0
        for item in items {
            let target = new.appendingPathComponent(item.lastPathComponent, isDirectory: true)
            guard !fm.fileExists(atPath: target.path) else { continue }
            if (try? fm.moveItem(at: item, to: target)) != nil { moved += 1 }
        }
        return moved
    }
}
