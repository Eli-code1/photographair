import Foundation

/// Where CO2 turns, read on the running medians of the kept minutes (task b92): a level that stays flat within the
/// noise, and a sustained turn up or down away from a level. The fall's stretch ends at the first sustained upturn
/// after its lowest stretch (people came back, however little CO2 rose), and the rise's stretch starts at a settled
/// flat start and ends at the first sustained downturn (people left). Every number is from the brief or the
/// screening's own margins; none was set from the owner's readings.
enum AirExchangeTurns {
    /// "Above the noise": more than three minute-noises away from the level, the screening's own margin for a rise
    /// that stands clear of the noise (`AirExchangeScreening.riseNoiseMultiple`). The noise is the screening's
    /// estimate, `AirExchangeBins.minuteNoisePPM`.
    static let noiseMultiple = 3.0
    /// A turn away from a long level's extreme (the lowest of a fall, the highest of a rise) needs four minute-noises
    /// past it: the extreme of hours of running medians sits one to two noises beyond the true level by chance, so
    /// this stays two to three noises clear of the level itself (judgment; with three, the sensor's own noise at a
    /// long flat bottom ended falls in the tests).
    static let turnNoiseMultiple = 4.0
    /// "For at least 5 minutes in a row" (the brief, b87b's parked item): from the last reading at the level to the
    /// reading that makes the turn sure.
    static let sustainedMinutes = 5.0
    /// And at least three readings past the level, so one or two odd medians on a sensor that logs less often than
    /// once a minute never make a turn (judgment).
    static let sustainedReadings = 3
    /// "A settled empty start (CO2 flat within the noise for at least 20 minutes)" (the brief).
    static let settledMinutes = 20.0
    /// The settled stretch must be read, not guessed across a gap: its readings span all but two minutes of it, at
    /// least one reading in two (judgment).
    static let settledSlackMinutes = 2.0
    static let settledShareOfMinutes = 0.5

    /// The noise a turn is measured against: the screening's minute noise (`AirExchangeBins.minuteNoisePPM`), or, when
    /// more, the same spread read on readings five minutes apart, which sees noise that carries from one minute to the
    /// next (task b86's lesson: the steps between minutes miss it).
    static func turnNoise(_ readings: [(time: Date, ppm: Double)]) -> Double {
        max(AirExchangeBins.minuteNoisePPM(readings.map(\.ppm)), AirExchangeBins.levelNoisePPM(readings))
    }

    /// The first sustained upturn after the level fell from `from`: once the running median has fallen
    /// `CO2AirRules.minimumSwingPPM` below its highest since `from` (a clear fall, as `CO2FallFinder` reads one), the
    /// median stays more than `turnNoiseMultiple` noises (`turnNoise`) above the lowest so far for `sustainedMinutes`.
    /// Gives the index of the last reading within one noise of the lowest before the upturn: where the rise began, so
    /// none of it is read as the fall. Nil when it never turned up, or never fell that far.
    static func firstUpturnAfterAFall(after from: Date, kept: [(time: Date, ppm: Double)], medians: [Double], noise: Double? = nil) -> Int? {
        let tail = kept.indices.filter { kept[$0].time >= from }
        guard let firstIndex = tail.first else { return nil }
        let unit = noise ?? turnNoise(tail.map { kept[$0] })
        let margin = turnNoiseMultiple * unit
        var top = -Double.infinity
        var lowest = Double.infinity
        var atBottom = firstIndex
        var fell = false
        var above = 0
        for index in tail {
            let median = medians[index]
            // Before the fall is clear, a new top starts it again from there (CO2 may still be rising as people leave).
            if !fell, median > top {
                top = median
                lowest = median
                atBottom = index
                above = 0
                continue
            }
            if median <= lowest { lowest = median }
            if top - lowest >= CO2AirRules.minimumSwingPPM { fell = true }
            if median <= lowest + margin {
                atBottom = index
                above = 0
                continue
            }
            above += 1
            if fell, isSustained(kept, from: atBottom, to: index, readings: above) {
                var began = index
                while began > firstIndex && medians[began] > lowest + unit { began -= 1 }
                return began
            }
        }
        return nil
    }

    /// The first sustained downturn from `start`: the median stays more than `turnNoiseMultiple` x `noise` below the
    /// highest since `start` for `sustainedMinutes`. Gives the index of the last reading within one noise of the
    /// highest before it (where the fall began). Nil when it never turned down.
    static func firstDownturn(from start: Int, kept: [(time: Date, ppm: Double)], medians: [Double], noise: Double) -> Int? {
        guard start < kept.count else { return nil }
        let margin = turnNoiseMultiple * noise
        var highest = -Double.infinity
        var atTop = start
        var below = 0
        for index in start..<kept.count {
            let median = medians[index]
            if median >= highest { highest = median }
            if median >= highest - margin {
                atTop = index
                below = 0
                continue
            }
            below += 1
            if isSustained(kept, from: atTop, to: index, readings: below) {
                var began = index
                while began > start && medians[began] < highest - noise { began -= 1 }
                return began
            }
        }
        return nil
    }

