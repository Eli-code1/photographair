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
    }

    public enum Action: Equatable, Sendable {
        /// Start the wait.
        case start
        /// Throw away the running wait and start a fresh one.
        case restart
        /// Leave things as they are.
        case keep
    }

    public static let waitSeconds = 90

    public static func action(for event: Event, isWatching: Bool, isResolved: Bool) -> Action {
        guard !isResolved else { return .keep }
        switch event {
        case .finishTapped:
            return isWatching ? .keep : .start
        case .captureEnded, .rawDataReady:
            return isWatching ? .restart : .start
        }
    }
}
