import XCTest
import IndoorAirMapperCore
@testable import IndoorAirMapper

/// Blind round 3, R3-1: after Finish Room the flow lets RoomPlan go while it saves (`save` sets `captureService = nil`,
/// then `releaseCaptureAndRunAnnotationAgain` lets the session's copy go, waits and runs the annotation configuration),
/// because RoomPlan's view kept alive turns the next camera view black (commit 6cf7973f). The wait for the result must
/// not hold the scanner past that point. The stand-in scanner can't show it on a screen: a label going changes nothing.
@MainActor
final class ScanResultDeliveryTests: XCTestCase {
    private final class FakeScanner: RoomCapturing {
        let captureView = UIView()
        private(set) var hasStarted = false
        private let outcome = RoomCaptureOutcomeBox()

        func startCapture() { hasStarted = true }
        func finishCapture() { outcome.resolve(.success(.fixture(MockRoomCaptureService.makeGeometry(capturedAt: Date())))) }
        func cancelCapture() { outcome.resolve(.failure(CancellationError())) }
        func result() async throws -> RoomCaptureResult { try await outcome.value() }
    }

    /// Who holds the scanner in the app: the flow's `captureService` and the session manager's `heldCapture`.
    @MainActor private final class Holders {
        var scanner: FakeScanner?
        var goneWhileSaving: Bool?
        var failed = false
        var saved = false
    }

    func testTheScannerIsGoneOnceTheFlowLetsGoOfItWhileSaving() async {
        let holders = Holders()
        holders.scanner = FakeScanner()
        weak var watched = holders.scanner
        let task = ScanFlowModel.deliverResult(of: holders.scanner!, save: { _ in
            // What `save` does before the annotation configuration runs.
            holders.scanner = nil
            holders.goneWhileSaving = watched == nil
        }, fail: { _ in holders.failed = true })
        watched?.finishCapture()
        await task.value
        XCTAssertFalse(holders.failed)
        XCTAssertEqual(holders.goneWhileSaving, true, "the wait for the result still held RoomPlan while the flow let it go")
    }

    /// While it waits, the scanner stays: the flow holds it anyway, and its result must still arrive.
    func testTheResultStillArrivesWhileTheScannerRuns() async {
        let holders = Holders()
        holders.scanner = FakeScanner()
        let task = ScanFlowModel.deliverResult(of: holders.scanner!, save: { _ in holders.saved = true }, fail: { _ in holders.failed = true })
        holders.scanner?.finishCapture()
        await task.value
        XCTAssertTrue(holders.saved)
        XCTAssertFalse(holders.failed)
    }

    func testACancelIsNeitherSavedNorAFailure() async {
        let holders = Holders()
        holders.scanner = FakeScanner()
        let task = ScanFlowModel.deliverResult(of: holders.scanner!, save: { _ in holders.saved = true }, fail: { _ in holders.failed = true })
        holders.scanner?.cancelCapture()
        await task.value
        XCTAssertFalse(holders.saved)
        XCTAssertFalse(holders.failed)
    }
}
