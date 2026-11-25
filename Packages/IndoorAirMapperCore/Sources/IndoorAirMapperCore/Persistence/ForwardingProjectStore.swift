import Foundation

/// A store that forwards every call to another store and calls `onWrite` after each write. The app's
/// sync watcher is one; rules that look for a capability of the store look through it with
/// `ProjectStoreUnwrapping.innermost` (see `ProjectStoreWrapping`).
///
/// Task b85a: with an `offSwitch`, every write made while Send to the lab is off marks what it wrote
/// into (`SyncOffMarks`): the room, before the write when its folder exists and again after it (a new
/// room has no folder before), and the project when project.json is written. A write that started while
/// off is marked even when sending is turned on before it ends. While sending is on this costs nothing.
public final class ForwardingProjectStore: ProjectStoring, ProjectStoreWrapping, @unchecked Sendable {
    private let inner: any ProjectStoring
    private let onWrite: @Sendable () -> Void
    private let offSwitch: SyncOffSwitch?

    public init(_ inner: any ProjectStoring, offSwitch: SyncOffSwitch? = nil, onWrite: @escaping @Sendable () -> Void = {}) {
        self.inner = inner
        self.offSwitch = offSwitch
        self.onWrite = onWrite
    }

    public var wrappedProjectStore: any ProjectStoring { inner }

    private func changed<T>(_ value: T) -> T {
        onWrite()
        return value
    }

    // MARK: Marks while sending is off (task b85a)

    private var isOff: Bool { offSwitch?.isOff == true }

    private func markRoom(_ projectID: UUID, _ roomID: UUID) async {
        guard let directory = await inner.roomDirectoryURL(projectID: projectID, roomID: roomID) else { return }
        do {
            if try SyncOffMarks.markRoom(directory, cause: .savedWhileOff, at: Date()) {
                AppLog.record("sync", "a room recorded while sending was off: it stays on this iPad")
            }
        } catch {
            AppLog.record("sync", "a room recorded while sending was off, the mark not written: \(error.localizedDescription)")
        }
    }

    private func markProject(_ projectID: UUID, madeWhileOff: Bool) async {
        guard let directory = await inner.projectDirectoryURL(projectID: projectID) else { return }
        do {
            if try SyncOffMarks.markProject(directory, madeWhileOff: madeWhileOff, cause: .savedWhileOff, at: Date()) {
                AppLog.record("sync", "a project \(madeWhileOff ? "made" : "with details saved") while sending was off: \(madeWhileOff ? "it stays" : "its details stay") on this iPad")
            }
        } catch {
            AppLog.record("sync", "a project saved while sending was off, the mark not written: \(error.localizedDescription)")
        }
    }

    /// A write into a room: marked before and after when sending is off as it starts.
    private func roomWrite<T>(_ projectID: UUID, _ roomID: UUID, touchesProject: Bool = false, _ write: () async throws -> T) async throws -> T {
        guard isOff else { return changed(try await write()) }
        await markRoom(projectID, roomID)
        if touchesProject { await markProject(projectID, madeWhileOff: false) }
        let value = try await write()
        await markRoom(projectID, roomID)
        if touchesProject { await markProject(projectID, madeWhileOff: false) }
        return changed(value)
    }

    /// A write of project.json.
    private func projectWrite<T>(_ projectID: UUID, _ write: () async throws -> T) async throws -> T {
        guard isOff else { return changed(try await write()) }
        await markProject(projectID, madeWhileOff: false)
        let value = try await write()
        await markProject(projectID, madeWhileOff: false)
        return changed(value)
    }

    public func listProjects() async throws -> [ProjectSummary] { try await inner.listProjects() }
    public func projectListing() async throws -> ProjectListing { try await inner.projectListing() }
    public func createProject(_ draft: ProjectDraft) async throws -> Project {
        let off = isOff
        let project = try await inner.createProject(draft)
        if off { await markProject(project.id, madeWhileOff: true) }
        return changed(project)
    }
    public func loadProject(id: UUID) async throws -> Project { try await inner.loadProject(id: id) }
    public func saveProject(_ project: Project) async throws { try await projectWrite(project.id) { try await inner.saveProject(project) } }
    public func deleteProject(id: UUID) async throws { changed(try await inner.deleteProject(id: id)) }

