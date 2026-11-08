import XCTest
@testable import IndoorAirMapperCore

/// b87b, item 1: an emptied stretch ends where people came back (`CO2FallFinder.comeBack`, fix round 1's S1), but only
/// at a clear rise that stays, never at a breath on the sensor the method itself sets aside, nor at a small wobble.
/// The UI tests' "exchange" seed lost its house-air answer to a breath plume read as people coming back.
final class CO2ComeBackTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let sensor = "Aranet4 12345"

    private func at(_ minute: Int) -> Date { start.addingTimeInterval(Double(minute) * 60) }

    /// Readings made as the UI seed makes them (`CO2ShotSeed.makeReading`).
    private func minutes(run: Int, ppm: (Int) -> Int) -> [CO2SessionMinute] {
        let readings = (0..<run).map { minute in
            CO2Reading(time: at(minute), co2PPM: ppm(minute), temperatureCelsius: 21.4 + Double(minute % 4) * 0.1,
                       humidityPercent: 40 + Double(minute % 5) * 0.2, pressureHPa: 1010 + Double(minute % 3) * 0.1, sensorID: sensor, source: .history)
        }
        return CO2SessionRules.minutes(start: start, stop: at(run), sensorID: sensor, readings: readings)
    }

    private func session(run: Int) -> CO2Session {
        var made = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: 1.1), notes: "", sensorIntervalSeconds: 60)
        made.stoppedAt = at(run)
        return made
    }

    /// The seed's reading: a long closed-house fall toward 880 ppm, with someone breathing on the sensor at 150 to 179.
    private func closedHouseWithABreath(_ minute: Int) -> Int {
        let fall = 880 + 470 * exp(-0.3 * Double(max(minute - 20, 0)) / 60)
        let plume: Double
        switch minute {
        case 150..<159: plume = 15 * Double(minute - 150)
        case 159..<179: plume = 135 - 135 * Double(minute - 159) / 20
        default: plume = 0
        }
        return Int(fall + plume) + minute % 3
    }

    func testABreathOnTheSensorIsNotPeopleComingBack() {
        let run = 330
        let built = minutes(run: run, ppm: closedHouseWithABreath)
        XCTAssertNil(CO2FallFinder.comeBack(after: at(20), minutes: built, room: AirExchangeScreening.Room(volumeCubicMeters: 144, people: 1, monitorNearPeople: false)))
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 1), .init(at: at(20), people: 0)], airCleanerRunning: false)
        let result = CO2AirExchange.result(session: session(run: run), minutes: built, air: air, volumeCubicMeters: 144, placement: nil)
        XCTAssertTrue(result.hasRate, "\(result.reasons)")
        XCTAssertEqual(result.incomingAir, .houseAir)
        XCTAssertTrue(result.setAsides.contains { $0.reason == .breathNearMonitor }, "the method still sets the breath aside")
    }

    /// Task b92 changed this one: a fall to 600, then a slow 40 ppm wander up and down. Build 84 let it stay in the
    /// fall (it was under 100 ppm); now a rise that stays above the noise for 5 minutes ends the fall where it began,
    /// since an empty room's CO2 doesn't climb 40 ppm for an hour on its own, and the fall before it is what the
    /// answer reads.
    func testASlowWanderUpAfterTheFallEndsItWhereTheWanderBegan() throws {
        let built = minutes(run: 360) { minute in
            let fall = 600 + 500 * exp(-1.0 * Double(minute) / 60)
            let wander = minute > 200 ? 40 * sin(Double.pi * Double(minute - 200) / 120) : 0
            return Int(fall + max(wander, 0)) + minute % 3
        }
        let back = try XCTUnwrap(CO2FallFinder.comeBack(after: at(0), minutes: built, room: AirExchangeScreening.Room(volumeCubicMeters: 30, people: 1, monitorNearPeople: false)))
        XCTAssertGreaterThanOrEqual(back, at(190))
        XCTAssertLessThanOrEqual(back, at(210))
    }

    func testPeopleComingBackAndStayingEndTheStretchWhereTheRiseBegan() throws {
        let built = minutes(run: 480) { minute in
            if minute < 180 { return Int(600 + 500 * exp(-1.0 * Double(minute) / 60)) + minute % 3 }
            let low = 600 + 500 * exp(-3.0)
            return Int(low + 300 * (1 - exp(-Double(minute - 180) / 60))) + minute % 3
        }
        let back = try XCTUnwrap(CO2FallFinder.comeBack(after: at(0), minutes: built, room: AirExchangeScreening.Room(volumeCubicMeters: 30, people: 1, monitorNearPeople: false)))
        XCTAssertGreaterThan(back, at(165))
        XCTAssertLessThan(back, at(195))
    }

    // MARK: Task b92: an unmarked return that rises less than 100 ppm

    /// Readings with Aranet4-like noise (`AirExchangeSyntheticReadings`), one a minute.
    private func noisyMinutes(run: Int, seed: UInt64, correlation: Double = 0, ppm: (Int) -> Double) -> [CO2SessionMinute] {
        var synthetic = AirExchangeSyntheticReadings(seed: seed, correlation: correlation)
        let readings = (0..<run).map { minute in
            CO2Reading(time: at(minute), co2PPM: Int(synthetic.noisy(ppm(minute))), temperatureCelsius: 21.4 + Double(minute % 4) * 0.1,
                       humidityPercent: 40, pressureHPa: 1010, sensorID: sensor, source: .history)
        }
        return CO2SessionRules.minutes(start: start, stop: at(run), sensorID: sensor, readings: readings)
    }

    /// A made-up closed room: two people for 30 minutes, then everyone left (marked) and CO2 falls at 0.5 an hour toward
    /// 700 ppm for 3 hours; then someone came back without a mark and CO2 rose about 63 ppm in the next hour.
    private let leftAt = 30, backAt = 210, returnRun = 270
    private func fallThenSmallReturn(_ minute: Int) -> Double {
        let fall = 700 + 450 * exp(-0.5 * Double(max(minute - leftAt, 0)) / 60)
        guard minute >= backAt else { return fall }
        let bottom = 700 + 450 * exp(-0.5 * Double(backAt - leftAt) / 60)
        let level = 960.0
        return level - (level - bottom) * exp(-0.5 * Double(minute - backAt) / 60)
    }

    func testAnUnmarkedReturnOfSixtyPPMEndsTheFallSoTheRateIsTheFallsAlone() throws {
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2), .init(at: at(leftAt), people: 0)], airCleanerRunning: false)
        for seed in 1...3 as ClosedRange<UInt64> {
            let whole = noisyMinutes(run: returnRun, seed: seed, ppm: fallThenSmallReturn)
            XCTAssertLessThan(fallThenSmallReturn(returnRun - 1) - fallThenSmallReturn(backAt), 100, "the return rises less than 100 ppm")
            XCTAssertGreaterThan(fallThenSmallReturn(returnRun - 1) - fallThenSmallReturn(backAt), 55)
            let alone = Array(whole.prefix { $0.start < at(backAt) })
            let withReturn = CO2AirExchange.result(session: session(run: returnRun), minutes: whole, air: air, volumeCubicMeters: 40, placement: nil)
            let fallAlone = CO2AirExchange.result(session: session(run: backAt), minutes: alone, air: air, volumeCubicMeters: 40, placement: nil)
            let rate = try XCTUnwrap(withReturn.ratePerHour, "seed \(seed): \(withReturn.reasons)")
            let truth = try XCTUnwrap(fallAlone.ratePerHour, "seed \(seed): \(fallAlone.reasons)")
            print("B92 small return seed \(seed): with the return \(rate), the fall alone \(truth), stretch end \(String(describing: withReturn.stretch?.end))")
            XCTAssertEqual(rate, truth, accuracy: 0.1 * truth, "seed \(seed)")
            let end = try XCTUnwrap(withReturn.stretch?.end)
            XCTAssertLessThanOrEqual(end, at(backAt + 5), "seed \(seed): the occupied minutes stay out of the fall")
        }
    }

    func testTheUpturnIsWhereTheReturnBegan() throws {
        let built = noisyMinutes(run: returnRun, seed: 7, ppm: fallThenSmallReturn)
        let back = try XCTUnwrap(CO2FallFinder.comeBack(after: at(leftAt), minutes: built, room: AirExchangeScreening.Room(volumeCubicMeters: 40, people: 2, monitorNearPeople: false)))
        XCTAssertGreaterThan(back, at(backAt - 15))
        XCTAssertLessThanOrEqual(back, at(backAt + 10), "within one noise of the bottom, at about 1.3 ppm a minute of rise")
    }

    /// The sensor's own noise at a levelled-off bottom is never a return: 10 seeds, a fall that levels off for
    /// 4 hours, with independent noise and with noise that carries from minute to minute.
    func testNoiseAtTheBottomIsNeverAReturn() {
        let room = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 1, monitorNearPeople: false)
        for correlation in [0.0, 0.5] {
            for seed in 20...29 as ClosedRange<UInt64> {
                let built = noisyMinutes(run: 420, seed: seed, correlation: correlation) { minute in 700 + 450 * exp(-2.0 * Double(minute) / 60) }
                XCTAssertNil(CO2FallFinder.comeBack(after: at(0), minutes: built, room: room), "correlation \(correlation), seed \(seed)")
            }
        }
    }
}
