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
}
