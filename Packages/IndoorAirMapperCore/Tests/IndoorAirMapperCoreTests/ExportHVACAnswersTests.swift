import XCTest
@testable import IndoorAirMapperCore

/// Task 33: the answers about vents of the project's rooms go into the export as hvac-answers.json.
final class ExportHVACAnswersTests: ExportServiceTestCase {
    private func entry(projectID: UUID, roomID: UUID, _ outcome: HVACAnswerOutcome) -> HVACAnswerEntry {
        HVACAnswerEntry(date: Date(timeIntervalSince1970: 1_790_000_000), projectID: projectID, roomID: roomID, outcome: outcome,
                        assignedType: outcome == .rejected ? nil : .supply, facts: HVACAnswerFacts(surfaceContext: .floor, widthMeters: 0.3, heightMeters: 0.2))
    }

    func testTheProjectsAnswersAreExportedAndChecked() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        try await store.appendHVACAnswer(entry(projectID: project.id, roomID: room.id, .confirmed))
        try await store.appendHVACAnswer(entry(projectID: UUID(), roomID: UUID(), .rejected))
        try await store.appendHVACAnswer(entry(projectID: project.id, roomID: room.id, .addedByHand))

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        XCTAssertTrue(result.report.checks.contains { $0.name == "hvac-answers.json parses" && $0.passed })
        let json = try jsonObject(result, "hvac-answers.json")
        XCTAssertEqual(json["schemaVersion"] as? Int, 1)
        XCTAssertEqual(json["projectID"] as? String, project.id.uuidString)
        let entries = try XCTUnwrap(json["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.map { $0["outcome"] as? String }, ["confirmed", "addedByHand"], "only this project's answers")
    }

    func testAProjectWithoutAnswersExportsAnEmptyList() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let result = try await makeService(store).exportProject(id: project.id)
        let json = try jsonObject(result, "hvac-answers.json")
        XCTAssertEqual((json["entries"] as? [Any])?.count, 0)
        XCTAssertTrue(result.report.passed)
    }

    func testTheReadmeExplainsTheFile() {
        let readme = ExportReadme.text(projectName: "Lab", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("hvac-answers.json"))
        for line in readme.split(separator: "\n") {
            XCTAssertLessThanOrEqual(line.count, 90, String(line))
        }
    }
}
