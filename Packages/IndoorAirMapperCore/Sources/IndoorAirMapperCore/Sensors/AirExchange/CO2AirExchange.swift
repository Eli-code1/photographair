import Foundation

/// The new method on a finished reading and its form: which stretch to read, which fit to use, and the
/// cross-check beside it. The CAiMIRA fit (`CO2AirRules.estimate`) still runs beside this, for comparison.
public enum CO2AirExchange {
    /// Every minute with a CO2 reading past the settle, the stuck ones left out (a sensor that repeats itself
    /// isn't reading the room). The method screens the rest itself: a breath, a trip outdoors, a gap.
    public static func readings(_ minutes: [CO2SessionMinute]) -> [AirExchangeReading] {
        minutes.compactMap { minute in
            guard let reading = minute.reading, reading.co2PPM != nil,
                  !minute.flags.contains(.settling), !minute.flags.contains(.stuck) else { return nil }
            return AirExchangeReading(reading)
        }
    }

    /// Who was in the room from when, as the form says, two rows at one time read as the last.
    public static func occupancy(_ air: CO2SessionAir) -> [(from: Date, people: Int)] {
        let sorted = air.peopleChanges.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
        var merged: [(from: Date, people: Int)] = []
        for change in sorted {
            if let last = merged.last, last.from == change.at { merged[merged.count - 1] = (change.at, change.people) } else { merged.append((change.at, change.people)) }
        }
        return merged
    }

    /// The result to show and save. A fall comes first: each stretch of the form (between two rows, or to the end)
    /// with nobody in the room, or that starts where people left while someone stayed, is read, and the best kept.
    /// The whole reading with the people (on the longest stretch between changes of the air) rides along as the
    /// cross-check, for the export and Diagnostics; it is never the answer.
    ///
    /// Task b92: with `buildUp` true, when no fall gives a rate, the rise after people came into a settled room is read
    /// (`AirExchangeBuildUp`); a rate from it is the answer, rough. A fall's rate always wins. Task b97: `buildUp` is
    /// false unless asked for (the study and its tests), so the rise is never the answer by itself even with the switch
    /// on; Work Out reads it beside the fall with `answers`, and the person chooses it.
    public static func result(session: CO2Session, minutes: [CO2SessionMinute], air: CO2SessionAir, volumeCubicMeters: Double?,
                              placement: MonitorPlacementCheck?, buildUp: Bool = false, crossCheck: Bool = true) -> AirExchangeResult {
        resultAndRise(session: session, minutes: minutes, air: air, volumeCubicMeters: volumeCubicMeters, placement: placement,
                      buildUp: buildUp, crossCheck: crossCheck).result
    }

    /// The result, and the rise's own try when it was read (fix round 1, M2: the study counts why the rise gave none
    /// from the very call that made the answer). Nil when the rise wasn't read: a fall gave a rate, the switch is
    /// off, or the form names nobody.
    static func resultAndRise(session: CO2Session, minutes: [CO2SessionMinute], air: CO2SessionAir, volumeCubicMeters: Double?,
                              placement: MonitorPlacementCheck?, buildUp: Bool, crossCheck: Bool) -> (result: AirExchangeResult, rise: AirExchangeResult?) {
        let parts = fallAndRise(session: session, minutes: minutes, air: air, volumeCubicMeters: volumeCubicMeters, placement: placement,
                                buildUp: buildUp, crossCheck: crossCheck, riseBesideAFall: false)
        if let rise = parts.rise, rise.hasRate { return (rise, rise) }
        return (parts.fall, parts.rise)
    }

