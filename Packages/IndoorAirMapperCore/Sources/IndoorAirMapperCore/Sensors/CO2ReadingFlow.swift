import Foundation

/// Build 75, the owner's iPad test of build 74: a reading carries on with the app closed, so the
/// iPad reads the sensor's log when it comes back, and a reminder comes before the log runs out.
extension CO2Session {
    /// The readings of a log from the start on, marked as this session's, up to the stop if there
    /// is one. Unlike `readings(fromLog:)` this works while the session runs.
    public func readingsSoFar(fromLog log: [CO2Reading]) -> [CO2Reading] {
        log.filter { reading in
            reading.time >= startedAt && stoppedAt.map { reading.time < $0 } ?? true
        }.map { reading in
            var tagged = reading
            tagged.session = .session(id)
            return tagged
        }
    }
}

extension CO2ReadingsJoin {
    /// The readings of a download that aren't already held. The times of a log are worked out from
    /// the iPad's clock at each download, so the same reading can come back some seconds off, and
    /// the file's check by the exact second wouldn't see it. Readings seen in passing don't count
    /// here: `joined` already lets the log's reading win over those. Audit H5: a held reading of the log
    /// without CO2 keeps out only another without CO2, so a later download fills in the CO2 (and `joined`
    /// then lets the one with CO2 win).
    public static func notYetHeld(_ new: [CO2Reading], existing: [CO2Reading]) -> [CO2Reading] {
        var heldTimes: [String: [TimeInterval]] = [:]
        var heldWithCO2: [String: [TimeInterval]] = [:]
        for reading in existing where reading.source == .history {
            heldTimes[reading.sensorID, default: []].append(reading.time.timeIntervalSince1970)
            if reading.co2PPM != nil { heldWithCO2[reading.sensorID, default: []].append(reading.time.timeIntervalSince1970) }
        }
        for sensor in heldTimes.keys { heldTimes[sensor]?.sort() }
        for sensor in heldWithCO2.keys { heldWithCO2[sensor]?.sort() }
        return new.filter { reading in
            let held = reading.co2PPM == nil ? heldTimes : heldWithCO2
            guard let times = held[reading.sensorID] else { return true }
            return !hasTime(near: reading.time.timeIntervalSince1970, in: times)
        }
    }

    /// A log can hold 5,040 readings, so each one is looked up, not compared with all the others.
    static func hasTime(near time: TimeInterval, in sorted: [TimeInterval]) -> Bool {
        var low = 0
        var high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < time { low = middle + 1 } else { high = middle }
        }
        let neighbours = [low - 1, low].filter { sorted.indices.contains($0) }
        return neighbours.contains { abs(sorted[$0] - time) < sameMeasurementSeconds }
    }
}

/// When the iPad reads the sensor's log during a running session.
public enum CO2CatchUp {
    /// A download takes the sensor's connection for a while, so a few minutes between tries.
    public static let minimumSecondsBetweenTries: TimeInterval = 300
    /// A try that read nothing (the sensor refused, the log was empty, or held nothing since the reading began)
    /// doesn't use up the wait: the next one comes sooner (build 81: an empty try cost five quiet minutes).
    public static let secondsBeforeAnotherTryAfterNothing: TimeInterval = 60
    /// More than this many minutes in a row with no reading, past the settle, is a gap worth filling.
    public static let gapMinutes = 3
    /// The newest minutes are left out of the look: their reading is still on its way from the sensor.
    public static let recentMinutesLeftAlone = 2

    public enum Step: Equatable, Sendable {
        /// Read the log now.
        case read
        /// Not yet: ask again when the sensor is heard, or when the other work has ended.
        case wait
        /// Tried a moment ago: kept for when the wait is over (the model asks again when the sensor is next heard).
        case skip
    }

