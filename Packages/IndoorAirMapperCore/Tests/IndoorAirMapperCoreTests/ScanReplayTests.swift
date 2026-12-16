import XCTest
@testable import IndoorAirMapperCore

final class ScanReplayTests: XCTestCase {
    func testFrameAloneCannotStartOrReviveCapture() {
        var gate = ScanStartup()
        XCTAssertEqual(gate.poll(elapsed: .seconds(1), scannerStarted: false, freshFrame: true, cancelled: false), .waiting)
        XCTAssertEqual(gate.poll(elapsed: .seconds(10), scannerStarted: false, freshFrame: false, cancelled: false), .timeoutWithFrames)
        XCTAssertEqual(gate.poll(elapsed: .seconds(11), scannerStarted: true, freshFrame: true, cancelled: false), .timeoutWithFrames)
    }

    func testCallbackTimeDecidesWhenPollStraddlesDeadline() {
        for ms in [9990, 10000, 10001, 10019] {
            var gate = ScanStartup()
            XCTAssertEqual(gate.poll(elapsed: .milliseconds(9970), acknowledgedAfter: nil,
                                     freshFrame: true, cancelled: false), .waiting)
            XCTAssertEqual(gate.poll(elapsed: .milliseconds(10020), acknowledgedAfter: .milliseconds(ms),
                                     freshFrame: true, cancelled: false), ms <= 10000 ? .started : .timeoutWithFrames)
        }
        var gate = ScanStartup()
        XCTAssertEqual(gate.poll(elapsed: .seconds(11), acknowledgedAfter: .seconds(9),
                                 freshFrame: false, cancelled: true), .cancelled)
    }

    func testLateCallbackCannotWinWhenAPollWasSkipped() {
        var gate = ScanStartup()
        XCTAssertEqual(gate.poll(elapsed: .milliseconds(9980), scannerStarted: false, freshFrame: true, cancelled: false), .waiting)
        XCTAssertEqual(gate.poll(elapsed: .milliseconds(10500), scannerStarted: true, freshFrame: true, cancelled: false), .timeoutWithFrames)
    }

    func testCancelWinsAndNewAttemptStartsClean() {
        var gate = ScanStartup()
        XCTAssertEqual(gate.poll(elapsed: .seconds(1), scannerStarted: true, freshFrame: true, cancelled: true), .cancelled)
        XCTAssertEqual(gate.poll(elapsed: .seconds(2), scannerStarted: true, freshFrame: true, cancelled: false), .cancelled)
        gate = ScanStartup()
        XCTAssertEqual(gate.poll(elapsed: .seconds(10), scannerStarted: true, freshFrame: false, cancelled: false), .started)
    }

    #if DEBUG
    func testScriptedCameraAtDifferentPollingRates() {
        let cases: [(ScanReplay, ScanStartup.Decision)] = [
            (.normal,.started), (.delayed,.started), (.framesOnly,.timeoutWithFrames),
            (.silent,.timeoutWithoutFrames), (.late,.timeoutWithFrames), (.frozen,.timeoutWithFrames), (.cancelled,.cancelled)
        ]
        XCTAssertEqual(cases.count, ScanReplay.allCases.count)
        for (scenario, expected) in cases {
            for step in [10, 50, 125, 250] {
                var gate = ScanStartup()
                for ms in stride(from: 0, through: 12000, by: step) {
                    let input = scenario.sample(ms)
                    gate.poll(elapsed: .milliseconds(ms), scannerStarted: input.started, freshFrame: input.fresh, cancelled: input.cancelled)
                    if ms < 10000 && !input.started && !input.cancelled { XCTAssertEqual(gate.decision, .waiting) }
                }
                XCTAssertEqual(gate.decision, expected, scenario.rawValue)
            }
        }
    }

    func testProjectedScanOnlyShowsOverlaysAfterStart() {
        for ratio in [0.5, 0.75, 1.33, 1.78] {
            for ms in stride(from: 100, through: 10000, by: 100) {
                let waiting = ScanReplay.scene(frameMS: ms, scanning: false, aspect: ratio)
                XCTAssertFalse(waiting.contains { $0.kind == "edge" || $0.kind == "opening" })
                let scene = ScanReplay.scene(frameMS: ms, scanning: true, aspect: ratio)
                XCTAssertEqual(scene.contains { $0.kind == "edge" }, ms >= 1000)
                XCTAssertEqual(scene.contains { $0.kind == "opening" }, ms >= 4000)
                XCTAssertTrue(scene.allSatisfy { $0.a.x.isFinite && $0.a.y.isFinite && $0.b.x.isFinite && $0.b.y.isFinite })
            }
        }
    }
    #endif
}
