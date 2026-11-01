import Foundation

/// Task 71: a tester sends the saved pictures to the owner without a cable. Settings, Diagnostics
/// has a row "Share pictures for research"; its sheet lists the projects with their picture counts,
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
/// names; `noteLine` says so. Which pictures go in is `PictureShareRule`. Nothing else goes in: not room.json or
/// project.json, not the user's own photos/, not world maps, not the model. A manifest names the app build, the date, the projects and rooms with
/// their ids, and the counts. The research export (docs/EXPORT-FORMAT.md) is unchanged.
public enum PicturesForResearch {
    public static let rowTitle = "Share pictures for research"
    public static let sheetTitle = "Pictures for research"
    public static let shareButtonTitle = "Share"
    public static let noteLine = "Pictures you've checked and room files, with your notes on what you placed in the room. Project and room names go too. Pictures waiting or staying on the iPad aren't in it."
    /// For someone who isn't sending to the lab, who has no Check pictures screen to go to.
    public static let noteLineSendingOff = "Your pictures and room files, with your notes on what you placed in the room. Project and room names go too. Pictures marked to stay on this iPad aren't in it, so look through the file before you share it."
    public static let noProjectsLine = "No projects yet."
    public static let nothingToShareLine = "There are no pictures to share."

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

    public static func countsLine(pictures: Int, answered: Int) -> String {
        "\(pictures) \(pictures == 1 ? "picture" : "pictures"), \(answered) answered \(answered == 1 ? "picture" : "pictures")"
    }

    /// Rounded to whole megabytes (1 MB = 1,000,000 bytes), said before sharing.
    public static func sizeLine(bytes: Int64) -> String {
        guard bytes > 0 else { return "Nothing chosen to share." }
        let megabytes = Int((Double(bytes) / 1_000_000).rounded())
        return megabytes < 1 ? "The file will be under 1 MB." : "The file will be about \(megabytes) MB."
    }

    public static func noteLine(for rule: PictureShareRule) -> String {
        switch rule {
        case .onlyLetGo: return noteLine
        case .allButMarkedToStay: return noteLineSendingOff
        }
    }

    /// The line under the projects: how big the file will be, or why there is none.
    public static func footerLine(projects: [PictureShareProject], chosen: [PictureShareProject]) -> String {
        if canShare(chosen) { return sizeLine(bytes: chosen.reduce(0) { $0 + $1.byteCount }) }
        return canShare(projects) ? sizeLine(bytes: 0) : nothingToShareLine
    }

    /// Share is only on when the file would hold a picture.
    public static func canShare(_ chosen: [PictureShareProject]) -> Bool {
        chosen.contains { $0.pictureCount + $0.answeredPictureCount > 0 }
    }

    // MARK: What is in

    /// Room-relative paths, sorted. Pictures count only with their sidecar, so a picture a stopped
    /// save left behind stays out, and only if `rule` lets them in. Subfolders of the two picture
    /// folders are not followed. This hashes the pictures: not for a view's body.
    public static func files(inRoomDirectory roomDirectory: URL, rule: PictureShareRule = .onlyLetGo) -> [String] {
        var result: [String] = []
        for folder in [DatasetFrames.folderName, HVACAnsweredPictures.folderName] {
            result += filesLetGo(in: roomDirectory.appendingPathComponent(folder, isDirectory: true), roomDirectory: roomDirectory, rule: rule).map { folder + "/" + $0 }
        }
        for name in roomFiles where isRegularFile(roomDirectory.appendingPathComponent(name)) {
            result.append(name)
        }
        return result.sorted()
    }

    public static func pictureCount(inRoomDirectory roomDirectory: URL, rule: PictureShareRule = .onlyLetGo) -> Int {
        filesLetGo(in: DatasetFrames.folder(inRoomDirectory: roomDirectory), roomDirectory: roomDirectory, rule: rule).filter { $0.hasSuffix(".jpg") }.count
    }

    public static func answeredPictureCount(inRoomDirectory roomDirectory: URL, rule: PictureShareRule = .onlyLetGo) -> Int {
        filesLetGo(in: HVACAnsweredPictures.folder(inRoomDirectory: roomDirectory), roomDirectory: roomDirectory, rule: rule).filter { $0.hasSuffix(".jpg") }.count
    }

    /// The sum of the files that would go in.
    public static func byteCount(inRoomDirectory roomDirectory: URL, rule: PictureShareRule = .onlyLetGo) -> Int64 {
        files(inRoomDirectory: roomDirectory, rule: rule).reduce(Int64(0)) { sum, path in
            let size = (try? FileManager.default.attributesOfItem(atPath: roomDirectory.appendingPathComponent(path).path)[.size] as? NSNumber)?.int64Value
            return sum + (size ?? 0)
        }
    }

