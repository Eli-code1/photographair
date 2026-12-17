import Foundation

/// Task 102. Build 97 on the owner's iPad: the people model's load started at launch with the camera off, and its practice
/// prediction ran nine seconds into the scan, beside the camera (the scan bug hunt, bug 3: a model load beside the
/// camera can stall it). A load holds here, on its own background thread, until no camera screen shows. The app tells
/// the gate when a camera screen opens and closes.
public final class CameraOffGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var runs = false

    public init() {}

    /// True while a camera screen shows.
    public var cameraRuns: Bool {
        condition.lock()
        defer { condition.unlock() }
        return runs
    }

    public func setCameraRuns(_ value: Bool) {
        condition.lock()
        runs = value
        if !value { condition.broadcast() }
        condition.unlock()
    }

    /// Returns at once with the camera off; otherwise waits until it stops. True when it waited. Never call it on the
    /// main thread.
    @discardableResult
    public func waitUntilTheCameraIsOff() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard runs else { return false }
        while runs { condition.wait() }
        return true
    }
}
