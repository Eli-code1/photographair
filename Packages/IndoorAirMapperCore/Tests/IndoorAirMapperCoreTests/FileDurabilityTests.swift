import XCTest
@testable import IndoorAirMapperCore

/// Which files are pushed all the way to storage before they replace the old file, and what
/// happens when the volume cannot do that.
final class FileDurabilityTests: XCTestCase {
    /// Stands in for the two calls of the system and keeps what was called.
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var made: [String] = []
        var fullResult: Int32 = 0
        var plainResult: Int32 = 0

        var all: [String] {
            lock.lock(); defer { lock.unlock() }
            return made
        }

        private func note(_ call: String) {
            lock.lock(); defer { lock.unlock() }
            made.append(call)
        }

        var sync: FileSyncCalls {
            FileSyncCalls(
                fullSync: { [self] _ in note("full"); return fullResult },
                plainSync: { [self] _ in note("plain"); return plainResult }
            )
        }
    }

    private var directory: URL!
    private let calls = Calls()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FileDurabilityTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private let smallFilesThatCostWork = ["project.json", "room.json", "annotations.json", "opening-states.json", "scan-alignment.json", "room-geometry.json"]
    private let filesThatCanBeMadeAgain = ["room.usdz", "captured-room.json", "captured-room-data.json", "world-map.arworldmap", "001.heic", "candidate-0001.jpg", "airflow.json", "manifest.json", "hvac-candidates.json"]

    func testTheKindOfFileDecides() {
        for name in smallFilesThatCostWork {
            XCTAssertEqual(FileDurability.of(fileNamed: name), .full, name)
        }
        for name in filesThatCanBeMadeAgain {
            XCTAssertEqual(FileDurability.of(fileNamed: name), .plain, name)
        }
    }

    func testTheListNamesTheFilesTheStoreReallyWrites() {
        let disk = ProjectSerializer(rootDirectory: directory)
        let project = UUID()
        let room = UUID()
        let written = [
            disk.projectFile(project), disk.roomFile(project, room), disk.annotationsFile(project, room),
            disk.roomDirectory(project, room).appendingPathComponent(OpeningStateLog.fileName),
            disk.artifactFile(.scanAlignment, project, room),
            disk.geometryFile(project, room),
        ]
        XCTAssertEqual(written.map(\.lastPathComponent), smallFilesThatCostWork)
        XCTAssertEqual(FileDurability.of(fileNamed: disk.artifactFile(.usdz, project, room).lastPathComponent), .plain)
    }

    func testSmallFilesThatCostWorkArePushedAllTheWay() throws {
        let store = FileStore(sync: calls.sync)
        try store.writeAtomically(data: Data("{}".utf8), to: directory.appendingPathComponent("annotations.json"))
        XCTAssertEqual(calls.all, ["full"])
    }

    func testLargeFilesGetThePlainCall() throws {
        let store = FileStore(sync: calls.sync)
        try store.writeAtomically(data: Data("model".utf8), to: directory.appendingPathComponent("room.usdz"))
        XCTAssertEqual(calls.all, ["plain"])
    }

    func testAnEncodedFileGoesByItsNameToo() throws {
        let store = FileStore(sync: calls.sync)
        try store.writeAtomically(RoomAnnotations(roomID: UUID()), to: directory.appendingPathComponent("annotations.json"))
        try store.writeAtomically(AirflowDocument(roomID: UUID()), to: directory.appendingPathComponent("airflow.json"))
        XCTAssertEqual(calls.all, ["full", "plain"])
    }

    func testACopiedFileGoesByItsNameToo() throws {
        let source = directory.appendingPathComponent("source.bin")
        try Data("x".utf8).write(to: source)
        let store = FileStore(sync: calls.sync)
        try store.copyAtomically(from: source, to: directory.appendingPathComponent("scan-alignment.json"))
        try store.copyAtomically(from: source, to: directory.appendingPathComponent("room.usdz"))
        XCTAssertEqual(calls.all, ["full", "plain"])
    }

    func testVolumeThatCannotPushAllTheWayFallsBackAndTheSaveSucceeds() throws {
        for unsupported in [ENOTSUP, ENOTTY, EINVAL] {
            let calls = Calls()
            calls.fullResult = unsupported
            let url = directory.appendingPathComponent("room.json")
            try FileStore(sync: calls.sync).writeAtomically(data: Data("\(unsupported)".utf8), to: url)
            XCTAssertEqual(calls.all, ["full", "plain"], "errno \(unsupported)")
            XCTAssertEqual(try Data(contentsOf: url), Data("\(unsupported)".utf8))
        }
    }

    func testAnotherErrorOfTheFullCallFailsTheSaveAndKeepsTheOldFile() throws {
        let url = directory.appendingPathComponent("project.json")
        try Data("old".utf8).write(to: url)
        calls.fullResult = EIO

        XCTAssertThrowsError(try FileStore(sync: calls.sync).writeAtomically(data: Data("new".utf8), to: url)) { error in
            guard case .writeFailed(let file, _) = error as? PersistenceError else { return XCTFail("got \(error)") }
            XCTAssertEqual(file, "project.json")
        }
        XCTAssertEqual(calls.all, ["full"], "no second try after an error of the drive")
        XCTAssertEqual(try Data(contentsOf: url), Data("old".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["project.json"])
    }

    func testAnErrorOfThePlainCallFailsTheSave() throws {
        let url = directory.appendingPathComponent("room.usdz")
        calls.plainResult = EIO
        XCTAssertThrowsError(try FileStore(sync: calls.sync).writeAtomically(data: Data("new".utf8), to: url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        let fallback = Calls()
        fallback.fullResult = ENOTSUP
        fallback.plainResult = EIO
        XCTAssertThrowsError(try FileStore(sync: fallback.sync).writeAtomically(data: Data("new".utf8), to: directory.appendingPathComponent("room.json")))
    }

    func testTheStoreOfTheAppUsesTheCallsOfTheSystem() throws {
        // The real calls on a real file: both must succeed or fall back, and the file must be there.
        let url = directory.appendingPathComponent("annotations.json")
        try FileStore().writeAtomically(data: Data("{}".utf8), to: url)
        try FileStore().writeAtomically(data: Data("model".utf8), to: directory.appendingPathComponent("room.usdz"))
        XCTAssertEqual(try Data(contentsOf: url), Data("{}".utf8))
    }
}
