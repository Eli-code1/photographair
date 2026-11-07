import Foundation

// Build 79: decisions the CO2 page and its model made in the app, where no test could reach them. Each one
// comes from a finding of the build 78 review, named on it. The app calls these and only does what they say.

// MARK: Finding 10: the chart draws again only when it changes

extension CO2ChartRules {
    /// What a chart compares to decide whether to draw again. The minutes themselves aren't compared: a 3 day
    /// reading has about 4,300 of them, and the form redraws its view on every tap.
    public struct Redraw: Equatable, Sendable {
        /// How many readings the room holds. Readings are only ever added, so a new one changes this.
        public var readingsHeld: Int
        public var running: Bool
        public var domain: ClosedRange<Date>
        public var marks: [Mark]

        public init(readingsHeld: Int, running: Bool, domain: ClosedRange<Date>, marks: [Mark] = []) {
            self.readingsHeld = readingsHeld
            self.running = running
            self.domain = domain
            self.marks = marks
        }

        /// The running reading's chart. Its time axis grows with the clock once the first half hour is over.
        public static func running(start: Date, now: Date, readingsHeld: Int) -> Redraw {
            Redraw(readingsHeld: readingsHeld, running: true, domain: CO2ChartRules.runningDomain(start: start, now: now))
        }

        /// A finished reading's chart: nothing in it follows the clock.
        public static func finished(start: Date, stop: Date, marks: [Mark], readingsHeld: Int) -> Redraw {
            Redraw(readingsHeld: readingsHeld, running: false, domain: CO2ChartRules.pastDomain(start: start, stop: stop), marks: marks)
        }
    }
}

// MARK: Finding 13: Stop waits for a read under way

/// The sensor takes one connection at a time. A read already under way (a finished reading's own read,
/// started when the sensor was heard) ends first, then the stopped reading's own read runs. Started
/// alongside, the sensor would turn it away and the reading would sit waiting for its log.
public enum CO2StopRead {
    @MainActor
    public static func afterReadUnderWay(_ underWay: Task<Void, Never>?, read: @MainActor () async -> Void) async {
        await underWay?.value
        await read()
    }
}

extension CO2LogRead {
    /// A finished reading after a download of the sensor's log: stamped read at `readAt` when the download
    /// says its log is in, and where the sensor's minutes had started to go, if they had.
    public static func kept(_ session: CO2Session, log: [CO2Reading], readAt: Date) -> CO2Session {
        let outcome = outcome(session: session, log: log)
        var kept = session
        if let agedOff = outcome.agedOffBefore { kept.logAgedOffBefore = agedOff }
        if outcome.marksRead { kept.logReadAt = readAt }
        return kept
    }
}

// MARK: Finding 1: the reminders, when and with what words

/// One reminder for the system to deliver. There's no title: the app's name heads it.
public struct CO2ReminderRequest: Equatable, Sendable {
    /// One per reading, so a new request takes the place of the last.
    public var identifier: String
    public var fireDate: Date
    /// Seconds from now to the reminder, as the system's trigger takes them.
    public var afterSeconds: TimeInterval
    public var body: String
}

public enum CO2ReminderPlan {
    /// At Start: the reminder before the sensor's log runs out. Nil when its time has already passed.
    public static func atStart(_ session: CO2Session, now: Date, timeZone: TimeZone = .current) -> CO2ReminderRequest? {
        let date = CO2LogLimit.reminderDate(for: session)
        let seconds = date.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        let body = CO2SessionText.logReminder(afterSeconds: CO2LogLimit.reminderDelaySeconds(intervalSeconds: session.sensorIntervalSeconds),
                                              stopsAt: CO2LogLimit.lastSafeDate(for: session), timeZone: timeZone)
        return CO2ReminderRequest(identifier: CO2LogLimit.reminderIdentifier(for: session), fireDate: date, afterSeconds: seconds, body: body)
    }

    public enum AfterStop: Equatable, Sendable {
        /// The log is in, or every minute had gone: nothing is left to remind about.
        case remove
        /// Still on the sensor, but its first minutes have started to go: a reminder can't save them all.
        case tooLate
        /// Still on the sensor: the reminder says to open the room near it.
        case schedule(CO2ReminderRequest)
    }

    /// After a Stop, and again after a yes to the system's question. The same identifier as at Start, so the
    /// running reading's reminder is replaced, never doubled.
    public static func afterStop(_ session: CO2Session, now: Date) -> AfterStop {
        guard session.isWaitingForLog else { return .remove }
        guard let date = CO2LogLimit.waitingReminderDate(for: session, now: now) else { return .tooLate }
        return .schedule(CO2ReminderRequest(identifier: CO2LogLimit.reminderIdentifier(for: session), fireDate: date,
                                            afterSeconds: max(date.timeIntervalSince(now), 1), body: CO2SessionText.logWaitingReminder))
    }
}

// MARK: Finding 20: what the page may do once a Stop's work is done

/// The page that ran the Stop may no longer show: someone who has moved on isn't pulled back or asked.
public enum CO2AfterStopScreen {
    /// Opens the finished reading by itself: only from the page itself, once its log is in and it can give
    /// the fresh air. `whyNot` is only asked when the rest holds.
    public static func opensReading(_ session: CO2Session?, pageIsOnScreen: Bool, whyNot: (CO2Session) -> CO2AirRules.Refusal?) -> Bool {
        guard pageIsOnScreen, let session, session.logReadAt != nil else { return false }
        return whyNot(session) == nil
    }

    /// The reminder's question comes only over the finished reading: opened by itself, or its page.
    public static func asksAboutReminder(readingID: UUID, openedReading: UUID?, pageIsOnScreen: Bool) -> Bool {
        openedReading == readingID || pageIsOnScreen
    }
}

// MARK: Finding 8: a sessions file that won't open

extension CO2SessionsFile {
    /// What the room's model takes from opening the file.
    public struct Opening: Equatable, Sendable {
        /// Nil when the file couldn't be read: whatever the model held stays.
        public var sessions: [CO2Session]?
        /// The page's line, nil when the readings show.
        public var line: String?
        /// Nothing may be written over the file until it opens.
        public var isHeld: Bool
        /// For the flight recorder.
        public var readError: String?
        public var setAsideAs: String?
        public var setAsideError: String?
    }

    /// A damaged file moves aside, so the next Start can't write over it and its readings can still be
    /// recovered. A file the iPad couldn't open just now stays where it is, and saving waits for it.
    public static func open(in directory: URL, at now: Date) -> Opening {
        opening(load: { try load(from: directory) }, setAside: { try setAside(in: directory, at: now) })
    }

    static func opening(load: () throws -> [CO2Session], setAside: () throws -> String) -> Opening {
        let readError: Error
        do {
            return Opening(sessions: try load(), line: nil, isHeld: false)
        } catch {
            readError = error
        }
        var opening = Opening(sessions: nil, line: CO2SessionText.sessionsNotOpened, isHeld: true, readError: readError.localizedDescription)
        switch failure(of: readError) {
        case .damaged:
            do {
                opening.setAsideAs = try setAside()
                opening.line = CO2SessionText.sessionsSetAside
                opening.isHeld = false
            } catch {
                opening.setAsideError = error.localizedDescription
            }
        case .notOpenedJustNow:
            break
        }
        return opening
    }
}
