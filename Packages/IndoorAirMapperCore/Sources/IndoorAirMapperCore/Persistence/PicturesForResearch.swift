import Foundation

/// Task 71: a tester sends the saved pictures to the owner without a cable. Settings, Research pictures
/// has a row "Share Pictures for Research"; its sheet lists the projects with their picture counts,
/// and one button packs the chosen projects into ONE zip for the system share sheet.
///
/// What goes in, per room (the rule is `files(inRoomDirectory:)`):
///
///     dataset-frames/     scan pictures with their sidecars (task 59)
///     answered-pictures/  answered vent pictures with their sidecars (task 62)
///     annotations.json, room-geometry.json, hvac-candidates.json
///
/// The last three let the owner project the placed vents into the pictures by pose. annotations.json
/// holds the person's notes and labels on what they placed, and the manifest the project and room
/// names; `noteLine` says so. A picture goes in only if a person let it go on Check pictures, the
/// same decision as the sync (`SyncPeopleBook.lets`), whatever the answer about sending. Nothing else goes in: not room.json or
/// project.json, not the user's own photos/, not world maps, not the model. A manifest names the app build, the date, the projects and rooms with
/// their ids, and the counts. The research export (docs/EXPORT-FORMAT.md) is unchanged.
public enum PicturesForResearch {
    public static let rowTitle = "Share Pictures for Research"
    public static let sheetTitle = "Pictures for research"
    /// Task b110 (the owner, 2026-11-18: "clarify ... this is somehow separate from the automatic upload"): the line under
    /// the row in Settings.
    public static let rowLine = "Makes a file of your approved pictures to send yourself (by AirDrop or email, for example), separate from the automatic upload to LabKey."
    /// Task b110: over the list of projects, so a project's name reads as a project.
    public static let projectsHeader = "Projects"
    public static let shareButtonTitle = "Share"
    public static let noteLine = "Pictures you've checked and room files, with your notes on what you placed in the room. Project and room names are attached as well. Pictures waiting or staying on the iPad aren't in it."
    public static let noProjectsLine = "No projects yet."
    public static let couldNotMakeFileLine = "The file couldn't be made. Try again."
    public static let nothingToShareLine = "No pictures to share."
    public static let checkFirstLine = "Open Review Pictures first: the file includes only pictures you approve."
    public static let checkSectionTitle = PictureReviewText.screenTitle

    static let archivePrefix = "PhotographAir-pictures-"
    static let manifestFileName = "manifest.json"
    static let roomFiles = ["annotations.json", "room-geometry.json", RoomArtifact.hvacCandidates.fileName]
    static let stagingFolderPrefix = "PicturesForResearch-"

    public enum ShareError: Error, Equatable {
        case nothingChosen
        /// The chosen projects hold no picture that can go, so there is no file to make.
        case nothingToShare
        case couldNotWrite
    }

    // MARK: Names and texts

    /// "PhotographAir-pictures-2026-10-11.zip"
    public static func archiveName(date: Date, timeZone: TimeZone = .current) -> String {
        archiveFolderName(date: date, timeZone: timeZone) + ".zip"
    }

    /// The one folder inside the zip.
    public static func archiveFolderName(date: Date, timeZone: TimeZone = .current) -> String {
        archivePrefix + dayText(date, timeZone: timeZone)
    }

