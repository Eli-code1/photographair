import Foundation
@testable import IndoorAirMapperCore

/// Shared fixtures for `AnnotationEditor` tests, kept in one place so every test file agrees on
/// what a "normal" project, room, and provenance look like.
enum AnnotationEditorTestSupport {
    static let date = Date(timeIntervalSince1970: 1_790_000_000)

    static func makeProjectAndRoom<Store: ProjectStoring>(in store: Store) async throws -> (projectID: UUID, roomID: UUID) {
        let project = try await store.createProject(ProjectDraft(name: "Engineering 214", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "Room 214")
        return (project.id, room.id)
    }

    static let manualProvenance = AnnotationProvenance(
        placementMethod: .lidarRaycast,
        classificationMethod: .userEntered,
        detectionMethod: .notApplicable,
        estimated: false,
        trackingQualityAtPlacement: .normal
    )

    static func transform(x: Float, y: Float = 0, z: Float = 0) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3<Float>(x, y, z))
    }
}
