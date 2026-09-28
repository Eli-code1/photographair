import Foundation

/// Names and hinge flips of doors and windows are annotations of the room, saved like the others.
extension AnnotationEditor {
    /// A blank name goes back to the automatic "Door 1".
    public func renameOpening(surfaceID: UUID, to name: String) async throws {
        try await updateOpening(surfaceID: surfaceID) { $0.name = OpeningStateLogEntry.cleanNote(name) }
    }

    /// `hinge` true flips the hinge edge, false flips the swing direction.
    public func flipOpening(surfaceID: UUID, hinge: Bool) async throws {
        try await updateOpening(surfaceID: surfaceID) { details in
            if hinge { details.hingeFlipped.toggle() } else { details.swingFlipped.toggle() }
        }
    }

    private func updateOpening(surfaceID: UUID, _ change: (inout OpeningAnnotation) -> Void) async throws {
        try await withExclusiveAccess {
            var annotations = try await ensureLoaded()
            var details = annotations.openingDetails(for: surfaceID) ?? OpeningAnnotation(surfaceID: surfaceID)
            change(&details)
            annotations.setOpeningDetails(details)
            try await persist(annotations)
        }
    }
}
