import Foundation

/// The owner's request: the air exchange often couldn't be worked out after the reading ended, too late to do
/// anything. So the running page takes a look at the minutes so far and says what the reading still needs.
///
/// Build 84 (the owner, 2026-11-07: "So please then SAY THAT before I let a reading stop"): "enough" is whether the
/// free-background method (`AirExchangeMethod`, the answer the page shows since task b85j) would give a rate, not
/// the older swing rule of `CO2AirRules`. An occupied room's CO2 can swing plenty all night and still can't separate
/// the rate from the incoming air's CO2: only a fall in an emptied room can. Nobody says who's in the room while it
/// runs, so each clear fall (`CO2FallFinder`, the same falls the form asks about afterwards) is read as the room
/// emptying there, with the openings the room's log already holds ending its stretch. It's still a look: whether
/// everyone really left is the person's answer afterwards.
public enum CO2ReadingCoach {
    public enum Look: Equatable, Sendable {
        /// Not enough kept minutes yet, so there's nothing to act on.
        case tooSoon
        /// Long enough, and CO2 hasn't fallen in an emptied room: leaving the room for a while would give a rate.
        case needsEmptyRoom
        /// A fall that is still going on, too short so far for a rate: if everyone left, it needs more of it.
        case fallUnderWay
        /// The method gives a rate from what's here.
        case canTry
        /// The room has no size, so no arranging of people can give a number.
        case needsScan
    }

    /// The look, and the method's reason when it gives no rate (the same reasons `AirExchangeText.whyNoRate` reads).
    public struct Assessment: Equatable, Sendable {
        public var look: Look
        public var reason: AirExchangeResult.Reason?

        public init(look: Look, reason: AirExchangeResult.Reason? = nil) {
            self.look = look
            self.reason = reason
        }
    }

    /// How long to leave the room, in whole hours: the method's settle after people leave and its shortest fall,
    /// rounded up (30 + 60 minutes, so 2).
    public static let emptyRoomHours = Int(((AirExchangeMethod.settleSkipMinutes + AirExchangeMethod.minimumFitMinutes) / 60).rounded(.up))

    /// What the method said about each fall that has ended (CO2 rose again after it), so the page's look every minute
    /// on a days-long reading reads only the newest fall again. Keyed by the fall's stretch and how many readings it
    /// held, so a log that fills a gap in it is read again.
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

    /// No size comes first, at any time: nobody should leave a room for a number they can't get. Then the fit's own
    /// length (`CO2AirRules`), then the method on each clear fall: any rate is enough.
    public static func assess(minutes: [CO2SessionMinute], volumeCubicMeters: Double?, airChangedAt: [Date], monitorNearPeople: Bool,
                              memory: inout Memory) -> Assessment {
        switch CO2AirRules.whyNot(minutes: minutes, volumeCubicMeters: volumeCubicMeters) {
        case .noRoomSize: return Assessment(look: .needsScan)
        case .tooFewReadings: return Assessment(look: .tooSoon)
        case nil, .tooLittleChange, .noPeople, .airChangesTooClose, .airChangesNotPinned: break
        }
        let readings = CO2AirExchange.readings(minutes)
        let room = AirExchangeScreening.Room(volumeCubicMeters: volumeCubicMeters, people: 1, monitorNearPeople: monitorNearPeople)
        let kept = CO2AirRules.keptReadings(minutes)
        let medians = CO2AirRules.runningMedians(kept.map(\.ppm))
        // Newest first: the fall the person may be in the middle of right now.
        var newest: (result: AirExchangeResult, stillFalling: Bool)?
        for fall in CO2FallFinder.falls(minutes: minutes).reversed() {
            let rise = riseAfter(fall, kept: kept, medians: medians)
            let until = (airChangedAt.filter { $0 > fall.startedAt } + [rise].compactMap { $0 }).min()
            // Only the fall's own readings: people came back at the rise, and the method's screening needn't go
            // through days of minutes on every look.
            let inside = readings.filter { reading in reading.time >= fall.startedAt && (until.map { reading.time <= $0 } ?? true) }
            let key = until.map { Memory.Key(from: fall.startedAt, until: $0, readings: inside.count, volume: volumeCubicMeters, monitorNearPeople: monitorNearPeople) }
            let result: AirExchangeResult
            if let key, let known = memory.results[key] {
                result = known
            } else {
                result = AirExchangeMethod.estimate(readings: inside, emptyFrom: fall.startedAt, emptyUntil: until, room: room)
                if let key { memory.results[key] = result }
            }
            if result.hasRate { return Assessment(look: .canTry) }
            if newest == nil { newest = (result, rise == nil) }
        }
        guard let newest else { return Assessment(look: .needsEmptyRoom, reason: .noFallReadings) }
        let reason = newest.result.reasons.first { $0 != .monitorNearPeople } ?? .noFallReadings
        let waitsForMore: Set<AirExchangeResult.Reason> = [.noFallReadings, .tooShort, .shorterThanHalfATimeConstant]
        if waitsForMore.contains(reason), newest.stillFalling {
            return Assessment(look: .fallUnderWay, reason: reason)
        }
        return Assessment(look: .needsEmptyRoom, reason: reason)
    }

    /// When CO2 rose again after the fall's bottom: the first running median more than the sensor's error above it,
    /// the same rise that ends a fall in `CO2FallFinder`. Nil while it hasn't, so the fall is still going on.
    static func riseAfter(_ fall: CO2Fall, kept: [(time: Date, ppm: Double)], medians: [Double]) -> Date? {
        let margin = CO2AirRules.sensorErrorPPM(atAverage: fall.toPPM)
        return kept.indices.first { kept[$0].time > fall.endedAt && medians[$0] - fall.toPPM > margin }.map { kept[$0].time }
    }
}
