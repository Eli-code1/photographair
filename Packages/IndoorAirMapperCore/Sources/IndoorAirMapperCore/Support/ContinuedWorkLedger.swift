import Foundation

/// What a stretch of work that should go on outside the app (the camera-only test's room finding) tells iOS's task:
/// its progress, and its end. iOS ends an app whose expired task isn't marked complete, so an expiry completes the
/// task at once, as failed, and nothing more is sent after it (2026-12-15: the expiry only dropped the task, and the
/// app could be ended with its scan half done).
public struct ContinuedWorkLedger: Sendable {
    public enum Action: Equatable, Sendable {
        case progress(done: Int64, total: Int64, subtitle: String)
        case complete(success: Bool)
    }

    /// The task names the app may ask for this work (Config/Info.plist): one per run, after the bundle's own name.
    public static let permittedIdentifier = "$(PRODUCT_BUNDLE_IDENTIFIER).roomprocessing.*"

    private let total: Int64
    private var done: Int64 = 0
    private var hasTask = false
    private var finished: Bool?
    private var settled = false

    public init(steps: Int) {
        total = Int64(max(steps, 1))
    }

    /// iOS handed the task over.
    public mutating func attach() -> [Action] {
        guard !settled else { return [] }
        hasTask = true
        if let finished {
            settled = true
            return [.complete(success: finished)]
        }
        return [progress]
    }

    /// One step of the work done.
    public mutating func step() -> [Action] {
        guard !settled, finished == nil else { return [] }
        done = min(done + 1, total - 1)
        return hasTask ? [progress] : []
    }

    /// iOS took the time back.
    public mutating func expire() -> [Action] {
        guard !settled else { return [] }
        settled = true
        finished = finished ?? false
        return hasTask ? [.complete(success: false)] : []
    }

    /// The work ended.
    public mutating func end(success: Bool) -> [Action] {
        guard !settled, finished == nil else { return [] }
        finished = success
        guard hasTask else { return [] }
        settled = true
        return [.complete(success: success)]
    }

    /// Plain words for the system's notice: the step under way, never what the step is.
    private var progress: Action {
        .progress(done: done, total: total, subtitle: "Step \(min(done + 1, total)) of \(total)")
    }
}
