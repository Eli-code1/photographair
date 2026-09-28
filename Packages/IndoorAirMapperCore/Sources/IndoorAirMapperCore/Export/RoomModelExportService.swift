import Foundation

/// One room's 3D model, copied out as a plain file.
public struct RoomModelFile: Equatable, Identifiable, Sendable {
    public var roomID: UUID
    public var roomName: String
    /// For example "Engineering214-room-214.usdz". It names the project too, because a file that
    /// was sent on its own has nothing else to say where it came from.
    public var fileName: String
    public var url: URL
    public var bytes: Int

    public var id: UUID { roomID }

    public init(roomID: UUID, roomName: String, fileName: String, url: URL, bytes: Int) {
        self.roomID = roomID
        self.roomName = roomName
        self.fileName = fileName
        self.url = url
        self.bytes = bytes
    }
}

public struct RoomModelExportResult: Equatable, Sendable {
    /// The folder that holds every file, and nothing else.
    public var folderURL: URL
    /// In the display order of the rooms.
    public var files: [RoomModelFile]
    /// Names of the rooms that have no model: never scanned, scanned with the simulated capture,
    /// or the model file could not be written after the scan.
    public var roomsWithoutModel: [String]

    public init(folderURL: URL, files: [RoomModelFile], roomsWithoutModel: [String]) {
        self.folderURL = folderURL
        self.files = files
        self.roomsWithoutModel = roomsWithoutModel
    }
}

public enum RoomModelExportError: Error, Equatable, LocalizedError {
    case projectUnreadable
    case noModels(roomCount: Int)
    case copyFailed(roomName: String)

    private static let stillSaved = "Your project is still saved."

    public var errorDescription: String? {
        switch self {
        case .projectUnreadable:
            return "The project could not be read.\n\n\(Self.stillSaved)\n\nTry again."
        case .noModels(let roomCount):
            let rooms = roomCount == 1 ? "The room in this project has" : "The rooms in this project have"
            return "\(rooms) no 3D model yet.\n\nScan a room with this iPad to get its model.\n\n\(Self.stillSaved)"
        case .copyFailed(let roomName):
            return "The 3D model of a room could not be copied.\n\nRoom: \(roomName)\n\n\(Self.stillSaved)\n\nTry again."
        }
    }
}

public protocol RoomModelExporting: Sendable {
    /// Throws `RoomModelExportError`.
    func exportModels(projectID: UUID) async throws -> RoomModelExportResult
}

/// Text of the "Export 3D Models Only" screen.
public enum RoomModelExportText {
    public static let buttonTitle = "Export 3D Models Only"
    public static let explanation = "One .usdz file per room, and no data files. "
        + "Each file holds the shape of the room only. Samplers, vents, photos, and notes are in the full export."

    public static let annotatedButtonTitle = "Export 3D Models With Samplers and Vents"
    public static let annotatedExplanation = "One .usdz file per room, and no data files. "
        + "Each file holds the room with its samplers, vents, reference points, and measurements at their recorded positions. "
        + "The room is drawn from the scan as flat walls and boxes. The bodies of samplers are illustrations."

    /// "2 room models. No model yet: Hallway, Office"
    public static func summary(fileCount: Int, roomsWithoutModel: [String]) -> String {
        let count = ProjectCardFormatter.counted(fileCount, "room model", "room models")
        guard !roomsWithoutModel.isEmpty else { return count }
        return "\(count). No model yet: \(roomsWithoutModel.joined(separator: ", "))"
    }
}

/// Copies the room models of a project into one folder, as plain .usdz files (the file RoomPlan
/// wrote for each scan, byte for byte). Nothing else is written: no ZIP, no JSON, no photos.
///
/// The files are built in a private folder under the temporary directory and moved into
/// `outputDirectory` only when all of them are complete, so a failed export never leaves half a
/// set behind and never removes the set of an earlier export. The project itself is only read.
public struct RoomModelExportService: RoomModelExporting {
    static let stagingFolderPrefix = "IndoorAirMapperModels-"
    static let folderSuffix = "-3D-models"
    static let fileExtension = "usdz"