    /// `isBusy`: another download or a setup holds the connection. `cameraRuns`: the camera's
    /// screen shows, and the download can wait until it closes.
    public static func step(sensorHeard: Bool, isBusy: Bool, cameraRuns: Bool, lastTry: Date?, lastTryGotNothing: Bool = false, now: Date) -> Step {
        guard sensorHeard, !isBusy, !cameraRuns else { return .wait }
        if let lastTry, now.timeIntervalSince(lastTry) < waitSeconds(lastTryGotNothing: lastTryGotNothing) { return .skip }
        return .read
    }

    /// Audit CO2UI-10: a finished reading whose minutes a read didn't find stays waiting, and the whole log came down
    /// every 5 minutes while its sensor was heard. Each read that brought a log down and still left it waiting
    /// doubles the wait, to 6 hours at most (`backOff`).
    public static let longestWaitForWaitingLog: TimeInterval = 6 * 3600
    public static func waitForWaitingLog(readsThatLeftItWaiting reads: Int) -> TimeInterval {
        min(minimumSecondsBetweenTries * pow(2, Double(min(max(reads, 0), 16))), longestWaitForWaitingLog)
    }

    /// Review 2, M4: a waiting reading's back-off: the reads by itself that brought a log down and still left it
    /// waiting, and when the last of them was.
    public struct WaitingLogBackOff: Equatable, Sendable {
        public var reads: Int
        public var lastRead: Date

        public init(reads: Int, lastRead: Date) {
            self.reads = reads
            self.lastRead = lastRead
        }
    }

    /// A reading's back-off after a read by itself. Review 2, M4: a read that brought no log down (out of range, a
    /// timeout, a lost connection, another read under way) changes nothing, so the usual 5 minutes apply; one that
    /// did doubles the wait while the reading still waits. Nil once it no longer waits.
    public static func backOff(afterRead logCameDown: Bool, stillWaiting: Bool, previous: WaitingLogBackOff?, now: Date) -> WaitingLogBackOff? {
        guard stillWaiting else { return nil }
        guard logCameDown else { return previous }
        return WaitingLogBackOff(reads: (previous?.reads ?? 0) + 1, lastRead: now)
    }

    /// The finished reading on this sensor to read by itself now: the oldest waiting one that isn't backing off.
    /// Review 2, M4: a reading backing off never holds a newer one behind it; nil only when every waiting reading on
    /// the sensor is backing off.
    public static func waitingLogToRead(_ sessions: [CO2Session], sensorID: String, backOffs: [UUID: WaitingLogBackOff], now: Date) -> CO2Session? {
        sessions.first { session in
            guard session.isWaitingForLog, session.sensorID == sensorID else { return false }
            guard let backOff = backOffs[session.id], backOff.reads > 0 else { return true }
            return now.timeIntervalSince(backOff.lastRead) >= waitForWaitingLog(readsThatLeftItWaiting: backOff.reads)
        }
    }

    public static func waitSeconds(lastTryGotNothing: Bool) -> TimeInterval {
        lastTryGotNothing ? secondsBeforeAnotherTryAfterNothing : minimumSecondsBetweenTries
    }

    /// Whether another try would be allowed now, so the look for a gap is only made when it could be acted on.
    public static func mayLookForGap(lastTry: Date?, lastTryGotNothing: Bool, now: Date) -> Bool {
        guard let lastTry else { return true }
        return now.timeIntervalSince(lastTry) >= waitSeconds(lastTryGotNothing: lastTryGotNothing)
    }

    /// A run of more than `gapMinutes` minutes with no reading, past the settle and before the newest few. Audit
    /// CO2UI-10: as many intervals for a sensor that logs less often (an unknown interval counts as a minute), so
    /// its empty minutes between readings don't start a download every few minutes.
    public static func hasGap(minutes: [CO2SessionMinute], sensorIntervalSeconds: Int? = nil) -> Bool {
        let intervals = max(1, (sensorIntervalSeconds ?? CO2SessionRules.expectedIntervalSeconds) / CO2SessionRules.expectedIntervalSeconds)
        var run = 0
        for minute in minutes.dropLast(recentMinutesLeftAlone * intervals) where minute.index >= CO2SessionRules.settleMinutes {
            run = minute.reading == nil ? run + 1 : 0
            if run > gapMinutes * intervals { return true }
        }
        return false
    }

