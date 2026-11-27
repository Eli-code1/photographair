import Foundation

/// A `ProjectStoring` that keeps everything in memory. Used by tests, previews, and until the
/// disk store is wired in. It has no disk backing, so every URL method returns nil.
///
/// It follows the same rules as the disk store where they matter to callers: unknown projects and
/// rooms throw, photo numbers are never reused, and `listProjects()` is newest `updatedAt` first.
public actor InMemoryProjectStore: ProjectStoring {
    private struct TrainingEntry {
        var image: Data
        var fileExtension: String
        var metadata: HVACTrainingSample
    }

    private struct RoomState {
        var record: RoomRecord
        var annotations: RoomAnnotations?
        var geometry: RoomGeometry?
        var airflow: AirflowDocument?
        var artifacts: [RoomArtifact: Data] = [:]
        var photos: [String: Data] = [:]
        var lastPhotoNumber = 0
        var trainingSamples: [TrainingEntry] = []
        var candidateThumbnails: [UUID: Data] = [:]
        /// Task 30: opening-states.json.
        var openingStateLog: OpeningStateLog?
        /// Task b85: vent-moves.json.
        var ventMoveLog: VentMoveLog?
        /// Task 91: the scan set aside while a new capture runs.
        var setAside: SetAside?
    }

    private struct SetAside {
        var record: Data
        var geometry: RoomGeometry?
        var artifacts: [RoomArtifact: Data] = [:]
        var candidateThumbnails: [UUID: Data]?
        var photos: [String: Data] = [:]
    }

    private let now: @Sendable () -> Date
    private var projects: [UUID: Project] = [:]
    private var rooms: [UUID: RoomState] = [:]
    /// Task 33: one answer log for the whole store, like the file next to the projects on disk.
    private var hvacAnswerLog = HVACAnswerLog()

    /// `now` supplies timestamps for created projects and rooms, so tests can pin them.
    public init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    // MARK: Projects

    public func listProjects() async throws -> [ProjectSummary] {
        projects.values
            .sorted { lhs, rhs in
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.createdAt > rhs.createdAt
            }
            .map { project in
                let states = project.roomIDs.compactMap { rooms[$0] }
                return ProjectSummary(
                    project: project,
                    roomCount: states.count,
                    samplerCount: states.reduce(0) { $0 + ($1.annotations?.samplers.count ?? 0) },
                    hvacCount: states.reduce(0) { $0 + ($1.annotations?.hvac.count ?? 0) },
                    workedDays: ProjectWorkedDays.project(project, rooms: states.map(Self.workedDays))
                )
            }
    }

    public func createProject(_ draft: ProjectDraft) async throws -> Project {
        let timestamp = now()
        let project = Project(
            name: try StoreInputValidation.requiredName(draft.name, what: "Project"),
            site: draft.site,
            investigator: draft.investigator,
            date: draft.date,
            notes: draft.notes,
            createdAt: timestamp,
            updatedAt: timestamp
        )
        projects[project.id] = project
        return project
    }

    public func loadProject(id: UUID) async throws -> Project {
        try existingProject(id)
    }

    /// Inserts or replaces, so fixtures can install a project with known IDs.
    public func saveProject(_ project: Project) async throws {
        _ = try StoreInputValidation.requiredName(project.name, what: "Project")
        projects[project.id] = project
    }

    public func deleteProject(id: UUID) async throws {
        _ = try existingProject(id)
        projects[id] = nil
        rooms = rooms.filter { $0.value.record.projectID != id }
    }

    // MARK: Rooms

    public func createRoom(projectID: UUID, name: String) async throws -> RoomRecord {
        var project = try existingProject(projectID)
        let timestamp = now()
        let room = RoomRecord(projectID: projectID, name: try StoreInputValidation.requiredName(name, what: "Room"), createdAt: timestamp, updatedAt: timestamp)
        rooms[room.id] = RoomState(record: room)
        project.roomIDs.append(room.id)
        project.updatedAt = timestamp
        projects[projectID] = project
        return room
    }

    public func roomSummaries(projectID: UUID) async throws -> [RoomSummary] {
        let project = try existingProject(projectID)
        return project.roomIDs.compactMap { rooms[$0] }.map { state in
            RoomSummary(
                room: state.record,
                samplerCount: state.annotations?.samplers.count ?? 0,
                hvacCount: state.annotations?.hvac.count ?? 0,
                photoCount: state.annotations?.photos.count ?? 0,
                workedDays: Self.workedDays(of: state)
            )
        }
    }

    /// Task 123: as on disk, without CO2 readings, which this store has no folder for.
    private static func workedDays(of state: RoomState) -> WorkedDays {
        ProjectWorkedDays.room(state.record, annotations: state.annotations, openingLog: state.openingStateLog)
    }

    public func loadRoom(projectID: UUID, roomID: UUID) async throws -> RoomRecord {
        try existingRoom(projectID: projectID, roomID: roomID).record
    }

    /// Inserts or replaces. A new room is appended to its project's `roomIDs`.
    public func saveRoom(_ room: RoomRecord) async throws {
        var project = try existingProject(room.projectID)
        _ = try StoreInputValidation.requiredName(room.name, what: "Room")
        if var state = rooms[room.id] {
            guard state.record.projectID == room.projectID else { throw PersistenceError.roomNotFound(room.id) }
            state.record = room
            rooms[room.id] = state
        } else {
            rooms[room.id] = RoomState(record: room)
        }
        if !project.roomIDs.contains(room.id) {
            project.roomIDs.append(room.id)
            projects[project.id] = project
        }
    }

    /// Task b109, fix round 1: one step of the actor, as in `ProjectStore`.
    public func updateRoom(projectID: UUID, roomID: UUID, _ change: @escaping @Sendable (inout RoomRecord) -> Void) async throws -> RoomRecordUpdate {
        var state = try existingRoom(projectID: projectID, roomID: roomID)
        let update = RoomRecordUpdate.applying(change, to: state.record)
        guard update.changed else { return update }
        _ = try StoreInputValidation.requiredName(update.after.name, what: "Room")
        state.record = update.after
        rooms[roomID] = state
        return update
    }

    public func deleteRoom(projectID: UUID, roomID: UUID) async throws {
        _ = try existingRoom(projectID: projectID, roomID: roomID)
        rooms[roomID] = nil
        if var project = projects[projectID] {
            project.roomIDs.removeAll { $0 == roomID }
            project.updatedAt = now()
            projects[projectID] = project
        }
    }

    // MARK: Annotations, geometry, airflow

    public func loadAnnotations(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations {
        try existingRoom(projectID: projectID, roomID: roomID).annotations ?? RoomAnnotations(roomID: roomID)
    }

    public func saveAnnotations(_ annotations: RoomAnnotations, projectID: UUID) async throws {
        try updateRoom(projectID: projectID, roomID: annotations.roomID) { $0.annotations = annotations }
    }

    public func loadGeometry(projectID: UUID, roomID: UUID) async throws -> RoomGeometry? {
        try existingRoom(projectID: projectID, roomID: roomID).geometry
    }

    public func saveGeometry(_ geometry: RoomGeometry, projectID: UUID, roomID: UUID) async throws {
        try updateRoom(projectID: projectID, roomID: roomID) { $0.geometry = geometry }
    }

    public func loadAirflow(projectID: UUID, roomID: UUID) async throws -> AirflowDocument {
        try existingRoom(projectID: projectID, roomID: roomID).airflow ?? AirflowDocument(roomID: roomID)
    }

    public func saveAirflow(_ document: AirflowDocument, projectID: UUID) async throws {
        try updateRoom(projectID: projectID, roomID: document.roomID) { $0.airflow = document }
    }

    // MARK: Artifacts

    public func saveArtifact(_ data: Data, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try updateRoom(projectID: projectID, roomID: roomID) { $0.artifacts[kind] = data }
    }

    public func importArtifact(from sourceURL: URL, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        _ = try existingRoom(projectID: projectID, roomID: roomID)
        let data: Data
        do {
            data = try Data(contentsOf: sourceURL)
        } catch {
            throw PersistenceError.writeFailed(file: kind.fileName, reason: "the source file could not be read")
        }
        try updateRoom(projectID: projectID, roomID: roomID) { $0.artifacts[kind] = data }
    }

    public func deleteArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try updateRoom(projectID: projectID, roomID: roomID) { $0.artifacts[kind] = nil }
    }

    public func deleteGeometry(projectID: UUID, roomID: UUID) async throws {
        try updateRoom(projectID: projectID, roomID: roomID) { $0.geometry = nil }
    }

    /// Nil: this store has no files. Tests read the bytes with `artifactData`.
    public func artifactURL(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> URL? {
        nil
    }

    public func loadArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> Data? {
        artifactData(kind, projectID: projectID, roomID: roomID)
    }

    public func loadCandidateThumbnail(candidateID: UUID, projectID: UUID, roomID: UUID) async -> Data? {
        candidateThumbnailData(candidateID: candidateID, projectID: projectID, roomID: roomID)
    }

    func artifactData(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) -> Data? {
        try? existingRoom(projectID: projectID, roomID: roomID).artifacts[kind]
    }

    // MARK: Photos and training samples

    public func savePhoto(_ data: Data, fileExtension: String, projectID: UUID, roomID: UUID) async throws -> String {
        let fileExtension = try StoreInputValidation.validatedExtension(fileExtension)
        var state = try existingRoom(projectID: projectID, roomID: roomID)
        // Numbers only go up, so a deleted photo's path is never handed to a different image.
        state.lastPhotoNumber += 1
        let relativePath = StoreFileNaming.photoPath(number: state.lastPhotoNumber, fileExtension: fileExtension)
        state.photos[relativePath] = data
        rooms[roomID] = state
        return relativePath
    }

    public func deletePhoto(relativePath: String, projectID: UUID, roomID: UUID) async throws {
        try updateRoom(projectID: projectID, roomID: roomID) { $0.photos[relativePath] = nil }
    }

    public func fileURL(relativePath: String, projectID: UUID, roomID: UUID) async -> URL? {
        nil
    }

    public func saveCandidateThumbnail(_ data: Data, candidateID: UUID, projectID: UUID, roomID: UUID) async throws {
        try updateRoom(projectID: projectID, roomID: roomID) { $0.candidateThumbnails[candidateID] = data }
    }

    /// Like `artifactURL`, nil: this store has no files. Tests read the bytes with `candidateThumbnailData`.
    public func candidateThumbnailURL(candidateID: UUID, projectID: UUID, roomID: UUID) async -> URL? {
        nil
    }

    public func deleteCandidateThumbnails(projectID: UUID, roomID: UUID, keeping: Set<UUID>) async throws {
        try updateRoom(projectID: projectID, roomID: roomID) { state in
            state.candidateThumbnails = state.candidateThumbnails.filter { keeping.contains($0.key) }
        }
    }

    func candidateThumbnailData(candidateID: UUID, projectID: UUID, roomID: UUID) -> Data? {
        try? existingRoom(projectID: projectID, roomID: roomID).candidateThumbnails[candidateID]
    }

    public func saveTrainingSample(image: Data, fileExtension: String, metadata: HVACTrainingSample, projectID: UUID, roomID: UUID) async throws {
        let fileExtension = try StoreInputValidation.validatedExtension(fileExtension)
        try updateRoom(projectID: projectID, roomID: roomID) {
            $0.trainingSamples.append(TrainingEntry(image: image, fileExtension: fileExtension, metadata: metadata))
        }
    }

    public func roomDirectoryURL(projectID: UUID, roomID: UUID) async -> URL? {
        nil
    }

    // MARK: Task 91, the scan set aside

    public func setAsideScan(photos: [String], record: Data, projectID: UUID, roomID: UUID) async throws {
        var state = try existingRoom(projectID: projectID, roomID: roomID)
        guard state.setAside == nil else {
            throw PersistenceError.writeFailed(file: SetAsideScanFiles.folder, reason: "a scan is already set aside")
        }
        var aside = SetAside(record: record, geometry: state.geometry)
        state.geometry = nil
        for kind in SetAsideScanFiles.artifacts {
            aside.artifacts[kind] = state.artifacts[kind]
            state.artifacts[kind] = nil
        }
        aside.candidateThumbnails = state.candidateThumbnails.isEmpty ? nil : state.candidateThumbnails
        state.candidateThumbnails = [:]
        for path in photos {
            aside.photos[path] = state.photos[path]
            state.photos[path] = nil
        }
        state.setAside = aside
        rooms[roomID] = state
    }

    public func setAsideScanRecord(projectID: UUID, roomID: UUID) async -> Data? {
        try? existingRoom(projectID: projectID, roomID: roomID).setAside?.record
    }

    public func putBackSetAsideScan(projectID: UUID, roomID: UUID) async throws {
        try updateRoom(projectID: projectID, roomID: roomID) { state in
            guard var aside = state.setAside else { return }
            // Review finding 1: the room's scan files are cleared only while the scan is still set aside.
            if aside.geometry != nil || !aside.artifacts.isEmpty || aside.candidateThumbnails != nil || !aside.photos.isEmpty {
                state.geometry = nil
                for kind in SetAsideScanFiles.artifacts { state.artifacts[kind] = nil }
                state.candidateThumbnails = [:]
            }
            if let geometry = aside.geometry { state.geometry = geometry }
            for (kind, data) in aside.artifacts { state.artifacts[kind] = data }
            if let thumbnails = aside.candidateThumbnails { state.candidateThumbnails = thumbnails }
            for (path, data) in aside.photos { state.photos[path] = data }
            aside = SetAside(record: aside.record)
            state.setAside = aside
        }
    }

    public func dropSetAsideScan(projectID: UUID, roomID: UUID) async throws {
        try updateRoom(projectID: projectID, roomID: roomID) { $0.setAside = nil }
    }

    // MARK: Helpers

    private func existingProject(_ id: UUID) throws -> Project {
        guard let project = projects[id] else { throw PersistenceError.projectNotFound(id) }
        return project
    }

    private func existingRoom(projectID: UUID, roomID: UUID) throws -> RoomState {
        _ = try existingProject(projectID)
        guard let state = rooms[roomID], state.record.projectID == projectID else {
            throw PersistenceError.roomNotFound(roomID)
        }
        return state
    }

    private func updateRoom(projectID: UUID, roomID: UUID, _ change: (inout RoomState) -> Void) throws {
        var state = try existingRoom(projectID: projectID, roomID: roomID)
        change(&state)
        rooms[roomID] = state
    }
}

// MARK: Task 30 change log of door and window states

extension InMemoryProjectStore: OpeningStateLogStoring {
    public func loadOpeningStateLog(projectID: UUID, roomID: UUID) async throws -> OpeningStateLog {
        try existingRoom(projectID: projectID, roomID: roomID).openingStateLog ?? OpeningStateLog(roomID: roomID)
    }

    /// Append only, as in the disk store.
    public func saveOpeningStateLog(_ log: OpeningStateLog, projectID: UUID) async throws {
        let stored = try await loadOpeningStateLog(projectID: projectID, roomID: log.roomID)
        guard log.isAppendOnlyExtension(of: stored) else {
            throw OpeningStateLogError.entriesWouldBeLost
        }
        try updateRoom(projectID: projectID, roomID: log.roomID) { $0.openingStateLog = log }
    }
}

// MARK: Task b85 vents moved into the room

extension InMemoryProjectStore: VentMoveLogStoring {
    public func loadVentMoveLog(projectID: UUID, roomID: UUID) async throws -> VentMoveLog {
        try existingRoom(projectID: projectID, roomID: roomID).ventMoveLog ?? VentMoveLog(roomID: roomID)
    }

    public func appendVentMoves(_ records: [VentMoveRecord], projectID: UUID, roomID: UUID) async throws {
        guard !records.isEmpty else { return }
        let log = (try existingRoom(projectID: projectID, roomID: roomID).ventMoveLog ?? VentMoveLog(roomID: roomID)).appending(records)
        try updateRoom(projectID: projectID, roomID: roomID) { $0.ventMoveLog = log }
    }
}

// MARK: Task 33 answers about vent candidates

extension InMemoryProjectStore: HVACAnswerLogStoring {
    public func loadHVACAnswerLog() async throws -> HVACAnswerLog {
        hvacAnswerLog
    }

    public func appendHVACAnswer(_ entry: HVACAnswerEntry) async throws {
        hvacAnswerLog.append(entry)
    }

    public func setHVACAnswersCountFrom(_ date: Date) async throws {
        hvacAnswerLog.countsFrom = date
    }

    public func removeHVACAnswerRejectedDuringScan(candidateID: UUID) async throws -> Bool {
        hvacAnswerLog.removeRejectionAnsweredDuringScan(of: candidateID)
    }

    public func removeHVACAnswerConfirmed(candidateID: UUID) async throws -> HVACAnswerEntry? {
        hvacAnswerLog.removeConfirmation(of: candidateID)
    }

    public func takeOverHVACAnswers(_ entries: [HVACAnswerEntry], at date: Date) async throws -> Bool {
        guard hvacAnswerLog.takenOverAt == nil else { return false }
        hvacAnswerLog.entries.append(contentsOf: entries)
        hvacAnswerLog.takenOverAt = date
        hvacAnswerLog.takenOverCount = entries.count
        return true
    }
}
