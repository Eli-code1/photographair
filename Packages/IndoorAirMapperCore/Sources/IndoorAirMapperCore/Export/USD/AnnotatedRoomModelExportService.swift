import Foundation

/// Writes one .usdz per room that holds the room and what was marked in it. Nothing else is
/// written: no ZIP of data files, no JSON, no photos.
///
/// A room is left out only when there is nothing to draw: no scan and nothing placed. A room
/// whose model file from RoomPlan is missing is still written, because the room is drawn from
/// the stored geometry.
///
/// Like the other exports, the files are built in a private folder under the temporary
/// directory and moved into `outputDirectory` only when all of them are complete. The project
/// itself is only read.
public struct AnnotatedRoomModelExportService: RoomModelExporting {
    static let stagingFolderPrefix = "IndoorAirMapperAnnotatedModels-"
    static let folderSuffix = "-3D-annotated"
    static let fileSuffix = "-annotated"
    static let sceneFileName = "room.usda"

    private let store: any ProjectStoring
    private let outputDirectory: URL
    private let appVersion: String

    public init(store: any ProjectStoring, outputDirectory: URL, appVersion: String) {
        self.store = store
        self.outputDirectory = outputDirectory
        self.appVersion = appVersion
    }

    public func exportModels(projectID: UUID) async throws -> RoomModelExportResult {
        // Whole seconds, matching the precision of every other date the app exports.
        let exportedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let project: Project
        let rooms: [RoomRecord]
        do {
            project = try await store.loadProject(id: projectID)
            rooms = try await store.roomSummaries(projectID: projectID).map(\.room)
        } catch {
            AppLog.export.error("Annotated model export could not read project: \(String(describing: error), privacy: .public)")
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
            let annotations: RoomAnnotations
            let geometry: RoomGeometry?
            do {
                annotations = try await store.loadAnnotations(projectID: projectID, roomID: room.id)
                geometry = try await store.loadGeometry(projectID: projectID, roomID: room.id)
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public) could not be read: \(String(describing: error), privacy: .public)")
                throw RoomModelExportError.copyFailed(roomName: room.name)
            }
            guard AnnotatedRoomSceneBuilder.hasContent(geometry: geometry, annotations: annotations) else {
                roomsWithoutModel.append(room.name)
                continue
            }

            let scene = AnnotatedRoomSceneBuilder.scene(room: room, geometry: geometry, annotations: annotations, appVersion: appVersion, exportedAt: exportedAt)
            let roomPart = roomParts[room.id] ?? ExportNaming.fallbackRoomFolder
            let fileName = "\(projectPart)-\(roomPart)\(Self.fileSuffix).\(RoomModelExportService.fileExtension)"
            let data: Data
            do {
                let entry = USDZArchiveWriter.Entry(path: Self.sceneFileName, contents: Data(USDAWriter.text(for: scene).utf8))
                data = try USDZArchiveWriter.archive(entries: [entry], modificationDate: exportedAt)
                try FileManager.default.createDirectory(at: stagedFolder, withIntermediateDirectories: true)
                try data.write(to: stagedFolder.appendingPathComponent(fileName))
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): annotated model could not be written: \(String(describing: error), privacy: .public)")
                throw RoomModelExportError.copyFailed(roomName: room.name)
            }
            staged.append((room, fileName, data.count))
        }

        guard !staged.isEmpty else {
            throw RoomModelExportError.noModels(roomCount: rooms.count)
        }

        let folder = try RoomModelExportFolder.publish(stagedFolder, named: folderName, into: outputDirectory, failureRoomName: staged[0].room.name)
        AppLog.export.info("Exported \(staged.count, privacy: .public) annotated room models, \(roomsWithoutModel.count, privacy: .public) rooms with nothing to draw")
        return RoomModelExportResult(
            folderURL: folder,
            files: staged.map {
                RoomModelFile(roomID: $0.room.id, roomName: $0.room.name, fileName: $0.fileName, url: folder.appendingPathComponent($0.fileName), bytes: $0.bytes)
            },
            roomsWithoutModel: roomsWithoutModel
        )
    }
}
