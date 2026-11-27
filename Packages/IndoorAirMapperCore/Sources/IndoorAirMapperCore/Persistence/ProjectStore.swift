import Foundation

/// The disk-backed `ProjectStoring` used by the app (spec §70, §74, §94, §95).
///
/// Every file is written through `FileStore`, so a kill, a full disk, or a failed validation keeps
/// the previous complete file. One damaged project never hides the others: `listProjects()` skips
/// it and logs, and opening it reports which file is damaged. Behavior matches
/// `InMemoryProjectStore` wherever both make sense; `ProjectStoringConformanceTests` holds both
/// stores to the same assertions.
///
/// Most methods do no `await` inside, so they run start to finish without another call interleaving. The few that do
/// (audit of 2026-11-24 counted five) can interleave at those `await`s like any actor method.
public actor ProjectStore: ProjectStoring {
    let disk: ProjectSerializer
    let files = FileStore()
    private let now: @Sendable () -> Date
    private let appVersion: String
    private var isPrepared = false

    /// Creates "<root>/Projects" on first use. `now` supplies timestamps, so tests can pin them.
    public init(rootDirectory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.disk = ProjectSerializer(rootDirectory: rootDirectory)
        self.now = now
        self.appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    }

    /// Application Support is backed up by the system and not visible in the Files app, which suits
    /// field data that must survive but should not be edited by hand.
    public static func defaultRootDirectory() throws -> URL {
        do {
            return try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        } catch {
            throw PersistenceError.writeFailed(file: "Application Support", reason: "the app storage folder could not be created")
        }
    }

    // MARK: Projects

    public func listProjects() async throws -> [ProjectSummary] {
        try await projectListing().projects
    }

    /// Audit STORE-7: a project whose file can't be read is left out and counted, so the list can say so.
    public func projectListing() async throws -> ProjectListing {
        try prepare()
        var summaries: [ProjectSummary] = []
        var unreadable = 0
        for id in try disk.projectIDsOnDisk() {
            do {
                let project = try readProject(id)
                let rooms = roomListing(for: project).rooms
                summaries.append(ProjectSummary(
                    project: project,
                    roomCount: rooms.count,
                    samplerCount: rooms.reduce(0) { $0 + $1.samplerCount },
                    hvacCount: rooms.reduce(0) { $0 + $1.hvacCount },
                    workedDays: ProjectWorkedDays.project(project, rooms: rooms.map(\.workedDays))
                ))
            } catch {
                // Review of task 98: a folder without its project.json (a create that failed) holds no project to speak of.
                // First review of task 101 (minor 3): unless it still holds rooms, whose pictures and readings are on the
                // iPad, so the line says one project couldn't be opened, as it did before.
                if disk.isRegularFile(disk.projectFile(id)) || disk.holdsRooms(id) { unreadable += 1 }
                AppLog.persistence.error("Skipped project \(id.uuidString, privacy: .public) while listing: \(String(describing: error), privacy: .public)")
            }
        }
        let sorted = summaries.sorted { lhs, rhs in
            if lhs.project.updatedAt != rhs.project.updatedAt { return lhs.project.updatedAt > rhs.project.updatedAt }
            if lhs.project.createdAt != rhs.project.createdAt { return lhs.project.createdAt > rhs.project.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return ProjectListing(projects: sorted, unreadable: unreadable)
    }

    public func createProject(_ draft: ProjectDraft) async throws -> Project {
        try prepare()
        let timestamp = currentTime()
        let project = Project(
            name: try StoreInputValidation.requiredName(draft.name, what: "Project"),
            site: draft.site,
            investigator: draft.investigator,
            date: draft.date,
            notes: draft.notes,
            createdAt: timestamp,
            updatedAt: timestamp
        )
        try files.writeAtomically(project, to: disk.projectFile(project.id))
        refreshManifest(project.id)
        // Returned as saved (whole-second dates), so it equals what any later load returns.
        return try readProject(project.id)
    }

    public func loadProject(id: UUID) async throws -> Project {
        try prepare()
        return try readProject(id)
    }

    /// Inserts or replaces, so fixtures can install a project with known IDs.
    public func saveProject(_ project: Project) async throws {
        try prepare()
        _ = try StoreInputValidation.requiredName(project.name, what: "Project")
        try files.writeAtomically(project, to: disk.projectFile(project.id))
        refreshManifest(project.id)
    }

    public func deleteProject(id: UUID) async throws {
        try prepare()
        try requireProject(id)
        disk.discard(try disk.moveAside(disk.projectDirectory(id), file: "project.json"))
    }

    // MARK: Rooms

    public func createRoom(projectID: UUID, name: String) async throws -> RoomRecord {
        try prepare()
        var project = try readProject(projectID)
        let timestamp = currentTime()
        let room = RoomRecord(projectID: projectID, name: try StoreInputValidation.requiredName(name, what: "Room"), createdAt: timestamp, updatedAt: timestamp)
        dropDanglingRoomIDs(from: &project)
        project.roomIDs.append(room.id)
        project.updatedAt = timestamp
        try insertRoom(room, into: project)
        return try readRoom(projectID: projectID, roomID: room.id)
    }

    public func roomSummaries(projectID: UUID) async throws -> [RoomSummary] {
        try await roomListing(projectID: projectID).rooms
    }

    public func roomListing(projectID: UUID) async throws -> RoomListing {
        try prepare()
        return roomListing(for: try readProject(projectID))
    }

    public func loadRoom(projectID: UUID, roomID: UUID) async throws -> RoomRecord {
        try prepare()
        return try readRoom(projectID: projectID, roomID: roomID)
    }

    /// Inserts or replaces. A new room is appended to its project's `roomIDs`, and so is a room
    /// whose folder exists but which project.json does not list (left by a kill between the two writes).
    public func saveRoom(_ room: RoomRecord) async throws {
        try prepare()
        let original = try readProject(room.projectID)
        _ = try StoreInputValidation.requiredName(room.name, what: "Room")
        let isNewRoom = !disk.isRegularFile(disk.roomFile(room.projectID, room.id))
        if isNewRoom {
            // A room ID belongs to one project, as in the in-memory store, so a room is never duplicated.
            guard try !disk.projectIDsOnDisk().contains(where: { disk.isRegularFile(disk.roomFile($0, room.id)) }) else {
                throw PersistenceError.roomNotFound(room.id)
            }
        }
        var project = original
        dropDanglingRoomIDs(from: &project)
        if !project.roomIDs.contains(room.id) { project.roomIDs.append(room.id) }
        if isNewRoom {
            try insertRoom(room, into: project)
            return
        }
        try files.writeAtomically(room, to: disk.roomFile(room.projectID, room.id))
        if project != original { try files.writeAtomically(project, to: disk.projectFile(project.id)) }
        refreshManifest(project.id)
    }

    /// Task b109, fix round 1: one step of the actor, with no suspension between the read and the write.
    public func updateRoom(projectID: UUID, roomID: UUID, _ change: @escaping @Sendable (inout RoomRecord) -> Void) async throws -> RoomRecordUpdate {
        try prepare()
        let update = RoomRecordUpdate.applying(change, to: try readRoom(projectID: projectID, roomID: roomID))
        guard update.changed else { return update }
        _ = try StoreInputValidation.requiredName(update.after.name, what: "Room")
        try files.writeAtomically(update.after, to: disk.roomFile(projectID, roomID))
        refreshManifest(projectID)
        return update
    }

    /// Task 90, review item 3: as `updateRoom`, then room.json gets its modification date back in the same step,
    /// so the off-time check (`SyncOffMarks.fileWritten`) never counts the iPad's own bookkeeping as recording.
    public func updateRoomBookkeeping(projectID: UUID, roomID: UUID, _ change: @escaping @Sendable (inout RoomRecord) -> Void) async throws -> RoomRecordUpdate {
        try prepare()
        let file = disk.roomFile(projectID, roomID)
        let before = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let update = RoomRecordUpdate.applying(change, to: try readRoom(projectID: projectID, roomID: roomID))
        guard update.changed else { return update }
        _ = try StoreInputValidation.requiredName(update.after.name, what: "Room")
        try files.writeAtomically(update.after, to: file)
        if let before {
            try FileManager.default.setAttributes([.modificationDate: before], ofItemAtPath: file.path)
        }
        refreshManifest(projectID)
        return update
    }

    /// project.json is updated first. If that fails nothing has changed on disk. Once it succeeds
    /// the room is deleted as far as the project is concerned, and a kill or a failure while the
    /// folder is removed leaves only an unlisted folder, never a listed room without its data.
    public func deleteRoom(projectID: UUID, roomID: UUID) async throws {
        try prepare()
        var project = try readProject(projectID)
        let directory = try requireRoom(projectID: projectID, roomID: roomID)
        project.roomIDs.removeAll { $0 == roomID }
        dropDanglingRoomIDs(from: &project)
        project.updatedAt = currentTime()
        try files.writeAtomically(project, to: disk.projectFile(projectID))
        do {
            disk.discard(try disk.moveAside(directory, file: "room.json"))
        } catch {
            AppLog.persistence.error("Room \(roomID.uuidString, privacy: .public) removed from its project but its folder could not be removed yet: \(String(describing: error), privacy: .public)")
        }
        refreshManifest(projectID)
    }

    // MARK: Helpers

    func prepare() throws {
        guard !isPrepared else { return }
        try disk.createProjectsDirectory()
        disk.removeLeftovers()
        isPrepared = true
    }

    /// JSON dates keep whole seconds, so timestamps are made whole up front and survive a round trip unchanged.
    private func currentTime() -> Date {
        Date(timeIntervalSince1970: now().timeIntervalSince1970.rounded(.down))
    }

    private func requireProject(_ id: UUID) throws {
        guard disk.isRegularFile(disk.projectFile(id)) else { throw PersistenceError.projectNotFound(id) }
    }

    private func readProject(_ id: UUID) throws -> Project {
        try requireProject(id)
        let url = disk.projectFile(id)
        let project = try files.read(Project.self, from: url)
        guard project.id == id else { throw PersistenceError.corruptFile(file: url.lastPathComponent) }
        return project
    }

    /// Returns the room folder. Existence is room.json being present, so saving annotations still
    /// works when some other file in the room is damaged.
    func requireRoom(projectID: UUID, roomID: UUID) throws -> URL {
        try requireProject(projectID)
        guard disk.isRegularFile(disk.roomFile(projectID, roomID)) else { throw PersistenceError.roomNotFound(roomID) }
        return disk.roomDirectory(projectID, roomID)
    }

    private func readRoom(projectID: UUID, roomID: UUID) throws -> RoomRecord {
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        let url = disk.roomFile(projectID, roomID)
        let room = try files.read(RoomRecord.self, from: url)
        guard room.id == roomID, room.projectID == projectID else { throw PersistenceError.corruptFile(file: url.lastPathComponent) }
        return room
    }

    /// Drops IDs whose room.json is gone, for example after a kill during an older delete, so the
    /// next room change repairs project.json. A room with a damaged room.json is kept listed.
    private func dropDanglingRoomIDs(from project: inout Project) {
        let projectID = project.id
        project.roomIDs.removeAll { !disk.isRegularFile(disk.roomFile(projectID, $0)) }
    }

    /// Writes a new room.json, then the project that lists it. If the project cannot be saved the
    /// new room folder is removed again, so no half-created room is left behind.
    private func insertRoom(_ room: RoomRecord, into project: Project) throws {
        let directory = disk.roomDirectory(project.id, room.id)
        try files.writeAtomically(room, to: disk.roomFile(project.id, room.id))
        do {
            try files.writeAtomically(project, to: disk.projectFile(project.id))
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        refreshManifest(project.id)
    }

    /// A damaged room.json hides only that room. Damaged annotations still list the room, with zero
    /// counts, so the user can open it and see the error for that file.
    /// Audit STORE-7: the rooms left out are counted, so the project screen can say so.
    private func roomListing(for project: Project) -> RoomListing {
        var unreadable = 0
        let rooms: [RoomSummary] = project.roomIDs.compactMap { roomID in
            let room: RoomRecord
            do {
                room = try readRoom(projectID: project.id, roomID: roomID)
            } catch {
                // Review of task 98: an id whose room.json is gone (a kill during an older delete, `dropDanglingRoomIDs`)
                // was deleted by the person and has no files, so it isn't counted.
                if disk.isRegularFile(disk.roomFile(project.id, roomID)) { unreadable += 1 }
                AppLog.persistence.error("Skipped room \(roomID.uuidString, privacy: .public) while listing: \(String(describing: error), privacy: .public)")
                return nil
            }
            var annotations: RoomAnnotations?
            do {
                annotations = try disk.readIfPresent(RoomAnnotations.self, from: disk.annotationsFile(project.id, roomID))
            } catch {
                AppLog.persistence.error("Room \(roomID.uuidString, privacy: .public) annotations unreadable while listing: \(String(describing: error), privacy: .public)")
            }
            return RoomSummary(
                room: room,
                samplerCount: annotations?.samplers.count ?? 0,
                hvacCount: annotations?.hvac.count ?? 0,
                photoCount: annotations?.photos.count ?? 0,
                workedDays: workedDays(of: room, annotations: annotations, projectID: project.id)
            )
        }
        return RoomListing(rooms: rooms, unreadable: unreadable)
    }

    /// Task 123: the days of the room's files. A file that can't be read leaves out only its own dates.
    private func workedDays(of room: RoomRecord, annotations: RoomAnnotations?, projectID: UUID) -> WorkedDays {
        let directory = disk.roomDirectory(projectID, room.id)
        var sessions: [CO2Session] = []
        do {
            sessions = try CO2SessionsFile.load(from: directory)
        } catch {
            AppLog.persistence.error("Room \(room.id.uuidString, privacy: .public) readings unreadable while listing: \(String(describing: error), privacy: .public)")
        }
        var openingLog: OpeningStateLog?
        do {
            openingLog = try disk.readIfPresent(OpeningStateLog.self, from: directory.appendingPathComponent(OpeningStateLog.fileName))
        } catch {
            AppLog.persistence.error("Room \(room.id.uuidString, privacy: .public) opening states unreadable while listing: \(String(describing: error), privacy: .public)")
        }
        return ProjectWorkedDays.room(room, annotations: annotations, co2Sessions: sessions, openingLog: openingLog)
    }

    func previousManifest(_ projectID: UUID) -> ProjectManifest? {
        do {
            return try disk.readIfPresent(ProjectManifest.self, from: disk.manifestFile(projectID))
        } catch {
            AppLog.persistence.error("manifest.json of project \(projectID.uuidString, privacy: .public) unreadable, rebuilding it: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    func writeManifest(_ projectID: UUID, reservingPhoto reservation: (roomID: UUID, number: Int)? = nil) throws {
        let project = try readProject(projectID)
        var manifest = disk.makeManifest(for: project, previous: previousManifest(projectID), appVersion: appVersion, updatedAt: currentTime())
        if let reservation, let index = manifest.rooms.firstIndex(where: { $0.roomID == reservation.roomID }) {
            manifest.rooms[index].lastPhotoNumber = max(manifest.rooms[index].lastPhotoNumber, reservation.number)
        }
        try files.writeAtomically(manifest, to: disk.manifestFile(projectID))
    }

    /// The manifest is an inventory derived from the other files. When it cannot be rewritten the
    /// change that was just saved still stands, so the failure is logged instead of reported as a
    /// failed save. The next successful change rewrites it.
    func refreshManifest(_ projectID: UUID) {
        do {
            try writeManifest(projectID)
        } catch {
            AppLog.persistence.error("manifest.json of project \(projectID.uuidString, privacy: .public) not updated: \(String(describing: error), privacy: .public)")
        }
    }
}
