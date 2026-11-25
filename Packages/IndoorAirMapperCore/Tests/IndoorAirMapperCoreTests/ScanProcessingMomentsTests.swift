import XCTest
@testable import IndoorAirMapperCore

/// Task 91: what happens between Finish and the completion screen, and around short moments the
/// app is not active. From the bug hunt of the scan of 2026-11-24 (bugs 3 to 6).
final class ScanProcessingMomentsTests: XCTestCase {
    // MARK: - Bug 3: the vent search rests while the room is worked out

    func testThePausedVentSearchReadsNoFrame() {
        // In both developer self tests that tapped Finish while the vent model still loaded, the camera stopped
        // 1.3 to 2.3 s after Finish. The vent search went on reading frames through the processing.
        let decision = HVACPipelinePolicy.decide(
            isPaused: true, isDetectionRunning: false, isSamplingAllowed: true, activeRoomMatches: true,
            trackingIsNormal: true, frameIsNew: true
        )
        XCTAssertEqual(decision, .skipPaused)
        XCTAssertEqual(
            HVACPipelinePolicy.decide(
                isPaused: false, isDetectionRunning: false, isSamplingAllowed: true, activeRoomMatches: true,
                trackingIsNormal: true, frameIsNew: true
            ),
            .process
        )
    }

    // MARK: - Bug 4: the samples of the capture are the evidence of the scan

    func testTheCheckOfTheScanUsesTheCaptureWhenThePlaceWasLostOnlyAfterFinish() {
        XCTAssertEqual(ScanRules.samplesForTheCheckOfTheScan(frameKeptAfterProcessing: true, frameHeldThroughTheCapture: true), .captureAndNow)
        XCTAssertEqual(ScanRules.samplesForTheCheckOfTheScan(frameKeptAfterProcessing: true, frameHeldThroughTheCapture: false), .captureAndNow)
        XCTAssertEqual(ScanRules.samplesForTheCheckOfTheScan(frameKeptAfterProcessing: false, frameHeldThroughTheCapture: true), .captureOnly)
        XCTAssertEqual(ScanRules.samplesForTheCheckOfTheScan(frameKeptAfterProcessing: false, frameHeldThroughTheCapture: false), .notChecked)
    }

    func testTheDelayedCheckLooksForSeveralSeconds() {
        // It used to judge one camera frame by the rule of a scan: one wall direction, or a cluttered corner
        // called serious from a single look.
        XCTAssertGreaterThanOrEqual(ScanRules.delayedCheckSeconds, FrameVerificationRules.minimumSeconds)
        XCTAssertLessThanOrEqual(ScanRules.delayedCheckSeconds, FrameVerificationRules.timeLimitSeconds)
        XCTAssertGreaterThanOrEqual(ScanRules.delayedCheckSeconds / FrameVerificationRules.secondsBetweenSamples, 4)
    }
}
