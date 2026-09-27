import Foundation

extension AnnotationEditor {
    /// Saves the image first, then the annotation (spec §134): if the image save throws, this
    /// method returns before `annotations` or the store's saved annotations are touched, so a
    /// failed photo save can never corrupt or lose the samplers and HVAC features already on file.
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
            try await persist(annotations)
            return photo
        }
    }

    /// Deletes the file before removing the annotation, so a failed file delete leaves the
    /// annotation pointing at a file that still exists rather than at nothing, and the error
    /// surfaces to the caller instead of being silently absorbed.
    public func deletePhoto(id: UUID) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            guard let index = annotations.photos.firstIndex(where: { $0.id == id }) else {
                throw Self.notFound("photo")
            }
            let relativePath = annotations.photos[index].relativePath
            try await store.deletePhoto(relativePath: relativePath, projectID: projectID, roomID: roomID)
            annotations.photos.remove(at: index)
            try await persist(annotations)
        }
    }
}
