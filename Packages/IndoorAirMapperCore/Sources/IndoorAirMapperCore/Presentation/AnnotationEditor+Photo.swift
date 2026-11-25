import Foundation

extension AnnotationEditor {
    /// Saves the image first, then the annotation (spec §134): if the image save throws, this
    /// method returns before `annotations` or the store's saved annotations are touched, so a
    /// failed photo save can never corrupt or lose the samplers and HVAC features already on file.
    ///
    /// If the annotation save fails after the image was written, the image is removed again. No
    /// annotation points at it, so it would otherwise stay in the room folder and in every export
    /// of the project folder with nothing to explain it. The save error is what the caller gets,
    /// even when the removal fails too, because that is the reason the photo was not added.
    @discardableResult
    public func addPhoto(imageData: Data, fileExtension: String, category: PhotoCategory, note: String?, cameraTransform: SpatialTransform?, now: Date) async throws -> PhotoAnnotation {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            let relativePath = try await store.savePhoto(imageData, fileExtension: fileExtension, projectID: projectID, roomID: roomID)

            let photo = PhotoAnnotation(
                roomID: roomID,
                relativePath: relativePath,
                category: category,
                note: Self.nilIfBlank(note),
                capturedAt: now,
                cameraTransform: cameraTransform
            )
            annotations.photos.append(photo)
            do {
                try await persist(annotations)
            } catch {
                do {
                    try await store.deletePhoto(relativePath: relativePath, projectID: projectID, roomID: roomID)
                } catch let cleanupError {
                    AppLog.persistence.error("An image without an annotation could not be removed: \(String(describing: cleanupError), privacy: .public)")
                }
                throw error
            }
            return photo
        }
    }

    /// Audit STORE-9: removes the annotation first, then the file. A failed save leaves both as they were and the
    /// error surfaces; a file delete that fails after it leaves only a file nothing lists, which is harmless (its
    /// number is never used again). The other order left a record without its file, which fails every export.
    public func deletePhoto(id: UUID) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.photos.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("picture")
            }
            let relativePath = annotations.photos[index].relativePath
            annotations.photos.remove(at: index)
            try await persist(annotations)
            do {
                try await store.deletePhoto(relativePath: relativePath, projectID: projectID, roomID: roomID)
            } catch {
                AppLog.record("annotations", "photo file left over after its record was deleted path=\(relativePath): \(error.localizedDescription)")
            }
        }
    }
}