    /// The best fall's result (its rate, or why there's none) and the rise's own try. The rise is read when `buildUp`
    /// and the form names people, and with `riseBesideAFall` false only when no fall gives a rate. Both carry the
    /// whole-reading cross-check, the room's size and the sensor's placement.
    static func fallAndRise(session: CO2Session, minutes: [CO2SessionMinute], air: CO2SessionAir, volumeCubicMeters: Double?,
                            placement: MonitorPlacementCheck?, buildUp: Bool, crossCheck: Bool, riseBesideAFall: Bool) -> (fall: AirExchangeResult, rise: AirExchangeResult?) {
        let all = readings(minutes)
        let occupancy = occupancy(air)
        let named = occupancy.map(\.people).max() ?? 0
        let room = AirExchangeScreening.Room(volumeCubicMeters: volumeCubicMeters, people: named, monitorNearPeople: placement?.monitorNearPeople ?? false)
        let start = all.first?.time ?? session.startedAt
        let end = all.last?.time ?? (session.stoppedAt ?? session.startedAt)
        let airTimes = air.airChangedAt.filter { $0 > start && $0 < end }
        let rowTimes = Set(occupancy.map(\.from).filter { $0 > start && $0 < end } + airTimes).sorted()
        let edges = [start] + rowTimes + [end]
        func people(at time: Date) -> Int { occupancy.last { $0.from <= time }?.people ?? occupancy.first?.people ?? 0 }

        // A fall: a stretch with nobody in the room, or one that starts where people left and someone stayed.
        // Build 84 (b87 fix round 1, S1): with no later people row, the stretch ends where CO2 rose again
        // (`CO2FallFinder.comeBack`), so someone who came back and let the reading run on still gets the answer the
        // running page promised. A later people row keeps its own time.
        let peopleTimes = occupancy.map(\.from)
        var falls: [(result: AirExchangeResult, from: Date, until: Date?)] = []
        for index in edges.indices.dropLast() {
            let from: Date = edges[index], to: Date = edges[index + 1]
            guard to > from else { continue }
            let now = people(at: from)
            let before: Int = index > 0 ? people(at: edges[index - 1]) : now
            guard now == 0 || now < before else { continue }
            var until: Date? = to == end ? nil : to
            if !peopleTimes.contains(where: { $0 > from }), let back = CO2FallFinder.comeBack(after: from, minutes: minutes, room: room) {
                until = min(until ?? back, back)
            }
            falls.append((AirExchangeMethod.estimate(readings: all, emptyFrom: from, emptyUntil: until, room: room, peopleDuringFall: now), from, until))
        }
        // Good before rough before none; then a room left empty before one where someone stayed; then the longer.
        func rank(_ result: AirExchangeResult) -> (Int, Int, TimeInterval) {
            let order: Int
            switch result.quality {
            case .good: order = 2
            case .rough: order = 1
            case .none, .unknown: order = 0
            }
            return (order, -result.peopleDuringFall, result.stretch?.duration ?? 0)
        }
        let best = falls.max { rank($0.result) < rank($1.result) }
        let bestFall = best?.result

        var withPeople: AirExchangeResult?
        // `crossCheck` false skips it (the build-up study: it never changes the answer, and it is the slow part).
        if crossCheck, named > 0, let volumeCubicMeters, volumeCubicMeters > 0 {
            // One rate for the whole stretch: the longest stretch between changes of the air.
            let airEdges = [start] + airTimes.sorted() + [end]
            var longestFrom: Date = start
            var longestTo: Date = end
            var longestLength: TimeInterval = -1
            for index in airEdges.indices.dropLast() {
                let length: TimeInterval = airEdges[index + 1].timeIntervalSince(airEdges[index])
                if length > longestLength { longestLength = length; longestFrom = airEdges[index]; longestTo = airEdges[index + 1] }
            }
            let inside = all.filter { $0.time >= longestFrom && $0.time <= longestTo }
            withPeople = AirExchangeMethod.estimateWithPeople(readings: inside, occupancy: occupancy, room: room)
        }

        // The whole-reading fit is never the answer (the brief: for the export and Diagnostics, as a cross-check);
        // it rides along beside whatever the falls said.
        var chosen: AirExchangeResult = bestFall ?? AirExchangeResult.nothing(
            reason: .noFallReadings, setAsides: withPeople?.setAsides ?? AirExchangeScreening.setAsides(all, room: room),
            monitorNearPeople: room.monitorNearPeople, settleSkipMinutes: AirExchangeMethod.settleSkipMinutes)
        // Audit SENS-2, the owner's choice "Ask about people": the chosen fall gave no answer because a rise far too big
        // for the people named was set aside as breath. The page asks whether more people were there; nothing is
        // guessed. Review 2, M1: only here, for the finished reading's chosen fall, never in the method on one fall,
        // which the running look also reads.
        if let best, !chosen.hasRate,
           AirExchangeScreening.morePeopleLikely(all, room: room, setAsides: chosen.setAsides, fallFrom: best.from, fallUntil: best.until ?? end) {
            chosen.reasons.insert(.morePeopleLikely, at: 0)
        }
        // Fix round 1 (the review's I4): the rise needs people in the room. With nobody named on the form it isn't read.
        var rise: AirExchangeResult?
        if buildUp, riseBesideAFall || !chosen.hasRate, named > 0 {
            // Arrivals: a row where the count went up. Every later row and every change of the air ends the rise.
            var arrivals: [Date] = []
            for (index, row) in occupancy.enumerated() where index > 0 && row.from > start && row.people > occupancy[index - 1].people {
                arrivals.append(row.from)
            }
            let changes = (occupancy.map(\.from) + airTimes).filter { $0 > start }
            var tried = AirExchangeBuildUp.estimate(readings: all, arrivals: arrivals, changes: changes, room: room, screened: bestFall?.setAsides)
            // An unmarked rise counts only where the form says people were in the room as it began.
            if arrivals.isEmpty, tried.hasRate, let began = tried.stretch?.start, people(at: began) == 0 {
                tried = AirExchangeResult.nothing(reason: .noSettledRise, setAsides: tried.setAsides, monitorNearPeople: room.monitorNearPeople,
                                                  settleSkipMinutes: 0, stretch: tried.stretch)
                tried.method = .riseAfterPeopleCame
            }
            tried.wholeReadingFit = withPeople?.wholeReadingFit
            tried.volumeCubicMeters = volumeCubicMeters
            tried.placement = placement
            rise = tried
        }
        chosen.wholeReadingFit = withPeople?.wholeReadingFit
        chosen.volumeCubicMeters = volumeCubicMeters
        chosen.placement = placement
        return (chosen, rise)
    }

