import XCTest
@testable import IndoorAirMapperCore

/// The owner's request (2026-11-06): show that the free-background fit still works where a room airs out to
/// outdoor air, as CAiMIRA assumes, and that it works in a closed house where the CAiMIRA port can't. Every
/// reading here is made up from the mass balance with Aranet4-like noise (`AirExchangeSyntheticReadings`);
/// none comes from a real room. Each case prints a row for the report: truth, free fit, CAiMIRA port.
final class AirExchangeValidationTests: XCTestCase {
    private let origin = AirExchangeSyntheticReadings.origin
    private let bedroom = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 1, monitorNearPeople: false)

    private struct Case {
        var background: Double
        var rate: Double
        var result: AirExchangeResult
        var portRate: Double
    }

    /// The readings start where the settling skip ends (everyone left 30 minutes before the first one), at
    /// `excess` above the background, and run `timeConstants` of the true rate (at least 90 minutes).
    private func run(background: Double, rate: Double, excess: Double, timeConstants: Double, seed: UInt64,
                     gain: Double = 1, offset: Double = 0) throws -> Case {
        var synthetic = AirExchangeSyntheticReadings(seed: seed)
        let minutes = Int(max(90, timeConstants / rate * 60).rounded()) + 1
        let readings = synthetic.readings(minutes: minutes) { minute in
            gain * (background + excess * exp(-rate * minute / 60)) + offset
        }
        let result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin.addingTimeInterval(-30 * 60), emptyUntil: nil, room: bedroom)
        return Case(background: background, rate: rate, result: result, portRate: try portRate(readings, in: result.stretch))
    }

    /// The CAiMIRA port as the app runs it on a fall: nobody in the room, the start at the first reading, the
    /// background at 440.44 ppm, one air change for the whole stretch, on the same minutes.
    private func portRate(_ readings: [AirExchangeReading], in stretch: DateInterval?) throws -> Double {
        let stretch = try XCTUnwrap(stretch)
        let kept = readings.compactMap { reading in reading.ppm.map { (reading.time, $0) } }.filter { stretch.contains($0.0) }
        let first = try XCTUnwrap(kept.first)
        let hours = kept.map { $0.0.timeIntervalSince(first.0) / 3600 }
        let end = try XCTUnwrap(hours.last)
        let model = try Caimira.CO2DataModel(volume: 40, occupancy: Caimira.IntPiecewiseConstant(transitionTimes: [0, end], values: [0]),
                                             ventilationTransitionTimes: [0, end], times: hours, concentrations: kept.map(\.1),
                                             startConcentration: first.1)
        return try XCTUnwrap(model.fit().airChanges.first)
    }

    private func row(_ name: String, _ found: Case) -> String {
        func number(_ value: Double?, _ digits: Int = 2) -> String { value.map { String(format: "%.\(digits)f", $0) } ?? "none" }
        let range = found.result.rateRange.map { "\(number($0.lowerBound)) to \(number($0.upperBound))" } ?? "none"
        return "| \(name) | \(number(found.rate)) | \(number(found.background, 0)) | \(number(found.result.ratePerHour)) | \(range) | "
            + "\(number(found.result.backgroundPPM, 0)) | \(found.result.quality.rawValue) | \(found.result.incomingAir.rawValue) | \(number(found.portRate)) |"
    }

    /// A room that airs out to outdoor air, settling at 410, 420 or 440 ppm, from 0.3 to 5 air changes an hour.
    func testTheCAiMIRACaseRoomsThatAirOutToOutdoorAir() throws {
        print("VALIDATION | case | true rate | true background | free fit rate | its range | free fit background | quality | incoming air | CAiMIRA port rate |")
        for background in [410.0, 420, 440] {
            for rate in [0.3, 0.5, 1, 2, 3, 5] {
                for seed in 1...3 as ClosedRange<UInt64> {
                    let found = try run(background: background, rate: rate, excess: 800, timeConstants: 2, seed: seed)
                    print("VALIDATION " + row("outdoor seed \(seed)", found))
                    let name = "background \(background), rate \(rate), seed \(seed)"
                    let freeRate = try XCTUnwrap(found.result.ratePerHour, name)
                    XCTAssertEqual(found.result.quality, .good, "\(name) \(found.result.reasons)")
                    XCTAssertEqual(freeRate, rate, accuracy: rate * 0.1, name)
                    XCTAssertEqual(try XCTUnwrap(found.result.backgroundPPM), background, accuracy: 30, name)
                    XCTAssertEqual(found.result.incomingAir, .outdoorLike, name)
                    XCTAssertEqual(found.portRate, freeRate, accuracy: freeRate * 0.15, "agreement with the port, \(name)")
                }
            }
        }
    }

    /// A closed house: the room trades air with house air at 700, 880 or 1,000 ppm, at 0.15 to 0.5 an hour.
    /// On a fall of 1.25 time constants every good result is within 15 percent and every result's range holds
    /// the truth or comes close; a fall too short for its noise says rough (a wide range) instead. The port,
    /// held to 440 ppm, is far off every time: the bug, documented.
    func testTheClosedHouse() throws {
        var good = 0
        for background in [700.0, 880, 1_000] {
            for rate in [0.15, 0.25, 0.5] {
                for seed in 1...3 as ClosedRange<UInt64> {
                    let found = try run(background: background, rate: rate, excess: 400, timeConstants: 1.25, seed: seed)
                    print("VALIDATION " + row("closed house seed \(seed)", found))
                    let name = "background \(background), rate \(rate), seed \(seed)"
                    let freeRate = try XCTUnwrap(found.result.ratePerHour, name)
                    XCTAssertNotEqual(found.result.quality, .none, name)
                    if found.result.quality == .good {
                        good += 1
                        XCTAssertEqual(freeRate, rate, accuracy: rate * 0.15, name)
                    } else {
                        XCTAssertEqual(found.result.reasons, [.wideRange], name)
                    }
                    let range = try XCTUnwrap(found.result.rateRange)
                    XCTAssertTrue(range.lowerBound <= rate * 1.05 && range.upperBound >= rate * 0.95, "\(name): \(range)")
                    XCTAssertEqual(found.result.incomingAir, .houseAir, name)
                    XCTAssertLessThan(found.portRate, rate * 0.7, "the port, \(name)")
                }
            }
        }
        XCTAssertGreaterThanOrEqual(good, 18, "the slow falls, which run 2.5 to 8 hours, are good")
    }

    /// How long a fall must run: 20 seeds each, a closed house at 880 ppm, at 1, 1.25, 1.5 and 2 time constants,
    /// with the noise above and with a harsher sensor (the band at two standard deviations). Prints the median
    /// error and the share within 15 percent for the report; asserts only that the method isn't biased on
    /// two time constants.
    func testHowLongAFallMustRun() throws {
        print("STUDY | rate | time constants | noise | median error | 90th percentile of the size of the error | share within 15 percent | good |")
        for band in [3.0, 2.0] {
            for rate in [0.15, 0.25, 0.5] {
                for timeConstants in [1.0, 1.25, 1.5, 2.0] {
                    var errors: [Double] = []
                    var good = 0
                    let origin = self.origin, bedroom = self.bedroom
                    let results = sideBySide(20) { index in
                        var synthetic = AirExchangeSyntheticReadings(seed: 100 + UInt64(index), bandInDeviations: band)
                        let minutes = Int(max(90, timeConstants / rate * 60).rounded()) + 1
                        let readings = synthetic.readings(minutes: minutes, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: rate, excess: 400))
                        return AirExchangeMethod.estimate(readings: readings, emptyFrom: origin.addingTimeInterval(-30 * 60), emptyUntil: nil, room: bedroom)
                    }
                    for result in results {
                        if result.quality == .good { good += 1 }
                        if let found = result.ratePerHour { errors.append(found / rate - 1) }
                    }
                    let sorted = errors.sorted()
                    let median = sorted.isEmpty ? .nan : sorted[sorted.count / 2]
                    let sizes = errors.map { abs($0) }.sorted()
                    let ninety = sizes.isEmpty ? .nan : sizes[min(Int(Double(sizes.count) * 0.9), sizes.count - 1)]
                    let within = errors.filter { abs($0) <= 0.15 }.count
                    print(String(format: "STUDY | %.2f | %.2f | %@ | %+.1f%% | %.1f%% | %d of 20 | %d of 20 |", rate, timeConstants,
                                 band == 3 ? "Aranet-like" : "harsher", median * 100, ninety * 100, within, good))
                    if timeConstants == 2, band == 3 {
                        XCTAssertLessThan(abs(median), 0.05, "rate \(rate)")
                    }
                }
            }
        }
    }

    /// Fix round 2: real one-minute noise carries from minute to minute, which made the ranges too narrow (6 of 10
    /// good ranges held the truth at 0.7). The fit now widens its range by the effective count of the five-minute
    /// means' residuals (the re-review's rule). The same closed house (880 ppm, 0.25 an hour, 1.5 time constants)
    /// with 100 seeds at each correlation: at least 90 of every 100 good ranges hold the truth, and independent noise
    /// still gives good nearly as often as without the rule. The numbers print for the report.
    func testCorrelatedNoise() throws {
        print("CORRELATED | correlation | widened | good | good ranges holding the truth | rough | none | median error |")
        func study(correlation: Double, widens: Bool) -> (good: Int, held: Int, rough: Int, none: Int) {
            var good = 0, held = 0, rough = 0, none = 0
            var errors: [Double] = []
            var tally: [String: Int] = [:]
            let origin = self.origin, bedroom = self.bedroom
            let results = sideBySide(100) { index in
                var synthetic = AirExchangeSyntheticReadings(seed: 1_000 + UInt64(index), correlation: correlation)
                let readings = synthetic.readings(minutes: 391, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.25, excess: 400))
                return AirExchangeMethod.estimate(readings: readings, emptyFrom: origin.addingTimeInterval(-30 * 60), emptyUntil: nil, room: bedroom,
                                                  widensForCorrelation: widens)
            }
            for result in results {
                if let rate = result.ratePerHour { errors.append(rate / 0.25 - 1) }
                for reason in result.reasons { tally[reason.rawValue, default: 0] += 1 }
                switch result.quality {
                case .good:
                    good += 1
                    if result.rateRange?.contains(0.25) == true { held += 1 }
                case .rough: rough += 1
                case .none, .unknown: none += 1
                }
            }
            let sorted = errors.sorted()
            let median = sorted.isEmpty ? Double.nan : sorted[sorted.count / 2]
            print(String(format: "CORRELATED | %.1f | %@ | %d of 100 | %d of %d | %d | %d | %+.1f%% |", correlation, widens ? "yes" : "no",
                         good, held, good, rough, none, median * 100))
            print("CORRELATED REASONS | \(correlation) | \(widens) | " + tally.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
            return (good, held, rough, none)
        }
        let before = study(correlation: 0, widens: false)
        for correlation in [0.0, 0.5, 0.7, 0.9] {
            let found = study(correlation: correlation, widens: true)
            if found.good > 0 && correlation < 0.9 {
                XCTAssertGreaterThanOrEqual(Double(found.held), 0.9 * Double(found.good), "correlation \(correlation)")
            }
            if correlation == 0 {
                XCTAssertGreaterThanOrEqual(Double(found.good), 0.85 * Double(before.good), "independent noise still gives good nearly as often")
            }
            // Task b86: the poor-fit rule takes the means' noise from short lags, so noise that carries 0.7 from minute
            // to minute no longer refuses clean falls. The 0.9 row is reported as it comes.
            if correlation <= 0.7 {
                XCTAssertGreaterThanOrEqual(found.good + found.rough, 90, "correlation \(correlation): clean falls give a rate")
            }
        }
        _ = study(correlation: 0.7, widens: false)
    }

    /// The same houses on a shorter fall, two thirds of a time constant: never good.
    func testTheClosedHouseOnAShortFallIsRough() throws {
        for background in [700.0, 880, 1_000] {
            for rate in [0.15, 0.25, 0.5] {
                let found = try run(background: background, rate: rate, excess: 400, timeConstants: 0.67, seed: 4)
                print("VALIDATION " + row("closed house, short fall", found))
                XCTAssertNotEqual(found.result.quality, .good, "\(background) \(rate) \(found.result.reasons)")
            }
        }
    }

    /// A sensor reading 3 percent high and 30 ppm off: the free background takes the offset, and a gain
    /// scales the excess and the background alike, so the rate holds.
    func testAnOffsetAndAGainLeaveTheRateAlone() throws {
        let found = try run(background: 880, rate: 0.25, excess: 400, timeConstants: 1.25, seed: 5, gain: 1.03, offset: 30)
        XCTAssertEqual(try XCTUnwrap(found.result.ratePerHour), 0.25, accuracy: 0.25 * 0.15)
    }

    /// At 5 an hour a full 30 minute settle would take 2.5 time constants and leave a room that started at 1,500 ppm
    /// under 100 ppm to fall. The settle is half a time constant instead, floored at 15 minutes, so the fall is read.
    func testTheSettlingSkipAtAFastRate() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 6)
        let readings = synthetic.readings(minutes: 150, clean: AirExchangeSyntheticReadings.fall(background: 420, rate: 5, excess: 1_080))
        let result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil, room: bedroom)
        XCTAssertEqual(result.settleSkipMinutes, 15)
        XCTAssertTrue(result.hasRate, "\(result.reasons)")
        XCTAssertEqual(try XCTUnwrap(result.ratePerHour), 5, accuracy: 0.5)
        XCTAssertEqual(result.incomingAir, .outdoorLike)
    }

    /// Breath near the monitor laid over a steady room (up 15 ppm a minute for 9 minutes, back over 20), and
    /// someone saying everyone left at its peak: the plume is set aside and no rate comes from it.
    func testBreathNearTheMonitorGivesNoRate() {
        let straight: (Double) -> Double = { minute in max(1_015 - 135 * (minute - 129) / 20, 880) }
        let curved: (Double) -> Double = { minute in 880 + 135 * exp(-2.5 * (minute - 129) / 60) }
        let fallsBack: [(String, (Double) -> Double)] = [("over 20 minutes", straight), ("at 2.5 an hour", curved)]
        for (name, fallBack) in fallsBack {
            var synthetic = AirExchangeSyntheticReadings(seed: 12)
            let readings = synthetic.readings(minutes: 330) { minute in
                switch minute {
                case 120..<129: return 880 + 15 * (minute - 120)
                case 129...: return fallBack(minute)
                default: return 880
                }
            }
            let result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin.addingTimeInterval(129 * 60), emptyUntil: nil, room: bedroom)
            XCTAssertTrue(result.setAsides.contains { $0.reason == .breathNearMonitor }, name)
            XCTAssertNil(result.ratePerHour, name)
            XCTAssertEqual(result.quality, .none, name)
        }
    }

    /// The monitor carried outdoors from a steady room: set aside, and the 420 ppm outside never reads as an airing.
    func testTheMonitorOutdoorsIsNotAnAiring() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 13)
        let readings = synthetic.readings(minutes: 400, missingStretches: [120...134], clean: { minute in
            switch minute {
            case 135..<155: return 420
            case 155..<165: return 420 + 46 * (minute - 155)
            default: return 880
            }
        }, temperature: { minute in
            switch minute {
            case ..<120: return 19.5
            case 120..<155: return 13.6
            default: return min(13.6 + (minute - 155) * 0.1, 19.5)
            }
        })
        let result = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin.addingTimeInterval(60 * 60), emptyUntil: nil, room: bedroom)
        XCTAssertTrue(result.setAsides.contains { $0.reason == .monitorOutdoors })
        XCTAssertNil(result.ratePerHour)
        XCTAssertNotEqual(result.incomingAir, .outdoorLike)
        if let stretch = result.stretch {
            XCTAssertFalse(readings.contains { stretch.contains($0.time) && ($0.ppm ?? 1_000) < 600 }, "no outdoor minute in the fit")
        }
    }
}
