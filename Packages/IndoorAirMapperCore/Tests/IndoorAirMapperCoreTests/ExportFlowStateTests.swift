import XCTest
@testable import IndoorAirMapperCore

final class ExportFlowStateTests: XCTestCase {
    private let runA = UUID()
    private let runB = UUID()

    private func makeResult() -> ExportResult {
        ExportResult(
            archiveURL: URL(fileURLWithPath: "/tmp/IndoorAirMapper-Test.zip"),
            archiveFileName: "IndoorAirMapper-Test.zip",
            report: ExportValidationReport(checks: [ExportCheck(name: "manifest.json exists", passed: true)]),
            roomCount: 1,
            samplerCount: 2,
            hvacCount: 0
        )
    }

    // MARK: startingExport

    func testStartingExportFromIdleIsAllowed() {
        XCTAssertEqual(ExportFlowState.idle.startingExport(runID: runA), .exporting(runID: runA))
    }

    func testStartingExportWhileExportingReturnsNil() {
        let state = ExportFlowState.exporting(runID: runA)
        XCTAssertNil(state.startingExport(runID: runB))
    }

    func testStartingExportFromFailedIsAllowedRetry() {
        let state = ExportFlowState.failed(message: "Export could not be completed.", details: ["annotations.json failed validation."])
        XCTAssertEqual(state.startingExport(runID: runA), .exporting(runID: runA))
    }

    func testStartingExportFromSucceededIsAllowedExportAgain() {
        let state = ExportFlowState.succeeded(makeResult())
        XCTAssertEqual(state.startingExport(runID: runA), .exporting(runID: runA))
    }

    // MARK: applying a result or failure

    func testResultForTheCurrentRunIsApplied() {
        let state = ExportFlowState.exporting(runID: runA)
        let result = makeResult()
        XCTAssertEqual(state.applyingResult(result, runID: runA), .succeeded(result))
    }

    func testResultForADifferentRunIsIgnored() {
        let state = ExportFlowState.exporting(runID: runA)
        let unchanged = state.applyingResult(makeResult(), runID: runB)
        XCTAssertEqual(unchanged, state)
    }

    /// Covers the case in the finding: the flow moved on (here, back to idle) before a stale
    /// export's result arrives. The stale result must never resurrect a phase the flow left behind.
    func testResultArrivingAfterTheFlowMovedOnIsIgnored() {
        let movedOn = ExportFlowState.idle
        XCTAssertEqual(movedOn.applyingResult(makeResult(), runID: runA), .idle)
    }

    func testFailureForTheCurrentRunIsApplied() {
        let state = ExportFlowState.exporting(runID: runA)
        let next = state.applyingFailure(message: "Export could not be completed.", details: ["x"], runID: runA)
        XCTAssertEqual(next, .failed(message: "Export could not be completed.", details: ["x"]))
    }

    func testFailureForADifferentRunIsIgnored() {
        let state = ExportFlowState.exporting(runID: runA)
        let unchanged = state.applyingFailure(message: "irrelevant", details: [], runID: runB)
        XCTAssertEqual(unchanged, state)
    }
}