    // MARK: The infection estimate (the owner, 2026-11-06)

    /// How long the reading ran, first reading to last, in hours: the time the people are taken to be exposed, as
    /// the CAiMIRA estimate takes it.
    public static func readingHours(_ minutes: [CO2SessionMinute]) -> Double? {
        let kept = readings(minutes)
        guard let first = kept.first?.time, let last = kept.last?.time, last > first else { return nil }
        return last.timeIntervalSince(first) / 3600
    }

    /// A stretch of the form with people in the room, in hours from the first arrival (task 97).
    public struct Visit: Equatable, Sendable {
        public var start: Double
        public var end: Double

        public init(start: Double, end: Double) {
            self.start = start
            self.end = end
        }

        public var hours: Double { end - start }
    }

    /// Task 97, the owner's choice "Separate visits": each visit on the form, from a row with people to the row where the
    /// count drops to 0, or to the end of the readings when someone stayed. A change in the count while people stay is
    /// one visit. Only the reading's own span counts (a row before the first reading starts at it). In hours from the
    /// first arrival, in order; empty without people or readings.
    public static func visits(air: CO2SessionAir, minutes: [CO2SessionMinute]) -> [Visit] {
        let kept = readings(minutes)
        guard let first = kept.first?.time, let last = kept.last?.time, last > first else { return [] }
        let rows = occupancy(air)
        var stretches: [(from: Date, to: Date)] = []
        for (index, row) in rows.enumerated() where row.people > 0 {
            let ends = index + 1 < rows.count ? rows[index + 1].from : last
            let from = max(row.from, first)
            let to = min(ends, last)
            guard to > from else { continue }
            if let previous = stretches.last, previous.to >= from {
                stretches[stretches.count - 1].to = max(previous.to, to)
            } else {
                stretches.append((from, to))
            }
        }
        guard let origin = stretches.first?.from else { return [] }
        return stretches.map { Visit(start: $0.from.timeIntervalSince(origin) / 3600, end: $0.to.timeIntervalSince(origin) / 3600) }
    }

    /// Audit SENS-3: the hours people were in the room together, from the form: every visit added up (people 9 to 10
    /// and 2 to 4 is 3 hours; review 2 of task 93). Nil without people or readings.
    public static func exposureHours(air: CO2SessionAir, minutes: [CO2SessionMinute]) -> Double? {
        let total = visits(air: air, minutes: minutes).reduce(0) { $0 + $1.hours }
        return total > 0 ? total : nil
    }

