import XCTest
@testable import IndoorAirMapperCore

/// The answers file: one for the whole app, next to the projects, append only.
final class HVACAnswerLogStoreTests: XCTestCase {
    private var root: URL?

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    private func makeDiskStore() -> ProjectStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HVACAnswers-\(UUID().uuidString)", isDirectory: true)
        self.root = root
        return ProjectStore(rootDirectory: root)
    }

    private func entry(_ outcome: HVACAnswerOutcome, projectID: UUID = UUID(), date: Date = Date(timeIntervalSince1970: 1_790_000_000)) -> HVACAnswerEntry {
        HVACAnswerEntry(date: date, projectID: projectID, roomID: UUID(), outcome: outcome, assignedType: nil, facts: HVACAnswerFacts(surfaceContext: .ceiling))
    }

    private func assertAppendsAndForgets(_ store: any HVACAnswerLogStoring) async throws {
        let empty = try await store.loadHVACAnswerLog()
        XCTAssertEqual(empty.entries, [])
        let first = entry(.confirmed)
        let second = entry(.rejected)
        try await store.appendHVACAnswer(first)
        try await store.appendHVACAnswer(second)
        var log = try await store.loadHVACAnswerLog()
        XCTAssertEqual(log.entries, [first, second])

        let forgetDate = Date(timeIntervalSince1970: 1_790_000_100)
        try await store.setHVACAnswersCountFrom(forgetDate)
        log = try await store.loadHVACAnswerLog()
        XCTAssertEqual(log.entries, [first, second], "forget keeps every entry")
        XCTAssertEqual(log.countsFrom, forgetDate)
        XCTAssertEqual(log.countedEntries, [])
    }

    func testDiskStoreAppendsAndForgets() async throws {
        try await assertAppendsAndForgets(makeDiskStore())
    }

    func testInMemoryStoreAppendsAndForgets() async throws {
        try await assertAppendsAndForgets(InMemoryProjectStore())
    }

    func testTheFileIsNextToTheProjectsAndOutlivesAProject() async throws {
        let store = makeDiskStore()
        let project = try await store.createProject(ProjectDraft(name: "Lab", date: Date(timeIntervalSince1970: 0)))
        try await store.appendHVACAnswer(entry(.addedByHand, projectID: project.id))
        let root = try XCTUnwrap(self.root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("hvac-answers.json").path))
        try await store.deleteProject(id: project.id)
        let reopened = ProjectStore(rootDirectory: root)
        let log = try await reopened.loadHVACAnswerLog()
        XCTAssertEqual(log.entries.count, 1, "the app never deletes an entry")
        XCTAssertEqual(log.schemaVersion, HVACAnswerLog.currentSchemaVersion)
    }

    /// A damaged file is never overwritten: that would lose every answer in it.
    func testADamagedFileIsNotOverwritten() async throws {
        let store = makeDiskStore()
        _ = try await store.listProjects()
        let root = try XCTUnwrap(self.root)
        let url = root.appendingPathComponent("hvac-answers.json")
        try Data("{not json".utf8).write(to: url)
        do {
            try await store.appendHVACAnswer(entry(.rejected))
            XCTFail("the append must fail")
        } catch {}
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "{not json")
    }

    func testEntriesOfAProjectAreSelected() {
        let a = UUID(), b = UUID()
        let log = HVACAnswerLog(entries: [entry(.confirmed, projectID: a), entry(.rejected, projectID: b), entry(.rejected, projectID: a)])
        XCTAssertEqual(log.entries(ofProject: a).count, 2)
    }
}
