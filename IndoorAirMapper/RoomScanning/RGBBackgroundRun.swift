#if DEBUG
import BackgroundTasks
import CoreML
import Foundation
import IndoorAirMapperCore
import os
import UIKit

/// Lets the camera-only test's work after a scan (the room, doors and windows, the depth models) keep going when
/// Eli leaves the app (2026-12-15: "allow it so that the scans can process in the background"). On iOS 26 it asks
/// for a continued processing task, which shows the progress in the system's own notice; before iOS 26, or if the
/// system says no, it asks for the usual short extra time.
enum RGBAppState {
    private static let background = OSAllocatedUnfairLock(initialState: false)

    /// True once the app has left the screen. A backgrounded app can't use the graphics chip, so models run on the
    /// processor and Neural Engine then.
    static var inBackground: Bool { background.withLock { $0 } }

    @MainActor static func watch() {
        guard !watching else { return }
        watching = true
        let isInBackground = UIApplication.shared.applicationState == .background
        background.withLock { $0 = isInBackground }
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            background.withLock { $0 = true }
        }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            background.withLock { $0 = false }
        }
    }
    @MainActor private static var watching = false

    /// The compute units for a model loaded now: the graphics chip only while the app is on screen.
    static func units(onScreen: MLComputeUnits) -> MLComputeUnits {
        inBackground ? .cpuAndNeuralEngine : onScreen
    }
}

/// One stretch of work that should finish even if the app leaves the screen. What it tells iOS's task is decided by
/// `ContinuedWorkLedger` (tested in the package): an expiry completes the task at once, so iOS suspends the app instead
/// of ending it, and the work goes on when the app comes back.
@MainActor final class RGBKeepRunning {
    private var task: AnyObject?
    private var shortTask: UIBackgroundTaskIdentifier = .invalid
    private var ledger: ContinuedWorkLedger
    private let title: String

    /// `steps`: about how many progress messages the work will send (each one moves the bar a step).
    init(title: String, steps: Int) {
        self.title = title
        ledger = ContinuedWorkLedger(steps: steps)
        RGBAppState.watch()
        if #available(iOS 26.0, *), start() { return }
        shortTask = UIApplication.shared.beginBackgroundTask(withName: title) { [weak self] in
            MainActor.assumeIsolated { self?.endShortTask() }
        }
    }

    @available(iOS 26.0, *)
    private func start() -> Bool {
        guard let bundle = Bundle.main.bundleIdentifier else { return false }
        let id = "\(bundle).roomprocessing.\(UUID().uuidString.prefix(8))"
        let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] t in
            guard let t = t as? BGContinuedProcessingTask else { t.setTaskCompleted(success: false); return }
            MainActor.assumeIsolated {
                guard let self else { t.setTaskCompleted(success: false); return }
                t.expirationHandler = { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { t.setTaskCompleted(success: false); return }
                        self.apply(self.ledger.expire(), to: t)
                        self.task = nil
                    }
                }
                self.task = t
                self.apply(self.ledger.attach(), to: t)
            }
        }
        guard ok else { return false }
        let request = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: "Starting")
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request) } catch { return false }
        return true
    }

    @available(iOS 26.0, *)
    private func apply(_ actions: [ContinuedWorkLedger.Action], to t: BGContinuedProcessingTask) {
        for action in actions {
            switch action {
            case .progress(let done, let total, let subtitle):
                t.progress.totalUnitCount = total
                t.progress.completedUnitCount = done
                t.updateTitle(title, subtitle: subtitle)
            case .complete(let success):
                t.progress.completedUnitCount = t.progress.totalUnitCount
                t.setTaskCompleted(success: success)
                task = nil
            }
        }
    }

    /// A progress message from the work moves the bar one step. The message itself stays in the app: the system's
    /// notice shows only the step (`ContinuedWorkLedger`).
    func step(_ message: String) {
        let actions = ledger.step()
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask { apply(actions, to: t) }
    }

    func end(success: Bool) {
        let actions = ledger.end(success: success)
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask { apply(actions, to: t) }
        endShortTask()
    }

    private func endShortTask() {
        guard shortTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(shortTask)
        shortTask = .invalid
    }
}
#endif
