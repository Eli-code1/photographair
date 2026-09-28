import XCTest
@testable import IndoorAirMapperCore

/// "Export 3D Models Only": the room models as plain files, one per room, and nothing else.
/// The full export is a record for analysis. This one is for somebody who wants to open the
/// model of a room and has no use for the data files around it.
final class RoomModelExportServiceTests: ProjectStoreTestCase {
    private var outputDirectory: URL { root.appendingPathComponent("ModelExports", isDirectory: true) }

    private func makeService(_ store: any ProjectStoring) -> RoomModelExportService {
        RoomModelExportService(store: store, outputDirectory: outputDirectory)
    }

    private func model(_ text: String) -> Data { Data("usdz \(text)".utf8) }

    @discardableResult
    private func addRoom(_ name: String, to project: Project, in store: ProjectStore, model: Data?) async throws -> RoomRecord {
        let room = try await store.createRoom(projectID: project.id, name: name)
        if let model {
            try await store.saveArtifact(model, kind: .usdz, projectID: project.id, roomID: room.id)
        }
        return room
    }

    private func makeProject(_ store: ProjectStore, name: String = "Engineering 214") async throws -> Project {
        try await store.createProject(ProjectDraft(name: name, date: PersistenceFixtures.start))
    }

    private func filesOnDisk() -> [String] {
        allFiles(under: outputDirectory).sorted()
    }

    // MARK: What is written

    func testOneModelFilePerRoomNamedAfterProjectAndRoom() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        try await addRoom("Room 214", to: project, in: store, model: model("214"))
        try await addRoom("Lab B", to: project, in: store, model: model("lab"))

