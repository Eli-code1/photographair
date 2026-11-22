import XCTest
@testable import IndoorAirMapperCore

final class InMemoryProjectStoreTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    private func makeStore() -> InMemoryProjectStore {
        InMemoryProjectStore()
    }

    func testURLsAreNilWithoutDiskBacking() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        try await store.saveArtifact(Data([1, 2, 3]), kind: .usdz, projectID: project.id, roomID: room.id)

        let artifactURL = await store.artifactURL(.usdz, projectID: project.id, roomID: room.id)
        let fileURL = await store.fileURL(relativePath: "photos/001.heic", projectID: project.id, roomID: room.id)
        let roomURL = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        XCTAssertNil(artifactURL)
        XCTAssertNil(fileURL)
        XCTAssertNil(roomURL)
    }
}