    /// For the flight recorder when a catch-up read nothing; nil when it did read something.
    public static func whyNothing(logCount: Int, insideCount: Int, newest: Date?, startedAt: Date) -> String? {
        if insideCount > 0 { return nil }
        guard logCount > 0, let newest else { return "the sensor gave an empty log" }
        let before = Int(startedAt.timeIntervalSince(newest).rounded())
        return before > 0 ? "the log's newest reading is \(before) s before the reading began" : "the log held nothing since the reading began"
    }

    /// The finished reading on this sensor that still waits for its log, oldest first. The iPad reads it
    /// by itself the next time it hears the sensor.
    public static func waitingForLog(_ sessions: [CO2Session], sensorID: String) -> CO2Session? {
        sessions.first { $0.isWaitingForLog && $0.sensorID == sensorID }
    }
}

/// How long the sensor's log lasts, and when the person gets reminded to stop the reading.
public enum CO2LogLimit {
    /// What the Aranet4 keeps; after that its oldest readings go.
    public static let capacityReadings = 5040
    /// The reminder comes this many readings in: 3 days at one a minute, half a day before the end.
    public static let reminderReadings = 4320

    /// Seconds from the start to the reminder, by the sensor's interval. An unknown interval counts
    /// as the shortest the app sets, so the reminder comes early rather than late.
    public static func reminderDelaySeconds(intervalSeconds: Int?) -> TimeInterval {
        TimeInterval(reminderReadings) * interval(intervalSeconds)
    }

    public static func reminderDate(for session: CO2Session) -> Date {
        session.startedAt.addingTimeInterval(reminderDelaySeconds(intervalSeconds: session.sensorIntervalSeconds))
    }

    /// From here on the sensor has started writing over this reading's first minutes. An unknown interval
    /// counts as the shortest the app sets, so the date comes early rather than late.
    public static func lastSafeDate(for session: CO2Session) -> Date {
        session.startedAt.addingTimeInterval(TimeInterval(capacityReadings) * interval(session.sensorIntervalSeconds))
    }

    /// In seconds, as a decimal: a damaged sessions file can hold any whole number, and multiplying it as one could
    /// overflow and stop the app.
    private static func interval(_ seconds: Int?) -> TimeInterval {
        TimeInterval(seconds.flatMap { $0 > 0 ? $0 : nil } ?? CO2SessionRules.expectedIntervalSeconds)
    }

    /// When to remind someone whose finished reading is still on the sensor: the usual date, or an hour from
    /// now if that's gone by. Nil once the minutes have started to go, when a reminder can't save them all.
    public static func waitingReminderDate(for session: CO2Session, now: Date) -> Date? {
        let lastSafe = lastSafeDate(for: session)
        guard now < lastSafe else { return nil }
        return min(max(reminderDate(for: session), now.addingTimeInterval(waitingReminderSoonestSeconds)), lastSafe)
    }

    private static let waitingReminderSoonestSeconds: TimeInterval = 3600

    public static func reminderIdentifier(for session: CO2Session) -> String {
        "co2-reading-" + session.id.uuidString
    }
}

/// The owner's ruling: the system's question about the reminder comes at the end of the first reading, not
/// as an extra popup at the moment someone is starting one. So that first reading has no reminder.
public enum CO2ReminderPermission {
    public enum Status: Equatable, Sendable {
        case notAsked, given, refused
    }

    /// Starting a reading never asks. It schedules only with permission already given.
    public static func schedulesAtStart(_ status: Status) -> Bool {
        switch status {
        case .given: return true
        case .notAsked, .refused: return false
        }
    }

    /// Asks once: the system only ever shows this question while it's not been answered.
    public static func asksAfterStop(_ status: Status, aReadingIsRunning: Bool) -> Bool {
        guard !aReadingIsRunning else { return false }
        switch status {
        case .notAsked: return true
        case .given, .refused: return false
        }
    }

