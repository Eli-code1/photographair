import XCTest
@testable import IndoorAirMapperCore

/// A number the data can't support stays off the screen. Every curve here is made up from known numbers,
/// with no measured room in it. The margin was written down in docs/CAIMIRA.md before any of these ran.
final class CO2AirPinnedDownTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let sensor = "Aranet4 12345"
    /// The spread of the made up noise in ppm: none but rounding, low, and high.
    private let noises: [Double] = [0, 3, 20]

    private func session() -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "")
    }

    private func date(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3600) }

    /// Readings each minute. `air` has one value per stretch between `airTimes`.
    private func minutes(count: Int, first: Double, volume: Double, people: [(Double, Int)], exhalation: Double,
                         air: [Double], airTimes: [Double] = [], noise: Double = 0, seed: UInt64 = 1,
                         edit: ((inout [Double]) -> Void)? = nil) throws -> [CO2SessionMinute] {
        let end = Double(count - 1) / 60
        let times = (0..<count).map { Double($0) / 60 }
        let occupancy = try Caimira.IntPiecewiseConstant(transitionTimes: people.map(\.0) + [end], values: people.map(\.1))
        let model = try Caimira.CO2DataModel(volume: volume, occupancy: occupancy, ventilationTransitionTimes: [0] + airTimes + [end],
                                             times: times, concentrations: times.map { _ in 0 }, startConcentration: first)
        var curve = model.predicted(exhalationRate: exhalation, airChanges: air)
        var generator = Caimira.SeededGenerator(seed: seed)
        for index in curve.indices.dropFirst() where noise > 0 {
            // Box and Muller: a normal spread from two even draws.
            let a = Double.random(in: Double.leastNonzeroMagnitude..<1, using: &generator)
            let b = Double.random(in: 0..<1, using: &generator)
            curve[index] += noise * (-2 * log(a)).squareRoot() * cos(2 * .pi * b)
        }
        edit?(&curve)
        return curve.enumerated().map { index, ppm in
            let time = start.addingTimeInterval(Double(index) * 60)
            return CO2SessionMinute(index: index, start: time, reading: CO2Reading(time: time, co2PPM: Int(ppm.rounded()), temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .live), flags: [])
        }
    }

    private func estimate(_ readings: [CO2SessionMinute], people: [(Double, Int)], airTimes: [Double] = [], volume: Double) throws -> CO2SessionAir.Estimate {
        let air = CO2SessionAir(peopleChanges: people.map { .init(at: date($0.0), people: $0.1) }, airChangedAt: airTimes.map(date))
        return try CO2AirRules.estimate(session: session(), minutes: readings, air: air, volumeCubicMeters: volume)
    }

    private func assertRefused(_ readings: [CO2SessionMinute], people: [(Double, Int)], volume: Double, _ label: String, line: UInt = #line) {
        XCTAssertThrowsError(try estimate(readings, people: people, volume: volume), label, line: line) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .tooLittleChange, label, line: line)
        }
    }

    // MARK: The margin

    /// 30 ppm plus 3 percent, the sensor's stated error, at the readings' average.
    func testTheMarginIsTheSensorsStatedError() {
        XCTAssertEqual(CO2AirRules.sensorErrorPPM(atAverage: 0), 30, accuracy: 1e-9)
        XCTAssertEqual(CO2AirRules.sensorErrorPPM(atAverage: 1000), 60, accuracy: 1e-9)
    }

    /// Noise adds in squares: two curves 40 apart under noise of 30 give misfits of 50 and 30.
    func testTheGapBetweenTwoMisfitsIsTheDistanceBetweenTheirCurves() {
        XCTAssertEqual(CO2AirRules.gapPPM(held: 50, best: 30), 40, accuracy: 1e-9)
        XCTAssertEqual(CO2AirRules.gapPPM(held: 20, best: 30), 0, "A search that found better isn't a gap")
    }

    // MARK: The swing

    func testOneOddReadingIsNotASwing() {
        var series = [Double](repeating: 700, count: 30)
        series[12] = 500
        XCTAssertEqual(CO2AirRules.swingPPM(series), 0, accuracy: 1e-9)
    }

    func testARealMoveIsAllStillThereInTheSwing() {
        let series = (0..<60).map { 500 + Double($0) * 10 }
        XCTAssertEqual(CO2AirRules.swingPPM(series), 590, accuracy: 20)
    }

    func testAFlatReadingWithOneDipIsRefused() throws {
        for noise in noises {
            let people = [(0.0, 2)]
            let readings = try minutes(count: 120, first: 790, volume: 60, people: people, exhalation: 0.5, air: [2], noise: noise) { $0[50] -= 200 }
            assertRefused(readings, people: people, volume: 60, "noise \(noise)")
        }
    }

    // MARK: Refused

    /// The finding: one person, 48 minutes, a mostly steady rise, one dip. The fit gave its starting guess of 1.
    func testASteadyRiseWithOneDipIsRefused() throws {
        for noise in noises {
            let people = [(0.0, 1)]
            let readings = try minutes(count: 48, first: 600, volume: 40, people: people, exhalation: 0.5, air: [0.7], noise: noise) { $0[30] -= 150 }
            assertRefused(readings, people: people, volume: 40, "noise \(noise)")
        }
    }

    func testASteadyRiseWithTheSamePeopleIsRefused() throws {
        for noise in noises {
            for seed: UInt64 in [1, 2, 3] {
                for truth in [0.3, 1.0] {
                    let people = [(0.0, 3)]
                    let readings = try minutes(count: 60, first: 600, volume: 75, people: people, exhalation: 0.5, air: [truth], noise: noise, seed: seed)
                    assertRefused(readings, people: people, volume: 75, "air \(truth) noise \(noise) seed \(seed)")
                }
            }
        }
    }

    func testAFlatReadingIsRefused() throws {
        for noise in noises {
            let people = [(0.0, 2)]
            let readings = try minutes(count: 120, first: 790, volume: 60, people: people, exhalation: 0.5, air: [2], noise: noise)
            assertRefused(readings, people: people, volume: 60, "noise \(noise)")
        }
    }

    // MARK: Found

    func testARiseThenPeopleLeavingRecoversTheTruth() throws {
        for noise in noises {
            for seed: UInt64 in [1, 2, 3] {
                let people = [(0.0, 4), (1.5, 0)]
                let readings = try minutes(count: 180, first: 600, volume: 75, people: people, exhalation: 0.6, air: [1.5], noise: noise, seed: seed)
                let found = try estimate(readings, people: people, volume: 75)
                XCTAssertTrue(found.fitsTheReadings, "noise \(noise) seed \(seed)")
                XCTAssertEqual(found.airChangesPerHour[0], 1.5, accuracy: 0.05 + noise * 0.005, "noise \(noise) seed \(seed)")
                XCTAssertEqual(found.exhalationRate, 0.6, accuracy: 0.03 + noise * 0.002, "noise \(noise) seed \(seed)")
            }
        }
    }

    func testAWindowOpeningAtAMarkedTimeRecoversBothValues() throws {
        for noise in noises {
            for seed: UInt64 in [1, 2, 3] {
                let people = [(0.0, 10)]
                let readings = try minutes(count: 240, first: 800, volume: 100, people: people, exhalation: 0.6, air: [1, 4], airTimes: [2], noise: noise, seed: seed)
                let found = try estimate(readings, people: people, airTimes: [2], volume: 100)
                XCTAssertTrue(found.fitsTheReadings, "noise \(noise) seed \(seed)")
                XCTAssertEqual(found.airChangesPerHour[0], 1, accuracy: 0.05 + noise * 0.005, "noise \(noise) seed \(seed)")
                XCTAssertEqual(found.airChangesPerHour[1], 4, accuracy: 0.2 + noise * 0.02, "noise \(noise) seed \(seed)")
            }
        }
    }

    /// A long fall is what the fit needs, and one odd reading doesn't take it away.
    func testOneDipDoesNotCostAReadingWithADecay() throws {
        let people = [(0.0, 4), (1.5, 0)]
        let readings = try minutes(count: 180, first: 600, volume: 75, people: people, exhalation: 0.6, air: [1.5]) { $0[70] -= 150 }
        XCTAssertEqual(try estimate(readings, people: people, volume: 75).airChangesPerHour[0], 1.5, accuracy: 0.1)
    }

    /// A fit that doesn't match has no number to doubt, and keeps its own words.
    func testAFitThatDoesNotMatchIsNotCalledALittleChange() throws {
        let readings = try minutes(count: 60, first: 600, volume: 75, people: [(0, 3)], exhalation: 0.6, air: [0.5])
        XCTAssertFalse(try estimate(readings, people: [(0, 300)], volume: 75).fitsTheReadings)
    }

    // MARK: The UI tests' stub

    /// The curve the moving reading's UI test works out, cut as the page cuts it, including a log downloaded a
    /// little after the stop, which a fast clock makes minutes.
    func testTheStubsMovingCurveIsFoundWithThePeopleLeaving() throws {
        XCTAssertEqual(try XCTUnwrap(DemoClassroom.make().geometry.dimensions?.volumeCubicMeters), CO2MovingTestCurve.volumeCubicMeters, accuracy: 0.01)
        let curve = CO2MovingTestCurve.logPPM
        for late in [0, 1, 3] {
            let stop = start.addingTimeInterval(52 * 60)
            let download = stop.addingTimeInterval(Double(late) * 60)
            let log = curve.indices.map { index in
                CO2Reading(time: download.addingTimeInterval(Double((index - curve.count) * 60)), co2PPM: Int(curve[index].rounded()), temperatureCelsius: 21.5, humidityPercent: 45, pressureHPa: 1010.2, sensorID: sensor, source: .history)
            }
            let kept = CO2SessionRules.minutes(start: start, stop: stop, sensorID: sensor, readings: log)
            XCTAssertEqual(CO2SessionQuality(kept).flagged, 0, "late \(late)")
            let left = stop.addingTimeInterval(-Double(CO2MovingTestCurve.minutesAfterPeopleLeave) * 60)
            let air = CO2SessionAir(peopleChanges: [.init(at: start, people: CO2MovingTestCurve.people), .init(at: left, people: 0)])
            let found = try CO2AirRules.estimate(session: session(), minutes: kept, air: air, volumeCubicMeters: CO2MovingTestCurve.volumeCubicMeters)
            XCTAssertTrue(found.fitsTheReadings, "late \(late)")
            // A late log moves the curve against the marked time, so the number moves too. The UI test only needs one.
            if late == 0 { XCTAssertEqual(found.airChangesPerHour[0], CO2MovingTestCurve.airChangesPerHour, accuracy: 0.1) }
        }
    }
}
