import XCTest
@testable import IndoorAirMapperCore

/// A training sample is a picture of the room and a small file that describes it. One without
/// the other is of no use. If the app is stopped between the two writes, what is left behind
/// must be the description, not the picture, and the export takes only complete pairs.
final class TrainingSamplePairTests: ExportServiceTestCase {
    private func trainingFolder(_ project: Project, _ room: RoomRecord) -> URL {
        roomFolder(project.id, room.id).appendingPathComponent("training")
    }

    private func created(_ url: URL) throws -> Date {
        try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date)
    }

    func testTheDescriptionIsWrittenBeforeThePicture() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        for _ in 0..<3 {
            try await store.saveTrainingSample(image: Data("picture".utf8), fileExtension: "jpg", metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: room.id)
        }
        let folder = trainingFolder(project, room)
        for name in ["candidate-0001", "candidate-0002", "candidate-0003"] {
            let description = try created(folder.appendingPathComponent(name + ".json"))
            let picture = try created(folder.appendingPathComponent(name + ".jpg"))
            XCTAssertLessThanOrEqual(description, picture, "\(name): the picture was written first")
        }
    }

    private func exportedTrainingFiles(after change: (URL) throws -> Void) async throws -> (exported: [String], onDisk: [String]) {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        for _ in 0..<2 {
            try await store.saveTrainingSample(image: Data("picture".utf8), fileExtension: "jpg", metadata: PersistenceFixtures.trainingSample(), projectID: project.id, roomID: room.id)
        }
        let folder = trainingFolder(project, room)
        try change(folder)
        let result = try await makeService(store).exportProject(id: project.id)
        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        let prefix = "\(result.archiveFileName.dropLast(4))/rooms/room-214/training/"
        let exported = try reader(result).entries.map(\.path).filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }.sorted()
        return (exported, try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted())
    }

    func testCompletePairsAreExported() async throws {
        let files = try await exportedTrainingFiles { _ in }
        XCTAssertEqual(files.exported, ["candidate-0001.jpg", "candidate-0001.json", "candidate-0002.jpg", "candidate-0002.json"])
    }

    func testPictureWithoutItsDescriptionIsNotExportedAndStaysOnDisk() async throws {
        let files = try await exportedTrainingFiles { folder in
            try FileManager.default.removeItem(at: folder.appendingPathComponent("candidate-0002.json"))
        }
        XCTAssertEqual(files.exported, ["candidate-0001.jpg", "candidate-0001.json"])
        XCTAssertEqual(files.onDisk, ["candidate-0001.jpg", "candidate-0001.json", "candidate-0002.jpg"])
    }

    func testDescriptionWithoutItsPictureIsNotExportedAndStaysOnDisk() async throws {
        let files = try await exportedTrainingFiles { folder in
            try FileManager.default.removeItem(at: folder.appendingPathComponent("candidate-0001.jpg"))
        }
        XCTAssertEqual(files.exported, ["candidate-0002.jpg", "candidate-0002.json"])
        XCTAssertEqual(files.onDisk, ["candidate-0001.json", "candidate-0002.jpg", "candidate-0002.json"])
    }

    func testFolderWithOnlyLoneFilesExportsNoTrainingFolder() async throws {
        let files = try await exportedTrainingFiles { folder in
            try FileManager.default.removeItem(at: folder.appendingPathComponent("candidate-0001.jpg"))
            try FileManager.default.removeItem(at: folder.appendingPathComponent("candidate-0002.json"))
        }
        XCTAssertEqual(files.exported, [])
        XCTAssertEqual(files.onDisk.count, 2)
    }

    func testReadmeSaysThatOnlyPairsAreExported() {
        let readme = ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 1_790_000_000))
        let flowed = readme.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(flowed.contains("Only pairs of a picture and its .json are exported."), flowed)
    }
}
