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
    /// When none gives a rate and people were named, the whole reading with the people (on the longest stretch
    /// between changes of the air) gives it instead. The other fit rides along as the cross-check.
    public static func result(session: CO2Session, minutes: [CO2SessionMinute], air: CO2SessionAir, volumeCubicMeters: Double?,
                              placement: MonitorPlacementCheck?) -> AirExchangeResult {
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
        var falls: [AirExchangeResult] = []
        for index in edges.indices.dropLast() {
            let from: Date = edges[index], to: Date = edges[index + 1]
            guard to > from else { continue }
            let now = people(at: from)
            let before: Int = index > 0 ? people(at: edges[index - 1]) : now
            guard now == 0 || now < before else { continue }
            falls.append(AirExchangeMethod.estimate(readings: all, emptyFrom: from, emptyUntil: to == end ? nil : to, room: room, peopleDuringFall: now))
        }
        // Good before rough before none; then a room left empty before one where someone stayed; then the longer.
        func rank(_ result: AirExchangeResult) -> (Int, Int, TimeInterval) {
            let order: Int
            switch result.quality {
            case .good: order = 2
            case .rough: order = 1
            case .none: order = 0
            }
            return (order, -result.peopleDuringFall, result.stretch?.duration ?? 0)
        }
        let bestFall = falls.max { rank($0) < rank($1) }

        var withPeople: AirExchangeResult?
        if named > 0, let volumeCubicMeters, volumeCubicMeters > 0 {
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

        var chosen: AirExchangeResult
        if let bestFall, bestFall.hasRate {
            chosen = bestFall
            chosen.wholeReadingFit = withPeople?.wholeReadingFit
        } else if let withPeople, withPeople.hasRate {
            chosen = withPeople
        } else {
            // Neither gives a rate: the fall's own reason when there was a fall to read, else the whole reading's.
            chosen = bestFall ?? withPeople ?? AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: room.monitorNearPeople,
                                                                         settleSkipMinutes: AirExchangeMethod.settleSkipMinutes)
            if chosen.wholeReadingFit == nil { chosen.wholeReadingFit = withPeople?.wholeReadingFit }
        }
        chosen.placement = placement
        return chosen
    }
}
