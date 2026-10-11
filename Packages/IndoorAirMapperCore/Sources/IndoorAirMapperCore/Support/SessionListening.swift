/// Review A, M1: how the flight recorder keeps hearing the shared session. RoomPlan may take the
/// delegate of the session for a scan, and nothing gave it back to the recorder afterwards, so
/// the interruptions after the first room (the sleep between two rooms) were not recorded.
/// The recorder never takes RoomPlan's place: it wraps RoomPlan's delegate and passes every
/// call on to it. Read at every run of the session and at the session manager's readings.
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
    }

    public static func action(for delegate: Delegate) -> Action {
        switch delegate {
        case .recorder, .wrapperOfLiveDelegate: return .keep
        case .none, .wrapperOfGoneDelegate: return .becomeDelegate
        case .other: return .wrap
        }
    }
}
