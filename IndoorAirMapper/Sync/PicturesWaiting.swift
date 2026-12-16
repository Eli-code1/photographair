import Foundation
import Observation
import IndoorAirMapperCore

/// Task b114 (the owner, 2026-11-20: "I forgot to check pictures"): how many pictures of each room wait for a person's
/// check, for the project screen's line and the Settings status (`PictureCheckReminder`). Counted when those screens
/// show, never on a timer. Cheap: only the picture folders are listed, and a picture is hashed only when it's new or
/// changed (the hash cache is shared with the look ahead). It counts and reminds; it never decides about a picture.
@MainActor @Observable final class PicturesWaiting {
    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored let hashes: PictureHashCache
    /// Every room counted so far, by project, in the order of the project screen.
    private(set) var roomsByProject: [UUID: [PictureCheckReminder.Room]] = [:]
    /// Check Pictures on the scan-finished screen: the room screen opens the check as soon as it shows.
    @ObservationIgnored private var pendingCheck: PictureCheckReminder.PendingCheck?

    init(store: any ProjectStoring, hashes: PictureHashCache) {
        self.store = store
        self.hashes = hashes
    }

    /// The rooms of the project that remind, in its order.
    func rooms(ofProject projectID: UUID, sendsToLab: Bool) -> [PictureCheckReminder.Room] {
        PictureCheckReminder.rooms(roomsByProject[projectID] ?? [], sendsToLab: sendsToLab)
    }

    /// How many pictures wait in every project, for Settings.
    func total(sendsToLab: Bool) -> Int {
        PictureCheckReminder.total(roomsByProject.values.flatMap { $0 }, sendsToLab: sendsToLab)
    }

    /// Counts every room of every project (Settings).
    func refreshAll() async {
        guard let projects = try? await store.listProjects() else { return }
        for summary in projects { await refresh(projectID: summary.project.id) }
        // The line review of 2026-12-16: a deleted project's pictures are gone, so they no longer count.
        let listed = Set(projects.map(\.project.id))
        roomsByProject = roomsByProject.filter { listed.contains($0.key) }
    }

    /// Counts the rooms of one project (the project screen).
    func refresh(projectID: UUID) async {
        guard let summaries = try? await store.roomSummaries(projectID: projectID) else { return }
        var folders: [(roomID: UUID, name: String, directory: URL?)] = []
        for summary in summaries {
            folders.append((summary.id, summary.room.name, await directory(projectID: projectID, roomID: summary.id, name: summary.room.name, in: summaries)))
        }
        let hashes = hashes
        let snapshot = folders
        let rooms = await Task.detached(priority: .utility) {
            snapshot.map { folder in
                guard let directory = folder.directory else {
                    return PictureCheckReminder.Room(projectID: projectID, roomID: folder.roomID, name: folder.name, waiting: 0, staysOnThisIPad: false)
                }
                return PictureCheckReminder.Room(projectID: projectID, roomID: folder.roomID, name: folder.name,
                                                 waiting: PictureReview.waitingCount(inRoomDirectory: directory, hashes: hashes),
                                                 staysOnThisIPad: SyncOffMarks.roomStays(roomDirectory: directory))
            }
        }.value
        roomsByProject[projectID] = rooms
    }

    /// The room's folder, where Check Pictures reads and writes.
    func directory(projectID: UUID, roomID: UUID) async -> URL? {
        #if DEBUG
        if let seeded = PictureReviewSeeder.directory { return seeded }
        #endif
        return await store.roomDirectoryURL(projectID: projectID, roomID: roomID)
    }

    private func directory(projectID: UUID, roomID: UUID, name: String, in summaries: [RoomSummary]) async -> URL? {
        #if DEBUG
        // UI tests (`-seedPictureReview`): the in-memory store has no folders, and every room screen shows the made-up
        // folder. It counts once, for the seeded test room (or the project's first room).
        if let seeded = PictureReviewSeeder.directory {
            let chosen = summaries.first { $0.room.name == HVACCandidateSeeder.roomName } ?? summaries.first
            return chosen?.id == roomID ? seeded : nil
        }
        #endif
        return await store.roomDirectoryURL(projectID: projectID, roomID: roomID)
    }

    /// The scan-finished screen: how many pictures of the room wait, or 0 when it doesn't remind (sending is off, or
    /// the room stays on this iPad).
    func waiting(projectID: UUID, roomID: UUID, sendsToLab: Bool) async -> Int {
        guard sendsToLab, let directory = await directory(projectID: projectID, roomID: roomID) else { return 0 }
        let hashes = hashes
        let (count, stays) = await Task.detached(priority: .utility) {
            (PictureReview.waitingCount(inRoomDirectory: directory, hashes: hashes), SyncOffMarks.roomStays(roomDirectory: directory))
        }.value
        return PictureCheckReminder.reminds(sendsToLab: sendsToLab, waiting: count, staysOnThisIPad: stays) ? count : 0
    }

    /// Check Pictures on the scan-finished screen closes the scan; the room screen asks this when it shows.
    func askToOpenCheck(roomID: UUID) {
        pendingCheck = PictureCheckReminder.PendingCheck(roomID: roomID, askedAt: Date())
    }

    /// True once, for the room the scan-finished screen asked for, soon after it asked.
    func takePendingCheck(roomID: UUID) -> Bool {
        guard let pendingCheck, pendingCheck.opens(roomID: roomID, at: Date()) else { return false }
        self.pendingCheck = nil
        return true
    }
}
