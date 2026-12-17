import Foundation

// Task 91 (audit H1): a room's scan set aside on disk while a new capture runs. Every move is a rename inside the room
// folder: it needs no memory and no extra space, and what was moved survives the app ending. Nothing outside the
// room folder is touched, and symbolic links are never followed.
extension ProjectStore {
    private func setAsideFolder(_ room: URL) -> URL {
        room.appendingPathComponent(SetAsideScanFiles.folder, isDirectory: true)
    }

    /// The line review of 2026-12-16: written in the folder once a put back has cleared what the failed capture wrote,
    /// before it moves anything back. A put back done again after one that stopped half way (the app ended, a rename
    /// failed) finds it and keeps what was already moved back, instead of taking it for the failed capture's files.
    private static let putBackStarted = "put-back-started"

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
        let recordFile = folder.appendingPathComponent(SetAsideScanFiles.record)
        if FileManager.default.fileExists(atPath: folder.path) {
            // Review finding 2: a folder without a record was left by a setting aside whose record could not be
            // written (the record is written before anything is moved, so such a folder holds no scan).
            guard !disk.isRegularFile(recordFile), !holdsScanFiles(folder) else {
                throw PersistenceError.writeFailed(file: SetAsideScanFiles.folder, reason: "a scan is already set aside")
            }
            try? FileManager.default.removeItem(at: folder)
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch {
            throw PersistenceError.writeFailed(file: SetAsideScanFiles.folder, reason: "the folder could not be made")
        }
        // The record first: whatever is moved after it can be put back from it.
        do {
            try files.writeAtomically(data: record, to: recordFile)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        // Review finding 8: a move that fails half way takes back what was moved and leaves no folder, so the room keeps
        // its scan as it was.
        var moved: [(from: URL, to: URL)] = []
        do {
            for item in scanItems(projectID, roomID) where isItem(item) {
                let target = folder.appendingPathComponent(item.lastPathComponent)
                try move(item, to: target)
                moved.append((item, target))
            }
            let photosAside = folder.appendingPathComponent(StoreFileNaming.photosFolder, isDirectory: true)
            for path in photos {
                guard path.split(separator: "/").first.map(String.init) == StoreFileNaming.photosFolder,
                      let url = ProjectSerializer.resolve(relativePath: path, in: room), disk.isRegularFile(url) else { continue }
                try FileManager.default.createDirectory(at: photosAside, withIntermediateDirectories: true)
                let target = photosAside.appendingPathComponent(url.lastPathComponent)
                try move(url, to: target)
                moved.append((url, target))
            }
        } catch {
            for step in moved.reversed() {
                try? FileManager.default.moveItem(at: step.to, to: step.from)
            }
            if !holdsScanFiles(folder) {
                try? FileManager.default.removeItem(at: folder)
            }
            throw error
        }
        refreshManifest(projectID)
    }

    /// True while the folder holds anything of a scan besides its record.
    private func holdsScanFiles(_ folder: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { name in
            guard name != SetAsideScanFiles.record, name != Self.putBackStarted else { return false }
            guard name == StoreFileNaming.photosFolder else { return true }
            // The photos folder counts only while photos are in it.
            let photos = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(name).path)) ?? []
            return !photos.isEmpty
        }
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
        // Review finding 1: only while the folder still holds the scan are the room's scan files cleared (what a
        // capture that saved nothing wrote). A put back that is done again after its moves finds nothing here, and
        // the scan it restored stays; one done again after it stopped half way finds `putBackStarted`.
        let started = folder.appendingPathComponent(Self.putBackStarted)
        if holdsScanFiles(folder), !disk.isRegularFile(started) {
            for item in scanItems(projectID, roomID) where isItem(item) {
                do {
                    try FileManager.default.removeItem(at: item)
                } catch {
                    throw PersistenceError.writeFailed(file: item.lastPathComponent, reason: "the file could not be deleted")
                }
            }
            try files.writeAtomically(data: Data(), to: started)
        }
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
