import XCTest
@testable import IndoorAirMapperCore

/// The cross-check: the whole stretch, people and all, with the start and the background free and the
/// breathing from Persily's rates. Made-up curves only.
final class TransientMassBalanceFitTests: XCTestCase {
    /// Two people for three hours, then nobody for three, in a 35 m3 room, from the mass balance minute by minute.
    private func occupiedThenEmpty(background: Double, rate: Double, start: Double, seed: UInt64) -> [AirExchangeReading] {
        let volume = 35.0
        let generation = PersilyGeneration.adultAtHome
        let source = 2 * generation * 3.6e6 / volume
        var synthetic = AirExchangeSyntheticReadings(seed: seed)
        return synthetic.readings(minutes: 360) { minute in
            let hours = minute / 60
            let level = background + source / rate
            if hours <= 3 { return level + (start - level) * exp(-rate * hours) }
            let atThree = level + (start - level) * exp(-rate * 3)
            return background + (atThree - background) * exp(-rate * (hours - 3))
        }
    }

    func testTheRatesAreNIST() {
        XCTAssertEqual(PersilyGeneration.manAtRest, 0.0041)
        XCTAssertEqual(PersilyGeneration.womanAtRest, 0.0032)
        XCTAssertEqual(PersilyGeneration.manLightActivity, 0.0053)
        XCTAssertEqual(PersilyGeneration.womanLightActivity, 0.0042)
        XCTAssertEqual(PersilyGeneration.adultAtHome, 0.00365, accuracy: 1e-9)
        XCTAssertEqual(PersilyGeneration.adultRange, 0.0032...0.0053)
    }

    func testItFindsTheRateInAClosedHouseAndOutdoors() throws {
        for (background, rate, start) in [(880.0, 0.5, 950.0), (420.0, 0.5, 450.0), (880.0, 1.5, 1_000.0)] {
            for seed in 1...3 as ClosedRange<UInt64> {
                let readings = occupiedThenEmpty(background: background, rate: rate, start: start, seed: seed)
                let fit = try XCTUnwrap(TransientMassBalanceFit.fit(
                    readings: readings, occupancy: [(from: AirExchangeSyntheticReadings.origin, people: 2),
                                                    (from: AirExchangeSyntheticReadings.origin.addingTimeInterval(3 * 3600), people: 0)],
                    volumeCubicMeters: 35, perPersonRange: PersilyGeneration.adultAtHome...PersilyGeneration.adultAtHome))
                XCTAssertEqual(fit.ratePerHour, rate, accuracy: rate * 0.1, "\(background) \(rate) seed \(seed)")
                XCTAssertEqual(fit.backgroundPPM, background, accuracy: 30, "\(background) \(rate) seed \(seed)")
                XCTAssertEqual(fit.litersPerSecond, fit.ratePerHour * 35 / 3.6, accuracy: 1e-9)
            }
        }
    }

    /// With the breathing free inside the adult range, the rate and the breathing both come back.
    func testTheBreathingCanBeFittedToo() throws {
        let readings = occupiedThenEmpty(background: 880, rate: 0.5, start: 950, seed: 4)
        let fit = try XCTUnwrap(TransientMassBalanceFit.fit(
            readings: readings, occupancy: [(from: AirExchangeSyntheticReadings.origin, people: 2),
                                            (from: AirExchangeSyntheticReadings.origin.addingTimeInterval(3 * 3600), people: 0)],
            volumeCubicMeters: 35))
        XCTAssertEqual(fit.ratePerHour, 0.5, accuracy: 0.05)
        XCTAssertEqual(fit.perPersonLitersPerSecond, PersilyGeneration.adultAtHome, accuracy: 0.0006)
        XCTAssertFalse(fit.breathingOnBound)
        XCTAssertGreaterThan(fit.rSquared, 0.99)
    }

    func testNoRoomSizeNoFit() {
        let readings = occupiedThenEmpty(background: 880, rate: 0.5, start: 950, seed: 1)
        XCTAssertNil(TransientMassBalanceFit.fit(readings: readings, occupancy: [(from: AirExchangeSyntheticReadings.origin, people: 2)],
                                                 volumeCubicMeters: 0))
    }
}
