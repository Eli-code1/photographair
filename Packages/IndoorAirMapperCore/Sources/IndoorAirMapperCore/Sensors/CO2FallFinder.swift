import Foundation

/// A fall of the CO2 in a finished reading: when it began and how far it went, by the running median.
public struct CO2Fall: Equatable, Sendable {
    /// The fall's first minute, in whole seconds so it survives the file unchanged.
    public var startedAt: Date
    /// Where it reached its bottom.
    public var endedAt: Date
    public var fromPPM: Double
    public var toPPM: Double

    public init(startedAt: Date, endedAt: Date, fromPPM: Double, toPPM: Double) {
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.fromPPM = fromPPM
        self.toPPM = toPPM
    }
}

/// Finds the falls of a finished reading, so the app can ask afterwards what happened instead of asking
/// anyone to tap a stepper during the reading. It says when CO2 fell and nothing about why: an open window
/// and an emptied room make the same fall.
///
/// A clear fall, on the running median of the kept minutes of one unbroken stretch:
/// - from its top to its bottom it drops at least `CO2AirRules.minimumSwingPPM`, the swing the fit itself needs;
/// - it takes at least `CO2AirRules.swingMedianReadings` readings to get there, so a step (one reading on the
///   median, like a sensor carried somewhere else) and the end of a short hump aren't "sustained";
/// - a rise of more than the sensor's stated error (`CO2AirRules.sensorErrorPPM`) ends it, and a smaller one
///   is a pause inside it;
/// - it was seen to start: a fall already under way at the first readings has no first minute to name.
///
/// Never tuned to a room: its numbers were fixed before any real reading was looked at, and `levelWobblePPM`
/// is the only one that's new.
public enum CO2FallFinder {
    /// A level this close to the top is still the top, and this close to the bottom still the bottom, however
    /// the running median wobbles along it. Judgment, not measured: small beside the fit's 100 ppm and a third
    /// of the sensor's fixed 30 ppm of error, so at a fall of 5 to 30 ppm a minute it moves the time by two
    /// minutes at most. Without it, a top that happens to read 2 ppm high an hour earlier would be
    /// named as the start.
    static let levelWobblePPM = 10.0

    public static func firstFall(minutes: [CO2SessionMinute]) -> CO2Fall? {
        falls(minutes: minutes).first
    }

    /// Build 84 (b87 fix round 1, S1; b87b): when CO2 began to rise again after falling from `from`, as when people came
    /// back to an emptied room. Read on the kept minutes the method itself keeps: whatever its screening sets aside
    /// for `room` (a breath on the sensor, a trip outdoors) is left out, so a plume never reads as people coming back
    /// (b87b: the UI seed's house-air reading lost its answer that way). Once the running median has fallen the fit's
    /// swing (`CO2AirRules.minimumSwingPPM`) below its highest since `from`, a clear rise ends it, by the fall
    /// finder's own rule for a clear fall turned round: at least that swing above the bottom, reached over at least
    /// `CO2AirRules.swingMedianReadings` readings after it left the bottom. The time given is where it left the bottom
    /// (within `levelWobblePPM`), so none of the rise is read as the fall. Nil while it hasn't, or never fell that far.
    public static func comeBack(after from: Date, minutes: [CO2SessionMinute], room: AirExchangeScreening.Room) -> Date? {
        let kept = keptOutsideSetAsides(minutes, setAsides: AirExchangeScreening.setAsides(CO2AirExchange.readings(minutes), room: room))
        return comeBack(after: from, kept: kept, medians: CO2AirRules.runningMedians(kept.map(\.ppm)))
    }

    /// The kept minutes' readings, those the method's screening set aside left out.
    static func keptOutsideSetAsides(_ minutes: [CO2SessionMinute], setAsides: [AirExchangeSetAside]) -> [(time: Date, ppm: Double)] {
        let kept = CO2AirRules.keptReadings(minutes)
        guard !setAsides.isEmpty else { return kept }
        return kept.filter { reading in !setAsides.contains { $0.covers(reading.time) } }
    }

