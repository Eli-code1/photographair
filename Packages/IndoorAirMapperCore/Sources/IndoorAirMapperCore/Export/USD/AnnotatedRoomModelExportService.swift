import Foundation

/// Writes one .usdz per room that holds the room and what was marked in it. Nothing else is
/// written: no ZIP of data files, no JSON, no photos.
///
/// A room is left out only when there is nothing to draw: no usable scan and nothing placed. A
/// room whose model file from RoomPlan is missing is still written, because the room is drawn
/// from the stored geometry.
public struct AnnotatedRoomModelExportService: RoomModelExporting {
    static let stagingFolderPrefix = "IndoorAirMapperAnnotatedModels-"
    static let sceneFileName = "room.usda"
    static let job = RoomModelExportJob(stagingFolderPrefix: stagingFolderPrefix, folderSuffix: "-3D-annotated", fileSuffix: "-annotated", title: "Annotated model export")

    private let store: any ProjectStoring
    private let outputDirectory: URL
    private let appVersion: String
    private let now: @Sendable () -> Date
    /// Where the private staging folder goes. The temporary directory in the app; a test gives its own folder, so
    /// tests running side by side never see each other's staging folders.
    var stagingRoot = FileManager.default.temporaryDirectory

    /// `now` is the clock. Tests set it to make an export old.
    public init(store: any ProjectStoring, outputDirectory: URL, appVersion: String, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.outputDirectory = outputDirectory
        self.appVersion = appVersion
        self.now = now
    }

    /// Task 133: what the file draws for a room, in the scan's frame: the annotations as every reader that puts them with
    /// the moved model takes them, and the model moved there. The saved files are only read.
    static func contents(store: any ProjectStoring, projectID: UUID, roomID: UUID) async throws -> (RoomAnnotations, RoomGeometry?) {
        let annotations = try await store.loadAnnotationsInTheScanFrame(projectID: projectID, roomID: roomID)
        let geometry = try await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
        return (annotations, geometry)
    }

    public func exportModels(projectID: UUID) async throws -> RoomModelExportResult {
        let store = self.store
        let appVersion = self.appVersion
        let started = now()
        // Whole seconds, matching the precision of every other date the app exports.
        let exportedAt = Date(timeIntervalSince1970: started.timeIntervalSince1970.rounded(.down))
        return try await RoomModelExportDriver.export(projectID: projectID, store: store, outputDirectory: outputDirectory, job: Self.job, stagingRoot: stagingRoot, now: started) { room in
            let annotations: RoomAnnotations
            let geometry: RoomGeometry?
            let log: OpeningStateLog
            do {
                // Task 133: the samplers and vents are in the scan's frame, so the model is drawn there too, and a file
                // from before with hand-placed positions on the model's numbers is read as it is saved from now on.
                let contents = try await Self.contents(store: store, projectID: projectID, roomID: room.id)
                annotations = contents.0
                geometry = contents.1
                // A store without a log (a test double) has no states of its own to add.
                log = try await OpeningStateLogStorage.logStore(for: store)?.loadOpeningStateLog(projectID: projectID, roomID: room.id) ?? OpeningStateLog(roomID: room.id)
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public) could not be read: \(String(describing: error), privacy: .public)")
                throw RoomModelExportError.copyFailed(roomName: room.name)
            }
            let openings = RoomOpenings(room: room, geometry: geometry, annotations: annotations, log: log)
            let scene = AnnotatedRoomSceneBuilder.scene(room: room, geometry: geometry, annotations: annotations, openings: openings, appVersion: appVersion, exportedAt: exportedAt)
            // Asked of the finished scene, so a room whose whole geometry is unusable counts as empty.
            guard !scene.children.isEmpty else { return nil }
            do {
                let entry = USDZArchiveWriter.Entry(path: Self.sceneFileName, contents: Data(USDAWriter.text(for: scene).utf8))
                return try USDZArchiveWriter.archive(entries: [entry], modificationDate: exportedAt)
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): annotated model could not be written: \(String(describing: error), privacy: .public)")
                throw RoomModelExportError.copyFailed(roomName: room.name)
            }
        }
    }
}
