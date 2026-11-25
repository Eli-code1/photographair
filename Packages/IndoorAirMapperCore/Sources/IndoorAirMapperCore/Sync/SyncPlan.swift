import Foundation

/// Task 88: what one run sends, built from every project and every room on the iPad. With empty
/// send records (the first run after an install, or after an update that renamed the files in the
/// lab) that is everything the iPad holds, the owner's past scans too.
///
/// The order (docs/SYNC.md): projects oldest first, each project's own file before its rooms, the
/// rooms in the project's order, and inside a room the manifest's order (`SyncManifest`). What a
/// record holds is left out. `listsWaiting` names the lists that still want rows, in the order the
/// engine appends them.
public struct SyncPlan: Sendable {
    public struct Room: Sendable {
        public let project: Project
        public let room: RoomRecord
        public let samplerCount: Int
        public let ventCount: Int
        public let directory: URL
        public let manifest: [SyncFile]
        public let record: SendRecord
        /// The owner, 2026-10-27: the pictures nobody has let go on Check pictures yet, or that stay,
        /// left out of `manifest` and kept on the iPad (`SyncPeopleFilter`).
        public var picturesKeptBack = 0

        public var unsent: [SyncFile] { record.unsent(from: manifest) }

        /// Pictures, RoomVersions, VentVersions, SamplerVersions, CO2Readings, those that still want rows.
        public var listsWaiting: [SyncList] {
            var lists: [SyncList] = []
            let picturesWaiting = !record.picturesWithoutRows.isEmpty || unsent.contains { $0.kind.pictureKind != nil }
            if picturesWaiting { lists.append(.pictures) }
            if let hash = hash(of: "room.json"), record.needsRows(of: .roomVersions, sourceHash: hash) { lists.append(.roomVersions) }
            if let hash = hash(of: "annotations.json") {
                if record.needsRows(of: .ventVersions, sourceHash: hash) { lists.append(.ventVersions) }
                if record.needsRows(of: .samplerVersions, sourceHash: hash) { lists.append(.samplerVersions) }
            }
            if let readings = manifest.first(where: { $0.kind == .sensor }), !record.isSent(readings) || record.co2ReadingsSent == nil {
                lists.append(.co2Readings)
            }
            return lists
        }

        public func hash(of relativePath: String) -> String? {
            manifest.first { $0.relativePath == relativePath }?.sourceSHA256
        }
    }

    public struct ProjectItem: Sendable {
        public let project: Project
        public let directory: URL
        public let manifest: [SyncFile]
        public let record: SendRecord
        public let rooms: [Room]

        public var unsent: [SyncFile] { record.unsent(from: manifest) }

        public var listsWaiting: [SyncList] {
            guard let hash = manifest.first(where: { $0.relativePath == "project.json" })?.sha256, record.needsRows(of: .projectVersions, sourceHash: hash) else { return [] }
            return [.projectVersions]
        }
    }

    public let projects: [ProjectItem]
    /// Task b85a: what the marks of the off time kept out of this plan (`SyncOffMarks`).
    public let held: SyncOffSweep.Result
    /// Task 90: the finished background uploads this plan wrote into the records, for
    /// `SyncHandoffBook.forgetFinished`.
    public let handoffApplied: [String]

    /// Every file of the run, in the order it goes.
    public var unsentFiles: [SyncFile] {
        projects.flatMap { project in project.unsent + project.rooms.flatMap(\.unsent) }
    }

    public var filesLeft: Int { unsentFiles.count }

    public init(projects: [ProjectItem], handoffApplied: [String] = [], held: SyncOffSweep.Result = SyncOffSweep.Result()) {
        self.projects = projects
        self.handoffApplied = handoffApplied
        self.held = held
    }

