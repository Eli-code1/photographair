import XCTest
@testable import IndoorAirMapperCore

/// A fresh temp root per test, plus path and store helpers shared by the disk store's tests.
class ProjectStoreTestCase: XCTestCase {
    private(set) var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ProjectStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let root, FileManager.default.fileExists(atPath: root.path) {
            try makeWritable(root)
            try FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    /// Read-only folders made by a test would otherwise block cleanup.
    private func makeWritable(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return }
        for case let item as URL in enumerator {
            let values = try item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values.isDirectory == true, values.isSymbolicLink != true {
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: item.path)
            }
        }
    }

    let clock = TestClock()

    func makeStore() -> ProjectStore {
        ProjectStore(rootDirectory: root, now: clock.function)
    }

    var projectsFolder: URL { root.appendingPathComponent("Projects") }

    func projectFolder(_ id: UUID) -> URL {
        projectsFolder.appendingPathComponent(id.uuidString)
    }

    func roomFolder(_ projectID: UUID, _ roomID: UUID) -> URL {
        projectFolder(projectID).appendingPathComponent("rooms").appendingPathComponent(roomID.uuidString)
    }

    func makeProjectAndRoom(_ store: ProjectStore, name: String = "Engineering 214") async throws -> (Project, RoomRecord) {
        let project = try await store.createProject(ProjectDraft(name: name, date: PersistenceFixtures.start))
        let room = try await store.createRoom(projectID: project.id, name: "Room 214")
        return (project, room)
    }

    func allFiles(under folder: URL) -> [String] {
        let base = folder.resolvingSymlinksInPath().pathComponents.count
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        var paths: [String] = []
        while let item = enumerator?.nextObject() as? URL {
            if (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                paths.append(item.resolvingSymlinksInPath().pathComponents.dropFirst(base).joined(separator: "/"))
            }
        }
        return paths.sorted()
    }

    func expectError(_ expected: PersistenceError, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? PersistenceError, expected, file: file, line: line)
        }
    }
}
