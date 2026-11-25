import BackgroundTasks
import Foundation
import UIKit
import IndoorAirMapperCore

/// Task 90: the two tasks iOS may launch the app for (docs/SYNC.md, "While the iPad charges").
/// The processing task (`SyncBackgroundSchedule.catchUpIdentifier`, network and power) runs the
/// engine's ordinary plan on the ordinary session; its expiration cancels the run cleanly (the
/// record is written after every answer). The refresh task only asks for the processing task when
/// the last run left work. Both are registered at launch by `SyncAppDelegate`; Info.plist lists
/// them under `BGTaskSchedulerPermittedIdentifiers`, with the `processing` and `fetch` modes.
@MainActor final class SyncBackgroundTasks {
    static let shared = SyncBackgroundTasks()

    /// Set by the app at launch, before iOS can hand over a task.
    weak var engine: SyncEngine?
    private var registered = false

    /// Before the end of `didFinishLaunching`, as iOS wants.
    func register() {
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: SyncBackgroundSchedule.catchUpIdentifier, using: .main) { task in
            let box = TaskBox(task)
            MainActor.assumeIsolated { SyncBackgroundTasks.shared.catchUp(box) }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: SyncBackgroundSchedule.refreshIdentifier, using: .main) { task in
            let box = TaskBox(task)
            MainActor.assumeIsolated { SyncBackgroundTasks.shared.refresh(box) }
        }
    }

    /// Asks for the processing task, or takes the request back.
    func apply(_ decision: SyncBackgroundSchedule.Decision) {
        switch decision {
        case .schedule:
            let request = BGProcessingTaskRequest(identifier: SyncBackgroundSchedule.catchUpIdentifier)
            request.requiresNetworkConnectivity = SyncBackgroundSchedule.catchUpNeedsNetwork
            request.requiresExternalPower = SyncBackgroundSchedule.catchUpNeedsPower
            request.earliestBeginDate = Date(timeIntervalSinceNow: SyncBackgroundSchedule.catchUpEarliestDelay)
            submit(request, name: "catchup")
        case .cancel:
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: SyncBackgroundSchedule.catchUpIdentifier)
        }
    }

    func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: SyncBackgroundSchedule.refreshIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: SyncBackgroundSchedule.refreshEarliestDelay)
        submit(request, name: "refresh")
    }

    private func submit(_ request: BGTaskRequest, name: String) {
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // The simulator has no scheduler; a refused request is written down and the app goes on.
            AppLog.record("sync", "background task not asked task=\(name): \(error.localizedDescription)")
        }
    }

    private func catchUp(_ box: TaskBox) {
        let startedAt = Date()
        AppLog.record("sync", "background launch task=catchup begins")
        guard let engine else {
            AppLog.record("sync", SyncBackgroundSchedule.launchLine(task: .catchUp, startedAt: startedAt, seconds: 0, filesBefore: 0, filesLeft: 0, outcome: "no engine"))
            // Review H: the app's state wasn't built yet (a locked iPad, task 88): ask iOS again, as the refresh does.
            scheduleRefresh()
            box.complete(success: false)
            return
        }
        box.task.expirationHandler = {
            Task { @MainActor in engine.systemTaskExpired() }
        }
        Task { @MainActor in
            let outcome = await engine.runInSystemTask()
            AppLog.record("sync", SyncBackgroundSchedule.launchLine(task: .catchUp, startedAt: startedAt, seconds: Date().timeIntervalSince(startedAt), filesBefore: outcome.filesBefore, filesLeft: outcome.filesLeft, outcome: outcome.word))
            box.complete(success: outcome.word == "done")
        }
    }

    private func refresh(_ box: TaskBox) {
        let startedAt = Date()
        scheduleRefresh()
        var word = "no engine"
        if let engine {
            let decision = SyncBackgroundSchedule.catchUp(engine.workLeft, hasKey: engine.isSetUp, consented: engine.consentAllowsSending, paused: engine.paused)
            apply(decision)
            word = decision == .schedule ? "catch up asked" : "nothing waiting"
        }
        let files = engine?.workLeft.files ?? 0
        AppLog.record("sync", SyncBackgroundSchedule.launchLine(task: .refresh, startedAt: startedAt, seconds: Date().timeIntervalSince(startedAt), filesBefore: files, filesLeft: files, outcome: word))
        box.complete(success: true)
    }

    /// The task of iOS, completed once (the expiration and the end of the run may both get there).
    private final class TaskBox: @unchecked Sendable {
        let task: BGTask
        private let lock = NSLock()
        private var done = false

        init(_ task: BGTask) {
            self.task = task
        }

        func complete(success: Bool) {
            let first = lock.withLock { () -> Bool in
                defer { done = true }
                return !done
            }
            if first { task.setTaskCompleted(success: success) }
        }
    }
}

/// Task 90: registers the background tasks at launch and keeps the background upload session's
/// completion (`handleEventsForBackgroundURLSession`) until its answers are in.
final class SyncAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated { SyncBackgroundTasks.shared.register() }
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        AppLog.record("sync", "background launch task=uploads session=\(identifier)")
        MainActor.assumeIsolated { SyncBackgroundUploads.shared.backgroundEvents(identifier: identifier, completion: completionHandler) }
    }
}
