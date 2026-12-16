import Foundation

// Room documents, artifacts, photos, and training samples. Split from ProjectStore.swift to keep
// each file to one responsibility; the rules in ProjectStore's documentation apply here too.
extension ProjectStore {
    // MARK: Annotations, geometry, airflow

    public func loadAnnotations(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        let url = disk.annotationsFile(projectID, roomID)
        guard let annotations = try disk.readIfPresent(RoomAnnotations.self, from: url) else { return RoomAnnotations(roomID: roomID) }
        guard annotations.roomID == roomID else { throw PersistenceError.corruptFile(file: url.lastPathComponent) }
        return annotations
    }

    public func saveAnnotations(_ annotations: RoomAnnotations, projectID: UUID) async throws {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: annotations.roomID)
        try files.writeAtomically(annotations, to: disk.annotationsFile(projectID, annotations.roomID))
        refreshManifest(projectID)
    }

    public func loadGeometry(projectID: UUID, roomID: UUID) async throws -> RoomGeometry? {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        return try disk.readIfPresent(RoomGeometry.self, from: disk.geometryFile(projectID, roomID))
    }

    public func saveGeometry(_ geometry: RoomGeometry, projectID: UUID, roomID: UUID) async throws {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        try files.writeAtomically(geometry, to: disk.geometryFile(projectID, roomID))
        refreshManifest(projectID)
    }

    public func loadAirflow(projectID: UUID, roomID: UUID) async throws -> AirflowDocument {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        let url = disk.airflowFile(projectID, roomID)
        guard let document = try disk.readIfPresent(AirflowDocument.self, from: url) else { return AirflowDocument(roomID: roomID) }
        guard document.roomID == roomID else { throw PersistenceError.corruptFile(file: url.lastPathComponent) }
        return document
    }

    public func saveAirflow(_ document: AirflowDocument, projectID: UUID) async throws {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: document.roomID)
        try files.writeAtomically(document, to: disk.airflowFile(projectID, document.roomID))
        refreshManifest(projectID)
    }

    // MARK: Artifacts

    public func saveArtifact(_ data: Data, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        try files.writeAtomically(data: data, to: disk.artifactFile(kind, projectID, roomID))
        refreshManifest(projectID)
    }

    public func importArtifact(from sourceURL: URL, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        try files.copyAtomically(from: sourceURL, to: disk.artifactFile(kind, projectID, roomID))
        refreshManifest(projectID)
    }

    public func deleteArtifact(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        try removeIfPresent(disk.artifactFile(kind, projectID, roomID))
        refreshManifest(projectID)
    }

    public func deleteGeometry(projectID: UUID, roomID: UUID) async throws {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        try removeIfPresent(disk.geometryFile(projectID, roomID))
        refreshManifest(projectID)
    }

    /// Only ever called with one of the fixed file names inside a room folder.
    private func removeIfPresent(_ url: URL) throws {
        guard disk.isRegularFile(url) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw PersistenceError.writeFailed(file: url.lastPathComponent, reason: "the file could not be deleted")
        }
    }

    public func artifactURL(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> URL? {
        guard (try? requireRoom(projectID: projectID, roomID: roomID)) != nil else { return nil }
        let url = disk.artifactFile(kind, projectID, roomID)
        return disk.isRegularFile(url) ? url : nil
    }

    // MARK: Photos and training samples

    public func savePhoto(_ data: Data, fileExtension: String, projectID: UUID, roomID: UUID) async throws -> String {
        try prepare()
        let fileExtension = try StoreInputValidation.validatedExtension(fileExtension)
        let directory = try requireRoom(projectID: projectID, roomID: roomID)
        // A damaged manifest's number past any room's is left out, as `ProjectSerializer.number` leaves out such a name.
        let recorded = (previousManifest(projectID)?.rooms.first { $0.roomID == roomID }?.lastPhotoNumber)
            .flatMap { $0 <= ProjectSerializer.largestFileNumber ? $0 : nil } ?? 0
        let annotations = try? disk.readIfPresent(RoomAnnotations.self, from: disk.annotationsFile(projectID, roomID))
        let number = max(recorded, disk.highestPhotoNumber(inRoom: directory, annotations: annotations)) + 1
        // The number is recorded before the image is written, so it stays used even if this save
        // fails halfway or the photo is deleted later.
        try writeManifest(projectID, reservingPhoto: (roomID, number))
        let relativePath = StoreFileNaming.photoPath(number: number, fileExtension: fileExtension)
        try files.writeAtomically(data: data, to: directory.appendingPathComponent(relativePath))
        refreshManifest(projectID)
        return relativePath
    }

    /// Only regular files inside photos/ are deleted. A missing photo or a path that points
    /// elsewhere (possible after a hand edit of annotations.json) does nothing, as in the in-memory store.
    public func deletePhoto(relativePath: String, projectID: UUID, roomID: UUID) async throws {
        try prepare()
        let directory = try requireRoom(projectID: projectID, roomID: roomID)
        guard relativePath.split(separator: "/").first.map(String.init) == StoreFileNaming.photosFolder,
              let url = ProjectSerializer.resolve(relativePath: relativePath, in: directory),
              disk.isRegularFile(url) else {
            AppLog.persistence.info("Photo delete skipped: no photo at that path")
            return
        }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw PersistenceError.writeFailed(file: url.lastPathComponent, reason: "the picture could not be deleted")
        }
        refreshManifest(projectID)
    }

    public func fileURL(relativePath: String, projectID: UUID, roomID: UUID) async -> URL? {
        guard let directory = try? requireRoom(projectID: projectID, roomID: roomID),
              let url = ProjectSerializer.resolve(relativePath: relativePath, in: directory),
              disk.isRegularFile(url) else { return nil }
        return url
    }

    public func saveTrainingSample(image: Data, fileExtension: String, metadata: HVACTrainingSample, projectID: UUID, roomID: UUID) async throws {
        try prepare()
        let fileExtension = try StoreInputValidation.validatedExtension(fileExtension)
        // The metadata file is "<name>.json", so a "json" image would be overwritten by it.
        guard fileExtension.lowercased() != "json" else {
            throw PersistenceError.invalidData(reason: "The file type \"\(fileExtension)\" is not supported for training images.")
        }
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        let directory = disk.trainingDirectory(projectID, roomID)
        let name = StoreFileNaming.trainingBaseName(number: disk.highestTrainingNumber(in: directory) + 1)
        // The metadata first, the image second. If the app is stopped between the two, what is
        // left behind is a small text file and not a picture of the room.
        let metadataURL = directory.appendingPathComponent(name + ".json")
        try files.writeAtomically(metadata, to: metadataURL)
        do {
            try files.writeAtomically(data: image, to: directory.appendingPathComponent(name + "." + fileExtension))
        } catch {
            // One without the other is useless for training, so both are dropped together.
            try? FileManager.default.removeItem(at: metadataURL)
            throw error
        }
        refreshManifest(projectID)
    }

    // MARK: Candidate thumbnails

    public func saveCandidateThumbnail(_ data: Data, candidateID: UUID, projectID: UUID, roomID: UUID) async throws {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        try FileManager.default.createDirectory(at: disk.candidateThumbnailsDirectory(projectID, roomID), withIntermediateDirectories: true)
        try files.writeAtomically(data: data, to: disk.candidateThumbnailFile(candidateID, projectID, roomID))
    }

    public func candidateThumbnailURL(candidateID: UUID, projectID: UUID, roomID: UUID) async -> URL? {
        guard (try? requireRoom(projectID: projectID, roomID: roomID)) != nil else { return nil }
        let url = disk.candidateThumbnailFile(candidateID, projectID, roomID)
        return disk.isRegularFile(url) ? url : nil
    }

    /// Only regular files named `<uuid>.jpg` directly inside candidate-thumbnails/ are removed.
    /// Anything else there (a folder, a symbolic link, another name) is left alone, and nothing
    /// outside the folder is ever touched.
    public func deleteCandidateThumbnails(projectID: UUID, roomID: UUID, keeping: Set<UUID>) async throws {
        try prepare()
        _ = try requireRoom(projectID: projectID, roomID: roomID)
        let directory = disk.candidateThumbnailsDirectory(projectID, roomID)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names {
            let parts = name.split(separator: ".")
            guard parts.count == 2, parts[1] == Substring(StoreFileNaming.candidateThumbnailExtension),
                  let id = UUID(uuidString: String(parts[0])), !keeping.contains(id) else { continue }
            try removeIfPresent(disk.candidateThumbnailFile(id, projectID, roomID))
        }
    }

    public func roomDirectoryURL(projectID: UUID, roomID: UUID) async -> URL? {
        try? requireRoom(projectID: projectID, roomID: roomID)
    }

    public func projectDirectoryURL(projectID: UUID) async -> URL? {
        disk.isRegularFile(disk.projectFile(projectID)) ? disk.projectDirectory(projectID) : nil
    }
}
