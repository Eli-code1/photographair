import XCTest
@testable import IndoorAirMapperCore

final class FileStoreTests: XCTestCase {
    private var directory: URL!
    private let store = FileStore()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FileStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        try FileManager.default.removeItem(at: directory)
    }

    private func leftoverTemporaryFiles(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".tmp-") }
    }

    private func document(gridResolution: Double = 0.35) -> AirflowDocument {
        var document = AirflowDocument(roomID: UUID(uuidString: "11111111-2222-3333-4444-555555555555") ?? UUID())
        document.settings.gridResolutionMeters = gridResolution
        return document
    }

    func testWriteThenReadRoundTrips() throws {
        let url = directory.appendingPathComponent("airflow.json")
        try store.writeAtomically(document(), to: url)
        XCTAssertEqual(try store.read(AirflowDocument.self, from: url), document())
        XCTAssertEqual(try leftoverTemporaryFiles(in: directory), [])
    }

    func testWriteReplacesExistingFile() throws {
        let url = directory.appendingPathComponent("airflow.json")
        try store.writeAtomically(document(gridResolution: 0.25), to: url)
        try store.writeAtomically(document(gridResolution: 0.5), to: url)
        XCTAssertEqual(try store.read(AirflowDocument.self, from: url).settings.gridResolutionMeters, 0.5)
        XCTAssertEqual(try leftoverTemporaryFiles(in: directory), [])
    }

    func testWriteCreatesMissingParentFolders() throws {
        let url = directory.appendingPathComponent("a/b/photo.heic")
        try store.writeAtomically(data: Data([1, 2, 3]), to: url)
        XCTAssertEqual(try Data(contentsOf: url), Data([1, 2, 3]))
    }

    func testWriteIntoReadOnlyFolderThrowsWriteFailedAndKeepsPreviousContent() throws {
        let url = directory.appendingPathComponent("airflow.json")
        try store.writeAtomically(document(gridResolution: 0.25), to: url)
        let before = try Data(contentsOf: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)

        XCTAssertThrowsError(try store.writeAtomically(document(gridResolution: 0.5), to: url)) { error in
            guard case .writeFailed(let file, _) = error as? PersistenceError else { return XCTFail("got \(error)") }
            XCTAssertEqual(file, "airflow.json")
        }
        XCTAssertThrowsError(try store.writeAtomically(data: Data([9]), to: url))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(try leftoverTemporaryFiles(in: directory), [])
    }

    func testValueThatCannotBeEncodedThrowsWriteFailedAndKeepsPreviousContent() throws {
        let url = directory.appendingPathComponent("airflow.json")
        try store.writeAtomically(document(), to: url)
        let before = try Data(contentsOf: url)

        XCTAssertThrowsError(try store.writeAtomically(document(gridResolution: .nan), to: url)) { error in
            guard case .writeFailed(let file, _) = error as? PersistenceError else { return XCTFail("got \(error)") }
            XCTAssertEqual(file, "airflow.json")
        }
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(try leftoverTemporaryFiles(in: directory), [])
    }

    func testValueWithoutCurrentSchemaVersionIsRefusedBeforeReplacing() throws {
        let url = directory.appendingPathComponent("airflow.json")
        try store.writeAtomically(document(), to: url)
        let before = try Data(contentsOf: url)
        var future = document()
        // airflow.json has version 2 since task 50, so a future version is 3.
        future.schemaVersion = AirflowDocument.currentSchemaVersion + 1

        XCTAssertThrowsError(try store.writeAtomically(future, to: url)) { error in
            guard case .writeFailed = error as? PersistenceError else { return XCTFail("got \(error)") }
        }
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(try leftoverTemporaryFiles(in: directory), [])
    }

    func testFailedReplaceLeavesNoTemporaryFile() throws {
        // A non-empty folder at the destination makes the final rename fail after the temporary file was written.
        let url = directory.appendingPathComponent("airflow.json")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("inner"), withIntermediateDirectories: true)

        XCTAssertThrowsError(try store.writeAtomically(document(), to: url)) { error in
            guard case .writeFailed = error as? PersistenceError else { return XCTFail("got \(error)") }
        }
        XCTAssertEqual(try leftoverTemporaryFiles(in: directory), [])
    }

    func testReadTruncatedFileThrowsCorrupt() throws {
        let url = directory.appendingPathComponent("project.json")
        try Data(#"{"schemaVersion": 1, "name": "Pro"#.utf8).write(to: url)
        XCTAssertThrowsError(try store.read(Project.self, from: url)) { error in
            XCTAssertEqual(error as? PersistenceError, .corruptFile(file: "project.json"))
        }
    }

    func testReadFutureVersionThrowsUnsupported() throws {
        let url = directory.appendingPathComponent("project.json")
        try Data(#"{"schemaVersion": 99}"#.utf8).write(to: url)
        XCTAssertThrowsError(try store.read(Project.self, from: url)) { error in
            XCTAssertEqual(error as? PersistenceError, .unsupportedSchemaVersion(found: 99, file: "project.json"))
        }
    }

    func testReadMissingFileThrowsCorrupt() {
        XCTAssertThrowsError(try store.read(Project.self, from: directory.appendingPathComponent("project.json"))) { error in
            XCTAssertEqual(error as? PersistenceError, .corruptFile(file: "project.json"))
        }
    }

    func testCopyAtomicallyReplacesDestination() throws {
        let source = directory.appendingPathComponent("source.usdz")
        let destination = directory.appendingPathComponent("room/room.usdz")
        try Data([1]).write(to: source)
        try store.writeAtomically(data: Data([0, 0]), to: destination)

        try store.copyAtomically(from: source, to: destination)

        XCTAssertEqual(try Data(contentsOf: destination), Data([1]))
        XCTAssertEqual(try leftoverTemporaryFiles(in: destination.deletingLastPathComponent()), [])
    }

    func testCopyFromMissingSourceThrowsWriteFailedAndKeepsDestination() throws {
        let destination = directory.appendingPathComponent("room.usdz")
        try store.writeAtomically(data: Data([7]), to: destination)

        XCTAssertThrowsError(try store.copyAtomically(from: directory.appendingPathComponent("missing.usdz"), to: destination)) { error in
            XCTAssertEqual(error as? PersistenceError, .writeFailed(file: "room.usdz", reason: FileStore.unreadableSourceReason))
        }
        XCTAssertEqual(try Data(contentsOf: destination), Data([7]))
        XCTAssertEqual(try leftoverTemporaryFiles(in: directory), [])
    }
}
