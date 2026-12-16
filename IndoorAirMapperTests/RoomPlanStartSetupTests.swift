import ARKit
import RoomPlan
import XCTest
@testable import IndoorAirMapper

/// Field, build 107 on iPadOS 27.2.1: Start Scan never got RoomPlan going (8 runs asked for, no RoomPlan event, the
/// camera session with no configuration or only the app's own). These check the setup the app hands RoomPlan at its
/// run, without waiting for RoomPlan to say it started, which it never does here (RoomPlan doesn't run in the simulator).
@MainActor
final class RoomPlanStartSetupTests: XCTestCase {
    /// The simulator's RoomCaptureView comes back with a camera session of its own (RoomPlanLifetimeProbeTests, on
    /// iOS 26.5 and 27.2), the same setup the field showed: RoomPlan's run reaching another session than the app's.
    func testRoomPlanRunsTheAppsCameraSession() throws {
        let manager = ARSessionManager()
        let service = RoomCaptureService(sessionManager: manager)
        let view = try XCTUnwrap(service.captureView as? RoomCaptureView)

        service.startCapture()

        XCTAssertTrue(view.captureSession?.arSession === manager.session,
                      "RoomPlan must run the one camera session the app shares with placing")
        XCTAssertFalse(service.hasStarted, "nothing here may stand in for RoomPlan saying it started")
        service.cancelCapture()
    }

    func testTheRecorderLeavesTheDelegatePlaceWhileAScanCaptures() {
        let manager = ARSessionManager()
        XCTAssertTrue(manager.session.delegate === manager.lifeRecorder, "the recorder hears the session outside a scan")

        manager.beginRoom(UUID())

        XCTAssertNil(manager.session.delegate, "the place is RoomPlan's alone during its capture")
        manager.endRoom()
    }

    func testTheRecorderGivesBackADelegateItWrappedWhenAScanCaptures() {
        let session = ARSession()
        let recorder = AppLifeRecorder(session: session)
        let other = OtherDelegate()
        session.delegate = other
        recorder.listen(to: session)
        XCTAssertFalse(session.delegate === other, "outside a scan the recorder wraps another delegate")

        recorder.listen(to: session, roomPlanCaptures: true)

        XCTAssertTrue(session.delegate === other)
        recorder.listen(to: session, roomPlanCaptures: true)
        XCTAssertTrue(session.delegate === other, "and leaves it there on every later reading of the capture")
    }

    private final class OtherDelegate: NSObject, ARSessionDelegate {}
}
