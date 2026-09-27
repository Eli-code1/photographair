import Foundation
@testable import IndoorAirMapperCore

/// Wraps an `InMemoryProjectStore` and can be told to throw from chosen methods, so tests can
/// exercise what `AnnotationEditor` does when a save to disk fails without needing a real disk.
actor FailingProjectStore: ProjectStoring {
    private let wrapped: InMemoryProjectStore
    var failSaveAnnotations = false
    var failSavePhoto = false
    var failDeletePhoto = false

    private static let failure = PersistenceError.writeFailed(file: "test-file", reason: "simulated failure")

    init(wrapping store: InMemoryProjectStore = InMemoryProjectStore()) {
        self.wrapped = store
    }

    func setFailSaveAnnotations(_ value: Bool) { failSaveAnnotations = value }
    func setFailSavePhoto(_ value: Bool) { failSavePhoto = value }
    func setFailDeletePhoto(_ value: Bool) { failDeletePhoto = value }

    func listProjects() async throws -> [ProjectSummary] { try await wrapped.listProjects() }
    func createProject(_ draft: ProjectDraft) async throws -> Project { try await wrapped.createProject(draft) }
    func loadProject(id: UUID) async throws -> Project { try await wrapped.loadProject(id: id) }
    func saveProject(_ project: Project) async throws { try await wrapped.saveProject(project) }
    func deleteProject(id: UUID) async throws { try await wrapped.deleteProject(id: id) }

    func createRoom(projectID: UUID, name: String) async throws -> RoomRecord {
        try await wrapped.createRoom(projectID: projectID, name: name)
    }
    func roomSummaries(projectID: UUID) async throws -> [RoomSummary] { try await wrapped.roomSummaries(projectID: projectID) }
    func loadRoom(projectID: UUID, roomID: UUID) async throws -> RoomRecord {
        try await wrapped.loadRoom(projectID: projectID, roomID: roomID)
    }
    func saveRoom(_ room: RoomRecord) async throws { try await wrapped.saveRoom(room) }
    func deleteRoom(projectID: UUID, roomID: UUID) async throws { try await wrapped.deleteRoom(projectID: projectID, roomID: roomID) }

    func loadAnnotations(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations {
        try await wrapped.loadAnnotations(projectID: projectID, roomID: roomID)
    }
    func saveAnnotations(_ annotations: RoomAnnotations, projectID: UUID) async throws {
        if failSaveAnnotations { throw Self.failure }
        try await wrapped.saveAnnotations(annotations, projectID: projectID)
    }

    func loadGeometry(projectID: UUID, roomID: UUID) async throws -> RoomGeometry? {
        try await wrapped.loadGeometry(projectID: projectID, roomID: roomID)
    }
    func saveGeometry(_ geometry: RoomGeometry, projectID: UUID, roomID: UUID) async throws {
        try await wrapped.saveGeometry(geometry, projectID: projectID, roomID: roomID)
    }

    func loadAirflow(projectID: UUID, roomID: UUID) async throws -> AirflowDocument {
        try await wrapped.loadAirflow(projectID: projectID, roomID: roomID)
    }
    func saveAirflow(_ document: AirflowDocument, projectID: UUID) async throws {
        try await wrapped.saveAirflow(document, projectID: projectID)
    }

    func saveArtifact(_ data: Data, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try await wrapped.saveArtifact(data, kind: kind, projectID: projectID, roomID: roomID)
    }
    func importArtifact(from sourceURL: URL, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try await wrapped.importArtifact(from: sourceURL, kind: kind, projectID: projectID, roomID: roomID)
    }
    func artifactURL(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> URL? {
        await wrapped.artifactURL(kind, projectID: projectID, roomID: roomID)
    }

    func savePhoto(_ data: Data, fileExtension: String, projectID: UUID, roomID: UUID) async throws -> String {
        if failSavePhoto { throw Self.failure }
        return try await wrapped.savePhoto(data, fileExtension: fileExtension, projectID: projectID, roomID: roomID)
    }
    func deletePhoto(relativePath: String, projectID: UUID, roomID: UUID) async throws {
        if failDeletePhoto { throw Self.failure }
        try await wrapped.deletePhoto(relativePath: relativePath, projectID: projectID, roomID: roomID)
    }
    func fileURL(relativePath: String, projectID: UUID, roomID: UUID) async -> URL? {
        await wrapped.fileURL(relativePath: relativePath, projectID: projectID, roomID: roomID)
    }

    func saveTrainingSample(image: Data, fileExtension: String, metadata: HVACTrainingSample, projectID: UUID, roomID: UUID) async throws {
        try await wrapped.saveTrainingSample(image: image, fileExtension: fileExtension, metadata: metadata, projectID: projectID, roomID: roomID)
    }
    func roomDirectoryURL(projectID: UUID, roomID: UUID) async -> URL? {
        await wrapped.roomDirectoryURL(projectID: projectID, roomID: roomID)
    }
}