    private let store: any ProjectStoring
    private let outputDirectory: URL

    public init(store: any ProjectStoring, outputDirectory: URL) {
        self.store = store
        self.outputDirectory = outputDirectory
    }

    public func exportModels(projectID: UUID) async throws -> RoomModelExportResult {
        let project: Project
        let rooms: [RoomRecord]
        do {
            project = try await store.loadProject(id: projectID)
            rooms = try await store.roomSummaries(projectID: projectID).map(\.room)
        } catch {
            AppLog.export.error("Model export could not read project: \(String(describing: error), privacy: .public)")
            throw RoomModelExportError.projectUnreadable
        }

        let archiveBaseName = ExportNaming.archiveBaseName(projectName: project.name)
        let projectPart = String(archiveBaseName.dropFirst(ExportNaming.archivePrefix.count))
        let roomParts = ExportNaming.roomFolderNames(for: rooms)
        let folderName = archiveBaseName + Self.folderSuffix

        let staging = FileManager.default.temporaryDirectory.appendingPathComponent(Self.stagingFolderPrefix + UUID().uuidString, isDirectory: true)
        let stagedFolder = staging.appendingPathComponent(folderName, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        var staged: [(room: RoomRecord, fileName: String, bytes: Int)] = []
        var roomsWithoutModel: [String] = []
        for room in rooms {
            guard let source = await store.artifactURL(.usdz, projectID: projectID, roomID: room.id) else {
                roomsWithoutModel.append(room.name)
                continue
            }
            // A plain read, not a memory map: the app may replace the file while this runs, and a
            // plain read gets a complete old or new file or fails.
            guard let data = try? Data(contentsOf: source, options: []) else {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): room.usdz could not be read")
                throw RoomModelExportError.copyFailed(roomName: room.name)
            }
            // An empty file is not a model. RoomPlan can leave one behind when its export fails.
            guard !data.isEmpty else {
                roomsWithoutModel.append(room.name)
                continue
            }
            let roomPart = roomParts[room.id] ?? ExportNaming.fallbackRoomFolder
            let fileName = "\(projectPart)-\(roomPart).\(Self.fileExtension)"
            do {
                try FileManager.default.createDirectory(at: stagedFolder, withIntermediateDirectories: true)
                try data.write(to: stagedFolder.appendingPathComponent(fileName))
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): model could not be staged: \(String(describing: error), privacy: .public)")
                throw RoomModelExportError.copyFailed(roomName: room.name)
            }
            staged.append((room, fileName, data.count))
        }

        guard !staged.isEmpty else {
            throw RoomModelExportError.noModels(roomCount: rooms.count)
        }

        let folder = try RoomModelExportFolder.publish(stagedFolder, named: folderName, into: outputDirectory, failureRoomName: staged[0].room.name)
        AppLog.export.info("Exported \(staged.count, privacy: .public) room models, \(roomsWithoutModel.count, privacy: .public) rooms without a model")
        return RoomModelExportResult(
            folderURL: folder,
            files: staged.map {
                RoomModelFile(roomID: $0.room.id, roomName: $0.room.name, fileName: $0.fileName, url: folder.appendingPathComponent($0.fileName), bytes: $0.bytes)
            },
            roomsWithoutModel: roomsWithoutModel
        )
    }

}

/// The last step of both 3D exports.
enum RoomModelExportFolder {
    /// Puts the finished folder in place of the one from an earlier export of the same project.
    /// The earlier folder is removed only now, when the new one is complete.
    static func publish(_ stagedFolder: URL, named folderName: String, into outputDirectory: URL, failureRoomName: String) throws -> URL {
        let destination = outputDirectory.appendingPathComponent(folderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: stagedFolder)
            } else {
                try FileManager.default.moveItem(at: stagedFolder, to: destination)
            }
        } catch {
            AppLog.export.error("Moving the room models into the output folder failed: \(String(describing: error), privacy: .public)")
            throw RoomModelExportError.copyFailed(roomName: failureRoomName)
        }
        return destination
    }
}