    /// Stop opens the finished reading by itself. A push takes about a third of a second, so the question
    /// comes after it instead of on top of it.
    public static let secondsAfterStop: TimeInterval = 1
}

/// What a download of the sensor's log means for a finished reading.
public enum CO2LogRead {
    public struct Outcome: Equatable, Sendable {
        /// The reading's log is in, as much as it will ever be.
        public var marksRead: Bool
        /// The sensor's oldest reading, when that came after the reading's first minutes had gone.
        public var agedOffBefore: Date?
    }

    /// The first reading can come up to an interval after the start, so a margin of two before calling
    /// the earliest minutes gone.
    private static let intervalsOfMargin = 2.0

    /// A reading isn't read by an empty download or one with none of its minutes: those would stamp it read
    /// with nothing in it, and it would never be tried again. Only a reading too short to have logged
    /// anything counts as read with nothing. Minutes that have all gone are said so, and not tried again.
    public static func outcome(session: CO2Session, log: [CO2Reading]) -> Outcome {
        let interval = TimeInterval(session.sensorIntervalSeconds.flatMap { $0 > 0 ? $0 : nil } ?? CO2SessionRules.expectedIntervalSeconds)
        let inside = session.readings(fromLog: log)
        let oldest = log.map(\.time).min()
        guard !inside.isEmpty else {
            if let stop = session.stoppedAt, stop.timeIntervalSince(session.startedAt) < interval { return Outcome(marksRead: true, agedOffBefore: nil) }
            guard let oldest, let stop = session.stoppedAt, oldest >= stop else { return Outcome(marksRead: false, agedOffBefore: nil) }
            return Outcome(marksRead: false, agedOffBefore: oldest)
        }
        guard let oldest, oldest > session.startedAt.addingTimeInterval(intervalsOfMargin * interval) else { return Outcome(marksRead: true, agedOffBefore: nil) }
        return Outcome(marksRead: true, agedOffBefore: oldest)
    }
}

extension CO2Session {
    /// Every minute of this reading had gone from the sensor when its log was last read.
    public var logIsGone: Bool {
        guard logReadAt == nil, let agedOffBefore = logAgedOffBefore, let stoppedAt else { return false }
        return agedOffBefore >= stoppedAt
    }

    /// Finished, and its minutes may still come off the sensor.
    public var isWaitingForLog: Bool { !isRunning && logReadAt == nil && !logIsGone }
}

/// Where the sensor sits, as chosen on the Start a reading sheet.
public enum CO2PlaceChoice: Equatable, Sendable {
    case undecided, notPlaced, placed(CodableVector3)

    public var position: CodableVector3? {
        if case .placed(let position) = self { return position }
        return nil
    }

    /// Placing with the camera couldn't happen on this try.
    public var afterPlacingFailed: CO2PlaceChoice {
        switch self {
        case .placed: return self
        case .undecided, .notPlaced: return .notPlaced
        }
    }

    /// The line that says what a failed try left. It reads the choice as it is now.
    public var couldNotPlaceLine: String {
        position == nil ? CO2SessionText.couldNotPlace : CO2SessionText.couldNotPlaceAgain
    }
}

/// When the screen that places the CO2 sensor gives up and goes back to the sheet.
public enum CO2PlacementRules {
    /// `finding` is nil when the session already held the room, or never started looking for it.
    public static func cannotPlace(isPreparing: Bool, isRoomActive: Bool, finding: RoomFindingPhase?, hasGivenUp: Bool) -> Bool {
        guard !isPreparing else { return false }
        switch finding {
        case .lookingAround, .notFoundYet, .notFound:
            // Build 78: never by the clock. The person may still be walking toward the part of the
            // room that was scanned, and `findingButtons` offers the way back.
            return false
        case .found, nil:
            return hasGivenUp || !isRoomActive
        }
    }

    /// The buttons of the search. The way out of the ordinary search is another screen, which
    /// means nothing to the CO2 sheet, so this one goes back to it.
    public static func findingButtons(for phase: RoomFindingPhase) -> [RoomFindingButton] {
        switch phase {
        case .lookingAround, .found: return []
        case .notFoundYet: return [.keepLooking, .backToTheReading]
        // Task 120 (audit M3): the search goes on after 180 s.
        case .notFound: return [.keepLooking, .backToTheReading]
        }
    }

