import Foundation

/// The system's begin and end of a little time in the background (`UIApplication.beginBackgroundTask`
/// in the app, a fake in the tests). Nil from begin means the system gave none.
@MainActor
public protocol SyncBackgroundTimeAsking: AnyObject {
    func beginBackgroundTime(name: String, expiration: @escaping @MainActor () -> Void) -> Int?
    func endBackgroundTime(_ id: Int)
}

/// Task 88: the sync runs on an ordinary session, which stops when the app is suspended. So when
/// the app goes to the background while a run (or the end of session send of the logs) is going, it
/// asks the system for time once, and gives it back when the last piece of work stops. A run that
/// starts while the app is in the background asks at once. When the time runs out, `expired` is
/// called (the engine cancels the run; the record is written after every answer, so the file in
/// flight is simply sent again next time) and the time is given back.
@MainActor
public final class SyncBackgroundTime {
    public static let taskName = "PhotographAir sync"

    private let system: any SyncBackgroundTimeAsking
    private let expired: @MainActor () -> Void
    private var running = 0
    private var inBackground = false
    private var held: Int?
    /// Task 90: a processing task of iOS holds the app; it gives the time itself.
    private var systemTasks = 0

    public var isHolding: Bool { held != nil }

    public init(system: any SyncBackgroundTimeAsking, expired: @escaping @MainActor () -> Void) {
        self.system = system
        self.expired = expired
    }

    public func runStarted() {
        running += 1
        if inBackground { ask() }
    }

    public func runStopped() {
        running = max(0, running - 1)
        if running == 0 { giveBack() }
    }

    public func appWentToBackground() {
        inBackground = true
        if running > 0 { ask() }
    }

    /// The time already asked for stays until the run stops.
    public func appCameToFront() {
        inBackground = false
    }

    /// Task 90: iOS launched a processing task: its time is the run's, so nothing is asked and
    /// time held from before is given back (its expiration would otherwise cut the task short).
    public func systemTaskStarted() {
        systemTasks += 1
        giveBack()
    }

    public func systemTaskEnded() {
        systemTasks = max(0, systemTasks - 1)
        if systemTasks == 0, inBackground, running > 0 { ask() }
    }

    private func ask() {
        guard held == nil, systemTasks == 0 else { return }
        held = system.beginBackgroundTime(name: Self.taskName) { [weak self] in
            self?.ranOut()
        }
    }

    private func ranOut() {
        giveBack()
        expired()
    }

    private func giveBack() {
        guard let id = held else { return }
        held = nil
        system.endBackgroundTime(id)
    }
}