    private static func dayText(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04ld-%02ld-%02ld", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    /// Polish pass 2026-11-16: "12 scan pictures, 3 vent pictures", the names of Settings' two picture switches
    /// (Save scan pictures, Save vent pictures), in place of "12 pictures, 3 answered pictures".
    public static func countsLine(pictures: Int, answered: Int) -> String {
        "\(pictures) scan \(pictures == 1 ? "picture" : "pictures"), \(answered) vent \(answered == 1 ? "picture" : "pictures")"
    }

    /// Rounded to whole megabytes (1 MB = 1,000,000 bytes), said before sharing.
    public static func sizeLine(bytes: Int64) -> String {
        guard bytes > 0 else { return "Nothing chosen to share." }
        let megabytes = Int((Double(bytes) / 1_000_000).rounded())
        return megabytes < 1 ? "The file will be under 1 MB." : "The file will be about \(megabytes) MB."
    }

    /// The line under the projects: how big the file will be, or why there is none. `waiting` is
    /// `waitingRooms(in:)` of all the projects.
    public static func footerLine(projects: [PictureShareProject], chosen: [PictureShareProject], waiting: [PictureWaitingRoom]) -> String {
        if canShare(chosen) { return sizeLine(bytes: chosen.reduce(0) { $0 + $1.byteCount }) }
        let chosenIDs = Set(chosen.map(\.id))
        if waiting.contains(where: { chosenIDs.contains($0.projectID) }) { return checkFirstLine }
        return canShare(projects) || !waiting.isEmpty ? sizeLine(bytes: 0) : nothingToShareLine
    }

    /// Share is only on when the file would hold a picture.
    public static func canShare(_ chosen: [PictureShareProject]) -> Bool {
        chosen.contains { $0.pictureCount + $0.answeredPictureCount > 0 }
    }

    /// "3 pictures wait", the count of a room's row on the sheet.
    public static func waitingLine(count: Int) -> String {
        "\(count) \(count == 1 ? "picture waits" : "pictures wait")"
    }

    /// The rooms where looking at the pictures could put something in the file. A room where only
    /// photos or a picture without its sidecar wait isn't one, since those never go in. Each count
    /// is what the room's Check pictures screen shows, so copies count once and photos count too.
    /// This hashes the pictures: not on the main thread.
    public static func waitingRooms(in projects: [PictureShareProject]) -> [PictureWaitingRoom] {
        projects.flatMap { project in
            project.rooms.compactMap { room -> PictureWaitingRoom? in
                guard hasPictureWaitingForTheFile(inRoomDirectory: room.directory) else { return nil }
                let count = PictureReview.tiles(of: PictureReview.waiting(inRoomDirectory: room.directory)).count
                return PictureWaitingRoom(id: room.id, projectID: project.id, name: room.name, directory: room.directory, count: count)
            }
        }
    }

    private static func hasPictureWaitingForTheFile(inRoomDirectory roomDirectory: URL) -> Bool {
        let book = SyncPeopleBook.load(fromDirectory: roomDirectory)
        return [DatasetFrames.folderName, HVACAnsweredPictures.folderName].contains { name in
            let folder = roomDirectory.appendingPathComponent(name, isDirectory: true)
            return pairedFiles(in: folder).filter { $0.hasSuffix(".jpg") }.contains { file in
                guard let hash = try? SyncManifest.sha256(ofFileAt: folder.appendingPathComponent(file)) else { return false }
                return book.decisions[hash] == nil
            }
        }
    }

    // MARK: What is in

    /// Room-relative paths, sorted. Pictures count only with their sidecar, so a picture a stopped
    /// save left behind stays out, and only if a person let them go on Check pictures. Subfolders of
    /// the two picture folders are not followed. This hashes the pictures: not for a view's body.
    public static func files(inRoomDirectory roomDirectory: URL) -> [String] {
        var result: [String] = []
        for folder in [DatasetFrames.folderName, HVACAnsweredPictures.folderName] {
            result += filesLetGo(in: roomDirectory.appendingPathComponent(folder, isDirectory: true), roomDirectory: roomDirectory).map { folder + "/" + $0 }
        }
        for name in roomFiles where isRegularFile(roomDirectory.appendingPathComponent(name)) {
            result.append(name)
        }
        return result.sorted()
    }

    public static func pictureCount(inRoomDirectory roomDirectory: URL) -> Int {
        filesLetGo(in: DatasetFrames.folder(inRoomDirectory: roomDirectory), roomDirectory: roomDirectory).filter { $0.hasSuffix(".jpg") }.count
    }

    public static func answeredPictureCount(inRoomDirectory roomDirectory: URL) -> Int {
        filesLetGo(in: HVACAnsweredPictures.folder(inRoomDirectory: roomDirectory), roomDirectory: roomDirectory).filter { $0.hasSuffix(".jpg") }.count
    }

    /// The sum of the files that would go in.
    public static func byteCount(inRoomDirectory roomDirectory: URL) -> Int64 {
        files(inRoomDirectory: roomDirectory).reduce(Int64(0)) { sum, path in
            let size = (try? FileManager.default.attributesOfItem(atPath: roomDirectory.appendingPathComponent(path).path)[.size] as? NSNumber)?.int64Value
            return sum + (size ?? 0)
        }
    }

    /// A picture that can't be read stays out with its sidecar.
    private static func filesLetGo(in folder: URL, roomDirectory: URL) -> [String] {
        let book = SyncPeopleBook.load(fromDirectory: roomDirectory)
        let stems = pairedFiles(in: folder).filter { $0.hasSuffix(".jpg") }.map { String($0.dropLast(4)) }
        return stems.filter { stem in
            guard let hash = try? SyncManifest.sha256(ofFileAt: folder.appendingPathComponent(stem + ".jpg")) else { return false }
            return book.lets(sha256: hash)
        }.flatMap { [$0 + ".jpg", $0 + ".json"] }
    }

    private static func pairedFiles(in folder: URL) -> [String] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { isRegularFile(folder.appendingPathComponent($0)) }
        let pictures = Set(names.filter { $0.hasSuffix(".jpg") }.map { String($0.dropLast(4)) })
        let sidecars = Set(names.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
        let both = pictures.intersection(sidecars)
        return both.flatMap { [$0 + ".jpg", $0 + ".json"] }
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    // MARK: The projects of the sheet

    /// Every project with its rooms and what it would give. The in-memory store keeps no files,
    /// so it lists projects with zero pictures.
    public static func projects(in store: any ProjectStoring) async -> [PictureShareProject] {
        guard let summaries = try? await store.listProjects() else { return [] }
        var result: [PictureShareProject] = []
        for summary in summaries {
            var rooms: [PictureShareRoom] = []
            for room in (try? await store.roomSummaries(projectID: summary.project.id)) ?? [] {
                guard let directory = await store.roomDirectoryURL(projectID: summary.project.id, roomID: room.room.id) else { continue }
                rooms.append(PictureShareRoom(id: room.room.id, name: room.room.name, directory: directory))
            }
            result.append(PictureShareProject(id: summary.project.id, name: summary.project.name, rooms: rooms))
        }
        return result
    }

    // MARK: The zip

    /// Stages the chosen projects in a private temporary folder. Keeps each finished zip in its
    /// own folder in `directory` so a recipient can still read it after the share sheet closes.
    public static func makeArchive(
        projects: [PictureShareProject], appVersion: String, build: String, date: Date, in directory: URL
    ) throws -> URL {
        guard !projects.isEmpty else { throw ShareError.nothingChosen }
        let fileManager = FileManager.default
        RoomModelExportFolder.removeExports(olderThan: RoomModelExportFolder.keepSeconds, in: directory, now: date)
        let staging = fileManager.temporaryDirectory.appendingPathComponent(stagingFolderPrefix + UUID().uuidString, isDirectory: true)
        let content = staging.appendingPathComponent("content", isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }
        do {
            try fileManager.createDirectory(at: content, withIntermediateDirectories: true)
            var manifestProjects: [PicturesForResearchManifest.ProjectEntry] = []
            for project in projects {
                var manifestRooms: [PicturesForResearchManifest.RoomEntry] = []
                for room in project.rooms {
                    let target = content.appendingPathComponent("projects/\(project.id.uuidString)/rooms/\(room.id.uuidString)", isDirectory: true)
                    manifestRooms.append(try stageRoom(room, into: target))
                }
                manifestProjects.append(.init(id: project.id, name: project.name, rooms: manifestRooms))
            }
            let manifest = PicturesForResearchManifest(appVersion: appVersion, build: build, createdAt: date, projects: manifestProjects)
            // Asked of what was really packed: a mark can change after the sheet read its list.
            guard manifest.pictureCount + manifest.answeredPictureCount > 0 else { throw ShareError.nothingToShare }
            try JSONCoding.encoder().encode(manifest).write(to: content.appendingPathComponent(manifestFileName))

            let stagedArchive = staging.appendingPathComponent(archiveName(date: date))
            try ZipArchiveWriter.createArchive(at: stagedArchive, fromDirectory: content, rootFolderName: archiveFolderName(date: date), modificationDate: date)
            let output = directory.appendingPathComponent(RoomModelExportFolder.ownFolderName(at: date), isDirectory: true)
            let archive = output.appendingPathComponent(stagedArchive.lastPathComponent)
            do {
                try fileManager.createDirectory(at: output, withIntermediateDirectories: true)
                try fileManager.moveItem(at: stagedArchive, to: archive)
                return archive
            } catch {
                try? fileManager.removeItem(at: output)
                throw error
            }
        } catch let error as ShareError {
            throw error
        } catch {
            AppLog.export.error("Pictures zip failed: \(String(describing: error), privacy: .public)")
            throw ShareError.couldNotWrite
        }
    }

    private static func stageRoom(_ room: PictureShareRoom, into target: URL) throws -> PicturesForResearchManifest.RoomEntry {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        guard SyncManifest.isDirectory(room.directory) else { throw ShareError.couldNotWrite }
        var metadataCount = 0
        for name in roomFiles {
            let source = room.directory.appendingPathComponent(name)
            guard isRegularFile(source) else { continue }
            let output = target.appendingPathComponent(name)
            if name == "annotations.json" {
                // This archive carries scan and vent pictures. Room photos and their notes belong to the room export.
                guard var annotations = try? FileStore().read(RoomAnnotations.self, from: source) else { continue }
                annotations.photos = []
                for index in annotations.hvac.indices {
                    annotations.hvac[index].referencePhotoID = nil
                }
                // Review 2 of task 101 (minor 3): then through the same rule as every other file, so a key the sync ever
                // keeps back from annotations.json stays out of the zip too.
                let trimmed = output.appendingPathExtension("trimmed")
                try JSONCoding.encoder().encode(annotations).write(to: trimmed)
                defer { try? fileManager.removeItem(at: trimmed) }
                guard try stageLeaving(trimmed, relativePath: name, to: output) else { continue }
            } else if !(try stageLeaving(source, relativePath: name, to: output)) {
                continue
            }
            metadataCount += 1
        }
        let book = SyncPeopleBook.load(fromDirectory: room.directory)
        let pictures = try stagePictures(in: DatasetFrames.folderName, from: room.directory, into: target, book: book)
        let answered = try stagePictures(in: HVACAnsweredPictures.folderName, from: room.directory, into: target, book: book)
        return .init(id: room.id, name: room.name, pictureCount: pictures, answeredPictureCount: answered,
                     fileCount: metadataCount + 2 * (pictures + answered))
    }

    /// Review of task 101 (must fix 1): a file goes into the zip as it may leave the iPad, by the sync's own rule
    /// (`SyncManifest.leavingBytes`): no feature prints, and no camera time since the iPad started in scan picture
    /// sidecars. Vent candidates carried in an hvac-candidates.json written before task b98 keep their old seen times,
    /// as the sync sends them (docs/SYNC.md). False when it can't be read, so it stays out, as the sync leaves it out.
    private static func stageLeaving(_ source: URL, relativePath: String, to output: URL) throws -> Bool {
        switch SyncManifest.leavingBytes(ofFileAt: source, relativePath: relativePath) {
        case .asItIs:
            try FileManager.default.copyItem(at: source, to: output)
        case .bytes(let data):
            try data.write(to: output, options: .withoutOverwriting)
        case .unreadable:
            return false
        }
        return true
    }

    /// Check the private copy, so a picture replaced while packing cannot inherit the old approval.
    private static func stagePictures(in folder: String, from room: URL, into target: URL, book: SyncPeopleBook) throws -> Int {
        let fileManager = FileManager.default
        let sourceFolder = room.appendingPathComponent(folder, isDirectory: true)
        guard SyncManifest.isDirectory(sourceFolder) else { return 0 }
        let targetFolder = target.appendingPathComponent(folder, isDirectory: true)
        let pictures = pairedFiles(in: sourceFolder).filter { $0.hasSuffix(".jpg") }
        guard !pictures.isEmpty else { return 0 }
        try fileManager.createDirectory(at: targetFolder, withIntermediateDirectories: true)
        var count = 0
        for picture in pictures {
            let staged = targetFolder.appendingPathComponent(picture)
            try fileManager.copyItem(at: sourceFolder.appendingPathComponent(picture), to: staged)
            guard isRegularFile(staged), let hash = try? SyncManifest.sha256(ofFileAt: staged), book.lets(sha256: hash) else {
                try fileManager.removeItem(at: staged)
                continue
            }
            let sidecar = String(picture.dropLast(4)) + ".json"
            let stagedSidecar = targetFolder.appendingPathComponent(sidecar)
            let wrote = try stageLeaving(sourceFolder.appendingPathComponent(sidecar), relativePath: folder + "/" + sidecar, to: stagedSidecar)
            guard wrote, isRegularFile(stagedSidecar) else {
                try fileManager.removeItem(at: staged)
                if fileManager.fileExists(atPath: stagedSidecar.path) { try fileManager.removeItem(at: stagedSidecar) }
                continue
            }
            count += 1
        }
        return count
    }
}

public struct PictureShareRoom: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var directory: URL
    /// What the sheet shows, worked out once here since it hashes the pictures. The zip asks again
    /// when it packs (`PicturesForResearch.files`).
    public let pictureCount: Int
    public let answeredPictureCount: Int
    public let byteCount: Int64

    public init(id: UUID, name: String, directory: URL) {
        self.id = id
        self.name = name
        self.directory = directory
        pictureCount = PicturesForResearch.pictureCount(inRoomDirectory: directory)
        answeredPictureCount = PicturesForResearch.answeredPictureCount(inRoomDirectory: directory)
        byteCount = PicturesForResearch.byteCount(inRoomDirectory: directory)
    }
}

/// A room with pictures that could go in the file once someone has looked at them.
public struct PictureWaitingRoom: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var projectID: UUID
    public var name: String
    public var directory: URL
    /// What its Check pictures screen shows.
    public var count: Int
}