    /// The infection estimate for a reading's answer, with the time in the room from the form: each visit its own
    /// (task 97). With no visit during the readings (nobody named, or the people left before the readings began) there
    /// is no estimate and `riskLeftOut` says nobody was in the room (review of task 97, M1: never the whole reading as one
    /// stretch with them in it). The reasons that come before it (no rate, house air, an air cleaner) still come first.
    public static func withRisk(_ result: AirExchangeResult, air: CO2SessionAir, volumeCubicMeters: Double?, minutes: [CO2SessionMinute]) -> AirExchangeResult {
        let visits = visits(air: air, minutes: minutes)
        guard visits.isEmpty else { return withRisk(result, air: air, volumeCubicMeters: volumeCubicMeters, visits: visits) }
        var nobody = air
        nobody.peopleChanges = []
        return withRisk(result, air: nobody, volumeCubicMeters: volumeCubicMeters)
    }

    /// CAiMIRA's infection estimate with the new rate, only where its assumptions hold: CAiMIRA takes the incoming
    /// air as free of virus (outdoor air), so the new rate stands in for its rate only when the incoming air is
    /// outdoor-like. House air, an unclear level, no rate, an air cleaner or nobody in the room: no estimate, and
    /// `riskLeftOut` says why. `hours` is how long the people were exposed in one stretch, the answer's stretch when
    /// not given. `visits` (task 97), when given, are the times in the room instead, each its own, so the air clears
    /// between them; `riskHours` is then their sum.
    public static func withRisk(_ result: AirExchangeResult, air: CO2SessionAir, volumeCubicMeters: Double?, hours: Double? = nil,
                                visits: [Visit] = []) -> AirExchangeResult {
        var made = result
        made.infectionRiskPercent = nil
        made.riskLeftOut = nil
        made.riskHours = nil
        let most = occupancy(air).map(\.people).max() ?? 0
        guard made.hasRate, let rate = made.ratePerHour, rate > 0 else { made.riskLeftOut = .noRate; return made }
        switch made.incomingAir {
        case .outdoorLike: break
        case .houseAir: made.riskLeftOut = .houseAir; return made
        case .unclear, .unknown: made.riskLeftOut = .incomingAirUnclear; return made
        }
        guard air.airCleanerRunning != true else { made.riskLeftOut = .airCleaner; return made }
        guard most > 0 else { made.riskLeftOut = .nobodyInTheRoom; return made }
        guard let volumeCubicMeters, volumeCubicMeters > 0 else { made.riskLeftOut = .noRoomSize; return made }
        let exposedHours: Double = visits.isEmpty ? hours ?? ((made.stretch?.duration ?? 3600) / 3600) : visits.reduce(0) { $0 + $1.hours }
        // The air runs from 0 to the end of the last visit, at the one rate, gaps included.
        let airUntil = visits.last?.end ?? exposedHours
        let risk = try? CO2AirRules.infectionRisk(volume: volumeCubicMeters, ventilationTimes: [0, airUntil], airChanges: [rate],
                                                  hours: exposedHours, exposed: max(most - 1, 1),
                                                  presence: visits.isEmpty ? nil : visits.map { ($0.start, $0.end) })
        // Not a number can't be saved in JSON, and would cost the whole sessions file. The hours stand beside a percent
        // only (review 2's note, EXPORT-FORMAT.md).
        if let risk, risk.isFinite {
            made.infectionRiskPercent = risk
            made.riskHours = exposedHours
        } else {
            made.riskLeftOut = .noRate
        }
        return made
    }

    /// The infection estimate the beta section shows: the new answer's (none with house air), and none for a
    /// reading worked out before this build (fix round 2, N1: CAiMIRA's own was built on 440 ppm outdoor air).
    public static func riskPercent(of air: CO2SessionAir) -> Double? {
        guard let exchange = air.exchange, exchange.hasRate else { return nil }
        return exchange.infectionRiskPercent.flatMap { $0.isFinite ? $0 : nil }
    }

    /// Whether the room's size moved under the answer shown: the new answer's own size, or CAiMIRA's for a
    /// reading worked out before this build.
    public static func roomSizeChanged(air: CO2SessionAir?, volumeCubicMeters: Double?) -> Bool {
        guard let air else { return false }
        if let exchange = air.exchange {
            guard let saved = exchange.volumeCubicMeters, let volumeCubicMeters else { return false }
            return abs(volumeCubicMeters - saved) > CO2AirRules.roomSizeTolerance * saved
        }
        return CO2AirRules.roomSizeChanged(since: air.estimate, volumeCubicMeters: volumeCubicMeters)
    }
}
