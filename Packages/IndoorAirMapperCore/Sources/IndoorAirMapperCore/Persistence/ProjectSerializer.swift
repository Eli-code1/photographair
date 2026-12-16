import Foundation

/// The on-disk shape of a project (spec §70, plus room-geometry.json and training/ per room):
///
///     <root>/Projects/<project-id>/project.json
///                                  manifest.json
///                                  rooms/<room-id>/room.json, annotations.json, airflow.json,
///                                                  room-geometry.json, artifacts, photos/, training/
///
/// Folder names are canonical uppercase UUID strings. Anything else in these folders is ignored.
struct ProjectSerializer: Sendable {
    /// Prefix of a folder that is being deleted. Deleting starts with an atomic rename to this name,
    /// so a kill during a long recursive delete never leaves a half-deleted project that still lists.
    static let deletingPrefix = ".deleting-"

    let projectsDirectory: URL
    /// hvac-answers.json: one file for the whole app, next to Projects/ (Task 33).
    let hvacAnswerLogFile: URL
    private let fileStore = FileStore()

    init(rootDirectory: URL) {
        projectsDirectory = rootDirectory.appendingPathComponent("Projects", isDirectory: true)
        hvacAnswerLogFile = rootDirectory.appendingPathComponent(HVACAnswerLog.fileName)
    }

    // MARK: Layout

    func projectDirectory(_ projectID: UUID) -> URL {
        projectsDirectory.appendingPathComponent(projectID.uuidString, isDirectory: true)
    }

    func projectFile(_ projectID: UUID) -> URL {
        projectDirectory(projectID).appendingPathComponent("project.json")
    }

    func manifestFile(_ projectID: UUID) -> URL {
        projectDirectory(projectID).appendingPathComponent("manifest.json")
    }

    func roomDirectory(_ projectID: UUID, _ roomID: UUID) -> URL {
        projectDirectory(projectID).appendingPathComponent("rooms", isDirectory: true).appendingPathComponent(roomID.uuidString, isDirectory: true)
    }

    func roomFile(_ projectID: UUID, _ roomID: UUID) -> URL {
        roomDirectory(projectID, roomID).appendingPathComponent("room.json")
    }

    func annotationsFile(_ projectID: UUID, _ roomID: UUID) -> URL {
        roomDirectory(projectID, roomID).appendingPathComponent("annotations.json")
    }

    func airflowFile(_ projectID: UUID, _ roomID: UUID) -> URL {
        roomDirectory(projectID, roomID).appendingPathComponent("airflow.json")
    }

    func geometryFile(_ projectID: UUID, _ roomID: UUID) -> URL {
        roomDirectory(projectID, roomID).appendingPathComponent("room-geometry.json")
    }

    func artifactFile(_ kind: RoomArtifact, _ projectID: UUID, _ roomID: UUID) -> URL {
        roomDirectory(projectID, roomID).appendingPathComponent(kind.fileName)
    }

    func candidateThumbnailsDirectory(_ projectID: UUID, _ roomID: UUID) -> URL {
        roomDirectory(projectID, roomID).appendingPathComponent(StoreFileNaming.candidateThumbnailsFolder, isDirectory: true)
    }

    func candidateThumbnailFile(_ candidateID: UUID, _ projectID: UUID, _ roomID: UUID) -> URL {
        candidateThumbnailsDirectory(projectID, roomID).appendingPathComponent(candidateID.uuidString + "." + StoreFileNaming.candidateThumbnailExtension)
    }

    func trainingDirectory(_ projectID: UUID, _ roomID: UUID) -> URL {
        roomDirectory(projectID, roomID).appendingPathComponent(StoreFileNaming.trainingFolder, isDirectory: true)
    }

    // MARK: Queries

