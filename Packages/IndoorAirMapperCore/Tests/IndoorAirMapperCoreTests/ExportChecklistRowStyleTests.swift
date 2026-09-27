import XCTest
@testable import IndoorAirMapperCore

final class ExportChecklistRowStyleTests: ExportServiceTestCase {
    func testConstantMatchesTheNameTheValidatorProduces() {
        XCTAssertEqual(ExportCheckNames.roomsSkipped, "Rooms skipped")
    }

    func testOrdinaryPassedCheckIsStylePassed() {
        let check = ExportCheck(name: "manifest.json exists", passed: true)
        XCTAssertEqual(ExportChecklistRowStyle.style(for: check), .passed)
    }

    func testFailedCheckIsStyleFailed() {
        let check = ExportCheck(name: "manifest.json exists", passed: false, detail: "manifest.json is missing.")
        XCTAssertEqual(ExportChecklistRowStyle.style(for: check), .failed)
    }

    /// A failed check must never read as a warning just because it happens to share the reserved
    /// name: a broken export is still a failure, not an FYI.
    func testFailedCheckNamedRoomsSkippedIsStillStyleFailed() {
        let check = ExportCheck(name: ExportCheckNames.roomsSkipped, passed: false, detail: "something else went wrong")
        XCTAssertEqual(ExportChecklistRowStyle.style(for: check), .failed)
    }

    func testPassedRoomsSkippedCheckIsStyleWarning() {
        let check = ExportCheck(name: ExportCheckNames.roomsSkipped, passed: true, detail: "Room X: folder missing")
        XCTAssertEqual(ExportChecklistRowStyle.style(for: check), .warning)
    }

    /// End to end: a real export whose project lists a room with a missing folder produces the
    /// validator's actual "Rooms skipped" check (spec §81), and that check classifies as a warning.
    func testRealExportWithASkippedRoomProducesAWarningStyledCheck() async throws {
        let store = makeStore()
        let (project, kept) = try await makeSyntheticProject(store)
        let lost = try await store.createRoom(projectID: project.id, name: "Lost Room")
        try FileManager.default.removeItem(at: roomFolder(project.id, lost.id))

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        XCTAssertEqual(result.roomCount, 1)
        _ = kept
        let skippedCheck = try XCTUnwrap(result.report.checks.first { $0.name == ExportCheckNames.roomsSkipped })
        XCTAssertEqual(ExportChecklistRowStyle.style(for: skippedCheck), .warning)

        // Every other check in a passing report is an ordinary pass.
        for check in result.report.checks where check.name != ExportCheckNames.roomsSkipped {
            XCTAssertEqual(ExportChecklistRowStyle.style(for: check), .passed, check.name)
        }
    }
}
