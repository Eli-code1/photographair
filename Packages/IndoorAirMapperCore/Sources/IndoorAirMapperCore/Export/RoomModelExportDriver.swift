import Foundation

/// What differs between the two 3D exports, apart from how the file of one room is made.
struct RoomModelExportJob: Sendable {
    /// Prefix of the private folder under the temporary directory that the files are built in.
    var stagingFolderPrefix: String
    /// Added to the archive name of the project, for the folder the user sees.
    var folderSuffix: String
    /// Added to the name of every file, before the extension.
    var fileSuffix: String
    /// For the log only.
    var title: String
}

/// The part that both 3D exports share: read the project, name the files, build them in a
/// private folder, and put that folder in place only when every file is complete.
///
/// A failed export therefore never leaves half a set behind. The project itself is only read.
enum RoomModelExportDriver {
    static let fileExtension = "usdz"

    /// `makeFile` gives the bytes of the file of one room, nil when the room has nothing to
    /// export, and throws `RoomModelExportError` when the room could not be read.
    static func export(
        projectID: UUID,
        store: any ProjectStoring,
        outputDirectory: URL,
        job: RoomModelExportJob,
        now: Date,
        makeFile: (RoomRecord) async throws -> Data?
    ) async throws -> RoomModelExportResult {
        RoomModelExportFolder.removeExports(olderThan: RoomModelExportFolder.keepSeconds, in: outputDirectory, now: now)

        let project: Project
        let rooms: [RoomRecord]
        do {
            project = try await store.loadProject(id: projectID)
            rooms = try await store.roomSummaries(projectID: projectID).map(\.room)
        } catch {
            AppLog.export.error("\(job.title, privacy: .public) could not read project: \(String(describing: error), privacy: .public)")
            throw RoomModelExportError.projectUnreadable
        }

        let archiveBaseName = ExportNaming.archiveBaseName(projectName: project.name)
        let projectPart = String(archiveBaseName.dropFirst(ExportNaming.archivePrefix.count))
        let roomParts = ExportNaming.roomFolderNames(for: rooms)
        let folderName = archiveBaseName + job.folderSuffix

        let staging = FileManager.default.temporaryDirectory.appendingPathComponent(job.stagingFolderPrefix + UUID().uuidString, isDirectory: true)
        let stagedFolder = staging.appendingPathComponent(folderName, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        var staged: [(room: RoomRecord, fileName: String, bytes: Int)] = []
        var roomsWithoutModel: [String] = []
        for room in rooms {
            guard let data = try await makeFile(room) else {
                roomsWithoutModel.append(room.name)
                continue
            }
            let roomPart = roomParts[room.id] ?? ExportNaming.fallbackRoomFolder
            let fileName = "\(projectPart)-\(roomPart)\(job.fileSuffix).\(fileExtension)"
            do {
                try FileManager.default.createDirectory(at: stagedFolder, withIntermediateDirectories: true)
                try data.write(to: stagedFolder.appendingPathComponent(fileName))
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): file could not be staged: \(String(describing: error), privacy: .public)")
                throw RoomModelExportError.copyFailed(roomName: room.name)
            }
            staged.append((room, fileName, data.count))
        }

        guard !staged.isEmpty else {
            throw RoomModelExportError.noModels(roomCount: rooms.count)
        }

        let folder = try RoomModelExportFolder.publish(stagedFolder, named: folderName, into: outputDirectory, now: now, failureRoomName: staged[0].room.name)
        AppLog.export.info("\(job.title, privacy: .public): \(staged.count, privacy: .public) files, \(roomsWithoutModel.count, privacy: .public) rooms without one")
        return RoomModelExportResult(
            folderURL: folder,
            files: staged.map {
                RoomModelFile(roomID: $0.room.id, roomName: $0.room.name, fileName: $0.fileName, url: folder.appendingPathComponent($0.fileName), bytes: $0.bytes)
            },
            roomsWithoutModel: roomsWithoutModel
        )
    }
}

/// Where finished exports lie, and for how long.
///
/// Every export gets a folder of its own, `<seconds>-<UUID>/<name the user sees>/`. The share
/// sheet closes as soon as a receiver is picked, and the files are read after that, sometimes
/// for a long time. An export that put its files in the place of an earlier one would take
/// them away while they are being sent.
enum RoomModelExportFolder {
    /// Long enough for any transfer, short enough that old models do not pile up.
    static let keepSeconds: TimeInterval = 24 * 60 * 60

    static func publish(_ stagedFolder: URL, named folderName: String, into outputDirectory: URL, now: Date, failureRoomName: String) throws -> URL {
        let own = outputDirectory.appendingPathComponent(ownFolderName(at: now), isDirectory: true)
        let destination = own.appendingPathComponent(folderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: stagedFolder, to: destination)
        } catch {
            AppLog.export.error("Moving the room models into the output folder failed: \(String(describing: error), privacy: .public)")
            try? FileManager.default.removeItem(at: own)
            throw RoomModelExportError.copyFailed(roomName: failureRoomName)
        }
        return destination
    }

    /// Removes the folders of exports that started more than `age` seconds before `now`. The age
    /// is read from the name of the folder, not from the file system, so copying or touching a
    /// folder does not make it young again. Anything in `outputDirectory` that does not have the
    /// name of an export folder is left alone.
    static func removeExports(olderThan age: TimeInterval, in outputDirectory: URL, now: Date) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: outputDirectory.path) else { return }
        for name in names {
            guard let started = startOfExport(inFolderNamed: name), now.timeIntervalSince(started) > age else { continue }
            do {
                try FileManager.default.removeItem(at: outputDirectory.appendingPathComponent(name, isDirectory: true))
            } catch {
                AppLog.export.error("An old export folder could not be removed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    static func ownFolderName(at date: Date) -> String {
        "\(Int(date.timeIntervalSince1970.rounded(.down)))-\(UUID().uuidString)"
    }

    /// Nil for every name that is not exactly whole seconds, a hyphen, and a UUID.
    static func startOfExport(inFolderNamed name: String) -> Date? {
        guard let hyphen = name.firstIndex(of: "-") else { return nil }
        let seconds = name[..<hyphen]
        let identifier = name[name.index(after: hyphen)...]
        guard !seconds.isEmpty, seconds.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = TimeInterval(seconds),
              UUID(uuidString: String(identifier)) != nil
        else { return nil }
        return Date(timeIntervalSince1970: value)
    }
}
