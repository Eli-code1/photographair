import Foundation

/// The owner's request: the air exchange often couldn't be worked out after the reading ended, too late to do
/// anything. So the running page takes a look at the minutes so far and says what the reading still needs.
///
/// Build 84 (the owner, 2026-11-07: "So please then SAY THAT before I let a reading stop"): "enough" is whether the
/// free-background method (`AirExchangeMethod`, the answer the page shows since task b85j) would give a rate, not
/// the older swing rule of `CO2AirRules`. An occupied room's CO2 can swing plenty all night and still can't separate
/// the rate from the incoming air's CO2: only a fall in an emptied room can. Nobody says who's in the room while it
/// runs, so each clear fall (`CO2FallFinder`) is read as the room emptying there, exactly as the answer reads it
/// afterwards when the person taps Everyone Left on it: the same readings and screening, the same people (the form's
/// one person at the start), the stretch ending at the next opening in the room's log or where CO2 rose again. The
/// form then asks "What happened?" about the fall the look used (`fallToAsk`), so the page and the answer agree. It's
/// still a look: whether everyone really left is the person's answer afterwards.
public enum CO2ReadingCoach {
    public enum Look: Equatable, Sendable {
        /// Not enough kept minutes yet, so there's nothing to act on.
        case tooSoon
        /// Long enough, and CO2 hasn't fallen in an emptied room: leaving the room for a while would give a rate.
        case needsEmptyRoom
        /// A fall that is still going on, too short so far for a rate: if everyone left, it needs more of it.
        case fallUnderWay
        /// The same, past `emptyRoomHours` (a slow room): it needs a little longer, not the same hours again.
        case fallNeedsALittleLonger
        /// The method gives a rate from what's here.
        case canTry
        /// The room has no size, so no arranging of people can give a number.
        case needsScan
    }

    /// The look, the method's reason when it gives no rate (the same reasons `AirExchangeText.whyNoRate` reads), and
    /// the fall it read: the one that gave the rate with `.canTry`, otherwise the newest one tried.
    public struct Assessment: Equatable, Sendable {
        public var look: Look
        public var reason: AirExchangeResult.Reason?
        public var fall: CO2Fall?

        public init(look: Look, reason: AirExchangeResult.Reason? = nil, fall: CO2Fall? = nil) {
            self.look = look
            self.reason = reason
            self.fall = fall
        }
    }

    /// How long to leave the room, in whole hours: the method's settle after people leave and its shortest fall,
    /// rounded up (30 + 60 minutes, so 2).
    public static let emptyRoomHours = Int(((AirExchangeMethod.settleSkipMinutes + AirExchangeMethod.minimumFitMinutes) / 60).rounded(.up))

    /// The people the look screens with: the form's own default at the start (`CO2AirForm.peopleAtStart`), which is
    /// what the answer screens with when the person only taps Everyone Left.
    static let peopleWhileItRuns = CO2AirForm().peopleAtStart

    /// What the method said about each fall that has ended (CO2 rose again after it, or an opening ended it), so the
    /// page's look every minute on a days-long reading reads only the newest fall again. Keyed by the fall's stretch,
    /// how many readings it held and the room, so a log that fills a gap in it is read again.
    public struct Memory: Sendable {
        struct Key: Hashable, Sendable {
            var from: Date
            var until: Date
            var readings: Int
            var volume: Double?
            var monitorNearPeople: Bool
        }
        var results: [Key: AirExchangeResult] = [:]

        public init() {}
    }

    public static func look(minutes: [CO2SessionMinute], volumeCubicMeters: Double?, airChangedAt: [Date] = [], monitorNearPeople: Bool = false) -> Look {
        assess(minutes: minutes, volumeCubicMeters: volumeCubicMeters, airChangedAt: airChangedAt, monitorNearPeople: monitorNearPeople).look
    }

    public static func assess(minutes: [CO2SessionMinute], volumeCubicMeters: Double?, airChangedAt: [Date] = [], monitorNearPeople: Bool = false) -> Assessment {
        var memory = Memory()
        return assess(minutes: minutes, volumeCubicMeters: volumeCubicMeters, airChangedAt: airChangedAt, monitorNearPeople: monitorNearPeople, memory: &memory)
    }