    public func createRoom(projectID: UUID, name: String) async throws -> RoomRecord {
        let off = isOff
        if off { await markProject(projectID, madeWhileOff: false) }
        let room = try await inner.createRoom(projectID: projectID, name: name)
        if off {
            await markRoom(projectID, room.id)
            await markProject(projectID, madeWhileOff: false)
        }
        return changed(room)
    }
    public func roomSummaries(projectID: UUID) async throws -> [RoomSummary] { try await inner.roomSummaries(projectID: projectID) }
    public func roomListing(projectID: UUID) async throws -> RoomListing { try await inner.roomListing(projectID: projectID) }
    public func loadRoom(projectID: UUID, roomID: UUID) async throws -> RoomRecord { try await inner.loadRoom(projectID: projectID, roomID: roomID) }
    public func saveRoom(_ room: RoomRecord) async throws { try await roomWrite(room.projectID, room.id) { try await inner.saveRoom(room) } }
    public func updateRoom(projectID: UUID, roomID: UUID, _ change: @escaping @Sendable (inout RoomRecord) -> Void) async throws -> RoomRecordUpdate {
        try await roomWrite(projectID, roomID) { try await inner.updateRoom(projectID: projectID, roomID: roomID, change) }
    }
    /// Task 90, review item 3: the iPad's own bookkeeping (the place name) is never marked; sync still hears of it.
    public func updateRoomBookkeeping(projectID: UUID, roomID: UUID, _ change: @escaping @Sendable (inout RoomRecord) -> Void) async throws -> RoomRecordUpdate {
        changed(try await inner.updateRoomBookkeeping(projectID: projectID, roomID: roomID, change))
    }
    /// project.json loses the room, so a delete while off holds the project's details.
    public func deleteRoom(projectID: UUID, roomID: UUID) async throws { try await projectWrite(projectID) { try await inner.deleteRoom(projectID: projectID, roomID: roomID) } }

