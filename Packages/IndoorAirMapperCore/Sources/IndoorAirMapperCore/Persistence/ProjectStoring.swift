import Foundation

/// Opaque files kept in a room folder next to the app's own JSON.
public enum RoomArtifact: String, Sendable, CaseIterable {
    case capturedRoom, capturedRoomData, usdz, worldMap, hvacCandidates
    /// Result of the check that the room model lines up with positions from the camera.
    case scanAlignment
    /// Task 53: what is known about the world map of the room (`WorldMapRecord`).
    case worldMapRecord
    /// Task 66: the outlines tapped as vents during the scan (`HVACScanMarksDocument`).
    case scanMarks
    /// Task 129: the measured points of level surfaces at the end of the scan (`LevelPointsFile`).
    case levelPoints

    public var fileName: String {
        switch self {
        case .capturedRoom: return "captured-room.json"
        case .capturedRoomData: return "captured-room-data.json"
        case .usdz: return "room.usdz"
        case .worldMap: return "world-map.arworldmap"
        case .hvacCandidates: return "hvac-candidates.json"
        case .scanAlignment: return "scan-alignment.json"
        case .worldMapRecord: return "world-map.json"
        case .scanMarks: return "hvac-scan-marks.json"
        case .levelPoints: return "level-points.json"
        }
    }
}

/// Everything the app saves goes through this protocol, so views and view models can be tested
/// with `InMemoryProjectStore` and the app can use the disk-backed store (spec §85, §86).
public protocol ProjectStoring: Sendable {
    /// Newest first. Corrupt projects are skipped and logged, never thrown.
    func listProjects() async throws -> [ProjectSummary]
    /// Audit STORE-7: the same list, with how many projects it left out because their file couldn't be read.
    func projectListing() async throws -> ProjectListing
    func createProject(_ draft: ProjectDraft) async throws -> Project
    func loadProject(id: UUID) async throws -> Project
    func saveProject(_ project: Project) async throws
    func deleteProject(id: UUID) async throws

    func createRoom(projectID: UUID, name: String) async throws -> RoomRecord
    func roomSummaries(projectID: UUID) async throws -> [RoomSummary]
    /// Audit STORE-7: the same list, with how many rooms it left out because their room.json couldn't be read.
    func roomListing(projectID: UUID) async throws -> RoomListing
    func loadRoom(projectID: UUID, roomID: UUID) async throws -> RoomRecord
    func saveRoom(_ room: RoomRecord) async throws
    /// Task b109, fix round 1: reads room.json, applies `change` and writes it, in one step of the store, so no other
    /// save of the room can land between the read and the write (the scan's reset, its completion, the location).
    /// Throws `roomNotFound` for a room that is gone, and never makes one. A change can't move the room to another
    /// ID or project. Returns the record before and after; nothing is written when the change changed nothing.
    func updateRoom(projectID: UUID, roomID: UUID, _ change: @escaping @Sendable (inout RoomRecord) -> Void) async throws -> RoomRecordUpdate
    /// Task 90, review item 3: a change that is the iPad's own bookkeeping, not something the person recorded (the
    /// room's place name from Apple Maps). One step like `updateRoom`, but room.json keeps its modification date, and
    /// a store that marks writes while sending is off (`ForwardingProjectStore`) doesn't mark it, so a room that
    /// already went to the lab never looks recorded while sending was off.
    func updateRoomBookkeeping(projectID: UUID, roomID: UUID, _ change: @escaping @Sendable (inout RoomRecord) -> Void) async throws -> RoomRecordUpdate
    func deleteRoom(projectID: UUID, roomID: UUID) async throws

