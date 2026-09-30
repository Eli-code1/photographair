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
/// It is the delegate of the shared session for these callbacks only. The app never relies on
/// them (docs/AR-SESSION-RULES.md rule 8): they are recorded, nothing else. It implements no
/// callback for frames or anchors, so it keeps no frame alive.
@MainActor
final class AppLifeRecorder: NSObject {
    private var life: AppLifeRecord
    private var observers: [any NSObjectProtocol] = []

    init(session: ARSession) {
        life = AppLifeRecord(launch: Self.now())
        super.init()
        observeTheApp()
        session.delegate = self
        noteThermalState()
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
                MainActor.assumeIsolated { self?.note(event) }
            }
        }
        observers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteThermalState() }
        })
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

// The delegate queue of the session is not set, so ARKit calls these on the main queue.
extension AppLifeRecorder: ARSessionDelegate {
    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        MainActor.assumeIsolated { note(.sessionInterrupted, detail: Self.appState) }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        MainActor.assumeIsolated { note(.sessionInterruptionEnded, detail: Self.appState) }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: any Error) {
        let nsError = error as NSError
        let detail = "error=\(nsError.domain) \(nsError.code) \(nsError.localizedDescription)"
        MainActor.assumeIsolated { note(.sessionFailed, detail: detail + " " + Self.appState) }
    }
}
