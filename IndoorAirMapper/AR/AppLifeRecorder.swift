import ARKit
import IndoorAirMapperCore
import UIKit

/// Records the life of the app at all times, not only while a room is active: active,
/// inactive, background, foreground, memory warnings, the thermal state when it changes, and
/// the interruptions and failures of the shared session with what ARKit says about them.
///
/// Why: the black camera picture on the owner's iPad (2026-09-29) came after the iPad had slept
/// between two rooms, and the recording could not show it (`AppLifeRecord` in the package).
///
/// It hears the shared session for these callbacks only. The app never relies on them
/// (docs/AR-SESSION-RULES.md rule 8): they are recorded, nothing else. It implements no
/// callback for frames or anchors, so it keeps no frame alive.
///
/// `listen(to:)` runs at every run of the session and on the session manager's reading: an empty
/// place is taken, and another delegate is wrapped, every call passed on to it unchanged
/// (`SessionListening`), so interruptions after a scan are recorded (review A, M1). While RoomPlan
/// captures, the place is RoomPlan's alone (field, build 107 on iPadOS 27.2.1): the recorder leaves
/// it, and ARKit's interruptions of that time go unrecorded, while the app's own are still noted.
@MainActor
final class AppLifeRecorder: NSObject {
    private var life: AppLifeRecord
    private var observers: [any NSObjectProtocol] = []
    /// The session holds its delegate weakly.
    private var wrapper: ForwardingSessionDelegate?
    /// Records main thread hitches while the app is active (point 7 of task 54).
    private let watchdog = MainThreadWatchdog()

    init(session: ARSession) {
        life = AppLifeRecord(launch: Self.now())
        super.init()
        observeTheApp()
        listen(to: session)
        noteThermalState()
        watchdog.start()
    }

    /// Takes the place of the delegate when it is empty, wraps another one, and leaves itself or
    /// its live wrapper alone. While RoomPlan captures (`roomPlanCaptures`), the place is RoomPlan's alone: the
    /// recorder leaves it and gives back what it wrapped (`SessionListening.action(for:roomPlanCaptures:)`).
    func listen(to session: ARSession, roomPlanCaptures: Bool = false) {
        let current = session.delegate
        let kind: SessionListening.Delegate
        if current == nil {
            kind = .none
        } else if current === self {
            kind = .recorder
        } else if let wrapper, current === wrapper {
            kind = wrapper.passesOn ? .wrapperOfLiveDelegate : .wrapperOfGoneDelegate
        } else {
            kind = .other
        }
        switch SessionListening.action(for: kind, roomPlanCaptures: roomPlanCaptures) {
        case .keep:
            return
        case .leave:
            wrapper = nil
            session.delegate = nil
            AppLog.record("app", "the recorder left the session's delegate place to RoomPlan")
        case .unwrap:
            let passedOnTo = wrapper?.passedOnTo
            session.delegate = passedOnTo
            wrapper = nil
            AppLog.record("app", "the recorder gave the session's delegate place back to \(passedOnTo.map { String(describing: type(of: $0)) } ?? "nobody")")
        case .becomeDelegate:
            wrapper = nil
            session.delegate = self
            AppLog.record("app", "session heard by the recorder")
        case .wrap:
            guard let current else { return }
            let wrapping = ForwardingSessionDelegate(recorder: self, passingOnTo: current)
            wrapper = wrapping
            session.delegate = wrapping
            AppLog.record("app", "session heard by the recorder, calls passed on to \(String(describing: type(of: current)))")
        }
    }

    /// What is known about what came before, for the line of a black picture.
    var facts: String {
        life.facts(at: Self.now())
    }

    func scanStarts() {
        AppLog.record("app", life.scanStartLine(at: Self.now()))
    }

    func roomEnded() {
        life.roomEnded(at: Self.now())
    }

