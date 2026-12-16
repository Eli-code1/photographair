/// Review A, M1: how the flight recorder keeps hearing the shared session. RoomPlan may take the
/// delegate of the session for a scan, and nothing gave it back to the recorder afterwards, so
/// the interruptions after the first room (the sleep between two rooms) were not recorded.
/// Outside a capture the recorder never takes RoomPlan's place: it wraps RoomPlan's delegate and
/// passes every call on to it. During a capture it stays out (`action(for:roomPlanCaptures:)`).
/// Read at every run of the session and at the session manager's readings.
public enum SessionListening {
    /// Who the delegate of the session is now.
    public enum Delegate: Equatable, Sendable {
        case none
        case recorder
        /// The recorder's wrapper, and the delegate it passes on to is still there.
        case wrapperOfLiveDelegate
        /// The recorder's wrapper, and the delegate it passed on to is gone (the scan ended).
        case wrapperOfGoneDelegate
        /// Anything else, RoomPlan's delegate for a scan.
        case other
    }

    public enum Action: Equatable, Sendable {
        case keep
        case becomeDelegate
        case wrap
        /// The recorder leaves the place empty.
        case leave
        /// The recorder's wrapper goes, and the delegate it passed on to has the place again.
        case unwrap
    }

    public static func action(for delegate: Delegate) -> Action {
        switch delegate {
        case .recorder, .wrapperOfLiveDelegate: return .keep
        case .none, .wrapperOfGoneDelegate: return .becomeDelegate
        case .other: return .wrap
        }
    }

    /// Field, build 107 on iPadOS 27.2.1: RoomPlan never started while the recorder held the session's delegate place
    /// (it took it at launch and wrapped any other delegate ten times a second). While RoomPlan captures, from the start
    /// of a scan until the capture ends, the place is RoomPlan's alone, as in Apple's own setup: the recorder leaves it,
    /// and gives back what it wrapped. The app reads the session's state from its frames meanwhile (rule 8).
    public static func action(for delegate: Delegate, roomPlanCaptures: Bool) -> Action {
        guard roomPlanCaptures else { return action(for: delegate) }
        switch delegate {
        case .none, .other: return .keep
        case .recorder, .wrapperOfGoneDelegate: return .leave
        case .wrapperOfLiveDelegate: return .unwrap
        }
    }
}
