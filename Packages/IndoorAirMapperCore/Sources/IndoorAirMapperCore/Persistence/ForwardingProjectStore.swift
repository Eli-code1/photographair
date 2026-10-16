import Foundation

/// A store that forwards every call to another store and calls `onWrite` after each write. The app's
/// sync watcher is one; rules that look for a capability of the store look through it with
/// `ProjectStoreUnwrapping.innermost` (see `ProjectStoreWrapping`).
public final class ForwardingProjectStore: ProjectStoring, ProjectStoreWrapping, @unchecked Sendable {
    private let inner: any ProjectStoring
    private let onWrite: @Sendable () -> Void

    public init(_ inner: any ProjectStoring, onWrite: @escaping @Sendable () -> Void = {}) {
        self.inner = inner
        self.onWrite = onWrite
    }

    public var wrappedProjectStore: any ProjectStoring { inner }

    private func changed<T>(_ value: T) -> T {
        onWrite()
        return value
    }

    public func listProjects() async throws -> [ProjectSummary] { try await inner.listProjects() }
    public func createProject(_ draft: ProjectDraft) async throws -> Project { changed(try await inner.createProject(draft)) }
    public func loadProject(id: UUID) async throws -> Project { try await inner.loadProject(id: id) }
    public func saveProject(_ project: Project) async throws { changed(try await inner.saveProject(project)) }
    public func deleteProject(id: UUID) async throws { changed(try await inner.deleteProject(id: id)) }

    public func createRoom(projectID: UUID, name: String) async throws -> RoomRecord { changed(try await inner.createRoom(projectID: projectID, name: name)) }
    public func roomSummaries(projectID: UUID) async throws -> [RoomSummary] { try await inner.roomSummaries(projectID: projectID) }
    public func loadRoom(projectID: UUID, roomID: UUID) async throws -> RoomRecord { try await inner.loadRoom(projectID: projectID, roomID: roomID) }
    public func saveRoom(_ room: RoomRecord) async throws { changed(try await inner.saveRoom(room)) }
    public func deleteRoom(projectID: UUID, roomID: UUID) async throws { changed(try await inner.deleteRoom(projectID: projectID, roomID: roomID)) }

    public func loadAnnotations(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations { try await inner.loadAnnotations(projectID: projectID, roomID: roomID) }
    public func saveAnnotations(_ annotations: RoomAnnotations, projectID: UUID) async throws { changed(try await inner.saveAnnotations(annotations, projectID: projectID)) }

    public func loadGeometry(projectID: UUID, roomID: UUID) async throws -> RoomGeometry? { try await inner.loadGeometry(projectID: projectID, roomID: roomID) }
    public func saveGeometry(_ geometry: RoomGeometry, projectID: UUID, roomID: UUID) async throws { changed(try await inner.saveGeometry(geometry, projectID: projectID, roomID: roomID)) }
    public func deleteGeometry(projectID: UUID, roomID: UUID) async throws { changed(try await inner.deleteGeometry(projectID: projectID, roomID: roomID)) }

    public func loadAirflow(projectID: UUID, roomID: UUID) async throws -> AirflowDocument { try await inner.loadAirflow(projectID: projectID, roomID: roomID) }
    public func saveAirflow(_ document: AirflowDocument, projectID: UUID) async throws { changed(try await inner.saveAirflow(document, projectID: projectID)) }

    public func saveArtifact(_ data: Data, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        changed(try await inner.saveArtifact(data, kind: kind, projectID: projectID, roomID: roomID))
    }
    public func importArtifact(from sourceURL: URL, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        changed(try await inner.importArtifact(from: sourceURL, kind: kind, projectID: projectID, roomID: roomID))
    }
    public func deleteArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws { changed(try await inner.deleteArtifact(kind, projectID: projectID, roomID: roomID)) }
    public func artifactURL(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> URL? { await inner.artifactURL(kind, projectID: projectID, roomID: roomID) }

    public func savePhoto(_ data: Data, fileExtension: String, projectID: UUID, roomID: UUID) async throws -> String {
        changed(try await inner.savePhoto(data, fileExtension: fileExtension, projectID: projectID, roomID: roomID))
    }
    public func deletePhoto(relativePath: String, projectID: UUID, roomID: UUID) async throws { changed(try await inner.deletePhoto(relativePath: relativePath, projectID: projectID, roomID: roomID)) }
    public func fileURL(relativePath: String, projectID: UUID, roomID: UUID) async -> URL? { await inner.fileURL(relativePath: relativePath, projectID: projectID, roomID: roomID) }

    public func saveTrainingSample(image: Data, fileExtension: String, metadata: HVACTrainingSample, projectID: UUID, roomID: UUID) async throws {
        try await inner.saveTrainingSample(image: image, fileExtension: fileExtension, metadata: metadata, projectID: projectID, roomID: roomID)
    }

    public func saveCandidateThumbnail(_ data: Data, candidateID: UUID, projectID: UUID, roomID: UUID) async throws {
        try await inner.saveCandidateThumbnail(data, candidateID: candidateID, projectID: projectID, roomID: roomID)
    }
    public func candidateThumbnailURL(candidateID: UUID, projectID: UUID, roomID: UUID) async -> URL? {
        await inner.candidateThumbnailURL(candidateID: candidateID, projectID: projectID, roomID: roomID)
    }
    public func deleteCandidateThumbnails(projectID: UUID, roomID: UUID, keeping: Set<UUID>) async throws {
        try await inner.deleteCandidateThumbnails(projectID: projectID, roomID: roomID, keeping: keeping)
    }
    public func roomDirectoryURL(projectID: UUID, roomID: UUID) async -> URL? { await inner.roomDirectoryURL(projectID: projectID, roomID: roomID) }
}

/// Hands a change on to whoever is set later (the engine is made after the store it watches).
final class SyncChangeRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable () -> Void)?

    public func set(_ handler: @escaping @Sendable () -> Void) {
        lock.withLock { self.handler = handler }
    }

    public func fire() {
        lock.withLock { handler }?()
    }
}
