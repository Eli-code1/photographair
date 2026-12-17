import XCTest
@testable import IndoorAirMapperCore

/// Task 89 (the owner's build 96 scan, 2026-11-24: "please add a loading indicator when the camera loads for the first time
/// till it loads"): the log showed 7.3 s from the capture phase to RoomPlan's "started", with a black screen and
/// nothing said. A spinner with a short line stays over the capture until RoomPlan says the capture is running.
final class ScanCameraStartTests: XCTestCase {
    func testTheLineIsCalmAndShort() {
        XCTAssertEqual(ScanCameraStart.text, "Starting the camera")
        XCTAssertEqual(AppMessage.captureCameraStarting.kind, .information)
        XCTAssertEqual(AppMessage.captureCameraStarting.texts, [ScanCameraStart.text])
        XCTAssertEqual(AppMessage.captureCameraStarting.place, .captureScreen)
    }

    func testShownWhileCapturingUntilRoomPlanHasStarted() {
        XCTAssertTrue(ScanCameraStart.showsSpinner(isCapturing: true, captureHasStarted: false))
        XCTAssertFalse(ScanCameraStart.showsSpinner(isCapturing: true, captureHasStarted: true))
    }

    func testNotShownOutsideTheCapture() {
        XCTAssertFalse(ScanCameraStart.showsSpinner(isCapturing: false, captureHasStarted: false), "processing has its own line")
    }
}
