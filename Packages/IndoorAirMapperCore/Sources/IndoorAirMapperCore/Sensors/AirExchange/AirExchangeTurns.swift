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

    // MARK: The upturn after a fall (fix round 1, the review's I2)

    /// The upturn is read on the mean of the last 10 minutes of readings, not one reading's median: a return that
    /// climbs a ppm a minute stands out of a mean long before it stands out of single readings (judgment, from the
    /// fix round's port of the rule; the brief's 60 ppm return is found in 95 to 100 of 100 made-up readings).
    static let upturnMeanMinutes = 10.0
    /// The mean's noise is read at the bottom of the fall only, over the 90 minutes up to the last reading at the
    /// bottom: the fall itself never counts as noise (the review's I2: read over the whole fall, a steep fall's own
    /// curve read as 30 ppm of noise where the sensor gave 13).
    static let bottomNoiseMinutes = 90.0
    /// The bottom's level: the median of the 10-minute means over the last 30 minutes at the bottom, or, when the
    /// curve is still falling, the lowest of the last hour plus 1.5 noises, whichever is lower. The lowest alone sits
    /// one to two noises under a flat bottom by chance, and more the longer the bottom lasts (judgment).
    static let bottomMedianMinutes = 30.0
    static let bottomLowestMinutes = 60.0
    static let bottomLowestAllowanceInNoises = 1.5
    /// "Above the noise": four and a half noises of the 10-minute mean above the bottom's level (judgment, from the fix
    /// round's port: with four, long flat bottoms were cut 10 to 40 percent of the time; with four and a half, never
    /// before three time constants of the fall, while a 60 ppm return is still found 97 to 100 times in 100).
    static let upturnNoiseMultiple = 4.5
    /// Where the rise began: the last mean within half a noise of the bottom's level, less the mean's whole 10 minutes,
    /// or the lowest mean of the half hour before (less 5 minutes) when that is earlier. A mean over the last 10
    /// minutes has seen the rise for up to 10 of them before it shows, and a few minutes of rise left in a fall cost
    /// far more than a few minutes of bottom left out (judgment).
    static let upturnDatingBandInNoises = 0.5

    /// The means of the last `upturnMeanMinutes` of readings, one at each reading; nil until that much has been read.
    static func trailingMeans(_ kept: [(time: Date, ppm: Double)], from first: Int) -> [Double?] {
        var means = [Double?](repeating: nil, count: kept.count)
        guard first < kept.count else { return means }
        var low = first
        var sum = 0.0
        for index in first..<kept.count {
            sum += kept[index].ppm
            while kept[index].time.timeIntervalSince(kept[low].time) >= upturnMeanMinutes * 60 {
                sum -= kept[low].ppm
                low += 1
            }
            guard kept[index].time.timeIntervalSince(kept[first].time) >= (upturnMeanMinutes - 1) * 60 else { continue }
            means[index] = sum / Double(index - low + 1)
        }
        return means
    }

    /// The noise of a series, robustly, from its second differences `lagMinutes` apart (x(t + 2 lag) - 2 x(t + lag) +
    /// x(t), over the square root of six): a straight slope and most of a gentle curve cancel. Nil with fewer than
    /// `AirExchangeBins.minimumPairsPerLag` of them.
    static func secondDifferenceNoise(_ series: [(time: Date, value: Double)], lagMinutes: Double) -> Double? {
        let lag = lagMinutes * 60
        var differences: [Double] = []
        var middle = 0, far = 0
        for index in series.indices {
            middle = max(middle, index + 1)
            while middle < series.count && series[middle].time.timeIntervalSince(series[index].time) < lag - 20 { middle += 1 }
            guard middle < series.count, series[middle].time.timeIntervalSince(series[index].time) <= lag + 20 else { continue }
            far = max(far, middle + 1)
            while far < series.count && series[far].time.timeIntervalSince(series[index].time) < 2 * lag - 20 { far += 1 }
            guard far < series.count, series[far].time.timeIntervalSince(series[index].time) <= 2 * lag + 20 else { continue }
            differences.append(series[far].value - 2 * series[middle].value + series[index].value)
        }
        guard differences.count >= AirExchangeBins.minimumPairsPerLag else { return nil }
        let center = AirExchangeBins.median(differences)
        return 1.4826 * AirExchangeBins.median(differences.map { abs($0 - center) }) / 6.0.squareRoot()
    }

    /// The first sustained upturn after the level fell from `from`: once the running median has fallen
    /// `CO2AirRules.minimumSwingPPM` below its highest since `from` (a clear fall, as `CO2FallFinder` reads one), the
    /// 10-minute mean stays more than `upturnNoiseMultiple` of its noises (read at the bottom only) above the bottom's
    /// level for `sustainedMinutes`. Gives the index of the reading where the rise began, so none of it is read as the
    /// fall. Nil when it never turned up, or never fell that far.
    static func firstUpturnAfterAFall(after from: Date, kept: [(time: Date, ppm: Double)], medians: [Double]) -> Int? {
        guard let firstIndex = kept.firstIndex(where: { $0.time >= from }) else { return nil }
        let means = trailingMeans(kept, from: firstIndex)
        var noiseAt: [Int: Double] = [:]
        func noise(at bottom: Int) -> Double {
            if let known = noiseAt[bottom] { return known }
            let reach = kept[bottom].time.addingTimeInterval(-bottomNoiseMinutes * 60)
            var series: [(time: Date, value: Double)] = []
            var readings: [(time: Date, ppm: Double)] = []
            var start = bottom
            while start > firstIndex && kept[start - 1].time >= reach { start -= 1 }
            for index in start...bottom {
                readings.append(kept[index])
                if let mean = means[index] { series.append((kept[index].time, mean)) }
            }
            let floor = AirExchangeBins.noiseFloorPPM / upturnMeanMinutes.squareRoot()
            // Too little bottom to read the mean's noise: the readings' own noise, as if independent.
            let found = secondDifferenceNoise(series, lagMinutes: upturnMeanMinutes) ?? turnNoise(readings) / upturnMeanMinutes.squareRoot()
            noiseAt[bottom] = max(found, floor)
            return noiseAt[bottom] ?? floor
        }
        func level(at bottom: Int, noise unit: Double) -> Double? {
            let now = kept[bottom].time
            var recent: [Double] = []
            var lowest = Double.infinity
            var index = bottom
            // Back from the bottom only as far as the longer of the two looks: a long reading costs no more per minute.
            while index >= firstIndex, now.timeIntervalSince(kept[index].time) <= max(bottomMedianMinutes, bottomLowestMinutes) * 60 {
                if let mean = means[index] {
                    let age = now.timeIntervalSince(kept[index].time)
                    if age <= bottomMedianMinutes * 60 { recent.append(mean) }
                    if age <= bottomLowestMinutes * 60 { lowest = min(lowest, mean) }
                }
                index -= 1
            }
            guard !recent.isEmpty, lowest.isFinite else { return nil }
            return min(AirExchangeBins.median(recent), lowest + bottomLowestAllowanceInNoises * unit)
        }
        var top = -Double.infinity
        var fell = false
        var atBottom = firstIndex
        var above = 0
        for index in firstIndex..<kept.count {
            let median = medians[index]
            // Before the fall is clear, a new top starts it again from there (CO2 may still be rising as people leave).
            if !fell {
                top = max(top, median)
                if top - median >= CO2AirRules.minimumSwingPPM { fell = true }
                atBottom = index
                continue
            }
            let unit = noise(at: atBottom)
            guard let mean = means[index], let bottomLevel = level(at: atBottom, noise: unit), mean > bottomLevel + upturnNoiseMultiple * unit else {
                atBottom = index
                above = 0
                continue
            }
            above += 1
            if isSustained(kept, from: atBottom, to: index, readings: above) {
                var began = index
                while began > firstIndex, let earlier = means[began], earlier > bottomLevel + upturnDatingBandInNoises * unit { began -= 1 }
                let lagged = kept[began].time.addingTimeInterval(-upturnMeanMinutes * 60)
                while began > firstIndex && kept[began].time > lagged { began -= 1 }
                // Or earlier: the rise began no later than the lowest 10-minute mean of the half hour before it showed
                // (less half the mean's minutes, where that mean sits).
                let lookFrom = kept[atBottom].time.addingTimeInterval(-bottomMedianMinutes * 60)
                var lowestAt: Int?
                for candidate in firstIndex...index where kept[candidate].time >= lookFrom {
                    guard let value = means[candidate] else { continue }
                    if lowestAt.flatMap({ means[$0] }).map({ value < $0 }) ?? true { lowestAt = candidate }
                }
                if let lowestAt {
                    var atLowest = lowestAt
                    let middle = kept[lowestAt].time.addingTimeInterval(-upturnMeanMinutes / 2 * 60)
                    while atLowest > firstIndex && kept[atLowest].time > middle { atLowest -= 1 }
                    began = min(began, atLowest)
                }
                return began
            }
        }
        return nil
    }

    /// Build 84's rule, kept beside the upturn so the fall ends at whichever comes first (the review's I2: the new
    /// rule can only end a fall earlier, never later): once the running median has fallen
    /// `CO2AirRules.minimumSwingPPM` below its highest since `from`, a rise of that swing above the lowest, reached
    /// over at least `CO2AirRules.swingMedianReadings` readings after it left the bottom (within
    /// `CO2FallFinder.levelWobblePPM`). Gives where it left the bottom.
    static func clearRiseAfterAFall(after from: Date, kept: [(time: Date, ppm: Double)], medians: [Double]) -> Int? {
        var top = -Double.infinity
        var lowest = Double.infinity
        var leftBottom: Int?
        var fell = false
        for index in kept.indices where kept[index].time >= from {
            let median = medians[index]
            if !fell, median > top {
                top = median
                lowest = median
                leftBottom = index
                continue
            }
            if median <= lowest {
                lowest = median
                leftBottom = index
            } else if median <= lowest + CO2FallFinder.levelWobblePPM {
                leftBottom = index
            }
            if top - lowest >= CO2AirRules.minimumSwingPPM { fell = true }
            if fell, median - lowest >= CO2AirRules.minimumSwingPPM, let leftBottom, index - leftBottom >= CO2AirRules.swingMedianReadings {
                return leftBottom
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
                if isSustained(kept, from: atLevel, to: index, readings: above) {
                    // Fix round 1 (M1): dated back to the last reading within one noise of the flat level, as the turns
                    // after a fall and a rise are.
                    var began = index
                    while began > settledEnd && medians[began] > level.level + level.noise { began -= 1 }
                    return (began, level.noise, min(settledEnd, began))
                }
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
