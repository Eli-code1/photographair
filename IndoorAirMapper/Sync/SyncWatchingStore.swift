import Foundation
import IndoorAirMapperCore

/// Task 81: the store every screen writes to, with one addition: after every write it tells the sync
/// engine that a room changed. Nothing in scanning or the room screens changes for this; the
/// scan's result reaches the engine through `saveRoom` and `saveArtifact` like any other save.
final class SyncWatchingStore: ProjectStoring, Sendable {
    private let inner: any ProjectStoring
    private let onChange: @Sendable () -> Void

    init(_ inner: any ProjectStoring, onChange: @escaping @Sendable () -> Void) {
        self.inner = inner
        self.onChange = onChange
    }

    private func changed<T>(_ value: T) -> T {
        onChange()
        return value
    }

    func listProjects() async throws -> [ProjectSummary] { try await inner.listProjects() }
    func createProject(_ draft: ProjectDraft) async throws -> Project { changed(try await inner.createProject(draft)) }
    func loadProject(id: UUID) async throws -> Project { try await inner.loadProject(id: id) }
    func saveProject(_ project: Project) async throws { changed(try await inner.saveProject(project)) }
    func deleteProject(id: UUID) async throws { changed(try await inner.deleteProject(id: id)) }

    func createRoom(projectID: UUID, name: String) async throws -> RoomRecord { changed(try await inner.createRoom(projectID: projectID, name: name)) }
    func roomSummaries(projectID: UUID) async throws -> [RoomSummary] { try await inner.roomSummaries(projectID: projectID) }
    func loadRoom(projectID: UUID, roomID: UUID) async throws -> RoomRecord { try await inner.loadRoom(projectID: projectID, roomID: roomID) }
    func saveRoom(_ room: RoomRecord) async throws { changed(try await inner.saveRoom(room)) }
    func deleteRoom(projectID: UUID, roomID: UUID) async throws { changed(try await inner.deleteRoom(projectID: projectID, roomID: roomID)) }

    func loadAnnotations(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations { try await inner.loadAnnotations(projectID: projectID, roomID: roomID) }
    func saveAnnotations(_ annotations: RoomAnnotations, projectID: UUID) async throws { changed(try await inner.saveAnnotations(annotations, projectID: projectID)) }

    func loadGeometry(projectID: UUID, roomID: UUID) async throws -> RoomGeometry? { try await inner.loadGeometry(projectID: projectID, roomID: roomID) }
    func saveGeometry(_ geometry: RoomGeometry, projectID: UUID, roomID: UUID) async throws { changed(try await inner.saveGeometry(geometry, projectID: projectID, roomID: roomID)) }
    func deleteGeometry(projectID: UUID, roomID: UUID) async throws { changed(try await inner.deleteGeometry(projectID: projectID, roomID: roomID)) }

    func loadAirflow(projectID: UUID, roomID: UUID) async throws -> AirflowDocument { try await inner.loadAirflow(projectID: projectID, roomID: roomID) }
    func saveAirflow(_ document: AirflowDocument, projectID: UUID) async throws { changed(try await inner.saveAirflow(document, projectID: projectID)) }

    func saveArtifact(_ data: Data, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        changed(try await inner.saveArtifact(data, kind: kind, projectID: projectID, roomID: roomID))
    }
    func importArtifact(from sourceURL: URL, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        changed(try await inner.importArtifact(from: sourceURL, kind: kind, projectID: projectID, roomID: roomID))
    }
    func deleteArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws { changed(try await inner.deleteArtifact(kind, projectID: projectID, roomID: roomID)) }
    func artifactURL(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> URL? { await inner.artifactURL(kind, projectID: projectID, roomID: roomID) }

    func savePhoto(_ data: Data, fileExtension: String, projectID: UUID, roomID: UUID) async throws -> String {
        changed(try await inner.savePhoto(data, fileExtension: fileExtension, projectID: projectID, roomID: roomID))
    }
    func deletePhoto(relativePath: String, projectID: UUID, roomID: UUID) async throws { changed(try await inner.deletePhoto(relativePath: relativePath, projectID: projectID, roomID: roomID)) }
    func fileURL(relativePath: String, projectID: UUID, roomID: UUID) async -> URL? { await inner.fileURL(relativePath: relativePath, projectID: projectID, roomID: roomID) }

    func saveTrainingSample(image: Data, fileExtension: String, metadata: HVACTrainingSample, projectID: UUID, roomID: UUID) async throws {
        try await inner.saveTrainingSample(image: image, fileExtension: fileExtension, metadata: metadata, projectID: projectID, roomID: roomID)
    }

    func saveCandidateThumbnail(_ data: Data, candidateID: UUID, projectID: UUID, roomID: UUID) async throws {
        try await inner.saveCandidateThumbnail(data, candidateID: candidateID, projectID: projectID, roomID: roomID)
    }
    func candidateThumbnailURL(candidateID: UUID, projectID: UUID, roomID: UUID) async -> URL? {
        await inner.candidateThumbnailURL(candidateID: candidateID, projectID: projectID, roomID: roomID)
    }
    func deleteCandidateThumbnails(projectID: UUID, roomID: UUID, keeping: Set<UUID>) async throws {
        try await inner.deleteCandidateThumbnails(projectID: projectID, roomID: roomID, keeping: keeping)
    }
    func roomDirectoryURL(projectID: UUID, roomID: UUID) async -> URL? { await inner.roomDirectoryURL(projectID: projectID, roomID: roomID) }
}

/// Hands a change on to whoever is set later (the engine is made after the store it watches).
final class SyncChangeRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable () -> Void)?

    func set(_ handler: @escaping @Sendable () -> Void) {
        lock.withLock { self.handler = handler }
    }

    func fire() {
        lock.withLock { handler }?()
    }
}
