import ARKit
import RoomPlan
import UIKit
import XCTest

/// What RoomPlan's own view does with the objects the app hands it, measured on the simulator's copy of the SDK. Each
/// line starting with "PROBE" is a fact for the scan start investigation (2026-12-16). Nothing here starts a camera.
@MainActor
final class RoomPlanLifetimeProbeTests: XCTestCase {
    private final class Listener: NSObject, RoomCaptureSessionDelegate {
        var events: [String] = []
        func captureSession(_ session: RoomCaptureSession, didStartWith configuration: RoomCaptureSession.Configuration) { events.append("didStart") }
        func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: (any Error)?) {
            events.append("didEnd error=\(error.map { String(describing: $0) } ?? "none")")
        }
        func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) { events.append("didUpdate") }
        func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) { events.append("instruction") }
    }

    private func probe(_ line: String) {
        print("PROBE \(line)")
    }

    private func describe(_ session: ARSession) -> String {
        let delegate = session.delegate.map { String(describing: type(of: $0)) } ?? "none"
        let configuration = session.configuration.map { String(describing: type(of: $0)) } ?? "none"
        return "delegate=\(delegate) configuration=\(configuration)"
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testWhatRoomPlansViewDoesWithTheSessionItIsGiven() {
        probe("isSupported=\(RoomCaptureSession.isSupported) os=\(UIDevice.current.systemVersion)")
        let session = ARSession()
        probe("before the view: \(describe(session))")
        let view = RoomCaptureView(frame: .zero, arSession: session)
        let atInit: RoomCaptureSession? = view.captureSession
        probe("at init: captureSession=\(atInit != nil) usesGivenSession=\(atInit?.arSession === session) \(describe(session))")

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 1366))
        let container = UIView(frame: window.bounds)
        window.addSubview(container)
        window.isHidden = false
        view.frame = container.bounds
        container.addSubview(view)
        view.layoutIfNeeded()
        spin(0.5)
        let inWindow: RoomCaptureSession? = view.captureSession
        probe("in a window, laid out: sameSession=\(inWindow === atInit) usesGivenSession=\(inWindow?.arSession === session) \(describe(session))")

        // The scan screen may move the view to a newer container.
        let second = UIView(frame: window.bounds)
        window.addSubview(second)
        view.removeFromSuperview()
        second.addSubview(view)
        view.layoutIfNeeded()
        spin(0.3)
        probe("after a move: sameSession=\(view.captureSession === atInit) \(describe(session))")

        let listener = Listener()
        view.captureSession?.delegate = listener
        view.captureSession?.run(configuration: RoomCaptureSession.Configuration())
        spin(3)
        probe("3 s after run: sameSession=\(view.captureSession === atInit) events=\(listener.events) \(describe(session))")
        view.captureSession?.stop(pauseARSession: true)
        spin(1)
        probe("after stop: events=\(listener.events) \(describe(session))")
        window.isHidden = true
    }

    func testWhichConstructionUsesTheGivenSession() {
        let zeroSession = ARSession()
        let zero = RoomCaptureView(frame: .zero, arSession: zeroSession)
        probe("view at 0x0: usesGivenSession=\(zero.captureSession?.arSession === zeroSession)")

        let sizedSession = ARSession()
        let sized = RoomCaptureView(frame: CGRect(x: 0, y: 0, width: 1024, height: 1366), arSession: sizedSession)
        probe("view at full size: usesGivenSession=\(sized.captureSession?.arSession === sizedSession)")

        let ownSession = ARSession()
        let standalone = RoomCaptureSession(arSession: ownSession)
        probe("RoomCaptureSession(arSession:): usesGivenSession=\(standalone.arSession === ownSession)")

        let plain = RoomCaptureView(frame: .zero)
        probe("view without a session: hasSession=\(plain.captureSession != nil)")

        let assigned = ARSession()
        let later = RoomCaptureView(frame: .zero, arSession: assigned)
        later.captureSession?.arSession = assigned
        probe("arSession assigned after init: usesGivenSession=\(later.captureSession?.arSession === assigned)")
    }

    func testTwoViewsOnOneSession() {
        let session = ARSession()
        var first: RoomCaptureView? = RoomCaptureView(frame: .zero, arSession: session)
        let firstSession = first?.captureSession
        probe("first made: \(describe(session))")
        let second = RoomCaptureView(frame: .zero, arSession: session)
        probe("second made: distinctSessions=\(second.captureSession !== firstSession) \(describe(session))")
        first = nil
        spin(0.5)
        probe("first released: secondUsesGivenSession=\(second.captureSession?.arSession === session) \(describe(session))")
        XCTAssertNil(first)
    }
}
