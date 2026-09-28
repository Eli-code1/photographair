import Foundation

/// How hard a file is pushed to storage before it replaces the old one.
///
/// fsync hands the data to the drive, and the drive may still hold it in its own cache when the
/// power goes. F_FULLFSYNC makes the drive write its cache out too. That is slow, so it is kept
/// for the small files whose loss would cost the user work. This is the one place that says
/// which file is which, and it goes by the kind of file, not by its size.
enum FileDurability: Equatable, Sendable {
    /// F_FULLFSYNC.
    case full
    /// fsync. For files that are large or can be made again: the 3D file of the room, photos,
    /// the RoomPlan data, and what the app works out from other files, such as the airflow
    /// estimate.
    case plain

    /// What the user entered, and what cannot be made again without the room: the changes of
    /// doors and windows, the result of the check of the scan, and the room model as this app
    /// reads it, whose loss costs a rescan.
    static let fullyFlushedFileNames: Set<String> = [
        "project.json", "room.json", "annotations.json", OpeningStateLog.fileName, RoomArtifact.scanAlignment.fileName,
        "room-geometry.json",
    ]

    static func of(fileNamed name: String) -> FileDurability {
        fullyFlushedFileNames.contains(name) ? .full : .plain
    }

    /// Errors of F_FULLFSYNC that say the volume cannot do it, not that the write failed.
    static let notSupportedErrors: Set<Int32> = [ENOTSUP, EOPNOTSUPP, ENOTTY, EINVAL]

    /// A volume that cannot do F_FULLFSYNC gets fsync, and the save goes on. Any other error
    /// fails the save: the data may not be on the drive.
    func flush(_ descriptor: Int32, with sync: FileSyncCalls) throws {
        if self == .full {
            let result = sync.fullSync(descriptor)
            if result == 0 { return }
            guard Self.notSupportedErrors.contains(result) else { throw FileSyncError(code: result) }
            AppLog.persistence.info("The volume does not support F_FULLFSYNC (error \(result, privacy: .public)), fsync is used")
        }
        let result = sync.plainSync(descriptor)
        guard result == 0 else { throw FileSyncError(code: result) }
    }
}

struct FileSyncError: Error, Equatable {
    /// The errno of the call that failed.
    var code: Int32
}

/// The two calls of the system that push a file to storage. Each takes a file descriptor and
/// gives 0, or the errno of the failure. Tests put their own in place.
struct FileSyncCalls: Sendable {
    var fullSync: @Sendable (Int32) -> Int32
    var plainSync: @Sendable (Int32) -> Int32

    static let system = FileSyncCalls(
        fullSync: { fcntl($0, F_FULLFSYNC) == -1 ? errno : 0 },
        plainSync: { fsync($0) == -1 ? errno : 0 }
    )
}
