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

    /// A damaged file is never overwritten: that would lose every answer in it. Audit VENT-16 (task 96): it is moved aside
    /// under a dated name, kept as it was, and a new file starts, so the next answers and Forget work again.
    func testADamagedFileIsMovedAsideAndANewOneStarts() async throws {
        let store = makeDiskStore()
        _ = try await store.listProjects()
        let root = try XCTUnwrap(self.root)
        let url = root.appendingPathComponent("hvac-answers.json")
        try Data("{not json".utf8).write(to: url)
        try await store.appendHVACAnswer(entry(.rejected))
        let log = try await store.loadHVACAnswerLog()
        XCTAssertEqual(log.entries.map(\.outcome), [.rejected])
        let aside = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("hvac-answers-unreadable-") }
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(aside[0]), encoding: .utf8), "{not json")
        try await store.setHVACAnswersCountFrom(Date(timeIntervalSince1970: 1_800_000_000))
    }

    /// Audit VENT-16: one entry with a word this build doesn't know costs that entry, not the whole file.
    func testOneUnknownEntryCostsOnlyItself() async throws {
        let store = makeDiskStore()
        try await store.appendHVACAnswer(entry(.rejected))
        try await store.appendHVACAnswer(entry(.confirmed))
        let root = try XCTUnwrap(self.root)
        let url = root.appendingPathComponent("hvac-answers.json")
        let text = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\"confirmed\"", with: "\"aNewerOutcome\"")
        try Data(text.utf8).write(to: url)
        let log = try await store.loadHVACAnswerLog()
        XCTAssertEqual(log.entries.map(\.outcome), [.rejected])
    }

    /// Review of task 96, M3: an entry with a word of a newer build survives the next answer, Forget and a removal, in
    /// its place, so the newer build reads it again.
    func testAnUnknownEntrySurvivesTheNextWrites() async throws {
        let store = makeDiskStore()
        let first = entry(.rejected)
        try await store.appendHVACAnswer(first)
        try await store.appendHVACAnswer(entry(.confirmed))
        let root = try XCTUnwrap(self.root)
        let url = root.appendingPathComponent("hvac-answers.json")
        let text = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\"confirmed\"", with: "\"aNewerOutcome\"")
        try Data(text.utf8).write(to: url)

        let later = entry(.addedByHand)
        try await store.appendHVACAnswer(later)
        try await store.setHVACAnswersCountFrom(Date(timeIntervalSince1970: 0))
        _ = try await store.removeHVACAnswerConfirmed(candidateID: UUID())

        let written = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(written.contains("aNewerOutcome"), "the unknown entry is still in the file")
        let log = try await store.loadHVACAnswerLog()
        XCTAssertEqual(log.entries.map(\.id), [first.id, later.id])
        XCTAssertEqual(log.unreadEntries.count, 1)
        XCTAssertEqual(log.unreadEntries.first?.after, 1, "in its place, between the two it stood between")
        let restored = written.replacingOccurrences(of: "\"aNewerOutcome\"", with: "\"confirmed\"")
        let asTheNewerBuildReadsIt = try JSONCoding.decoder().decode(HVACAnswerLog.self, from: Data(restored.utf8))
        XCTAssertEqual(asTheNewerBuildReadsIt.entries.map(\.outcome), [.rejected, .confirmed, .addedByHand])
        XCTAssertTrue(asTheNewerBuildReadsIt.unreadEntries.isEmpty)
    }

    /// Review of task 96, M3: a file of a newer build is refused for a write as for a read, and stays where it is.
    func testAFileOfANewerBuildIsNeverMovedAside() async throws {
        let store = makeDiskStore()
        _ = try await store.listProjects()
        let root = try XCTUnwrap(self.root)
        let url = root.appendingPathComponent("hvac-answers.json")
        let newer = #"{"schemaVersion": 4, "entries": []}"#
        try Data(newer.utf8).write(to: url)
        do {
            try await store.appendHVACAnswer(entry(.rejected))
            XCTFail("a newer file must be refused")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .unsupportedSchemaVersion(found: 4, file: HVACAnswerLog.fileName))
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), newer)
        let aside = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("hvac-answers-unreadable-") }
        XCTAssertEqual(aside, [])
    }

    func testEntriesOfAProjectAreSelected() {
        let a = UUID(), b = UUID()
        let log = HVACAnswerLog(entries: [entry(.confirmed, projectID: a), entry(.rejected, projectID: b), entry(.rejected, projectID: a)])
        XCTAssertEqual(log.entries(ofProject: a).count, 2)
    }
}
