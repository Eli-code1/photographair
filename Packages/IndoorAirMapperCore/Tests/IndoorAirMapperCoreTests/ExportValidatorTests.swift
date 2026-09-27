import XCTest
@testable import IndoorAirMapperCore

final class ExportValidatorTests: ExportServiceTestCase {
    private func exportedDemo() async throws -> (ExportResult, ExportExpectation) {
        let store = makeStore()
        let bundle = try await DemoClassroom.install(into: store, now: PersistenceFixtures.start)
        let result = try await makeService(store).exportProject(id: bundle.project.id)
        let expected = ExportExpectedRoom(folderName: "classroom-101", samplerCount: bundle.annotations.samplers.count, hvacCount: bundle.annotations.hvac.count, photoPaths: [], requiresUSDZ: false)
        return (result, ExportExpectation(rootFolderName: "IndoorAirMapper-DemoClassroom", rooms: [expected]))
    }

    func testMatchingExpectationPasses() async throws {
        let (result, expectation) = try await exportedDemo()
        XCTAssertTrue(ExportValidator.validate(archiveURL: result.archiveURL, expectation: expectation).passed)
    }

    func testWrongSamplerCountFails() async throws {
        let (result, expectation) = try await exportedDemo()
        var wrong = expectation
        wrong.rooms[0].samplerCount += 1

        let report = ExportValidator.validate(archiveURL: result.archiveURL, expectation: wrong)

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.failureDetails.contains { $0.contains("samplers") && $0.contains("annotations.json") }, "\(report.failureDetails)")
        XCTAssertTrue(report.failureDetails.contains { $0.contains("samplers.csv") }, "\(report.failureDetails)")
    }

    func testWrongRoomCountFails() async throws {
        let (result, expectation) = try await exportedDemo()
        var wrong = expectation
        wrong.rooms.append(ExportExpectedRoom(folderName: "room-2", samplerCount: 0, hvacCount: 0, photoPaths: [], requiresUSDZ: false))

        let report = ExportValidator.validate(archiveURL: result.archiveURL, expectation: wrong)

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.checks.contains { $0.name == "expected room count matches" && !$0.passed })
    }

    func testFileThatIsNotAZipFails() throws {
        let url = root.appendingPathComponent("broken.zip")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not a zip".utf8).write(to: url)

        let report = ExportValidator.validate(archiveURL: url, expectation: ExportExpectation(rootFolderName: "X", rooms: []))

        XCTAssertFalse(report.passed)
        XCTAssertFalse(report.checks.isEmpty)
    }

    func testCSVRecordCounterKeepsQuotedLineBreaksInOneRecord() {
        XCTAssertEqual(CSVRecordCounter.count("a,b\r\n1,\"x\r\ny\"\r\n2,\"q \"\"\n\"\"\"\r\n"), 3)
        XCTAssertEqual(CSVRecordCounter.count("a,b\r\n"), 1)
        XCTAssertEqual(CSVRecordCounter.count("a,b\r\n1,2"), 2)
        XCTAssertEqual(CSVRecordCounter.count(""), 0)
    }
}
