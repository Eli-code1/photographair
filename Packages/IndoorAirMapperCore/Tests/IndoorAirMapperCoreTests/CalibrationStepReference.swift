import Foundation
@testable import IndoorAirMapperCore

/// Task b93: build 84's calibration-step rule, word for word, as the reference the new rule is measured against (real
/// steps found at least as often as it found them). It compared the medians of up to 10 readings on each side, so on a
/// steep smooth curve the curve itself read as a step.
enum CalibrationStepReference {
    static let stepSideReadings = 10
    static let stepMinimumSideReadings = 5
    static let stepShareAtOnce = 0.7
    static let stepFlatShare = 0.5
    static let stepTemperatureCelsius = 1.0

    static func calibrationSteps(_ readings: [AirExchangeReading], intervalSeconds: Double = 60) -> [AirExchangeSetAside] {
        let kept = readings.compactMap { reading in reading.ppm.map { (time: reading.time, ppm: $0, celsius: reading.temperatureCelsius) } }
        let reach = Double(stepSideReadings) * intervalSeconds * 1.5
        func spread(_ values: [Double]) -> Double {
            let middle = AirExchangeBins.median(values)
            return 1.4826 * AirExchangeBins.median(values.map { abs($0 - middle) })
        }
        var found: [AirExchangeSetAside] = []
        var index = 1
        while index < kept.count {
            defer { index += 1 }
            guard kept[index].time.timeIntervalSince(kept[index - 1].time) <= 1.5 * intervalSeconds else { continue }
            let now: Date = kept[index].time
            let before: [(time: Date, ppm: Double, celsius: Double?)] = kept[max(index - stepSideReadings, 0)..<index].filter { now.timeIntervalSince($0.time) <= reach }
            let after: [(time: Date, ppm: Double, celsius: Double?)] = kept[index..<min(index + stepSideReadings, kept.count)].filter { $0.time.timeIntervalSince(now) <= reach }
            guard before.count >= stepMinimumSideReadings, after.count >= stepMinimumSideReadings else { continue }
            let beforeLevel = AirExchangeBins.median(before.map(\.ppm))
            let afterLevel = AirExchangeBins.median(after.map(\.ppm))
            let shift = afterLevel - beforeLevel
            guard abs(shift) > CO2AirRules.sensorErrorPPM(atAverage: beforeLevel) else { continue }
            let here: Double = kept[index].ppm
            let last: Double = kept[index - 1].ppm
            guard abs(here - afterLevel) < abs(here - beforeLevel), abs(last - beforeLevel) < abs(last - afterLevel) else { continue }
            let justBefore: Double = AirExchangeBins.median(before.suffix(3).map(\.ppm))
            let justAfter: Double = AirExchangeBins.median(after.prefix(3).map(\.ppm))
            let atOnce: Double = justAfter - justBefore
            let size: Double = abs(shift)
            guard atOnce * shift > 0, abs(atOnce) >= stepShareAtOnce * size else { continue }
            guard spread(before.map(\.ppm)) <= stepFlatShare * size, spread(after.map(\.ppm)) <= stepFlatShare * size else { continue }
            let beforeCelsius: [Double] = before.compactMap(\.celsius)
            let afterCelsius: [Double] = after.compactMap(\.celsius)
            if !beforeCelsius.isEmpty && !afterCelsius.isEmpty {
                let warmed: Double = AirExchangeBins.median(afterCelsius) - AirExchangeBins.median(beforeCelsius)
                if abs(warmed) >= stepTemperatureCelsius { continue }
            }
            found.append(AirExchangeSetAside(start: kept[index - 1].time, end: kept[index].time, reason: .calibrationStep))
            index += stepSideReadings - 1
        }
        return found
    }
}