    /// Task 120 (audit S10): the calm line names the room.
    public static func findingLine(for phase: RoomFindingPhase, roomName: String? = nil) -> String? {
        switch phase {
        case .lookingAround: return RoomFindingTexts.lookAround(roomName: roomName)
        case .notFoundYet: return RoomFindingTexts.sensorNotFoundYet
        case .notFound: return RoomFindingTexts.sensorNotFound
        case .found: return nil
        }
    }

    /// Build 78: the camera is offered where a camera screen can really place: the session holds
    /// the room, or the saved map can bring it back. A room model without a map can't.
    public static func canPlaceWithCamera(activeRoomID: UUID?, roomID: UUID, canComeBack: Bool) -> Bool {
        RoomActionsPolicy.showsAnnotateInAR(activeRoomID: activeRoomID, roomID: roomID, canComeBack: canComeBack)
    }
}

extension CO2SessionText {
    /// The line under a past reading about its fresh air, nil only while it runs or waits for its log (the row's
    /// own line says so then). `whyNot` is `CO2AirRules.whyNot` of `minutes`: nothing is offered that can't work,
    /// and a reading with no number says why in its page's own words (task b85: the owner's reading stayed on the
    /// list with no line at all, and a refused Work out still said "tap to work it out").
    public static func pastRowAirLine(_ session: CO2Session, whyNot: CO2AirRules.Refusal?, minutes: [CO2SessionMinute] = []) -> String? {
        // Task b85j: the free-background answer, or its reason; never CAiMIRA's number (the owner, 2026-11-06), not even
        // on a reading worked out before: that one asks to be worked out again.
        if let air = session.air {
            switch AirExchangeText.choice(for: air) {
            case .newAnswer(let exchange): return AirExchangeText.headline(exchange)
            case .noRate(let line): return line
            // Task b97: the offer lives on the reading's page; the row says the reason, as before.
            case .roughOffered(_, let reason): return reason
            case .legacy: return AirExchangeText.legacyRowLine
            case .notWorkedOut: break
            }
        }
        guard !session.isRunning, session.logReadAt != nil else { return nil }
        if let whyNot { return whyNotLine(whyNot, minutes: minutes) }
        // Asked for a scan and the room has its size now: `whyNot` would have said so if it were still missing.
        if let saved = session.air?.refusal, saved != CO2AirRules.Refusal.noRoomSize.rawValue { return savedRefusalLine(saved) }
        return freshAirTapToWorkOut
    }

    /// A finished reading whose log hasn't come off the sensor.
    public static let logWaitingReminder = "Your CO2 reading has stopped, but its minutes are still on the sensor: open this room near the sensor so nothing's lost."

    /// "Your CO2 reading has run for 3 days and stops by itself on Mon, Jan 18 at 8:00 PM. Tap Stop near the sensor
    /// before then so nothing's lost." Build 84: the reading stops by itself at its last safe date, and the minutes it
    /// waits for start to go from then on, so the reminder says when.
    public static func logReminder(afterSeconds seconds: TimeInterval, stopsAt stop: Date, timeZone: TimeZone = .current) -> String {
        let days = Int(seconds / (24 * 3600))
        return "Your CO2 reading has run for \(days) \(days == 1 ? "day" : "days") and stops by itself on \(stopDate(stop, timeZone: timeZone)). "
            + "Tap Stop near the sensor before then so nothing's lost."
    }
}

/// The sheet that starts a reading (the owner's iPad test of build 76).
public enum CO2StartNeeds {
    /// The sensor of the last session is chosen again when the iPad hears it, even a moment after
    /// the sheet opened. A choice the person already made stays.
    public static func sensorToChoose(current: String?, last: String?, inRange: [String]) -> String? {
        guard current == nil, let last, inRange.contains(last) else { return current }
        return last
    }
}
