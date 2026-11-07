import Foundation
@testable import IndoorAirMapperCore

/// Made-up sensor logs from the one-room mass balance, with noise like an Aranet4: plus or minus 10 ppm plus
/// 3 percent of the reading as the band nearly every reading falls in (three standard deviations, so 12 ppm
/// at 880 ppm, in line with the 10 to 15 ppm minute-to-minute noise the research report gives for an Aranet4),
/// rounded to whole ppm, one reading a minute, and a few single minutes missing. `bandInDeviations` 2 gives a
/// harsher sensor for a check. No real room's readings are in here.
struct AirExchangeSyntheticReadings {
    static let origin = Date(timeIntervalSince1970: 1_793_000_000)

    private var generator: Caimira.SeededGenerator
    private let bandInDeviations: Double
    /// How much of one minute's noise carries into the next (an AR(1)); 0 is independent minutes.
    private let correlation: Double
    private var carried = 0.0

    init(seed: UInt64, bandInDeviations: Double = 3, correlation: Double = 0) {
        generator = Caimira.SeededGenerator(seed: seed)
        self.bandInDeviations = bandInDeviations
        self.correlation = correlation
    }

    /// A normal number, by Box and Muller.
    mutating func gaussian() -> Double {
        let first = max(generator.uniform(), 1e-12)
        let second = generator.uniform()
        return (-2 * Foundation.log(first)).squareRoot() * Foundation.cos(2 * Double.pi * second)
    }

    /// One reading as the sensor would give it.
    mutating func noisy(_ clean: Double) -> Double {
        let deviation = (10 + 0.03 * clean) / bandInDeviations
        carried = correlation * carried + (1 - correlation * correlation).squareRoot() * gaussian()
        return (clean + deviation * carried).rounded()
    }

    /// `minutes` readings from `start`, one a minute, from the clean curve and temperature (minute number in).
    /// `missing` single minutes drop out at random (never the first or last); `missingStretches` drop out whole.
    mutating func readings(minutes: Int, start: Date = origin, missing: Int = 3, missingStretches: [ClosedRange<Int>] = [],
                           clean: (Double) -> Double, temperature: (Double) -> Double = { _ in 20 }) -> [AirExchangeReading] {
        var dropped = Set<Int>()
        if minutes > 2 {
            while dropped.count < min(missing, minutes - 2) {
                dropped.insert(1 + Int(generator.uniform() * Double(minutes - 2)))
            }
        }
        return (0..<minutes).map { minute in
            let time = start.addingTimeInterval(Double(minute) * 60)
            let gone = dropped.contains(minute) || missingStretches.contains { $0.contains(minute) }
            let ppm = noisy(clean(Double(minute)))
            let celsius = (temperature(Double(minute)) + 0.05 * gaussian()) * 20
            return AirExchangeReading(time: time, ppm: gone ? nil : ppm, temperatureCelsius: gone ? nil : celsius.rounded() / 20)
        }
    }

    /// A fall after everyone left: `background` plus an excess that shrinks at `rate` per hour.
    static func fall(background: Double, rate: Double, excess: Double) -> (Double) -> Double {
        { minute in background + excess * Foundation.exp(-rate * minute / 60) }
    }
}