    /// The level of the settled stretch ending at `end` and its minute noise: the readings of the `settledMinutes`
    /// before it span all but `settledSlackMinutes` of them, hold at least one reading in two minutes, and their
    /// running medians lie within `noiseMultiple` minute-noises of each other. Nil when it isn't settled.
    static func settledLevel(endingAt end: Int, kept: [(time: Date, ppm: Double)], medians: [Double]) -> (level: Double, noise: Double)? {
        let endTime = kept[end].time
        let from = endTime.addingTimeInterval(-settledMinutes * 60)
        var first = end
        while first > 0 && kept[first - 1].time >= from { first -= 1 }
        let span = endTime.timeIntervalSince(kept[first].time)
        let count = end - first + 1
        guard span >= (settledMinutes - settledSlackMinutes) * 60, Double(count) >= settledShareOfMinutes * settledMinutes else { return nil }
        let window = Array(medians[first...end])
        guard let high = window.max(), let low = window.min() else { return nil }
        let noise = AirExchangeBins.minuteNoisePPM(kept[first...end].map(\.ppm))
        guard high - low <= noiseMultiple * noise else { return nil }
        return (AirExchangeBins.median(window), noise)
    }

    /// The first sustained rise after a settled flat stretch: the median stays more than `noiseMultiple` of the flat
    /// stretch's minute-noises above its level for `sustainedMinutes`. Gives the index of the last reading at the
    /// level (where the rise started) and the flat stretch's noise. A level that falls away below the noise is no
    /// longer the start. Nil when no settled start is followed by a rise.
    static func firstRiseAfterASettledStart(kept: [(time: Date, ppm: Double)], medians: [Double], from start: Date, until end: Date?)
        -> (index: Int, noise: Double, settledEnd: Int)? {
        var settled: (level: Double, noise: Double)?
        var settledEnd = 0
        var atLevel = 0
        var above = 0
        for index in kept.indices where kept[index].time >= start {
            if let end, kept[index].time >= end { break }
            if let found = settledLevel(endingAt: index, kept: kept, medians: medians) {
                settled = found
                settledEnd = index
                atLevel = index
                above = 0
                continue
            }
            guard let level = settled else { continue }
            let margin = noiseMultiple * level.noise
            if medians[index] > level.level + margin {
                above += 1
                if isSustained(kept, from: atLevel, to: index, readings: above) { return (atLevel, level.noise, settledEnd) }
            } else if medians[index] < level.level - margin {
                settled = nil
                above = 0
            } else {
                atLevel = index
                above = 0
            }
        }
        return nil
    }

    /// The settled stretch that ends at `end`, as far back as every `settledMinutes` inside it stays settled, up to
    /// `longestSettledMinutes`: the index of its first reading. Nil when the stretch ending at `end` isn't settled.
    static func settledStart(endingAt end: Int, kept: [(time: Date, ppm: Double)], medians: [Double]) -> Int? {
        guard settledLevel(endingAt: end, kept: kept, medians: medians) != nil else { return nil }
        let earliest = kept[end].time.addingTimeInterval(-longestSettledMinutes * 60)
        let reach = kept[end].time.addingTimeInterval(-settledMinutes * 60)
        var first = end
        while first > 0 && kept[first - 1].time >= reach { first -= 1 }
        // Each earlier window end that is settled moves the start back by its own first reading.
        var windowEnd = end
        while windowEnd > 0 {
            let candidate = windowEnd - 1
            let windowStart = kept[candidate].time.addingTimeInterval(-settledMinutes * 60)
            guard windowStart >= earliest, kept[end].time.timeIntervalSince(kept[candidate].time) <= longestSettledMinutes * 60,
                  settledLevel(endingAt: candidate, kept: kept, medians: medians) != nil else { break }
            windowEnd = candidate
            while first > 0 && kept[first - 1].time >= windowStart { first -= 1 }
        }
        return first
    }

    /// The flat start's drift is read over up to an hour of it (judgment): longer reads the drift better, and over
    /// longer than that the incoming air needn't drift in a straight line.
    static let longestSettledMinutes = 60.0

    /// Sustained: at least `sustainedMinutes` from the last reading at the level to `index`, and `sustainedReadings`
    /// readings past it.
    static func isSustained(_ kept: [(time: Date, ppm: Double)], from level: Int, to index: Int, readings: Int) -> Bool {
        readings >= sustainedReadings && kept[index].time.timeIntervalSince(kept[level].time) >= sustainedMinutes * 60
    }
}
