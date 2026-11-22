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

    /// Task 41: the labels of the picture go with the answer, its feature print stays on the iPad.
    func testTheExportKeepsTheLabelsAndLeavesOutTheFeaturePrint() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        var answer = entry(projectID: project.id, roomID: room.id, .confirmed)
        answer.facts.visionLabels = [HVACVisionLabel(identifier: "structure", confidence: 0.5)]
        answer.facts.featurePrint = HVACFeaturePrint(revision: 2, values: [1, 0, 0])
        try await store.appendHVACAnswer(answer)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        let facts = try XCTUnwrap((try jsonObject(result, "hvac-answers.json")["entries"] as? [[String: Any]])?.first?["facts"] as? [String: Any])
        XCTAssertNotNil(facts["visionLabels"])
        XCTAssertNil(facts["featurePrint"])
        let kept = try await store.loadHVACAnswerLog()
        XCTAssertNotNil(kept.entries.first?.facts.featurePrint, "the iPad keeps it")
        let readme = ExportReadme.text(projectName: "Lab", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("labels"))
    }

    /// Task 52: the look of the picture goes with the answer as a number from 0 to 1, as the other facts do.
    func testTheExportKeepsTheLookOfThePicture() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        var answer = entry(projectID: project.id, roomID: room.id, .confirmed)
        answer.facts.ventLook = 0.875
        try await store.appendHVACAnswer(answer)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        let facts = try XCTUnwrap((try jsonObject(result, "hvac-answers.json")["entries"] as? [[String: Any]])?.first?["facts"] as? [String: Any])
        XCTAssertEqual(facts["ventLook"] as? Double, 0.875)
        let readme = ExportReadme.text(projectName: "Lab", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("ventLook"))
    }

    func testAProjectWithoutAnswersExportsAnEmptyList() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let result = try await makeService(store).exportProject(id: project.id)
        let json = try jsonObject(result, "hvac-answers.json")
        XCTAssertEqual((json["entries"] as? [Any])?.count, 0)
        XCTAssertTrue(result.report.passed)
    }

    /// An answers file the iPad can't read never stops the export: the file says so, has no entries, and the damaged
    /// file on the iPad is left as it was (it is never overwritten).
    func testAnUnreadableAnswersFileStillExportsAndSaysSo() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let log = root.appendingPathComponent(HVACAnswerLog.fileName)
        let damaged = Data("not json".utf8)
        try damaged.write(to: log)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        let json = try jsonObject(result, "hvac-answers.json")
        XCTAssertEqual(json["answersReadable"] as? Bool, false)
        XCTAssertEqual((json["entries"] as? [Any])?.count, 0)
        XCTAssertEqual(try Data(contentsOf: log), damaged)
    }

    /// The date from which the app learns goes with the answers; with none set the key is there and null.
    func testTheDateTheAnswersCountFromIsExported() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        try await store.appendHVACAnswer(entry(projectID: project.id, roomID: room.id, .confirmed))
        var json = try jsonObject(try await makeService(store).exportProject(id: project.id), "hvac-answers.json")
        XCTAssertEqual(json["answersReadable"] as? Bool, true)
        XCTAssertTrue(json["countsFrom"] is NSNull, "\(String(describing: json["countsFrom"]))")

        try await store.setHVACAnswersCountFrom(Date(timeIntervalSince1970: 1_790_000_600))
        json = try jsonObject(try await makeService(store).exportProject(id: project.id), "hvac-answers.json")
        XCTAssertEqual(json["countsFrom"] as? String, "2026-09-21T14:23:20Z")
        XCTAssertEqual((json["entries"] as? [Any])?.count, 1, "the entries stay; only the date says which count")
    }

    func testTheReadmeExplainsTheFile() {
        let readme = ExportReadme.text(projectName: "Lab", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("hvac-answers.json"))
        for line in readme.split(separator: "\n") {
            XCTAssertLessThanOrEqual(line.count, 90, String(line))
        }
    }
}