    private static func now() -> AppLifeRecord.Moment {
        AppLifeRecord.Moment(uptime: ProcessInfo.processInfo.systemUptime, clock: Date())
    }

    private func note(_ event: AppLifeRecord.Event, detail: String? = nil) {
        AppLog.record("app", life.note(event, at: Self.now(), detail: detail))
    }

    private func observeTheApp() {
        let center = NotificationCenter.default
        let events: [(Notification.Name, AppLifeRecord.Event)] = [
            (UIApplication.didBecomeActiveNotification, .active),
            (UIApplication.willResignActiveNotification, .inactive),
            (UIApplication.didEnterBackgroundNotification, .background),
            (UIApplication.willEnterForegroundNotification, .foreground),
            (UIApplication.didReceiveMemoryWarningNotification, .memoryWarning),
        ]
        observers = events.map { name, event in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.note(event)
                    self?.followTheWatchdog(event)
                }
            }
        }
        observers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteThermalState() }
        })
    }

    /// The watchdog runs while the app is active, so a ping held through the background is no hitch.
    private func followTheWatchdog(_ event: AppLifeRecord.Event) {
        switch event {
        case .active: watchdog.start()
        case .inactive, .background: watchdog.stop()
        default: break
        }
    }

    private func noteThermalState() {
        let state: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: state = "nominal"
        case .fair: state = "fair"
        case .serious: state = "serious"
        case .critical: state = "critical"
        @unknown default: state = "unknown"
        }
        if let line = life.noteThermalState(state, at: Self.now()) {
            AppLog.record("app", line)
        }
    }

    /// The state of the app when the session reports something, because ARKit gives no reason
    /// for an interruption.
    private static var appState: String {
        switch UIApplication.shared.applicationState {
        case .active: "appState=active"
        case .inactive: "appState=inactive"
        case .background: "appState=background"
        @unknown default: "appState=unknown"
        }
    }
}

// RoomPlan may set a delegate queue of its own, so these may come on any queue: the record is
// made on the main actor.
extension AppLifeRecorder: ARSessionDelegate {
    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in self.note(.sessionInterrupted, detail: Self.appState) }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor in self.note(.sessionInterruptionEnded, detail: Self.appState) }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: any Error) {
        let nsError = error as NSError
        let detail = "error=\(nsError.domain) \(nsError.code) \(nsError.localizedDescription)"
        Task { @MainActor in self.note(.sessionFailed, detail: detail + " " + Self.appState) }
    }
}

/// The delegate of the session while another object (RoomPlan) set one: the recorder hears the
/// interruptions and failures, and every call, these too, goes on to that object unchanged.
/// What this class does not implement is forwarded by the runtime (`forwardingTarget`), so the
/// other delegate gets its frames and anchors as before, on the queue ARKit calls on.
final class ForwardingSessionDelegate: NSObject, ARSessionDelegate {
    private weak var recorder: AppLifeRecorder?
    private weak var other: (any ARSessionDelegate)?

    init(recorder: AppLifeRecorder, passingOnTo other: any ARSessionDelegate) {
        self.recorder = recorder
        self.other = other
        super.init()
    }

    /// False once the other delegate is gone: the recorder then takes the place itself.
    var passesOn: Bool { other != nil }

    /// The delegate this passes on to, for giving the place back while RoomPlan captures.
    var passedOnTo: (any ARSessionDelegate)? { other }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (other?.responds(to: selector) ?? false)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        other?.responds(to: selector) == true ? other : nil
    }

    func sessionWasInterrupted(_ session: ARSession) {
        recorder?.sessionWasInterrupted(session)
        other?.sessionWasInterrupted?(session)
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        recorder?.sessionInterruptionEnded(session)
        other?.sessionInterruptionEnded?(session)
    }

    func session(_ session: ARSession, didFailWithError error: any Error) {
        recorder?.session(session, didFailWithError: error)
        other?.session?(session, didFailWithError: error)
    }
}
