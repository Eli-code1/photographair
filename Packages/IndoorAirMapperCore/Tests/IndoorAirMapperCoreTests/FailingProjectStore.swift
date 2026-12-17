import Foundation
@testable import IndoorAirMapperCore

/// Wraps a store (an `InMemoryProjectStore` unless a test hands in another) and can be told to throw from chosen methods, so tests can
/// exercise what `AnnotationEditor` does when a save to disk fails without needing a real disk.
actor FailingProjectStore: ProjectStoring {
    private let wrapped: any ProjectStoring
    var failSaveAnnotations = false
    var failSavePhoto = false
    var failDeletePhoto = false
    var failSaveArtifact = false
    private var artifactThatFailsDeletion: RoomArtifact?
    private var artifactThatFailsSave: RoomArtifact?
    var failSaveCandidateThumbnail = false
    /// How many times `saveAnnotations` was called, successful or not.
    var saveAnnotationsCalls: Int { saveAnnotationsCallCount }

    /// How many times `saveAnnotations` has been called, and after how many `await Task.yield()`
    /// calls each invocation reports success, so tests can force a real suspension inside the
    /// save without needing a real disk. Used to prove `AnnotationEditor` serializes edits instead
    /// of letting two overlapping saves interleave.
    private var saveAnnotationsCallCount = 0
    private var saveAnnotationsYieldCount = 0
    private var failOnSaveAnnotationsCallNumber: Int?

    /// Every call `deletePhoto` received, in order, so tests can assert it was called with the
    /// expected relative path instead of only inferring it indirectly.
    var recordedDeletePhotoCalls: [String] = []

    private static let failure = PersistenceError.writeFailed(file: "test-file", reason: "simulated failure")

    init(wrapping store: any ProjectStoring = InMemoryProjectStore()) {
        self.wrapped = store
    }

    func setFailSaveAnnotations(_ value: Bool) { failSaveAnnotations = value }
    func setFailSavePhoto(_ value: Bool) { failSavePhoto = value }
    func setFailDeletePhoto(_ value: Bool) { failDeletePhoto = value }
    func setFailSaveArtifact(_ value: Bool) { failSaveArtifact = value }
    func setArtifactThatFailsDeletion(_ kind: RoomArtifact?) { artifactThatFailsDeletion = kind }
    func setArtifactThatFailsSave(_ kind: RoomArtifact?) { artifactThatFailsSave = kind }
    func setFailSaveCandidateThumbnail(_ value: Bool) { failSaveCandidateThumbnail = value }
    func setSaveAnnotationsYieldCount(_ value: Int) { saveAnnotationsYieldCount = value }
    func setFailOnSaveAnnotationsCallNumber(_ value: Int?) { failOnSaveAnnotationsCallNumber = value }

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
        let room = try await wrapped.loadRoom(projectID: projectID, roomID: roomID)
        try await runAnotherWriter()
        return room
    }

    /// Task b109, fix round 1: another save of the room (the scan's reset or its completion, a delete) that lands while
    /// a location is being saved: right after a read of room.json, once.
    private var anotherWriter: (@Sendable (any ProjectStoring) async throws -> Void)?
    func setAnotherWriter(_ writer: (@Sendable (any ProjectStoring) async throws -> Void)?) { anotherWriter = writer }
    private func runAnotherWriter() async throws {
        guard let writer = anotherWriter else { return }
        anotherWriter = nil
        try await writer(wrapped)
    }
    func saveRoom(_ room: RoomRecord) async throws { try await wrapped.saveRoom(room) }
    /// Another writer lands just before the store's one step, the closest it can get.
    func updateRoom(projectID: UUID, roomID: UUID, _ change: @escaping @Sendable (inout RoomRecord) -> Void) async throws -> RoomRecordUpdate {
        try await runAnotherWriter()
        return try await wrapped.updateRoom(projectID: projectID, roomID: roomID, change)
    }
    func deleteRoom(projectID: UUID, roomID: UUID) async throws { try await wrapped.deleteRoom(projectID: projectID, roomID: roomID) }

    func loadAnnotations(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations {
        try await wrapped.loadAnnotations(projectID: projectID, roomID: roomID)
    }
    func saveAnnotations(_ annotations: RoomAnnotations, projectID: UUID) async throws {
        saveAnnotationsCallCount += 1
        let callNumber = saveAnnotationsCallCount
        for _ in 0..<saveAnnotationsYieldCount {
            await Task.yield()
        }
        if failSaveAnnotations || failOnSaveAnnotationsCallNumber == callNumber {
            throw Self.failure
        }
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
        if failSaveArtifact || kind == artifactThatFailsSave { throw Self.failure }
        try await wrapped.saveArtifact(data, kind: kind, projectID: projectID, roomID: roomID)
    }
    func importArtifact(from sourceURL: URL, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try await wrapped.importArtifact(from: sourceURL, kind: kind, projectID: projectID, roomID: roomID)
    }
    func deleteArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        if kind == artifactThatFailsDeletion { throw Self.failure }
        try await wrapped.deleteArtifact(kind, projectID: projectID, roomID: roomID)
    }
    func deleteGeometry(projectID: UUID, roomID: UUID) async throws {
        try await wrapped.deleteGeometry(projectID: projectID, roomID: roomID)
    }
    func loadArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> Data? {
        await wrapped.loadArtifact(kind, projectID: projectID, roomID: roomID)
    }

    func loadCandidateThumbnail(candidateID: UUID, projectID: UUID, roomID: UUID) async -> Data? {
        await wrapped.loadCandidateThumbnail(candidateID: candidateID, projectID: projectID, roomID: roomID)
    }

    func artifactURL(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> URL? {
        await wrapped.artifactURL(kind, projectID: projectID, roomID: roomID)
    }

    func savePhoto(_ data: Data, fileExtension: String, projectID: UUID, roomID: UUID) async throws -> String {
        if failSavePhoto { throw Self.failure }
        return try await wrapped.savePhoto(data, fileExtension: fileExtension, projectID: projectID, roomID: roomID)
    }
    func deletePhoto(relativePath: String, projectID: UUID, roomID: UUID) async throws {
        recordedDeletePhotoCalls.append(relativePath)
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

    func saveCandidateThumbnail(_ data: Data, candidateID: UUID, projectID: UUID, roomID: UUID) async throws {
        if failSaveCandidateThumbnail { throw Self.failure }
        try await wrapped.saveCandidateThumbnail(data, candidateID: candidateID, projectID: projectID, roomID: roomID)
    }
    func candidateThumbnailURL(candidateID: UUID, projectID: UUID, roomID: UUID) async -> URL? {
        await wrapped.candidateThumbnailURL(candidateID: candidateID, projectID: projectID, roomID: roomID)
    }
    func deleteCandidateThumbnails(projectID: UUID, roomID: UUID, keeping: Set<UUID>) async throws {
        try await wrapped.deleteCandidateThumbnails(projectID: projectID, roomID: roomID, keeping: keeping)
    }

    func setAsideScan(photos: [String], record: Data, projectID: UUID, roomID: UUID) async throws {
        try await wrapped.setAsideScan(photos: photos, record: record, projectID: projectID, roomID: roomID)
    }

    func setAsideScanRecord(projectID: UUID, roomID: UUID) async -> Data? {
        await wrapped.setAsideScanRecord(projectID: projectID, roomID: roomID)
    }

    func putBackSetAsideScan(projectID: UUID, roomID: UUID) async throws {
        try await wrapped.putBackSetAsideScan(projectID: projectID, roomID: roomID)
    }

    func dropSetAsideScan(projectID: UUID, roomID: UUID) async throws {
        try await wrapped.dropSetAsideScan(projectID: projectID, roomID: roomID)
    }
}