        let result = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(result.files.map(\.fileName), ["Engineering214-room-214.usdz", "Engineering214-lab-b.usdz"])
        XCTAssertEqual(result.files.map(\.roomName), ["Room 214", "Lab B"])
        XCTAssertEqual(try Data(contentsOf: result.files[0].url), model("214"))
        XCTAssertEqual(try Data(contentsOf: result.files[1].url), model("lab"))
        XCTAssertEqual(result.files.map(\.bytes), [model("214").count, model("lab").count])
        XCTAssertTrue(result.roomsWithoutModel.isEmpty)
    }

    func testNothingButModelFilesIsWritten() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try await store.saveArtifact(model("214"), kind: .usdz, projectID: project.id, roomID: room.id)
        try await store.saveArtifact(Data("{}".utf8), kind: .capturedRoom, projectID: project.id, roomID: room.id)
        try await store.saveGeometry(try PersistenceFixtures.geometry(), projectID: project.id, roomID: room.id)
        _ = try await store.savePhoto(Data([1, 2, 3]), fileExtension: "heic", projectID: project.id, roomID: room.id)

        _ = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(filesOnDisk(), ["IndoorAirMapper-Engineering214-3D-models/Engineering214-room-214.usdz"])
    }

    func testAllFilesLieInOneFolderThatCanBeSharedAsAWhole() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        try await addRoom("Room 214", to: project, in: store, model: model("a"))
        try await addRoom("Room 215", to: project, in: store, model: model("b"))

        let result = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(result.folderURL.lastPathComponent, "IndoorAirMapper-Engineering214-3D-models")
        XCTAssertEqual(Set(result.files.map { $0.url.deletingLastPathComponent().standardizedFileURL }), [result.folderURL.standardizedFileURL])
    }

    func testRoomsWithTheSameNameGetDifferentFiles() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        try await addRoom("Room 214", to: project, in: store, model: model("first"))
        try await addRoom("Room 214", to: project, in: store, model: model("second"))

        let result = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(result.files.map(\.fileName), ["Engineering214-room-214.usdz", "Engineering214-room-214-2.usdz"])
        XCTAssertEqual(try Data(contentsOf: result.files[1].url), model("second"))
    }

    // MARK: Rooms without a model

    func testRoomsWithoutAModelAreNamedAndTheOthersAreStillExported() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        try await addRoom("Room 214", to: project, in: store, model: model("214"))
        try await addRoom("Hallway", to: project, in: store, model: nil)
        try await addRoom("Empty File", to: project, in: store, model: Data())

        let result = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(result.files.map(\.roomName), ["Room 214"])
        XCTAssertEqual(result.roomsWithoutModel, ["Hallway", "Empty File"])
        XCTAssertEqual(filesOnDisk().count, 1)
    }

    func testProjectWithoutAnyModelFailsAndWritesNothing() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        try await addRoom("Hallway", to: project, in: store, model: nil)
        try await addRoom("Office", to: project, in: store, model: nil)

        do {
            _ = try await makeService(store).exportModels(projectID: project.id)
            XCTFail("expected noModels")
        } catch {
            XCTAssertEqual(error as? RoomModelExportError, .noModels(roomCount: 2))
        }
        XCTAssertTrue(filesOnDisk().isEmpty)
    }

    func testStoreWithoutFilesHasNoModels() async throws {
        // The store used for UI tests and previews keeps nothing on disk.
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Demo", date: PersistenceFixtures.start))
        _ = try await store.createRoom(projectID: project.id, name: "Classroom 101")

        do {
            _ = try await makeService(store).exportModels(projectID: project.id)
            XCTFail("expected noModels")
        } catch {
            XCTAssertEqual(error as? RoomModelExportError, .noModels(roomCount: 1))
        }
    }

    func testUnknownProjectFails() async throws {
        do {
            _ = try await makeService(makeStore()).exportModels(projectID: UUID())
            XCTFail("expected projectUnreadable")
        } catch {
            XCTAssertEqual(error as? RoomModelExportError, .projectUnreadable)
        }
    }

    // MARK: Exporting again

    func testSecondExportReplacesTheFirst() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        let gone = try await addRoom("Old Room", to: project, in: store, model: model("old"))
        let kept = try await addRoom("Room 214", to: project, in: store, model: model("first scan"))
        let service = makeService(store)
        _ = try await service.exportModels(projectID: project.id)

        try await store.deleteRoom(projectID: project.id, roomID: gone.id)
        try await store.saveArtifact(model("second scan"), kind: .usdz, projectID: project.id, roomID: kept.id)
        let result = try await service.exportModels(projectID: project.id)

        XCTAssertEqual(filesOnDisk(), ["IndoorAirMapper-Engineering214-3D-models/Engineering214-room-214.usdz"])
        XCTAssertEqual(try Data(contentsOf: result.files[0].url), model("second scan"))
    }

    func testFailedExportLeavesTheEarlierFilesInPlace() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        let room = try await addRoom("Room 214", to: project, in: store, model: model("good"))
        let service = makeService(store)
        _ = try await service.exportModels(projectID: project.id)

        try await store.deleteArtifact(.usdz, projectID: project.id, roomID: room.id)
        do {
            _ = try await service.exportModels(projectID: project.id)
            XCTFail("expected noModels")
        } catch {}

        XCTAssertEqual(filesOnDisk(), ["IndoorAirMapper-Engineering214-3D-models/Engineering214-room-214.usdz"])
    }

    func testNoWorkingFolderIsLeftBehind() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        try await addRoom("Room 214", to: project, in: store, model: model("214"))
        let before = try stagingFolders()

        _ = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(try stagingFolders(), before)
    }

    private func stagingFolders() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix(RoomModelExportService.stagingFolderPrefix) })
    }

    func testTheProjectIsOnlyRead() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        try await addRoom("Room 214", to: project, in: store, model: model("214"))
        let before = allFiles(under: projectsFolder).sorted()
        let projectFile = projectFolder(project.id).appendingPathComponent("project.json")
        let projectBefore = try Data(contentsOf: projectFile)

        _ = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(allFiles(under: projectsFolder).sorted(), before)
        XCTAssertEqual(try Data(contentsOf: projectFile), projectBefore)
    }

    // MARK: What the user is told

    func testMessagesArePlainAndSayWhatToDo() {
        let errors: [RoomModelExportError] = [.projectUnreadable, .noModels(roomCount: 1), .noModels(roomCount: 3), .copyFailed(roomName: "Room 214")]
        for error in errors {
            let message = error.localizedDescription
            XCTAssertFalse(message.isEmpty)
            XCTAssertFalse(message.contains("\u{2014}"), "\(error): no em dashes in text for the user")
            XCTAssertTrue(message.contains("Your project is still saved."), "\(error)")
        }
        XCTAssertTrue(RoomModelExportError.copyFailed(roomName: "Room 214").localizedDescription.contains("Room 214"))
        XCTAssertTrue(RoomModelExportError.noModels(roomCount: 1).localizedDescription.contains("Scan"))
    }

    func testSummaryLineCountsFilesAndNamesTheRoomsLeftOut() {
        XCTAssertEqual(RoomModelExportText.summary(fileCount: 1, roomsWithoutModel: []), "1 room model")
        XCTAssertEqual(RoomModelExportText.summary(fileCount: 3, roomsWithoutModel: []), "3 room models")
        XCTAssertEqual(
            RoomModelExportText.summary(fileCount: 2, roomsWithoutModel: ["Hallway", "Office"]),
            "2 room models. No model yet: Hallway, Office"
        )
    }
}
