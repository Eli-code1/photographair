#if DEBUG
import BackgroundTasks
import CoreML
import Foundation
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
        background.withLock { $0 = UIApplication.shared.applicationState == .background }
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

/// One stretch of work that should finish even if the app leaves the screen.
@MainActor final class RGBKeepRunning {
    private var task: AnyObject?
    private var shortTask: UIBackgroundTaskIdentifier = .invalid
    private var done: Int64 = 0
    private let total: Int64
    private let title: String
    private var finished = false

    /// `steps`: about how many progress messages the work will send (each one moves the bar a step).
    init(title: String, steps: Int) {
        self.title = title
        total = Int64(max(steps, 1))
        RGBAppState.watch()
        if #available(iOS 26.0, *), start() { return }
        shortTask = UIApplication.shared.beginBackgroundTask(withName: title) { [weak self] in self?.end(success: false) }
    }

    @available(iOS 26.0, *)
    private func start() -> Bool {
        guard let bundle = Bundle.main.bundleIdentifier else { return false }
        let id = "\(bundle).roomprocessing.\(UUID().uuidString.prefix(8))"
        let total = total
        let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] t in
            guard let t = t as? BGContinuedProcessingTask else { t.setTaskCompleted(success: false); return }
            t.progress.totalUnitCount = total
            t.expirationHandler = { [weak self] in
                MainActor.assumeIsolated { self?.task = nil }
            }
            MainActor.assumeIsolated {
                guard let self, !self.finished else { t.setTaskCompleted(success: true); return }
                t.progress.completedUnitCount = self.done
                self.task = t
            }
        }
        guard ok else { return false }
        let request = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: "Starting")
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request) } catch { return false }
        return true
    }

    /// A progress message from the work: shown under the title and moves the bar one step.
    func step(_ message: String) {
        done = min(done + 1, total - 1)
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask {
            t.updateTitle(title, subtitle: message)
            t.progress.completedUnitCount = done
        }
    }

    func end(success: Bool) {
        guard !finished else { return }
        finished = true
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask {
            t.progress.completedUnitCount = total
            t.setTaskCompleted(success: success)
        }
        task = nil
        if shortTask != .invalid {
            UIApplication.shared.endBackgroundTask(shortTask)
            shortTask = .invalid
        }
    }
}
#endif
