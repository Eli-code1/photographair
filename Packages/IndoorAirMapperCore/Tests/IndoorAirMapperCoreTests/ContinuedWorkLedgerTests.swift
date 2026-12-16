import XCTest
@testable import IndoorAirMapperCore

/// What the camera-only test's keep-running work tells iOS (`ContinuedWorkLedger`). iOS ends an app whose expired
/// task isn't marked complete, so an expiry must complete it at once, and only once.
final class ContinuedWorkLedgerTests: XCTestCase {
    func testAnExpiryCompletesTheTaskAsFailedAtOnce() {
        var ledger = ContinuedWorkLedger(steps: 10)
        XCTAssertEqual(ledger.attach(), [.progress(done: 0, total: 10, subtitle: "Step 1 of 10")])
        XCTAssertEqual(ledger.expire(), [.complete(success: false)])
    }

    func testNothingMoreIsSentAfterAnExpiry() {
        var ledger = ContinuedWorkLedger(steps: 10)
        _ = ledger.attach()
        _ = ledger.expire()
        XCTAssertEqual(ledger.step(), [])
        XCTAssertEqual(ledger.end(success: true), [])
        XCTAssertEqual(ledger.expire(), [])
    }

    func testTheEndCompletesOnce() {
        var ledger = ContinuedWorkLedger(steps: 3)
        _ = ledger.attach()
        XCTAssertEqual(ledger.step(), [.progress(done: 1, total: 3, subtitle: "Step 2 of 3")])
        XCTAssertEqual(ledger.end(success: true), [.complete(success: true)])
        XCTAssertEqual(ledger.end(success: true), [])
        XCTAssertEqual(ledger.expire(), [])
    }

    /// The work may finish before iOS hands the task over: the task is completed the moment it arrives.
    func testATaskThatArrivesAfterTheEndIsCompletedAtOnce() {
        var ledger = ContinuedWorkLedger(steps: 3)
        XCTAssertEqual(ledger.end(success: true), [])
        XCTAssertEqual(ledger.attach(), [.complete(success: true)])
    }

    func testStepsBeforeTheTaskArrivesAreCaughtUp() {
        var ledger = ContinuedWorkLedger(steps: 5)
        XCTAssertEqual(ledger.step(), [])
        XCTAssertEqual(ledger.step(), [])
        XCTAssertEqual(ledger.attach(), [.progress(done: 2, total: 5, subtitle: "Step 3 of 5")])
    }

    /// The bar never reaches the end before the work does.
    func testStepsStopShortOfTheEnd() {
        var ledger = ContinuedWorkLedger(steps: 2)
        _ = ledger.attach()
        _ = ledger.step()
        XCTAssertEqual(ledger.step(), [.progress(done: 1, total: 2, subtitle: "Step 2 of 2")])
    }

    /// The system's notice shows a plain step, never a model's name or a technical message.
    func testTheNoticeSaysOnlyTheStep() {
        var ledger = ContinuedWorkLedger(steps: 40)
        _ = ledger.attach()
        for _ in 0..<11 { _ = ledger.step() }
        guard case .progress(_, _, let subtitle) = ledger.step().first else { return XCTFail("no progress") }
        XCTAssertEqual(subtitle, "Step 13 of 40")
    }
}