    /// Reads every project and room of the store, their files and their records. A room the store
    /// has no folder for is skipped. The project's folder is the one above its rooms' folder, so a
    /// project without rooms has nothing to send yet.
    ///
    /// Task 90: `handoff` is the book of the background uploads. A finished one is written into its
    /// room's record (and the record saved); one still uploading is left out of the manifest, so the
    /// ordinary path does not send it twice.
    ///
    /// `onlyCheckedPictures`: a picture goes only once a person let it go on Check pictures
    /// (`SyncPeopleFilter`). The engine always asks for it; the tests of the plan alone don't.
    ///
    /// Task b85a: whatever was recorded while Send to the lab was off stays out (`SyncOffMarks`): a
    /// marked room is not read at all, a project made while off is left out with all its rooms, and a
    /// project whose details were saved while off keeps project.json (and its rows) back.
    ///
    /// Task 88 (code audit APP-3, SYNC-13): the made up demo project stays on the iPad (`isTheDemo`), unless
    /// `includesTheDemo` (the check against the lab sends it on purpose, in a store of its own).
    public static func make(store: any ProjectStoring, deviceID: String, handoff: SyncHandoffBook = SyncHandoffBook(), onlyCheckedPictures: Bool = false,
                            includesTheDemo: Bool = false, hashes: PictureHashCache? = nil) async throws -> SyncPlan {
        let summaries = try await store.listProjects().sorted {
            ($0.project.createdAt, $0.project.id.uuidString) < ($1.project.createdAt, $1.project.id.uuidString)
        }
        var projects: [ProjectItem] = []
        var applied: [String] = []
        var held = SyncOffSweep.Result()
        /// The record of a folder with the finished background uploads written in, and the manifest
        /// without the ones still uploading.
        func handed(_ manifest: [SyncFile], directory: URL) -> (manifest: [SyncFile], record: SendRecord) {
            var record = SendRecord.load(fromDirectory: directory)
            let done = handoff.apply(to: &record, manifest: manifest)
            if !done.isEmpty, (try? record.save(toDirectory: directory)) != nil { applied += done }
            return (handoff.withoutPending(manifest), record)
        }
        for summary in summaries {
            if !includesTheDemo, isTheDemo(summary.project) { continue }
            let projectID = summary.project.id
            var rooms: [Room] = []
            var hadRoom = false
            var projectDirectory = await store.projectDirectoryURL(projectID: projectID)
            if let projectDirectory, SyncOffMarks.projectHold(projectDirectory: projectDirectory) == .everything {
                held.projects += 1
                continue
            }
            for room in try await store.roomSummaries(projectID: projectID) {
                guard let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.room.id) else { continue }
                if projectDirectory == nil { projectDirectory = directory.deletingLastPathComponent().deletingLastPathComponent() }
                hadRoom = true
                if SyncOffMarks.roomStays(roomDirectory: directory) {
                    held.rooms += 1
                    continue
                }
                let roomID = room.room.id
                var manifest = await Task.detached { SyncManifest.files(forRoomDirectory: directory, deviceID: deviceID, projectID: projectID, roomID: roomID, hashes: hashes) }.value
                var keptBack = 0
                if onlyCheckedPictures {
                    (manifest, keptBack) = SyncPeopleFilter.apply(manifest, directory: directory)
                }
                let roomFiles = handed(manifest, directory: directory)
                var item = Room(
                    project: summary.project, room: room.room, samplerCount: room.samplerCount, ventCount: room.hvacCount,
                    directory: directory, manifest: roomFiles.manifest, record: roomFiles.record
                )
                item.picturesKeptBack = keptBack
                rooms.append(item)
            }
            guard let projectDirectory else { continue }
            // A project whose own folder the store can't name: its rooms' folder says it.
            switch SyncOffMarks.projectHold(projectDirectory: projectDirectory) {
            case .everything:
                held.projects += 1
                continue
            case .details, .none:
                break
            }
            // A project without a room has nothing to send yet (as before the store could name its folder).
            guard hadRoom else { continue }
            var manifest = await Task.detached { SyncManifest.files(forProjectDirectory: projectDirectory, deviceID: deviceID, projectID: projectID, hashes: hashes) }.value
            if SyncOffMarks.projectHold(projectDirectory: projectDirectory) == .details {
                held.projectDetails += 1
                manifest = []
            }
            let projectFiles = handed(manifest, directory: projectDirectory)
            projects.append(ProjectItem(project: summary.project, directory: projectDirectory, manifest: projectFiles.manifest, record: projectFiles.record, rooms: rooms))
        }
        return SyncPlan(projects: projects, handoffApplied: applied, held: held)
    }

    /// Task 88: the made up demo project, by the fixed id every iPad's copy shares. Nobody recorded it.
    public static func isTheDemo(_ project: Project) -> Bool {
        project.id.uuidString.lowercased() == DemoClassroom.FixedID.project.lowercased()
    }
}
