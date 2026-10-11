import Foundation

/// Point 7 of task 54: the camera stopped by itself for 2 s 26 s after the annotation screen
/// opened (owner's iPad, 2026-10-10, and twice on 2026-09-29, once 2 s after a vent was saved),
/// and no line said what the app was doing. A watch on a background queue pings the main actor;
/// a ping held longer than `hitchAfterSeconds` is one line in the flight recorder, with how long
/// and the last named step (`AppLog.step`). It changes nothing of what a stall does.
///
/// One ping waits at a time, so a hitch of several seconds is one line, not one per tick.
public struct MainThreadHitchWatch: Sendable {
    public static let pingIntervalSeconds = 0.25
    public static let hitchAfterSeconds = 0.5

    private var pendingSince: Double?

    public init() {}

    /// A tick of the background timer: true when a ping is to be sent now, false while one waits.
    public mutating func shouldPing(at now: Double) -> Bool {
        guard pendingSince == nil else { return false }
        pendingSince = now
        return true
    }

    /// The main actor served the ping. The time it was held when that is a hitch, else nil.
    public mutating func pingServed(at now: Double) -> Double? {
        guard let since = pendingSince else { return nil }
        pendingSince = nil
        let held = now - since
        return held > Self.hitchAfterSeconds ? held : nil
    }

    /// The app went inactive or came back: a ping that waited through that is no hitch.
    public mutating func reset() {
        pendingSince = nil
    }

    public static func line(heldSeconds: Double, step: String?, stepSecondsBefore: Double?) -> String {
        let held = "MAIN THREAD HELD " + String(format: "%.2f", heldSeconds) + " s, last step: "
        guard let step else { return held + "none named" }
        let before = stepSecondsBefore.map { seconds in
            seconds < 0 ? ", set while the main thread was held" : ", set " + String(format: "%.2f", seconds) + " s before the ping"
        } ?? ""
        return held + step + before
    }
}

/// The last named step of the app, for the line of a hitch. Cheap enough for hot paths: one
/// lock and two stores. Fixed names only, never user text.
public final class AppSteps: @unchecked Sendable {
    public static let shared = AppSteps()

    public struct Step: Equatable, Sendable {
        public var name: String
        /// `ProcessInfo.processInfo.systemUptime` when it was set.
        public var uptime: Double
    }

    private let lock = NSLock()
    private var current: Step?

    public init() {}

    public func set(_ name: String, at uptime: Double = ProcessInfo.processInfo.systemUptime) {
        lock.lock()
        current = Step(name: name, uptime: uptime)
        lock.unlock()
    }

    public var last: Step? {
        lock.lock()
        defer { lock.unlock() }
        return current
    }
}

public extension AppLog {
    /// Names what the app does now, for the line of a main thread hitch (`MainThreadHitchWatch`).
    static func step(_ name: String) {
        AppSteps.shared.set(name)
    }
}