    /// The fall the finished reading's form asks "What happened?" about: the one whose stretch gave the rate, picked as
    /// the running look picks it, so Everyone Left lands where the page said there was enough. With no rate anywhere,
    /// the first clear fall, as before.
    public static func fallToAsk(minutes: [CO2SessionMinute], volumeCubicMeters: Double?, airChangedAt: [Date] = [], monitorNearPeople: Bool = false) -> CO2Fall? {
        let assessment = assess(minutes: minutes, volumeCubicMeters: volumeCubicMeters, airChangedAt: airChangedAt, monitorNearPeople: monitorNearPeople)
        if assessment.look == .canTry, let fall = assessment.fall { return fall }
        return CO2FallFinder.firstFall(minutes: minutes)
    }

    /// No size comes first, at any time: nobody should leave a room for a number they can't get. Then the fit's own
    /// length (`CO2AirRules`), then the method on each clear fall, newest first: any rate is enough.
    public static func assess(minutes: [CO2SessionMinute], volumeCubicMeters: Double?, airChangedAt: [Date], monitorNearPeople: Bool,
                              memory: inout Memory) -> Assessment {
        switch CO2AirRules.whyNot(minutes: minutes, volumeCubicMeters: volumeCubicMeters) {
        case .noRoomSize: return Assessment(look: .needsScan)
        case .tooFewReadings: return Assessment(look: .tooSoon)
        case nil, .tooLittleChange, .noPeople, .airChangesTooClose, .airChangesNotPinned, .sensorInterval, .clockChanged: break
        }
        // The whole log, screened once, as the answer reads it (b87 fix round 1, S2).
        let readings = CO2AirExchange.readings(minutes)
        let room = AirExchangeScreening.Room(volumeCubicMeters: volumeCubicMeters, people: peopleWhileItRuns, monitorNearPeople: monitorNearPeople)
        let falls = CO2FallFinder.falls(minutes: minutes)
        guard !falls.isEmpty else { return Assessment(look: .needsEmptyRoom, reason: .noFallReadings) }
        // The screening once: the method reads it, and the rise that ends a stretch leaves out what it sets aside (b87b).
        let screened = AirExchangeScreening.setAsides(readings, room: room)
        let kept = CO2FallFinder.keptOutsideSetAsides(minutes, setAsides: screened)
        let medians = CO2AirRules.runningMedians(kept.map(\.ppm))
        var newest: (fall: CO2Fall, result: AirExchangeResult, stillFalling: Bool)?
        for fall in falls.reversed() {
            let back = CO2FallFinder.comeBack(after: fall.startedAt, kept: kept, medians: medians, steps: CO2FallFinder.stepEnds(screened))
            let opening = airChangedAt.filter { $0 > fall.startedAt }.min()
            let until = [opening, back].compactMap { $0 }.min()
            let key = until.map { end in
                Memory.Key(from: fall.startedAt, until: end, readings: readings.filter { $0.time >= fall.startedAt && $0.time <= end }.count,
                           volume: volumeCubicMeters, monitorNearPeople: monitorNearPeople)
            }
            let result: AirExchangeResult
            if let key, let known = memory.results[key] {
                result = known
            } else {
                result = AirExchangeMethod.estimate(readings: readings, emptyFrom: fall.startedAt, emptyUntil: until, room: room, screened: screened)
                if let key { memory.results[key] = result }
            }
            if result.hasRate { return Assessment(look: .canTry, fall: fall) }
            if newest == nil { newest = (fall, result, back == nil) }
        }
        guard let newest else { return Assessment(look: .needsEmptyRoom, reason: .noFallReadings) }
        let reason = newest.result.reasons.first { $0 != .monitorNearPeople } ?? .noFallReadings
        let waitsForMore: Set<AirExchangeResult.Reason> = [.noFallReadings, .tooShort, .shorterThanHalfATimeConstant]
        guard waitsForMore.contains(reason), newest.stillFalling else {
            return Assessment(look: .needsEmptyRoom, reason: reason, fall: newest.fall)
        }
        let fallHours = (kept.last?.time ?? newest.fall.startedAt).timeIntervalSince(newest.fall.startedAt) / 3600
        let look: Look = fallHours >= Double(emptyRoomHours) ? .fallNeedsALittleLonger : .fallUnderWay
        return Assessment(look: look, reason: reason, fall: newest.fall)
    }
}
