import XCTest
@testable import IndoorAirMapperCore

final class InMemoryProjectStoreTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    private func makeStore() -> InMemoryProjectStore {
        InMemoryProjectStore()
    }

    private func makeSampler(_ samplerID: String) -> SamplerAnnotation {
        SamplerAnnotation(
            samplerID: samplerID,
            transform: .identity,
            createdAt: date,
            updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    func testSummaryCountsRoomsAndSamplers() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "Engineering 214", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "Room 214")
        var annotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        annotations.samplers.append(makeSampler("TEST-001"))
        try await store.saveAnnotations(annotations, projectID: project.id)

        let summaries = try await store.listProjects()
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries.first?.project.name, "Engineering 214")
        XCTAssertEqual(summaries.first?.roomCount, 1)
        XCTAssertEqual(summaries.first?.samplerCount, 1)
        XCTAssertEqual(summaries.first?.hvacCount, 0)
    }

    func testLoadAnnotationsWithNothingSavedReturnsEmptyForRoom() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "R")

        let annotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertEqual(annotations, RoomAnnotations(roomID: room.id))
    }

    func testLoadUnknownProjectThrowsProjectNotFound() async {
        let store = makeStore()
        let unknown = UUID()
        do {
            _ = try await store.loadProject(id: unknown)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .projectNotFound(unknown))
        }
    }

    func testDeleteRoomRemovesItFromProjectRoomIDs() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: date))
        let first = try await store.createRoom(projectID: project.id, name: "First")
        let second = try await store.createRoom(projectID: project.id, name: "Second")
        let before = try await store.loadProject(id: project.id)
        XCTAssertEqual(before.roomIDs, [first.id, second.id])

        try await store.deleteRoom(projectID: project.id, roomID: first.id)

        let after = try await store.loadProject(id: project.id)
        XCTAssertEqual(after.roomIDs, [second.id])
        let names = try await store.roomSummaries(projectID: project.id).map(\.room.name)
        XCTAssertEqual(names, ["Second"])
    }

    func testPhotosAreNumberedUpwardAndNeverReused() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "R")

        let first = try await store.savePhoto(Data([1]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        let second = try await store.savePhoto(Data([2]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        XCTAssertEqual(first, "photos/001.heic")
        XCTAssertEqual(second, "photos/002.heic")

        try await store.deletePhoto(relativePath: second, projectID: project.id, roomID: room.id)
        let third = try await store.savePhoto(Data([3]), fileExtension: "heic", projectID: project.id, roomID: room.id)
        XCTAssertEqual(third, "photos/003.heic")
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

    func testSaveAnnotationsForUnknownRoomThrowsRoomNotFound() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: date))
        let orphan = RoomAnnotations(roomID: UUID())
        do {
            try await store.saveAnnotations(orphan, projectID: project.id)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .roomNotFound(orphan.roomID))
        }
    }

    func testGeometryAndAirflowRoundTripAndDefaults() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "R")

        let missingGeometry = try await store.loadGeometry(projectID: project.id, roomID: room.id)
        let defaultAirflow = try await store.loadAirflow(projectID: project.id, roomID: room.id)
        XCTAssertNil(missingGeometry)
        XCTAssertEqual(defaultAirflow, AirflowDocument(roomID: room.id))

        let geometry = RoomGeometry(source: .fixture, capturedAt: date)
        try await store.saveGeometry(geometry, projectID: project.id, roomID: room.id)
        var airflow = AirflowDocument(roomID: room.id)
        airflow.settings.isEnabled = true
        try await store.saveAirflow(airflow, projectID: project.id)

        let savedGeometry = try await store.loadGeometry(projectID: project.id, roomID: room.id)
        let savedAirflow = try await store.loadAirflow(projectID: project.id, roomID: room.id)
        XCTAssertEqual(savedGeometry, geometry)
        XCTAssertEqual(savedAirflow, airflow)
    }

    func testListProjectsIsNewestFirstByUpdatedAt() async throws {
        let store = makeStore()
        var older = try await store.createProject(ProjectDraft(name: "Older", date: date))
        let newer = try await store.createProject(ProjectDraft(name: "Newer", date: date))
        older.updatedAt = newer.updatedAt.addingTimeInterval(-60)
        try await store.saveProject(older)

        let names = try await store.listProjects().map(\.project.name)
        XCTAssertEqual(names, ["Newer", "Older"])
    }

    func testDeleteProjectRemovesIt() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: date))
        _ = try await store.createRoom(projectID: project.id, name: "R")
        try await store.deleteProject(id: project.id)

        let projects = try await store.listProjects()
        XCTAssertTrue(projects.isEmpty)
    }

    func testCreateProjectWithBlankNameThrowsInvalidData() async {
        let store = makeStore()
        do {
            _ = try await store.createProject(ProjectDraft(name: "   ", date: date))
            XCTFail("expected an error")
        } catch {
            guard case .invalidData = error as? PersistenceError else {
                return XCTFail("got \(error)")
            }
        }
    }
}
