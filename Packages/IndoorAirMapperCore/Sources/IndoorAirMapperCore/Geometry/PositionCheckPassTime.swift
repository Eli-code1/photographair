import Foundation

/// Review m1 of task 108 and its third round (m-6): when the last position check passed, for the recorder's line
/// "origin put back N s after the pass". `ARSessionManager` tells it of every pass and every change of the world frame
/// state, so the rule of when the pass is forgotten lives here, where a test can reach it.
public struct PositionCheckPassTime: Equatable, Sendable {
    private var passedAt: TimeInterval?

    public init() {}

    /// The position check passed now.
    public mutating func passed(at now: TimeInterval) {
        passedAt = now
    }

    /// Second review of task 108, m-new-5: once the position is no longer confirmed the pass no longer stands, so a
    /// later correction isn't reported as "after the pass" (`WorldFrameState.forgetsThePassedCheck`). The marker
    /// putting the origin back keeps it.
    public mutating func frameStateChanged(to state: WorldFrameState) {
        if state.forgetsThePassedCheck { passedAt = nil }
    }

    /// How long ago the pass in force was, nil when none stands.
    public func secondsSinceThePass(at now: TimeInterval) -> TimeInterval? {
        passedAt.map { now - $0 }
    }
}
