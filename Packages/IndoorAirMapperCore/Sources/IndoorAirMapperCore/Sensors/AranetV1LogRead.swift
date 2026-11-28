import Foundation

/// Task 140 (store recheck, pass 05): the order of one parameter's log read on an Aranet4 with older firmware, the
/// V1 way, where the log comes as notifications after a 0x82 command (`AranetHistoryCommand.v1`).
///
/// Until task 140 the command was written right after notifications were asked for, without waiting for the sensor
/// to say they were on. The first chunks could then be missed, the download was refused as short on CO2 (audit H5)
/// and the iPad asked for the whole log again at its next try, and again. The rule here:
///
/// 1. Notifications are asked for; nothing is written until the sensor confirms them on
///    (`didUpdateNotificationStateFor` with `isNotifying` true). A confirmation that they are off is the previous
///    parameter's "off" arriving late, and is let go. A refusal, or no "on" within the wait, ends the parameter
///    without asking, unless the characteristic says it is notifying by then.
/// 2. Only chunks of the parameter, after the command, are taken.
/// 3. When the notifications stop short, the log is asked for again over the same connection from the first missing
///    reading, as long as the last asking brought something new, `askingsPerParameter` times in all.
///    The sensor's end-of-log packet (no values, or a start past the end, as the community client reads it) asks
///    again at once instead of after the quiet (review 1, M3).
/// 4. One time limit for the whole parameter, the wait for "on" and every asking (review 1, M6).
/// 5. A disconnect ends the whole download; every other end ends only this parameter, and the download then keeps or
///    refuses what came (`AranetHistory.canBeKept`), so good readings already held are never touched.
///
/// The newer V2 read (a 0x61 command, then reads) doesn't use this.
public struct AranetV1LogRead: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Notifications asked for, not yet confirmed on.
        case subscribing
        /// Confirmed on, the log asked for, chunks taken in.
        case collecting
        case ended(End)
    }

    public enum End: Equatable, Sendable {
        /// Every reading of the parameter arrived.
        case complete
        /// The notifications stopped short after the last asking.
        case quiet
        /// The sensor answered the subscription with an error.
        case notificationsRefused
        /// No confirmation came, and the characteristic isn't notifying.
        case notificationsNeverOn
        /// The connection went.
        case disconnected
        /// The parameter's time limit passed.
        case outOfTime

        /// Only a disconnect ends the whole download; the other ends leave it to `AranetHistory.canBeKept`.
        public var endsTheDownload: Bool {
            self == .disconnected
        }

        /// A few words for the flight recorder (never on a screen).
        public var logLine: String {
            switch self {
            case .complete: "complete"
            case .quiet: "notifications stopped short"
            case .notificationsRefused: "notifications refused"
            case .notificationsNeverOn: "notifications never confirmed on"
            case .disconnected: "disconnected"
            case .outOfTime: "out of time"
            }
        }
    }

    public enum Step: Equatable, Sendable {
        /// Keep waiting for the next callback.
        case wait
        /// Write the V1 command for these indices (from 1).
        case askForLog(start: Int, end: Int)
        case end(End)
    }

    public static let askingsPerParameter = 3
    /// The whole parameter's time, the wait for "on" and every asking. A full log of 2016 readings comes in well
    /// under a minute on an ordinary link.
    public static let secondsPerParameter: TimeInterval = 180

    public let parameter: AranetHistoryParameter
    public let totalReadings: Int
    public let startedAt: Date
    public private(set) var phase: Phase = .subscribing
    /// How many times the command was written.
    public private(set) var askings = 0
    /// How many readings of the parameter were held when the last asking was written.
    private var receivedAtLastAsking = 0

    /// Made right as notifications are asked for.
    public init(parameter: AranetHistoryParameter, totalReadings: Int, startedAt: Date = Date()) {
        self.parameter = parameter
        self.totalReadings = max(totalReadings, 0)
        self.startedAt = startedAt
    }

    /// How long the next wait may last at most.
    public func secondsLeft(now: Date) -> TimeInterval {
        max(0, Self.secondsPerParameter - now.timeIntervalSince(startedAt))
    }

    /// Nil while there is time left. Once the limit has passed the read ends (an earlier end stays).
    public mutating func outOfTime(now: Date) -> Step? {
        if case .ended(let end) = phase { return .end(end) }
        guard secondsLeft(now: now) <= 0 else { return nil }
        return end(.outOfTime)
    }

    /// The sensor's answer to the subscription (`didUpdateNotificationStateFor`); `refused` when it came with an error.
    public mutating func notificationState(isNotifying: Bool, refused: Bool, history: AranetHistory) -> Step {
        guard phase == .subscribing else { return .wait }
        if refused { return end(.notificationsRefused) }
        // A late "off" of the previous parameter: the "on" is still to come.
        guard isNotifying else { return .wait }
        return ask(history)
    }

    /// No confirmation came in time. `isNotifyingNow`: the characteristic's own state at that moment.
    public mutating func subscriptionTimedOut(isNotifyingNow: Bool, history: AranetHistory) -> Step {
        guard phase == .subscribing else { return .wait }
        return isNotifyingNow ? ask(history) : end(.notificationsNeverOn)
    }

    /// Whether a chunk that came in belongs to this read: only after the log was asked for, only of the parameter.
    public func accepts(_ chunk: AranetHistoryChunk) -> Bool {
        phase == .collecting && chunk.parameter == parameter
    }

    /// After the accepted chunks were added to `history`.
    public mutating func took(_ history: AranetHistory) -> Step {
        guard phase == .collecting else { return phaseStep }
        return history.isComplete(parameter) ? end(.complete) : .wait
    }

    /// The sensor's "that was all" for this read.
    public func isEndOfLog(_ chunk: AranetHistoryChunk) -> Bool {
        accepts(chunk) && (chunk.values.isEmpty || chunk.start > totalReadings)
    }

    /// Adds the chunks this read accepts to `history` and says what comes next. An end-of-log packet among them asks
    /// again at once, but only when this asking has brought something: one that comes before may be the last asking's,
    /// late, and the quiet decides then.
    public mutating func take(_ chunks: [AranetHistoryChunk], into history: inout AranetHistory) -> Step {
        var sawTheEnd = false
        for chunk in chunks where accepts(chunk) {
            if isEndOfLog(chunk) { sawTheEnd = true }
            history.add(chunk)
        }
        let step = took(history)
        guard step == .wait, sawTheEnd, history.received(parameter) > receivedAtLastAsking else { return step }
        return quiet(history)
    }

    /// No notification came for a while: ask again from the first missing reading, or end.
    public mutating func quiet(_ history: AranetHistory) -> Step {
        guard phase == .collecting else { return phaseStep }
        if history.isComplete(parameter) { return end(.complete) }
        guard history.received(parameter) > receivedAtLastAsking else { return end(.quiet) }
        return ask(history)
    }

    public mutating func disconnected() -> Step {
        if case .ended(.disconnected) = phase { return .end(.disconnected) }
        return end(.disconnected)
    }

    private var phaseStep: Step {
        if case .ended(let end) = phase { return .end(end) }
        return .wait
    }

    private mutating func ask(_ history: AranetHistory) -> Step {
        if history.isComplete(parameter) { return end(.complete) }
        guard askings < Self.askingsPerParameter else { return end(.quiet) }
        askings += 1
        receivedAtLastAsking = history.received(parameter)
        phase = .collecting
        return .askForLog(start: history.nextStart(parameter), end: totalReadings)
    }

    private mutating func end(_ end: End) -> Step {
        phase = .ended(end)
        return .end(end)
    }
}