    static func comeBack(after from: Date, kept: [(time: Date, ppm: Double)], medians: [Double]) -> Date? {
        var top = -Double.infinity
        var lowest = Double.infinity
        var leftBottom: Int?
        var fell = false
        for index in kept.indices where kept[index].time >= from {
            let median = medians[index]
            // Before the fall is clear, a new top starts it again from there (CO2 may still be rising as people leave).
            if !fell, median > top {
                top = median
                lowest = median
                leftBottom = index
                continue
            }
            if median <= lowest {
                lowest = median
                leftBottom = index
            } else if median <= lowest + levelWobblePPM {
                leftBottom = index
            }
            if top - lowest >= CO2AirRules.minimumSwingPPM { fell = true }
            if fell, median - lowest >= CO2AirRules.minimumSwingPPM, let leftBottom, index - leftBottom >= CO2AirRules.swingMedianReadings {
                return kept[leftBottom].time
            }
        }
        return nil
    }

    /// Every clear fall, oldest first. The form asks about the first only.
    public static func falls(minutes: [CO2SessionMinute]) -> [CO2Fall] {
        unbrokenStretches(CO2AirRules.keptReadings(minutes)).flatMap(falls(in:))
    }

    /// A jump across a stretch with no readings is only time passing, so each stretch stands alone,
    /// with the same spacing `CO2AirRules.defaultChangeTime` calls neighbours.
    private static func unbrokenStretches(_ kept: [(time: Date, ppm: Double)]) -> [[(time: Date, ppm: Double)]] {
        var stretches: [[(time: Date, ppm: Double)]] = []
        for reading in kept {
            if let last = stretches.last?.last, reading.time.timeIntervalSince(last.time) <= CO2AirRules.defaultRowNeighbourSeconds {
                stretches[stretches.count - 1].append(reading)
            } else {
                stretches.append([reading])
            }
        }
        return stretches
    }

    private static func falls(in readings: [(time: Date, ppm: Double)]) -> [CO2Fall] {
        let medians = CO2AirRules.runningMedians(readings.map(\.ppm))
        var found: [CO2Fall] = []
        var top = 0
        var bottom: Int?
        for index in medians.indices.dropFirst() {
            guard let lowest = bottom else {
                if medians[index] >= medians[top] { top = index } else { bottom = index }
                continue
            }
            if medians[index] < medians[lowest] {
                bottom = index
            } else if medians[index] - medians[lowest] > CO2AirRules.sensorErrorPPM(atAverage: medians[lowest]) {
                if let fall = clearFall(readings, medians, top: top, bottom: lowest) { found.append(fall) }
                top = index
                bottom = nil
            } else if medians[index] >= medians[top] {
                // Only a wobble, back at the top.
                top = index
                bottom = nil
            }
        }
        if let bottom, let fall = clearFall(readings, medians, top: top, bottom: bottom) { found.append(fall) }
        return found
    }

    private static func clearFall(_ readings: [(time: Date, ppm: Double)], _ medians: [Double], top: Int, bottom: Int) -> CO2Fall? {
        guard medians[top] - medians[bottom] >= CO2AirRules.minimumSwingPPM else { return nil }
        let leavesTop = (top...bottom).last { medians[$0] >= medians[top] - levelWobblePPM } ?? top
        let reachesBottom = (leavesTop...bottom).first { medians[$0] <= medians[bottom] + levelWobblePPM } ?? bottom
        guard reachesBottom - leavesTop >= CO2AirRules.swingMedianReadings else { return nil }
        // The windows at the edge are shorter. A top in there counts only if it then held, or the fall
        // was already going when the first reading came.
        let reach = CO2AirRules.swingMedianReadings / 2
        guard top >= reach || leavesTop - top >= CO2AirRules.swingMedianReadings else { return nil }
        let first = readings[leavesTop + 1].time
        return CO2Fall(startedAt: Date(timeIntervalSince1970: first.timeIntervalSince1970.rounded(.down)),
                       endedAt: readings[reachesBottom].time, fromPPM: medians[top], toPPM: medians[bottom])
    }
}

