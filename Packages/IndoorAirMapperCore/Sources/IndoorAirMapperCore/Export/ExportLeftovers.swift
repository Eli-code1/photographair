import Foundation

/// Audit STORE-10: what exports leave behind, cleaned at launch. An export cut short (the app closed during it) left
/// its staging copy of the whole project in tmp, and finished exports were removed only by the next export.
public enum ExportLeftovers {
    /// The staging folders of the export features, all made in tmp and removed when the export ends.
    static let stagingPrefixes = [
        ExportService.stagingFolderPrefix, RoomModelExportService.stagingFolderPrefix, AnnotatedRoomModelExportService.stagingFolderPrefix,
    ]

    /// Removes the export staging folders in `temporaryDirectory` (no export runs at launch) and, in each output
    /// folder, the finished exports older than a day (`RoomModelExportFolder.keepSeconds`).
    public static func sweep(temporaryDirectory: URL, outputDirectories: [URL], now: Date) {
        let fileManager = FileManager.default
        if let names = try? fileManager.contentsOfDirectory(atPath: temporaryDirectory.path) {
            for name in names where stagingPrefixes.contains(where: { name.hasPrefix($0) }) {
                do {
                    try fileManager.removeItem(at: temporaryDirectory.appendingPathComponent(name))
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
}