    /// True only for a regular file. Symbolic links are never followed, so a link cannot lead a
    /// read or delete outside the project.
    func isRegularFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    /// True when the project's folder has a room folder in its `rooms` folder (hidden files aside).
    func holdsRooms(_ projectID: UUID) -> Bool {
        let rooms = projectDirectory(projectID).appendingPathComponent("rooms", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: rooms.path)) ?? []
        return names.contains { !$0.hasPrefix(".") }
    }

    func readIfPresent<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        guard isRegularFile(url) else { return nil }
        return try fileStore.read(type, from: url)
    }

    func projectIDsOnDisk() throws -> [UUID] {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: projectsDirectory.path)
        } catch {
            throw PersistenceError.corruptFile(file: "Projects")
        }
        return names.compactMap { name in UUID(uuidString: name).flatMap { $0.uuidString == name ? $0 : nil } }.sorted { $0.uuidString < $1.uuidString }
    }

    /// Resolves a room-relative path such as "photos/001.heic", or returns nil when the path is
    /// absolute, uses "." or "..", has empty components, or ends up outside the room folder after
    /// symbolic links are resolved. Paths come from annotations.json, which a person may have edited.
    static func resolve(relativePath: String, in directory: URL) -> URL? {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/"), !relativePath.contains("\\"), !relativePath.contains("\0") else { return nil }
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        let url = components.reduce(directory) { $0.appendingPathComponent(String($1)) }
        let base = directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard resolved.count > base.count, Array(resolved.prefix(base.count)) == base else { return nil }
        return url
    }

    /// Room-relative paths of every file under `directory`, sorted. Hidden files and unfinished
    /// temporary files are left out because they are not part of the saved project.
    func relativeFiles(in directory: URL, prefix: String = "") -> [String] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return [] }
        var paths: [String] = []
        for item in items {
            let name = item.lastPathComponent
            guard !name.hasPrefix("."), !name.contains(FileStore.temporaryMarker) else { continue }
            let values = try? item.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                paths += relativeFiles(in: item, prefix: prefix + name + "/")
            } else if values?.isRegularFile == true {
                paths.append(prefix + name)
            }
        }
        return paths.sorted()
    }

    /// The line review of 2026-12-16: no room gets this many photos or training samples, so a larger number is a damaged
    /// file or name, and counting it would overflow the next number.
    static let largestFileNumber = 999_999_999

    /// Reads the number from "001.heic" or, with a prefix, from "candidate-0001.json". Nil past `largestFileNumber`.
    static func number(inFileName name: String, afterPrefix prefix: String = "") -> Int? {
        guard name.hasPrefix(prefix) else { return nil }
        let digits = name.dropFirst(prefix.count).prefix { $0 != "." }
        guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber), let number = Int(digits),
              number <= largestFileNumber else { return nil }
        return number
    }

    /// The highest photo number visible in the room: files in photos/ and paths referenced by
    /// annotations, so a photo whose file went missing still keeps its number.
    func highestPhotoNumber(inRoom directory: URL, annotations: RoomAnnotations?) -> Int {
        let photos = directory.appendingPathComponent(StoreFileNaming.photosFolder, isDirectory: true)
        let fileNames = (try? FileManager.default.contentsOfDirectory(atPath: photos.path)) ?? []
        let referenced = (annotations?.photos ?? []).compactMap { photo -> String? in
            let components = photo.relativePath.split(separator: "/")
            return components.count == 2 && components[0] == StoreFileNaming.photosFolder ? String(components[1]) : nil
        }
        return (fileNames + referenced).compactMap { Self.number(inFileName: $0) }.max() ?? 0
    }

    func highestTrainingNumber(in directory: URL) -> Int {
        let fileNames = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return fileNames.compactMap { Self.number(inFileName: $0, afterPrefix: StoreFileNaming.trainingPrefix) }.max() ?? 0
    }

    // MARK: Manifest

    /// Rooms appear in display order. A room whose room.json is unreadable keeps its previous name
    /// so the inventory stays complete while the damage is investigated.
    func makeManifest(for project: Project, previous: ProjectManifest?, appVersion: String, updatedAt: Date) -> ProjectManifest {
        let rooms = project.roomIDs.compactMap { roomID -> ManifestRoom? in
            let directory = roomDirectory(project.id, roomID)
            guard isRegularFile(roomFile(project.id, roomID)) else { return nil }
            let prior = previous?.rooms.first { $0.roomID == roomID }
            let name = (try? fileStore.read(RoomRecord.self, from: roomFile(project.id, roomID)))?.name ?? prior?.name ?? ""
            let annotations = try? readIfPresent(RoomAnnotations.self, from: annotationsFile(project.id, roomID))
            let lastPhotoNumber = max(prior?.lastPhotoNumber ?? 0, highestPhotoNumber(inRoom: directory, annotations: annotations))
            return ManifestRoom(roomID: roomID, name: name, files: relativeFiles(in: directory), lastPhotoNumber: lastPhotoNumber)
        }
        return ProjectManifest(projectID: project.id, appVersion: appVersion, updatedAt: updatedAt, rooms: rooms)
    }

    // MARK: Folders

    func createProjectsDirectory() throws {
        do {
            try FileManager.default.createDirectory(at: projectsDirectory, withIntermediateDirectories: true)
        } catch {
            throw PersistenceError.writeFailed(file: "Projects", reason: "the folder could not be created")
        }
    }

    /// Step one of a delete: an atomic rename, after which the folder no longer counts as saved data.
    func moveAside(_ directory: URL, file: String) throws -> URL {
        let aside = directory.deletingLastPathComponent().appendingPathComponent(Self.deletingPrefix + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.moveItem(at: directory, to: aside)
        } catch {
            throw PersistenceError.writeFailed(file: file, reason: "it could not be deleted")
        }
        return aside
    }

    /// A failure here is only logged: the folder is already out of the project and is removed by
    /// `removeLeftovers()` on the next launch.
    func discard(_ aside: URL) {
        do {
            try FileManager.default.removeItem(at: aside)
        } catch {
            AppLog.persistence.error("Could not remove a deleted folder yet: \(String(describing: error), privacy: .public)")
        }
    }

    /// Removes what a kill during a write or a delete leaves behind. Only safe while no write is in
    /// progress, so the store runs it once, before its first operation. The app uses one store per root.
    func removeLeftovers() {
        guard let enumerator = FileManager.default.enumerator(at: projectsDirectory, includingPropertiesForKeys: nil) else { return }
        var leftovers: [URL] = []
        while let item = enumerator.nextObject() as? URL {
            let name = item.lastPathComponent
            if name.hasPrefix(Self.deletingPrefix) {
                leftovers.append(item)
                enumerator.skipDescendants()
            } else if name.contains(FileStore.temporaryMarker) {
                leftovers.append(item)
            }
        }
        for item in leftovers {
            discard(item)
        }
    }
}
