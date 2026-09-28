import XCTest
@testable import IndoorAirMapperCore

/// Candidate thumbnails are camera images of the room. They stay on the iPad and never go into an export.
final class ExportCandidateThumbnailTests: ExportServiceTestCase {
    func testThumbnailsAreNotExported() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        try await store.saveCandidateThumbnail(Data([0xFF, 0xD8, 0xFF]), candidateID: UUID(), projectID: project.id, roomID: room.id)

        let result = try await makeService(store).exportProject(id: project.id)

        let paths = try reader(result).entries.map(\.path)
        XCTAssertFalse(paths.contains { $0.contains("candidate-thumbnails") || $0.hasSuffix(".jpg") }, "\(paths)")
    }
}
