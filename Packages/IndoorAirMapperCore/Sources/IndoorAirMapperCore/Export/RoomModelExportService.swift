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
            return "The project could not be read. \(Self.stillSaved) Try again."
        case .noModels(let roomCount):
            let rooms = roomCount == 1 ? "The room in this project has" : "The rooms in this project have"
            return "\(rooms) no 3D model yet. Scan a room with this iPad to get its model. \(Self.stillSaved)"
        case .copyFailed(let roomName):
            return "The 3D model of \(roomName) could not be copied. \(Self.stillSaved) Try again."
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
    public static let explanation = "One .usdz file per room with the shape of the room only, "
        + "without samplers, vents, pictures, notes, or data files."

    public static let annotatedButtonTitle = "Export 3D Models With Samplers and Vents"
    public static let annotatedExplanation = "One .usdz file per room with the room and its samplers, vents, "
        + "reference points, and measurements at their recorded positions; "
        + "the shapes of samplers and furniture are illustrations."

    /// "2 room models. No model yet: Hallway, Office"
    public static func summary(fileCount: Int, roomsWithoutModel: [String]) -> String {
        let count = ProjectCardFormatter.counted(fileCount, "room model", "room models")
        guard !roomsWithoutModel.isEmpty else { return count }
        return "\(count). No model yet: \(roomsWithoutModel.joined(separator: ", "))"
    }
}

/// Copies the room models of a project out as plain .usdz files (the file RoomPlan wrote for
/// each scan, byte for byte). Nothing else is written: no ZIP, no JSON, no photos.
public struct RoomModelExportService: RoomModelExporting {
    static let stagingFolderPrefix = "IndoorAirMapperModels-"
    static let job = RoomModelExportJob(stagingFolderPrefix: stagingFolderPrefix, folderSuffix: "-3D-models", fileSuffix: "", title: "Model export")

    private let store: any ProjectStoring
    private let outputDirectory: URL
    private let now: @Sendable () -> Date
    /// Where the private staging folder goes. The temporary directory in the app; a test gives its own folder, so
    /// tests running side by side never see each other's staging folders.
    var stagingRoot = FileManager.default.temporaryDirectory

    /// `now` is the clock. Tests set it to make an export old.
    public init(store: any ProjectStoring, outputDirectory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.outputDirectory = outputDirectory
        self.now = now
    }

    public func exportModels(projectID: UUID) async throws -> RoomModelExportResult {
        let store = self.store
        return try await RoomModelExportDriver.export(projectID: projectID, store: store, outputDirectory: outputDirectory, job: Self.job, stagingRoot: stagingRoot, now: now()) { room in
            guard let source = await store.artifactURL(.usdz, projectID: projectID, roomID: room.id) else { return nil }
            // A plain read, not a memory map: the app may replace the file while this runs, and a
            // plain read gets a complete old or new file or fails.
            guard let data = try? Data(contentsOf: source, options: []) else {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): room.usdz could not be read")
                throw RoomModelExportError.copyFailed(roomName: room.name)
            }
            // An empty file is not a model. RoomPlan can leave one behind when its export fails.
            return data.isEmpty ? nil : data
        }
    }
}