    /// Returns empty annotations if the file does not exist yet.
    func loadAnnotations(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations
    func saveAnnotations(_ annotations: RoomAnnotations, projectID: UUID) async throws

    func loadGeometry(projectID: UUID, roomID: UUID) async throws -> RoomGeometry?
    func saveGeometry(_ geometry: RoomGeometry, projectID: UUID, roomID: UUID) async throws
    /// Geometry that does not exist is not an error.
    func deleteGeometry(projectID: UUID, roomID: UUID) async throws

    /// Returns the default document if missing.
    func loadAirflow(projectID: UUID, roomID: UUID) async throws -> AirflowDocument
    func saveAirflow(_ document: AirflowDocument, projectID: UUID) async throws

    func saveArtifact(_ data: Data, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws
    func importArtifact(from sourceURL: URL, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws
    /// A file that does not exist is not an error.
    func deleteArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws
    /// Nil if the file does not exist.
    func artifactURL(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> URL?
    /// Task b119: the bytes of the file, nil if it does not exist. Read from `artifactURL` by default.
    func loadArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> Data?

    /// Returns the relative path, for example "photos/001.heic".
    func savePhoto(_ data: Data, fileExtension: String, projectID: UUID, roomID: UUID) async throws -> String
    func deletePhoto(relativePath: String, projectID: UUID, roomID: UUID) async throws
    func fileURL(relativePath: String, projectID: UUID, roomID: UUID) async -> URL?

    func saveTrainingSample(image: Data, fileExtension: String, metadata: HVACTrainingSample, projectID: UUID, roomID: UUID) async throws

    /// A JPEG of what the camera saw around an HVAC candidate, in candidate-thumbnails/<uuid>.jpg.
    /// These are camera images of the room: they stay on the iPad, are never exported, and are
    /// never logged. Replaces an existing thumbnail of the same candidate.
    func saveCandidateThumbnail(_ data: Data, candidateID: UUID, projectID: UUID, roomID: UUID) async throws
    /// Nil if there is none, or the store has no files (the in-memory store).
    func candidateThumbnailURL(candidateID: UUID, projectID: UUID, roomID: UUID) async -> URL?
    /// Task b119: the bytes of the thumbnail, nil if there is none. Read from `candidateThumbnailURL` by default.
    func loadCandidateThumbnail(candidateID: UUID, projectID: UUID, roomID: UUID) async -> Data?
    /// Deletes every candidate thumbnail of the room except those in `keeping`. Touches nothing
    /// outside candidate-thumbnails/.
    func deleteCandidateThumbnails(projectID: UUID, roomID: UUID, keeping: Set<UUID>) async throws
    /// Nil for stores with no disk backing.
    func roomDirectoryURL(projectID: UUID, roomID: UUID) async -> URL?
    /// Task b85a: the project's own folder, where project.json is. Nil for stores with no disk backing
    /// (the default), or when the project is not there.
    func projectDirectoryURL(projectID: UUID) async -> URL?

    // Task 91 (audit H1): the scan of a room set aside while a new capture runs (`PreviousScanHold`). On disk the files
    // are renamed into a hidden folder of the room (`SetAsideScanFiles`), so they need no memory and no extra space and
    // survive the app ending; exports and sending skip hidden folders.

    /// Moves the room model, the scan's files (`SetAsideScanFiles.artifacts`), the candidate pictures and the photos at
    /// `photos` aside, with `record` (a `SetAsideScan`). Throws when a scan is already set aside.
    func setAsideScan(photos: [String], record: Data, projectID: UUID, roomID: UUID) async throws
    /// The record of the scan set aside, nil when none is.
    func setAsideScanRecord(projectID: UUID, roomID: UUID) async -> Data?
    /// Moves what was set aside back into the room. While anything of the scan is still set aside, the room's own scan
    /// files (what a capture that saved nothing wrote) go first; once everything is back, it changes nothing. The
    /// record stays until `dropSetAsideScan`, so a put back that stops half way can be done again.
    func putBackSetAsideScan(projectID: UUID, roomID: UUID) async throws
    /// Deletes what is set aside, with its record.
    func dropSetAsideScan(projectID: UUID, roomID: UUID) async throws
}

/// Task 91: what a room's set-aside scan holds and where.
public enum SetAsideScanFiles {
    /// Inside the room folder. Hidden: the export's copy and the sending's lists skip names that start with a dot.
    public static let folder = ".previous-scan"
    public static let record = "set-aside.json"
    /// Every file a scan writes in its own coordinate frame, the scan marks with them. The room model and the candidate
    /// pictures go too.
    public static let artifacts: [RoomArtifact] = [
        .capturedRoom, .capturedRoomData, .usdz, .scanAlignment, .hvacCandidates, .worldMap, .worldMapRecord, .scanMarks,
        .levelPoints,
    ]
}

public extension ProjectStoring {
    func projectDirectoryURL(projectID: UUID) async -> URL? { nil }

    /// A store without files has no dates to keep.
    func updateRoomBookkeeping(projectID: UUID, roomID: UUID, _ change: @escaping @Sendable (inout RoomRecord) -> Void) async throws -> RoomRecordUpdate {
        try await updateRoom(projectID: projectID, roomID: roomID, change)
    }

    func loadArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> Data? {
        guard let url = await artifactURL(kind, projectID: projectID, roomID: roomID) else { return nil }
        return try? Data(contentsOf: url)
    }

    func loadCandidateThumbnail(candidateID: UUID, projectID: UUID, roomID: UUID) async -> Data? {
        guard let url = await candidateThumbnailURL(candidateID: candidateID, projectID: projectID, roomID: roomID) else { return nil }
        return try? Data(contentsOf: url)
    }
}

/// A store that wraps another store and forwards to it (the app's sync watcher is one). Rules that look
/// for a capability of the store, such as the change log or the vent answer log, look through wrappers
/// with `ProjectStoreUnwrapping.innermost` instead of casting the wrapper itself (seen 2026-10-15: the
/// wrapper hid both logs, and the Changes page lost its Add button).
public protocol ProjectStoreWrapping {
    var wrappedProjectStore: any ProjectStoring { get }
}

public enum ProjectStoreUnwrapping {
    /// The store under every wrapper, or the store itself.
    public static func innermost(_ store: any ProjectStoring) -> any ProjectStoring {
        var current = store
        var depth = 0
        while let wrapper = current as? any ProjectStoreWrapping, depth < 8 {
            current = wrapper.wrappedProjectStore
            depth += 1
        }
        return current
    }
}

/// Audit STORE-7: a list of projects, and how many were left out because their file couldn't be read (damaged, or saved
/// by a newer build). The files of those stay on the iPad untouched.
public struct ProjectListing: Equatable, Sendable {
    public var projects: [ProjectSummary]
    public var unreadable: Int

    public init(projects: [ProjectSummary], unreadable: Int) {
        self.projects = projects
        self.unreadable = unreadable
    }
}

/// Audit STORE-7: a project's rooms, and how many were left out because their room.json couldn't be read.
public struct RoomListing: Equatable, Sendable {
    public var rooms: [RoomSummary]
    public var unreadable: Int

    public init(rooms: [RoomSummary], unreadable: Int) {
        self.rooms = rooms
        self.unreadable = unreadable
    }
}

extension ProjectStoring {
    /// A store that can't fail to read an item (the stand-ins) leaves nothing out.
    public func projectListing() async throws -> ProjectListing {
        ProjectListing(projects: try await listProjects(), unreadable: 0)
    }

    public func roomListing(projectID: UUID) async throws -> RoomListing {
        RoomListing(rooms: try await roomSummaries(projectID: projectID), unreadable: 0)
    }
}