extension CO2AirForm {
    /// The fall to ask about now: the first clear fall, when nothing has been answered for this reading and
    /// no row already speaks of it. Nothing near its start or inside it, by the spacing of a new row of the form.
    public func fallToAsk(_ fall: CO2Fall?) -> CO2Fall? {
        guard let fall, fallQuestion == nil else { return nil }
        let from = fall.startedAt.addingTimeInterval(-CO2AirRules.defaultRowSpacingSeconds)
        let to = max(fall.startedAt.addingTimeInterval(CO2AirRules.defaultRowSpacingSeconds), fall.endedAt)
        let rows = peopleRows.map(\.at) + airRows.map(\.at)
        return rows.contains { $0 >= from && $0 <= to } ? nil : fall
    }

    /// "A Window, Door, or Fan Changed" is only offered where a row at the fall's start could get a number.
    public func offersAirChangedAnswer(about fall: CO2Fall, minutes: [CO2SessionMinute]) -> Bool {
        let tried = airRows.map(\.at) + [fall.startedAt]
        return CO2AirPrefill.leavingEnoughBeside(tried, minutes: minutes).count == tried.count
    }

    /// What the person tapped. The row it adds is an ordinary row, to edit or remove like any other. It works
    /// nothing out: Work out the fresh air stays the person's own tap.
    public mutating func answer(_ answer: CO2SessionAir.FallQuestion.Answer, about fall: CO2Fall, at now: Date) {
        var rowAt: Date?
        switch answer {
        case .everyoneLeft:
            let row = PeopleRow(at: fall.startedAt, people: 0, origin: .fallAnswer)
            peopleRows.append(row)
            fallRowID = row.id
            rowAt = row.at
        case .airChanged:
            let row = TimeRow(at: fall.startedAt, origin: .fallAnswer)
            airRows.append(row)
            fallRowID = row.id
            rowAt = row.at
        case .neither, .unknown:
            break
        }
        fallQuestion = CO2SessionAir.FallQuestion(suggestedAt: fall.startedAt, fromPPM: fall.fromPPM, toPPM: fall.toPPM, answer: answer,
                                                  answeredAt: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)), rowAt: rowAt)
    }

    /// The answer as the form stands: where its row is now, or no row when it was removed.
    var fallQuestionAsItStands: CO2SessionAir.FallQuestion? {
        guard var question = fallQuestion else { return nil }
        switch question.answer {
        case .everyoneLeft: question.rowAt = peopleRows.first { $0.id == fallRowID }?.at
        case .airChanged: question.rowAt = airRows.first { $0.id == fallRowID }?.at
        case .neither, .unknown: question.rowAt = nil
        }
        return question
    }

    /// Finds the answer's row among the saved rows. An answer given after a worked out form saved only the
    /// answer, so its row comes back here and the screen says the number is out of date.
    mutating func restoreFallRow() {
        guard let question = fallQuestion, let at = question.rowAt else { return }
        func isThatTime(_ date: Date) -> Bool { abs(date.timeIntervalSince(at)) < 1 }
        switch question.answer {
        case .everyoneLeft:
            if let row = peopleRows.first(where: { isThatTime($0.at) }) {
                fallRowID = row.id
            } else {
                let row = PeopleRow(at: at, people: 0, origin: .fallAnswer)
                peopleRows.append(row)
                fallRowID = row.id
            }
        case .airChanged:
            if let row = airRows.first(where: { isThatTime($0.at) }) {
                fallRowID = row.id
            } else {
                let row = TimeRow(at: at, origin: .fallAnswer)
                airRows.append(row)
                fallRowID = row.id
            }
        case .neither, .unknown:
            break
        }
    }
}
