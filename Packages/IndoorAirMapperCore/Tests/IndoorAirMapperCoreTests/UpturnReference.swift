import XCTest
@testable import IndoorAirMapperCore

/// Fix round 2 (the re-review's R5): the upturn is worked out with its noise and level carried along the readings
/// instead of rebuilt at each one. This is the fix round 1 code, word for word, as the reference the faster one must
/// match on every cut.
enum UpturnReference {
    static func reference(after from: Date, kept: [(time: Date, ppm: Double)], medians: [Double]) -> Int? {
        guard let firstIndex = kept.firstIndex(where: { $0.time >= from }) else { return nil }
        let means = AirExchangeTurns.trailingMeans(kept, from: firstIndex)
        var noiseAt: [Int: Double] = [:]
        func noise(at bottom: Int) -> Double {
            if let known = noiseAt[bottom] { return known }
            let reach = kept[bottom].time.addingTimeInterval(-AirExchangeTurns.bottomNoiseMinutes * 60)
            var series: [(time: Date, value: Double)] = []
            var readings: [(time: Date, ppm: Double)] = []
            var start = bottom
            while start > firstIndex && kept[start - 1].time >= reach { start -= 1 }
            for index in start...bottom {
                readings.append(kept[index])
                if let mean = means[index] { series.append((kept[index].time, mean)) }
            }
            let floor = AirExchangeBins.noiseFloorPPM / AirExchangeTurns.upturnMeanMinutes.squareRoot()
            // Too little bottom to read the mean's noise: the readings' own noise, as if independent.
            let found = AirExchangeTurns.secondDifferenceNoise(series, lagMinutes: AirExchangeTurns.upturnMeanMinutes) ?? AirExchangeTurns.turnNoise(readings) / AirExchangeTurns.upturnMeanMinutes.squareRoot()
            noiseAt[bottom] = max(found, floor)
            return noiseAt[bottom] ?? floor
        }
        func level(at bottom: Int, noise unit: Double) -> Double? {
            let now = kept[bottom].time
            var recent: [Double] = []
            var lowest = Double.infinity
            var index = bottom
            // Back from the bottom only as far as the longer of the two looks: a long reading costs no more per minute.
            while index >= firstIndex, now.timeIntervalSince(kept[index].time) <= max(AirExchangeTurns.bottomMedianMinutes, AirExchangeTurns.bottomLowestMinutes) * 60 {
                if let mean = means[index] {
                    let age = now.timeIntervalSince(kept[index].time)
                    if age <= AirExchangeTurns.bottomMedianMinutes * 60 { recent.append(mean) }
                    if age <= AirExchangeTurns.bottomLowestMinutes * 60 { lowest = min(lowest, mean) }
                }
                index -= 1
            }
            guard !recent.isEmpty, lowest.isFinite else { return nil }
            return min(AirExchangeBins.median(recent), lowest + AirExchangeTurns.bottomLowestAllowanceInNoises * unit)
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
            guard let mean = means[index], let bottomLevel = level(at: atBottom, noise: unit), mean > bottomLevel + AirExchangeTurns.upturnNoiseMultiple * unit else {
                atBottom = index
                above = 0
                continue
            }
            above += 1
            if AirExchangeTurns.isSustained(kept, from: atBottom, to: index, readings: above) {
                var began = index
                while began > firstIndex, let earlier = means[began], earlier > bottomLevel + AirExchangeTurns.upturnDatingBandInNoises * unit { began -= 1 }
                let lagged = kept[began].time.addingTimeInterval(-AirExchangeTurns.upturnMeanMinutes * 60)
                while began > firstIndex && kept[began].time > lagged { began -= 1 }
                // Or earlier: the rise began no later than the lowest 10-minute mean of the half hour before it showed
                // (less half the mean's minutes, where that mean sits).
                let lookFrom = kept[atBottom].time.addingTimeInterval(-AirExchangeTurns.bottomMedianMinutes * 60)
                var lowestAt: Int?
                for candidate in firstIndex...index where kept[candidate].time >= lookFrom {
                    guard let value = means[candidate] else { continue }
                    if lowestAt.flatMap({ means[$0] }).map({ value < $0 }) ?? true { lowestAt = candidate }
                }
                if let lowestAt {
                    var atLowest = lowestAt
                    let middle = kept[lowestAt].time.addingTimeInterval(-AirExchangeTurns.upturnMeanMinutes / 2 * 60)
                    while atLowest > firstIndex && kept[atLowest].time > middle { atLowest -= 1 }
                    began = min(began, atLowest)
                }
                return began
            }
        }
        return nil
    }
}
