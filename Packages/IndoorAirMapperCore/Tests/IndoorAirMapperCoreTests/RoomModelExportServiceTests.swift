import XCTest
@testable import IndoorAirMapperCore

/// "Export 3D Models Only": the room models as plain files, one per room, and nothing else.
/// The full export is a record for analysis. This one is for somebody who wants to open the
/// model of a room and has no use for the data files around it.
final class RoomModelExportServiceTests: ProjectStoreTestCase {
    private var outputDirectory: URL { root.appendingPathComponent("ModelExports", isDirectory: true) }
    /// This test's own staging folder, so tests running side by side never see each other's.
    private var stagingRoot: URL { root.appendingPathComponent("Staging", isDirectory: true) }

    /// The time the service is told it is. Tests move it to make exports old.
    private let time = TestTime()

    private func makeService(_ store: any ProjectStoring) -> RoomModelExportService {
        let time = self.time
        var service = RoomModelExportService(store: store, outputDirectory: outputDirectory, now: { time.now })
        service.stagingRoot = stagingRoot
        return service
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

    /// Every export has a folder of its own with a name that is never used twice. This gives
    /// the paths below that folder.
    private func filesOnDisk() -> [String] {
        allFiles(under: outputDirectory).map { $0.split(separator: "/").dropFirst().joined(separator: "/") }.sorted()
    }

    private func exportFolders() throws -> [String] {
        guard FileManager.default.fileExists(atPath: outputDirectory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: outputDirectory.path).sorted()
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

    func testSecondExportLeavesTheFilesOfTheFirstWhereTheyAre() async throws {
        // The share sheet closes as soon as somebody is picked, and the files are read after
        // that. A second export must not take them away while they are being sent.
        let store = makeStore()
        let project = try await makeProject(store)
        let gone = try await addRoom("Old Room", to: project, in: store, model: model("old"))
        let kept = try await addRoom("Room 214", to: project, in: store, model: model("first scan"))
        let service = makeService(store)
        let first = try await service.exportModels(projectID: project.id)

        try await store.deleteRoom(projectID: project.id, roomID: gone.id)
        try await store.saveArtifact(model("second scan"), kind: .usdz, projectID: project.id, roomID: kept.id)
        let second = try await service.exportModels(projectID: project.id)

        XCTAssertEqual(try first.files.map { try Data(contentsOf: $0.url) }, [model("old"), model("first scan")])
        XCTAssertEqual(try second.files.map { try Data(contentsOf: $0.url) }, [model("second scan")])
        XCTAssertNotEqual(first.folderURL.standardizedFileURL, second.folderURL.standardizedFileURL)
        XCTAssertEqual(first.folderURL.lastPathComponent, second.folderURL.lastPathComponent, "the folder the user sees keeps its plain name")
        XCTAssertEqual(try exportFolders().count, 2)
    }

    func testTwoProjectsWithTheSameNameDoNotShareAFolder() async throws {
        let store = makeStore()
        let one = try await makeProject(store, name: "Lab")
        let other = try await makeProject(store, name: "Lab")
        try await addRoom("Room 1", to: one, in: store, model: model("one"))
        try await addRoom("Room 1", to: other, in: store, model: model("other"))
        let service = makeService(store)

        let first = try await service.exportModels(projectID: one.id)
        let second = try await service.exportModels(projectID: other.id)

        XCTAssertEqual(first.files.map(\.fileName), second.files.map(\.fileName))
        XCTAssertEqual(try Data(contentsOf: first.files[0].url), model("one"))
        XCTAssertEqual(try Data(contentsOf: second.files[0].url), model("other"))
    }

    func testExportsOlderThanADayAreRemovedWhenTheNextOneStarts() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        try await addRoom("Room 214", to: project, in: store, model: model("214"))
        let service = makeService(store)

        let first = try await service.exportModels(projectID: project.id)
        time.advance(hours: 23)
        let second = try await service.exportModels(projectID: project.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.files[0].url.path), "23 hours old: kept")

        time.advance(hours: 2)
        let third = try await service.exportModels(projectID: project.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.folderURL.path), "25 hours old: removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.files[0].url.path), "2 hours old: kept")
        XCTAssertTrue(FileManager.default.fileExists(atPath: third.files[0].url.path))
        XCTAssertEqual(try exportFolders().count, 2)
    }

    func testOnlyFoldersOfEarlierExportsAreEverRemoved() async throws {
        let store = makeStore()
        let project = try await makeProject(store)
        try await addRoom("Room 214", to: project, in: store, model: model("214"))
        try FileManager.default.createDirectory(at: outputDirectory.appendingPathComponent("Something Else", isDirectory: true), withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: outputDirectory.appendingPathComponent("notes.txt"))
        try Data("keep".utf8).write(to: outputDirectory.appendingPathComponent("Something Else/file.txt"))
        let service = makeService(store)
        _ = try await service.exportModels(projectID: project.id)

        time.advance(hours: 100)
        _ = try await service.exportModels(projectID: project.id)

        XCTAssertTrue(FileManager.default.fileExists(atPath: outputDirectory.appendingPathComponent("notes.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputDirectory.appendingPathComponent("Something Else/file.txt").path))
        XCTAssertEqual(try exportFolders().count, 3, "one export, the other folder, and the file")
    }

    func testExplanationIsOnePlainSentence() {
        for text in [RoomModelExportText.explanation, RoomModelExportText.annotatedExplanation] {
            XCTAssertEqual(text.filter { $0 == "." }.count, 2, "one for .usdz and one at the end: \(text)")
            XCTAssertTrue(text.hasSuffix("."))
            XCTAssertFalse(text.contains("\u{2014}"))
        }
        XCTAssertTrue(RoomModelExportText.explanation.contains("shape of the room only"))
        // Pictures are called pictures, as everywhere else in the app.
        XCTAssertEqual(RoomModelExportText.explanation, "One .usdz file per room with the shape of the room only, without samplers, vents, pictures, notes, or data files.")
        XCTAssertTrue(RoomModelExportText.annotatedExplanation.contains("samplers, vents"))
        XCTAssertTrue(RoomModelExportText.annotatedExplanation.contains("shapes of samplers and furniture are illustrations"))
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

        _ = try await makeService(store).exportModels(projectID: project.id)

        XCTAssertEqual(try stagingFolders(), [])
    }

    private func stagingFolders() throws -> Set<String> {
        guard FileManager.default.fileExists(atPath: stagingRoot.path) else { return [] }
        return Set(try FileManager.default.contentsOfDirectory(atPath: stagingRoot.path).filter { $0.hasPrefix(RoomModelExportService.stagingFolderPrefix) })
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

/// A clock that tests set by hand.
final class TestTime: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_790_000_000)

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(hours: Double) {
        lock.lock()
        current = current.addingTimeInterval(hours * 3600)
        lock.unlock()
    }
}
