/// After Finish the room scanner (RoomPlan) works out the room, which can take a while in a big room. The app gives up
/// and says the scanner didn't return a result only when the scanner has shown no sign of life for `waitSeconds`.
/// Each sign of life (the capture ending, its raw data arriving) starts a fresh wait, so a slow room that keeps going
/// is never thrown away, and one that hangs still ends (2026-11-22, review of the store release audit).
public enum RoomProcessingWatchdog {
    public enum Event: Equatable, Sendable {
        /// The person tapped Finish.
        case finishTapped
        /// The scanner says the capture ended without an error and it is working out the room.
        case captureEnded
        /// The scanner handed over its raw data.
        case rawDataReady
        /// Task 91: the app is no longer active (the home gesture, another app, the screen locked). RoomPlan can't
        /// work out the room in the background, so the wait must not count that time.
        case appLeft
        /// The app is active again.
        case appCameBack
    }

    public enum Action: Equatable, Sendable {
        /// Start the wait.
        case start
        /// Throw away the running wait and start a fresh one.
        case restart
        /// Leave things as they are.
        case keep
        /// Throw away the running wait and start none until the app comes back.
        case pause
    }

    public static let waitSeconds = 90

    /// `isPaused` is true while a wait was paused because the app left. Before task 91 the wait slept on a clock that
    /// went on while the app was in the background, and coming back after more than 90 s during "Processing room
    /// scan" failed the new scan.
    public static func action(for event: Event, isWatching: Bool, isPaused: Bool = false, isResolved: Bool) -> Action {
        guard !isResolved else { return .keep }
        switch event {
        case .finishTapped:
            return isWatching || isPaused ? .keep : .start
        case .captureEnded, .rawDataReady:
            if isPaused { return .keep }
            return isWatching ? .restart : .start
        case .appLeft:
            return isWatching ? .pause : .keep
        case .appCameBack:
            return isPaused ? .restart : .keep
        }
    }
}