    /// A picture that can't be read stays out with its sidecar.
    private static func filesLetGo(in folder: URL, roomDirectory: URL, rule: PictureShareRule) -> [String] {
        let book = SyncPeopleBook.load(fromDirectory: roomDirectory)
        let stems = pairedFiles(in: folder).filter { $0.hasSuffix(".jpg") }.map { String($0.dropLast(4)) }
        return stems.filter { stem in
            guard let hash = try? SyncManifest.sha256(ofFileAt: folder.appendingPathComponent(stem + ".jpg")) else { return false }
            return rule.lets(sha256: hash, book: book)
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
    public static func projects(in store: any ProjectStoring, rule: PictureShareRule = .onlyLetGo) async -> [PictureShareProject] {
        guard let summaries = try? await store.listProjects() else { return [] }
        var result: [PictureShareProject] = []
        for summary in summaries {
            var rooms: [PictureShareRoom] = []
            for room in (try? await store.roomSummaries(projectID: summary.project.id)) ?? [] {
                guard let directory = await store.roomDirectoryURL(projectID: summary.project.id, roomID: room.room.id) else { continue }
                rooms.append(PictureShareRoom(id: room.room.id, name: room.room.name, directory: directory, rule: rule))
            }
            result.append(PictureShareProject(id: summary.project.id, name: summary.project.name, rooms: rooms))
        }
        return result
    }

    // MARK: The zip

    /// Stages the chosen projects in a private folder under the temporary directory, zips them into
    /// `directory`, and removes the staging folder. Returns the zip. The caller removes the zip
    /// after the share sheet closes.
    public static func makeArchive(
        projects: [PictureShareProject], appVersion: String, build: String, date: Date, in directory: URL
    ) throws -> URL {
        guard !projects.isEmpty else { throw ShareError.nothingChosen }
        let fileManager = FileManager.default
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
                    let paths = files(inRoomDirectory: room.directory, rule: room.rule)
                    for path in paths {
                        let destination = target.appendingPathComponent(path)
                        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try fileManager.copyItem(at: room.directory.appendingPathComponent(path), to: destination)
                    }
                    manifestRooms.append(.init(
                        id: room.id, name: room.name, pictureCount: pictureCount(inRoomDirectory: room.directory, rule: room.rule),
                        answeredPictureCount: answeredPictureCount(inRoomDirectory: room.directory, rule: room.rule), fileCount: paths.count
                    ))
                }
                manifestProjects.append(.init(id: project.id, name: project.name, rooms: manifestRooms))
            }
            let manifest = PicturesForResearchManifest(appVersion: appVersion, build: build, createdAt: date, projects: manifestProjects)
            // Asked of what was really packed: a mark can change after the sheet read its list.
            guard manifest.pictureCount + manifest.answeredPictureCount > 0 else { throw ShareError.nothingToShare }
            try JSONCoding.encoder().encode(manifest).write(to: content.appendingPathComponent(manifestFileName))

            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let archive = directory.appendingPathComponent(archiveName(date: date))
            try? fileManager.removeItem(at: archive)
            try ZipArchiveWriter.createArchive(at: archive, fromDirectory: content, rootFolderName: archiveFolderName(date: date), modificationDate: date)
            return archive
        } catch let error as ShareError {
            throw error
        } catch {
            AppLog.export.error("Pictures zip failed: \(String(describing: error), privacy: .public)")
            throw ShareError.couldNotWrite
        }
    }
}

/// Which pictures a share holds. Sharing is the person's own action and goes where they send it,
/// so a picture marked "Stays on this iPad" never goes in, whichever the rule.
public enum PictureShareRule: Sendable, Equatable {
    /// Someone sending to the lab has the Check pictures screen: only pictures they let go, the
    /// same decision as the sync (`SyncPeopleBook.lets`).
    case onlyLetGo
    /// Someone who said no to sending, or turned it off, has no Check pictures screen, so nothing
    /// new can ever be let go. The same rule as an export (`SyncPeopleBook.keepsOnThisIPad`, see
    /// docs/EXPORT-FORMAT.md): a picture nobody decided about goes, and they choose where.
    case allButMarkedToStay

    public init(sendingDeclined: Bool) {
        self = sendingDeclined ? .allButMarkedToStay : .onlyLetGo
    }

    func lets(sha256: String, book: SyncPeopleBook) -> Bool {
        switch self {
        case .onlyLetGo: return book.lets(sha256: sha256)
        case .allButMarkedToStay: return !book.keepsOnThisIPad(sha256: sha256)
        }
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
    public let rule: PictureShareRule

    public init(id: UUID, name: String, directory: URL, rule: PictureShareRule = .onlyLetGo) {
        self.id = id
        self.name = name
        self.directory = directory
        self.rule = rule
        pictureCount = PicturesForResearch.pictureCount(inRoomDirectory: directory, rule: rule)
        answeredPictureCount = PicturesForResearch.answeredPictureCount(inRoomDirectory: directory, rule: rule)
        byteCount = PicturesForResearch.byteCount(inRoomDirectory: directory, rule: rule)
    }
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
