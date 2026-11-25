import Foundation

/// Audit STORE-10: what exports leave behind, cleaned at launch. An export cut short (the app closed during it) left
/// its staging copy of the whole project in tmp, and finished exports were removed only by the next export.
public enum ExportLeftovers {
    /// The staging folders of the export features, all made in tmp and removed when the export ends.
    static let stagingPrefixes = [
        ExportService.stagingFolderPrefix, RoomModelExportService.stagingFolderPrefix, AnnotatedRoomModelExportService.stagingFolderPrefix,
    ]

    /// Removes, in `temporaryDirectory`, the export staging folders made before `launchedAt` (review of task 93, F1:
    /// the sweep runs in the background, so an export started after the launch may be writing into a newer one), and,
    /// in each output folder, the finished exports older than a day (`RoomModelExportFolder.keepSeconds`).
    public static func sweep(temporaryDirectory: URL, outputDirectories: [URL], now: Date, launchedAt: Date) {
        let fileManager = FileManager.default
        if let names = try? fileManager.contentsOfDirectory(atPath: temporaryDirectory.path) {
            for name in names where stagingPrefixes.contains(where: { name.hasPrefix($0) }) {
                let url = temporaryDirectory.appendingPathComponent(name)
                let made = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                guard let made, made < launchedAt else { continue }
                do {
                    try fileManager.removeItem(at: url)
                    AppLog.record("export", "removed a staging folder left by an export cut short name=\(name)")
                } catch {
                    AppLog.record("export", "staging folder not removed name=\(name): \(error.localizedDescription)")
                }
            }
        }
        for directory in outputDirectories {
            RoomModelExportFolder.removeExports(olderThan: RoomModelExportFolder.keepSeconds, in: directory, now: now)
        }
    }

    /// Review of task 93, F1: the sweep runs once per process, so a scene that comes back (iOS discarded it in the
    /// background) doesn't sweep again while an export runs.
    public struct OncePerProcess: Sendable {
        private var claimed = false
        public init() {}
        public mutating func claim() -> Bool {
            guard !claimed else { return false }
            claimed = true
            return true
        }
    }
}
