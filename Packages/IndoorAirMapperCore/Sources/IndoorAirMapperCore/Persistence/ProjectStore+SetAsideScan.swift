import Foundation

// Task 91 (audit H1): a room's scan set aside on disk while a new capture runs. Every move is a rename inside the room
// folder: it needs no memory and no extra space, and what was moved survives the app ending. Nothing outside the
// room folder is touched, and symbolic links are never followed.
extension ProjectStore {
    private func setAsideFolder(_ room: URL) -> URL {
        room.appendingPathComponent(SetAsideScanFiles.folder, isDirectory: true)
    }

    /// The room model, the scan's files and the candidate pictures folder, by their names in the room folder.
    private func scanItems(_ projectID: UUID, _ roomID: UUID) -> [URL] {
        [disk.geometryFile(projectID, roomID)]
            + SetAsideScanFiles.artifacts.map { disk.artifactFile($0, projectID, roomID) }
            + [disk.candidateThumbnailsDirectory(projectID, roomID)]
    }

    private func isItem(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isSymbolicLink != true && (values.isRegularFile == true || values.isDirectory == true)
    }

    private func move(_ from: URL, to: URL) throws {
        do {
            if FileManager.default.fileExists(atPath: to.path) {
                try FileManager.default.removeItem(at: to)
            }
            try FileManager.default.moveItem(at: from, to: to)
        } catch {
            throw PersistenceError.writeFailed(file: from.lastPathComponent, reason: "it could not be moved")
        }
    }

    public func setAsideScan(photos: [String], record: Data, projectID: UUID, roomID: UUID) async throws {
        try prepare()
        let room = try requireRoom(projectID: projectID, roomID: roomID)
        let folder = setAsideFolder(room)
        guard !FileManager.default.fileExists(atPath: folder.path) else {
            throw PersistenceError.writeFailed(file: SetAsideScanFiles.folder, reason: "a scan is already set aside")
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch {
            throw PersistenceError.writeFailed(file: SetAsideScanFiles.folder, reason: "the folder could not be made")
        }
        // The record first: whatever is moved after it can be put back from it.
        try files.writeAtomically(data: record, to: folder.appendingPathComponent(SetAsideScanFiles.record))
        for item in scanItems(projectID, roomID) where isItem(item) {
            try move(item, to: folder.appendingPathComponent(item.lastPathComponent))
        }
        let photosAside = folder.appendingPathComponent(StoreFileNaming.photosFolder, isDirectory: true)
        for path in photos {
            guard path.split(separator: "/").first.map(String.init) == StoreFileNaming.photosFolder,
                  let url = ProjectSerializer.resolve(relativePath: path, in: room), disk.isRegularFile(url) else { continue }
            try FileManager.default.createDirectory(at: photosAside, withIntermediateDirectories: true)
            try move(url, to: photosAside.appendingPathComponent(url.lastPathComponent))
        }
        refreshManifest(projectID)
    }

    public func setAsideScanRecord(projectID: UUID, roomID: UUID) async -> Data? {
        guard let room = try? requireRoom(projectID: projectID, roomID: roomID) else { return nil }
        let url = setAsideFolder(room).appendingPathComponent(SetAsideScanFiles.record)
        return disk.isRegularFile(url) ? try? Data(contentsOf: url) : nil
    }

    public func putBackSetAsideScan(projectID: UUID, roomID: UUID) async throws {
        try prepare()
        let room = try requireRoom(projectID: projectID, roomID: roomID)
        let folder = setAsideFolder(room)
        guard isItem(folder) else { return }
        for item in scanItems(projectID, roomID) {
            let aside = folder.appendingPathComponent(item.lastPathComponent)
            if isItem(aside) { try move(aside, to: item) }
        }
        let photosAside = folder.appendingPathComponent(StoreFileNaming.photosFolder, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: photosAside.path)) ?? []
        if !names.isEmpty {
            let photos = room.appendingPathComponent(StoreFileNaming.photosFolder, isDirectory: true)
            try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
            for name in names where disk.isRegularFile(photosAside.appendingPathComponent(name)) {
                try move(photosAside.appendingPathComponent(name), to: photos.appendingPathComponent(name))
            }
        }
        refreshManifest(projectID)
    }

    public func dropSetAsideScan(projectID: UUID, roomID: UUID) async throws {
        try prepare()
        let room = try requireRoom(projectID: projectID, roomID: roomID)
        let folder = setAsideFolder(room)
        guard isItem(folder) else { return }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            throw PersistenceError.writeFailed(file: SetAsideScanFiles.folder, reason: "the folder could not be deleted")
        }
    }
}
