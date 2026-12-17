import Foundation

/// Task 104 (the owner's placing of build 97: the line under the aim flipped every quarter second between "Good spot,
/// place it here", "Put it on a table or shelf", "Farther from the door" and "Farther from the opening" while they moved
/// the iPad over a counter). What is shown changes only once the new value has held for `holdSeconds`; one that
/// comes and goes sooner never shows. The first value shows at once, so the screen opens with what it sees.
/// `isSame` says when two values show the same (an aim's distances move while its line stays).
public struct SteadyShown<Value> {
    /// About half a second: two or three of the screen's quarter-second looks.
    public static var defaultHoldSeconds: TimeInterval { 0.5 }

    public let holdSeconds: TimeInterval
    private let isSame: (Value?, Value?) -> Bool
    /// What the screen shows now.
    public private(set) var shown: Value?
    private var hasShown = false
    private var waiting: (value: Value?, since: TimeInterval)?

    public init(holdSeconds: TimeInterval = SteadyShown.defaultHoldSeconds, isSame: @escaping (Value?, Value?) -> Bool) {
        self.holdSeconds = holdSeconds
        self.isSame = isSame
    }

    /// The value seen at `time` (seconds, any clock that only goes forward). Returns what to show now.
    @discardableResult
    public mutating func observe(_ value: Value?, at time: TimeInterval) -> Value? {
        guard hasShown else {
            hasShown = true
            shown = value
            return shown
        }
        if isSame(value, shown) {
            // Back to what shows, or the same again: it stays, and its newest numbers come along.
            shown = value
            waiting = nil
            return shown
        }
        if let current = waiting, isSame(current.value, value) {
            if time - current.since >= holdSeconds {
                shown = value
                waiting = nil
            } else {
                waiting = (value, current.since)
            }
        } else {
            waiting = (value, time)
        }
        return shown
    }

    /// Starts again: the next value shows at once.
    public mutating func reset() {
        shown = nil
        hasShown = false
        waiting = nil
    }
}

extension SteadyShown where Value: Equatable {
    public init(holdSeconds: TimeInterval = SteadyShown.defaultHoldSeconds) {
        self.init(holdSeconds: holdSeconds) { $0 == $1 }
    }
}

extension SteadyShown where Value == MonitorAim {
    /// The aim marker: two aims show the same when the marker looks the same (`MonitorAim.showsTheSame`).
    public static func aimMarker(holdSeconds: TimeInterval = SteadyShown.defaultHoldSeconds) -> SteadyShown<MonitorAim> {
        SteadyShown(holdSeconds: holdSeconds) { lhs, rhs in
            switch (lhs, rhs) {
            case (nil, nil): return true
            case let (lhs?, rhs?): return lhs.showsTheSame(as: rhs)
            default: return false
            }
        }
    }
}
