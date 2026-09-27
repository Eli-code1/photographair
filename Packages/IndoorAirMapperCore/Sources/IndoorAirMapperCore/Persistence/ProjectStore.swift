import Foundation

/// The disk-backed `ProjectStoring` used by the app (spec §70, §74, §94, §95).
///
/// Every file is written through `FileStore`, so a kill, a full disk, or a failed validation keeps
/// the previous complete file. One damaged project never hides the others: `listProjects()` skips
/// it and logs, and opening it reports which file is damaged. Behavior matches
/// `InMemoryProjectStore` wherever both make sense; `ProjectStoringConformanceTests` holds both
/// stores to the same assertions.
///
/// Methods do no `await` inside, so each one runs start to finish without another call interleaving.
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
        try prepare()
        var summaries: [ProjectSummary] = []
        for id in try disk.projectIDsOnDisk() {
            do {
                let project = try readProject(id)
                let rooms = roomSummaries(for: project)
                summaries.append(ProjectSummary(
                    project: project,
                    roomCount: rooms.count,
                    samplerCount: rooms.reduce(0) { $0 + $1.samplerCount },
                    hvacCount: rooms.reduce(0) { $0 + $1.hvacCount }
                ))
            } catch {
                AppLog.persistence.error("Skipped project \(id.uuidString, privacy: .public) while listing: \(String(describing: error), privacy: .public)")
            }
        }
        return summaries.sorted { lhs, rhs in
            if lhs.project.updatedAt != rhs.project.updatedAt { return lhs.project.updatedAt > rhs.project.updatedAt }
            if lhs.project.createdAt != rhs.project.createdAt { return lhs.project.createdAt > rhs.project.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    public func createProject(_ draft: ProjectDraft) async throws -> Project {
        try prepare()
        let timestamp = currentTime()
        let project = Project(
            name: try Self.requiredName(draft.name, what: "Project"),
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
        _ = try Self.requiredName(project.name, what: "Project")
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
        let room = RoomRecord(projectID: projectID, name: try Self.requiredName(name, what: "Room"), createdAt: timestamp, updatedAt: timestamp)
        project.roomIDs.append(room.id)
        project.updatedAt = timestamp
        try insertRoom(room, into: project)
        return try readRoom(projectID: projectID, roomID: room.id)
    }

    public func roomSummaries(projectID: UUID) async throws -> [RoomSummary] {
        try prepare()
        return roomSummaries(for: try readProject(projectID))
    }

    public func loadRoom(projectID: UUID, roomID: UUID) async throws -> RoomRecord {
        try prepare()
        return try readRoom(projectID: projectID, roomID: roomID)
    }

    /// Inserts or replaces. A new room is appended to its project's `roomIDs`.
    public func saveRoom(_ room: RoomRecord) async throws {
        try prepare()
        var project = try readProject(room.projectID)
        _ = try Self.requiredName(room.name, what: "Room")
        let isNewRoom = !disk.isRegularFile(disk.roomFile(room.projectID, room.id))
        if isNewRoom {
            // A room ID belongs to one project, as in the in-memory store, so a room is never duplicated.
            guard try !disk.projectIDsOnDisk().contains(where: { disk.isRegularFile(disk.roomFile($0, room.id)) }) else {
                throw PersistenceError.roomNotFound(room.id)
            }
        }
        let listsRoom = project.roomIDs.contains(room.id)
        if !listsRoom { project.roomIDs.append(room.id) }
        if isNewRoom {
            try insertRoom(room, into: project)
            return
        }
        try files.writeAtomically(room, to: disk.roomFile(room.projectID, room.id))
        if !listsRoom { try files.writeAtomically(project, to: disk.projectFile(project.id)) }
        refreshManifest(project.id)
    }

    /// The folder is moved aside first and put back if project.json cannot be updated, so a failed
    /// delete changes nothing.
    public func deleteRoom(projectID: UUID, roomID: UUID) async throws {
        try prepare()
        var project = try readProject(projectID)
        let directory = try requireRoom(projectID: projectID, roomID: roomID)
        let aside = try disk.moveAside(directory, file: "room.json")
        project.roomIDs.removeAll { $0 == roomID }
        project.updatedAt = currentTime()
        do {
            try files.writeAtomically(project, to: disk.projectFile(projectID))
        } catch {
            disk.restore(aside, to: directory)
            throw error
        }
        disk.discard(aside)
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
    private func roomSummaries(for project: Project) -> [RoomSummary] {
        project.roomIDs.compactMap { roomID in
            let room: RoomRecord
            do {
                room = try readRoom(projectID: project.id, roomID: roomID)
            } catch {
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
                photoCount: annotations?.photos.count ?? 0
            )
        }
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

    // Same rules as InMemoryProjectStore, which keeps its copies private.

    private static func requiredName(_ name: String, what: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PersistenceError.invalidData(reason: "\(what) name is required.") }
        return trimmed
    }

    /// Accepts "heic" or ".heic". ASCII letters and digits only, so the extension cannot smuggle in a path.
    static func validatedExtension(_ fileExtension: String) throws -> String {
        let trimmed = fileExtension.hasPrefix(".") ? String(fileExtension.dropFirst()) : fileExtension
        guard !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII }) else {
            throw PersistenceError.invalidData(reason: "The file type \"\(fileExtension)\" is not supported.")
        }
        return trimmed
    }
}