    public func loadAnnotations(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations { try await inner.loadAnnotations(projectID: projectID, roomID: roomID) }
    public func saveAnnotations(_ annotations: RoomAnnotations, projectID: UUID) async throws {
        try await roomWrite(projectID, annotations.roomID) { try await inner.saveAnnotations(annotations, projectID: projectID) }
    }

    public func loadGeometry(projectID: UUID, roomID: UUID) async throws -> RoomGeometry? { try await inner.loadGeometry(projectID: projectID, roomID: roomID) }
    public func saveGeometry(_ geometry: RoomGeometry, projectID: UUID, roomID: UUID) async throws {
        try await roomWrite(projectID, roomID) { try await inner.saveGeometry(geometry, projectID: projectID, roomID: roomID) }
    }
    public func deleteGeometry(projectID: UUID, roomID: UUID) async throws { try await roomWrite(projectID, roomID) { try await inner.deleteGeometry(projectID: projectID, roomID: roomID) } }

    public func loadAirflow(projectID: UUID, roomID: UUID) async throws -> AirflowDocument { try await inner.loadAirflow(projectID: projectID, roomID: roomID) }
    public func saveAirflow(_ document: AirflowDocument, projectID: UUID) async throws {
        try await roomWrite(projectID, document.roomID) { try await inner.saveAirflow(document, projectID: projectID) }
    }

    public func saveArtifact(_ data: Data, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try await roomWrite(projectID, roomID) { try await inner.saveArtifact(data, kind: kind, projectID: projectID, roomID: roomID) }
    }
    public func importArtifact(from sourceURL: URL, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try await roomWrite(projectID, roomID) { try await inner.importArtifact(from: sourceURL, kind: kind, projectID: projectID, roomID: roomID) }
    }
    public func deleteArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try await roomWrite(projectID, roomID) { try await inner.deleteArtifact(kind, projectID: projectID, roomID: roomID) }
    }
    public func artifactURL(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> URL? { await inner.artifactURL(kind, projectID: projectID, roomID: roomID) }
    public func loadArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> Data? {
        await inner.loadArtifact(kind, projectID: projectID, roomID: roomID)
    }
    public func loadCandidateThumbnail(candidateID: UUID, projectID: UUID, roomID: UUID) async -> Data? {
        await inner.loadCandidateThumbnail(candidateID: candidateID, projectID: projectID, roomID: roomID)
    }

    public func savePhoto(_ data: Data, fileExtension: String, projectID: UUID, roomID: UUID) async throws -> String {
        try await roomWrite(projectID, roomID) { try await inner.savePhoto(data, fileExtension: fileExtension, projectID: projectID, roomID: roomID) }
    }
    public func deletePhoto(relativePath: String, projectID: UUID, roomID: UUID) async throws {
        try await roomWrite(projectID, roomID) { try await inner.deletePhoto(relativePath: relativePath, projectID: projectID, roomID: roomID) }
    }
    public func fileURL(relativePath: String, projectID: UUID, roomID: UUID) async -> URL? { await inner.fileURL(relativePath: relativePath, projectID: projectID, roomID: roomID) }

    public func saveTrainingSample(image: Data, fileExtension: String, metadata: HVACTrainingSample, projectID: UUID, roomID: UUID) async throws {
        guard isOff else { return try await inner.saveTrainingSample(image: image, fileExtension: fileExtension, metadata: metadata, projectID: projectID, roomID: roomID) }
        await markRoom(projectID, roomID)
        try await inner.saveTrainingSample(image: image, fileExtension: fileExtension, metadata: metadata, projectID: projectID, roomID: roomID)
    }

    public func saveCandidateThumbnail(_ data: Data, candidateID: UUID, projectID: UUID, roomID: UUID) async throws {
        guard isOff else { return try await inner.saveCandidateThumbnail(data, candidateID: candidateID, projectID: projectID, roomID: roomID) }
        await markRoom(projectID, roomID)
        try await inner.saveCandidateThumbnail(data, candidateID: candidateID, projectID: projectID, roomID: roomID)
    }
    public func candidateThumbnailURL(candidateID: UUID, projectID: UUID, roomID: UUID) async -> URL? {
        await inner.candidateThumbnailURL(candidateID: candidateID, projectID: projectID, roomID: roomID)
    }
    public func deleteCandidateThumbnails(projectID: UUID, roomID: UUID, keeping: Set<UUID>) async throws {
        guard isOff else { return try await inner.deleteCandidateThumbnails(projectID: projectID, roomID: roomID, keeping: keeping) }
        await markRoom(projectID, roomID)
        try await inner.deleteCandidateThumbnails(projectID: projectID, roomID: roomID, keeping: keeping)
    }
    public func roomDirectoryURL(projectID: UUID, roomID: UUID) async -> URL? { await inner.roomDirectoryURL(projectID: projectID, roomID: roomID) }
    public func setAsideScan(photos: [String], record: Data, projectID: UUID, roomID: UUID) async throws {
        try await roomWrite(projectID, roomID) { try await inner.setAsideScan(photos: photos, record: record, projectID: projectID, roomID: roomID) }
    }
    public func setAsideScanRecord(projectID: UUID, roomID: UUID) async -> Data? { await inner.setAsideScanRecord(projectID: projectID, roomID: roomID) }
    public func putBackSetAsideScan(projectID: UUID, roomID: UUID) async throws {
        try await roomWrite(projectID, roomID) { try await inner.putBackSetAsideScan(projectID: projectID, roomID: roomID) }
    }
    public func dropSetAsideScan(projectID: UUID, roomID: UUID) async throws {
        try await roomWrite(projectID, roomID) { try await inner.dropSetAsideScan(projectID: projectID, roomID: roomID) }
    }
    public func projectDirectoryURL(projectID: UUID) async -> URL? { await inner.projectDirectoryURL(projectID: projectID) }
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