public struct PictureShareProject: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var rooms: [PictureShareRoom]

    public init(id: UUID, name: String, rooms: [PictureShareRoom]) {
        self.id = id
        self.name = name
        self.rooms = rooms
    }

    public var pictureCount: Int { rooms.reduce(0) { $0 + $1.pictureCount } }
    public var answeredPictureCount: Int { rooms.reduce(0) { $0 + $1.answeredPictureCount } }
    public var byteCount: Int64 { rooms.reduce(Int64(0)) { $0 + $1.byteCount } }
}

/// manifest.json at the top of the zip.
public struct PicturesForResearchManifest: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public struct RoomEntry: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var pictureCount: Int
        public var answeredPictureCount: Int
        public var fileCount: Int
    }

    public struct ProjectEntry: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var rooms: [RoomEntry]
    }

    public var schemaVersion = PicturesForResearchManifest.currentSchemaVersion
    public var appVersion: String
    public var build: String
    public var createdAt: Date
    public var projects: [ProjectEntry]

    public var pictureCount: Int { projects.reduce(0) { $0 + $1.rooms.reduce(0) { $0 + $1.pictureCount } } }
    public var answeredPictureCount: Int { projects.reduce(0) { $0 + $1.rooms.reduce(0) { $0 + $1.answeredPictureCount } } }

    public init(appVersion: String, build: String, createdAt: Date, projects: [ProjectEntry]) {
        self.appVersion = appVersion
        self.build = build
        self.createdAt = createdAt
        self.projects = projects
    }
}
