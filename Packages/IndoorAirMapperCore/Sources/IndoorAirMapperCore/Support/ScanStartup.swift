import Foundation

/// A camera can keep delivering pictures even when RoomPlan never acknowledges run().
/// Only the scanner can confirm startup. The camera signal distinguishes two failure cases.
public struct ScanStartup: Sendable {
    public enum Decision: String, Codable, Sendable {
        case waiting, started, cancelled, timeoutWithFrames, timeoutWithoutFrames
    }
    public static let timeout: Duration = .seconds(10)
    public private(set) var decision = Decision.waiting
    private var sawFrame = false
    public init() {}

    @discardableResult
    public mutating func poll(elapsed: Duration, scannerStarted: Bool, freshFrame: Bool, cancelled: Bool) -> Decision {
        poll(elapsed: elapsed, acknowledgedAfter: scannerStarted ? elapsed : nil,
             freshFrame: freshFrame, cancelled: cancelled)
    }

    /// Use the first callback time when available. Polling can resume after the deadline.
    @discardableResult
    public mutating func poll(elapsed: Duration, acknowledgedAfter: Duration?, freshFrame: Bool, cancelled: Bool) -> Decision {
        guard decision == .waiting else { return decision }
        sawFrame = sawFrame || freshFrame
        if cancelled { decision = .cancelled }
        else if let acknowledgedAfter, (.zero...Self.timeout).contains(acknowledgedAfter) { decision = .started }
        else if elapsed >= Self.timeout { decision = sawFrame ? .timeoutWithFrames : .timeoutWithoutFrames }
        return decision
    }
}
